const std = @import("std");
const layout_mod = @import("layout");
const corner_radii = @import("corner_radii.zig");

pub fn rectSdf(px: f32, py: f32, rect: layout_mod.Rect) f32 {
    const dx = @max(rect.x - px, px - (rect.x + rect.w));
    const dy = @max(rect.y - py, py - (rect.y + rect.h));
    return @max(dx, dy);
}

/// Signed distance to a rounded rectangle: exact for circular corners, and to first order for elliptical ones.
/// Negative inside, zero on boundary, positive outside.
pub fn roundedRectSdf(
    px: f32,
    py: f32,
    rect: layout_mod.Rect,
    radii: corner_radii.ResolvedCornerRadii,
) f32 {
    const x0 = rect.x;
    const y0 = rect.y;
    const x1 = rect.x + rect.w;
    const y1 = rect.y + rect.h;

    // The box is what all sides and corners leave over. Opposite corners may be so large that a
    // point is near both.
    var d = @max(x0 - px, px - x1, y0 - py, py - y1);
    if (radii.tl_x > 0.0 and radii.tl_y > 0.0 and px < x0 + radii.tl_x and py < y0 + radii.tl_y) {
        d = @max(d, cornerArcSdf((x0 + radii.tl_x) - px, (y0 + radii.tl_y) - py, radii.tl_x, radii.tl_y));
    }
    if (radii.tr_x > 0.0 and radii.tr_y > 0.0 and px > x1 - radii.tr_x and py < y0 + radii.tr_y) {
        d = @max(d, cornerArcSdf(px - (x1 - radii.tr_x), (y0 + radii.tr_y) - py, radii.tr_x, radii.tr_y));
    }
    if (radii.br_x > 0.0 and radii.br_y > 0.0 and px > x1 - radii.br_x and py > y1 - radii.br_y) {
        d = @max(d, cornerArcSdf(px - (x1 - radii.br_x), py - (y1 - radii.br_y), radii.br_x, radii.br_y));
    }
    if (radii.bl_x > 0.0 and radii.bl_y > 0.0 and px < x0 + radii.bl_x and py > y1 - radii.bl_y) {
        d = @max(d, cornerArcSdf((x0 + radii.bl_x) - px, py - (y1 - radii.bl_y), radii.bl_x, radii.bl_y));
    }
    return d;
}

fn cornerArcSdf(ex: f32, ey: f32, rx: f32, ry: f32) f32 {
    if (@abs(rx - ry) <= 1e-4) {
        return @sqrt(ex * ex + ey * ey) - rx;
    }
    const nx = ex / rx;
    const ny = ey / ry;
    const k0 = @sqrt(nx * nx + ny * ny);
    if (k0 <= 1e-6) return -@min(rx, ry);
    const gx = nx / rx;
    const gy = ny / ry;
    const k1 = @sqrt(gx * gx + gy * gy);
    if (k1 <= 1e-6) {
        // Very round corners: the same, but without numbers this small.
        const least = @min(rx, ry);
        return (k0 - 1.0) * k0 * least / std.math.hypot(nx * (least / rx), ny * (least / ry));
    }
    return (k0 - 1.0) * k0 / k1;
}
