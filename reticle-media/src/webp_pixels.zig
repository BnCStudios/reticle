//! VP8 keyframe reconstruction (RFC 6386, sections 12, 14 and 15).
//! Prediction reads unfiltered neighbors, so filtering is a separate pass.

const std = @import("std");
const Allocator = std.mem.Allocator;

pub const Frame = struct {
    width: usize,
    height: usize,
    storage: []u8,
    y: Plane,
    u: Plane,
    v: Plane,

    /// The caller has checked the VP8 14-bit dimensions against Limits.
    /// Pad to whole macroblocks, including the chroma planes, then crop
    /// when writing RGBA. The allocation is at most 384 bytes per block.
    pub fn init(allocator: Allocator, width: u32, height: u32) error{OutOfMemory}!Frame {
        const stride = std.mem.alignForward(usize, width, 16);
        const size = stride * std.mem.alignForward(usize, height, 16);
        const storage = try allocator.alloc(u8, size + size / 2);
        return .{
            .width = width,
            .height = height,
            .storage = storage,
            .y = .{ .samples = storage[0..size], .stride = stride },
            .u = .{ .samples = storage[size..][0 .. size / 4], .stride = stride / 2 },
            .v = .{ .samples = storage[size + size / 4 ..], .stride = stride / 2 },
        };
    }

    pub fn deinit(self: *Frame, allocator: Allocator) void {
        allocator.free(self.storage);
        self.* = undefined;
    }

    pub fn reconstruct(
        self: *Frame,
        mb_x: usize,
        mb_y: usize,
        luma_mode: u8,
        b_modes: *const [16]u8,
        uv_mode: u8,
        coeffs: *const [25][16]i32,
    ) void {
        var dc: [16]i32 = undefined;
        if (luma_mode != 4) {
            self.y.predict(16, mb_x, mb_y, luma_mode);
            dc = inverseWalsh(&coeffs[24]);
        }
        for (0..16) |block| {
            const x = 16 * mb_x + 4 * (block % 4);
            const y = 16 * mb_y + 4 * (block / 4);
            // In B_PRED, the next prediction uses these reconstructed pixels.
            if (luma_mode == 4) self.y.predict4(x, y, b_modes[block]);
            const first = if (luma_mode == 4) coeffs[block][0] else dc[block];
            self.y.addResidual(x, y, &coeffs[block], first);
        }
        for ([_]Plane{ self.u, self.v }, 0..) |plane, c| {
            plane.predict(8, mb_x, mb_y, uv_mode);
            for (0..4) |block| {
                const x = 8 * mb_x + 4 * (block % 2);
                const y = 8 * mb_y + 4 * (block / 2);
                const values = &coeffs[16 + 4 * c + block];
                plane.addResidual(x, y, values, values[0]);
            }
        }
    }

    pub fn filter(
        self: *Frame,
        mb_x: usize,
        mb_y: usize,
        simple: bool,
        level: u8,
        sharpness: u8,
        inner: bool,
    ) void {
        if (level == 0) return;
        const limits = Filter.init(simple, level, sharpness);
        limits.block(self.y, 16, mb_x, mb_y, inner);
        if (!simple) {
            limits.block(self.u, 8, mb_x, mb_y, inner);
            limits.block(self.v, 8, mb_x, mb_y, inner);
        }
    }

    pub fn writeRgba(self: *Frame, rgba: []u8) void {
        for (0..self.height) |y| {
            const row = (y / 2) * self.u.stride;
            const other = adjacentChroma(y, self.height) * self.u.stride;
            for (0..self.width) |x| {
                const col = x / 2;
                const neighbor = adjacentChroma(x, self.width);
                const u = self.u.interpolate(row, other, col, neighbor);
                const v = self.v.interpolate(row, other, col, neighbor);
                const offset = (y * self.width + x) * 4;
                rgba[offset..][0..4].* = toRgba(self.y.samples[y * self.y.stride + x], u, v);
            }
        }
    }
};

fn clip(value: i32) u8 {
    return @intCast(std.math.clamp(value, 0, 255));
}

fn walsh(a: i32, b: i32, c: i32, d: i32) [4]i32 {
    return .{ (a + d) + (b + c), (a - d) + (b - c), (a + d) - (b + c), (a - d) - (b - c) };
}

fn inverseWalsh(values: *const [16]i32) [16]i32 {
    var temp: [16]i32 = undefined;
    for (0..4) |x| {
        const col = walsh(values[x], values[4 + x], values[8 + x], values[12 + x]);
        for (col, 0..) |v, y| temp[4 * y + x] = v;
    }
    var dc: [16]i32 = undefined;
    for (0..4) |y| {
        const row = temp[4 * y ..][0..4];
        const out = walsh(row[0], row[1], row[2], row[3]);
        for (out, 0..) |v, x| dc[4 * y + x] = (v + 3) >> 3;
    }
    return dc;
}

// Even a legal coefficient token can have a large magnitude after
// dequantization. Keep the products wide until the fixed-point shift.
fn scaled(v: i32, comptime factor: i32) i32 {
    return @intCast((@as(i64, v) * factor) >> 16);
}

fn idct(a: i32, b: i32, c: i32, d: i32) [4]i32 {
    const odd0 = scaled(b, 85627) + scaled(d, 35468);
    const odd1 = scaled(b, 35468) - scaled(d, 85627);
    return .{ a + c + odd0, a - c + odd1, a - c - odd1, a + c - odd0 };
}

const Plane = struct {
    samples: []u8,
    stride: usize,

    fn addResidual(self: Plane, x: usize, y: usize, values: *const [16]i32, dc: i32) void {
        var temp: [16]i32 = undefined;
        for (0..4) |i| {
            const col = idct(if (i == 0) dc else values[i], values[i + 4], values[i + 8], values[i + 12]);
            for (col, 0..) |v, j| temp[j * 4 + i] = v;
        }
        for (0..4) |j| {
            const row = temp[4 * j ..][0..4];
            const output = self.samples[(y + j) * self.stride + x ..][0..4];
            for (output, idct(row[0], row[1], row[2], row[3])) |*sample, v| {
                sample.* = clip(@as(i32, sample.*) + ((v + 4) >> 3));
            }
        }
    }

    fn corner(self: Plane, x: usize, y: usize) u8 {
        if (y == 0) return 127;
        if (x == 0) return 129;
        return self.samples[(y - 1) * self.stride + x - 1];
    }

    fn predict(self: Plane, comptime size: usize, mb_x: usize, mb_y: usize, mode: u8) void {
        const x = mb_x * size;
        const y = mb_y * size;
        const start = y * self.stride + x;
        var top: [size]u8 = @splat(127);
        var left: [size]u8 = @splat(129);
        if (y != 0) top = self.samples[start - self.stride ..][0..size].*;
        if (x != 0) {
            for (&left, 0..) |*sample, i| sample.* = self.samples[start + i * self.stride - 1];
        }
        const p = self.corner(x, y);
        var dc: u8 = 128;
        if (mode == 0 and (x != 0 or y != 0)) {
            var sum: usize = 0;
            for (top, left) |a, l| {
                if (y != 0) sum += a;
                if (x != 0) sum += l;
            }
            const count: usize = if (x != 0 and y != 0) size * 2 else size;
            dc = @intCast((sum + count / 2) / count);
        }
        for (0..size) |j| {
            const row = self.samples[start + j * self.stride ..][0..size];
            switch (mode) {
                0 => @memset(row, dc),
                1 => row.* = top,
                2 => @memset(row, left[j]),
                3 => {
                    for (row, top) |*sample, a| sample.* = clip(@as(i32, a) + left[j] - p);
                },
                else => unreachable,
            }
        }
    }

    fn predict4(self: Plane, x: usize, y: usize, mode: u8) void {
        // Walk up the left edge, around the corner at e[5], then across
        // eight top samples. Duplicate the endpoints for smoothing.
        var e: [15]u8 = undefined;
        e[5] = self.corner(x, y);
        for (0..4) |i| e[4 - i] = if (x == 0) 129 else self.samples[(y + i) * self.stride + x - 1];
        for (0..8) |i| {
            // Blocks 7, 11 and 15 use block 3's above-right pixels.
            const above = if (i >= 4 and x % 16 == 12) y - y % 16 else y;
            e[6 + i] = if (above == 0) 127 else self.samples[(above - 1) * self.stride + @min(x + i, self.stride - 1)];
        }
        e[0] = e[1];
        e[14] = e[13];

        // Directional modes use the same predictor along each diagonal.
        // At a half step, average two neighbors. At an integer coordinate,
        // smooth the center sample with one neighbor on each side.
        var half: [14]u8 = undefined;
        var smooth: [14]u8 = undefined;
        for (1..14) |i| {
            half[i] = @intCast((@as(u16, e[i]) + e[i + 1] + 1) >> 1);
            smooth[i] = @intCast((@as(u16, e[i - 1]) + 2 * @as(u16, e[i]) + e[i + 1] + 2) >> 2);
        }
        var sum: u16 = 4;
        for (1..5) |i| sum += @as(u16, e[i]) + e[5 + i];
        const diagonal: [10]u8 = switch (mode) {
            6 => .{ smooth[3], smooth[4], smooth[5], half[5], smooth[6], half[6], smooth[7], half[7], smooth[8], half[8] },
            7 => .{ half[6], smooth[7], half[7], smooth[8], half[8], smooth[9], half[9], smooth[10], smooth[11], smooth[12] },
            8 => .{ smooth[7], smooth[6], smooth[5], half[4], smooth[4], half[3], smooth[3], half[2], smooth[2], half[1] },
            9 => .{ half[3], smooth[3], half[2], smooth[2], half[1], smooth[1], e[1], e[1], e[1], e[1] },
            else => undefined,
        };
        for (0..4) |j| {
            const row = self.samples[(y + j) * self.stride + x ..][0..4];
            for (row, 0..) |*sample, i| {
                sample.* = switch (mode) {
                    0 => @intCast(sum >> 3),
                    1 => clip(@as(i32, e[4 - j]) + e[6 + i] - e[5]),
                    2 => smooth[6 + i],
                    3 => smooth[4 - j],
                    4 => smooth[7 + i + j],
                    5 => smooth[5 + i - j],
                    6 => diagonal[3 + 2 * i - j],
                    7 => diagonal[2 * i + j],
                    8 => diagonal[3 + 2 * j - i],
                    9 => diagonal[2 * j + i],
                    else => unreachable,
                };
            }
        }
    }

    // Bilinear interpolation at quarter-sample offsets in both directions.
    fn interpolate(self: Plane, row: usize, other: usize, col: usize, neighbor: usize) i32 {
        const a: i32 = self.samples[row + col];
        const b: i32 = self.samples[row + neighbor];
        const c: i32 = self.samples[other + col];
        const d: i32 = self.samples[other + neighbor];
        return (9 * a + 3 * b + 3 * c + d + 8) >> 4;
    }
};

fn adjacentChroma(pos: usize, size: usize) usize {
    if (pos % 2 == 0) return (pos / 2) -| 1;
    return @min(pos / 2 + 1, (size - 1) / 2);
}

// Limited-range BT.601. Round each product down to six fractional
// bits before summing, matching the usual fixed-point WebP conversion.
fn toRgba(y: i32, u: i32, v: i32) [4]u8 {
    const luma = (19077 * y) >> 8;
    const r = luma + ((26149 * v) >> 8) - 14234;
    const g = luma - ((6419 * u) >> 8) - ((13320 * v) >> 8) + 8708;
    const b = luma + ((33050 * u) >> 8) - 17685;
    return .{ clip(r >> 6), clip(g >> 6), clip(b >> 6), 255 };
}

const Filter = struct {
    simple: bool,
    edge_limit: u32,
    interior_limit: u32,
    variance_limit: u32,

    fn init(simple: bool, level: u8, sharpness: u8) Filter {
        var interior: u32 = level;
        if (sharpness > 0) {
            interior >>= if (sharpness > 4) @as(u5, 2) else 1;
            interior = @max(1, @min(interior, 9 - sharpness));
        }
        return .{
            .simple = simple,
            .edge_limit = 2 * @as(u32, level) + interior,
            .interior_limit = interior,
            .variance_limit = if (level >= 40) 2 else if (level >= 15) 1 else 0,
        };
    }

    fn block(self: Filter, plane: Plane, size: usize, mb_x: usize, mb_y: usize, inner: bool) void {
        const offset = (mb_y * plane.stride + mb_x) * size;
        // Vertical edges precede horizontal ones. The two directions
        // share the same taps, advancing along different strides.
        for ([_]bool{ true, false }) |vertical| {
            const step = if (vertical) 1 else plane.stride;
            const along = if (vertical) plane.stride else 1;
            const outer = if (vertical) mb_x != 0 else mb_y != 0;
            for (0..size / 4) |edge| {
                if (edge == 0 and !outer) continue;
                if (edge != 0 and !inner) break;
                const start = offset + edge * 4 * step;
                for (0..size) |i| self.segment(plane.samples, start + i * along, step, edge == 0);
            }
        }
    }

    fn segment(self: Filter, samples: []u8, q: usize, step: usize, outer: bool) void {
        // q points at the first pixel after the edge.
        const p0: i32 = samples[q - step];
        const p1: i32 = samples[q - 2 * step];
        const q0: i32 = samples[q];
        const q1: i32 = samples[q + step];
        const limit = self.edge_limit + @as(u32, if (outer) 4 else 0);
        if (2 * @abs(p0 - q0) + @abs(p1 - q1) / 2 > limit) return;
        const variance = @max(@abs(p1 - p0), @abs(q1 - q0));
        if (!self.simple) {
            if (variance > self.interior_limit) return;
            for (1..3) |i| {
                const before = q - (i + 1) * step;
                const after = q + i * step;
                if (@abs(@as(i32, samples[before]) - samples[before - step]) > self.interior_limit) return;
                if (@abs(@as(i32, samples[after]) - samples[after + step]) > self.interior_limit) return;
            }
        }

        const narrow = self.simple or variance > self.variance_limit;
        const correction = if (narrow or outer) std.math.clamp(p1 - q1, -128, 127) else 0;
        const delta = std.math.clamp(3 * (q0 - p0) + correction, -128, 127);
        if (outer and !narrow) {
            for ([_]i32{ 27, 18, 9 }, 0..) |weight, i| {
                const change = (weight * delta + 63) >> 7;
                const before = q - (i + 1) * step;
                const after = q + i * step;
                samples[before] = clip(@as(i32, samples[before]) + change);
                samples[after] = clip(@as(i32, samples[after]) - change);
            }
        } else {
            const change = @min(127, delta + 4) >> 3;
            samples[q] = clip(q0 - change);
            samples[q - step] = clip(p0 + (@min(127, delta + 3) >> 3));
            if (!narrow) {
                const half = (change + 1) >> 1;
                samples[q - 2 * step] = clip(p1 + half);
                samples[q + step] = clip(q1 - half);
            }
        }
    }
};
