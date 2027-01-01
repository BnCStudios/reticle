//! The one engine session behind a window. Window input and an agent's commands
//! both end here, and both go through the engine's own input path. Window input
//! takes the engine's `.human` route, whoever or whatever made it. "Person" in
//! this file means that route, not a known human. Host-neutral: it needs no
//! window. It is also the root of everything here that needs none; `shell.zig`
//! is the browser with its tabs, each of which has a session.
const std = @import("std");
const engine_mod = @import("engine");
const host_mod = @import("host");
const dom_runtime = @import("dom_runtime");
pub const gate = @import("gate.zig");
pub const inbox = @import("inbox.zig");
pub const keys = @import("keys.zig");
pub const bar = @import("bar.zig");
pub const compat = @import("compat.zig");
pub const ending = @import("ending.zig");
pub const find = @import("find.zig");
pub const keymap = @import("keymap.zig");
pub const omnibox = @import("omnibox.zig");
pub const pages = @import("pages.zig");
pub const paint = @import("paint.zig");
pub const profile = @import("profile.zig");
pub const queue = @import("queue.zig");
pub const shell = @import("shell.zig");
pub const shortcuts = @import("shortcuts.zig");
pub const tabs = @import("tabs.zig");
pub const user_agent = @import("user_agent.zig");
pub const view = @import("view.zig");
pub const Outcome = engine_mod.input.Outcome;
pub const TimeZone = engine_mod.engine.TimeZone;
pub const FontLibrary = engine_mod.FontLibrary;
pub const Clipboard = std.meta.Child(@FieldType(engine_mod.engine.EngineOptions, "clipboard"));
pub const InputOrigin = engine_mod.input.Origin;
pub const InstalledFonts = engine_mod.InstalledFonts;
pub const addressOf = host_mod.addressOf;

const Stamp = gate.Stamp;
const Sha256 = std.crypto.hash.sha2.Sha256;

/// The engine lays out no page wider or taller than this many pixels.
pub const max_viewport = engine_mod.engine.max_viewport_dim;
/// How long one `tick` goes on while the page has more to do.
const max_tick_ms = 8;

/// Why an input or command was not applied, or null. Engine refusals keep the
/// engine's own names.
pub const Refusal = ?[]const u8;
pub const stale_frame = "stale_frame";
pub const not_pressed = "not_pressed";
pub const frame_not_visible = "frame_not_visible";
/// The page cannot be laid out, so nobody can see what the input would reach.
pub const page_not_displayable = "page_not_displayable";
pub const action_failed = "action_failed";

pub const AgentResult = struct {
    operation: []const u8 = "agent",
    refusal: Refusal = null,
    /// The engine's JSON, for `observe`. Owned by the caller.
    page: ?[]u8 = null,
    outcome: ?engine_mod.input.Outcome = null,
};

const Command = struct { method: []const u8, params: ?std.json.Value = null };

/// What a button or key does until it is released.
const Hold = union(enum) {
    up,
    /// Down, but its press was refused. Its repeats are not new presses.
    refused,
    /// Down, but the page was changed by somebody else since.
    stale,
    down: Down,

    const Down = struct {
        /// Where the press was made. It does nothing more on another document.
        document: u64,
        /// The page as the press, its repeats and, for a button, the pointer
        /// moves left it.
        own: Stamp,
        /// The page as all window input since the press left it.
        person: Stamp,
        /// Space on a control that acts when Space is released.
        armed: bool = false,
    };

    fn press(now: Stamp) Hold {
        return .{ .down = .{ .document = now.document, .own = now, .person = now } };
    }

    /// Whether this press may still act on the page.
    fn acts(self: Hold, now: Stamp) bool {
        return self == .down and self.down.document == now.document and self.down.own.eql(now);
    }

    /// Moves the press along with one accepted input, from `before` to `after`.
    fn follow(self: *Hold, own: bool, before: Stamp, after: Stamp) void {
        if (self.* != .down) return;
        if (own and self.down.own.eql(before)) self.down.own = after;
        if (self.down.person.eql(before)) self.down.person = after;
    }
};

/// Connections, cookies and storage, for one session or several. The pages keep their addresses.
pub const Network = struct {
    host: host_mod.Host,
    context: host_mod.Context,

    /// `gpa` has to be safe for several threads.
    pub fn create(gpa: std.mem.Allocator, io: std.Io, options: host_mod.Options) !*Network {
        const self = try gpa.create(Network);
        errdefer gpa.destroy(self);
        self.* = .{ .host = try .init(gpa, io, options), .context = .init(gpa) };
        return self;
    }

    /// No session may be left.
    pub fn destroy(self: *Network) void {
        const gpa = self.host.gpa;
        self.context.deinit();
        self.host.deinit();
        gpa.destroy(self);
    }
};

pub const Session = struct {
    gpa: std.mem.Allocator,
    io: std.Io,
    network: *Network,
    /// Whether the network goes with the session.
    owns_network: bool = true,
    page: *host_mod.Page,
    /// Of `page`.
    engine: *engine_mod.BrowserEngine,
    buttons: std.EnumArray(keys.Button, Hold) = .initFill(.up),
    held_keys: [256]Hold = @splat(.up),
    /// The key press that the next typed character belongs to.
    typing: union(enum) { none, refused, key: u8 } = .none,
    /// Why a page that was asked for did not come, since the last operation.
    navigation_error: ?anyerror = null,
    /// Why the current page cannot be shown, or what failed inside the engine
    /// during the last operation.
    page_error: ?anyerror = null,
    /// The last page that could not be shown, so that it is not tried again.
    broken: ?struct { stamp: Stamp, err: anyerror } = null,

    pub const Options = struct {
        time_zone: engine_mod.engine.TimeZone = .{},
        /// They must outlive the session.
        fonts: ?*engine_mod.FontLibrary = null,
        network: host_mod.Options = .{},
    };

    /// Waits for the first document, but not for its images. Fails when there is none. `gpa` has to be
    /// safe for several threads.
    pub fn init(gpa: std.mem.Allocator, io: std.Io, url: []const u8, width: u32, height: u32, options: Options) !Session {
        const network: *Network = try .create(gpa, io, options.network);
        errdefer network.destroy();
        var self: Session = try .open(network, .{
            .width = width,
            .height = height,
            .fonts = options.fonts,
            .time_zone = options.time_zone,
        });
        self.owns_network = true;
        errdefer self.page.destroy();
        try self.page.start(url);
        while (self.isLeaving()) {
            try self.tick();
            try std.Io.sleep(io, .fromMilliseconds(1), .awake);
        }
        // An address that leads to no request fails before the first tick.
        if (self.page.navigation_error) |err| self.navigation_error = err;
        if (self.engine.state.history_index != null) return self;
        if (self.navigation_error) |err| return err;
        return self.page_error orelse error.NoDocument;
    }

    /// An empty page that shares cookies, storage and connections with the other sessions on `network`,
    /// which has to outlive it.
    pub fn open(network: *Network, options: host_mod.PageOptions) !Session {
        const page: *host_mod.Page = try .create(&network.host, &network.context, options);
        return .{ .gpa = network.host.gpa, .io = network.host.io, .network = network, .owns_network = false, .page = page, .engine = &page.engine };
    }

    pub fn deinit(self: *Session) void {
        self.page.destroy();
        if (self.owns_network) self.network.destroy();
        self.* = undefined;
    }

    /// Whether another document is on its way.
    pub fn isLeaving(self: *const Session) bool {
        return self.page.loading != null or self.engine.state.unloaded != null;
    }

    pub fn stamp(self: *Session) !Stamp {
        const options = &self.engine.state.options;
        return .{
            .revision = try self.engine.documentRevision(),
            .document = self.engine.documentId(),
            .width = options.viewport_width,
            .height = options.viewport_height,
        };
    }

    /// The current page as top-down BGRA, or an empty white page with
    /// `page_error` set when it cannot be shown. The caller frees it.
    pub fn render(self: *Session) ![]gate.Pixel {
        const options = &self.engine.state.options;
        return self.renderLarger(.{ .width = options.viewport_width, .height = options.viewport_height }, 1, &.{});
    }

    /// The same with `factor` pixels for one of CSS, and with marks on the page.
    pub fn renderLarger(self: *Session, size: view.Size, factor: f32, marks: []const paint.Mark) ![]gate.Pixel {
        const now = try self.stamp();
        if (try self.check(now) == null) {
            if (paint.paint(self.gpa, self.engine, size, factor, marks)) |pixels| return pixels else |err| {
                if (err == error.OutOfMemory) return error.OutOfMemory;
                self.broken = .{ .stamp = now, .err = err };
            }
        }
        self.page_error = self.broken.?.err;
        const blank = try self.gpa.alloc(gate.Pixel, @as(usize, size.width) * size.height);
        @memset(blank, @splat(255));
        return blank;
    }

    /// Why the page cannot be laid out, or null.
    pub fn check(self: *Session, now: Stamp) !?anyerror {
        if (self.broken) |broken| if (broken.stamp.eql(now)) return @as(?anyerror, broken.err);
        if (self.engine.ensureLayout()) |_| return null else |err| {
            if (err == error.OutOfMemory) return error.OutOfMemory;
            self.broken = .{ .stamp = now, .err = err };
            return @as(?anyerror, err);
        }
    }

    /// A page can make the engine fail. That is reported and the page stays,
    /// as far as the engine got.
    fn note(self: *Session, err: anyerror) error{OutOfMemory}!void {
        if (err == error.OutOfMemory) return error.OutOfMemory;
        self.page_error = err;
    }

    fn begin(self: *Session) void {
        self.navigation_error = null;
        self.page_error = null;
    }

    fn finish(self: *Session) !Stamp {
        const now = try self.stamp();
        if (self.page_error == null) self.page_error = try self.check(now);
        return now;
    }

    /// Covers the path and query, the live document with its form values, and
    /// focus. The origin is left out, because a loopback port changes per run.
    /// Fails for a document that is too large to write out.
    pub fn documentSha256(self: *Session) ![Sha256.digest_length * 2]u8 {
        _ = try self.engine.documentRevision();
        const html = try engine_mod.serializeDomForRender(self.gpa, self.engine.dom());
        defer self.gpa.free(html);
        var hash: Sha256 = .init(.{});
        const url = self.engine.currentUrl();
        const origin_end = if (std.mem.indexOf(u8, url, "://")) |at| at + 3 else 0;
        hash.update(url[std.mem.indexOfScalarPos(u8, url, origin_end, '/') orelse url.len ..]);
        hash.update("\n");
        hash.update(html);
        const focus = self.engine.dom().activeElement();
        hash.update(std.mem.asBytes(&std.mem.nativeToLittle(u64, if (focus) |id| @as(u64, id) + 1 else 0)));
        return std.fmt.bytesToHex(hash.finalResult(), .lower);
    }

    /// Applies one window event. `seen` is the last frame confirmed on the
    /// desktop when the event was made. A new press must have been made on the
    /// current page. Its press then remembers that page. The rest of the
    /// gesture may follow what the gesture itself changed, but once anything
    /// else changed the page, the press is dead until it is made again, however
    /// often the new page has been confirmed since:
    /// - A button acts on its release. Pointer moves belong to it.
    /// - A held key acts when it repeats, and Space also on its release.
    /// - The release of any other key acts on nothing. It only has to find a
    ///   page that nobody but the person changed, so fast typing, where keys
    ///   overlap, and Shift work.
    pub fn window(self: *Session, seen: ?Stamp, event: keys.Event) !Refusal {
        self.begin();
        const now = try self.stamp();
        self.expire(now);
        const hidden = try self.check(now);
        const step = historyStep(event);
        const refusal: Refusal = self.admit(now, seen != null and seen.?.eql(now), event) orelse blk: {
            if (hidden == null or step != 0) break :blk null;
            // Its press must not act later, should the page recover.
            switch (event) {
                .key_down => |key| self.held_keys[key.vk] = .refused,
                .pointer_up => |press| self.forgetButton(press.button),
                .key_up => |key| if (key.vk == keys.vk.space) self.disarmSpace(),
                else => {},
            }
            break :blk page_not_displayable;
        };
        if (refusal) |reason| {
            if (event == .key_down) self.typing = .refused;
            self.page_error = hidden;
            return reason;
        }
        var repeat = false;
        switch (event) {
            .pointer_down => |press| self.buttons.set(press.button, .press(now)),
            .key_down => |key| {
                self.typing = .{ .key = key.vk };
                repeat = self.held_keys[key.vk] == .down;
                if (!repeat) self.held_keys[key.vk] = .press(now);
            },
            else => {},
        }
        const before = self.page.beforeInput();
        // A page that cannot be shown gets no say in being left.
        if (hidden != null) {
            self.travel(step) catch |err| try self.note(err);
        } else if (deliver(self.engine, event, repeat)) |outcome| {
            if (!outcome.default_prevented and !outcome.navigated) self.travel(step) catch |err| try self.note(err);
        } else |err| try self.note(err);
        self.page.afterInput(before);
        self.follow(event, now, try self.finish());
        return null;
    }

    /// Applies one event that a person made to the page that is there now, whatever they saw when they made
    /// it: nothing that somebody types may get lost. Null when nothing was there to take it, or when it
    /// failed, which `page_error` tells.
    pub fn human(self: *Session, event: keys.Event) !?Outcome {
        self.begin();
        var repeat = false;
        switch (event) {
            .key_down => |key| {
                const hold = &self.held_keys[key.vk];
                repeat = hold.* != .up;
                hold.* = .refused;
            },
            .key_up => |key| self.held_keys[key.vk] = .up,
            else => {},
        }
        if (try self.check(try self.stamp())) |err| {
            self.page_error = err;
            return null;
        }
        const before = self.page.beforeInput();
        const outcome: ?Outcome = deliver(self.engine, event, repeat) catch |err| blk: {
            try self.note(err);
            break :blk null;
        };
        self.page.afterInput(before);
        return outcome;
    }

    /// Ends every press whose page somebody else changed. The engine forgets
    /// it too, so the page is not told that a button is still down.
    fn expire(self: *Session, now: Stamp) void {
        for (std.enums.values(keys.Button)) |button| {
            const hold = self.buttons.getPtr(button);
            if (hold.* != .down or hold.acts(now)) continue;
            hold.* = .stale;
            self.forgetButton(button);
        }
        for (&self.held_keys, 0..) |*hold, vk| {
            if (hold.* != .down) continue;
            if (!hold.down.person.eql(now) or (hold.down.armed and !hold.acts(now))) {
                hold.* = .stale;
                if (vk == keys.vk.space) self.disarmSpace();
            }
        }
    }

    /// Why the event may not be applied, or null. A release ends its press
    /// either way.
    fn admit(self: *Session, now: Stamp, current: bool, event: keys.Event) Refusal {
        switch (event) {
            .move => return if (current or self.dragging()) null else stale_frame,
            .wheel, .pointer_down => return if (current) null else stale_frame,
            .pointer_up => |press| {
                defer self.buttons.set(press.button, .up);
                return released(self.buttons.get(press.button));
            },
            .key_down => |key| {
                const hold = &self.held_keys[key.vk];
                if (current and (hold.* == .up or hold.acts(now))) return null;
                if (hold.* == .up) hold.* = .refused;
                return stale_frame;
            },
            .text => switch (self.typing) {
                .none => return if (current) null else stale_frame,
                .refused => return stale_frame,
                .key => |vk| {
                    const hold = self.held_keys[vk];
                    return if (hold == .down and hold.down.document == now.document) null else stale_frame;
                },
            },
            .key_up => |key| {
                self.typing = .none;
                defer self.held_keys[key.vk] = .up;
                return released(self.held_keys[key.vk]);
            },
        }
    }

    fn released(hold: Hold) Refusal {
        return switch (hold) {
            .up, .refused => not_pressed,
            .stale => stale_frame,
            .down => null,
        };
    }

    fn dragging(self: *const Session) bool {
        for (self.buttons.values) |hold| if (hold == .down) return true;
        return false;
    }

    fn follow(self: *Session, event: keys.Event, before: Stamp, after: Stamp) void {
        for (std.enums.values(keys.Button)) |button| self.buttons.getPtr(button).follow(switch (event) {
            .move => true,
            .pointer_down => |press| press.button == button,
            else => false,
        }, before, after);
        for (&self.held_keys, 0..) |*hold, vk| hold.follow(switch (event) {
            .key_down => |key| key.vk == vk,
            .text => self.typing == .key and self.typing.key == vk,
            else => false,
        }, before, after);
        const space = &self.held_keys[keys.vk.space];
        const armed = self.engine.state.input_states.of(.human).space_target != unarmed;
        if (space.* == .down) space.down.armed = armed;
    }

    const unarmed = (engine_mod.input.InputState{}).space_target;

    fn disarmSpace(self: *Session) void {
        self.engine.state.input_states.of(.human).space_target = unarmed;
    }

    fn forgetButton(self: *Session, button: keys.Button) void {
        const state = self.engine.state.input_states.of(.human);
        state.buttons &= ~button.mask();
        state.presses.set(button, .{});
        if (state.buttons == 0) state.suppress_compat_mouse = false;
    }

    /// The window lost the keyboard, so it is not told when keys are released.
    pub fn forgetKeys(self: *Session) void {
        self.held_keys = @splat(.up);
        self.typing = .none;
        self.disarmSpace();
    }

    /// Takes note of the presses and releases among input that was dropped.
    pub fn lose(self: *Session, lost: *const inbox.Lost) void {
        self.begin();
        // A later release of a button that is not down here does nothing.
        for (std.enums.values(keys.Button)) |button| if (lost.buttons.contains(button)) {
            self.buttons.set(button, .up);
            self.forgetButton(button);
        };
        for (&self.held_keys, lost.keys, 0..) |*hold, edge, vk| {
            if (edge == .none) continue;
            hold.* = if (edge == .down) .refused else .up;
            if (vk == keys.vk.space) self.disarmSpace();
        }
        // Whatever is typed next may belong to a press that was dropped.
        self.typing = .refused;
    }

    /// -1 for Alt+Left, 1 for Alt+Right, 0 for anything else.
    fn historyStep(event: keys.Event) i32 {
        if (event != .key_down or !std.meta.eql(event.key_down.modifiers, keys.Modifiers{ .alt = true })) return 0;
        return switch (event.key_down.vk) {
            keys.vk.left => -1,
            keys.vk.right => 1,
            else => 0,
        };
    }

    fn travel(self: *Session, step: i32) !void {
        if (step != 0) _ = try self.page.go(step);
    }

    /// Runs one agent command line. `shown` says that the current frame was
    /// read back from the desktop just now; without it nothing is applied.
    ///   {"method":"observe"}
    ///   {"method":"act","params":{"documentId","revision","nodeId","action",...}}
    pub fn agent(self: *Session, line: []const u8, shown: bool) !AgentResult {
        self.begin();
        const parsed = std.json.parseFromSlice(Command, self.gpa, line, .{}) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return .{ .refusal = "invalid_command" },
        };
        defer parsed.deinit();
        const Method = enum { observe, act };
        const method = std.meta.stringToEnum(Method, parsed.value.method) orelse return .{ .refusal = "invalid_command" };
        const operation = @tagName(method);
        if (!shown) return .{ .operation = operation, .refusal = frame_not_visible };
        if (try self.check(try self.stamp())) |err| {
            self.page_error = err;
            return .{ .operation = operation, .refusal = page_not_displayable };
        }
        switch (method) {
            .observe => {
                const raw = engine_mod.agent.observeJson(self.engine, self.gpa, 0) catch |err| {
                    try self.note(err);
                    return .{ .operation = operation, .refusal = action_failed };
                };
                defer self.gpa.free(raw);
                return .{ .operation = operation, .page = try validUtf8(self.gpa, raw) };
            },
            .act => {
                const params: ?std.json.ObjectMap = if (parsed.value.params) |value| (if (value == .object) value.object else null) else null;
                const request = switch (engine_mod.agent.parseAct(params, 0)) {
                    .invalid => |message| return .{ .operation = operation, .refusal = message },
                    .ok => |request| request,
                };
                const before = self.page.beforeInput();
                const result: AgentResult = if (engine_mod.agent.act(self.engine, request)) |done| switch (done) {
                    .refused => |reason| return .{ .operation = operation, .refusal = @tagName(reason) },
                    .performed => |outcome| .{ .operation = operation, .outcome = outcome },
                } else |err| blk: {
                    try self.note(err);
                    break :blk .{ .operation = operation, .refusal = action_failed };
                };
                self.page.afterInput(before);
                _ = try self.finish();
                return result;
            },
        }
    }

    /// Lets the page do what is due: timers, answers of servers, and the documents it goes on to. A script
    /// that has to come from a server before the page goes on holds this up.
    pub fn tick(self: *Session) !void {
        self.begin();
        _ = try self.advance(max_tick_ms);
        // The page keeps it until the next navigation, but it is told once.
        self.navigation_error = self.page.navigation_error;
        self.page.navigation_error = null;
        _ = try self.finish();
    }

    /// The same without a look at the page after it, for about so long. For how many milliseconds nothing
    /// more is due, or null when only an answer can bring more.
    pub fn advance(self: *Session, budget_ms: i64) !?u64 {
        const began = std.Io.Timestamp.now(self.io, .awake);
        while (true) {
            const due_ms = self.page.step() catch |err| blk: {
                if (err == error.Canceled) return err;
                try self.note(err);
                break :blk null;
            };
            if (due_ms == null or due_ms.? > 0 or began.untilNow(self.io, .awake).toMilliseconds() >= budget_ms) return due_ms;
        }
    }

    /// One client pixel is one page pixel at every display scale. A page is
    /// never larger than `max_viewport`; the rest of a larger window is empty.
    pub fn resize(self: *Session, width: u32, height: u32) !void {
        if (width == 0 or height == 0) return error.InvalidViewport;
        self.begin();
        self.engine.setViewport(@min(width, max_viewport), @min(height, max_viewport)) catch |err| try self.note(err);
        _ = try self.finish();
    }
};

/// Gives an engine one event of a person.
pub fn deliver(engine: *engine_mod.BrowserEngine, event: keys.Event, repeat: bool) !Outcome {
    return switch (event) {
        .move => |move| try engine.dispatchMouseInput(.{
            .kind = .moved,
            .x = @floatFromInt(move.at.x),
            .y = @floatFromInt(move.at.y),
            .button = .none,
            .modifiers = move.modifiers,
        }, .human),
        .wheel => |turn| try engine.dispatchMouseInput(.{
            .kind = .wheel,
            .x = @floatFromInt(turn.at.x),
            .y = @floatFromInt(turn.at.y),
            .button = .none,
            .delta_x = turn.pixels()[0],
            .delta_y = turn.pixels()[1],
            .modifiers = turn.modifiers,
        }, .human),
        .pointer_down, .pointer_up => |press, tag| try engine.dispatchMouseInput(.{
            .kind = if (tag == .pointer_down) .pressed else .released,
            .x = @floatFromInt(press.at.x),
            .y = @floatFromInt(press.at.y),
            .button = press.button,
            .click_count = press.clicks,
            .modifiers = press.modifiers,
        }, .human),
        .key_down => |key| try engine.dispatchKeyInput(.{
            // Enter types no character of its own here, so its press
            // carries the text. Other keys send theirs separately.
            .kind = if (key.vk == keys.vk.enter) .key_down else .raw_key_down,
            .key = key.name(),
            .code = engine_mod.input.codeForKey(key.name()),
            .text = if (key.vk == keys.vk.enter) "\r" else "",
            .modifiers = key.modifiers,
            .repeat = repeat,
        }, .human),
        .text => |character| try engine.dispatchKeyInput(.{
            .kind = .char,
            .key = character.slice(),
            .code = engine_mod.input.codeForKey(character.slice()),
            .text = character.slice(),
        }, .human),
        .key_up => |key| try engine.dispatchKeyInput(.{
            .kind = .key_up,
            .key = key.name(),
            .code = engine_mod.input.codeForKey(key.name()),
            .modifiers = key.modifiers,
        }, .human),
    };
}

/// What is in a field of a form. The caller frees it.
pub fn valueOf(gpa: std.mem.Allocator, doc: *const dom_runtime.Dom, field: dom_runtime.NodeId) ![]u8 {
    return dom_runtime.forms.getValue(doc, gpa, field);
}

/// Page text can hold any bytes, but a line of output is UTF-8. The caller
/// frees the result.
pub fn validUtf8(gpa: std.mem.Allocator, bytes: []const u8) ![]u8 {
    return std.fmt.allocPrint(gpa, "{f}", .{std.unicode.fmtUtf8(bytes)});
}
