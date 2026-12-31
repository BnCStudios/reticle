//! Decoding by content, and from base64 `data:` URIs.

const std = @import("std");
const surface = @import("surface.zig");
const png = @import("png.zig");
const jpeg = @import("jpeg.zig");
const gif = @import("gif.zig");
const webp = @import("webp.zig");
const probe = @import("probe.zig");

pub const AlphaMode = surface.AlphaMode;
pub const Limits = surface.Limits;
pub const RgbaSurface = surface.RgbaSurface;

pub const ImageDecodeError = png.DecodeError || jpeg.JpegError || gif.DecodeError || webp.DecodeError || error{
    InvalidDataUri,
    UnsupportedDataUri,
    InvalidBase64,
};

/// Auto-sniffs PNG, JPEG, GIF or WebP and decodes into an RGBA8888 surface
/// (default `.straight` alpha mode) under strict `limits`.
pub fn decodeImage(
    allocator: std.mem.Allocator,
    bytes: []const u8,
    limits: Limits,
) ImageDecodeError!RgbaSurface {
    return decodeImageWithAlpha(allocator, bytes, limits, .straight);
}

/// Auto-sniffs PNG, JPEG, GIF or WebP and decodes into an RGBA8888 surface
/// with caller-selected `alpha_mode` under strict `limits`.
pub fn decodeImageWithAlpha(
    allocator: std.mem.Allocator,
    bytes: []const u8,
    limits: Limits,
    alpha_mode: AlphaMode,
) ImageDecodeError!RgbaSurface {
    if (bytes.len > limits.max_compressed_bytes) return error.InputTooLarge;
    if (bytes.len < 2) return error.TruncatedInput;

    if (bytes.len >= png.png_signature.len and std.mem.eql(u8, bytes[0..png.png_signature.len], &png.png_signature)) {
        return png.decode(allocator, bytes, limits, alpha_mode);
    }
    if (bytes[0] == 0xff and bytes[1] == 0xd8) {
        return jpeg.decode(allocator, bytes, limits, alpha_mode);
    }
    if (probe.isGif(bytes)) return gif.decode(allocator, bytes, limits, alpha_mode);
    if (probe.isWebp(bytes)) return webp.decode(allocator, bytes, limits, alpha_mode);
    return error.UnsupportedFormat;
}

/// Decodes a bounded base64 image data URI
/// into an RGBA8888 surface (default `.straight` alpha mode).
pub fn decodeDataUri(
    allocator: std.mem.Allocator,
    uri: []const u8,
    limits: Limits,
) ImageDecodeError!RgbaSurface {
    return decodeDataUriWithAlpha(allocator, uri, limits, .straight);
}

/// Decodes a bounded base64 image data URI
/// into an RGBA8888 surface with caller-selected `alpha_mode`.
pub fn decodeDataUriWithAlpha(
    allocator: std.mem.Allocator,
    uri: []const u8,
    limits: Limits,
    alpha_mode: AlphaMode,
) ImageDecodeError!RgbaSurface {
    const trimmed = std.mem.trim(u8, uri, " \t\r\n");
    if (trimmed.len < 5 or !std.ascii.eqlIgnoreCase(trimmed[0..5], "data:")) {
        return error.InvalidDataUri;
    }

    const comma = std.mem.findScalar(u8, trimmed[5..], ',') orelse return error.InvalidDataUri;
    const meta = trimmed[5 .. 5 + comma];
    const b64_raw = trimmed[5 + comma + 1 ..];

    var parts = std.mem.splitScalar(u8, meta, ';');
    const mime_raw = std.mem.trim(u8, parts.next() orelse return error.InvalidDataUri, " \t");
    const expected_kind: probe.Format = if (std.ascii.eqlIgnoreCase(mime_raw, "image/png"))
        .png
    else if (std.ascii.eqlIgnoreCase(mime_raw, "image/jpeg") or std.ascii.eqlIgnoreCase(mime_raw, "image/jpg"))
        .jpeg
    else if (std.ascii.eqlIgnoreCase(mime_raw, "image/gif"))
        .gif
    else if (std.ascii.eqlIgnoreCase(mime_raw, "image/webp"))
        .webp
    else
        return error.UnsupportedDataUri;

    var is_base64 = false;
    while (parts.next()) |param_raw| {
        const param = std.mem.trim(u8, param_raw, " \t");
        if (std.ascii.eqlIgnoreCase(param, "base64")) {
            is_base64 = true;
        }
    }
    if (!is_base64) return error.UnsupportedDataUri;

    // Count non-whitespace base64 characters and enforce bounded payload cap before allocating.
    var clean_len: usize = 0;
    var last_two = [2]u8{ 0, 0 };
    for (b64_raw) |ch| {
        if (ch == ' ' or ch == '\t' or ch == '\r' or ch == '\n') continue;
        clean_len += 1;
        last_two = .{ last_two[1], ch };
    }
    if (clean_len == 0) return error.TruncatedInput;

    // Upper bound on base64 input size for limits.max_compressed_bytes: ceil(max / 3) * 4.
    const max_b64_chars = ((limits.max_compressed_bytes / 3) +| 1) *| 4;
    if (clean_len > max_b64_chars) return error.InputTooLarge;

    // The exact decoded length, padding taken off, so that a payload over the
    // limit is refused before anything is allocated.
    if (clean_len % 4 != 0) return error.InvalidBase64;
    var decoded_len = clean_len / 4 * 3;
    for (last_two) |ch| {
        if (ch == '=') decoded_len -= 1;
    }
    if (decoded_len > limits.max_compressed_bytes) return error.InputTooLarge;

    const clean_b64 = try allocator.alloc(u8, clean_len);
    defer allocator.free(clean_b64);

    var ci: usize = 0;
    for (b64_raw) |ch| {
        if (ch == ' ' or ch == '\t' or ch == '\r' or ch == '\n') continue;
        clean_b64[ci] = ch;
        ci += 1;
    }

    const decoded = try allocator.alloc(u8, decoded_len);
    defer allocator.free(decoded);

    std.base64.standard.Decoder.decode(decoded, clean_b64) catch return error.InvalidBase64;

    return switch (expected_kind) {
        .png => png.decode(allocator, decoded, limits, alpha_mode),
        .jpeg => jpeg.decode(allocator, decoded, limits, alpha_mode),
        .gif => gif.decode(allocator, decoded, limits, alpha_mode),
        .webp => webp.decode(allocator, decoded, limits, alpha_mode),
    };
}
