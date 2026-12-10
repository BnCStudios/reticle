//! CSS Syntax preprocessing/escape consumption for identifier tokens.
//! The returned source offset is independent of the decoded UTF-8 length.
//! This is not a replacement for a selector grammar or string/value lexer.
const std = @import("std");

pub const Part = struct {
    next: usize,
    bytes: [4]u8 = undefined,
    len: u3,
};

pub fn consume(source: []const u8, at: usize) error{InvalidEscape}!Part {
    if (at >= source.len or source[at] != '\\' or source.len - at < 2) return error.InvalidEscape;
    var i = at + 1;
    const first = source[i];
    if (first == '\r' or first == '\n' or first == '\x0c') return error.InvalidEscape;
    if (std.ascii.isHex(first)) {
        var value: u24 = 0;
        const limit = @min(i +| 6, source.len);
        while (i < limit) : (i += 1) {
            const hex = std.fmt.charToDigit(source[i], 16) catch break;
            value = value * 16 + hex;
        }
        if (i < source.len) switch (source[i]) {
            ' ', '\t', '\n', '\x0c' => i += 1,
            '\r' => {
                i += 1;
                if (i < source.len and source[i] == '\n') i += 1;
            },
            else => {},
        };
        if (value > 0x10ffff or value == 0 or (value >= 0xd800 and value <= 0xdfff)) value = 0xfffd;
        var result: Part = .{ .next = i, .len = undefined };
        result.len = std.unicode.utf8Encode(@intCast(value), &result.bytes) catch unreachable;
        return result;
    }
    const len = std.unicode.utf8ByteSequenceLength(first) catch return error.InvalidEscape;
    if (len > source.len - i) return error.InvalidEscape;
    _ = std.unicode.utf8Decode(source[i..][0..len]) catch return error.InvalidEscape;
    if (first == 0) return .{ .next = i + 1, .len = 3, .bytes = .{ 0xef, 0xbf, 0xbd, undefined } };
    var result: Part = .{ .next = i + len, .len = len };
    @memcpy(result.bytes[0..len], source[i..][0..len]);
    return result;
}

/// The caller supplies only the source span previously consumed as an ident.
/// No allocation or synthetic class name and no normalization of literal bytes.
pub fn eql(raw: []const u8, actual: []const u8) bool {
    var i: usize = 0;
    var j: usize = 0;
    while (i < raw.len) {
        if (raw[i] != '\\') {
            if (j == actual.len or raw[i] != actual[j]) return false;
            i += 1;
            j += 1;
        } else {
            const part = consume(raw, i) catch return false;
            if (part.len > actual.len - j or !std.mem.eql(u8, part.bytes[0..part.len], actual[j..][0..part.len])) return false;
            i = part.next;
            j += part.len;
        }
    }
    return j == actual.len;
}

test "Tailwind punctuation remains one case-sensitive class atom" {
    try std.testing.expect(eql("\\@container\\/main", "@container/main"));
    try std.testing.expect(eql("dark\\:text-white\\/50", "dark:text-white/50"));
    try std.testing.expect(eql("bg-\\[color-mix\\(in_oklab\\,red\\,blue\\)\\]", "bg-[color-mix(in_oklab,red,blue)]"));
    try std.testing.expect(!eql("dark\\:text-white\\/50", "Dark:text-white/50"));
    try std.testing.expect(!eql("dark\\:text-white\\/50", "dark:text-white/500"));
}

test "hex continuation, Unicode and null/surrogate replacement consume exact bytes" {
    try std.testing.expect(eql("\\32 5\\%", "25%"));
    try std.testing.expect(eql("\\000032\r\n5\\%", "25%"));
    try std.testing.expect(eql("color-\\1F3A8 ", "color-🎨"));
    try std.testing.expect(eql("prefix-\\0-\\d800-\\110000", "prefix-�-�-�"));
    try std.testing.expect(eql("x\\é", "xé"));
    try std.testing.expectError(error.InvalidEscape, consume("\\\n", 0));
    try std.testing.expectError(error.InvalidEscape, consume("\\", 0));
    try std.testing.expectError(error.InvalidEscape, consume("\\\xff", 0));
}
