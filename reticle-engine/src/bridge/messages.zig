//! `postMessage`: a copy of a value goes to another window, whatever the origins of the two are.
//!
//! The copy is made at once, as getters can run and what cannot be copied has to throw where it was sent.
//! It waits with the requests of the window that is to have it, which gets a copy of its own realm, so
//! that no object of the sender leads anywhere.

const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const storage_mod = @import("storage");
const cross_origin = @import("cross_origin.zig");
const dom_exception = @import("dom_exception.zig");
const event_object = @import("event_object.zig");
const message_bytes = @import("message_bytes.zig");
const popups = @import("../engine/popups.zig");
const loads_mod = @import("../engine/loads.zig");
const window_mod = @import("window.zig");

const Bridge = @import("../bridge.zig").Bridge;
const BrowserEngine = @import("../engine.zig").BrowserEngine;
const JsString = js_mod.value.JsString;
const NodeId = dom_runtime_mod.NodeId;
const Origin = storage_mod.Origin;
const Value = js_mod.Value;
const Vm = js_mod.vm.Vm;

/// More than this do not wait at once for one window. Further ones fail.
const max_waiting = 4096;
/// What the messages of other pages that wait for a window may take.
const max_waiting_bytes = message_bytes.max_bytes;

const Message = struct {
    /// Of the task that brings it.
    id: u64,
    data: Value,
    /// Instead of `data`, from another page: `message_bytes`.
    bytes: ?[]u8 = null,
    origin: *JsString,
    /// The window that sent it.
    source: Source,
    /// Which document may have it. Null for any.
    wanted: ?Wanted,
};

/// The number of a window of this page, or that of another page.
const Source = union(enum) { window: NodeId, popup: u64 };

pub const Target = union(enum) {
    /// Null when it is gone.
    window: ?*Bridge,
    popup: u64,
};

const Wanted = struct {
    origin: Origin,
    /// `Bridge.origin_number` of the sender where that is wanted.
    number: ?u64 = null,

    fn is(self: *const Wanted, window: *const Bridge) bool {
        return self.origin.isSameOrigin(window.current_origin) or (self.number != null and self.number.? == window.origin_number);
    }
};

pub const Queue = struct {
    waiting: std.ArrayList(Message) = .empty,
    /// Of those from other pages.
    byte_count: usize = 0,

    pub fn clear(self: *Queue, allocator: std.mem.Allocator) void {
        for (self.waiting.items) |*message| forget(message, allocator);
        self.waiting.clearRetainingCapacity();
        self.byte_count = 0;
    }

    fn remove(self: *Queue, i: usize, allocator: std.mem.Allocator) void {
        var message = self.waiting.orderedRemove(i);
        if (message.bytes) |bytes| self.byte_count -= bytes.len;
        forget(&message, allocator);
    }

    pub fn deinit(self: *Queue, allocator: std.mem.Allocator) void {
        self.clear(allocator);
        self.waiting.deinit(allocator);
    }
};

fn forget(message: *Message, allocator: std.mem.Allocator) void {
    if (message.wanted) |*wanted| wanted.origin.deinit(allocator);
    if (message.bytes) |bytes| allocator.free(bytes);
}

fn fail(vm: *Vm, bridge: *Bridge, name: []const u8, comptime format: []const u8, args: anytype) anyerror {
    const message = try std.fmt.allocPrint(vm.backing, "Failed to execute 'postMessage' on 'Window': " ++ format, args);
    defer vm.backing.free(message);
    return if (std.mem.eql(u8, name, "TypeError")) vm.throwJsError(name, message) else dom_exception.throw(bridge, name, message);
}

/// Sends what `args` of a call of `postMessage` say from `sender` to `to`.
pub fn post(vm: *Vm, sender: *Bridge, to: Target, args: []const Value) !void {
    var target: Value = .undefined;
    var transfer: Value = .undefined;
    if (args.len > 1) {
        if (args.len < 3 and (args[1].isNullish() or event_object.isObject(args[1]))) {
            if (!args[1].isNullish()) {
                target = try vm.getNamed(args[1], "targetOrigin");
                transfer = try vm.getNamed(args[1], "transfer");
            }
        } else {
            target = args[1];
            if (args.len > 2) transfer = args[2];
        }
    }
    const allocator = sender.allocator;
    var wanted = try wantedOf(vm, sender, if (target == .undefined and args.len < 3) null else (try vm.toUsvString(target)).bytes);
    errdefer if (wanted) |*known| known.origin.deinit(allocator);
    const moved = try movedOf(vm, sender, transfer);
    const copy = try js_mod.structured_clone.clone(vm, args[0]);
    for (moved) |item| item.array_buffer.detach();

    const window = switch (to) {
        .window => |known| known,
        .popup => |number| {
            defer drop(&wanted, allocator);
            return postOut(vm, sender, number, copy, if (wanted) |*known| &known.origin else null);
        },
    };
    // The getters can have closed it.
    const receiver = window orelse return drop(&wanted, allocator);
    if (receiver.dom.is_closed) return drop(&wanted, allocator);
    const waiting = &receiver.messages.waiting;
    if (waiting.items.len >= max_waiting) return fail(vm, sender, "DataCloneError", "too many messages wait.", .{});
    try waiting.ensureUnusedCapacity(allocator, 1);
    const origin = try sender.current_origin.serialize(allocator);
    defer allocator.free(origin);
    const text = try vm.heap.newString(origin);
    waiting.appendAssumeCapacity(.{ .id = try nextTask(receiver), .data = copy, .origin = text, .source = .{ .window = sender.dom.window_id }, .wanted = wanted });
}

fn nextTask(receiver: *Bridge) !u64 {
    var engine: BrowserEngine = .{ .state = .of(receiver) };
    return engine.requestLoad(.{ .kind = .other, .node = dom_runtime_mod.none, .url = "", .delays_window = false, .rules = null, .content = "", .finish = bring });
}

/// `copy` goes to the window of another page. That one wants nothing of the errors here.
fn postOut(vm: *Vm, sender: *Bridge, number: u64, copy: Value, wanted: ?*const Origin) !void {
    const host = popups.hostOf(sender) orelse return;
    const allocator = sender.allocator;
    const bytes = try message_bytes.write(vm, allocator, copy);
    defer allocator.free(bytes);
    const origin = try sender.current_origin.serialize(allocator);
    defer allocator.free(origin);
    try host.act(host.ctx, number, .{ .message = .{ .data = bytes, .origin = origin, .wanted = wanted } });
}

/// Another page has sent `letter` to the window of this one. It gets lost when too many wait.
pub fn take(receiver: *Bridge, source: u64, letter: *const popups.Letter) !void {
    const allocator = receiver.allocator;
    const waiting = &receiver.messages.waiting;
    if (receiver.dom.is_closed or waiting.items.len >= max_waiting) return;
    if (letter.data.len > max_waiting_bytes - receiver.messages.byte_count) return;
    // A heap that is full is no fault of the sender.
    const text = receiver.js.inner.heap.newString(letter.origin) catch |err| return if (err == error.OutOfMemory) err else {};
    try waiting.ensureUnusedCapacity(allocator, 1);
    const bytes = try allocator.dupe(u8, letter.data);
    errdefer allocator.free(bytes);
    var wanted: ?Wanted = if (letter.wanted) |origin| .{ .origin = try origin.clone(allocator) } else null;
    errdefer drop(&wanted, allocator);
    waiting.appendAssumeCapacity(.{ .id = try nextTask(receiver), .data = .undefined, .bytes = bytes, .origin = text, .source = .{ .popup = source }, .wanted = wanted });
    receiver.messages.byte_count += bytes.len;
}

fn drop(wanted: *?Wanted, allocator: std.mem.Allocator) void {
    if (wanted.*) |*known| known.origin.deinit(allocator);
}

/// `text` is null for the origin of the sender, which "/" says too.
fn wantedOf(vm: *Vm, sender: *Bridge, text: ?[]const u8) !?Wanted {
    if (text) |given| if (std.mem.eql(u8, given, "*")) return null;
    if (text == null or std.mem.eql(u8, text.?, "/")) return .{ .origin = try sender.current_origin.clone(sender.allocator), .number = sender.origin_number };
    if (try js_mod.url.isAbsolute(sender.allocator, text.?)) {
        if (Origin.fromUrl(sender.allocator, text.?)) |origin| return .{ .origin = origin } else |err| if (err == error.OutOfMemory) return err;
    }
    return fail(vm, sender, "SyntaxError", "Invalid target origin '{s}' in a call to 'postMessage'.", .{text.?});
}

/// The buffers that go to the other window instead of being copied. Nothing else can.
fn movedOf(vm: *Vm, sender: *Bridge, transfer: Value) ![]const Value {
    if (transfer == .undefined) return &.{};
    if (transfer != .array) return fail(vm, sender, "TypeError", "The provided value cannot be converted to a sequence.", .{});
    const items = transfer.array.items.items;
    try vm.chargeElements(items.len);
    // As its getters can change the list while the value is copied.
    const own = try vm.heap.newArray();
    for (items, 0..) |item, i| {
        if (item != .array_buffer) return fail(vm, sender, "DataCloneError", "Value at index {d} does not have a transferable type.", .{i});
        if (item.array_buffer.detached) return fail(vm, sender, "DataCloneError", "An ArrayBuffer at index {d} is detached and could not be transferred.", .{i});
        try own.items.append(vm.heap.alloc(), item);
    }
    return own.items.items;
}

/// The turn of a message has come.
fn bring(self: *BrowserEngine, load: *loads_mod.Load) anyerror!void {
    const bridge = &self.state.bridge;
    const waiting = &bridge.messages.waiting;
    const i = for (waiting.items, 0..) |*message, i| {
        if (message.id == load.id) break i;
    } else return;
    const vm = &bridge.js.inner;
    const is_wanted = if (waiting.items[i].wanted) |*wanted| wanted.is(bridge) else true;
    const obj = if (is_wanted) obj: {
        errdefer bridge.messages.remove(i, bridge.allocator);
        // It stays in the queue meanwhile, where a collection finds it.
        const message = &waiting.items[i];
        const source: Value = switch (message.source) {
            .window => |number| if (cross_origin.windowWith(bridge, number)) |sender| .{ .object = try cross_origin.seenBy(bridge, sender) } else .null_val,
            .popup => |number| .{ .object = try cross_origin.seenPopup(bridge, number) },
        };
        const data = if (message.bytes) |bytes| try message_bytes.read(vm, bridge.allocator, bytes) else try js_mod.structured_clone.clone(vm, message.data);
        break :obj try event_object.newMessageEvent(bridge, data, message.origin, source);
    } else null;
    bridge.messages.remove(i, bridge.allocator);
    if (obj) |event| try window_mod.dispatchObject(bridge, "message", event);
}
