//! Bounded horizontal CSS float exclusion for non-overlapping top-level
//! block flow. Measures outer float rectangles; authored borders and hit
//! regions remain separate. This formatter never places inline text.
const std = @import("std");

pub const Side = enum { left, right };
pub const Clear = enum { none, left, right, both };
pub const Error = error{ UnsupportedFloatGeometry, FloatPlacementLimit };
pub const Area = struct {
    x: u32,
    width: u32,
    y_64: u32,
    height_64: u32,
};
const Float = struct { side: Side, area: Area, bottom_64: u32 };
const limit = 256;

pub const Flow = struct {
    width: u32,
    floats: [limit]Float = undefined,
    count: usize = 0,
    floor_64: u32 = 0,

    /// The top of a later float cannot precede a prior float's outer top.
    /// When opposing exclusions cannot fit this outer width, advance to the
    /// first active exclusion's bottom and recompute both sides.
    pub fn place(self: *Flow, side: Side, outer_width: u32, outer_height_64: u32, requested_top_64: u32, clear: Clear) Error!Area {
        if (self.count == self.floats.len) return error.FloatPlacementLimit;
        if (outer_width > self.width or outer_width == 0 or outer_height_64 == 0)
            return error.UnsupportedFloatGeometry;
        var y = @max(@max(requested_top_64, self.floor_64), self.clearance(clear));
        while (true) {
            var left: u32 = 0;
            var right = self.width;
            var earliest_bottom: u32 = std.math.maxInt(u32);
            for (self.floats[0..self.count]) |float| {
                // Prior tops are covered by the floor above.
                std.debug.assert(float.area.y_64 <= y);
                if (float.bottom_64 <= y) continue;
                earliest_bottom = @min(earliest_bottom, float.bottom_64);
                switch (float.side) {
                    .left => left = @max(left, float.area.x + float.area.width),
                    .right => right = @min(right, float.area.x),
                }
            }
            if (left <= right and outer_width <= right - left) {
                const x = if (side == .left) left else right - outer_width;
                const area: Area = .{ .x = x, .width = outer_width, .y_64 = y, .height_64 = outer_height_64 };
                const bottom = std.math.add(u32, y, outer_height_64) catch return error.FloatPlacementLimit;
                self.floats[self.count] = .{ .side = side, .area = area, .bottom_64 = bottom };
                self.count += 1;
                self.floor_64 = y;
                return area;
            }
            if (earliest_bottom <= y or earliest_bottom == std.math.maxInt(u32)) return error.FloatPlacementLimit;
            y = earliest_bottom;
        }
    }

    pub fn clearance(self: *const Flow, which: Clear) u32 {
        var y: u32 = 0;
        for (self.floats[0..self.count]) |floating| {
            if (which == .both or (which == .left and floating.side == .left) or (which == .right and floating.side == .right))
                y = @max(y, floating.bottom_64);
        }
        return y;
    }
};

test "opposite-side exclusions, dropping at the first available space, and clearance" {
    var flow: Flow = .{ .width = 100 };
    try std.testing.expectEqualDeep(Area{ .x = 0, .width = 30, .y_64 = 0, .height_64 = 60 * 64 }, try flow.place(.left, 30, 60 * 64, 0, .none));
    try std.testing.expectEqualDeep(Area{ .x = 50, .width = 50, .y_64 = 0, .height_64 = 40 * 64 }, try flow.place(.right, 50, 40 * 64, 0, .none));
    try std.testing.expectEqualDeep(Area{ .x = 30, .width = 60, .y_64 = 40 * 64, .height_64 = 10 * 64 }, try flow.place(.left, 60, 10 * 64, 0, .none));
    try std.testing.expectEqual(@as(u32, 60 * 64), flow.clearance(.left));
    try std.testing.expectEqual(@as(u32, 40 * 64), flow.clearance(.right));
}

test "source-order floor keeps a later float below an earlier dropped float" {
    var flow: Flow = .{ .width = 100 };
    _ = try flow.place(.left, 75, 20 * 64, 0, .none);
    _ = try flow.place(.left, 40, 20 * 64, 0, .none);
    try std.testing.expectEqualDeep(Area{ .x = 80, .width = 20, .y_64 = 20 * 64, .height_64 = 10 * 64 }, try flow.place(.right, 20, 10 * 64, 0, .none));
}
