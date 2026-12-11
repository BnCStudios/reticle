//! Analytic area for a convex polygon against one device pixel. 45-degree,
//! half-grid prerequisites are established against original box coordinates.
const std = @import("std");
const fine: f64 = 640000;
const P = struct { x: f64, y: f64 };
fn dist(p: P, edge: u2) f64 {
    return switch (edge) {
        0 => p.x,
        1 => 1 - p.x,
        2 => p.y,
        3 => 1 - p.y,
    };
}
fn cut(old: []const P, new: *[16]P, edge: u2) []const P {
    if (old.len == 0) return new[0..0];
    var a = old[old.len - 1];
    var da = dist(a, edge);
    var used: usize = 0;
    for (old) |b| {
        const db = dist(b, edge);
        if ((da < 0) != (db < 0)) {
            const u = da / (da - db);
            new[used] = .{ .x = a.x + (b.x - a.x) * u, .y = a.y + (b.y - a.y) * u };
            used += 1;
        }
        if (db >= 0) {
            new[used] = b;
            used += 1;
        }
        a = b;
        da = db;
    }
    return new[0..used];
}
pub fn alpha(points: anytype, x: u32, y: u32) u8 {
    var poly: [16]P = undefined;
    var scratch: [16]P = undefined;
    std.debug.assert(points.len >= 3 and points.len <= 8);
    for (points, poly[0..points.len]) |pt, *dst| dst.* = .{
        .x = @as(f64, @floatFromInt(pt.x_640000 - @as(i64, x) * 640000)) / fine,
        .y = @as(f64, @floatFromInt(pt.y_640000 - @as(i64, y) * 640000)) / fine,
    };
    var a = cut(poly[0..points.len], &scratch, 0);
    a = cut(a, &poly, 1);
    a = cut(a, &scratch, 2);
    a = cut(a, &poly, 3);
    if (a.len < 3) return 0;
    var prev = a[a.len - 1];
    var twice: f64 = 0;
    for (a) |pt| {
        twice += prev.x * pt.y - prev.y * pt.x;
        prev = pt;
    }
    // Integer vertices and unit slopes yield coverage on a half-pixel
    // lattice. Snap the exact analytic area to that lattice before 8-bit
    // quantization; floating cancellation must not round 0.5 down.
    const exact_half_cells = @round(std.math.clamp(@abs(twice), 0, 2));
    return @intFromFloat(@round(exact_half_cells * 127.5));
}

/// Native software RGB8 half-coverage source-over. With A8=128 the
/// premultiplied source scales by (128+1)/256, and the opaque destination
/// by (256-128)/256. Both use unsigned truncation independently.
pub fn opaqueHalf(source: u8, destination: u8) u8 {
    return @intCast(@as(u32, source) * 129 / 256 + @as(u32, destination) * 128 / 256);
}

test "opaque half coverage preserves separate source and destination byte rounding" {
    try std.testing.expectEqual(@as(u8, 227), opaqueHalf(213, 241));
    try std.testing.expectEqual(@as(u8, 140), opaqueHalf(49, 233));
    try std.testing.expectEqual(@as(u8, 167), opaqueHalf(115, 220));
    try std.testing.expectEqual(@as(u8, 128), opaqueHalf(255, 0));
    try std.testing.expectEqual(@as(u8, 127), opaqueHalf(0, 255));
}
