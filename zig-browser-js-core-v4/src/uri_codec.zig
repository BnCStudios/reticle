//! ECMAScript URI and Annex B codecs. Internal strings are canonical WTF-8;
//! percent-encoded URI sequences alone must be strictly well-formed UTF-8.
const std = @import("std");
const units = @import("string_units.zig");

pub const Operation = enum { encodeURI, encodeURIComponent, decodeURI, decodeURIComponent, escape, unescape };
pub const Error = error{ MalformedUri, InvalidString, StringLimit, WorkLimit };
const hex = "0123456789ABCDEF";
const punctuation = ";/?:@&=+$,#";

fn consume(fuel: *usize, bytes: usize) Error!void {
    if (bytes > fuel.*) return error.WorkLimit;
    fuel.* -= bytes;
}

fn append(out: []u8, n: *usize, value: []const u8) Error!void {
    if (value.len > out.len - n.*) return error.StringLimit;
    @memcpy(out[n.*..][0..value.len], value);
    n.* += value.len;
}

fn ordinary(b: u8, keep_reserved: bool) bool {
    return std.ascii.isAlphanumeric(b) or std.mem.indexOfScalar(u8, "-_.!~*'()", b) != null or
        (keep_reserved and std.mem.indexOfScalar(u8, punctuation, b) != null);
}

fn encode(source: []const u8, out: []u8, keep_reserved: bool) Error!usize {
    // UTF-8 is exactly the byte projection of well-formed JS UTF-16. Lone
    // surrogates, although legal JS strings, must not be percent-encoded.
    if (!std.unicode.utf8ValidateSlice(source)) return error.MalformedUri;
    var used: usize = 0;
    for (source) |b| {
        if (ordinary(b, keep_reserved)) try append(out, &used, &.{b}) else try append(out, &used, &.{ '%', hex[b >> 4], hex[b & 15] });
    }
    return used;
}

fn escaped(source: []const u8, at: usize) ?u8 {
    if (source.len - at < 3 or source[at] != '%') return null;
    const a = std.fmt.charToDigit(source[at + 1], 16) catch return null;
    const b = std.fmt.charToDigit(source[at + 2], 16) catch return null;
    return a * 16 + b;
}

fn decode(source: []const u8, out: []u8, keep_reserved: bool) Error!usize {
    var i: usize = 0;
    var used: usize = 0;
    while (i < source.len) {
        if (source[i] != '%') {
            // Unescaped UTF-16 code units pass through, even lone surrogates.
            try append(out, &used, source[i..][0..1]);
            i += 1;
            continue;
        }
        const start = i;
        const first = escaped(source, i) orelse return error.MalformedUri;
        i += 3;
        const width = std.unicode.utf8ByteSequenceLength(first) catch return error.MalformedUri;
        if (width == 1) {
            if (keep_reserved and std.mem.indexOfScalar(u8, punctuation, first) != null)
                try append(out, &used, source[start..i])
            else
                try append(out, &used, &.{first});
            continue;
        }
        var seq: [4]u8 = .{ first, 0, 0, 0 };
        for (seq[1..width]) |*next| {
            next.* = escaped(source, i) orelse return error.MalformedUri;
            i += 3;
        }
        // Reject overlong encodings, UTF-8-encoded surrogates, values above
        // U+10FFFF, and invalid continuation bytes without replacing anything.
        _ = std.unicode.utf8Decode(seq[0..width]) catch return error.MalformedUri;
        try append(out, &used, seq[0..width]);
    }
    return used;
}

fn escapeUnit(out: []u8, used: *usize, value: u16) Error!void {
    if (value < 128 and (std.ascii.isAlphanumeric(@intCast(value)) or
        std.mem.indexOfScalar(u8, "@*_+-./", @intCast(value)) != null))
        return append(out, used, &.{@intCast(value)});
    if (value < 256) return append(out, used, &.{ '%', hex[value >> 4], hex[value & 15] });
    return append(out, used, &.{ '%', 'u', hex[value >> 12], hex[(value >> 8) & 15], hex[(value >> 4) & 15], hex[value & 15] });
}

fn legacyEscape(source: []const u8, out: []u8) Error!usize {
    const view = std.unicode.Wtf8View.init(source) catch return error.InvalidString;
    var iterator = view.iterator();
    var used: usize = 0;
    while (iterator.nextCodepoint()) |cp| {
        if (cp <= 0xffff) {
            try escapeUnit(out, &used, @intCast(cp));
        } else {
            const offset = cp - 0x10000;
            try escapeUnit(out, &used, @intCast(0xd800 + (offset >> 10)));
            try escapeUnit(out, &used, @intCast(0xdc00 + (offset & 0x3ff)));
        }
    }
    return used;
}

fn wideEscape(source: []const u8) ?u16 {
    if (source.len < 6 or source[0] != '%' or source[1] != 'u') return null;
    var value: u16 = 0;
    for (source[2..6]) |digit| value = value * 16 + (std.fmt.charToDigit(digit, 16) catch return null);
    return value;
}

fn appendScalar(out: []u8, used: *usize, cp: u21) Error!void {
    const encoded = units.encode(cp) catch return error.InvalidString;
    if (units.joinedBoundary(out[0..used.*], encoded.slice())) |combined| {
        // Canonicalize adjacent UTF-16 halves without losing lone ones.
        if (out.len - used.* < 1) return error.StringLimit;
        @memcpy(out[used.* - 3 ..][0..4], combined.slice());
        used.* += 1;
    } else try append(out, used, encoded.slice());
}

fn legacyUnescape(source: []const u8, out: []u8) Error!usize {
    var i: usize = 0;
    var used: usize = 0;
    while (i < source.len) {
        if (source[i] == '%') {
            if (wideEscape(source[i..])) |value| {
                try appendScalar(out, &used, value);
                i += 6;
                continue;
            }
            if (escaped(source, i)) |value| {
                try appendScalar(out, &used, value);
                i += 3;
                continue;
            }
        }
        const width = std.unicode.utf8ByteSequenceLength(source[i]) catch return error.InvalidString;
        if (source.len - i < width) return error.InvalidString;
        const cp = std.unicode.wtf8Decode(source[i..][0..width]) catch return error.InvalidString;
        try appendScalar(out, &used, cp);
        i += width;
    }
    return used;
}

pub fn run(op: Operation, source: []const u8, out: []u8, fuel: *usize) Error!usize {
    try consume(fuel, source.len);
    return switch (op) {
        .encodeURI => encode(source, out, true),
        .encodeURIComponent => encode(source, out, false),
        .decodeURI => decode(source, out, true),
        .decodeURIComponent => decode(source, out, false),
        .escape => legacyEscape(source, out),
        .unescape => legacyUnescape(source, out),
    };
}

test "URI codec: bounded bytes, case-preserved reserved escapes and strict percent UTF-8" {
    var out: [128]u8 = undefined;
    var fuel: usize = 1000;
    var n = try run(.encodeURI, ";/🐝 \\\u{80}", &out, &fuel);
    try std.testing.expectEqualStrings(";/%F0%9F%90%9D%20%5C%C2%80", out[0..n]);
    n = try run(.decodeURI, "%2f%23%5B%f0%9F%90%9d", &out, &fuel);
    try std.testing.expectEqualStrings("%2f%23[🐝", out[0..n]);
    n = try run(.decodeURIComponent, "%2f%23%5B%00", &out, &fuel);
    try std.testing.expectEqualStrings("/#[\x00", out[0..n]);
    for ([_][]const u8{ "%", "%2", "%1g", "%C0%AF", "%E0%80%80", "%ED%A0%80", "%F4%90%80%80", "%E2$%AC", "%80", "%C2" }) |bad|
        try std.testing.expectError(error.MalformedUri, run(.decodeURIComponent, bad, &out, &fuel));
    try std.testing.expectError(error.MalformedUri, run(.encodeURI, "\xed\xa0\x80", &out, &fuel));
    n = try run(.decodeURI, "\xed\xa0\x80", &out, &fuel);
    try std.testing.expectEqualStrings("\xed\xa0\x80", out[0..n]);
    try std.testing.expectError(error.StringLimit, run(.encodeURIComponent, "é", out[0..5], &fuel));
    fuel = 2;
    try std.testing.expectError(error.WorkLimit, run(.decodeURI, "%23", &out, &fuel));
}

test "Annex B codecs use UTF-16 units and leave malformed escapes in place" {
    var fuel: usize = 1000;
    var out: [100]u8 = undefined;
    var n = try run(.escape, "é🐝+!\xed\xa0\x80", &out, &fuel);
    try std.testing.expectEqualStrings("%E9%uD83D%uDC1D+%21%uD800", out[0..n]);
    n = try run(.unescape, "%E9%ud83d%uDc1D%Q0%uQ000", &out, &fuel);
    try std.testing.expectEqualStrings("é🐝%Q0%uQ000", out[0..n]);
}
