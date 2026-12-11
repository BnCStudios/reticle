//! Bounded geometry witness for digest-bound 8-bit RGBA PNG bodies. Validate
//! scanlines and complete streams, but do not color-manage or certify paint.
const std = @import("std");
pub const Error = error{UnprovedRgbaPngGeometry} || std.mem.Allocator.Error;
pub const max_bytes = 256 * 1024;
const max_axis = 1024;
const figure_axis = 1536;
pub const Dimensions = struct { width: u16, height: u16 };
pub fn measure(allocator: std.mem.Allocator, source: []const u8) Error!Dimensions {
    return measureGeometry(allocator, source, false);
}

pub fn measureNeutralFigureRgb(allocator: std.mem.Allocator, source: []const u8) Error!Dimensions {
    return measureGeometry(allocator, source, true);
}

fn measureGeometry(allocator: std.mem.Allocator, source: []const u8, figure: bool) Error!Dimensions {
    const axis: u32 = if (figure) figure_axis else max_axis;
    const channels: usize = if (figure) 3 else 4;
    const color_type: u8 = if (figure) 2 else 6;
    const signature = &[_]u8{ 137, 80, 78, 71, 13, 10, 26, 10 };
    if (source.len < 8 or source.len > max_bytes or !std.mem.eql(u8, signature, source[0..8]))
        return error.UnprovedRgbaPngGeometry;
    const compressed = try allocator.alloc(u8, source.len);
    defer allocator.free(compressed);
    var used: usize = 0;
    var size: ?Dimensions = null;
    var rest = source[8..];
    var end = false;
    var count: u16 = 0;
    while (rest.len != 0) {
        count += 1;
        if (rest.len < 12 or count > 16 or end) return error.UnprovedRgbaPngGeometry;
        const n: usize = std.mem.readInt(u32, rest[0..4], .big);
        if (n > rest.len - 12) return error.UnprovedRgbaPngGeometry;
        const kind = rest[4..8];
        const data = rest[8..][0..n];
        const crc = std.mem.readInt(u32, rest[8 + n ..][0..4], .big);
        if (std.hash.Crc32.hash(rest[4 .. 8 + n]) != crc) return error.UnprovedRgbaPngGeometry;
        if (std.mem.eql(u8, kind, "IHDR")) {
            if (size != null or n != 13) return error.UnprovedRgbaPngGeometry;
            const w = std.mem.readInt(u32, data[0..4], .big);
            const h = std.mem.readInt(u32, data[4..8], .big);
            if (w == 0 or h == 0 or w > axis or h > axis or
                !std.mem.eql(u8, data[8..], &.{ 8, color_type, 0, 0, 0 }))
                return error.UnprovedRgbaPngGeometry;
            size = .{ .width = @intCast(w), .height = @intCast(h) };
        } else if (size == null) {
            return error.UnprovedRgbaPngGeometry;
        } else if (std.mem.eql(u8, kind, "IDAT")) {
            if (n == 0 or n > compressed.len - used) return error.UnprovedRgbaPngGeometry;
            @memcpy(compressed[used..][0..n], data);
            used += n;
        } else if (std.mem.eql(u8, kind, "IEND")) {
            if (n != 0 or used == 0) return error.UnprovedRgbaPngGeometry;
            end = true;
        } else return error.UnprovedRgbaPngGeometry;
        rest = rest[12 + n ..];
    }
    const dims = size orelse return error.UnprovedRgbaPngGeometry;
    if (!end) return error.UnprovedRgbaPngGeometry;
    const history = try allocator.alloc(u8, std.compress.flate.max_window_len);
    defer allocator.free(history);
    var raw: std.Io.Reader = .fixed(compressed[0..used]);
    var decoder: std.compress.flate.Decompress = .init(&raw, .zlib, history);
    var row: [figure_axis * 4 + 1]u8 = undefined;
    const stride: usize = @as(usize, dims.width) * channels + 1;
    for (0..dims.height) |_| {
        decoder.reader.readSliceAll(row[0..stride]) catch return error.UnprovedRgbaPngGeometry;
        if (row[0] > 4) return error.UnprovedRgbaPngGeometry;
    }
    var extra: [1]u8 = undefined;
    if ((decoder.reader.readSliceShort(&extra) catch return error.UnprovedRgbaPngGeometry) != 0 or raw.bufferedLen() != 0)
        return error.UnprovedRgbaPngGeometry;
    return dims;
}
