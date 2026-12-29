//! Baseline and extended sequential JPEG, 8-bit, grayscale, YCbCr or RGB.
//!
//! Three components are read as libjpeg reads them: YCbCr if there is a JFIF
//! marker; else by the transform flag of an Adobe marker, where 0 means RGB;
//! else RGB if the component ids are 'R', 'G' and 'B', and YCbCr otherwise.
//! Chroma is upsampled by repeating samples. ICC profiles are not applied.
//!
//! Not supported, and refused before any pixel is written:
//! - progressive, arithmetic-coded, lossless and hierarchical files;
//! - sequential files that put their components in separate scans;
//! - CMYK and YCCK (four components);
//! - sampling factors that do not divide the largest ones (`UnsupportedSampling`).

const std = @import("std");
const surface = @import("surface.zig");

pub const AlphaMode = surface.AlphaMode;
pub const Limits = surface.Limits;
pub const RgbaSurface = surface.RgbaSurface;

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
    InvalidRestartMarker,
    TruncatedData,
    OutputBufferTooSmall,
    /// The part of `rgba_out` to be written shares bytes with `input`.
    BuffersOverlap,
    OutOfMemory,
};

/// The most blocks an interleaved MCU may hold (ITU-T T.81, B.2.3).
const max_mcu_blocks = 10;

const zigzag_to_natural = [64]u8{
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

const HuffmanTable = struct {
    defined: bool = false,
    counts: [16]u8 = @splat(0),
    values: [256]u8 = @splat(0),
    min_code: [17]i32 = @splat(0),
    max_code: [17]i32 = @splat(-1),
    val_ptr: [17]u16 = @splat(0),
    total_values: u16 = 0,

    fn build(self: *HuffmanTable, counts: *const [16]u8, values: []const u8) JpegError!void {
        var total: usize = 0;
        for (counts) |c| total += c;
        if (total > 256 or total != values.len) return error.InvalidHuffmanTable;

        self.counts = counts.*;
        @memset(&self.values, 0);
        @memcpy(self.values[0..total], values);
        self.total_values = @intCast(total);

        var code: u32 = 0;
        var k: u16 = 0;
        for (1..17) |bits| {
            const count: u32 = counts[bits - 1];
            const max_for_len: u32 = @as(u32, 1) << @intCast(bits);
            // The code of ones only is reserved in every length (ITU-T T.81, annex C), so that the
            // bits which pad a byte are no code.
            if (code + count >= max_for_len) return error.InvalidHuffmanTable;
            if (count == 0) {
                self.min_code[bits] = 0;
                self.max_code[bits] = -1;
                self.val_ptr[bits] = k;
            } else {
                self.min_code[bits] = @intCast(code);
                self.max_code[bits] = @intCast(code + count - 1);
                self.val_ptr[bits] = k;
                code += count;
                k += @intCast(count);
            }
            code <<= 1;
        }
        self.defined = true;
    }
};

const Component = struct {
    id: u8 = 0,
    h_samp: u8 = 1,
    v_samp: u8 = 1,
    qtable_id: u8 = 0,
    dc_table_id: u8 = 0,
    ac_table_id: u8 = 0,
};

/// How the component samples become RGB.
pub const ColorSpace = enum { grayscale, ycbcr, rgb };

pub const ParsedFrame = struct {
    width: u32 = 0,
    height: u32 = 0,
    rgba_len: usize = 0,
    num_comp: u8 = 0,
    color_space: ColorSpace = .ycbcr,
    max_h: u8 = 1,
    max_v: u8 = 1,
    components: [3]Component = @splat(.{}),
    scan_order: [3]u8 = .{ 0, 1, 2 },
    qtables: [4][64]u16 = @splat(@splat(0)),
    qtable_defined: [4]bool = @splat(false),
    dc_tables: [4]HuffmanTable = @splat(.{}),
    ac_tables: [4]HuffmanTable = @splat(.{}),
    restart_interval: u16 = 0,
    scan_data_offset: usize = 0,
};

pub fn inspect(input: []const u8, limits: Limits) JpegError!ParsedFrame {
    if (input.len > limits.max_compressed_bytes) return error.InputTooLarge;
    if (input.len < 2) return error.TruncatedInput;
    if (input[0] != 0xff or input[1] != 0xd8) return error.InvalidSignature;

    var frame: ParsedFrame = .{};
    var has_sof = false;
    var has_sos = false;
    var has_jfif = false;
    var adobe_transform: ?u8 = null;
    var pos: usize = 2;
    var markers: usize = 0;

    while (pos < input.len) {
        if (markers >= limits.max_chunks) return error.TooManyMarkers;
        markers += 1;

        if (input[pos] != 0xff) return error.InvalidMarker;
        while (pos < input.len and input[pos] == 0xff) : (pos += 1) {}
        if (pos >= input.len) return error.TruncatedInput;
        const marker = input[pos];
        pos += 1;

        if (marker == 0x00) return error.InvalidMarker;
        if (marker == 0xd9) return error.MissingImageData; // EOI before SOS
        if (marker == 0x01 or (marker >= 0xd0 and marker <= 0xd8)) continue;

        if (pos + 2 > input.len) return error.TruncatedInput;
        const seg_len: usize = std.mem.readInt(u16, input[pos..][0..2], .big);
        if (seg_len < 2) return error.InvalidMarker;
        if (pos + seg_len > input.len) return error.TruncatedInput;
        const payload = input[pos + 2 .. pos + seg_len];
        pos += seg_len;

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
            // SOF0 (Baseline DCT) and SOF1 (Extended Sequential DCT, 8-bit)
            0xc0, 0xc1 => {
                if (has_sof) return error.InvalidMarker;
                if (payload.len < 6) return error.InvalidMarker;
                const precision = payload[0];
                if (precision != 8) return error.UnsupportedFormat;
                const height: u32 = std.mem.readInt(u16, payload[1..3], .big);
                const width: u32 = std.mem.readInt(u16, payload[3..5], .big);
                const pixels = try limits.validateDimensions(width, height);
                const rgba_len_u64 = std.math.mul(u64, pixels, 4) catch return error.PixelBudgetExceeded;
                const rgba_len = std.math.cast(usize, rgba_len_u64) orelse return error.PixelBudgetExceeded;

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
                frame.width = width;
                frame.height = height;
                frame.rgba_len = rgba_len;
                frame.num_comp = num_comp;
                frame.max_h = max_h;
                frame.max_v = max_v;
                has_sof = true;
            },
            // Unsupported SOF types (progressive, lossless, hierarchical, arithmetic)
            0xc2, 0xc3, 0xc5, 0xc6, 0xc7, 0xc9, 0xca, 0xcb, 0xcd, 0xce, 0xcf => {
                return error.UnsupportedFormat;
            },
            // DHP and EXP: only hierarchical files, whose first frame is not the whole picture, have them
            0xde, 0xdf => return error.UnsupportedFormat,
            // SOS: Start of Scan
            0xda => {
                if (!has_sof) return error.InvalidMarker;
                if (payload.len < 4) return error.InvalidMarker;
                const ns = payload[0];
                // Every component must be in this one scan.
                if (ns != frame.num_comp) return error.UnsupportedFormat;
                if (payload.len != 1 + @as(usize, ns) * 2 + 3) return error.InvalidMarker;

                var seen_comp = [3]bool{ false, false, false };
                for (0..ns) |si| {
                    const cs = payload[1 + si * 2];
                    const td_ta = payload[2 + si * 2];
                    const td = td_ta >> 4;
                    const ta = td_ta & 0x0f;
                    if (td >= 4 or ta >= 4) return error.InvalidHuffmanTable;
                    if (!frame.dc_tables[td].defined or !frame.ac_tables[ta].defined) {
                        return error.MissingHuffmanTable;
                    }

                    var matched: ?u8 = null;
                    for (0..frame.num_comp) |ci| {
                        if (frame.components[ci].id == cs) {
                            matched = @intCast(ci);
                            break;
                        }
                    }
                    const ci = matched orelse return error.InvalidMarker;
                    if (seen_comp[ci]) return error.InvalidMarker;
                    seen_comp[ci] = true;

                    if (!frame.qtable_defined[frame.components[ci].qtable_id]) {
                        return error.MissingQuantTable;
                    }
                    frame.components[ci].dc_table_id = td;
                    frame.components[ci].ac_table_id = ta;
                    frame.scan_order[si] = ci;
                }

                const ss = payload[1 + @as(usize, ns) * 2];
                const se = payload[2 + @as(usize, ns) * 2];
                const ah_al = payload[3 + @as(usize, ns) * 2];
                if (ss != 0 or se != 63 or ah_al != 0) return error.UnsupportedFormat;

                frame.scan_data_offset = pos;
                has_sos = true;
                break;
            },
            // APP0 and APP14 say how to read three components. libjpeg asks
            // for these lengths before it believes either.
            0xe0 => if (payload.len >= 14 and std.mem.startsWith(u8, payload, "JFIF\x00")) {
                has_jfif = true;
            },
            0xee => if (payload.len >= 12 and std.mem.startsWith(u8, payload, "Adobe")) {
                adobe_transform = payload[11];
            },
            // Other APPn, COM, DNL, etc.: skip validated segment payload
            else => {},
        }
    }

    if (!has_sof or !has_sos) return error.MissingImageData;
    frame.color_space = colorSpace(&frame, has_jfif, adobe_transform);
    return frame;
}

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
    const frame = try inspect(input, limits);
    const rgba_buf = try allocator.alloc(u8, frame.rgba_len);
    errdefer allocator.free(rgba_buf);
    return decodeWithFrame(input, &frame, alpha_mode, rgba_buf);
}

/// Decodes without allocating into `rgba_out`, whose first `rgba_len` bytes
/// (see `inspect`) must not overlap `input`; nothing is written if they do.
pub fn decodeInto(
    input: []const u8,
    limits: Limits,
    alpha_mode: AlphaMode,
    rgba_out: []u8,
) JpegError!RgbaSurface {
    const frame = try inspect(input, limits);
    if (rgba_out.len < frame.rgba_len) return error.OutputBufferTooSmall;
    if (surface.overlap(input, rgba_out[0..frame.rgba_len])) return error.BuffersOverlap;
    return decodeWithFrame(input, &frame, alpha_mode, rgba_out[0..frame.rgba_len]);
}

const BitReader = struct {
    data: []const u8,
    pos: usize,
    bit_buf: u32 = 0,
    bit_count: u6 = 0,
    pending_marker: ?u8 = null,

    fn fillByte(self: *BitReader) JpegError!bool {
        if (self.pending_marker != null) return false;
        if (self.pos >= self.data.len) return false;
        const b = self.data[self.pos];
        self.pos += 1;
        if (b == 0xff) {
            // Skip any fill 0xFF bytes.
            while (self.pos < self.data.len and self.data[self.pos] == 0xff) : (self.pos += 1) {}
            if (self.pos >= self.data.len) return error.TruncatedData;
            const next = self.data[self.pos];
            self.pos += 1;
            if (next == 0x00) {
                self.bit_buf = (self.bit_buf << 8) | 0xff;
                self.bit_count += 8;
                return true;
            }
            self.pending_marker = next;
            return false;
        }
        self.bit_buf = (self.bit_buf << 8) | @as(u32, b);
        self.bit_count += 8;
        return true;
    }

    fn readBit(self: *BitReader) JpegError!u1 {
        if (self.bit_count == 0) {
            if (!try self.fillByte()) return error.TruncatedData;
        }
        self.bit_count -= 1;
        const shift: u5 = @intCast(self.bit_count);
        return @intCast((self.bit_buf >> shift) & 1);
    }

    fn readBits(self: *BitReader, n: u5) JpegError!i32 {
        if (n == 0) return 0;
        while (self.bit_count < n) {
            if (!try self.fillByte()) return error.TruncatedData;
        }
        self.bit_count -= n;
        const shift: u5 = @intCast(self.bit_count);
        const mask: u32 = (@as(u32, 1) << n) - 1;
        return @intCast((self.bit_buf >> shift) & mask);
    }

    fn decodeHuffman(self: *BitReader, table: *const HuffmanTable) JpegError!u8 {
        var code: i32 = 0;
        for (1..17) |bits| {
            const bit = try self.readBit();
            code = (code << 1) | @as(i32, bit);
            if (code <= table.max_code[bits]) {
                const idx_signed = @as(i32, table.val_ptr[bits]) + (code - table.min_code[bits]);
                if (idx_signed < 0 or idx_signed >= table.total_values) return error.InvalidEntropyData;
                return table.values[@intCast(idx_signed)];
            }
        }
        return error.InvalidEntropyData;
    }

    fn consumeRestartMarker(self: *BitReader, expected_rst: u8) JpegError!void {
        // Discard remaining pad bits in current byte.
        self.bit_buf = 0;
        self.bit_count = 0;

        const marker: u8 = if (self.pending_marker) |m| blk: {
            self.pending_marker = null;
            break :blk m;
        } else blk: {
            if (self.pos >= self.data.len) return error.TruncatedData;
            if (self.data[self.pos] != 0xff) return error.InvalidRestartMarker;
            while (self.pos < self.data.len and self.data[self.pos] == 0xff) : (self.pos += 1) {}
            if (self.pos >= self.data.len) return error.TruncatedData;
            const m = self.data[self.pos];
            self.pos += 1;
            break :blk m;
        };

        if (marker != 0xd0 + expected_rst) return error.InvalidRestartMarker;
    }
};

fn receiveExtend(br: *BitReader, size: u5) JpegError!i32 {
    if (size == 0) return 0;
    const bits = try br.readBits(size);
    const half: i32 = @as(i32, 1) << @intCast(size - 1);
    if (bits < half) {
        return bits - (@as(i32, 1) << size) + 1;
    }
    return bits;
}

fn decodeBlock(
    br: *BitReader,
    dc_table: *const HuffmanTable,
    ac_table: *const HuffmanTable,
    qtable: *const [64]u16,
    dc_pred: *i32,
    pixels_out: *[64]u8,
) JpegError!void {
    var coeffs: [64]i32 = @splat(0);

    // DC coefficient
    const dc_cat = try br.decodeHuffman(dc_table);
    if (dc_cat > 11) return error.InvalidEntropyData;
    const dc_diff = try receiveExtend(br, @intCast(dc_cat));
    dc_pred.* = std.math.clamp(dc_pred.* +| dc_diff, -32768, 32767);
    coeffs[0] = std.math.clamp(dc_pred.* *| @as(i32, qtable[0]), -32768, 32767);

    // AC coefficients (indices 1..63 in zigzag order)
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
        const val = try receiveExtend(br, @intCast(size));
        const nat = zigzag_to_natural[k];
        coeffs[nat] = std.math.clamp(val *| @as(i32, qtable[k]), -32768, 32767);
        k += 1;
    }

    idct8x8(&coeffs, pixels_out);
}

fn idct8x8(coeffs: *const [64]i32, out: *[64]u8) void {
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

    const mcu_w: u32 = @as(u32, frame.max_h) * 8;
    const mcu_h: u32 = @as(u32, frame.max_v) * 8;
    const mcus_x: u32 = (frame.width + mcu_w - 1) / mcu_w;
    const mcus_y: u32 = (frame.height + mcu_h - 1) / mcu_h;
    const total_mcus: u64 = @as(u64, mcus_x) * @as(u64, mcus_y);

    var dc_pred = [3]i32{ 0, 0, 0 };
    var mcu_index: u64 = 0;
    var rst_num: u8 = 0;

    // The blocks of one MCU, on the stack: component after component, each in
    // rows of `h_samp` blocks.
    var mcu_blocks: [max_mcu_blocks][64]u8 = undefined;
    var first_block: [3]usize = @splat(0);
    for (1..frame.num_comp) |ci| {
        const before = frame.components[ci - 1];
        first_block[ci] = first_block[ci - 1] + @as(usize, before.h_samp) * before.v_samp;
    }

    for (0..mcus_y) |my| {
        for (0..mcus_x) |mx| {
            if (frame.restart_interval > 0 and mcu_index > 0 and (mcu_index % frame.restart_interval) == 0) {
                try br.consumeRestartMarker(rst_num & 7);
                rst_num +%= 1;
                dc_pred = .{ 0, 0, 0 };
            }

            // Decode all blocks in this MCU in scan component order.
            for (0..frame.num_comp) |si| {
                const ci = frame.scan_order[si];
                const comp = frame.components[ci];
                var bi = first_block[ci];
                for (0..comp.v_samp) |_| {
                    for (0..comp.h_samp) |_| {
                        try decodeBlock(
                            &br,
                            &frame.dc_tables[comp.dc_table_id],
                            &frame.ac_tables[comp.ac_table_id],
                            &frame.qtables[comp.qtable_id],
                            &dc_pred[ci],
                            &mcu_blocks[bi],
                        );
                        bi += 1;
                    }
                }
            }

            // Convert MCU to RGBA8888 directly into output surface (clipping to width x height).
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
                        const yv = mcu_blocks[by * comp0.h_samp + bx][iy * 8 + ix];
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
                        const s0 = mcu_blocks[by0 * c0.h_samp + (cx0 / 8)][iy0 * 8 + (cx0 % 8)];

                        const cx1 = dx / sx1;
                        const s1 = mcu_blocks[first_block[1] + by1 * c1.h_samp + (cx1 / 8)][iy1 * 8 + (cx1 % 8)];

                        const cx2 = dx / sx2;
                        const s2 = mcu_blocks[first_block[2] + by2 * c2.h_samp + (cx2 / 8)][iy2 * 8 + (cx2 % 8)];

                        const rgb: [3]u8 = if (frame.color_space == .rgb) .{ s0, s1, s2 } else ycbcrToRgb(s0, s1, s2);

                        const dst = row_off + @as(usize, px) * 4;
                        rgba_out[dst + 0] = rgb[0];
                        rgba_out[dst + 1] = rgb[1];
                        rgba_out[dst + 2] = rgb[2];
                        rgba_out[dst + 3] = 255;
                    }
                }
            }

            mcu_index += 1;
        }
    }

    std.debug.assert(mcu_index == total_mcus);

    const out: RgbaSurface = .{
        .width = frame.width,
        .height = frame.height,
        .alpha_mode = alpha_mode,
        .pixels = rgba_out,
    };
    out.assertInvariants();
    return out;
}
