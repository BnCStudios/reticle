//! One page in a window that an agent and the desktop share.
//! Window input arrives from the system; agent commands arrive on stdin, one JSON object per line. One
//! actor thread owns the session and applies both. Standard output has one JSON object per line.
//!
//! On Windows a frame counts as shown once it was read back from the screen. The other systems let no
//! program do that. There window input goes to the frame that the host has painted last, and every command
//! of an agent is refused, as nothing shows that the frame is visible.
const std = @import("std");
const platform = @import("platform.zig");
const session_mod = @import("session");
const gate = session_mod.gate;
const inbox = session_mod.inbox;
const keys = session_mod.keys;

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
    /// Agent commands. When it is full, the reader waits, not the window.
    commands: std.Io.Queue(Command),
    slots: [16]Command = undefined,
    lock: std.Io.Mutex = .init,
    // Guarded by lock: the UI thread paints and stamps, the actor publishes.
    gate: gate.Gate = .{},
    pixels: []gate.Pixel = &.{},
    client: ?Size = null,
    inbox: inbox.Inbox = .{},
    ending: session_mod.ending.Ending = .{},
    is_focused: bool = true,

    fn failHost(self: *Shared, err: anyerror) void {
        self.lock.lockUncancelable(self.io);
        defer self.lock.unlock(self.io);
        self.ending.failHost(err);
    }
};

/// The part of the client area that the page fills.
fn pageSize(client: Size) Size {
    return .{ .width = @min(client.width, session_mod.max_viewport), .height = @min(client.height, session_mod.max_viewport) };
}

fn onFrame(ctx: *anyopaque, frame: platform.Frame) void {
    const s: *Shared = @ptrCast(@alignCast(ctx));
    s.lock.lockUncancelable(s.io);
    defer s.lock.unlock(s.io);
    s.client = .{ .width = frame.width, .height = frame.height };
    s.is_focused = frame.is_focused;
    const page = pageSize(s.client.?);
    const stamp = s.gate.newest;
    const ready = stamp != null and stamp.?.width == page.width and stamp.?.height == page.height;
    if (!ready or !std.meta.eql(page, s.client.?)) @memset(frame.pixels, .{ 255, 255, 255, 255 });
    // Otherwise the page has not been laid out for this size yet.
    if (!ready) return;
    for (0..page.height) |row| @memcpy(frame.pixels[row * frame.width ..][0..page.width], s.pixels[row * page.width ..][0..page.width]);
    s.gate.paint();
}

fn onInput(ctx: *anyopaque, input: platform.Input) void {
    const s: *Shared = @ptrCast(@alignCast(ctx));
    s.lock.lockUncancelable(s.io);
    defer s.lock.unlock(s.io);
    s.inbox.put(.{ .seen = s.gate.seenAt(input.made_ms), .event = input.event, .injected = input.injected });
}

fn onFail(ctx: *anyopaque, err: anyerror) void {
    const s: *Shared = @ptrCast(@alignCast(ctx));
    s.failHost(err);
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

/// A person copies to and from the system. An agent has a clipboard of its own.
const Clipboard = struct {
    gpa: std.mem.Allocator,
    agent: []u8 = &.{},

    fn read(ctx: *anyopaque, allocator: std.mem.Allocator, origin: session_mod.InputOrigin) anyerror!?[]u8 {
        const self: *Clipboard = @ptrCast(@alignCast(ctx));
        if (origin == .human) return platform.readClipboard(allocator);
        return if (self.agent.len > 0) try allocator.dupe(u8, self.agent) else null;
    }

    fn write(ctx: *anyopaque, text: []const u8, origin: session_mod.InputOrigin) anyerror!void {
        const self: *Clipboard = @ptrCast(@alignCast(ctx));
        if (origin == .human) return platform.writeClipboard(self.gpa, text);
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
        platform.wake();
        return true;
    }

    fn waiting(self: *Actor) bool {
        self.s.lock.lockUncancelable(self.s.io);
        defer self.s.lock.unlock(self.s.io);
        return self.s.gate.waiting();
    }

    /// Reads the desktop now, where that is possible, and reports what that says of the newest frame.
    /// Only this thread replaces that frame, so the source bytes cannot change
    /// between the desktop read and the comparison.
    fn look(self: *Actor) !gate.Sight {
        self.s.lock.lockUncancelable(self.s.io);
        const painted = self.s.gate.painted;
        self.s.lock.unlock(self.s.io);
        const stamp = painted orelse return .hidden;
        const first = self.waiting();
        var capture_sha256: ?[64]u8 = null;
        const sight = if (platform.has_capture) blk: {
            self.captures += 1;
            const captured = try self.gpa.alloc(gate.Pixel, stamp.pixels());
            defer self.gpa.free(captured);
            platform.capture(stamp.width, stamp.height, session_mod.max_viewport, captured) catch |err| switch (err) {
                // Minimized or resized since that frame was made, or Windows does
                // not let anybody read the desktop, for example while it is locked.
                error.CaptureSize, error.CaptureFailed => return .hidden,
                else => return err,
            };
            const sight = self.confirm(captured);
            if (sight == .captured and first) capture_sha256 = hash(captured);
            break :blk sight;
        } else self.confirm(null);
        if (sight != .hidden and first) try self.write(.{
            .kind = if (sight == .captured) "shown" else "painted",
            .document = stamp.document,
            .revision = stamp.revision,
            .width = stamp.width,
            .height = stamp.height,
            .capture_sha256 = if (capture_sha256) |*digest| @as([]const u8, digest) else null,
            .captures = self.captures,
        });
        return sight;
    }

    fn confirm(self: *Actor, captured: ?[]const gate.Pixel) gate.Sight {
        const now_ms = platform.nowMs();
        self.s.lock.lockUncancelable(self.s.io);
        defer self.s.lock.unlock(self.s.io);
        return self.s.gate.look(self.s.pixels, captured, now_ms);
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
                const result = try self.session.agent(line.bytes[0..line.len], try self.look() == .captured);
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
            const fault = self.s.ending.fault();
            const client = self.s.client;
            const next = self.s.inbox.next();
            self.s.gate.refresh(platform.nowMs());
            const is_focused = self.s.is_focused;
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
                if (!platform.inForeground(is_focused)) self.session.forgetKeys();
                self.s.lock.lockUncancelable(self.s.io);
                const move = self.s.inbox.takeMove();
                self.s.lock.unlock(self.s.io);
                if (move) |input| try self.applyWindow(input) else try std.Io.sleep(self.s.io, .fromMilliseconds(2), .awake);
            }
            const elapsed = ticked.untilNow(self.s.io, .awake).toMilliseconds();
            if (elapsed >= 10) {
                ticked = .now(self.s.io, .awake);
                try self.session.tick();
                const changed = try self.publish();
                if (changed or self.failedNews()) try self.record("timer", "page", .{});
            }
            if (self.waiting()) _ = try self.look();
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
        actor.s.lock.lockUncancelable(actor.s.io);
        defer actor.s.lock.unlock(actor.s.io);
        actor.s.ending.actor = err;
    };
    platform.close();
}

/// Shows the page of `address` until the standard input ends. Returns whether that went well.
pub fn run(init: std.process.Init, address: []const u8, user_agent: ?[]const u8) !bool {
    var zone_name: [platform.max_zone_name]u8 = undefined;
    const zone = try platform.localZone(&zone_name);
    const fonts = try session_mod.InstalledFonts.create(init.gpa, init.io);
    defer fonts.destroy();
    const url = try session_mod.addressOf(init.arena.allocator(), init.io, address);
    var network: @FieldType(session_mod.Session.Options, "network") = .{};
    if (user_agent) |own| network.user_agent = own;
    var session: session_mod.Session = try .init(init.gpa, init.io, url, start_width, start_height, .{
        .time_zone = .{ .offset_minutes = zone.offset_minutes, .name = zone.name },
        .fonts = &fonts.library,
        .network = network,
    });
    defer session.deinit();
    var out_buffer: [8192]u8 = undefined;
    var output = std.Io.File.stdout().writerStreaming(init.io, &out_buffer);

    // Never freed: the stdin thread uses it until the process ends.
    const shared = try std.heap.page_allocator.create(Shared);
    shared.* = .{ .io = init.io, .commands = undefined };
    shared.commands = .init(&shared.slots);

    try platform.open(.{ .io = init.io, .title = "reticle", .width = start_width, .height = start_height, .is_exact = true });
    var clipboard: Clipboard = .{ .gpa = init.gpa };
    session.engine.state.options.clipboard = .{ .ctx = &clipboard, .read = Clipboard.read, .write = Clipboard.write };
    var actor: Actor = .{ .s = shared, .gpa = init.gpa, .session = &session, .out = &output.interface };
    try actor.write(platform.describe());
    const agent_thread = try std.Thread.spawn(.{}, readAgent, .{shared});
    agent_thread.detach();
    const actor_thread = try std.Thread.spawn(.{}, actorThread, .{&actor});
    const host = platform.run(&.{ .ctx = shared, .frame = onFrame, .input = onInput, .fail = onFail });
    // Closing the window by hand ends the actor too, and so does a host without a desktop.
    host catch |err| shared.failHost(err);
    {
        shared.lock.lockUncancelable(init.io);
        defer shared.lock.unlock(init.io);
        shared.ending.is_window_gone = true;
    }
    actor_thread.join();
    const failure = shared.ending.failure() orelse return true;
    actor.write(.{ .kind = "failed", .@"error" = @errorName(failure) }) catch {};
    return false;
}
