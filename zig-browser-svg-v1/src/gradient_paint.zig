const std = @import("std");
const svg = @import("svg.zig");
const transform = @import("transform.zig");
const raster = @import("raster.zig");

const BBox = raster.BBox;

pub fn sampleGradient(
    g: svg.Gradient,
    dev_x: f32,
    dev_y: f32,
    inv_shape_mat: ?transform.Matrix,
    local_bbox: ?BBox,
) svg.Color {
    var pt = if (inv_shape_mat) |im| im.apply(.{ .x = dev_x, .y = dev_y }) else transform.Point{ .x = dev_x, .y = dev_y };

    if (g.units == .object_bounding_box) {
        if (local_bbox) |bb| {
            const bw = bb.width();
            const bh = bb.height();
            if (bw > 1e-5 and bh > 1e-5) {
                pt.x = (pt.x - bb.min_x) / bw;
                pt.y = (pt.y - bb.min_y) / bh;
            }
        }
    }

    if (g.transform.inverse()) |inv_g| {
        pt = inv_g.apply(pt);
    }

    const raw_t: f32 = switch (g.kind) {
        .linear => blk: {
            const dx = g.x2 - g.x1;
            const dy = g.y2 - g.y1;
            const denom = dx * dx + dy * dy;
            if (denom < 1e-8) break :blk 0.0;
            break :blk ((pt.x - g.x1) * dx + (pt.y - g.y1) * dy) / denom;
        },
        .radial => blk: {
            if (g.r <= 1e-5) break :blk 1.0;
            const dx = pt.x - g.cx;
            const dy = pt.y - g.cy;
            break :blk @sqrt(dx * dx + dy * dy) / g.r;
        },
    };

    const t: f32 = switch (g.spread) {
        .pad => std.math.clamp(raw_t, 0.0, 1.0),
        .repeat => raw_t - @floor(raw_t),
        .reflect => blk: {
            const m = raw_t - 2.0 * @floor(raw_t * 0.5);
            break :blk if (m <= 1.0) m else 2.0 - m;
        },
    };

    const stops = g.stops;
    if (stops.len == 0) return svg.Color.transparent;
    if (t <= stops[0].offset or stops.len == 1) return applyStopOpacity(stops[0]);
    if (t >= stops[stops.len - 1].offset) return applyStopOpacity(stops[stops.len - 1]);

    var i: usize = 0;
    while (i + 1 < stops.len) : (i += 1) {
        const s0 = stops[i];
        const s1 = stops[i + 1];
        if (t >= s0.offset and t <= s1.offset) {
            const span = s1.offset - s0.offset;
            const u = if (span > 1e-6) (t - s0.offset) / span else 0.0;
            const c0 = applyStopOpacity(s0);
            const c1 = applyStopOpacity(s1);
            return .{
                .r = lerpU8(c0.r, c1.r, u),
                .g = lerpU8(c0.g, c1.g, u),
                .b = lerpU8(c0.b, c1.b, u),
                .a = lerpU8(c0.a, c1.a, u),
            };
        }
    }
    return applyStopOpacity(stops[stops.len - 1]);
}

fn applyStopOpacity(s: svg.GradientStop) svg.Color {
    return .{
        .r = s.color.r,
        .g = s.color.g,
        .b = s.color.b,
        .a = @intFromFloat(std.math.round(@as(f32, @floatFromInt(s.color.a)) * s.opacity)),
    };
}

fn lerpU8(a: u8, b: u8, t: f32) u8 {
    const fa: f32 = @floatFromInt(a);
    const fb: f32 = @floatFromInt(b);
    return @intFromFloat(std.math.round(std.math.clamp(fa + (fb - fa) * t, 0.0, 255.0)));
}
