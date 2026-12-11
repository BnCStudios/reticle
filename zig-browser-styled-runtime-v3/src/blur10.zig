//! Isolated byte-domain calibration for pinned software sigma=10px.
//! No production filter/cascade wiring. Input owns a clipped A8 source and
//! its complete padding; preserve integral translation outside this kernel.
const std = @import("std");
const Error = error{ UnprovedBlurScope, OutOfMemory };
pub const radius = 27;
const width = 19;
const denom = width * width * width;
const half = denom / 2;
const weights = makeWeights();
fn makeWeights() [2 * radius + 1]u16 {
    @setEvalBranchQuota(20_000);
    var w: [2 * radius + 1]u16 = @splat(0);
    for (0..width) |i| for (0..width) |j| {
        for (0..width) |k| w[i + j + k] += 1;
    };
    return w;
}
fn sample(src: []const u8, w: u32, h: u32, x: i64, y: i64) u8 {
    if (x < 0 or y < 0 or x >= w or y >= h) return 0;
    return src[@as(usize, @intCast(y)) * w + @as(usize, @intCast(x))];
}
pub fn filter(a: std.mem.Allocator, clipped_source: []const u8, w: u32, h: u32, dx: i32, dy: i32, opacity_a8: u8) Error![]u8 {
    if (w == 0 or h == 0 or @as(u64, w) * h > 240_000 or clipped_source.len != @as(u64, w) * h or
        @abs(dx) > 256 or @abs(dy) > 256) return error.UnprovedBlurScope;
    // Include one full halo and translation margin. Caller must supply
    // source coverage in this padded rectangle rather than assume invisible
    // neighboring coverage. A detected nonzero edge refuses.
    const margin: u32 = radius + @max(@abs(dx), @abs(dy));
    if (w <= 2 * margin or h <= 2 * margin) return error.UnprovedBlurScope;
    for (clipped_source, 0..) |v, i| {
        if (v == 0) continue;
        const x = i % w;
        const y = i / w;
        if (x < margin or y < margin or x >= w - margin or y >= h - margin) return error.UnprovedBlurScope;
    }
    const tmp = try a.alloc(u8, w * h);
    defer a.free(tmp);
    const out = try a.alloc(u8, w * h);
    // Fuse the three windows per axis and round only at the boundary.
    // X before Y is part of the A8 contract: rounding is not commutative.
    for (0..h) |y| for (0..w) |x| {
        var sum: u32 = 0;
        for (weights, 0..) |weight, k| {
            sum += @as(u32, weight) * sample(clipped_source, w, h, @as(i64, @intCast(x)) + @as(i64, @intCast(k)) - radius, @intCast(y));
        }
        tmp[y * w + x] = @intCast((sum + half) / denom);
    };
    for (0..h) |y| for (0..w) |x| {
        var sum: u32 = 0;
        for (weights, 0..) |weight, k| {
            sum += @as(u32, weight) * sample(tmp, w, h, @as(i64, @intCast(x)) - dx, @as(i64, @intCast(y)) - dy + @as(i64, @intCast(k)) - radius);
        }
        const ba = (sum + half) / denom;
        out[y * w + x] = @intCast((ba * @as(u32, opacity_a8) + 127) / 255);
    };
    return out;
}

test "three width-19 windows preserve mass and center" {
    var sum: u32 = 0;
    for (weights, 0..) |entry, i| {
        sum += entry;
        try std.testing.expectEqual(entry, weights[weights.len - 1 - i]);
    }
    try std.testing.expectEqual(@as(u32, 6859), sum);
    try std.testing.expectEqual(@as(u16, 271), weights[radius]);
}
