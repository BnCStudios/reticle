//! Conditions that a script waits for. A wait that takes longer than one request may lives on here
//! until `resume` asks for it.

const std = @import("std");
const turret = @import("turret");
const state_mod = @import("state.zig");
const visible_text = @import("visible_text.zig");

const Allocator = std.mem.Allocator;
const Answer = turret.engine.Answer;
const Place = state_mod.Place;
const State = state_mod.State;

/// More than this at once push out the oldest.
const max_waits = 64;
/// How often a condition is looked at while the page is busy.
const look_ms = 100;

pub const Condition = struct {
    text: ?[]const u8 = null,
    selector: ?[]const u8 = null,
    url: ?[]const u8 = null,
    /// Waits until the text and the element are not there any more.
    gone: bool = false,

    fn isEmpty(c: Condition) bool {
        return c.text == null and c.selector == null and c.url == null;
    }

    fn copy(c: Condition, arena: Allocator) !Condition {
        var out = c;
        inline for (.{ "text", "selector", "url" }) |name| {
            if (@field(c, name)) |given| @field(out, name) = try arena.dupe(u8, given);
        }
        return out;
    }
};

pub const Wait = struct {
    id: u64,
    tab: u32,
    /// Awake time after which the wait has failed.
    end_ms: u64,
    condition: Condition,
    memory: std.heap.ArenaAllocator.State = .{},

    fn free(w: *Wait, gpa: Allocator) void {
        w.memory.promote(gpa).deinit();
    }
};

pub const Waits = struct {
    items: std.ArrayList(Wait) = .empty,
    next: u64 = 1,

    pub fn deinit(waits: *Waits, gpa: Allocator) void {
        for (waits.items.items) |*wait| wait.free(gpa);
        waits.items.deinit(gpa);
    }

    /// Keeps a copy and returns its key.
    pub fn keep(waits: *Waits, gpa: Allocator, arena: Allocator, wait: Wait) ![]const u8 {
        try waits.items.ensureUnusedCapacity(gpa, 1);
        var memory: std.heap.ArenaAllocator = .init(gpa);
        errdefer memory.deinit();
        var own = wait;
        own.id = waits.next;
        own.condition = try wait.condition.copy(memory.allocator());
        const key = try std.fmt.allocPrint(arena, "wait-{d}", .{own.id});
        own.memory = memory.state;
        if (waits.items.items.len >= max_waits) {
            var oldest = waits.items.orderedRemove(0);
            oldest.free(gpa);
        }
        waits.items.appendAssumeCapacity(own);
        waits.next += 1;
        return key;
    }

    fn find(waits: *const Waits, key: []const u8) ?Wait {
        const number = std.mem.cutPrefix(u8, key, "wait-") orelse return null;
        const id = std.fmt.parseInt(u64, number, 10) catch return null;
        for (waits.items.items) |wait| if (wait.id == id) return wait;
        return null;
    }
};

pub const Result = union(enum) {
    place: Place,
    /// Not yet.
    pending,
    failed: turret.registry.Reply.Failure,
};

/// Lets the page go on until the condition holds, or for `Options.wait_ms`.
pub fn run(st: *State, arena: Allocator, wait: Wait) !Result {
    const pause_ms = st.nowMs() +| @min(st.options.wait_ms, st.leftMs());
    var looks: std.heap.ArenaAllocator = .init(st.gpa);
    defer looks.deinit();
    while (true) {
        _ = looks.reset(.retain_capacity);
        const tab = st.find(wait.tab) orelse return .{ .failed = .{ .code = "NoTab", .message = "the tab was closed" } };
        if (!wait.condition.isEmpty() and try holds(looks.allocator(), tab, wait.condition)) return .{ .place = try state_mod.placeOf(arena, tab, true) };

        const now = st.nowMs();
        if (now >= wait.end_ms) return .{ .failed = .{ .code = "Timeout", .message = "what the script waited for did not happen in time" } };
        if (now >= pause_ms) return .pending;
        const step_end = @min(now + look_ms, wait.end_ms, pause_ms);
        const step_ms = if (wait.condition.isEmpty()) @min(wait.end_ms, pause_ms) - now else step_end - now;
        const settled = tab.page.settle(.{ .timeout_ms = step_ms }) catch |err| switch (err) {
            error.OutOfMemory, error.Canceled => return err,
            else => return .{ .failed = .{ .code = @errorName(err), .message = "the page failed while the script waited" } },
        };
        if (tab.page.navigation_error) |err| return .{ .failed = .{ .code = @errorName(err), .message = "the page went to an address that did not load" } };
        if (settled != .settled) continue;
        if (wait.condition.isEmpty()) return .{ .place = try state_mod.placeOf(arena, tab, true) };
        // Nothing is due, so only time passes.
        const rest = step_end -| st.nowMs();
        if (rest > 0) try std.Io.sleep(st.host.io, .fromMilliseconds(@intCast(rest)), .awake);
    }
}

fn holds(arena: Allocator, tab: state_mod.Tab, condition: Condition) !bool {
    const engine = tab.engine();
    if (condition.url) |part| if (std.mem.indexOf(u8, engine.currentUrl(), part) == null) return false;
    if (condition.selector) |selector| {
        const found = try engine.dom().querySelector(arena, selector) != null;
        if (found == condition.gone) return false;
    }
    if (condition.text) |text| {
        const all = try visible_text.of(arena, engine, engine.dom().root);
        const found = std.mem.indexOf(u8, all, text) != null;
        if (found == condition.gone) return false;
    }
    return true;
}

/// `turret.mcp.Server.Waiter.poll`
pub fn poll(context: *anyopaque, arena: Allocator, tool: []const u8, wait_key: []const u8) error{OutOfMemory}!?Answer {
    _ = tool;
    const st: *State = @ptrCast(@alignCast(context));
    const wait = st.waits.find(wait_key) orelse return .{ .raised = .{ .code = "NoWait", .message = "the browser does not know this wait any more; run the script again" } };
    const result = run(st, arena, wait) catch |err| switch (err) {
        error.OutOfMemory => |oom| return oom,
        else => return .{ .raised = .{ .code = @errorName(err), .message = "the wait ended early" } },
    };
    return switch (result) {
        .pending => null,
        .failed => |failure| .{ .raised = failure },
        .place => |place| .{ .value = .{ .record = try arena.dupe(turret.data.Data.Field, &.{
            .{ .name = "tab", .value = .{ .int = place.tab } },
            .{ .name = "url", .value = .{ .string = place.url } },
            .{ .name = "title", .value = .{ .string = place.title } },
            .{ .name = "status", .value = .{ .int = place.status } },
            .{ .name = "settled", .value = .{ .bool = place.settled } },
        }) } },
    };
}
