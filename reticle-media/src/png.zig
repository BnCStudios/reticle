//! PNG decoding: grayscale and indexed at 1, 2, 4 and 8 bits, and RGB,
//! grayscale with alpha and RGBA at 8 bits. Interlaced and 16-bit files are
//! rejected.
//!
//! Every chunk CRC is checked. The Adler-32 at the end of the zlib stream is
//! read and not checked.

const std = @import("std");
const surface = @import("surface.zig");

pub const AlphaMode = surface.AlphaMode;
pub const Limits = surface.Limits;
pub const RgbaSurface = surface.RgbaSurface;

pub const DecodeError = error{
    InputTooLarge,
    InvalidSignature,
    TruncatedInput,
    TooManyChunks,
    InvalidCrc,
    InvalidChunk,
    UnsupportedCriticalChunk,
    UnsupportedFormat,
    UnsupportedInterlace,
    InvalidDimensions,
    DimensionsExceedLimit,
    PixelBudgetExceeded,
    MissingPalette,
    MissingImageData,
    NonContiguousIdat,
    InvalidDeflateStream,
    DecompressionOverflow,
    TruncatedData,
    InvalidFilterType,
    PaletteIndexOutOfBounds,
    OutputBufferTooSmall,
    ScratchBufferTooSmall,
    /// Two of the buffers given to `decodeInto`, `input` included, share bytes.
    BuffersOverlap,
    OutOfMemory,
};

pub const png_signature = [8]u8{ 0x89, 'P', 'N', 'G', 0x0d, 0x0a, 0x1a, 0x0a };

const ColorType = enum(u8) {
    grayscale = 0,
    rgb = 2,
    indexed = 3,
    grayscale_alpha = 4,
    rgba = 6,

    fn fromByte(b: u8) !ColorType {
        return switch (b) {
            0 => .grayscale,
            2 => .rgb,
            3 => .indexed,
            4 => .grayscale_alpha,
            6 => .rgba,
            else => error.UnsupportedFormat,
        };
    }

    fn bitsPerPixel(self: ColorType, bit_depth: u8) !u8 {
        return switch (self) {
            .grayscale => switch (bit_depth) {
                1, 2, 4, 8 => bit_depth,
                else => error.UnsupportedFormat,
            },
            .rgb => if (bit_depth == 8) 24 else error.UnsupportedFormat,
            .indexed => switch (bit_depth) {
                1, 2, 4, 8 => bit_depth,
                else => error.UnsupportedFormat,
            },
            .grayscale_alpha => if (bit_depth == 8) 16 else error.UnsupportedFormat,
            .rgba => if (bit_depth == 8) 32 else error.UnsupportedFormat,
        };
    }
};

pub const ParsedHeader = struct {
    width: u32,
    height: u32,
    bit_depth: u8,
    color_type: ColorType,
    bits_per_pixel: u8,
    row_bytes: usize,
    /// Length of the filtered scanlines that the zlib stream must hold.
    raw_len: usize,
    /// Length `decodeInto` needs for its `scratch_raw`: `raw_len` and one
    /// spare byte. A zlib stream may end with an empty stored block, and the
    /// inflater wants room in its output even to copy nothing.
    scratch_raw_len: usize,
    rgba_len: usize,
    idat_len: usize,
    has_plte: bool = false,
    palette: [256][3]u8 = undefined,
    palette_len: usize = 0,
    has_trns: bool = false,
    trns_alpha: [256]u8 = @splat(255),
    trns_gray: ?u16 = null,
    trns_rgb: ?[3]u16 = null,
};

pub fn inspect(input: []const u8, limits: Limits) DecodeError!ParsedHeader {
    if (input.len > limits.max_compressed_bytes) return error.InputTooLarge;
    if (input.len < png_signature.len) return error.TruncatedInput;
    if (!std.mem.eql(u8, input[0..png_signature.len], &png_signature)) return error.InvalidSignature;

    var pos: usize = png_signature.len;
    var chunk_count: usize = 0;
    var has_ihdr = false;
    var idat_started = false;
    var idat_finished = false;
    var has_iend = false;

    var info: ParsedHeader = .{
        .width = 0,
        .height = 0,
        .bit_depth = 0,
        .color_type = .rgba,
        .bits_per_pixel = 0,
        .row_bytes = 0,
        .raw_len = 0,
        .scratch_raw_len = 0,
        .rgba_len = 0,
        .idat_len = 0,
    };

    while (pos < input.len) {
        if (chunk_count >= limits.max_chunks) return error.TooManyChunks;
        chunk_count += 1;

        if (input.len - pos < 12) return error.TruncatedInput;
        const raw_chunk_len = std.mem.readInt(u32, input[pos..][0..4], .big);
        if (raw_chunk_len > 0x7fff_ffff) return error.InvalidChunk;
        const chunk_len: usize = @intCast(raw_chunk_len);
        const remaining_data = input.len - pos - 12;
        if (chunk_len > remaining_data) return error.TruncatedInput;

        const chunk_type = input[pos + 4 ..][0..4];
        const data = input[pos + 8 ..][0..chunk_len];
        const expected_crc = std.mem.readInt(u32, input[pos + 8 + chunk_len ..][0..4], .big);

        var crc = std.hash.Crc32.init();
        crc.update(chunk_type);
        crc.update(data);
        if (crc.final() != expected_crc) return error.InvalidCrc;

        pos += 12 + chunk_len;

        if (!has_ihdr) {
            if (!std.mem.eql(u8, chunk_type, "IHDR") or data.len != 13) return error.InvalidChunk;
            const width = std.mem.readInt(u32, data[0..4], .big);
            const height = std.mem.readInt(u32, data[4..8], .big);
            const pixels = try limits.validateDimensions(width, height);
            const bit_depth = data[8];
            const color_type = try ColorType.fromByte(data[9]);
            const compression = data[10];
            const filter = data[11];
            const interlace = data[12];
            if (compression != 0 or filter != 0) return error.UnsupportedFormat;
            if (interlace != 0) return error.UnsupportedInterlace;

            const bpp = try color_type.bitsPerPixel(bit_depth);
            const row_bits = std.math.mul(u64, @as(u64, width), @as(u64, bpp)) catch return error.PixelBudgetExceeded;
            const row_bytes_u64 = (row_bits + 7) / 8;
            const raw_row_u64 = std.math.add(u64, row_bytes_u64, 1) catch return error.PixelBudgetExceeded;
            const raw_len_u64 = std.math.mul(u64, @as(u64, height), raw_row_u64) catch return error.PixelBudgetExceeded;
            const rgba_len_u64 = std.math.mul(u64, pixels, 4) catch return error.PixelBudgetExceeded;

            info.width = width;
            info.height = height;
            info.bit_depth = bit_depth;
            info.color_type = color_type;
            info.bits_per_pixel = bpp;
            info.row_bytes = std.math.cast(usize, row_bytes_u64) orelse return error.PixelBudgetExceeded;
            info.raw_len = std.math.cast(usize, raw_len_u64) orelse return error.PixelBudgetExceeded;
            info.scratch_raw_len = std.math.add(usize, info.raw_len, 1) catch return error.PixelBudgetExceeded;
            info.rgba_len = std.math.cast(usize, rgba_len_u64) orelse return error.PixelBudgetExceeded;
            has_ihdr = true;
            continue;
        }

        if (std.mem.eql(u8, chunk_type, "IHDR")) return error.InvalidChunk;

        if (std.mem.eql(u8, chunk_type, "PLTE")) {
            if (info.has_plte or idat_started) return error.InvalidChunk;
            if (info.color_type == .grayscale or info.color_type == .grayscale_alpha) return error.InvalidChunk;
            if (data.len == 0 or data.len > 768 or data.len % 3 != 0) return error.InvalidChunk;
            const count = data.len / 3;
            // Of an RGB image it is only a suggestion.
            if (info.color_type == .indexed and count > @as(usize, 1) << @intCast(info.bit_depth)) return error.InvalidChunk;
            for (0..count) |i| {
                info.palette[i] = .{ data[i * 3], data[i * 3 + 1], data[i * 3 + 2] };
            }
            info.palette_len = count;
            info.has_plte = true;
            continue;
        }

        if (std.mem.eql(u8, chunk_type, "tRNS")) {
            if (info.has_trns or idat_started) return error.InvalidChunk;
            switch (info.color_type) {
                .grayscale => {
                    if (data.len != 2) return error.InvalidChunk;
                    info.trns_gray = std.mem.readInt(u16, data[0..2], .big);
                },
                .rgb => {
                    if (data.len != 6) return error.InvalidChunk;
                    info.trns_rgb = .{
                        std.mem.readInt(u16, data[0..2], .big),
                        std.mem.readInt(u16, data[2..4], .big),
                        std.mem.readInt(u16, data[4..6], .big),
                    };
                },
                .indexed => {
                    if (!info.has_plte or data.len > info.palette_len) return error.InvalidChunk;
                    @memcpy(info.trns_alpha[0..data.len], data);
                },
                .grayscale_alpha, .rgba => return error.InvalidChunk,
            }
            info.has_trns = true;
            continue;
        }

        if (std.mem.eql(u8, chunk_type, "IDAT")) {
            if (idat_finished) return error.NonContiguousIdat;
            if (info.color_type == .indexed and !info.has_plte) return error.MissingPalette;
            idat_started = true;
            info.idat_len = std.math.add(usize, info.idat_len, data.len) catch return error.InputTooLarge;
            if (info.idat_len > limits.max_compressed_bytes) return error.InputTooLarge;
            continue;
        }

        if (std.mem.eql(u8, chunk_type, "IEND")) {
            if (data.len != 0) return error.InvalidChunk;
            has_iend = true;
            break;
        }

        if (idat_started) idat_finished = true;
        const is_ancillary = (chunk_type[0] & 0x20) != 0;
        if (!is_ancillary) return error.UnsupportedCriticalChunk;
    }

    if (!has_ihdr or !has_iend) return error.TruncatedInput;
    if (info.idat_len == 0) return error.MissingImageData;
    return info;
}

pub fn decode(
    allocator: std.mem.Allocator,
    input: []const u8,
    limits: Limits,
    alpha_mode: AlphaMode,
) DecodeError!RgbaSurface {
    const info = try inspect(input, limits);

    const idat_buf = try allocator.alloc(u8, info.idat_len);
    defer allocator.free(idat_buf);

    const raw_buf = try allocator.alloc(u8, info.scratch_raw_len);
    defer allocator.free(raw_buf);

    const rgba_buf = try allocator.alloc(u8, info.rgba_len);
    errdefer allocator.free(rgba_buf);

    return decodeWithHeader(input, info, alpha_mode, rgba_buf, idat_buf, raw_buf);
}

/// Decodes without allocating. `inspect` gives the three lengths needed:
/// `rgba_len`, `idat_len` and `scratch_raw_len`. The parts of those lengths
/// must not overlap each other or `input`; nothing is written if they do.
pub fn decodeInto(
    input: []const u8,
    limits: Limits,
    alpha_mode: AlphaMode,
    rgba_out: []u8,
    scratch_idat: []u8,
    scratch_raw: []u8,
) DecodeError!RgbaSurface {
    const info = try inspect(input, limits);
    if (rgba_out.len < info.rgba_len) return error.OutputBufferTooSmall;
    if (scratch_idat.len < info.idat_len or scratch_raw.len < info.scratch_raw_len) return error.ScratchBufferTooSmall;
    const rgba = rgba_out[0..info.rgba_len];
    const idat = scratch_idat[0..info.idat_len];
    const raw = scratch_raw[0..info.scratch_raw_len];
    const ranges = [_][]const u8{ input, rgba, idat, raw };
    for (ranges, 0..) |a, i| {
        for (ranges[i + 1 ..]) |b| {
            if (surface.overlap(a, b)) return error.BuffersOverlap;
        }
    }
    return decodeWithHeader(input, info, alpha_mode, rgba, idat, raw);
}

fn decodeWithHeader(
    input: []const u8,
    info: ParsedHeader,
    alpha_mode: AlphaMode,
    rgba_buf: []u8,
    idat_buf: []u8,
    raw_buf: []u8,
) DecodeError!RgbaSurface {
    collectIdat(input, idat_buf);

    var in_reader: std.Io.Reader = .fixed(idat_buf);
    var out_writer: std.Io.Writer = .fixed(raw_buf);
    var decomp: std.compress.flate.Decompress = .init(&in_reader, .zlib, &.{});
    const written = decomp.reader.streamRemaining(&out_writer) catch |err| switch (err) {
        error.WriteFailed => return error.DecompressionOverflow,
        // A stream that filled the spare byte was too long before it was bad.
        error.ReadFailed => return if (out_writer.end > info.raw_len) error.DecompressionOverflow else error.InvalidDeflateStream,
    };
    if (written > info.raw_len) return error.DecompressionOverflow;
    if (written < info.raw_len) return error.TruncatedData;
    const scanlines = raw_buf[0..info.raw_len];

    try unfilterScanlines(scanlines, info.height, info.row_bytes, @max(@as(usize, 1), @as(usize, info.bits_per_pixel) / 8));
    try expandPixels(scanlines, rgba_buf, info);

    var result: RgbaSurface = .{
        .width = info.width,
        .height = info.height,
        .alpha_mode = .straight,
        .pixels = rgba_buf,
    };
    if (alpha_mode == .premultiplied) result.toPremultipliedInPlace();
    result.assertInvariants();
    return result;
}

fn collectIdat(input: []const u8, dest: []u8) void {
    var pos: usize = png_signature.len;
    var out_pos: usize = 0;
    while (pos + 12 <= input.len) {
        const chunk_len: usize = @intCast(std.mem.readInt(u32, input[pos..][0..4], .big));
        const chunk_type = input[pos + 4 ..][0..4];
        const data = input[pos + 8 ..][0..chunk_len];
        pos += 12 + chunk_len;
        if (std.mem.eql(u8, chunk_type, "IDAT")) {
            @memcpy(dest[out_pos .. out_pos + chunk_len], data);
            out_pos += chunk_len;
        } else if (std.mem.eql(u8, chunk_type, "IEND")) {
            break;
        }
    }
    std.debug.assert(out_pos == dest.len);
}

fn unfilterScanlines(raw_buf: []u8, height: u32, row_bytes: usize, bpp: usize) DecodeError!void {
    const stride = row_bytes + 1;
    for (0..@as(usize, height)) |y| {
        const row_offset = y * stride;
        const filter_type = raw_buf[row_offset];
        const row = raw_buf[row_offset + 1 .. row_offset + stride];
        const prev: ?[]const u8 = if (y == 0) null else raw_buf[(y - 1) * stride + 1 .. y * stride];

        switch (filter_type) {
            0 => {},
            1 => {
                for (bpp..row_bytes) |x| {
                    row[x] +%= row[x - bpp];
                }
            },
            2 => {
                if (prev) |p| {
                    for (0..row_bytes) |x| {
                        row[x] +%= p[x];
                    }
                }
            },
            3 => {
                for (0..row_bytes) |x| {
                    const left: u16 = if (x >= bpp) row[x - bpp] else 0;
                    const up: u16 = if (prev) |p| p[x] else 0;
                    row[x] +%= @intCast((left + up) >> 1);
                }
            },
            4 => {
                for (0..row_bytes) |x| {
                    const left: u8 = if (x >= bpp) row[x - bpp] else 0;
                    const up: u8 = if (prev) |p| p[x] else 0;
                    const up_left: u8 = if (prev) |p| (if (x >= bpp) p[x - bpp] else 0) else 0;
                    row[x] +%= paethPredictor(left, up, up_left);
                }
            },
            else => return error.InvalidFilterType,
        }
    }
}

fn paethPredictor(a: u8, b: u8, c: u8) u8 {
    const ai: i32 = a;
    const bi: i32 = b;
    const ci: i32 = c;
    const p: i32 = ai + bi - ci;
    const pa: u32 = @abs(p - ai);
    const pb: u32 = @abs(p - bi);
    const pc: u32 = @abs(p - ci);
    if (pa <= pb and pa <= pc) return a;
    if (pb <= pc) return b;
    return c;
}

fn readSubByteSample(row: []const u8, x: usize, bit_depth: u8) u8 {
    const samples_per_byte: usize = @as(usize, 8) / @as(usize, bit_depth);
    const byte = row[x / samples_per_byte];
    const index_in_byte = x % samples_per_byte;
    const shift: u3 = @intCast((samples_per_byte - 1 - index_in_byte) * @as(usize, bit_depth));
    const mask: u8 = @intCast((@as(u16, 1) << @intCast(bit_depth)) - 1);
    return (byte >> shift) & mask;
}

fn scaleGraySample(sample: u8, bit_depth: u8) u8 {
    return switch (bit_depth) {
        1 => if (sample != 0) 255 else 0,
        2 => sample * 85,
        4 => sample * 17,
        8 => sample,
        else => unreachable,
    };
}

fn expandPixels(raw_buf: []const u8, rgba_buf: []u8, info: ParsedHeader) DecodeError!void {
    const stride = info.row_bytes + 1;
    const width: usize = info.width;
    const height: usize = info.height;

    for (0..height) |y| {
        const row = raw_buf[y * stride + 1 .. (y + 1) * stride];
        const dst_row = rgba_buf[y * width * 4 .. (y + 1) * width * 4];

        switch (info.color_type) {
            .grayscale => {
                for (0..width) |x| {
                    const sample: u8 = if (info.bit_depth == 8) row[x] else readSubByteSample(row, x, info.bit_depth);
                    const g = scaleGraySample(sample, info.bit_depth);
                    const a: u8 = if (info.trns_gray) |tg| (if (tg == sample) 0 else 255) else 255;
                    dst_row[x * 4 + 0] = g;
                    dst_row[x * 4 + 1] = g;
                    dst_row[x * 4 + 2] = g;
                    dst_row[x * 4 + 3] = a;
                }
            },
            .rgb => {
                for (0..width) |x| {
                    const r = row[x * 3 + 0];
                    const g = row[x * 3 + 1];
                    const b = row[x * 3 + 2];
                    const a: u8 = if (info.trns_rgb) |trgb|
                        (if (trgb[0] == r and trgb[1] == g and trgb[2] == b) 0 else 255)
                    else
                        255;
                    dst_row[x * 4 + 0] = r;
                    dst_row[x * 4 + 1] = g;
                    dst_row[x * 4 + 2] = b;
                    dst_row[x * 4 + 3] = a;
                }
            },
            .indexed => {
                for (0..width) |x| {
                    const idx: usize = if (info.bit_depth == 8) row[x] else readSubByteSample(row, x, info.bit_depth);
                    if (idx >= info.palette_len) return error.PaletteIndexOutOfBounds;
                    const rgb = info.palette[idx];
                    dst_row[x * 4 + 0] = rgb[0];
                    dst_row[x * 4 + 1] = rgb[1];
                    dst_row[x * 4 + 2] = rgb[2];
                    dst_row[x * 4 + 3] = info.trns_alpha[idx];
                }
            },
            .grayscale_alpha => {
                for (0..width) |x| {
                    const g = row[x * 2 + 0];
                    const a = row[x * 2 + 1];
                    dst_row[x * 4 + 0] = g;
                    dst_row[x * 4 + 1] = g;
                    dst_row[x * 4 + 2] = g;
                    dst_row[x * 4 + 3] = a;
                }
            },
            .rgba => {
                @memcpy(dst_row, row[0 .. width * 4]);
            },
        }
    }
}
