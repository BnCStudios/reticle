//! Isolated comparison-stage compositor for pinned Chromium RGB8/A8.
const std = @import("std");
const comp = @import("cascade").PeelComposition;
const cov = @import("polygon_coverage.zig");
const blur = @import("blur10.zig");
pub const Error = error{ UnsupportedPeelPaint, UnprovedBlurScope, OutOfMemory };
pub const Scope = struct {
    source_draws: u8,
    outer_rounding: bool = false,
    separate_backdrop: bool = false,
};
pub const Result = struct {
    rgb: [][3]u8,
    alpha: []u8,
};
fn inside(r: comp.Rect64, x: i64, y: i64) bool {
    return x >= r.x and y >= r.y and x < r.x + r.width and y < r.y + r.height;
}
fn integral(r: comp.Rect64) bool {
    return @mod(r.x, 64) == 0 and @mod(r.y, 64) == 0 and r.width % 64 == 0 and r.height % 64 == 0 and r.width != 0 and r.height != 0;
}
fn coefficient(v: u8, a: u8) u8 {
    return @intCast((@as(u32, v) * (@as(u32, a) + 1)) >> 8);
}
pub fn sourceMask(allocator: std.mem.Allocator, plan: comp.Plan, w: u32, h: u32, scope: Scope) Error![]u8 {
    if (w == 0 or h == 0 or @as(u64, w) * h > 100_000 or scope.source_draws != 1 or scope.outer_rounding or scope.separate_backdrop or
        !integral(plan.filter_source_clip) or (if (plan.ancestor_output_clip) |r| !integral(r) else false) or
        plan.peel_local.count != plan.peel_page.count or plan.peel_page.count < 3 or plan.peel_page.count > 8)
        return error.UnsupportedPeelPaint;
    const page = plan.peel_page.points[0..plan.peel_page.count];
    const local = plan.peel_local.points[0..plan.peel_local.count];
    for (page, 0..) |p, i| {
        const q = page[(i + 1) % page.len];
        const dx = @abs(q.x_640000 - p.x_640000);
        const dy = @abs(q.y_640000 - p.y_640000);
        if (@mod(p.x_640000, 640000) != 0 or @mod(p.y_640000, 640000) != 0 or
            p.x_640000 < 0 or p.y_640000 < 0 or
            p.x_640000 > @as(i64, w) * 640000 or p.y_640000 > @as(i64, h) * 640000 or
            (dx != 0 and dy != 0 and dx != dy)) return error.UnsupportedPeelPaint;
    }
    const out = try allocator.alloc(u8, w * h);
    errdefer allocator.free(out);
    @memset(out, 0);
    for (0..h) |y| for (0..w) |x| {
        const px: i64 = @intCast(x);
        const py: i64 = @intCast(y);
        const tx = px * 64 + 32;
        const ty = py * 64 + 32;
        if (!inside(plan.filter_source_clip, tx, ty)) continue;
        const at = plan.peel_axes.localPoint(.{ .x = tx, .y = ty }) catch return error.UnsupportedPeelPaint;
        if (@mod(at.x, 64) != 32 or @mod(at.y, 64) != 32) return error.UnsupportedPeelPaint;
        const a8 = if (at.x < 0 or at.y < 0) 0 else cov.alpha(local, std.math.cast(u32, @divFloor(at.x, 64)) orelse return error.UnsupportedPeelPaint, std.math.cast(u32, @divFloor(at.y, 64)) orelse return error.UnsupportedPeelPaint);
        if (a8 != cov.alpha(page, @intCast(x), @intCast(y))) return error.UnsupportedPeelPaint;
        out[y * w + x] = a8;
    };
    return out;
}
pub fn paint(allocator: std.mem.Allocator, plan: comp.Plan, w: u32, h: u32, scope: Scope, ink: [3]u8, bg: [3]u8) Error!Result {
    // The calibrated byte domain is specific to this filter. Do not use
    // it for another radius, opacity, ink or unsupported upstream layer.
    if (plan.filter.blur_64 != 10 * 64 or plan.filter.x_64 != 4 * 64 or plan.filter.y_64 != 6 * 64 or
        plan.filter.alpha != 0.16 or !std.meta.eql(plan.filter.rgb, [3]f64{ 0, 0, 0 }))
        return error.UnsupportedPeelPaint;
    const source = try sourceMask(allocator, plan, w, h, scope);
    defer allocator.free(source);
    const shadow = try blur.filter(allocator, source, w, h, 4, 6, 41);
    defer allocator.free(shadow);
    const alpha = try allocator.alloc(u8, w * h);
    errdefer allocator.free(alpha);
    const rgb = try allocator.alloc([3]u8, w * h);
    errdefer allocator.free(rgb);
    for (0..h) |y| for (0..w) |x| {
        const i = y * w + x;
        if (plan.ancestor_output_clip) |r| {
            const px = @as(i64, @intCast(x)) * 64 + 32;
            const py = @as(i64, @intCast(y)) * 64 + 32;
            if (!inside(r, px, py)) {
                alpha[i] = 0;
                rgb[i] = bg;
                continue;
            }
        }
        // Compose source over its shadow in the transparent group FIRST.
        // Only then blend the filtered group over the verified opaque bed.
        const sa = source[i];
        const ga = sa + coefficient(shadow[i], 255 - sa);
        alpha[i] = ga;
        for (ink, bg, &rgb[i]) |fg, base, *dst|
            dst.* = coefficient(fg, sa) + coefficient(base, 255 - ga);
    };
    return .{ .rgb = rgb, .alpha = alpha };
}
