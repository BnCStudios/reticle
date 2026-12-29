//! Blurred coverage as Skia's CPU rasterizer computes it: a small Gaussian,
//! three box filters in a row, or for sharp boxes a formula.
//!
//! Derived from Skia (SkMaskBlurFilter.cpp, SkGaussFilter.cpp, SkBlurMask.cpp),
//! Copyright 2017 Google LLC and 2006 The Android Open Source Project; see
//! LICENSE.skia beside this package's sources.

const std = @import("std");

const max_sigma = 128.0;
const max_window = 256;

pub const Blur = union(enum) {
    none,
    gauss: Gauss,
    boxes: Boxes,

    pub fn init(sigma: f32) Blur {
        if (!(sigma >= 1.0 / 3.0)) return .none;
        const s: f64 = @min(sigma, max_sigma);
        return if (s < 2) .{ .gauss = .init(s) } else .{ .boxes = .init(s) };
    }

    /// How many pixels the blur reaches beyond the shape.
    pub fn border(self: Blur) u31 {
        return switch (self) {
            .none => 0,
            inline else => |b| b.border,
        };
    }

    /// Blurs in place. What lies outside of the picture counts as empty.
    pub fn apply(self: Blur, allocator: std.mem.Allocator, mask: []u8, width: usize, height: usize) error{OutOfMemory}!void {
        if (self == .none or width == 0 or height == 0) return;
        const line = try allocator.alloc(u8, @max(width, height));
        defer allocator.free(line);
        switch (self) {
            .none => unreachable,
            .gauss => |g| {
                columns(g, mask, line, width, height);
                rows(g, mask, line, width, height);
            },
            .boxes => |b| {
                rows(b, mask, line, width, height);
                columns(b, mask, line, width, height);
            },
        }
    }

    fn rows(filter: anytype, mask: []u8, line: []u8, width: usize, height: usize) void {
        for (0..height) |y| {
            const row = mask[y * width ..][0..width];
            @memcpy(line[0..width], row);
            filter.apply(line[0..width], row, 1);
        }
    }

    fn columns(filter: anytype, mask: []u8, line: []u8, width: usize, height: usize) void {
        for (0..width) |x| {
            for (line[0..height], 0..) |*v, y| v.* = mask[y * width + x];
            filter.apply(line[0..height], mask[x..], width);
        }
    }
};

const Gauss = struct {
    /// The weight of the pixel itself and of its neighbours, in 0.16 fixed point.
    factors: [max_factors]u16,
    border: u31,

    const max_factors = 6;

    fn init(sigma: f64) Gauss {
        const variance = sigma * sigma;
        const d = @exp(variance);
        var b: [max_factors + 1]f64 = @splat(0);
        b[0] = bessel(variance, 0);
        b[1] = bessel(variance, 1);
        var gauss: [max_factors + 1]f64 = @splat(0);
        gauss[0] = b[0] / d;
        gauss[1] = b[1] / d;
        var n: usize = 1;
        while (gauss[n] > 0.01 and n < max_factors) : (n += 1) {
            b[n + 1] = -(2.0 * @as(f64, @floatFromInt(n)) / variance) * b[n] + b[n - 1];
            gauss[n + 1] = b[n + 1] / d;
        }
        const total = gauss[0] + sides(gauss[0..n]);
        for (gauss[0..n]) |*v| v.* /= total;
        gauss[0] = 1.0 - sides(gauss[0..n]);
        var out: Gauss = .{ .factors = @splat(0), .border = @intCast(n - 1) };
        for (out.factors[0..n], gauss[0..n]) |*to, v| to.* = @intFromFloat(@min(65535.0, @round(v * 65536.0)));
        return out;
    }

    /// The modified Bessel function of the first kind, of order 0 or 1.
    fn bessel(t: f64, order: u1) f64 {
        const quarter = t * t / 4.0;
        var factor: f64 = if (order == 0) 1.0 else t / 2.0;
        var sum = factor;
        var k: f64 = 1;
        while (factor > 1e-6) : (k += 1) {
            factor *= quarter / (k * (k + order));
            sum += factor;
        }
        return sum;
    }

    fn sides(gauss: []const f64) f64 {
        var sum: f64 = 0;
        var i = gauss.len;
        while (i > 1) {
            i -= 1;
            sum += 2.0 * gauss[i];
        }
        return sum;
    }

    fn apply(self: Gauss, from: []const u8, to: []u8, stride: usize) void {
        for (0..from.len) |i| {
            var sum: u32 = 0x80 + weighed(from[i], self.factors[0]);
            for (1..@as(usize, self.border) + 1) |k| {
                if (i >= k) sum += weighed(from[i - k], self.factors[k]);
                if (i + k < from.len) sum += weighed(from[i + k], self.factors[k]);
            }
            to[i * stride] = @intCast(@min(255, sum >> 8));
        }
    }

    fn weighed(v: u8, factor: u16) u32 {
        return ((@as(u32, v) << 8) * factor) >> 16;
    }
};

const Boxes = struct {
    /// How far each of the three filters looks back.
    lengths: [3]usize,
    weight: u64,
    border: u31,

    fn init(sigma: f64) Boxes {
        const window: u31 = @intFromFloat(@floor(sigma * 3.0 * @sqrt(2.0 * std.math.pi) / 4.0 + 0.5));
        const odd = window % 2 == 1;
        const w: f64 = @floatFromInt(window);
        const divisor = if (odd) w * w * w else w * w * w + w * w;
        return .{
            .lengths = .{ window - 1, window - 1, if (odd) window - 1 else window },
            .weight = @intFromFloat(@round(1.0 / divisor * (1 << 32))),
            .border = if (odd) 3 * ((window - 1) / 2) else 3 * (window / 2) - 1,
        };
    }

    fn apply(self: Boxes, from: []const u8, to: []u8, stride: usize) void {
        var past: [3][max_window]u32 = @splat(@splat(0));
        var cursor: [3]usize = @splat(0);
        var sums: [3]u32 = @splat(0);
        for (0..from.len + self.border) |i| {
            var value: u32 = if (i < from.len) from[i] else 0;
            var leaving: [3]u32 = undefined;
            for (&sums, &leaving) |*sum, *v| {
                v.* = value;
                sum.* += value;
                value = sum.*;
            }
            if (i >= self.border) to[(i - self.border) * stride] = @intCast((self.weight * value + (1 << 31)) >> 32);
            for (&sums, leaving, &past, &cursor, self.lengths) |*sum, v, *ring, *at, length| {
                sum.* -= ring[at.*];
                ring[at.*] = v;
                at.* = if (at.* + 1 < length) at.* + 1 else 0;
            }
        }
    }
};

/// The blur of a sharp box, which is a product of one curve for each axis.
pub const BoxCurve = struct {
    sigma: f32,
    /// The length of the blurred edge.
    size: u31,

    pub fn init(sigma: f32) BoxCurve {
        const s = @min(sigma, max_sigma);
        return .{ .sigma = s, .size = @intFromFloat(@ceil(6.0 * s)) };
    }

    pub fn border(self: BoxCurve) u31 {
        return self.size / 2;
    }

    /// Fills in one axis of a box, `border()` pixels wider on both sides.
    pub fn fill(self: BoxCurve, out: []u8) void {
        const width: i32 = @intCast(out.len);
        const length = width - self.size;
        if (length < self.size) {
            // The blurred edges meet.
            const span = @as(f32, @floatFromInt(length)) / (2.0 * self.sigma);
            for (out, 0..) |*v, i| {
                const x = 1.5 - (@as(f32, @floatFromInt(i)) + 0.5) / (2.0 * self.sigma);
                v.* = @intFromFloat(std.math.clamp(255.0 * (integral(x) - integral(x + span)), 0, 255));
            }
            return;
        }
        const centre = (@as(i32, self.size) & ~@as(i32, 1)) - 1;
        const sharp = width - self.size - centre;
        for (out, 0..) |*v, i| {
            const from_middle: i32 = @intCast(@abs(2 * @as(i32, @intCast(i)) + 1 - width));
            v.* = self.at(@max(0, (from_middle - sharp) >> 1));
        }
    }

    fn at(self: BoxCurve, i: i32) u8 {
        if (i <= 0) return 255;
        const centre: i32 = self.size / 2;
        const x = (@as(f32, @floatFromInt(centre - i)) - 0.5) * (1.0 / (2.0 * self.sigma));
        return 255 - @as(u8, @intFromFloat(255.0 * integral(x)));
    }

    /// The area right of `x` under a box convolved with itself three times.
    fn integral(x: f32) f32 {
        if (x > 1.5) return 0;
        if (x < -1.5) return 1;
        const x2 = x * x;
        const x3 = x2 * x;
        if (x > 0.5) return 0.5625 - (x3 / 6.0 - 3.0 * x2 * 0.25 + 1.125 * x);
        if (x > -0.5) return 0.5 - (0.75 * x - x3 / 3.0);
        return 0.4375 + (-x3 / 6.0 - 3.0 * x2 * 0.25 - 1.125 * x);
    }
};
