//! Opt-in window over the pinned search session. Burin's Win32 host paints with
//! GDI, so this shows desktop pixels, not GPU rendering. Window input arrives
//! from the OS; agent commands arrive on stdin; one actor thread owns both.
const std = @import("std");
const win32 = @import("win32");
const gate = @import("owned_form_window_gate.zig");
const driver = gate.driver;
const pilot = gate.pilot;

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
const Options = extern struct {
    size: usize = @sizeOf(Options),
    borderless: c_int,
    anchor: c_int = 0,
    inset: u32 = 0,
};
const Callbacks = extern struct {
    on_frame: *const fn (*Shared, u32, [*]gate.Pixel, u32, u32, f32, c_int, c_int) callconv(.c) void,
    on_input: *const fn (*Shared, u32, u8, u8, f32, f32, f32, f32, u32, ?[*]const u8, u8) callconv(.c) void,
    on_tray: ?*const anyopaque = null,
    on_hotkey: ?*const anyopaque = null,
    on_backdrop: ?*const anyopaque = null,
};
extern fn burin_win32_create_surface_window_ex(u32, *const Config, *const Options) c_int;
extern fn burin_win32_get_surface_hwnd(u32) ?win32.HWND;
extern fn burin_win32_run(*const Config, *const Callbacks) c_int;

const surface = 1;

const Item = union(enum) {
    window: struct { confirmed: ?driver.FrameStamp, event: driver.Event, injected: bool },
    agent: struct { bytes: [4096]u8, len: usize },
    /// Null is the normal end of input.
    closed: ?anyerror,
};

const Shared = struct {
    io: std.Io,
    bridge: *driver.Bridge,
    hwnd: win32.HWND = undefined,
    queue: std.Io.Queue(Item),
    shown: gate.Presentation = .{},
    // Guarded by the presentation's lock.
    fault: ?anyerror = null,
    // UI thread only.
    key: gate.KeyPress = .{},
    failure: ?anyerror = null,

    pub fn capture(s: *Shared, out: []gate.Pixel) !void {
        return win32.captureClient(s.hwnd, gate.width, gate.height, out);
    }

    pub fn now(_: *Shared) u32 {
        return win32.GetTickCount();
    }
};

fn onFrame(s: *Shared, id: u32, out: [*]gate.Pixel, width: u32, height: u32, scale: f32, _: c_int, _: c_int) callconv(.c) void {
    s.shown.lock.lockUncancelable(s.io);
    defer s.shown.lock.unlock(s.io);
    if (id != surface) return;
    gate.admitScale(win32.GetDpiForWindow(s.hwnd), scale) catch |err| {
        s.fault = err;
        return;
    };
    if (width != gate.width or height != gate.height) {
        s.fault = error.UnsupportedWindowSurface;
        return;
    }
    if (s.shown.gate.newest == null) return;
    gate.copyFrame(out[0..gate.pixel_count], &s.shown.pixels) catch |err| {
        s.fault = err;
        return;
    };
    s.shown.gate.paint();
}

fn onInput(s: *Shared, id: u32, kind: u8, detail: u8, x: f32, y: f32, _: f32, _: f32, key: u32, text: ?[*]const u8, text_len: u8) callconv(.c) void {
    const origin = s.key.origin(kind, .{
        .injected = win32.GetMessageExtraInfo() == win32.input_tag,
        .made_ms = @bitCast(win32.GetMessageTime()),
    });
    if (id != surface) return;
    const event = gate.translate(.{
        .kind = kind,
        .button_or_mods = detail,
        .x = x,
        .y = y,
        .key = key,
        .text = if (text) |bytes| bytes[0..text_len] else "",
    }) orelse return;
    s.shown.lock.lockUncancelable(s.io);
    const item: Item = .{ .window = .{
        .confirmed = s.shown.gate.inputStamp(origin.made_ms),
        .event = event,
        .injected = origin.injected,
    } };
    s.shown.lock.unlock(s.io);
    // Never block the message loop: a full queue ends the pilot instead.
    const kept = s.queue.putUncancelable(s.io, &.{item}, 0) catch return;
    if (kept == 1) return;
    s.shown.lock.lockUncancelable(s.io);
    s.fault = error.WindowInputOverflow;
    s.shown.lock.unlock(s.io);
}

fn readAgent(s: *Shared) void {
    var buffer: [4097]u8 = undefined;
    var reader = std.Io.File.stdin().readerStreaming(s.io, &buffer);
    const ended: ?anyerror = while (true) {
        const next = reader.interface.takeDelimiter('\n') catch |err| break if (err == error.ReadFailed) reader.err orelse err else err;
        const line = next orelse break null;
        var item: Item = .{ .agent = .{ .bytes = undefined, .len = line.len } };
        if (line.len > item.agent.bytes.len) break error.StreamTooLong;
        @memcpy(item.agent.bytes[0..line.len], line);
        s.queue.putOneUncancelable(s.io, item) catch return;
    };
    s.queue.putOneUncancelable(s.io, .{ .closed = ended }) catch return;
}

const Actor = struct {
    s: *Shared,
    gpa: std.mem.Allocator,
    out: *std.Io.Writer,

    fn publish(self: *Actor) !void {
        try self.s.shown.publish(self.s.io, try self.s.bridge.nativeFrame());
    }

    fn visible(self: *Actor) !bool {
        const seen = try self.s.shown.look(self.s.io, self.s);
        if (seen.confirmed) |stamp| {
            const digest = hash(&self.s.shown.captured);
            try pilot.write(self.out, .{
                .kind = "confirmed",
                .revision = stamp.version.revision,
                .capture_sha256 = digest[0..],
                .capture_attempts = self.s.shown.attempts,
            });
        }
        return seen.matched;
    }

    fn apply(self: *Actor, item: Item) !bool {
        const bridge = self.s.bridge;
        const before = try bridge.stamp();
        var origin: []const u8 = "semantic-api";
        var operation: []const u8 = "agent";
        const outcome: anyerror!void = switch (item) {
            .closed => |failure| return failure orelse false,
            .agent => |line| gate.agentLine(self.gpa, bridge, try self.visible(), line.bytes[0..line.len]),
            .window => |input| blk: {
                origin = if (input.injected) "os-injected-input" else "untagged-window-input";
                operation = @tagName(input.event);
                const confirmed = input.confirmed orelse break :blk error.NoConfirmedFrame;
                break :blk bridge.window(.{ .confirmed = confirmed, .kind = input.event });
            },
        };
        const refusal: ?anyerror = if (outcome) |_| null else |err| err;
        if (refusal) |err| if (!gate.refused(err)) return err;
        const after = try bridge.stamp();
        if (!after.version.same(before.version)) try self.publish();
        try pilot.record(self.out, bridge, origin, operation, refusal);
        return true;
    }

    fn run(self: *Actor) !void {
        try self.publish();
        try pilot.record(self.out, self.s.bridge, "semantic-api", "initial", null);
        while (true) {
            self.s.shown.lock.lockUncancelable(self.s.io);
            const fault = self.s.fault;
            self.s.shown.lock.unlock(self.s.io);
            if (fault) |err| return err;
            var item: [1]Item = undefined;
            if (try self.s.queue.getUncancelable(self.s.io, &item, 0) == 1) {
                if (!try self.apply(item[0])) return;
            } else try std.Io.sleep(self.s.io, .fromMilliseconds(2), .awake);
            if (self.s.shown.waiting(self.s.io)) _ = try self.visible();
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

pub fn main(init: std.process.Init) !void {
    var source = try pilot.Fixture.load(init);
    defer source.deinit();
    var session = try source.attach();
    defer session.deinit();
    var bridge: driver.Bridge = .{ .session = &session, .nonce = source.nonce };
    var out_buffer: [8192]u8 = undefined;
    var output = std.Io.File.stdout().writerStreaming(init.io, &out_buffer);

    const slots = try init.gpa.alloc(Item, 64);
    defer init.gpa.free(slots);
    const shared = try init.gpa.create(Shared);
    defer init.gpa.destroy(shared);
    shared.* = .{ .io = init.io, .bridge = &bridge, .queue = .init(slots) };

    win32.usePhysicalPixels();
    const config: Config = .{ .title = "Owned search window pilot", .width = gate.width, .height = gate.height, .user_data = shared };
    // Borderless keeps the client area exact and square-cornered.
    if (burin_win32_create_surface_window_ex(surface, &config, &.{ .borderless = 1 }) != 1) return error.WindowNotCreated;
    shared.hwnd = burin_win32_get_surface_hwnd(surface) orelse return error.WindowNotCreated;
    const dpi = win32.GetDpiForWindow(shared.hwnd);
    try gate.admitScale(dpi, 1.0);
    const form = (try bridge.snapshot()).form orelse return error.UnknownControl;
    try pilot.write(&output.interface, .{
        .kind = "window",
        .hwnd = @intFromPtr(shared.hwnd),
        .dpi = dpi,
        .width = gate.width,
        .height = gate.height,
        .field = form.field,
        .submitter = form.submitter,
        .presentation = "GDI window, screen capture compared byte for byte",
    });

    var actor: Actor = .{ .s = shared, .gpa = init.gpa, .out = &output.interface };
    const agent_thread = try std.Thread.spawn(.{}, readAgent, .{shared});
    agent_thread.detach();
    const actor_thread = try std.Thread.spawn(.{}, actorThread, .{&actor});
    const host_status = burin_win32_run(&config, &.{ .on_frame = onFrame, .on_input = onInput });
    // Closing the window by hand ends the actor too.
    shared.shown.lock.lockUncancelable(init.io);
    if (shared.fault == null) shared.fault = error.WindowClosed;
    shared.shown.lock.unlock(init.io);
    actor_thread.join();
    if (shared.failure == null and host_status != 0) shared.failure = error.WindowHostFailed;
    if (shared.failure) |err| try pilot.write(&output.interface, .{ .kind = "failed", .@"error" = @errorName(err) });
    // The stdin reader may still be blocked on a live pipe.
    std.process.exit(if (shared.failure == null) 0 else 1);
}
