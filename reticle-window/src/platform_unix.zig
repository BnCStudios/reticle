//! What Linux and macOS have in common around the window: Burin's callbacks, the thread that owns the
//! window, and the C library.
const std = @import("std");
const platform = @import("platform.zig");
const session = @import("session");
const keys = session.keys;

/// Burin's `BurinDesktopSurfaceConfig` and `BurinDesktopHostCallbacks`.
pub const SurfaceConfig = extern struct {
    title: [*:0]const u8,
    width: u32,
    height: u32,
    /// An ordinary window.
    role: c_int = 0,
    backdrop: c_int = 0,
    dark_mode: c_int = 0,
    light_dismiss: c_int = 0,
    solid_tint: u32 = 0xffffffff,
    translucent_tint: u32 = 0xffffffff,
    timer_ms: u32 = 0,
    user_data: ?*anyopaque = null,
};
pub const Callbacks = extern struct {
    on_frame: *const fn (?*anyopaque, u32, [*]platform.Pixel, u32, u32, f32, c_int, c_int) callconv(.c) void,
    on_input: *const fn (?*anyopaque, u32, u8, u8, f32, f32, f32, f32, u32, ?[*]const u8, u8) callconv(.c) void,
    on_status: ?*const anyopaque = null,
    on_hotkey: ?*const anyopaque = null,
    on_backdrop: ?*const anyopaque = null,
};

pub const surface = 1;

/// The pointer's position and the buttons that Burin tells of, in the numbers of these two hosts.
pub fn buttonOf(number: u8) keys.Button {
    return switch (number) {
        1 => .right,
        2 => .middle,
        else => .left,
    };
}

/// Text can hold several characters, for example from an input method.
pub fn emitText(text: []const u8, ctx: anytype, comptime emit: fn (@TypeOf(ctx), keys.Event) void) void {
    const view = std.unicode.Utf8View.init(text) catch return;
    var characters = view.iterator();
    while (characters.nextCodepointSlice()) |bytes| if (keys.Character.from(bytes)) |character| emit(ctx, .{ .text = character });
}

/// Clicks that follow each other within half a second and a few units count together.
pub const Clicking = struct {
    clicks: keys.Clicks = .{},

    const within_ms = 500;

    pub fn count(self: *Clicking, event: *keys.Event, made_ms: u32, scale: f32) void {
        const near: i32 = @intFromFloat(4 * scale);
        switch (event.*) {
            .pointer_down => |*press| press.clicks = self.clicks.down(press.*, made_ms, within_ms, near, near),
            .pointer_up => |*press| press.clicks = self.clicks.up(press.button),
            else => {},
        }
    }
};

/// What other threads want from the thread of the window. They wait for the clipboard only.
pub const Errands = struct {
    io: std.Io,
    lock: std.Io.Mutex = .init,
    done: std.Io.Condition = .init,
    title: [1024:0]u8 = @splat(0),
    has_title: bool = false,
    is_closing: bool = false,
    control: ?platform.Control = null,
    cursor: platform.Cursor = .arrow,
    request: ?Request = null,
    /// How many bytes were read, or whether the text was taken.
    answer: usize = 0,

    /// The memory belongs to the thread that waits.
    pub const Request = union(enum) { read: []u8, write: []const u8 };

    const patience: std.Io.Timeout = .{ .duration = .{ .raw = .fromMilliseconds(2000), .clock = .awake } };

    pub fn setTitle(self: *Errands, title: []const u8) void {
        self.lock.lockUncancelable(self.io);
        defer self.lock.unlock(self.io);
        var len = @min(title.len, self.title.len);
        while (len > 0 and len < title.len and title[len] & 0xc0 == 0x80) len -= 1;
        for (self.title[0..len], title[0..len]) |*to, from| to.* = if (from < ' ') ' ' else from;
        self.title[len] = 0;
        self.has_title = true;
    }

    pub fn set(self: *Errands, comptime field: []const u8, value: @FieldType(Errands, field)) void {
        self.lock.lockUncancelable(self.io);
        defer self.lock.unlock(self.io);
        @field(self, field) = value;
    }

    /// Waits until the other thread has done it.
    pub fn ask(self: *Errands, request: Request, comptime wake: fn () void) error{ClipboardUnavailable}!usize {
        self.lock.lockUncancelable(self.io);
        defer self.lock.unlock(self.io);
        self.request = request;
        wake();
        while (self.request != null) self.done.waitTimeout(self.io, &self.lock, patience) catch {
            // The window is going. From here on nobody touches the memory.
            if (self.request == null) break;
            self.request = null;
            return error.ClipboardUnavailable;
        };
        return self.answer;
    }

    /// On the thread of the window, with the lock.
    pub fn finish(self: *Errands, answer: usize) void {
        self.answer = answer;
        self.request = null;
        self.done.signal(self.io);
    }
};

pub fn describe() struct { kind: []const u8, presentation: []const u8 } {
    return .{ .kind = "window", .presentation = platform.presentation };
}

pub fn nowMs() u32 {
    var now: std.c.timespec = undefined;
    _ = std.c.clock_gettime(.MONOTONIC, &now);
    return @truncate(@as(u64, @intCast(now.sec)) *% 1000 +% @as(u64, @intCast(now.nsec)) / 1_000_000);
}

pub fn inForeground(is_focused: bool) bool {
    return is_focused;
}

const LocalTime = extern struct {
    fields: [9]c_int,
    offset_seconds: c_long,
    name: ?[*:0]const u8,
};
extern "c" fn time(?*c_long) c_long;
extern "c" fn localtime_r(*const c_long, *LocalTime) ?*LocalTime;

pub fn localZone(name_buffer: *[platform.max_zone_name]u8) !platform.Zone {
    const now = time(null);
    var local: LocalTime = undefined;
    if (localtime_r(&now, &local) == null) return error.UnknownTimeZone;
    const name = std.mem.span(local.name orelse return error.UnknownTimeZone);
    const len = @min(name.len, name_buffer.len);
    @memcpy(name_buffer[0..len], name[0..len]);
    return .{
        .offset_minutes = std.math.cast(i16, @divTrunc(local.offset_seconds, 60)) orelse return error.UnknownTimeZone,
        .name = name_buffer[0..len],
    };
}

pub fn hasPipedInput(io: std.Io) bool {
    const about = std.Io.File.stdin().stat(io) catch return false;
    return switch (about.kind) {
        .named_pipe, .unix_domain_socket, .file => true,
        else => false,
    };
}

pub fn capture(_: u32, _: u32, _: u32, _: []platform.Pixel) !void {
    @compileError("only Windows lets a program read the screen");
}

pub fn leaveConsole() void {}
