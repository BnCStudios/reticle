//! Bounded frame-header geometry only. This does not decode JPEG samples or
//! certify paint; consumers must prove pixel invisibility independently.
const std = @import("std");
pub const max_bytes: usize = 65535;
pub const Dimensions = struct { width: u16, height: u16 };
const Failure = error{UnprovedJpegHeader};
fn be16(bytes: *const [2]u8) u16 {
    return std.mem.readInt(u16, bytes, .big);
}
pub fn read(bytes: []const u8) Failure!Dimensions {
    if (bytes.len < 24 or bytes.len > max_bytes or
        !std.mem.eql(u8, bytes[0..2], "\xff\xd8") or
        !std.mem.eql(u8, bytes[bytes.len - 2 ..], "\xff\xd9"))
        return error.UnprovedJpegHeader;
    var offset: usize = 2;
    var frame: ?Dimensions = null;
    while (offset + 4 <= bytes.len - 2) {
        if (bytes[offset] != 0xff) return error.UnprovedJpegHeader;
        offset += 1;
        while (offset < bytes.len - 2 and bytes[offset] == 0xff) offset += 1;
        if (offset + 3 > bytes.len - 2) return error.UnprovedJpegHeader;
        const marker = bytes[offset];
        offset += 1;
        const size = be16(bytes[offset..][0..2]);
        if (size < 2 or size > bytes.len - 2 - offset) return error.UnprovedJpegHeader;
        const payload = bytes[offset + 2 .. offset + size];
        switch (marker) {
            0xc0, 0xc2 => {
                if (frame != null or payload.len != 15 or payload[0] != 8 or payload[5] != 3)
                    return error.UnprovedJpegHeader;
                const width = be16(payload[3..5]);
                const height = be16(payload[1..3]);
                if (width == 0 or height == 0) return error.UnprovedJpegHeader;
                for (0..3) |i| {
                    const k = 6 + 3 * i;
                    if (payload[k] != i + 1 or payload[k + 1] >> 4 == 0 or payload[k + 1] >> 4 > 4 or
                        payload[k + 1] & 15 == 0 or payload[k + 1] & 15 > 4 or payload[k + 2] > 3)
                        return error.UnprovedJpegHeader;
                }
                frame = .{ .width = width, .height = height };
            },
            0xda => {
                if (payload.len < 6 or payload[0] == 0 or payload[0] > 3 or payload.len != 4 + 2 * @as(usize, payload[0]) or
                    offset + size >= bytes.len - 2)
                    return error.UnprovedJpegHeader;
                return frame orelse error.UnprovedJpegHeader;
            },
            0xc4, 0xdb, 0xdd, 0xe0...0xef, 0xfe => {},
            else => return error.UnprovedJpegHeader,
        }
        offset += size;
    }
    return error.UnprovedJpegHeader;
}
