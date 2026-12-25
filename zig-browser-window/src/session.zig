//! The one engine session behind a window. Window input and an agent's commands
//! both end here, and both go through the engine's own input path. Window input
//! takes the engine's `.human` route, whoever or whatever made it. "Person" in
//! this file means that route, not a known human. Host-neutral: it needs no
//! window.
const std = @import("std");
const engine_mod = @import("engine");
const net = @import("net");
pub const gate = @import("gate.zig");
pub const inbox = @import("inbox.zig");
pub const keys = @import("keys.zig");
pub const InputOrigin = engine_mod.input.Origin;
pub const InstalledFonts = engine_mod.InstalledFonts;

const Stamp = gate.Stamp;
const Sha256 = std.crypto.hash.sha2.Sha256;

/// The engine lays out no page wider or taller than this many pixels.
pub const max_viewport = engine_mod.engine.max_viewport_dim;
const max_page_bytes = 4 * 1024 * 1024;
const fetch_timeout_ms = 5_000;
/// Pages loaded for one action, when each sends the user on while it loads.
const max_chained_loads = 8;
/// A page clock further ahead than this was set back by the user.
const max_ahead_ms = 1_000;
/// What Chromium scrolls for one wheel notch at the Windows default setting.
const pixels_per_notch = 100;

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

pub const Session = struct {
    gpa: std.mem.Allocator,
    io: std.Io,
    engine: engine_mod.BrowserEngine,
    buttons: std.EnumArray(keys.Button, Hold) = .initFill(.up),
    held_keys: [256]Hold = @splat(.up),
    /// The key press that the next typed character belongs to.
    typing: union(enum) { none, refused, key: u8 } = .none,
    /// Why the last operation did not reach the page it asked for.
    navigation_error: ?anyerror = null,
    /// Why the current page cannot be shown, or what failed inside the engine
    /// during the last operation.
    page_error: ?anyerror = null,
    /// The last page that could not be shown, so that it is not tried again.
    broken: ?struct { stamp: Stamp, err: anyerror } = null,
    /// Time spent on loading the current document, before it had any timers.
    loading_ms: u64 = 0,

    pub const Host = struct {
        time_zone: engine_mod.engine.TimeZone = .{},
        /// They must outlive the session.
        fonts: ?*engine_mod.FontLibrary = null,
    };

    pub fn init(gpa: std.mem.Allocator, io: std.Io, url: []const u8, width: u32, height: u32, host: Host) !Session {
        var self: Session = .{ .gpa = gpa, .io = io, .engine = try .init(gpa, .{
            .viewport_width = width,
            .viewport_height = height,
            .fonts = host.fonts,
            .time_zone = host.time_zone,
            .initial_epoch_ms = std.Io.Timestamp.now(io, .real).toMilliseconds(),
        }) };
        errdefer self.engine.deinit();
        try self.load(url, .GET, "", null);
        try self.settle(0);
        self.loading_ms = 0;
        return self;
    }

    pub fn deinit(self: *Session) void {
        self.engine.deinit();
        self.* = undefined;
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
        const now = try self.stamp();
        if (try self.check(now) == null) {
            if (self.engine.renderRgba(self.gpa)) |bytes| {
                const pixels = std.mem.bytesAsSlice(gate.Pixel, bytes);
                for (pixels) |*pixel| std.mem.swap(u8, &pixel[0], &pixel[2]);
                return @alignCast(pixels);
            } else |err| {
                if (err == error.OutOfMemory) return error.OutOfMemory;
                self.broken = .{ .stamp = now, .err = err };
            }
        }
        self.page_error = self.broken.?.err;
        const blank = try self.gpa.alloc(gate.Pixel, now.pixels());
        @memset(blank, @splat(255));
        return blank;
    }

    /// Why the page cannot be laid out, or null.
    fn check(self: *Session, now: Stamp) !?anyerror {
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
        // A page that cannot be shown gets no say in being left.
        const result = if (hidden != null) self.travel(step) else self.dispatch(event, repeat);
        result catch |err| try self.note(err);
        try self.settle(now.document);
        self.follow(event, now, try self.finish());
        return null;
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
        if (step != 0) _ = try self.engine.go(step);
    }

    fn dispatch(self: *Session, event: keys.Event, repeat: bool) !void {
        const engine = &self.engine;
        switch (event) {
            .move => |move| _ = try engine.dispatchMouseInput(.{
                .kind = .moved,
                .x = @floatFromInt(move.at.x),
                .y = @floatFromInt(move.at.y),
                .button = .none,
                .modifiers = move.modifiers,
            }, .human),
            .wheel => |turn| _ = try engine.dispatchMouseInput(.{
                .kind = .wheel,
                .x = @floatFromInt(turn.at.x),
                .y = @floatFromInt(turn.at.y),
                .button = .none,
                .delta_y = -turn.notches * pixels_per_notch,
                .modifiers = turn.modifiers,
            }, .human),
            .pointer_down, .pointer_up => |press, tag| _ = try engine.dispatchMouseInput(.{
                .kind = if (tag == .pointer_down) .pressed else .released,
                .x = @floatFromInt(press.at.x),
                .y = @floatFromInt(press.at.y),
                .button = press.button,
                .click_count = press.clicks,
                .modifiers = press.modifiers,
            }, .human),
            .key_down => |key| {
                const outcome = try engine.dispatchKeyInput(.{
                    // Enter types no character of its own here, so its press
                    // carries the text. Other keys send theirs separately.
                    .kind = if (key.vk == keys.vk.enter) .key_down else .raw_key_down,
                    .key = key.name(),
                    .code = engine_mod.input.codeForKey(key.name()),
                    .text = if (key.vk == keys.vk.enter) "\r" else "",
                    .modifiers = key.modifiers,
                    .repeat = repeat,
                }, .human);
                if (!outcome.default_prevented and !outcome.navigated) try self.travel(historyStep(event));
            },
            .text => |character| _ = try engine.dispatchKeyInput(.{
                .kind = .char,
                .key = character.slice(),
                .code = engine_mod.input.codeForKey(character.slice()),
                .text = character.slice(),
            }, .human),
            .key_up => |key| _ = try engine.dispatchKeyInput(.{
                .kind = .key_up,
                .key = key.name(),
                .code = engine_mod.input.codeForKey(key.name()),
                .modifiers = key.modifiers,
            }, .human),
        }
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
                const raw = engine_mod.agent.observeJson(&self.engine, self.gpa) catch |err| {
                    try self.note(err);
                    return .{ .operation = operation, .refusal = action_failed };
                };
                defer self.gpa.free(raw);
                return .{ .operation = operation, .page = try validUtf8(self.gpa, raw) };
            },
            .act => {
                const params: ?std.json.ObjectMap = if (parsed.value.params) |value| (if (value == .object) value.object else null) else null;
                const request = switch (engine_mod.agent.parseAct(params)) {
                    .invalid => |message| return .{ .operation = operation, .refusal = message },
                    .ok => |request| request,
                };
                const document = self.engine.documentId();
                const result: AgentResult = if (engine_mod.agent.act(&self.engine, request)) |done| switch (done) {
                    .refused => |reason| return .{ .operation = operation, .refusal = @tagName(reason) },
                    .performed => |outcome| .{ .operation = operation, .outcome = outcome },
                } else |err| blk: {
                    try self.note(err);
                    break :blk .{ .operation = operation, .refusal = action_failed };
                };
                try self.settle(document);
                _ = try self.finish();
                return result;
            },
        }
    }

    /// Lets page timers run for the time that really passed. What was spent on
    /// loading the current document is not its time.
    pub fn tick(self: *Session, elapsed_ms: u64) !void {
        self.begin();
        const document = self.engine.documentId();
        const own_ms = elapsed_ms -| self.loading_ms;
        self.loading_ms = 0;
        // The page has the real time again when the timers are done.
        const real_ms = std.Io.Timestamp.now(self.io, .real).toMilliseconds() -| std.math.lossyCast(i64, own_ms);
        const page_ms = self.engine.epochMs();
        // Two clocks never round alike. That must not make time run backwards.
        if (real_ms > page_ms or real_ms < page_ms -| max_ahead_ms) self.engine.setEpochMs(real_ms) catch |err| try self.note(err);
        if (self.engine.tickTimers(own_ms)) |_| {} else |err| try self.note(err);
        try self.settle(document);
        _ = try self.finish();
    }

    /// One client pixel is one page pixel at every display scale. A page is
    /// never larger than `max_viewport`; the rest of a larger window is empty.
    pub fn resize(self: *Session, width: u32, height: u32) !void {
        if (width == 0 or height == 0) return error.InvalidViewport;
        self.begin();
        const document = self.engine.documentId();
        self.layOut(@min(width, max_viewport), @min(height, max_viewport)) catch |err| try self.note(err);
        try self.settle(document);
        _ = try self.finish();
    }

    fn layOut(self: *Session, width: u32, height: u32) !void {
        const st = self.engine.state;
        st.options.viewport_width = width;
        st.options.viewport_height = height;
        st.layout_dirty = true;
        const page = try self.engine.ensureLayout();
        // The new layout may allow less scrolling than before.
        if (page.tree.nodes.items.len > 0) {
            st.scroll_x = page.tree.nodes.items[0].scroll_x;
            st.scroll_y = page.tree.nodes.items[0].scroll_y;
        }
        try st.bridge.dispatchWindowEvent("resize", null);
        try self.engine.flushPendingNavigation();
    }

    /// The engine loads no documents itself. It leaves behind the address or
    /// form submission it could not load, and this fetches it. `before` is the
    /// document displayed before the action.
    fn settle(self: *Session, before: u64) !void {
        for (0..max_chained_loads + 1) |loaded| {
            var next = self.engine.takeUnloadedNavigation() orelse return;
            defer next.deinit(self.gpa);
            if (loaded == max_chained_loads) {
                self.navigation_error = error.TooManyRedirects;
                return;
            }
            const passing = self.engine.documentId() != before;
            self.followOn(&next, passing) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                // The person stays on the page they had.
                else => {
                    self.navigation_error = err;
                    return;
                },
            };
        }
    }

    /// `passing` says that the page asking for this was itself only just
    /// loaded. It leaves no history entry, as in Chrome.
    fn followOn(self: *Session, next: *const engine_mod.SubmissionRecord, passing: bool) !void {
        try self.load(next.url, if (next.method == .POST) .POST else .GET, next.body, next.content_type);
        if (passing) try self.engine.dropPreviousHistoryEntry();
    }

    /// Only pages on 127.0.0.1 are loaded, and redirects are refused.
    fn load(self: *Session, url: []const u8, method: net.client.Method, body: []const u8, content_type: ?[]const u8) !void {
        const began = std.Io.Timestamp.now(self.io, .awake);
        for (url) |byte| if (byte <= ' ' or byte == 0x7f) return error.InvalidUrl;
        const target = try net.client.ParsedUrl.parse(url);
        if (target.scheme != .http or !std.mem.eql(u8, target.host(), "127.0.0.1")) return error.NotLoopback;
        var response = try net.client.fetch(self.gpa, self.io, url, .{
            .method = method,
            .body = body,
            .content_type = content_type,
            .max_redirects = 0,
            .max_response_bytes = max_page_bytes,
            .timeout_ms = fetch_timeout_ms,
        });
        defer response.deinit();
        if (response.status != 200) return error.UnexpectedStatus;
        if (!std.mem.eql(u8, response.content_type.mime(), "text/html")) return error.UnexpectedContentType;
        // The new page starts when it has arrived. The one before it keeps its time if it stays.
        const before_ms = self.engine.epochMs();
        const arrived_ms = before_ms +| @max(0, began.untilNow(self.io, .awake).toMilliseconds());
        const headers: engine_mod.ResponseHeaders = .{ .content_security_policy = response.content_security_policy };
        try self.rehearse(url, response.body, headers, arrived_ms);
        try self.engine.setEpochMs(arrived_ms);
        errdefer self.engine.setEpochMs(before_ms) catch {};
        try self.engine.navigateHtmlWithHeaders(url, response.body, headers);
        self.loading_ms += @intCast(@max(0, began.untilNow(self.io, .awake).toMilliseconds()));
    }

    /// Loads and paints the page in an engine of its own first. Loading it
    /// destroys the page before it, so afterwards it would be too late to find
    /// out that it cannot be shown. Its scripts see a copy of the storage and
    /// cookies, so they do nothing here that lasts.
    fn rehearse(self: *Session, url: []const u8, html: []const u8, headers: engine_mod.ResponseHeaders, epoch_ms: i64) !void {
        var options = self.engine.state.options;
        options.initial_epoch_ms = epoch_ms;
        var trial: engine_mod.BrowserEngine = try .init(self.gpa, options);
        defer trial.deinit();
        const profile = try self.engine.exportProfileSnapshot(self.gpa);
        defer self.gpa.free(profile);
        try trial.importProfileSnapshot(profile);
        try trial.navigateHtmlWithHeaders(url, html, headers);
        if (trial.takeUnloadedNavigation()) |next| {
            // It only sends the user on.
            var gone = next;
            return gone.deinit(self.gpa);
        }
        self.gpa.free(try trial.renderRgba(self.gpa));
    }
};

/// Page text can hold any bytes, but a line of output is UTF-8. The caller
/// frees the result.
pub fn validUtf8(gpa: std.mem.Allocator, bytes: []const u8) ![]u8 {
    return std.fmt.allocPrint(gpa, "{f}", .{std.unicode.fmtUtf8(bytes)});
}
