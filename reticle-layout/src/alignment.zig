//! How free space is spread around flex lines, flex items and grid tracks, and how a box lies in the
//! space that it got.

const style = @import("style.zig");

/// Free space before the first of some boxes, and between two of them.
pub const Spread = struct {
    before: f32 = 0,
    gap: f32 = 0,

    /// The free space before box `i`, for boxes whose gaps are rounded together.
    pub fn at(self: Spread, i: usize) f32 {
        return self.before + style.roundUnit(self.gap * @as(f32, @floatFromInt(i)));
    }

    pub fn of(mode: style.JustifyContent, free: f32, count: usize) Spread {
        const n: f32 = @floatFromInt(count);
        return switch (mode) {
            .normal, .flex_start, .start => .{},
            .center => .{ .before = style.snap(free / 2) },
            .flex_end, .end => .{ .before = free },
            // Boxes that do not fit start at the start.
            .space_between => if (free <= 0 or count < 2) .{} else .{ .gap = free / (n - 1) },
            .space_around => if (free <= 0 or count == 0) .{} else .{ .before = style.snap(free / n / 2), .gap = free / n },
            .space_evenly => if (free <= 0) .{} else .{ .before = style.snap(free / (n + 1)), .gap = free / (n + 1) },
        };
    }
};

/// How a box lies in a line or an area, from the side where the lines or tracks start.
pub const Placement = enum {
    stretch,
    flex_start,
    center,
    flex_end,
    baseline,
    last_baseline,

    pub fn sharesBaseline(self: Placement) bool {
        return self == .baseline or self == .last_baseline;
    }

    /// `reversed` tells whether the lines follow each other backwards.
    pub fn of(mode: style.AlignItems, reversed: bool) Placement {
        return switch (mode) {
            .normal, .stretch => .stretch,
            .center => .center,
            .baseline => .baseline,
            .last_baseline => .last_baseline,
            .flex_start => .flex_start,
            .flex_end => .flex_end,
            .start, .self_start, .left => if (reversed) .flex_end else .flex_start,
            .end, .self_end, .right => if (reversed) .flex_start else .flex_end,
        };
    }
};
