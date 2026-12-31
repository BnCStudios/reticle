//! Formats and header sizes, read without decoding.
//!
//! The probe reports dimensions without applying dimension or pixel limits.

const std = @import("std");
const gif = @import("gif.zig");
const Limits = @import("surface.zig").Limits;

pub const Format = enum {
    png,
    jpeg,
    gif,
    webp,
};

pub const ImageHeader = struct {
    format: Format,
    width: u32,
    height: u32,
};

pub const ProbeError = error{
    TruncatedHeader,
    UnsupportedFormat,
    InvalidHeader,
    InvalidDimensions,
};

const png_signature = [8]u8{ 0x89, 'P', 'N', 'G', 0x0d, 0x0a, 0x1a, 0x0a };
const max_jpeg_markers = (Limits{}).max_chunks;

pub fn probeHeader(bytes: []const u8) ProbeError!ImageHeader {
    if (bytes.len < 4) return error.TruncatedHeader;

    if (bytes.len >= 8 and std.mem.eql(u8, bytes[0..8], &png_signature)) {
        return probePng(bytes);
    }
    if (bytes[0] == 0xff and bytes[1] == 0xd8) {
        return probeJpeg(bytes);
    }
    if (isGif(bytes)) {
        return probeGif(bytes);
    }
    if (isWebp(bytes)) {
        return probeWebp(bytes);
    }
    return error.UnsupportedFormat;
}

pub fn isGif(bytes: []const u8) bool {
    return std.mem.startsWith(u8, bytes, "GIF87a") or std.mem.startsWith(u8, bytes, "GIF89a");
}

pub fn isWebp(bytes: []const u8) bool {
    return bytes.len >= 12 and std.mem.eql(u8, bytes[0..4], "RIFF") and std.mem.eql(u8, bytes[8..12], "WEBP");
}

fn probePng(bytes: []const u8) ProbeError!ImageHeader {
    if (bytes.len < 24) return error.TruncatedHeader;
    const ihdr_len = std.mem.readInt(u32, bytes[8..12], .big);
    if (ihdr_len != 13 or !std.mem.eql(u8, bytes[12..16], "IHDR")) return error.InvalidHeader;
    const width = std.mem.readInt(u32, bytes[16..20], .big);
    const height = std.mem.readInt(u32, bytes[20..24], .big);
    if (width == 0 or height == 0) return error.InvalidDimensions;
    return .{ .format = .png, .width = width, .height = height };
}

fn probeGif(bytes: []const u8) ProbeError!ImageHeader {
    if (bytes.len < 10) return error.TruncatedHeader;
    // Reserve the same canvas as the decoder when the descriptor is available.
    // A header alone still supplies the logical screen size.
    const width, const height = gif.firstFrameSize(bytes) catch [2]u32{
        std.mem.readInt(u16, bytes[6..8], .little),
        std.mem.readInt(u16, bytes[8..10], .little),
    };
    if (width == 0 or height == 0) return error.InvalidDimensions;
    return .{ .format = .gif, .width = width, .height = height };
}

fn isJpegSofMarker(marker: u8) bool {
    return switch (marker) {
        0xc0, 0xc1, 0xc2, 0xc3, 0xc5, 0xc6, 0xc7, 0xc9, 0xca, 0xcb, 0xcd, 0xce, 0xcf => true,
        else => false,
    };
}

fn probeJpeg(bytes: []const u8) ProbeError!ImageHeader {
    var pos: usize = 2;
    var steps: usize = 0;
    while (pos < bytes.len and steps < max_jpeg_markers) : (steps += 1) {
        if (bytes[pos] != 0xff) return error.InvalidHeader;
        while (pos < bytes.len and bytes[pos] == 0xff) : (pos += 1) {}
        if (pos >= bytes.len) return error.TruncatedHeader;
        const marker = bytes[pos];
        pos += 1;

        if (marker == 0x00) return error.InvalidHeader;
        if (marker == 0xd9 or marker == 0xda) return error.InvalidHeader;
        if (marker == 0x01 or (marker >= 0xd0 and marker <= 0xd8)) continue;

        if (pos + 2 > bytes.len) return error.TruncatedHeader;
        const seg_len: usize = std.mem.readInt(u16, bytes[pos..][0..2], .big);
        if (seg_len < 2) return error.InvalidHeader;
        if (pos + seg_len > bytes.len) return error.TruncatedHeader;

        if (isJpegSofMarker(marker)) {
            if (seg_len < 8) return error.InvalidHeader;
            const height: u32 = std.mem.readInt(u16, bytes[pos + 3 ..][0..2], .big);
            const width: u32 = std.mem.readInt(u16, bytes[pos + 5 ..][0..2], .big);
            if (width == 0 or height == 0) return error.InvalidDimensions;
            return .{ .format = .jpeg, .width = width, .height = height };
        }
        pos += seg_len;
    }
    return error.InvalidHeader;
}

fn probeWebp(bytes: []const u8) ProbeError!ImageHeader {
    if (bytes.len < 20) return error.TruncatedHeader;
    const chunk_tag = bytes[12..16];
    const chunk_size = std.mem.readInt(u32, bytes[16..20], .little);
    const available = @min(bytes.len - 20, chunk_size);
    return webpChunkHeader(chunk_tag, bytes[20..][0..available]);
}

pub fn webpChunkHeader(chunk_tag: []const u8, p: []const u8) ProbeError!ImageHeader {
    if (std.mem.eql(u8, chunk_tag, "VP8 ")) {
        if (p.len < 10) return error.TruncatedHeader;
        if ((p[0] & 0x01) != 0) return error.InvalidHeader;
        if (p[3] != 0x9d or p[4] != 0x01 or p[5] != 0x2a) return error.InvalidHeader;
        const raw_w = std.mem.readInt(u16, p[6..8], .little);
        const raw_h = std.mem.readInt(u16, p[8..10], .little);
        const width: u32 = raw_w & 0x3fff;
        const height: u32 = raw_h & 0x3fff;
        if (width == 0 or height == 0) return error.InvalidDimensions;
        return .{ .format = .webp, .width = width, .height = height };
    }

    if (std.mem.eql(u8, chunk_tag, "VP8L")) {
        if (p.len < 5) return error.TruncatedHeader;
        if (p[0] != 0x2f) return error.InvalidHeader;
        const bits = std.mem.readInt(u32, p[1..5], .little);
        const width: u32 = (bits & 0x3fff) + 1;
        const height: u32 = ((bits >> 14) & 0x3fff) + 1;
        return .{ .format = .webp, .width = width, .height = height };
    }

    if (std.mem.eql(u8, chunk_tag, "VP8X")) {
        if (p.len < 10) return error.TruncatedHeader;
        const width: u32 = (@as(u32, p[4]) | (@as(u32, p[5]) << 8) | (@as(u32, p[6]) << 16)) + 1;
        const height: u32 = (@as(u32, p[7]) | (@as(u32, p[8]) << 8) | (@as(u32, p[9]) << 16)) + 1;
        return .{ .format = .webp, .width = width, .height = height };
    }

    return error.InvalidHeader;
}
