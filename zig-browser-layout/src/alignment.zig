//! How free space is spread around flex lines, flex items and grid tracks.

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
            .space_around => if (free <= 0) .{} else .{ .before = style.snap(free / n / 2), .gap = free / n },
            .space_evenly => if (free <= 0) .{} else .{ .before = style.snap(free / (n + 1)), .gap = free / (n + 1) },
        };
    }
};
