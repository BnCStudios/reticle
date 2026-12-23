//! Presentation gate for one pilot window. Input may only carry the stamp of
//! the last frame confirmed on the desktop: its exact bytes were read back once.
//! That frame may be covered later. A person can still type into a covered
//! window that has the keyboard, so window input stays accepted then. An agent
//! has no such excuse, and needs a new match right before each command.
//! Host-neutral.
const std = @import("std");
pub const driver = @import("owned_form_dual_driver.zig");
pub const intent = @import("owned_form_host_intent.zig");
pub const pilot = @import("owned_form_pilot_actor.zig");
pub const core = @import("owned_form_submit_session.zig");
pub const journey = @import("journey_http.zig");

pub const width = 420;
pub const height = 260;
pub const Pixel = [4]u8;
pub const pixel_count = width * height;

pub const Gate = struct {
    newest: ?driver.FrameStamp = null,
    painted: ?driver.FrameStamp = null,
    /// The last frame confirmed on the desktop, not proof that it is visible now.
    confirmed: ?driver.FrameStamp = null,
    previous: ?driver.FrameStamp = null,
    confirmed_at_ms: u32 = 0,

    /// The host must repaint and be captured again, even for equal pixels.
    pub fn publish(self: *Gate, stamp: driver.FrameStamp) void {
        self.newest = stamp;
        self.painted = null;
    }

    /// The host copied the newest frame into its own paint buffer.
    pub fn paint(self: *Gate) void {
        self.painted = self.newest;
    }

    pub fn waiting(self: *const Gate) bool {
        return self.newest != null and !std.meta.eql(self.newest, self.confirmed);
    }

    /// True only when this capture shows the newest frame. `now_ms` is read
    /// after the capture. A failed match leaves the last confirmed frame alone.
    pub fn confirm(self: *Gate, source: []const Pixel, captured: []const Pixel, now_ms: u32) bool {
        const candidate = self.painted orelse return false;
        if (source.len != pixel_count or captured.len != pixel_count or
            !std.mem.eql(u8, std.mem.sliceAsBytes(source), std.mem.sliceAsBytes(captured))) return false;
        if (std.meta.eql(self.confirmed, self.painted)) return true;
        self.previous = self.confirmed;
        self.confirmed = candidate;
        self.confirmed_at_ms = now_ms;
        return true;
    }

    /// The last frame confirmed on the desktop when the input was made. Input
    /// made earlier but dispatched later keeps the frame before it. Both times
    /// are Windows ticks, which wrap and are about 16 ms coarse, so input from
    /// the same tick as the confirmation counts as made after it.
    pub fn inputStamp(self: *const Gate, made_ms: u32) ?driver.FrameStamp {
        const age: i32 = @bitCast(made_ms -% self.confirmed_at_ms);
        return if (age < 0) self.previous else self.confirmed;
    }
};

/// The frame shared by the painting thread and the actor, and the desktop reads
/// that prove it is shown. A desktop has `capture([]Pixel) !void` and `now() u32`.
pub const Presentation = struct {
    // Guards the gate: the UI thread paints and stamps, the actor publishes.
    lock: std.Io.Mutex = .init,
    gate: Gate = .{},
    pixels: [pixel_count]Pixel = undefined,
    captured: [pixel_count]Pixel = undefined,
    attempts: u32 = 0,

    pub const Sight = struct {
        matched: bool,
        /// Set only by the first match of a frame.
        confirmed: ?driver.FrameStamp = null,
    };

    pub fn publish(self: *Presentation, io: std.Io, frame: driver.NativeFrameView) !void {
        const pixels = std.mem.bytesAsSlice(Pixel, frame.bgra);
        if (pixels.len != pixel_count) return error.UnsupportedWindowSurface;
        self.lock.lockUncancelable(io);
        defer self.lock.unlock(io);
        for (&self.pixels, pixels) |*to, from| to.* = from;
        self.gate.publish(frame.stamp);
        self.attempts = 0;
    }

    pub fn waiting(self: *Presentation, io: std.Io) bool {
        self.lock.lockUncancelable(io);
        defer self.lock.unlock(io);
        return self.gate.waiting();
    }

    /// Reads the desktop now and reports whether it shows the newest frame.
    /// Only the calling thread replaces that frame, so the source bytes cannot
    /// change between the desktop read and the comparison.
    pub fn look(self: *Presentation, io: std.Io, desktop: anytype) !Sight {
        self.lock.lockUncancelable(io);
        const painted = self.gate.painted != null;
        const first = self.gate.waiting();
        self.lock.unlock(io);
        if (!painted) return .{ .matched = false };
        desktop.capture(&self.captured) catch |err| switch (err) {
            // The frame is not shown, and may be again.
            error.WindowHidden => return .{ .matched = false },
            else => return err,
        };
        const now_ms = desktop.now();
        self.attempts += 1;
        self.lock.lockUncancelable(io);
        defer self.lock.unlock(io);
        const matched = self.gate.confirm(&self.pixels, &self.captured, now_ms);
        return .{ .matched = matched, .confirmed = if (matched and first) self.gate.confirmed else null };
    }
};

/// Applies an agent command. `visible` comes from a desktop read made just
/// before; a cover that arrives in between is missed.
pub fn agentLine(allocator: std.mem.Allocator, bridge: *driver.Bridge, visible: bool, line: []const u8) !void {
    if (!visible) return error.FrameNotVisible;
    return pilot.semanticLine(allocator, bridge, line);
}

/// Input refused with these errors is recorded; any other error ends the pilot.
pub fn refused(err: anyerror) bool {
    return switch (err) {
        error.NoConfirmedFrame, error.FrameNotVisible => true,
        else => pilot.recoverable(err),
    };
}

/// Where and when an input message came from.
pub const Origin = struct { injected: bool, made_ms: u32 };

/// Windows posts a character without the origin of its key press, so the press
/// is remembered for exactly one character and forgotten on key-up. A character
/// with no press of its own is never called injected. The one gap is a key held
/// while the window loses the keyboard: its key-up is never seen here.
pub const KeyPress = struct {
    held: ?Origin = null,

    pub fn origin(self: *KeyPress, kind: u8, message: Origin) Origin {
        switch (kind) {
            4 => self.held = message,
            5 => self.held = null,
            6 => {
                defer self.held = null;
                return self.held orelse .{ .injected = false, .made_ms = message.made_ms };
            },
            else => {},
        }
        return message;
    }
};

/// Both the session and the Win32 host use top-down opaque BGRA.
pub fn copyFrame(out: []Pixel, source: []const Pixel) !void {
    if (out.len != source.len or out.len != pixel_count) return error.UnsupportedWindowSurface;
    for (out, source) |*to, from| to.* = .{ from[0], from[1], from[2], from[3] };
}

/// Scaled output is resampled, so it can never match the frame's bytes.
pub fn admitScale(dpi: u32, scale: f32) !void {
    if (dpi != 96 or scale != 1.0) return error.UnsupportedDisplayScale;
}

pub const HostInput = struct {
    kind: u8,
    button_or_mods: u8,
    x: f32 = 0,
    y: f32 = 0,
    key: u32 = 0,
    text: []const u8 = "",
};

/// Maps Burin host input to the bridge's events. Everything else, including
/// shortcuts and pasted text, has no meaning here.
pub fn translate(input: HostInput) ?driver.Event {
    const alt = 1 << 2;
    const primary = 1;
    switch (input.kind) {
        1 => return if (input.button_or_mods == primary) .{ .pointer_down = .{ .x = input.x, .y = input.y } } else .cancel_pointer,
        2 => return if (input.button_or_mods == primary) .{ .pointer_up = .{ .x = input.x, .y = input.y } } else null,
        4 => {
            if (input.button_or_mods == alt) return switch (input.key) {
                0x25 => .back,
                0x27 => .forward,
                else => null,
            };
            if (input.button_or_mods != 0) return null;
            return switch (input.key) {
                0x08 => .backspace,
                0x09 => .focus_next,
                0x0d => .enter,
                else => null,
            };
        },
        6 => {
            if (input.button_or_mods != 0 or input.text.len == 0) return null;
            return .{ .text = intent.Text.from(input.text) catch return null };
        },
        else => return null,
    }
}
