//! Shows one engine session in a Windows desktop window.
//!   zig-browser-window URL [MAX_SECONDS]
//! Burin's Win32 host paints with GDI, so this shows desktop pixels, not GPU
//! rendering. Window input arrives from Windows; agent commands arrive on
//! stdin, one JSON object per line. One actor thread owns the session and
//! applies both. Standard output has one JSON object per line.
const std = @import("std");
const desktop = @import("desktop");
const session_mod = @import("session");
const win32 = desktop.win32;
const gate = session_mod.gate;
const inbox = session_mod.inbox;
const keys = session_mod.keys;

const Config = extern struct {
    title: [*:0]const u8,
    width: u32,
    height: u32,
    backdrop: c_int = 0,
    dark_mode: c_int = 0,
    light_dismiss: c_int = 0,
    solid_tint: u32 = 0xffffffff,
    acrylic_tint: u32 = 0xffffffff,
    timer_ms: u32 = 16,
    user_data: *Shared,
};
const Callbacks = extern struct {
    on_frame: *const fn (*Shared, u32, [*]gate.Pixel, u32, u32, f32, c_int, c_int) callconv(.c) void,
    on_input: *const fn (*Shared, u32, u8, u8, f32, f32, f32, f32, u32, ?[*]const u8, u8) callconv(.c) void,
    on_tray: ?*const anyopaque = null,
    on_hotkey: ?*const anyopaque = null,
    on_backdrop: ?*const anyopaque = null,
};
extern fn burin_win32_create_surface_window(u32, *const Config) c_int;
extern fn burin_win32_get_surface_hwnd(u32) ?win32.HWND;
extern fn burin_win32_run(*const Config, *const Callbacks) c_int;

const surface = 1;
const start_width = 480;
const start_height = 360;
const Size = struct { width: u32, height: u32 };

const Command = union(enum) {
    line: struct { bytes: [4096]u8, len: usize },
    /// Null is the normal end of input.
    closed: ?anyerror,
};

const Shared = struct {
    io: std.Io,
    hwnd: win32.HWND = undefined,
    /// Agent commands. When it is full, the reader waits, not the window.
    commands: std.Io.Queue(Command),
    slots: [16]Command = undefined,
    lock: std.Io.Mutex = .init,
    // Guarded by lock: the UI thread paints and stamps, the actor publishes.
    gate: gate.Gate = .{},
    pixels: []gate.Pixel = &.{},
    client: ?Size = null,
    inbox: inbox.Inbox = .{},
    fault: ?anyerror = null,
    // UI thread only.
    press: keys.KeyPress = .{},
    clicks: keys.Clicks = .{},
    typed: [256]keys.Character = @splat(.{}),
    // Written by the actor before it closes the window.
    failure: ?anyerror = null,

    fn fail(self: *Shared, err: anyerror) void {
        self.lock.lockUncancelable(self.io);
        defer self.lock.unlock(self.io);
        if (self.fault == null) self.fault = err;
    }
};

/// The part of the client area that the page fills.
fn pageSize(client: Size) Size {
    return .{ .width = @min(client.width, session_mod.max_viewport), .height = @min(client.height, session_mod.max_viewport) };
}

fn onFrame(s: *Shared, id: u32, out: [*]gate.Pixel, width: u32, height: u32, _: f32, _: c_int, _: c_int) callconv(.c) void {
    if (id != surface) return;
    s.lock.lockUncancelable(s.io);
    defer s.lock.unlock(s.io);
    s.client = .{ .width = width, .height = height };
    const target = out[0 .. @as(usize, width) * height];
    const page = pageSize(s.client.?);
    const stamp = s.gate.newest;
    const ready = stamp != null and stamp.?.width == page.width and stamp.?.height == page.height;
    if (!ready or !std.meta.eql(page, s.client.?)) @memset(target, .{ 255, 255, 255, 255 });
    // Otherwise the page has not been laid out for this size yet.
    if (!ready) return;
    for (0..page.height) |row| @memcpy(target[row * width ..][0..page.width], s.pixels[row * page.width ..][0..page.width]);
    s.gate.paint();
}

fn onInput(s: *Shared, id: u32, kind: u8, detail: u8, _: f32, _: f32, _: f32, notches: f32, key: u32, text: ?[*]const u8, text_len: u8) callconv(.c) void {
    if (id != surface) return;
    const origin = s.press.origin(kind, .{
        .injected = win32.GetMessageExtraInfo() == win32.input_tag,
        .made_ms = @bitCast(win32.GetMessageTime()),
    });
    if (kind == keys.kind.key_down and key < s.typed.len) s.typed[key] = .fromUtf16(desktop.typedUnit(s.hwnd));
    const corner = win32.clientOrigin(s.hwnd) catch |err| return s.fail(err);
    var event = keys.translate(.{
        .kind = kind,
        .button_or_mods = detail,
        .held = desktop.heldModifiers(),
        .at = .fromScreen(desktop.messagePosition(), corner.x, corner.y),
        .notches = notches,
        .vk = key,
        .character = if (key < s.typed.len) s.typed[key] else .{},
        .text = if (text) |bytes| bytes[0..text_len] else "",
    }) orelse return;
    switch (event) {
        .pointer_down => |*press| {
            const reach = desktop.clickReach();
            press.clicks = s.clicks.down(press.*, origin.made_ms, reach.within_ms, reach.x, reach.y);
        },
        .pointer_up => |*press| press.clicks = s.clicks.up(press.button),
        else => {},
    }

    s.lock.lockUncancelable(s.io);
    defer s.lock.unlock(s.io);
    s.inbox.put(.{ .seen = s.gate.seenAt(origin.made_ms), .event = event, .injected = origin.injected });
}

fn readAgent(s: *Shared) void {
    var buffer: [4097]u8 = undefined;
    var reader = std.Io.File.stdin().readerStreaming(s.io, &buffer);
    const ended: ?anyerror = while (true) {
        const next = reader.interface.takeDelimiter('\n') catch |err| break if (err == error.ReadFailed) reader.err orelse err else err;
        const line = next orelse break null;
        var command: Command = .{ .line = .{ .bytes = undefined, .len = line.len } };
        if (line.len > command.line.bytes.len) break error.StreamTooLong;
        @memcpy(command.line.bytes[0..line.len], line);
        s.commands.putOneUncancelable(s.io, command) catch return;
    };
    s.commands.putOneUncancelable(s.io, .{ .closed = ended }) catch return;
}

/// A person copies to and from Windows. An agent has a clipboard of its own.
const Clipboard = struct {
    window: win32.HWND,
    gpa: std.mem.Allocator,
    agent: []u8 = &.{},

    fn read(ctx: *anyopaque, allocator: std.mem.Allocator, origin: session_mod.InputOrigin) anyerror!?[]u8 {
        const self: *Clipboard = @ptrCast(@alignCast(ctx));
        if (origin == .human) return desktop.clipboard.read(self.window, allocator);
        return if (self.agent.len > 0) try allocator.dupe(u8, self.agent) else null;
    }

    fn write(ctx: *anyopaque, text: []const u8, origin: session_mod.InputOrigin) anyerror!void {
        const self: *Clipboard = @ptrCast(@alignCast(ctx));
        if (origin == .human) return desktop.clipboard.write(self.window, self.gpa, text);
        const copy = try self.gpa.dupe(u8, text);
        self.gpa.free(self.agent);
        self.agent = copy;
    }
};

/// JSON the engine wrote.
const Raw = struct {
    bytes: []const u8,

    pub fn jsonStringify(self: Raw, writer: anytype) !void {
        try writer.print("{s}", .{self.bytes});
    }
};

const Actor = struct {
    s: *Shared,
    gpa: std.mem.Allocator,
    session: *session_mod.Session,
    out: *std.Io.Writer,
    frame_sha256: [64]u8 = undefined,
    published: ?gate.Stamp = null,
    page_error: ?anyerror = null,
    captures: u32 = 0,

    fn write(self: *Actor, line: anytype) !void {
        try std.json.Stringify.value(line, .{}, self.out);
        try self.out.writeByte('\n');
        try self.out.flush();
    }

    /// Hands the current page to the window unless it already has it. Returns
    /// whether the page was new.
    fn publish(self: *Actor) !bool {
        const stamp = try self.session.stamp();
        if (self.published != null and self.published.?.eql(stamp)) return false;
        const pixels = try self.session.render();
        self.frame_sha256 = hash(pixels);
        self.published = stamp;
        self.captures = 0;
        self.s.lock.lockUncancelable(self.s.io);
        defer self.s.lock.unlock(self.s.io);
        self.gpa.free(self.s.pixels);
        self.s.pixels = pixels;
        self.s.gate.publish(stamp);
        return true;
    }

    fn waiting(self: *Actor) bool {
        self.s.lock.lockUncancelable(self.s.io);
        defer self.s.lock.unlock(self.s.io);
        return self.s.gate.waiting();
    }

    /// Reads the desktop now and reports whether it shows the newest frame.
    /// Only this thread replaces that frame, so the source bytes cannot change
    /// between the desktop read and the comparison.
    fn visible(self: *Actor) !bool {
        self.s.lock.lockUncancelable(self.s.io);
        const painted = self.s.gate.painted;
        self.s.lock.unlock(self.s.io);
        const stamp = painted orelse return false;
        const first = self.waiting();
        const captured = try self.gpa.alloc(gate.Pixel, stamp.pixels());
        defer self.gpa.free(captured);
        self.captures += 1;
        desktop.capturePage(self.s.hwnd, stamp.width, stamp.height, session_mod.max_viewport, captured) catch |err| switch (err) {
            // Minimized or resized since that frame was made, or Windows does
            // not let anybody read the desktop, for example while it is locked.
            error.CaptureSize, error.CaptureFailed => return false,
            else => return err,
        };
        const now_ms = win32.GetTickCount();
        self.s.lock.lockUncancelable(self.s.io);
        const matched = self.s.gate.confirm(self.s.pixels, captured, now_ms);
        self.s.lock.unlock(self.s.io);
        if (matched and first) try self.write(.{
            .kind = "shown",
            .document = stamp.document,
            .revision = stamp.revision,
            .width = stamp.width,
            .height = stamp.height,
            .capture_sha256 = &hash(captured),
            .captures = self.captures,
        });
        return matched;
    }

    fn writeConsole(self: *Actor) !void {
        const ring = self.session.engine.consoleRing();
        for (0..ring.len()) |index| {
            const entry = ring.get(index).?;
            const message = try session_mod.validUtf8(self.gpa, entry.message);
            defer self.gpa.free(message);
            try self.write(.{ .kind = "console", .level = entry.level.label(), .message = message });
        }
        self.session.engine.clearConsole();
    }

    fn record(self: *Actor, operation: []const u8, origin: []const u8, result: session_mod.AgentResult) !void {
        try self.writeConsole();
        self.page_error = self.session.page_error;
        const stamp = self.published.?;
        const url = try session_mod.validUtf8(self.gpa, self.session.engine.currentUrl());
        defer self.gpa.free(url);
        // A document can be too large to write out.
        const document_sha256: ?[64]u8 = self.session.documentSha256() catch |err| if (err == error.OutOfMemory) return err else null;
        try self.write(.{
            .kind = "state",
            .operation = operation,
            .origin = origin,
            .refusal = result.refusal,
            .navigation_error = if (self.session.navigation_error) |err| @errorName(err) else null,
            .page_error = if (self.session.page_error) |err| @errorName(err) else null,
            .document = stamp.document,
            .revision = stamp.revision,
            .width = stamp.width,
            .height = stamp.height,
            .url = url,
            .document_sha256 = if (document_sha256) |*digest| @as([]const u8, digest) else null,
            .frame_sha256 = &self.frame_sha256,
            .outcome = result.outcome,
            .page = if (result.page) |bytes| Raw{ .bytes = bytes } else null,
        });
    }

    fn applyWindow(self: *Actor, input: inbox.Input) !void {
        const refusal = try self.session.window(input.seen, input.event);
        const changed = try self.publish();
        // A pointer that only passes over the page is not worth a line.
        if (input.event == .move and !changed and !self.failedNews()) return;
        try self.record(@tagName(input.event), keys.originLabel(input.injected), .{ .refusal = refusal });
    }

    /// The last operation failed in a way that no line has told yet.
    fn failedNews(self: *Actor) bool {
        return self.session.navigation_error != null or
            (self.session.page_error != null and !std.meta.eql(self.session.page_error, self.page_error));
    }

    fn dropped(self: *Actor, lost: *const inbox.Lost) !void {
        self.session.lose(lost);
        try self.write(.{ .kind = "dropped", .refusal = "input_queue_full", .inputs = lost.count });
    }

    fn obey(self: *Actor, item: Command) !bool {
        switch (item) {
            .closed => |failure| return failure orelse false,
            .line => |line| {
                // Checked just before applying; a cover that arrives in between is missed.
                const result = try self.session.agent(line.bytes[0..line.len], try self.visible());
                defer if (result.page) |page| self.gpa.free(page);
                _ = try self.publish();
                try self.record(result.operation, "agent", result);
            },
        }
        return true;
    }

    fn run(self: *Actor) !void {
        _ = try self.publish();
        try self.record("initial", "program", .{});
        var ticked = std.Io.Timestamp.now(self.s.io, .awake);
        while (true) {
            self.s.lock.lockUncancelable(self.s.io);
            const fault = self.s.fault;
            const client = self.s.client;
            const next = self.s.inbox.next();
            self.s.gate.refresh(win32.GetTickCount());
            self.s.lock.unlock(self.s.io);
            if (fault) |err| return err;
            if (client) |size| if (pageSize(size).width != self.published.?.width or pageSize(size).height != self.published.?.height) {
                try self.session.resize(size.width, size.height);
                _ = try self.publish();
                try self.record("resize", "window", .{});
            };
            var item: [1]Command = undefined;
            if (next) |oldest| switch (oldest) {
                .input => |input| try self.applyWindow(input),
                .lost => |lost| try self.dropped(&lost),
            } else if (try self.s.commands.getUncancelable(self.s.io, &item, 0) == 1) {
                if (!try self.obey(item[0])) return;
            } else {
                // Keys released in another window are not reported to this one.
                if (!desktop.inForeground(self.s.hwnd)) self.session.forgetKeys();
                self.s.lock.lockUncancelable(self.s.io);
                const move = self.s.inbox.takeMove();
                self.s.lock.unlock(self.s.io);
                if (move) |input| try self.applyWindow(input) else try std.Io.sleep(self.s.io, .fromMilliseconds(2), .awake);
            }
            const elapsed = ticked.untilNow(self.s.io, .awake).toMilliseconds();
            if (elapsed >= 10) {
                ticked = ticked.addDuration(.fromMilliseconds(elapsed));
                try self.session.tick(@intCast(elapsed));
                const changed = try self.publish();
                if (changed or self.failedNews()) try self.record("timer", "page", .{});
            }
            if (self.waiting()) _ = try self.visible();
        }
    }
};

fn hash(pixels: []const gate.Pixel) [64]u8 {
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(std.mem.sliceAsBytes(pixels), &digest, .{});
    return std.fmt.bytesToHex(digest, .lower);
}

fn actorThread(actor: *Actor) void {
    actor.run() catch |err| {
        actor.s.failure = err;
    };
    _ = win32.PostMessageW(actor.s.hwnd, win32.wm_close, 0, 0);
}

fn endAfter(io: std.Io, seconds: i64) void {
    std.Io.sleep(io, .fromSeconds(seconds), .awake) catch return;
    std.process.exit(3);
}

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (args.len != 2 and args.len != 3) return error.ExpectedLoopbackUrl;
    if (args.len == 3) {
        const limit = try std.Thread.spawn(.{}, endAfter, .{ init.io, try std.fmt.parseInt(u31, args[2], 10) });
        limit.detach();
    }
    var zone_name: [desktop.max_zone_name]u8 = undefined;
    const zone = try desktop.localZone(&zone_name);
    const fonts = try session_mod.InstalledFonts.create(init.gpa, init.io);
    defer fonts.destroy();
    var session: session_mod.Session = try .init(init.gpa, init.io, args[1], start_width, start_height, .{
        .time_zone = .{ .offset_minutes = zone.offset_minutes, .name = zone.name },
        .fonts = &fonts.library,
        .clock = session_mod.realClock(&init.io),
    });
    defer session.deinit();
    var out_buffer: [8192]u8 = undefined;
    var output = std.Io.File.stdout().writerStreaming(init.io, &out_buffer);

    // Never freed: the stdin thread uses it until the process ends.
    const shared = try std.heap.page_allocator.create(Shared);
    shared.* = .{ .io = init.io, .commands = undefined };
    shared.commands = .init(&shared.slots);

    // Client pixels are then physical pixels at every scale.
    win32.usePhysicalPixels();
    const config: Config = .{ .title = "zig-browser", .width = start_width, .height = start_height, .user_data = shared };
    if (burin_win32_create_surface_window(surface, &config) != 1) return error.WindowNotCreated;
    shared.hwnd = burin_win32_get_surface_hwnd(surface) orelse return error.WindowNotCreated;
    desktop.squareCorners(shared.hwnd);
    try desktop.setClientSize(shared.hwnd, start_width, start_height);

    var clipboard: Clipboard = .{ .window = shared.hwnd, .gpa = init.gpa };
    session.engine.state.options.clipboard = .{ .ctx = &clipboard, .read = Clipboard.read, .write = Clipboard.write };
    var actor: Actor = .{ .s = shared, .gpa = init.gpa, .session = &session, .out = &output.interface };
    try actor.write(.{
        .kind = "window",
        .hwnd = @intFromPtr(shared.hwnd),
        .dpi = win32.GetDpiForWindow(shared.hwnd),
        .presentation = "GDI paint, screen capture compared byte for byte",
    });
    const agent_thread = try std.Thread.spawn(.{}, readAgent, .{shared});
    agent_thread.detach();
    const actor_thread = try std.Thread.spawn(.{}, actorThread, .{&actor});
    const host_status = burin_win32_run(&config, &.{ .on_frame = onFrame, .on_input = onInput });
    // Closing the window by hand ends the actor too.
    shared.fail(error.WindowClosed);
    actor_thread.join();
    if (shared.failure == null and host_status != 0) shared.failure = error.WindowHostFailed;
    if (shared.failure) |err| actor.write(.{ .kind = "failed", .@"error" = @errorName(err) }) catch {};
    // The stdin reader may still be blocked on a live pipe.
    std.process.exit(if (shared.failure == null) 0 else 1);
}
