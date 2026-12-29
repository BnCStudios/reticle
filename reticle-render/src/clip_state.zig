const std = @import("std");
const layout_mod = @import("layout");
const transform = @import("transform.zig");
const corner_radii = @import("corner_radii.zig");
const box_sdf = @import("box_sdf.zig");
const pixel_ops = @import("pixel_ops.zig");
const ShapeMask = @import("shape_mask.zig").ShapeMask;

const roundedRectSdf = box_sdf.roundedRectSdf;
const rectSdf = box_sdf.rectSdf;

pub const TransformEntry = struct {
    mat: transform.Affine2D = transform.Affine2D.identity,
    inv: ?transform.Affine2D = transform.Affine2D.identity,
    is_identity: bool = true,
    aa_scale: f32 = 1.0,

    /// The distance, if the transform only moves by whole pixels.
    pub fn wholePixels(self: TransformEntry) ?[2]f32 {
        const m = self.mat;
        if (m.a != 1 or m.b != 0 or m.c != 0 or m.d != 1) return null;
        if (m.e != @floor(m.e) or m.f != @floor(m.f)) return null;
        return .{ m.e, m.f };
    }
};

pub const IntClip = struct {
    x0: i32,
    y0: i32,
    x1: i32,
    y1: i32,

    /// Coordinates beyond this are moved here.
    pub const limit = 1e6;

    pub fn full(w: u32, h: u32) IntClip {
        return .{ .x0 = 0, .y0 = 0, .x1 = @intCast(w), .y1 = @intCast(h) };
    }

    pub fn fromRect(r: layout_mod.Rect) IntClip {
        const x0: i32 = @intFromFloat(@floor(std.math.clamp(r.x, -limit, limit)));
        const y0: i32 = @intFromFloat(@floor(std.math.clamp(r.y, -limit, limit)));
        const x1: i32 = @intFromFloat(@ceil(std.math.clamp(r.x + r.w, -limit, limit)));
        const y1: i32 = @intFromFloat(@ceil(std.math.clamp(r.y + r.h, -limit, limit)));
        return .{ .x0 = x0, .y0 = y0, .x1 = x1, .y1 = y1 };
    }

    /// The pixels of which at least about a half is covered.
    pub fn rounded(r: layout_mod.Rect) IntClip {
        return .fromRect(.{ .x = @round(r.x), .y = @round(r.y), .w = @round(r.x + r.w) - @round(r.x), .h = @round(r.y + r.h) - @round(r.y) });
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

    /// Zero if the sides are in the wrong order.
    pub fn width(self: IntClip) u32 {
        return @intCast(@max(0, @as(i64, self.x1) - self.x0));
    }

    /// Zero if the sides are in the wrong order.
    pub fn height(self: IntClip) u32 {
        return @intCast(@max(0, @as(i64, self.y1) - self.y0));
    }
};

pub const RoundedClip = struct {
    rect: layout_mod.Rect,
    radii: corner_radii.ResolvedCornerRadii,
    /// Null for a shape that `aa_fill` cannot represent.
    mask: ?ShapeMask = null,

    fn coverageAt(self: *const RoundedClip, px: f32, py: f32) f32 {
        if (self.mask) |*m| return @as(f32, @floatFromInt(m.row(@intFromFloat(@floor(py))).at(@intFromFloat(@floor(px))))) / 255.0;
        return std.math.clamp(0.5 - roundedRectSdf(px, py, self.rect, self.radii), 0.0, 1.0);
    }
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

    pub fn isComplex(self: *const ClipEntry) bool {
        return self.rounded != null or self.local_clip != null;
    }

    pub fn deinit(self: *ClipEntry, allocator: std.mem.Allocator) void {
        if (self.rounded) |*r| if (r.mask) |*m| m.deinit(allocator);
        self.* = undefined;
    }
};

pub const ClipState = struct {
    stack: []const ClipEntry,
    has_complex: bool,
    /// The whole picture, also if only a part of it is painted.
    picture: IntClip = everything,
    /// A part of the box that is being painted.
    part: IntClip = everything,

    const everything: IntClip = .{ .x0 = -1 << 24, .y0 = -1 << 24, .x1 = 1 << 24, .y1 = 1 << 24 };

    pub fn bounds(self: ClipState) IntClip {
        return self.stack[self.stack.len - 1].bounds.intersect(self.part);
    }

    pub fn coverageAt(self: ClipState, px: f32, py: f32) f32 {
        if (!self.has_complex) return 1.0;
        var cov: f32 = 1.0;
        for (self.stack) |*entry| {
            if (entry.local_clip) |lc| {
                const pt = lc.inv.apply(px, py);
                const d = if (lc.radii) |r|
                    roundedRectSdf(pt.x, pt.y, lc.rect, r)
                else
                    rectSdf(pt.x, pt.y, lc.rect);
                cov = @min(cov, std.math.clamp(0.5 - d * lc.aa_scale, 0.0, 1.0));
                if (cov <= 0.0) return 0.0;
            } else if (entry.rounded) |*rc| {
                cov *= rc.coverageAt(px, py);
                if (cov <= 0.0) return 0.0;
            }
        }
        return cov;
    }

    /// Multiplies the coverage of the pixels from `x0` on in row `y` by the clips'.
    pub fn applyRow(self: ClipState, y: i32, x0: i32, coverage: []u8) void {
        if (!self.has_complex) return;
        const py = @as(f32, @floatFromInt(y)) + 0.5;
        for (self.stack, 0..) |*entry, depth| {
            if (entry.rounded) |*rc| if (rc.mask) |*m| {
                m.apply(y, x0, coverage);
                continue;
            };
            if (entry.rounded == null and entry.local_clip == null) continue;
            const alone: ClipState = .{ .stack = self.stack[depth..][0..1], .has_complex = true };
            for (coverage, 0..) |*c, i| {
                if (c.* == 0) continue;
                const px = @as(f32, @floatFromInt(x0 + @as(i32, @intCast(i)))) + 0.5;
                c.* = pixel_ops.mulDiv255(c.*, pixel_ops.unitToByte(alone.coverageAt(px, py)));
            }
        }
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
