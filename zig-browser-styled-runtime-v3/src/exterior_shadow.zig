const std = @import("std");

// A bounded scale-one software raster model. Source blur radius is an
// even count of CSS pixels; this lane supplies integer sigma >= 2 only.
// Three centered integer moving windows approximate the Gaussian as
// prescribed for discrete raster blur, with one quantization per axis.
pub const Kernel = struct {
    radius: i32,
    total: u32,
    reciprocal: u64,
    prefix: [92]u32,

    pub fn init(blur_px: u32) error{UnsupportedExteriorBlur}!Kernel {
        if (blur_px < 4 or blur_px > 32 or blur_px % 2 != 0)
            return error.UnsupportedExteriorBlur;
        const sigma: f64 = @floatFromInt(blur_px / 2);
        const main: usize = @intFromFloat(@floor(sigma * (3 * @sqrt(2 * std.math.pi) / 4.0) + 0.5));
        const widths = [3]usize{ main, main, main + @intFromBool(main % 2 == 0) };
        const radius = (widths[0] + widths[1] + widths[2] - 3) / 2;
        var result: Kernel = .{ .radius = @intCast(radius), .total = 1, .reciprocal = 0, .prefix = @splat(0) };
        var distribution: [91]u32 = @splat(0);
        distribution[0] = 1;
        var extent: usize = 1;
        for (widths) |width| {
            var next: [91]u32 = @splat(0);
            for (distribution[0..extent], 0..) |weight, at|
                for (0..width) |i| {
                    next[at + i] += weight;
                };
            extent += width - 1;
            result.total *= @intCast(width);
            distribution = next;
        }
        for (distribution[0..extent], 0..) |weight, i| result.prefix[i + 1] = result.prefix[i] + weight;
        result.reciprocal = ((@as(u64, 1) << 32) + result.total / 2) / result.total;
        return result;
    }

    pub fn axis(self: Kernel, sample: i32, size: i32) u32 {
        const n = 2 * self.radius + 1;
        const low: usize = @intCast(std.math.clamp(self.radius + sample - size + 1, 0, n));
        const high: usize = @intCast(std.math.clamp(self.radius + sample + 1, 0, n));
        return self.prefix[high] - self.prefix[low];
    }
    fn quantize(self: Kernel, v: u32) u32 {
        // Quantize each axis once with a rounded 32-bit reciprocal, not
        // direct division, which disagrees at some half-coverage ties.
        return @intCast((self.reciprocal * v + (@as(u64, 1) << 31)) >> 32);
    }
    pub fn coverage(self: Kernel, x: i32, y: i32, width: i32, height: i32) u8 {
        const row = self.quantize(255 * self.axis(x, width));
        return @intCast(self.quantize(row * self.axis(y, height)));
    }
};

/// The stock rectangle fast path has a different raster than the general
/// mask filter. Once both axes fit its stretchable center, the edge samples
/// are an analytic integral convolved with a half-plane.
pub const Mask = union(enum) {
    discrete: Kernel,
    stretched_rect: u32,

    pub fn init(blur: u32, width: u32, height: u32) !Mask {
        const kernel = try Kernel.init(blur);
        const reusable_width = 3 * blur + 3;
        return if (width >= reusable_width and height >= reusable_width)
            .{ .stretched_rect = blur }
        else
            .{ .discrete = kernel };
    }

    pub fn pad(self: Mask) i32 {
        return switch (self) {
            .discrete => |k| k.radius,
            .stretched_rect => |blur| @intCast(3 * blur / 2),
        };
    }

    pub fn coverage(self: Mask, x: i32, y: i32, w: i32, h: i32) u8 {
        return switch (self) {
            .discrete => |k| k.coverage(x, y, w, h),
            .stretched_rect => |blur| @intCast((rectEdge(blur, x, w) * rectEdge(blur, y, h) + 127) / 255),
        };
    }
};

fn rectEdge(blur: u32, sample: i32, size: i32) u32 {
    // Integrate the cubic spline from an exact pixel center. The plateau
    // lies at each edge's interior support boundary and handles stretching.
    const near = @min(sample, size - 1 - sample);
    const x = (@as(f32, @floatFromInt(near)) + 0.5) / @as(f32, @floatFromInt(blur));
    const tail = if (x >= 1.5) 0.0 else if (x <= -1.5) 1.0 else if (x >= 0.5)
        cube(1.5 - x) / 6.0
    else if (x >= -0.5)
        0.5 - (0.75 * x - cube(x) / 3.0)
    else
        1.0 - cube(1.5 + x) / 6.0;
    return 255 - @as(u32, @intFromFloat(255.0 * tail));
}

fn cube(x: f32) f32 {
    return x * x * x;
}

/// Coverage-increment convention of the pinned stock A8 SrcOver path.
/// Preserve alpha through the paper-independent retained paint order.
pub fn maskAlpha(alpha: u8, mask: u8) u8 {
    return @intCast(@as(u32, alpha) * (@as(u32, mask) + 1) / 256);
}

test "exact fixed kernel and endpoints" {
    const k = try Kernel.init(16);
    try std.testing.expectEqual(@as(i32, 21), k.radius);
    try std.testing.expectEqual(@as(u32, 3375), k.total);
    try std.testing.expectEqual(@as(u8, 255), k.coverage(40, 42, 101, 95));
    try std.testing.expectEqual(@as(u8, 0), k.coverage(-22, 42, 101, 95));
    try std.testing.expectEqual(@as(u8, 5), maskAlpha(38, 33));
    try std.testing.expectError(error.UnsupportedExteriorBlur, Kernel.init(2));
}
