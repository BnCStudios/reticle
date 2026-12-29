const std = @import("std");
const path = @import("path.zig");
const transform = @import("transform.zig");

/// The smallest box around some points. Without any it is inside out.
pub const Box = struct {
    min_x: f32 = std.math.inf(f32),
    min_y: f32 = std.math.inf(f32),
    max_x: f32 = -std.math.inf(f32),
    max_y: f32 = -std.math.inf(f32),

    pub fn width(self: Box) f32 {
        return self.max_x - self.min_x;
    }

    pub fn height(self: Box) f32 {
        return self.max_y - self.min_y;
    }

    /// Takes in the points of a shape, moved by `mat`.
    pub fn add(self: *Box, subpaths: []const path.Subpath, mat: transform.Matrix) void {
        for (subpaths) |sp| for (sp.points) |point| {
            const p = mat.apply(point);
            self.min_x = @min(self.min_x, p.x);
            self.min_y = @min(self.min_y, p.y);
            self.max_x = @max(self.max_x, p.x);
            self.max_y = @max(self.max_y, p.y);
        };
    }

    /// From the unit square to this box, or null if it has no area.
    pub fn fromUnit(self: Box) ?transform.Matrix {
        const w = self.width();
        const h = self.height();
        if (!(w > 0.0 and h > 0.0 and std.math.isFinite(w) and std.math.isFinite(h))) return null;
        return .{ .a = w, .d = h, .e = self.min_x, .f = self.min_y };
    }
};
