//! Integral opaque uniform 2/3px dotted bands. No CSS admission here.
const std = @import("std");

const Interval = struct { start: usize, end: usize };
pub const Band = struct { x: usize, y: usize, width: usize, height: usize };

const Side = struct {
    t: usize,
    head: usize,
    at: usize,
    until: usize,
    tail: usize,
    outer: usize,

    fn plan(n: usize, t: usize) Side {
        const period = 2 * t;
        const bit = @as(u6, 1) << @as(u3, @intCast(n % period));
        // Periodic bars have equal width and gap. Endpoint corrections
        // preserve full corners and make the adjacent gap fit the axis.
        const tighten: u6 = if (t == 2) 0b000011 else 0b000110;
        const widen: u6 = if (t == 2) 0b001000 else 0b110001;
        const explicit_tail: u6 = if (t == 2) 0b000001 else 0b100011;
        const grow: usize = @intFromBool(t == 3 and bit == 1);
        const head = bit & (tighten | widen) != 0;
        const tail = if (bit & explicit_tail != 0) n - t - grow else n;
        return .{ .t = t, .head = if (head) t + grow else 0, .at = if (!head) 0 else if (bit & tighten != 0) period - 1 else period + 1, .until = if (tail < n) tail - 1 else n, .tail = tail, .outer = n };
    }

    fn next(self: *Side) ?Interval {
        if (self.head != 0) {
            const end = self.head;
            self.head = 0;
            return .{ .start = 0, .end = end };
        }
        if (self.at < self.until) {
            const start = self.at;
            self.at += 2 * self.t;
            return .{ .start = start, .end = @min(start + self.t, self.until) };
        }
        if (self.tail < self.outer) {
            const start = self.tail;
            self.tail = self.outer;
            return .{ .start = start, .end = self.outer };
        }
        return null;
    }
};

pub const Bands = struct {
    width: usize,
    height: usize,
    thickness: usize,
    x: Side,
    y: Side,
    paired: ?Band = null,

    pub fn next(self: *Bands) ?Band {
        if (self.paired) |second| {
            self.paired = null;
            return second;
        }
        const t = self.thickness;
        if (self.x.next()) |x| {
            self.paired = .{ .x = x.start, .y = self.height - t, .width = x.end - x.start, .height = t };
            return .{ .x = x.start, .y = 0, .width = x.end - x.start, .height = t };
        }
        // Horizontal bands own full endpoint thickness. The clipped
        // vertical pairs therefore preserve the union with no double ink.
        while (self.y.next()) |y| {
            const lo = @max(t, y.start);
            const hi = @min(self.height - t, y.end);
            if (lo >= hi) continue;
            self.paired = .{ .x = self.width - t, .y = lo, .width = t, .height = hi - lo };
            return .{ .x = 0, .y = lo, .width = t, .height = hi - lo };
        }
        return null;
    }
};

pub const Prepared = struct { bands: Bands, event_count: usize };

/// The native painter supplies its current remaining *event* budget, not
/// a public layout cap. Refuse up front without emitting any bands.
pub fn prepare(w: usize, h: usize, t: usize, remaining: usize) error{ GeometryScope, PaintLimit }!Prepared {
    if ((t != 2 and t != 3) or w < 14 or h < 14 or w > 41 or h > 41) return error.GeometryScope;
    const bands: Bands = .{ .width = w, .height = h, .thickness = t, .x = .plan(w, t), .y = .plan(h, t) };
    var census = bands;
    var n: usize = 0;
    while (census.next()) |_| n += 1;
    if (n > remaining) return error.PaintLimit;
    return .{ .bands = bands, .event_count = n };
}

test "every admitted shape owns disjoint integer bands and exact event budget" {
    for (14..42) |w| for (14..42) |h| for (2..4) |t| {
        var coverage: [41 * 41]bool = @splat(false);
        const frame = try prepare(w, h, t, 128);
        try std.testing.expect(frame.event_count <= 42 and frame.event_count > 0);
        try std.testing.expectError(error.PaintLimit, prepare(w, h, t, frame.event_count - 1));
        var exact = (try prepare(w, h, t, frame.event_count)).bands;
        var count: usize = 0;
        while (exact.next()) |band| {
            try std.testing.expect(band.width != 0 and band.height != 0 and band.x + band.width <= w and band.y + band.height <= h);
            for (band.y..band.y + band.height) |y| for (band.x..band.x + band.width) |x| {
                const id = y * w + x;
                try std.testing.expect(!coverage[id]);
                coverage[id] = true;
                try std.testing.expect(x < t or x >= w - t or y < t or y >= h - t);
            };
            count += 1;
        }
        try std.testing.expectEqual(frame.event_count, count);
        try std.testing.expect(coverage[0] and coverage[w - 1] and coverage[(h - 1) * w] and coverage[h * w - 1]);
    };
    try std.testing.expectError(error.GeometryScope, prepare(24, 24, 1, 128));
    try std.testing.expectError(error.GeometryScope, prepare(24, 24, 5, 128));
    try std.testing.expectError(error.GeometryScope, prepare(13, 24, 2, 128));
    try std.testing.expectError(error.GeometryScope, prepare(24, 42, 3, 128));
}
