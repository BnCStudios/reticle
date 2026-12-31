//! VP8 key frames (RFC 6386). Only one row of mode and nonzero contexts is
//! needed. Each coefficient partition advances independently of partition 0.
const std = @import("std");
const tables = @import("webp_tables.zig");
const Frame = @import("webp_pixels.zig").Frame;

pub const Error = error{ InvalidWebp, TruncatedInput, OutOfMemory };
const ReadError = error{TruncatedInput};

// Keep the eight significant bits of the arithmetic code. Renormalizing
// just before the next decision avoids speculative reads across a partition.
const BoolReader = struct {
    bytes: []const u8,
    pos: usize = 0,
    bits: u8 = 0,
    left: u4 = 0,
    range: u16 = 255,
    value: u16 = 0,

    fn read(self: *BoolReader, prob: u8) ReadError!bool {
        if (self.pos == 0) {
            if (self.bytes.len == 0) return error.TruncatedInput;
            self.value = self.bytes[0];
            self.pos = 1;
        }
        while (self.range < 128) {
            if (self.left == 0) {
                if (self.pos == self.bytes.len) return error.TruncatedInput;
                self.bits = self.bytes[self.pos];
                self.pos += 1;
                self.left = 8;
            }
            self.range <<= 1;
            self.value = (self.value << 1) | (self.bits >> 7);
            self.bits <<= 1;
            self.left -= 1;
        }
        const split = 1 + (((self.range - 1) * prob) >> 8);
        if (self.value < split) {
            self.range = split;
            return false;
        }
        self.range -= split;
        self.value -= split;
        return true;
    }

    fn literal(self: *BoolReader, count: u8) ReadError!u8 {
        var v: u8 = 0;
        for (0..count) |_| v = (v << 1) | @as(u8, @intFromBool(try self.read(128)));
        return v;
    }

    fn delta(self: *BoolReader, count: u8) ReadError!i32 {
        if (!try self.read(128)) return 0;
        const v: i32 = try self.literal(count);
        return if (try self.read(128)) -v else v;
    }
};

const Quant = struct {
    y: [2]i32,
    y2: [2]i32,
    uv: [2]i32,

    fn index(q: i32) usize {
        return @intCast(std.math.clamp(q, 0, 127));
    }

    fn init(base: i32, d: [5]i32) Quant {
        return .{
            .y = .{ tables.dc[index(base + d[0])], tables.ac[index(base)] },
            .y2 = .{ 2 * tables.dc[index(base + d[1])], @max(8, @divTrunc(155 * tables.ac[index(base + d[2])], 100)) },
            .uv = .{ @min(132, tables.dc[index(base + d[3])]), tables.ac[index(base + d[4])] },
        };
    }
};

const Header = struct {
    map: bool = false,
    segment_probs: [3]u8 = @splat(255),
    simple: bool = false,
    sharpness: u8 = 0,
    levels: [4][2]u8 = undefined,
    partitions: usize = 1,
    quant: [4]Quant = undefined,
    probs: @TypeOf(tables.coeff) = tables.coeff,
    skip_prob: ?u8 = null,

    fn parse(r: *BoolReader) Error!Header {
        var h = Header{};
        if (try r.read(128)) return error.InvalidWebp; // Reserved color space.
        _ = try r.read(128); // Reconstruction always clips to 8 bits.
        var absolute = false;
        var quant: [4]i32 = @splat(0);
        var strength: [4]i32 = @splat(0);
        if (try r.read(128)) {
            h.map = try r.read(128);
            if (try r.read(128)) {
                absolute = try r.read(128);
                for (&quant) |*v| v.* = try r.delta(7);
                for (&strength) |*v| v.* = try r.delta(6);
            }
            if (h.map) {
                for (&h.segment_probs) |*p| {
                    if (try r.read(128)) p.* = try r.literal(8);
                }
            }
        }
        h.simple = try r.read(128);
        const level: i32 = try r.literal(6);
        h.sharpness = try r.literal(3);
        var deltas: [8]i32 = @splat(0);
        if (try r.read(128) and try r.read(128)) {
            for (&deltas) |*v| v.* = try r.delta(6);
        }
        h.partitions = @as(usize, 1) << @intCast(try r.literal(2));
        const base: i32 = try r.literal(7);
        var adjustments: [5]i32 = undefined;
        for (&adjustments) |*v| v.* = try r.delta(4);
        for (0..4) |i| {
            h.quant[i] = Quant.init(quant[i] + if (absolute) @as(i32, 0) else base, adjustments);
            const filter = strength[i] + (if (absolute) @as(i32, 0) else level) + deltas[0];
            for (0..2) |b_pred| {
                const v = if (b_pred == 0) filter else filter + deltas[4];
                h.levels[i][b_pred] = if (level == 0) 0 else @intCast(std.math.clamp(v, 0, 63));
            }
        }
        _ = try r.read(128); // No entropy state survives this key frame.
        for (&h.probs, &tables.update) |*plane, *plane_updates| {
            for (plane, plane_updates) |*band, *band_updates| {
                for (band, band_updates) |*context, *updates| {
                    for (context, updates) |*p, update| {
                        if (try r.read(update)) p.* = try r.literal(8);
                    }
                }
            }
        }
        if (try r.read(128)) h.skip_prob = try r.literal(8);
        return h;
    }

    fn segment(self: *const Header, r: *BoolReader) ReadError!usize {
        if (!self.map) return 0;
        const branch: usize = @intFromBool(try r.read(self.segment_probs[0]));
        return 2 * branch + @as(usize, @intFromBool(try r.read(self.segment_probs[1 + branch])));
    }
};

const Context = struct {
    modes: [4]u8 = @splat(0),
    // Y[4], U[2], V[2], Y2. B_PRED leaves the last Y2 context intact.
    nonzero: [9]u8 = @splat(0),
};

fn readSubMode(r: *BoolReader, p: *const [9]u8) ReadError!u8 {
    if (!try r.read(p[0])) return 0;
    if (!try r.read(p[1])) return 1;
    if (!try r.read(p[2])) return 2;
    if (!try r.read(p[3])) {
        if (!try r.read(p[4])) return 3;
        return if (try r.read(p[5])) 6 else 5;
    }
    if (!try r.read(p[6])) return 4;
    if (!try r.read(p[7])) return 7;
    return if (try r.read(p[8])) 9 else 8;
}

fn readLuma(r: *BoolReader, above: *Context, left: *Context, modes: *[16]u8) ReadError!u8 {
    if (try r.read(145)) {
        const mode: u8 = if (try r.read(156))
            (if (try r.read(128)) @as(u8, 3) else 2)
        else
            @intFromBool(try r.read(163));
        const equivalent = [_]u8{ 0, 2, 3, 1 };
        above.modes = @splat(equivalent[mode]);
        left.modes = above.modes;
        return mode;
    }
    for (modes, 0..) |*mode, i| {
        mode.* = try readSubMode(r, &tables.b_mode[above.modes[i % 4]][left.modes[i / 4]]);
        left.modes[i / 4] = mode.*;
        above.modes[i % 4] = mode.*;
    }
    return 4;
}

fn readChroma(r: *BoolReader) ReadError!u8 {
    if (!try r.read(142)) return 0;
    if (!try r.read(114)) return 1;
    return if (try r.read(183)) 3 else 2;
}

const extra_probs = [_][]const u8{
    &.{159},
    &.{ 165, 145 },
    &.{ 173, 148, 140 },
    &.{ 176, 155, 140, 135 },
    &.{ 180, 157, 141, 134, 130 },
    &.{ 254, 254, 243, 230, 196, 177, 153, 140, 133, 130, 129 },
};
const cat_base = [_]i32{ 5, 7, 11, 19, 35, 67 };

fn magnitude(r: *BoolReader, p: *const [11]u8) ReadError!i32 {
    if (!try r.read(p[2])) return 1;
    if (!try r.read(p[3])) {
        if (!try r.read(p[4])) return 2;
        return if (try r.read(p[5])) 4 else 3;
    }
    const category: usize = if (!try r.read(p[6]))
        @intFromBool(try r.read(p[7]))
    else blk: {
        const high: usize = @intFromBool(try r.read(p[8]));
        break :blk 2 + high * 2 + @as(usize, @intFromBool(try r.read(p[9 + high])));
    };
    var v: i32 = 0;
    for (extra_probs[category]) |prob| v = 2 * v + @as(i32, @intFromBool(try r.read(prob)));
    return cat_base[category] + v;
}

const bands = [_]u8{ 0, 1, 2, 3, 6, 4, 5, 6, 6, 6, 6, 6, 6, 6, 6, 7 };
const zigzag = [_]u8{ 0, 1, 4, 8, 5, 2, 3, 6, 9, 12, 13, 10, 7, 11, 14, 15 };

fn readBlock(r: *BoolReader, h: *const Header, plane: usize, q: [2]i32, top: *u8, side: *u8, block: *[16]i32) ReadError!bool {
    var context = top.* + side.*;
    var previous_zero = false;
    var nonzero = false;
    // Plane 0 gets DC from the inverse Walsh transform of plane 1.
    const first: usize = @intFromBool(plane == 0);
    for (first..16) |i| {
        const p = &h.probs[plane][bands[i]][context];
        if (!previous_zero and !try r.read(p[0])) break;
        // Only an immediate EOB clears the neighbor and inner-filter contexts.
        nonzero = true;
        previous_zero = !try r.read(p[1]);
        if (previous_zero) {
            context = 0;
            continue;
        }
        const v = try magnitude(r, p);
        context = if (v == 1) 1 else 2;
        block[zigzag[i]] = (if (try r.read(128)) -v else v) * q[@intFromBool(i != 0)];
    }
    top.* = @intFromBool(nonzero);
    side.* = top.*;
    return nonzero;
}

fn residual(r: *BoolReader, h: *const Header, q: Quant, above: *Context, left: *Context, has_y2: bool, skip: bool, blocks: *[25][16]i32) ReadError!bool {
    if (skip) {
        const n: usize = if (has_y2) 9 else 8;
        @memset(above.nonzero[0..n], 0);
        @memset(left.nonzero[0..n], 0);
        return false;
    }
    var any = false;
    if (has_y2) any = try readBlock(r, h, 1, q.y2, &above.nonzero[8], &left.nonzero[8], &blocks[24]);
    for (0..16) |i| {
        const nz = try readBlock(r, h, if (has_y2) 0 else 3, q.y, &above.nonzero[i % 4], &left.nonzero[i / 4], &blocks[i]);
        any = any or nz;
    }
    for (0..8) |i| {
        const base = 4 + (i / 4) * 2;
        const nz = try readBlock(r, h, 2, q.uv, &above.nonzero[base + i % 2], &left.nonzero[base + i % 4 / 2], &blocks[16 + i]);
        any = any or nz;
    }
    return any;
}

fn splitTokens(bytes: []const u8, readers: []BoolReader) Error!void {
    var pos = 3 * (readers.len - 1);
    if (pos > bytes.len) return error.TruncatedInput;
    for (readers, 0..) |*reader, i| {
        const n = if (i + 1 == readers.len) bytes.len - pos else std.mem.readInt(u24, bytes[i * 3 ..][0..3], .little);
        if (n > bytes.len - pos) return error.TruncatedInput;
        reader.* = .{ .bytes = bytes[pos..][0..n] };
        pos += n;
    }
}

const Filter = struct { level: u8, inner: bool };

/// The caller has checked the ten-byte uncompressed header and dimensions.
pub fn decode(allocator: std.mem.Allocator, bytes: []const u8, width: u32, height: u32, rgba: []u8) Error!void {
    const n: usize = std.mem.readInt(u24, bytes[0..3], .little) >> 5;
    if (n >= bytes.len - 10) return error.TruncatedInput;
    var header = BoolReader{ .bytes = bytes[10..][0..n] };
    const h = try Header.parse(&header);
    var tokens: [8]BoolReader = undefined;
    try splitTokens(bytes[10 + n ..], tokens[0..h.partitions]);
    const cols = (width + 15) / 16;
    const rows = (height + 15) / 16;
    const above = try allocator.alloc(Context, cols);
    defer allocator.free(above);
    @memset(above, .{});
    const filters = try allocator.alloc(Filter, cols * rows);
    defer allocator.free(filters);
    var frame = try Frame.init(allocator, width, height);
    defer frame.deinit(allocator);
    for (0..rows) |y| {
        const r = &tokens[y % h.partitions];
        var left = Context{};
        for (above, 0..) |*top, x| {
            const seg = try h.segment(&header);
            const skip = if (h.skip_prob) |p| try header.read(p) else false;
            var modes: [16]u8 = undefined;
            const luma = try readLuma(&header, top, &left, &modes);
            const uv = try readChroma(&header);
            var blocks: [25][16]i32 = @splat(@splat(0));
            const any = try residual(r, &h, h.quant[seg], top, &left, luma != 4, skip, &blocks);
            frame.reconstruct(x, y, luma, &modes, uv, &blocks);
            filters[y * cols + x] = .{ .level = h.levels[seg][@intFromBool(luma == 4)], .inner = luma == 4 or any };
        }
    }
    // Prediction uses unfiltered neighbors, including the top-right samples.
    for (filters, 0..) |f, i| {
        if (f.level != 0) frame.filter(i % cols, i / cols, h.simple, f.level, h.sharpness, f.inner);
    }
    frame.writeRgba(rgba);
}

test "VP8 zero tokens through coefficient 15 set the neighbor contexts and enable filtering" {
    // With the default plane 3 probabilities, 201 is the first non-EOB
    // code. Its lower bound followed by zero bits gives 16 zero tokens.
    const h = Header{};
    var r = BoolReader{ .bytes = &.{ 201, 0, 0, 0, 0 } };
    var top: u8 = 0;
    var side: u8 = 0;
    var block: [16]i32 = @splat(0);
    try std.testing.expect(try readBlock(&r, &h, 3, .{ 1, 1 }, &top, &side, &block));
    for (block) |v| try std.testing.expectEqual(0, v);
    try std.testing.expectEqual(1, top);
    try std.testing.expectEqual(1, side);

    // The next block starts with EOB and resets both contexts.
    try std.testing.expect(!try readBlock(&r, &h, 3, .{ 1, 1 }, &top, &side, &block));
    try std.testing.expectEqual(0, top);
    try std.testing.expectEqual(0, side);
}
