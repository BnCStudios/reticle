const std = @import("std");
const assert = std.debug.assert;
const flate = std.compress.flate;

pub const max_chunk_size: usize = 256 * 1024;
pub const max_chunks_default: usize = 4096;
pub const max_chunk_line_bytes: usize = 1024;
pub const max_decompression_ratio_default: usize = 100;
pub const decompression_ratio_floor_bytes: usize = 4096;
pub const max_mime_bytes: usize = 64;
pub const max_charset_bytes: usize = 32;

pub const DecodeError = error{
    InvalidChunkedEncoding,
    ChunkTooLarge,
    TooManyChunks,
    BodyTooLarge,
    DecompressionFailed,
    DecompressionOverflow,
    DecompressionRatioExceeded,
    UnsupportedContentEncoding,
};

pub const ContentEncoding = enum {
    identity,
    gzip,
    deflate,
    unknown,

    pub fn parse(raw: []const u8) ContentEncoding {
        const trimmed = std.mem.trim(u8, raw, " \t\r\n");
        if (trimmed.len == 0 or std.ascii.eqlIgnoreCase(trimmed, "identity")) return .identity;
        if (std.ascii.eqlIgnoreCase(trimmed, "gzip") or std.ascii.eqlIgnoreCase(trimmed, "x-gzip")) return .gzip;
        if (std.ascii.eqlIgnoreCase(trimmed, "deflate")) return .deflate;
        return .unknown;
    }
};

pub const MediaKind = enum {
    html,
    css,
    javascript,
    json,
    png,
    jpeg,
    gif,
    webp,
    svg,
    plain,
    octet_stream,
};

pub const ContentType = struct {
    mime_buf: [max_mime_bytes]u8 = @splat(0),
    mime_len: usize = 0,
    charset_buf: [max_charset_bytes]u8 = @splat(0),
    charset_len: usize = 0,
    kind: MediaKind = .octet_stream,

    pub fn mime(self: *const ContentType) []const u8 {
        return self.mime_buf[0..self.mime_len];
    }

    pub fn charset(self: *const ContentType) []const u8 {
        return self.charset_buf[0..self.charset_len];
    }

    pub fn parse(raw: []const u8) ContentType {
        var out: ContentType = .{};
        var parts = std.mem.splitScalar(u8, raw, ';');
        const first = std.mem.trim(u8, parts.next() orelse "", " \t\r\n");
        const mn = @min(first.len, max_mime_bytes);
        for (first[0..mn], 0..) |ch, i| out.mime_buf[i] = std.ascii.toLower(ch);
        out.mime_len = mn;

        while (parts.next()) |param| {
            const p = std.mem.trim(u8, param, " \t\r\n");
            const eq = std.mem.indexOfScalar(u8, p, '=') orelse continue;
            const k = std.mem.trim(u8, p[0..eq], " \t");
            if (std.ascii.eqlIgnoreCase(k, "charset")) {
                var v = std.mem.trim(u8, p[eq + 1 ..], " \t");
                if (v.len >= 2 and ((v[0] == '"' and v[v.len - 1] == '"') or (v[0] == '\'' and v[v.len - 1] == '\''))) {
                    v = v[1 .. v.len - 1];
                }
                const cn = @min(v.len, max_charset_bytes);
                for (v[0..cn], 0..) |ch, i| out.charset_buf[i] = std.ascii.toLower(ch);
                out.charset_len = cn;
            }
        }

        const m = out.mime();
        if (std.mem.eql(u8, m, "text/html") or std.mem.eql(u8, m, "application/xhtml+xml")) {
            out.kind = .html;
        } else if (std.mem.eql(u8, m, "text/css")) {
            out.kind = .css;
        } else if (std.mem.eql(u8, m, "application/javascript") or std.mem.eql(u8, m, "text/javascript")) {
            out.kind = .javascript;
        } else if (std.mem.eql(u8, m, "application/json")) {
            out.kind = .json;
        } else if (std.mem.eql(u8, m, "image/png")) {
            out.kind = .png;
        } else if (std.mem.eql(u8, m, "image/jpeg") or std.mem.eql(u8, m, "image/jpg")) {
            out.kind = .jpeg;
        } else if (std.mem.eql(u8, m, "image/gif")) {
            out.kind = .gif;
        } else if (std.mem.eql(u8, m, "image/webp")) {
            out.kind = .webp;
        } else if (std.mem.eql(u8, m, "image/svg+xml")) {
            out.kind = .svg;
        } else if (std.mem.eql(u8, m, "text/plain")) {
            out.kind = .plain;
        } else {
            out.kind = .octet_stream;
        }
        return out;
    }
};

/// Incrementally validates RFC 9112 chunked framing as wire bytes arrive.
/// Returns `true` as soon as the terminating zero-length chunk and trailer
/// section are complete, `false` when more bytes are needed, or a `DecodeError`
/// on malformed framing or cap violations.
pub fn isChunkedComplete(raw: []const u8, max_out: usize) DecodeError!bool {
    var pos: usize = 0;
    var total: usize = 0;
    var chunk_count: usize = 0;

    while (true) {
        const crlf = std.mem.indexOf(u8, raw[pos..], "\r\n") orelse {
            if (raw.len - pos > max_chunk_line_bytes) return error.InvalidChunkedEncoding;
            return false;
        };
        if (crlf > max_chunk_line_bytes) return error.InvalidChunkedEncoding;
        const size_line = raw[pos .. pos + crlf];
        pos += crlf + 2;

        const semi = std.mem.indexOfScalar(u8, size_line, ';') orelse size_line.len;
        const hex_str = std.mem.trim(u8, size_line[0..semi], " \t");
        if (hex_str.len == 0 or hex_str.len > 16) return error.InvalidChunkedEncoding;

        const chunk_len = std.fmt.parseInt(usize, hex_str, 16) catch return error.InvalidChunkedEncoding;
        if (chunk_len == 0) {
            if (pos + 2 <= raw.len and raw[pos] == '\r' and raw[pos + 1] == '\n') {
                return true;
            }
            if (std.mem.indexOf(u8, raw[pos..], "\r\n\r\n") != null) {
                return true;
            }
            return false;
        }

        chunk_count += 1;
        if (chunk_count > max_chunks_default) return error.TooManyChunks;
        if (chunk_len > max_chunk_size) return error.ChunkTooLarge;
        if (total + chunk_len > max_out) return error.BodyTooLarge;
        if (pos + chunk_len + 2 > raw.len) return false;

        total += chunk_len;
        pos += chunk_len;

        if (raw[pos] != '\r' or raw[pos + 1] != '\n') return error.InvalidChunkedEncoding;
        pos += 2;
    }
}

/// Strict RFC 9112 bounded Transfer-Encoding: chunked decoder.
pub fn decodeChunked(raw: []const u8, max_out: usize, out: []u8) DecodeError![]const u8 {
    assert(max_out <= out.len);
    var pos: usize = 0;
    var written: usize = 0;
    var chunk_count: usize = 0;

    while (true) {
        const crlf = std.mem.indexOf(u8, raw[pos..], "\r\n") orelse return error.InvalidChunkedEncoding;
        if (crlf > max_chunk_line_bytes) return error.InvalidChunkedEncoding;
        const size_line = raw[pos .. pos + crlf];
        pos += crlf + 2;

        // Strip optional chunk extensions (;ext=val)
        const semi = std.mem.indexOfScalar(u8, size_line, ';') orelse size_line.len;
        const hex_str = std.mem.trim(u8, size_line[0..semi], " \t");
        if (hex_str.len == 0 or hex_str.len > 16) return error.InvalidChunkedEncoding;

        const chunk_len = std.fmt.parseInt(usize, hex_str, 16) catch return error.InvalidChunkedEncoding;
        if (chunk_len == 0) {
            if (pos + 2 <= raw.len and raw[pos] == '\r' and raw[pos + 1] == '\n') {
                return out[0..written];
            }
            const trailer_end = std.mem.indexOf(u8, raw[pos..], "\r\n\r\n") orelse return error.InvalidChunkedEncoding;
            _ = trailer_end;
            return out[0..written];
        }

        chunk_count += 1;
        if (chunk_count > max_chunks_default) return error.TooManyChunks;
        if (chunk_len > max_chunk_size) return error.ChunkTooLarge;
        if (written + chunk_len > max_out) return error.BodyTooLarge;
        if (pos + chunk_len + 2 > raw.len) return error.InvalidChunkedEncoding;

        @memcpy(out[written .. written + chunk_len], raw[pos .. pos + chunk_len]);
        written += chunk_len;
        pos += chunk_len;

        if (raw[pos] != '\r' or raw[pos + 1] != '\n') return error.InvalidChunkedEncoding;
        pos += 2;
    }
}

/// Bounded gzip / deflate decompressor with strict anti-zip-bomb output cap.
pub fn decompressBounded(
    encoding: ContentEncoding,
    raw: []const u8,
    max_out: usize,
    out: []u8,
) DecodeError![]const u8 {
    return decompressBoundedWithRatio(encoding, raw, max_out, 0, out);
}

/// Bounded gzip / deflate decompressor enforcing both `max_out` and an optional
/// compression-ratio cap (`max_ratio > 0`) once output exceeds `decompression_ratio_floor_bytes`.
pub fn decompressBoundedWithRatio(
    encoding: ContentEncoding,
    raw: []const u8,
    max_out: usize,
    max_ratio: usize,
    out: []u8,
) DecodeError![]const u8 {
    assert(max_out <= out.len);
    switch (encoding) {
        .identity => {
            if (raw.len > max_out) return error.BodyTooLarge;
            @memcpy(out[0..raw.len], raw);
            return out[0..raw.len];
        },
        .gzip => return decompressContainer(.gzip, raw, max_out, max_ratio, out),
        .deflate => {
            return decompressContainer(.zlib, raw, max_out, max_ratio, out) catch |err| switch (err) {
                error.DecompressionOverflow => return error.DecompressionOverflow,
                error.DecompressionRatioExceeded => return error.DecompressionRatioExceeded,
                else => return decompressContainer(.raw, raw, max_out, max_ratio, out),
            };
        },
        .unknown => return error.UnsupportedContentEncoding,
    }
}

fn decompressContainer(
    container: flate.Container,
    raw: []const u8,
    max_out: usize,
    max_ratio: usize,
    out: []u8,
) DecodeError![]const u8 {
    var in_reader: std.Io.Reader = .fixed(raw);
    var window: [flate.max_window_len]u8 = undefined;
    var decomp: flate.Decompress = .init(&in_reader, container, &window);

    const ratio_limit: ?usize = if (max_ratio > 0) blk: {
        const scaled = std.math.mul(usize, @max(raw.len, 1), max_ratio) catch std.math.maxInt(usize);
        break :blk @max(scaled, decompression_ratio_floor_bytes);
    } else null;

    var written: usize = 0;
    while (true) {
        if (written < max_out) {
            const n = decomp.reader.readSliceShort(out[written..max_out]) catch return error.DecompressionFailed;
            written += n;
            if (ratio_limit) |rl| {
                if (written > rl) return error.DecompressionRatioExceeded;
            }
            if (n == 0) return out[0..written];
        } else {
            var probe: [1]u8 = undefined;
            const extra = decomp.reader.readSliceShort(&probe) catch return error.DecompressionFailed;
            if (extra > 0) return error.DecompressionOverflow;
            if (ratio_limit) |rl| {
                if (written > rl) return error.DecompressionRatioExceeded;
            }
            return out[0..written];
        }
    }
}

test "decodeChunked and isChunkedComplete parse multi-chunk payloads and reject malformed" {
    var out: [128]u8 = undefined;
    const valid = "5;ext=1\r\nHello\r\n7\r\n, world\r\n0\r\n\r\n";
    try std.testing.expect(!try isChunkedComplete("5\r\nHello\r\n0\r\n", out.len));
    try std.testing.expect(try isChunkedComplete(valid, out.len));

    const decoded = try decodeChunked(valid, out.len, &out);
    try std.testing.expectEqualStrings("Hello, world", decoded);

    try std.testing.expectError(error.InvalidChunkedEncoding, decodeChunked("5\r\nHelloXX0\r\n\r\n", out.len, &out));
    try std.testing.expectError(error.BodyTooLarge, decodeChunked(valid, 8, &out));
}

test "decompressBounded handles gzip and zlib deflate and rejects zip bomb" {
    var payload: [4096]u8 = undefined;
    @memset(&payload, 'A');

    var gz_buf: [8192]u8 = undefined;
    var gz_writer: std.Io.Writer = .fixed(&gz_buf);
    var comp_buf: [flate.max_window_len]u8 = undefined;
    var gz_comp = try flate.Compress.Huffman.init(&gz_writer, &comp_buf, .gzip);
    try gz_comp.writer.writeAll(&payload);
    try gz_comp.finish();
    const gz_bytes = gz_writer.buffered();

    var out_ok: [4096]u8 = undefined;
    const plain = try decompressBounded(.gzip, gz_bytes, out_ok.len, &out_ok);
    try std.testing.expectEqualSlices(u8, &payload, plain);

    var out_small: [512]u8 = undefined;
    try std.testing.expectError(error.DecompressionOverflow, decompressBounded(.gzip, gz_bytes, out_small.len, &out_small));

    var zl_buf: [8192]u8 = undefined;
    var zl_writer: std.Io.Writer = .fixed(&zl_buf);
    var zl_comp = try flate.Compress.Huffman.init(&zl_writer, &comp_buf, .zlib);
    try zl_comp.writer.writeAll("hello deflate");
    try zl_comp.finish();
    const zl_bytes = zl_writer.buffered();

    var out_zl: [64]u8 = undefined;
    const plain_zl = try decompressBounded(.deflate, zl_bytes, out_zl.len, &out_zl);
    try std.testing.expectEqualStrings("hello deflate", plain_zl);
}

test "ContentType parses mime and charset cleanly" {
    const ct1 = ContentType.parse("Text/HTML; Charset=\"UTF-8\"");
    try std.testing.expectEqualStrings("text/html", ct1.mime());
    try std.testing.expectEqualStrings("utf-8", ct1.charset());
    try std.testing.expectEqual(MediaKind.html, ct1.kind);

    const ct2 = ContentType.parse("image/png");
    try std.testing.expectEqual(MediaKind.png, ct2.kind);
    try std.testing.expectEqualStrings("", ct2.charset());

    const ct3 = ContentType.parse("application/javascript; charset=utf-8");
    try std.testing.expectEqual(MediaKind.javascript, ct3.kind);
}
