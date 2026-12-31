//! Preprocess literal input before character references are resolved. Byte
//! offsets into the original buffer stay valid for both incremental parsers.
const std = @import("std");

/// Limit normalized bytes without splitting the replacement for a NUL.
pub fn bounded(raw: []const u8, limit: usize) []const u8 {
    if (raw.len <= limit / 3) return raw;
    var left = limit;
    var i: usize = 0;
    while (i < raw.len) : (i += 1) {
        const width: usize = if (raw[i] == 0) 3 else 1;
        if (width > left) break;
        left -= width;
        if (raw[i] == '\r' and i + 1 < raw.len and raw[i + 1] == '\n') i += 1;
    }
    return raw[0..i];
}

pub fn copy(allocator: std.mem.Allocator, raw: []const u8, replace_nulls: bool, lowercase: bool) std.mem.Allocator.Error![]u8 {
    const nulls = if (replace_nulls) std.mem.countScalar(u8, raw, 0) else 0;
    const len = raw.len - std.mem.count(u8, raw, "\r\n") + 2 * nulls;
    const buf = try allocator.alloc(u8, len);
    var i: usize = 0;
    var j: usize = 0;
    while (i < raw.len) : (i += 1) {
        const c = raw[i];
        if (c == 0 and replace_nulls) {
            @memcpy(buf[j..][0..3], "\u{fffd}");
            j += 3;
        } else if (c == '\r') {
            if (i + 1 < raw.len and raw[i + 1] == '\n') i += 1;
            buf[j] = '\n';
            j += 1;
        } else {
            buf[j] = if (lowercase) std.ascii.toLower(c) else c;
            j += 1;
        }
    }
    return buf;
}
