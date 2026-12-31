//! Baseline, extended sequential and progressive JPEG, 8-bit, grayscale, YCbCr or RGB.
//! Files with more than one scan are decoded by `jpeg_scans.zig`.
//!
//! Three components are read as libjpeg reads them: YCbCr if there is a JFIF
//! marker; else by the transform flag of an Adobe marker, where 0 means RGB;
//! else RGB if the component ids are 'R', 'G' and 'B', and YCbCr otherwise.
//! Chroma is upsampled by repeating samples. ICC profiles are not applied.
//!
//! Not supported, and refused before any pixel is written:
//! - arithmetic-coded, lossless and hierarchical files;
//! - CMYK and YCCK (four components);
//! - sampling factors that do not divide the largest ones (`UnsupportedSampling`).

const std = @import("std");
const surface = @import("surface.zig");
const entropy = @import("jpeg_entropy.zig");
const jpeg_scans = @import("jpeg_scans.zig");

const HuffmanTable = entropy.HuffmanTable;
const BitReader = entropy.BitReader;
const receiveExtend = entropy.receiveExtend;

pub const AlphaMode = surface.AlphaMode;
pub const Limits = surface.Limits;
pub const RgbaSurface = surface.RgbaSurface;

/// The shift from the original dimensions. Keep partial blocks at the edges.
pub const Scale = enum(u2) {
    full,
    half,
    quarter,
    eighth,

    pub fn dimension(self: Scale, pixels: u32) u32 {
        return ((pixels - 1) >> @backingInt(self)) + 1;
    }
};

pub const JpegError = error{
    InputTooLarge,
    InvalidSignature,
    TruncatedInput,
    TooManyMarkers,
    InvalidMarker,
    UnsupportedFormat,
    /// A component's sampling factors do not divide the largest ones.
    UnsupportedSampling,
    InvalidDimensions,
    DimensionsExceedLimit,
    PixelBudgetExceeded,
    InvalidQuantTable,
    InvalidHuffmanTable,
    MissingQuantTable,
    MissingHuffmanTable,
    MissingImageData,
    InvalidEntropyData,
    /// A scan that adds nothing, or something to what is not there yet.
    InvalidScan,
    TooManyScans,
    InvalidRestartMarker,
    TruncatedData,
    OutputBufferTooSmall,
    /// The part of `rgba_out` to be written shares bytes with `input`.
    BuffersOverlap,
    OutOfMemory,
};

/// The most blocks an interleaved MCU may hold (ITU-T T.81, B.2.3).
const max_mcu_blocks = 10;

pub const zigzag_to_natural = [64]u8{
    0,  1,  8,  16, 9,  2,  3,  10,
    17, 24, 32, 25, 18, 11, 4,  5,
    12, 19, 26, 33, 40, 48, 41, 34,
    27, 20, 13, 6,  7,  14, 21, 28,
    35, 42, 49, 56, 57, 50, 43, 36,
    29, 22, 15, 23, 30, 37, 44, 51,
    58, 59, 52, 45, 38, 31, 39, 46,
    53, 60, 61, 54, 47, 55, 62, 63,
};

// Fixed-point 1D IDCT basis: round(c(u) * cos((2*x + 1) * u * pi / 16) * 4096)
// where c(0) = 1/sqrt(2), c(u>0) = 1.
const idct_cos: [8][8]i32 = blk: {
    @setEvalBranchQuota(10000);
    var tbl: [8][8]i32 = undefined;
    for (0..8) |u| {
        const cu: f64 = if (u == 0) 1.0 / @sqrt(2.0) else 1.0;
        for (0..8) |x| {
            const angle = (@as(f64, @floatFromInt(2 * x + 1)) * @as(f64, @floatFromInt(u)) * std.math.pi) / 16.0;
            tbl[u][x] = @intFromFloat(@round(cu * @cos(angle) * 4096.0));
        }
    }
    break :blk tbl;
};

const Component = struct {
    id: u8 = 0,
    h_samp: u8 = 1,
    v_samp: u8 = 1,
    qtable_id: u8 = 0,
    /// Its quantization table when its first scan began.
    quant: [64]u16 = @splat(0),
    quant_known: bool = false,
};

/// What a scan holds.
pub const Scan = struct {
    count: u8 = 0,
    parts: [3]Part = @splat(.{}),
    /// The first and the last coefficient, in zigzag order.
    first: u8 = 0,
    last: u8 = 63,
    /// How many low bits were missing before this scan, or zero for a first scan, and after it.
    before: u4 = 0,
    after: u4 = 0,

    pub const Part = struct { component: u8 = 0, dc_table: u8 = 0, ac_table: u8 = 0 };
};

/// How the component samples become RGB.
pub const ColorSpace = enum { grayscale, ycbcr, rgb };

pub const ParsedFrame = struct {
    width: u32 = 0,
    height: u32 = 0,
    scale: Scale = .full,
    rgba_len: usize = 0,
    num_comp: u8 = 0,
    color_space: ColorSpace = .ycbcr,
    max_h: u8 = 1,
    max_v: u8 = 1,
    components: [3]Component = @splat(.{}),
    baseline: bool = false,
    progressive: bool = false,
    scan: Scan = .{},
    qtables: [4][64]u16 = @splat(@splat(0)),
    qtable_defined: [4]bool = @splat(false),
    dc_tables: [4]HuffmanTable = @splat(.{}),
    ac_tables: [4]HuffmanTable = @splat(.{}),
    restart_interval: u16 = 0,
    scan_data_offset: usize = 0,

    /// Whether the first scan is all of the picture.
    fn whole(self: *const ParsedFrame) bool {
        return !self.progressive and self.scan.count == self.num_comp;
    }

    fn scalable(self: *const ParsedFrame) bool {
        if (!self.baseline or !self.whole()) return false;
        for (self.components[0..self.num_comp]) |c| {
            if (self.max_h / c.h_samp > 2 or self.max_v / c.v_samp > 2) return false;
        }
        return true;
    }

    pub fn mcusX(self: *const ParsedFrame) u32 {
        return std.math.divCeil(u32, self.width, @as(u32, self.max_h) * 8) catch unreachable;
    }

    pub fn mcusY(self: *const ParsedFrame) u32 {
        return std.math.divCeil(u32, self.height, @as(u32, self.max_v) * 8) catch unreachable;
    }
};

pub fn inspect(input: []const u8, limits: Limits) JpegError!ParsedFrame {
    const headers: Headers = try .init(input, limits, .full);
    return headers.frame;
}

/// Whether the decoder can reduce this JPEG and its smallest output fits.
/// Larger scales still have to meet the pixel budget.
pub fn canScale(input: []const u8, limits: Limits) bool {
    const headers = Headers.init(input, limits, .eighth) catch return false;
    return headers.frame.scale == .eighth;
}

/// Reads the segments between the scans.
pub const Headers = struct {
    input: []const u8,
    limits: Limits,
    frame: ParsedFrame = .{},
    pos: usize = 2,
    markers: usize = 0,
    has_frame: bool = false,
    has_jfif: bool = false,
    adobe_transform: ?u8 = null,

    /// Reads up to the first scan.
    fn init(input: []const u8, limits: Limits, requested: Scale) JpegError!Headers {
        if (input.len > limits.max_compressed_bytes) return error.InputTooLarge;
        if (input.len < 2) return error.TruncatedInput;
        if (input[0] != 0xff or input[1] != 0xd8) return error.InvalidSignature;
        var self: Headers = .{ .input = input, .limits = limits };
        if (!try self.next()) return error.MissingImageData;
        const frame = &self.frame;
        frame.color_space = colorSpace(frame, self.has_jfif, self.adobe_transform);
        // Only the first scan tells us whether reduction is possible. Full-size
        // fallbacks must fit before allocating even the coefficient planes.
        const scale = if (frame.scalable()) requested else Scale.full;
        const pixels = try limits.validateDimensions(scale.dimension(frame.width), scale.dimension(frame.height));
        const bytes = std.math.mul(u64, pixels, 4) catch return error.PixelBudgetExceeded;
        frame.rgba_len = std.math.cast(usize, bytes) orelse return error.PixelBudgetExceeded;
        frame.scale = scale;
        return self;
    }

    /// Goes on to the data of the next scan. False at the end of the picture.
    pub fn next(self: *Headers) JpegError!bool {
        const input = self.input;
        const frame = &self.frame;
        while (self.pos < input.len) {
            if (self.markers >= self.limits.max_chunks) return error.TooManyMarkers;
            self.markers += 1;

            if (input[self.pos] != 0xff) return error.InvalidMarker;
            while (self.pos < input.len and input[self.pos] == 0xff) : (self.pos += 1) {}
            if (self.pos >= input.len) return error.TruncatedInput;
            const marker = input[self.pos];
            self.pos += 1;

            if (marker == 0x00) return error.InvalidMarker;
            if (marker == 0xd9) return false;
            if (marker == 0x01 or (marker >= 0xd0 and marker <= 0xd8)) continue;

            if (self.pos + 2 > input.len) return error.TruncatedInput;
            const seg_len: usize = std.mem.readInt(u16, input[self.pos..][0..2], .big);
            if (seg_len < 2) return error.InvalidMarker;
            if (self.pos + seg_len > input.len) return error.TruncatedInput;
            const payload = input[self.pos + 2 .. self.pos + seg_len];
            self.pos += seg_len;

            switch (marker) {
                // DQT: Define Quantization Table
                0xdb => {
                    var off: usize = 0;
                    while (off < payload.len) {
                        const pq_tq = payload[off];
                        off += 1;
                        const pq = pq_tq >> 4;
                        const tq = pq_tq & 0x0f;
                        if (pq != 0) return error.UnsupportedFormat;
                        if (tq >= 4) return error.InvalidQuantTable;
                        if (off + 64 > payload.len) return error.InvalidQuantTable;
                        for (0..64) |i| {
                            const qv: u16 = payload[off + i];
                            if (qv == 0) return error.InvalidQuantTable;
                            frame.qtables[tq][i] = qv;
                        }
                        frame.qtable_defined[tq] = true;
                        off += 64;
                    }
                },
                // DHT: Define Huffman Table
                0xc4 => {
                    var off: usize = 0;
                    while (off < payload.len) {
                        if (off + 17 > payload.len) return error.InvalidHuffmanTable;
                        const tc_th = payload[off];
                        off += 1;
                        const tc = tc_th >> 4;
                        const th = tc_th & 0x0f;
                        if (tc > 1 or th >= 4) return error.InvalidHuffmanTable;
                        const counts_ptr: *const [16]u8 = payload[off..][0..16];
                        off += 16;
                        var total: usize = 0;
                        for (counts_ptr) |c| total += c;
                        if (total > 256 or off + total > payload.len) return error.InvalidHuffmanTable;
                        const vals = payload[off .. off + total];
                        off += total;
                        if (tc == 0) {
                            try frame.dc_tables[th].build(counts_ptr, vals);
                        } else {
                            try frame.ac_tables[th].build(counts_ptr, vals);
                        }
                    }
                },
                // DRI: Define Restart Interval
                0xdd => {
                    if (payload.len != 2) return error.InvalidMarker;
                    frame.restart_interval = std.mem.readInt(u16, payload[0..2], .big);
                },
                // SOF0 (Baseline DCT), SOF1 (Extended Sequential DCT, 8-bit) and SOF2 (Progressive DCT)
                0xc0...0xc2 => {
                    if (self.has_frame) return error.InvalidMarker;
                    if (payload.len < 6) return error.InvalidMarker;
                    const precision = payload[0];
                    if (precision != 8) return error.UnsupportedFormat;
                    const height: u32 = std.mem.readInt(u16, payload[1..3], .big);
                    const width: u32 = std.mem.readInt(u16, payload[3..5], .big);
                    try self.limits.validateSourceDimensions(width, height);

                    const num_comp = payload[5];
                    if (num_comp != 1 and num_comp != 3) return error.UnsupportedFormat;
                    if (payload.len != 6 + @as(usize, num_comp) * 3) return error.InvalidMarker;

                    var max_h: u8 = 1;
                    var max_v: u8 = 1;
                    var mcu_blocks: usize = 0;

                    for (0..num_comp) |ci| {
                        const base = 6 + ci * 3;
                        const id = payload[base];
                        const hv = payload[base + 1];
                        const tq = payload[base + 2];
                        const h = hv >> 4;
                        const v = hv & 0x0f;
                        if (h == 0 or v == 0 or h > 4 or v > 4) return error.UnsupportedFormat;
                        if (tq >= 4) return error.InvalidQuantTable;
                        for (0..ci) |prev| {
                            if (frame.components[prev].id == id) return error.InvalidMarker;
                        }
                        frame.components[ci] = .{
                            .id = id,
                            .h_samp = h,
                            .v_samp = v,
                            .qtable_id = tq,
                        };
                        if (h > max_h) max_h = h;
                        if (v > max_v) max_v = v;
                        mcu_blocks += @as(usize, h) * @as(usize, v);
                    }

                    // A scan of one component is not interleaved, so each of its
                    // MCUs is one block whatever sampling factors the frame gives
                    // (ITU-T T.81, A.2.2), and the limits on an MCU do not apply.
                    if (num_comp == 1) {
                        frame.components[0].h_samp = 1;
                        frame.components[0].v_samp = 1;
                        max_h = 1;
                        max_v = 1;
                    } else {
                        if (mcu_blocks > max_mcu_blocks) return error.UnsupportedFormat;
                        for (frame.components[0..num_comp]) |comp| {
                            if (max_h % comp.h_samp != 0 or max_v % comp.v_samp != 0) return error.UnsupportedSampling;
                        }
                    }
                    frame.baseline = marker == 0xc0;
                    frame.progressive = marker == 0xc2;
                    frame.width = width;
                    frame.height = height;
                    frame.num_comp = num_comp;
                    frame.max_h = max_h;
                    frame.max_v = max_v;
                    self.has_frame = true;
                },
                // Unsupported SOF types (lossless, hierarchical, arithmetic)
                0xc3, 0xc5, 0xc6, 0xc7, 0xc9, 0xca, 0xcb, 0xcd, 0xce, 0xcf => {
                    return error.UnsupportedFormat;
                },
                // DHP and EXP: only hierarchical files, whose first frame is not the whole picture, have them
                0xde, 0xdf => return error.UnsupportedFormat,
                // SOS: Start of Scan
                0xda => {
                    if (!self.has_frame) return error.InvalidMarker;
                    try self.readScan(payload);
                    frame.scan_data_offset = self.pos;
                    return true;
                },
                // APP0 and APP14 say how to read three components. libjpeg asks
                // for these lengths before it believes either.
                0xe0 => if (payload.len >= 14 and std.mem.startsWith(u8, payload, "JFIF\x00")) {
                    self.has_jfif = true;
                },
                0xee => if (payload.len >= 12 and std.mem.startsWith(u8, payload, "Adobe")) {
                    self.adobe_transform = payload[11];
                },
                // Other APPn, COM, DNL, etc.: skip validated segment payload
                else => {},
            }
        }
        return false;
    }

    fn readScan(self: *Headers, payload: []const u8) JpegError!void {
        const frame = &self.frame;
        if (payload.len < 4) return error.InvalidMarker;
        const count = payload[0];
        if (count == 0 or count > frame.num_comp) return error.InvalidMarker;
        if (payload.len != 1 + @as(usize, count) * 2 + 3) return error.InvalidMarker;
        const range = payload[1 + @as(usize, count) * 2 ..];
        if (range[0] > 63 or range[1] > 63 or range[1] < range[0]) return error.InvalidScan;
        if (range[2] >> 4 > 13 or range[2] & 15 > 13) return error.InvalidScan;
        var scan: Scan = .{ .count = count, .first = range[0], .last = range[1], .before = @intCast(range[2] >> 4), .after = @intCast(range[2] & 15) };
        if (frame.progressive) {
            // The first coefficient of a block has scans of its own, and the others are not interleaved.
            if (scan.first == 0 and scan.last != 0) return error.InvalidScan;
            if (scan.first > 0 and count != 1) return error.InvalidScan;
            if (scan.before > 0 and scan.before != scan.after + 1) return error.InvalidScan;
        } else if (scan.first != 0 or scan.last != 63 or range[2] != 0) return error.UnsupportedFormat;

        var seen: [3]bool = @splat(false);
        for (scan.parts[0..count], 0..) |*part, i| {
            const id = payload[1 + i * 2];
            const tables = payload[2 + i * 2];
            part.* = .{
                .component = for (frame.components[0..frame.num_comp], 0..) |c, ci| {
                    if (c.id == id) break @intCast(ci);
                } else return error.InvalidMarker,
                .dc_table = tables >> 4,
                .ac_table = tables & 0x0f,
            };
            if (seen[part.component]) return error.InvalidMarker;
            seen[part.component] = true;
            if (part.dc_table >= 4 or part.ac_table >= 4) return error.InvalidHuffmanTable;
            // Later bits of the first coefficient have no code.
            if (scan.first == 0 and scan.before == 0 and !frame.dc_tables[part.dc_table].defined) return error.MissingHuffmanTable;
            if (scan.last > 0 and !frame.ac_tables[part.ac_table].defined) return error.MissingHuffmanTable;

            const comp = &frame.components[part.component];
            if (!comp.quant_known) {
                if (!frame.qtable_defined[comp.qtable_id]) return error.MissingQuantTable;
                comp.quant = frame.qtables[comp.qtable_id];
                comp.quant_known = true;
            }
        }
        frame.scan = scan;
    }
};

/// The choice libjpeg makes (jdapimin.c, `default_decompress_parms`).
fn colorSpace(frame: *const ParsedFrame, has_jfif: bool, adobe_transform: ?u8) ColorSpace {
    if (frame.num_comp == 1) return .grayscale;
    if (has_jfif) return .ycbcr;
    if (adobe_transform) |transform| return if (transform == 0) .rgb else .ycbcr;
    const c = &frame.components;
    return if (c[0].id == 'R' and c[1].id == 'G' and c[2].id == 'B') .rgb else .ycbcr;
}

pub fn decode(
    allocator: std.mem.Allocator,
    input: []const u8,
    limits: Limits,
    alpha_mode: AlphaMode,
) JpegError!RgbaSurface {
    return decodeScaled(allocator, input, limits, alpha_mode, .full);
}

/// Reduce a single baseline scan in the DCT domain. Other pictures keep
/// their original dimensions and decoder, including the multi-scan path.
pub fn decodeScaled(
    allocator: std.mem.Allocator,
    input: []const u8,
    limits: Limits,
    alpha_mode: AlphaMode,
    requested: Scale,
) JpegError!RgbaSurface {
    var headers: Headers = try .init(input, limits, requested);
    if (!headers.frame.whole()) {
        const pixels = try jpeg_scans.decode(allocator, &headers);
        return finished(&headers.frame, alpha_mode, pixels);
    }
    const rgba_buf = try allocator.alloc(u8, headers.frame.rgba_len);
    errdefer allocator.free(rgba_buf);
    return decodeWithFrame(input, &headers.frame, alpha_mode, rgba_buf);
}

/// Decodes without allocating into `rgba_out`, whose first `rgba_len` bytes
/// (see `inspect`) must not overlap `input`; nothing is written if they do. Files with more than
/// one scan need memory for their coefficients and are `UnsupportedFormat` here.
pub fn decodeInto(
    input: []const u8,
    limits: Limits,
    alpha_mode: AlphaMode,
    rgba_out: []u8,
) JpegError!RgbaSurface {
    return decodeScaledInto(input, limits, alpha_mode, .full, rgba_out);
}

/// Like decodeInto, including its single-scan restriction. The output
/// needs four bytes per pixel of the (rounded up) decoded dimensions.
pub fn decodeScaledInto(
    input: []const u8,
    limits: Limits,
    alpha_mode: AlphaMode,
    requested: Scale,
    rgba_out: []u8,
) JpegError!RgbaSurface {
    const headers: Headers = try .init(input, limits, requested);
    const frame = &headers.frame;
    if (!frame.whole()) return error.UnsupportedFormat;
    const len = frame.rgba_len;
    if (rgba_out.len < len) return error.OutputBufferTooSmall;
    if (surface.overlap(input, rgba_out[0..len])) return error.BuffersOverlap;
    return decodeWithFrame(input, frame, alpha_mode, rgba_out[0..len]);
}

/// A subsampled component already covers two source pixels along that
/// axis. At half size e.g. a 4:2:0 MCU needs four 4x4 Y blocks and two
/// original 8x8 chroma blocks. 4:2:2 needs rectangular chroma blocks.
const Reduction = struct {
    x: u2 = 0,
    y: u2 = 0,

    fn forComponent(frame: *const ParsedFrame, c: *const Component, scale: Scale) Reduction {
        return .{
            .x = @backingInt(scale) -| @intFromBool(c.h_samp < frame.max_h),
            .y = @backingInt(scale) -| @intFromBool(c.v_samp < frame.max_v),
        };
    }
};

fn decodeBlock(
    br: *BitReader,
    dc_table: *const HuffmanTable,
    ac_table: *const HuffmanTable,
    qtable: *const [64]u16,
    dc_pred: *i32,
    reduction: Reduction,
    pixels_out: *[64]u8,
) JpegError!void {
    var coeffs: [64]i32 = @splat(0);

    // DC coefficient
    const dc_cat = try br.decodeHuffman(dc_table);
    if (dc_cat > 11) return error.InvalidEntropyData;
    const dc_diff = try receiveExtend(br, @intCast(dc_cat));
    dc_pred.* = std.math.clamp(dc_pred.* +| dc_diff, -32768, 32767);
    coeffs[0] = std.math.clamp(dc_pred.* *| @as(i32, qtable[0]), -32768, 32767);

    // Even for a block reduced to its mean, consume and validate every
    // code so the next block starts at exactly the same bit.
    const mean_only = reduction.x == 3 and reduction.y == 3;
    var has_ac = false;
    var k: usize = 1;
    while (k < 64) {
        const rs = try br.decodeHuffman(ac_table);
        if (rs == 0x00) break; // EOB
        if (rs == 0xf0) {
            // ZRL: 16 zeros. They may be the last of the block: T.81 F.2.2.2
            // tests for the end only after a coefficient, and libjpeg ends the
            // block here.
            k += 16;
            if (k > 64) return error.InvalidEntropyData;
            continue;
        }
        const run: usize = rs >> 4;
        const size: u8 = rs & 0x0f;
        if (size == 0 or size > 10) return error.InvalidEntropyData;
        k += run;
        if (k >= 64) return error.InvalidEntropyData;
        if (mean_only) {
            _ = try br.readBits(@intCast(size));
        } else {
            const val = try receiveExtend(br, @intCast(size));
            const nat = zigzag_to_natural[k];
            coeffs[nat] = std.math.clamp(val *| @as(i32, qtable[k]), -32768, 32767);
            has_ac = true;
        }
        k += 1;
    }

    if (!has_ac) {
        // Keep both roundings of idct8x8 even for a constant block.
        const row = (coeffs[0] * idct_cos[0][0] + 1024) >> 11;
        const value = clampByte(((row * idct_cos[0][0] + 16384) >> 15) + 128);
        if (mean_only) pixels_out[0] = value else @memset(pixels_out, value);
    } else if (reduction.x == 0 and reduction.y == 0) {
        idct8x8(&coeffs, pixels_out);
    } else {
        reducedIdct(&coeffs, pixels_out, reduction);
    }
}

/// Sum adjacent columns of the fixed-point basis before applying it.
/// Dividing by their count as part of the rounding shift integrates the
/// whole box, including contributions from high frequencies.
fn boxSample(values: *const [8]i32, comptime shift: u6, comptime reduction: u2, comptime x: usize) i32 {
    const n = 1 << reduction;
    var sum: i64 = 0;
    inline for (0..8) |u| {
        const weight = comptime blk: {
            var w: i32 = 0;
            for (idct_cos[u][x * n ..][0..n]) |v| w += v;
            break :blk w;
        };
        if (weight != 0) sum += @as(i64, values[u]) * weight;
    }
    const bits = shift + reduction;
    return @intCast((sum + (1 << (bits - 1))) >> bits);
}

fn reducedIdct(coeffs: *const [64]i32, out: *[64]u8, reduction: Reduction) void {
    // Transpose the intermediate so that both passes read contiguous rows.
    var tmp: [8][8]i32 = undefined;
    switch (reduction.x) {
        inline else => |rx| {
            for (0..8) |v| {
                inline for (0..(8 >> rx)) |x| {
                    tmp[x][v] = boxSample(coeffs[v * 8 ..][0..8], 11, rx, x);
                }
            }
        },
    }
    switch (reduction.y) {
        inline else => |ry| {
            for (0..(@as(usize, 8) >> reduction.x)) |x| {
                inline for (0..(8 >> ry)) |y| {
                    out[y * 8 + x] = clampByte(boxSample(&tmp[x], 15, ry, y) + 128);
                }
            }
        },
    }
}

/// `coeffs` are in rows, not in zigzag order.
pub fn idct8x8(coeffs: *const [64]i32, out: *[64]u8) void {
    var tmp: [64]i32 = undefined;

    // 1D IDCT across rows (1/2 factor * 2^12 = 2^11; shift right by 11 with rounding)
    for (0..8) |y| {
        const row = y * 8;
        for (0..8) |x| {
            var sum: i64 = 0;
            for (0..8) |u| {
                sum += @as(i64, coeffs[row + u]) * @as(i64, idct_cos[u][x]);
            }
            tmp[row + x] = @intCast((sum + 1024) >> 11);
        }
    }

    // 1D IDCT down columns (remaining 1/4 * 2^13 = 2^15; shift right by 15 with rounding, +128)
    for (0..8) |x| {
        for (0..8) |y| {
            var sum: i64 = 0;
            for (0..8) |v| {
                sum += @as(i64, tmp[v * 8 + x]) * @as(i64, idct_cos[v][y]);
            }
            const sample = ((sum + 16384) >> 15) + 128;
            out[y * 8 + x] = @intCast(std.math.clamp(sample, 0, 255));
        }
    }
}

inline fn clampByte(v: i32) u8 {
    return @intCast(std.math.clamp(v, 0, 255));
}

/// Full-range ITU-R BT.601 YCbCr to RGB, in 16-bit fixed point.
fn ycbcrToRgb(y: u8, cb_sample: u8, cr_sample: u8) [3]u8 {
    const luma: i32 = y;
    const cb = @as(i32, cb_sample) - 128;
    const cr = @as(i32, cr_sample) - 128;
    return .{
        clampByte(luma + ((91881 * cr + 32768) >> 16)),
        clampByte(luma - ((22554 * cb + 46802 * cr + 32768) >> 16)),
        clampByte(luma + ((116130 * cb + 32768) >> 16)),
    };
}

/// The samples of one MCU: component after component, each in rows of `h_samp` blocks.
pub const McuBlocks = struct {
    samples: [max_mcu_blocks][64]u8 = undefined,
    first: [3]usize = @splat(0),

    pub fn init(frame: *const ParsedFrame) McuBlocks {
        var self: McuBlocks = .{};
        for (1..frame.num_comp) |ci| {
            const before = &frame.components[ci - 1];
            self.first[ci] = self.first[ci - 1] + @as(usize, before.h_samp) * before.v_samp;
        }
        return self;
    }

    fn writeReduced(self: *const McuBlocks, frame: *const ParsedFrame, reductions: *const [3]Reduction, scale: Scale, mx: usize, my: usize, out: RgbaSurface) void {
        const side = @as(usize, 8) >> @backingInt(scale);
        const width = frame.max_h * side;
        const height = frame.max_v * side;
        const left = mx * width;
        const top = my * height;
        const cols = @min(width, out.width - left);
        const rows = @min(height, out.height - top);
        for (0..rows) |dy| {
            const start = ((top + dy) * out.width + left) * 4;
            for (0..cols) |dx| {
                var samples: [3]u8 = undefined;
                inline for (0..3) |ci| {
                    if (ci < frame.num_comp) {
                        const r = reductions[ci];
                        const bx = dx << r.x;
                        const by = dy << r.y;
                        const block = self.first[ci] + (by / 8) * frame.components[ci].h_samp + bx / 8;
                        const ix = (bx % 8) >> r.x;
                        const iy = (by % 8) >> r.y;
                        samples[ci] = self.samples[block][iy * 8 + ix];
                    }
                }
                const rgb: [3]u8 = switch (frame.color_space) {
                    .grayscale => @splat(samples[0]),
                    .rgb => samples,
                    .ycbcr => ycbcrToRgb(samples[0], samples[1], samples[2]),
                };
                out.pixels[start + dx * 4 ..][0..4].* = rgb ++ [1]u8{255};
            }
        }
    }

    /// Writes the pixels of the MCU that are in the picture.
    pub fn write(self: *const McuBlocks, frame: *const ParsedFrame, mx: usize, my: usize, rgba_out: []u8) void {
        const mcu_w: u32 = @as(u32, frame.max_h) * 8;
        const mcu_h: u32 = @as(u32, frame.max_v) * 8;
        const base_x: u32 = @as(u32, @intCast(mx)) * mcu_w;
        const base_y: u32 = @as(u32, @intCast(my)) * mcu_h;
        const max_dy: u32 = @min(mcu_h, frame.height - base_y);
        const max_dx: u32 = @min(mcu_w, frame.width - base_x);

        if (frame.num_comp == 1) {
            const comp0 = frame.components[0];
            const sx: u32 = frame.max_h / comp0.h_samp;
            const sy: u32 = frame.max_v / comp0.v_samp;
            for (0..max_dy) |dy_usize| {
                const dy: u32 = @intCast(dy_usize);
                const py = base_y + dy;
                const cy = dy / sy;
                const by = cy / 8;
                const iy = cy % 8;
                const row_off = @as(usize, py) * @as(usize, frame.width) * 4;
                for (0..max_dx) |dx_usize| {
                    const dx: u32 = @intCast(dx_usize);
                    const px = base_x + dx;
                    const cx = dx / sx;
                    const bx = cx / 8;
                    const ix = cx % 8;
                    const yv = self.samples[by * comp0.h_samp + bx][iy * 8 + ix];
                    const dst = row_off + @as(usize, px) * 4;
                    rgba_out[dst + 0] = yv;
                    rgba_out[dst + 1] = yv;
                    rgba_out[dst + 2] = yv;
                    rgba_out[dst + 3] = 255;
                }
            }
        } else {
            const c0 = frame.components[0];
            const c1 = frame.components[1];
            const c2 = frame.components[2];
            const sx0: u32 = frame.max_h / c0.h_samp;
            const sy0: u32 = frame.max_v / c0.v_samp;
            const sx1: u32 = frame.max_h / c1.h_samp;
            const sy1: u32 = frame.max_v / c1.v_samp;
            const sx2: u32 = frame.max_h / c2.h_samp;
            const sy2: u32 = frame.max_v / c2.v_samp;

            for (0..max_dy) |dy_usize| {
                const dy: u32 = @intCast(dy_usize);
                const py = base_y + dy;
                const row_off = @as(usize, py) * @as(usize, frame.width) * 4;

                const cy0 = dy / sy0;
                const by0 = cy0 / 8;
                const iy0 = cy0 % 8;

                const cy1 = dy / sy1;
                const by1 = cy1 / 8;
                const iy1 = cy1 % 8;

                const cy2 = dy / sy2;
                const by2 = cy2 / 8;
                const iy2 = cy2 % 8;

                for (0..max_dx) |dx_usize| {
                    const dx: u32 = @intCast(dx_usize);
                    const px = base_x + dx;

                    const cx0 = dx / sx0;
                    const s0 = self.samples[by0 * c0.h_samp + (cx0 / 8)][iy0 * 8 + (cx0 % 8)];

                    const cx1 = dx / sx1;
                    const s1 = self.samples[self.first[1] + by1 * c1.h_samp + (cx1 / 8)][iy1 * 8 + (cx1 % 8)];

                    const cx2 = dx / sx2;
                    const s2 = self.samples[self.first[2] + by2 * c2.h_samp + (cx2 / 8)][iy2 * 8 + (cx2 % 8)];

                    const rgb: [3]u8 = if (frame.color_space == .rgb) .{ s0, s1, s2 } else ycbcrToRgb(s0, s1, s2);

                    const dst = row_off + @as(usize, px) * 4;
                    rgba_out[dst + 0] = rgb[0];
                    rgba_out[dst + 1] = rgb[1];
                    rgba_out[dst + 2] = rgb[2];
                    rgba_out[dst + 3] = 255;
                }
            }
        }
    }
};

fn decodeWithFrame(
    input: []const u8,
    frame: *const ParsedFrame,
    alpha_mode: AlphaMode,
    rgba_out: []u8,
) JpegError!RgbaSurface {
    var br: BitReader = .{
        .data = input,
        .pos = frame.scan_data_offset,
    };

    var dc_pred = [3]i32{ 0, 0, 0 };
    var mcu_index: u64 = 0;
    var rst_num: u8 = 0;

    const scale = frame.scale;
    var blocks: McuBlocks = .init(frame);
    var reductions: [3]Reduction = @splat(.{});
    for (frame.components[0..frame.num_comp], 0..) |*c, i| {
        reductions[i] = .forComponent(frame, c, scale);
    }
    const out = finished(frame, alpha_mode, rgba_out);

    for (0..frame.mcusY()) |my| {
        for (0..frame.mcusX()) |mx| {
            if (frame.restart_interval > 0 and mcu_index > 0 and (mcu_index % frame.restart_interval) == 0) {
                try br.consumeRestartMarker(rst_num & 7);
                rst_num +%= 1;
                dc_pred = .{ 0, 0, 0 };
            }

            // Decode all blocks in this MCU in scan component order.
            for (frame.scan.parts[0..frame.scan.count]) |part| {
                const ci = part.component;
                const comp = &frame.components[ci];
                var bi = blocks.first[ci];
                for (0..comp.v_samp) |_| {
                    for (0..comp.h_samp) |_| {
                        try decodeBlock(
                            &br,
                            &frame.dc_tables[part.dc_table],
                            &frame.ac_tables[part.ac_table],
                            &comp.quant,
                            &dc_pred[ci],
                            reductions[ci],
                            &blocks.samples[bi],
                        );
                        bi += 1;
                    }
                }
            }

            if (scale == .full) {
                blocks.write(frame, mx, my, rgba_out);
            } else {
                blocks.writeReduced(frame, &reductions, scale, mx, my, out);
            }
            mcu_index += 1;
        }
    }

    return out;
}

fn finished(frame: *const ParsedFrame, alpha_mode: AlphaMode, rgba: []u8) RgbaSurface {
    const out: RgbaSurface = .{
        .width = frame.scale.dimension(frame.width),
        .height = frame.scale.dimension(frame.height),
        .alpha_mode = alpha_mode,
        .pixels = rgba,
    };
    out.assertInvariants();
    return out;
}
