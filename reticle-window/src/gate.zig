//! Decides which displayed frame an input belongs to. A frame counts as shown
//! only after its exact bytes were read back from the desktop. Where no program
//! can do that, a painted frame is good enough for window input, but never for
//! an agent. Host-neutral.
const std = @import("std");

/// BGRA, top-down.
pub const Pixel = [4]u8;

/// One rendered state of the page.
pub const Stamp = struct {
    document: u64,
    revision: u64,
    width: u32,
    height: u32,

    pub fn eql(a: Stamp, b: Stamp) bool {
        return std.meta.eql(a, b);
    }

    pub fn pixels(self: Stamp) usize {
        return @as(usize, self.width) * self.height;
    }
};

/// What is known of the newest frame. Only `captured` says that it is on the desktop.
pub const Sight = enum { hidden, painted, captured };

pub const Gate = struct {
    newest: ?Stamp = null,
    painted: ?Stamp = null,
    /// The last frame confirmed on the desktop, or painted where nothing can
    /// confirm it. Not proof that it is visible now.
    confirmed: ?Stamp = null,
    previous: ?Stamp = null,
    confirmed_at_ms: u32 = 0,

    /// The host must repaint and be captured again, even for equal pixels.
    pub fn publish(self: *Gate, stamp: Stamp) void {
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

    /// `captured` was read back from the desktop just now. It is null where no
    /// program can do that, and never the source itself.
    pub fn look(self: *Gate, source: []const Pixel, captured: ?[]const Pixel, now_ms: u32) Sight {
        if (captured) |pixels| return if (self.confirm(source, pixels, now_ms)) .captured else .hidden;
        self.accept(self.painted orelse return .hidden, now_ms);
        return .painted;
    }

    /// True only when this capture shows the newest frame. `now_ms` is read
    /// after the capture. A failed match leaves the last confirmed frame alone.
    pub fn confirm(self: *Gate, source: []const Pixel, captured: []const Pixel, now_ms: u32) bool {
        const candidate = self.painted orelse return false;
        if (source.len != candidate.pixels() or captured.len != source.len or
            !std.mem.eql(u8, std.mem.sliceAsBytes(source), std.mem.sliceAsBytes(captured))) return false;
        self.accept(candidate, now_ms);
        return true;
    }

    fn accept(self: *Gate, frame: Stamp, now_ms: u32) void {
        if (std.meta.eql(self.confirmed, @as(?Stamp, frame))) return self.refresh(now_ms);
        self.previous = self.confirmed;
        self.confirmed = frame;
        self.confirmed_at_ms = now_ms;
    }

    /// To be called now and then. Input from before a confirmation this old was
    /// handled long ago, and in 25 days its time would look like the future.
    pub fn refresh(self: *Gate, now_ms: u32) void {
        if (now_ms -% self.confirmed_at_ms > 60_000) self.previous = self.confirmed;
    }

    /// The last frame confirmed on the desktop when the input was made. Input
    /// made earlier but dispatched later keeps the frame before it. Both times
    /// are Windows ticks, which wrap and are about 16 ms coarse, so input from
    /// the same tick as the confirmation counts as made after it.
    pub fn seenAt(self: *const Gate, made_ms: u32) ?Stamp {
        const age: i32 = @bitCast(made_ms -% self.confirmed_at_ms);
        return if (age < 0) self.previous else self.confirmed;
    }
};
