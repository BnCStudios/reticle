//! VP8L image streams (RFC 9649, section 3). The container supplies the
//! dimensions, including for compressed ALPH planes with no VP8L header.

const std = @import("std");
const Allocator = std.mem.Allocator;
const Pixel = [4]u8; // RGBA, including transform and entropy images
pub const Error = error{ InvalidWebp, TruncatedInput, OutOfMemory };

pub fn decode(allocator: Allocator, data: []const u8, width: u32, height: u32, rgba: []u8) Error!void {
    if (width == 0 or width > 16384 or height == 0 or height > 16384 or
        rgba.len != width * height * 4) return error.InvalidWebp;
    const pixels = std.mem.bytesAsSlice(Pixel, rgba);
    var input = Bits{ .bytes = data };
    var transforms: [4]Transform = undefined;
    var count: usize = 0;
    defer for (transforms[0..count]) |tx| allocator.free(tx.data);

    var w: usize = width;
    while (try input.read(1) != 0) {
        const kind: Transform.Kind = @fromBackingInt(@intCast(try input.read(2)));
        for (transforms[0..count]) |tx| if (tx.kind == kind) return error.InvalidWebp;
        const tx = &transforms[count];
        tx.* = .{ .kind = kind, .width = w };
        count += 1;
        switch (kind) {
            .predictor, .color => {
                tx.bits = @intCast(2 + try input.read(3));
                tx.data = try subImage(allocator, &input, subsample(w, tx.bits), subsample(height, tx.bits));
                if (kind == .predictor) {
                    for (tx.data) |p| if (p[1] > 13) return error.InvalidWebp;
                }
            },
            .subtract_green => {},
            .index => {
                const n = 1 + try input.read(8);
                tx.data = try subImage(allocator, &input, n, 1);
                for (1..n) |i| add(&tx.data[i], tx.data[i - 1]);
                tx.bits = if (n <= 2) 3 else if (n <= 4) 2 else if (n <= 16) 1 else 0;
                w = subsample(w, tx.bits);
            },
        }
    }
    try readImage(allocator, &input, w, pixels[0 .. w * height], true);
    if (input.bytes.len != 0) return error.InvalidWebp;
    var remaining = count;
    while (remaining > 0) {
        remaining -= 1;
        const tx = &transforms[remaining];
        tx.undo(pixels[0 .. tx.width * height]);
    }
}

const Bits = struct {
    bytes: []const u8,
    value: u32 = 0,
    available: u5 = 0,

    // Fields are little-endian. No read requests more than 18 bits.
    fn read(self: *Bits, n: u5) Error!usize {
        while (self.available < n) {
            if (self.bytes.len == 0) return error.TruncatedInput;
            self.value |= @as(u32, self.bytes[0]) << self.available;
            self.available += 8;
            self.bytes = self.bytes[1..];
        }
        const result = self.value & ((@as(u32, 1) << n) - 1);
        self.value >>= n;
        self.available -= n;
        return result;
    }

    fn expand(self: *Bits, prefix: usize) Error!usize {
        if (prefix < 4) return prefix + 1;
        const n: u5 = @intCast(prefix / 2 - 1);
        return ((2 + (prefix & 1)) << n) + try self.read(n) + 1;
    }
};

const max_cache = 1 << 11;
const max_green = 256 + 24 + max_cache;
const Group = [5]Code;

/// Canonical codes, ordered by bit length then by symbol. The count at
/// each level determines both which prefixes terminate and how far to
/// advance in the symbol list. Singleton codes consume no bits.
const Code = struct {
    counts: [16]u16 = @splat(0),
    symbols: []const u16,

    fn build(lengths: []const u8, pool: *[]u16) Error!Code {
        var result = Code{ .symbols = undefined };
        for (lengths) |n| result.counts[n] += 1;
        const total = lengths.len - result.counts[0];
        if (total == 0 or total > pool.len) return error.InvalidWebp;
        var starts: [16]u16 = undefined;
        var offset: u16 = 0;
        var open: u32 = 1;
        for (1..16) |n| {
            starts[n] = offset;
            offset += result.counts[n];
            open *= 2;
            if (result.counts[n] > open) return error.InvalidWebp;
            open -= result.counts[n];
        }
        if (open != 0 and !(total == 1 and result.counts[1] == 1)) return error.InvalidWebp;
        const sorted = pool.*[0..total];
        pool.* = pool.*[total..];
        for (lengths, 0..) |n, value| {
            if (n == 0) continue;
            sorted[starts[n]] = @intCast(value);
            starts[n] += 1;
        }
        result.symbols = sorted;
        return result;
    }

    fn symbol(self: *const Code, input: *Bits) Error!usize {
        if (self.symbols.len == 1) return self.symbols[0];
        var prefix: usize = 0;
        var offset: usize = 0;
        for (self.counts[1..]) |count| {
            prefix = (prefix << 1) | try input.read(1);
            if (prefix < count) return self.symbols[offset + prefix];
            prefix -= count;
            offset += count;
        }
        return error.InvalidWebp;
    }

    fn read(input: *Bits, alphabet: usize, pool: *[]u16) Error!Code {
        if (try input.read(1) != 0) {
            const pair = try input.read(1) != 0;
            const first = try input.read(if (try input.read(1) != 0) 8 else 1);
            const second = if (pair) try input.read(8) else first;
            const count: usize = if (first == second) 1 else 2;
            if (first >= alphabet or second >= alphabet or count > pool.len) return error.InvalidWebp;
            pool.*[0] = @intCast(@min(first, second));
            if (count == 2) pool.*[1] = @intCast(@max(first, second));
            var result = Code{ .symbols = pool.*[0..count] };
            result.counts[1] = @intCast(count);
            pool.* = pool.*[count..];
            return result;
        }

        const order = [_]u8{ 17, 18, 0, 1, 2, 3, 4, 5, 16, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15 };
        var meta_lengths: [19]u8 = @splat(0);
        const num_lengths = 4 + try input.read(4);
        for (order[0..num_lengths]) |index| meta_lengths[index] = @intCast(try input.read(3));
        var storage: [19]u16 = undefined;
        var meta_pool: []u16 = &storage;
        const meta = try build(&meta_lengths, &meta_pool);

        // The optional limit counts symbols in the length stream. A repeat
        // consumes one symbol but writes several lengths to the alphabet.
        var left = alphabet;
        if (try input.read(1) != 0) {
            const n: u5 = @intCast(2 + 2 * try input.read(3));
            left = 2 + try input.read(n);
            if (left > alphabet) return error.InvalidWebp;
        }
        var lengths: [max_green]u8 = undefined;
        var pos: usize = 0;
        var previous: u8 = 8;
        while (pos < alphabet and left != 0) : (left -= 1) {
            const token = try meta.symbol(input);
            if (token < 16) {
                lengths[pos] = @intCast(token);
                if (token != 0) previous = @intCast(token);
                pos += 1;
            } else {
                const repeats = switch (token) {
                    16 => 3 + try input.read(2),
                    17 => 3 + try input.read(3),
                    else => 11 + try input.read(7),
                };
                if (repeats > alphabet - pos) return error.InvalidWebp;
                @memset(lengths[pos..][0..repeats], if (token == 16) previous else 0);
                pos += repeats;
            }
        }
        @memset(lengths[pos..alphabet], 0);
        return build(lengths[0..alphabet], pool);
    }
};

fn subsample(n: usize, bits: u5) usize {
    return ((n - 1) >> bits) + 1;
}

fn subImage(allocator: Allocator, input: *Bits, width: usize, height: usize) Error![]Pixel {
    const pixels = try allocator.alloc(Pixel, width * height);
    errdefer allocator.free(pixels);
    // Auxiliary images contain neither transforms nor further meta images.
    try readImage(allocator, input, width, pixels, false);
    return pixels;
}

fn groupIndex(p: Pixel) usize {
    return (@as(usize, p[0]) << 8) | p[1];
}

fn readImage(allocator: Allocator, input: *Bits, width: usize, pixels: []Pixel, main: bool) Error!void {
    var cache_bits: usize = 0;
    var cache_size: usize = 0;
    if (try input.read(1) != 0) {
        cache_bits = try input.read(4);
        if (cache_bits == 0 or cache_bits > 11) return error.InvalidWebp;
        cache_size = @as(usize, 1) << @intCast(cache_bits);
    }
    var meta: []Pixel = &.{};
    defer allocator.free(meta);
    var tile_bits: u5 = 0;
    var columns: usize = 0;
    var group_count: usize = 1;
    if (main and try input.read(1) != 0) {
        tile_bits = @intCast(2 + try input.read(3));
        columns = subsample(width, tile_bits);
        meta = try subImage(allocator, input, columns, subsample(pixels.len / width, tile_bits));
        for (meta) |p| group_count = @max(group_count, groupIndex(p) + 1);
    }

    // Each of the five codes needs at least four bits. A sparse 16-bit
    // group index must not trigger a large allocation on a short stream.
    if (group_count * 20 > @as(u64, input.bytes.len) * 8 + input.available) return error.TruncatedInput;
    const groups = try allocator.alloc(Group, group_count);
    defer allocator.free(groups);
    const sizes = [_]usize{ 280 + cache_size, 256, 256, 256, 40 };
    // Up to 65536 groups. Pack only present symbols, with a separate
    // 16 MiB budget to bound amplification from repeated code lengths.
    const symbols = try allocator.alloc(u16, @min(group_count * (1088 + cache_size), 8 * 1024 * 1024));
    defer allocator.free(symbols);
    var pool = symbols;
    for (groups) |*group| {
        for (group, sizes) |*code, size| code.* = try Code.read(input, size, &pool);
    }
    const cache = try allocator.alloc(Pixel, cache_size);
    defer allocator.free(cache);
    @memset(cache, @splat(0));

    var pos: usize = 0;
    while (pos < pixels.len) {
        const index = if (meta.len == 0) 0 else groupIndex(meta[((pos / width) >> tile_bits) * columns + ((pos % width) >> tile_bits)]);
        const group = &groups[index];
        const green = try group[0].symbol(input);
        const start = pos;
        if (green < 256) {
            pixels[pos] = .{
                @intCast(try group[1].symbol(input)),
                @intCast(green),
                @intCast(try group[2].symbol(input)),
                @intCast(try group[3].symbol(input)),
            };
            pos += 1;
        } else if (green < 280) {
            const length = try input.expand(green - 256);
            const dist = distance(try input.expand(try group[4].symbol(input)), width);
            if (dist > pos or length > pixels.len - pos) return error.InvalidWebp;
            // Back-references are allowed to overlap their destination.
            for (0..length) |_| {
                pixels[pos] = pixels[pos - dist];
                pos += 1;
            }
        } else {
            pixels[pos] = cache[green - 280];
            pos += 1;
        }
        if (cache_size != 0) {
            for (pixels[start..pos]) |p| {
                const argb = std.mem.readInt(u32, &.{ p[3], p[0], p[1], p[2] }, .big);
                cache[(argb *% 0x1e35a7bd) >> @intCast(32 - cache_bits)] = p;
            }
        }
    }
}

fn distance(code: usize, width: usize) usize {
    // RFC 9649 §3.6.2.2.1. High nibble = rows above, low = 8 - columns left.
    const offsets = [_]u8{
        0x18, 0x07, 0x17, 0x19, 0x28, 0x06, 0x27, 0x29, 0x16, 0x1a, 0x26, 0x2a,
        0x38, 0x05, 0x37, 0x39, 0x15, 0x1b, 0x36, 0x3a, 0x25, 0x2b, 0x48, 0x04,
        0x47, 0x49, 0x14, 0x1c, 0x35, 0x3b, 0x46, 0x4a, 0x24, 0x2c, 0x58, 0x45,
        0x4b, 0x34, 0x3c, 0x03, 0x57, 0x59, 0x13, 0x1d, 0x56, 0x5a, 0x23, 0x2d,
        0x44, 0x4c, 0x55, 0x5b, 0x33, 0x3d, 0x68, 0x02, 0x67, 0x69, 0x12, 0x1e,
        0x66, 0x6a, 0x22, 0x2e, 0x54, 0x5c, 0x43, 0x4d, 0x65, 0x6b, 0x32, 0x3e,
        0x78, 0x01, 0x77, 0x79, 0x53, 0x5d, 0x11, 0x1f, 0x64, 0x6c, 0x42, 0x4e,
        0x76, 0x7a, 0x21, 0x2f, 0x75, 0x7b, 0x31, 0x3f, 0x63, 0x6d, 0x52, 0x5e,
        0x00, 0x74, 0x7c, 0x41, 0x4f, 0x10, 0x20, 0x62, 0x6e, 0x30, 0x73, 0x7d,
        0x51, 0x5f, 0x40, 0x72, 0x7e, 0x61, 0x6f, 0x50, 0x71, 0x7f, 0x60, 0x70,
    };
    if (code > offsets.len) return code - offsets.len;
    const d = offsets[code - 1];
    return @max(1, ((d >> 4) * width + 8) -| (d & 15));
}

const Transform = struct {
    const Kind = enum(u2) { predictor, color, subtract_green, index };
    kind: Kind,
    width: usize,
    bits: u5 = 0,
    data: []Pixel = &.{},

    fn undo(self: *const Transform, pixels: []Pixel) void {
        const w = self.width;
        const columns = subsample(w, self.bits);
        switch (self.kind) {
            .index => {
                // Expanding backwards avoids overwriting unread indices.
                const bundled = @as(usize, 1) << self.bits;
                const depth = 8 / bundled;
                const mask: u8 = @intCast((@as(usize, 1) << @intCast(depth)) - 1);
                var i = pixels.len;
                while (i > 0) {
                    i -= 1;
                    const x = i % w;
                    const green = pixels[i / w * columns + x / bundled][1];
                    const index = (green >> @intCast(x % bundled * depth)) & mask;
                    pixels[i] = if (index < self.data.len) self.data[index] else @splat(0);
                }
            },
            .subtract_green => {
                for (pixels) |*p| {
                    p[0] +%= p[1];
                    p[2] +%= p[1];
                }
            },
            .predictor, .color => {
                for (pixels, 0..) |*p, i| {
                    const x = i % w;
                    const y = i / w;
                    const tile = self.data[(y >> self.bits) * columns + (x >> self.bits)];
                    if (self.kind == .color) {
                        p[0] +%= delta(tile[2], p[1]);
                        p[2] +%= delta(tile[1], p[1]) +% delta(tile[0], p[0]);
                    } else {
                        // At the right edge, the top-right neighbor wraps
                        // to the already decoded first pixel of this row.
                        const pred = if (i == 0)
                            black
                        else if (y == 0)
                            pixels[i - 1]
                        else if (x == 0)
                            pixels[i - w]
                        else
                            predict(tile[1], pixels[i - 1], pixels[i - w - 1], pixels[i - w], pixels[i - w + 1]);
                        add(p, pred);
                    }
                }
            },
        }
    }
};

const black = Pixel{ 0, 0, 0, 255 };

fn add(p: *Pixel, residual: Pixel) void {
    for (p, residual) |*channel, r| channel.* +%= r;
}

fn delta(coefficient: u8, channel: u8) u8 {
    const a: i8 = @bitCast(coefficient);
    const b: i8 = @bitCast(channel);
    const result: i16 = (@as(i16, a) * b) >> 5;
    return @truncate(@as(u16, @bitCast(result)));
}

fn average(a: Pixel, b: Pixel) Pixel {
    var out: Pixel = undefined;
    for (&out, a, b) |*v, x, y| v.* = @intCast((@as(u16, x) + y) / 2);
    return out;
}

fn predict(mode: u8, left: Pixel, tl: Pixel, top: Pixel, tr: Pixel) Pixel {
    return switch (mode) {
        0 => black,
        1 => left,
        2 => top,
        3 => tr,
        4 => tl,
        5 => average(average(left, tr), top),
        6 => average(left, tl),
        7 => average(left, top),
        8 => average(tl, top),
        9 => average(top, tr),
        10 => average(average(left, tl), average(top, tr)),
        11 => {
            // Compare each candidate to left + top - top_left in RGBA.
            var dl: u16 = 0;
            var dt: u16 = 0;
            for (left, top, tl) |l, t, c| {
                dl += @abs(@as(i16, t) - c);
                dt += @abs(@as(i16, l) - c);
            }
            return if (dl < dt) left else top;
        },
        12, 13 => {
            var result: Pixel = undefined;
            for (&result, left, top, tl) |*v, l, t, c| {
                const sum: i16 = @as(i16, l) + t;
                const mid = sum >> 1;
                const value = if (mode == 12) sum - c else mid + @divTrunc(mid - c, 2);
                v.* = @intCast(std.math.clamp(value, 0, 255));
            }
            return result;
        },
        else => unreachable, // every tile was validated before decoding
    };
}
