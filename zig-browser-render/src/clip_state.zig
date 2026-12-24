const std = @import("std");
const layout_mod = @import("layout");
const transform = @import("transform.zig");
const corner_radii = @import("corner_radii.zig");
const box_sdf = @import("box_sdf.zig");

const roundedRectSdf = box_sdf.roundedRectSdf;
const rectSdf = box_sdf.rectSdf;

pub const TransformEntry = struct {
    mat: transform.Affine2D = transform.Affine2D.identity,
    inv: ?transform.Affine2D = transform.Affine2D.identity,
    is_identity: bool = true,
    aa_scale: f32 = 1.0,
};

pub const IntClip = struct {
    x0: i32,
    y0: i32,
    x1: i32,
    y1: i32,

    pub fn full(w: u32, h: u32) IntClip {
        return .{ .x0 = 0, .y0 = 0, .x1 = @intCast(w), .y1 = @intCast(h) };
    }

    pub fn fromRect(r: layout_mod.Rect) IntClip {
        const x0: i32 = @intFromFloat(@floor(std.math.clamp(r.x, -1e6, 1e6)));
        const y0: i32 = @intFromFloat(@floor(std.math.clamp(r.y, -1e6, 1e6)));
        const x1: i32 = @intFromFloat(@ceil(std.math.clamp(r.x + r.w, -1e6, 1e6)));
        const y1: i32 = @intFromFloat(@ceil(std.math.clamp(r.y + r.h, -1e6, 1e6)));
        return .{ .x0 = x0, .y0 = y0, .x1 = x1, .y1 = y1 };
    }

    pub fn intersect(self: IntClip, other: IntClip) IntClip {
        return .{
            .x0 = @max(self.x0, other.x0),
            .y0 = @max(self.y0, other.y0),
            .x1 = @min(self.x1, other.x1),
            .y1 = @min(self.y1, other.y1),
        };
    }

    pub fn expand(self: IntClip, pad: i32) IntClip {
        return .{
            .x0 = self.x0 - pad,
            .y0 = self.y0 - pad,
            .x1 = self.x1 + pad,
            .y1 = self.y1 + pad,
        };
    }

    pub fn isEmpty(self: IntClip) bool {
        return self.x1 <= self.x0 or self.y1 <= self.y0;
    }
};

pub const RoundedClip = struct {
    rect: layout_mod.Rect,
    radii: corner_radii.ResolvedCornerRadii,
};

const LocalClip = struct {
    rect: layout_mod.Rect,
    inv: transform.Affine2D,
    aa_scale: f32,
    radii: ?corner_radii.ResolvedCornerRadii = null,
};

pub const ClipEntry = struct {
    bounds: IntClip,
    rounded: ?RoundedClip = null,
    local_clip: ?LocalClip = null,
};

pub const ClipState = struct {
    stack: []const ClipEntry,
    has_complex: bool,

    pub fn bounds(self: ClipState) IntClip {
        return self.stack[self.stack.len - 1].bounds;
    }

    pub fn coverageAt(self: ClipState, px: f32, py: f32) f32 {
        if (!self.has_complex) return 1.0;
        var cov: f32 = 1.0;
        for (self.stack) |entry| {
            if (entry.local_clip) |lc| {
                const pt = lc.inv.apply(px, py);
                const d = if (lc.radii) |r|
                    roundedRectSdf(pt.x, pt.y, lc.rect, r)
                else
                    rectSdf(pt.x, pt.y, lc.rect);
                cov = @min(cov, std.math.clamp(0.5 - d * lc.aa_scale, 0.0, 1.0));
                if (cov <= 0.0) return 0.0;
            } else if (entry.rounded) |rc| {
                const d = roundedRectSdf(px, py, rc.rect, rc.radii);
                cov = @min(cov, std.math.clamp(0.5 - d, 0.0, 1.0));
                if (cov <= 0.0) return 0.0;
            }
        }
        return cov;
    }
};

pub fn computeAaScale(inv: transform.Affine2D) f32 {
    // Inverse of the average local-space step per viewport pixel.
    const sx = @sqrt(inv.a * inv.a + inv.b * inv.b);
    const sy = @sqrt(inv.c * inv.c + inv.d * inv.d);
    const step = @max(sx, sy);
    if (!std.math.isFinite(step) or step <= 1e-4) return 1.0;
    return std.math.clamp(1.0 / step, 0.05, 8.0);
}
