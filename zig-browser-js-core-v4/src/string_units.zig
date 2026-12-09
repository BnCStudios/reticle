//! Primitive JS strings store canonical WTF-8 internally, preserving all
//! UTF-16 code units. Callers must validate ordinary UTF-8 at external edges.
const std = @import("std");

pub const Error = error{ InvalidUtf8, OutputLimit };
pub const Char = struct {
    bytes: [4]u8 = undefined,
    len: u3 = 0,

    pub fn slice(self: *const Char) []const u8 {
        return self.bytes[0..self.len];
    }
};

const Position = struct {
    scalar: u21,
    second: bool,
};

fn pos(input: []const u8, index: usize) Error!?Position {
    const valid = std.unicode.Wtf8View.init(input) catch return error.InvalidUtf8;
    var it = valid.iterator();
    var remaining = index;
    while (it.nextCodepoint()) |scalar| {
        if (remaining == 0) return .{ .scalar = scalar, .second = false };
        if (scalar > 0xffff) {
            if (remaining == 1) return .{ .scalar = scalar, .second = true };
            remaining -= 2;
        } else remaining -= 1;
    }
    return null;
}

fn unit(place: Position) u16 {
    if (place.scalar <= 0xffff) return @intCast(place.scalar);
    const adjust = place.scalar - 0x10000;
    return @intCast(if (place.second) 0xdc00 + (adjust & 0x3ff) else 0xd800 + (adjust >> 10));
}

/// Out of range is missing; the JS caller chooses NaN for charCodeAt.
pub fn unitAt(input: []const u8, index: usize) Error!?u16 {
    return unit((try pos(input, index)) orelse return null);
}

/// A trailing surrogate is returned as its own numeric value, exactly as
/// codePointAt does when the supplied index starts inside a surrogate pair.
pub fn pointAt(input: []const u8, index: usize) Error!?u21 {
    const place = (try pos(input, index)) orelse return null;
    return if (place.second) unit(place) else place.scalar;
}

/// String.prototype.at/charAt and string indexing each return one UTF-16
/// code unit, including an isolated half of a former supplementary scalar.
pub fn charAt(input: []const u8, index: usize) Error!?Char {
    const place = (try pos(input, index)) orelse return null;
    return try encode(unit(place));
}

pub fn encode(cp: u21) Error!Char {
    var out: Char = .{};
    out.len = std.unicode.wtf8Encode(cp, &out.bytes) catch return error.InvalidUtf8;
    return out;
}

fn lead(cp: u21) bool {
    return cp >= 0xd800 and cp <= 0xdbff;
}

fn trail(cp: u21) bool {
    return cp >= 0xdc00 and cp <= 0xdfff;
}

fn combine(high: u21, low: u21) u21 {
    return 0x10000 + (high - 0xd800) * 0x400 + (low - 0xdc00);
}

/// Join a trailing high surrogate and a leading low surrogate. Every other
/// part of both operands is already canonical, so only the boundary matters.
pub fn joinedBoundary(left: []const u8, right: []const u8) ?Char {
    if (left.len < 3 or right.len < 3 or left[left.len - 3] != 0xed or right[0] != 0xed) return null;
    const high = std.unicode.wtf8Decode(left[left.len - 3 ..]) catch return null;
    const low = std.unicode.wtf8Decode(right[0..3]) catch return null;
    return if (lead(high) and trail(low)) encode(combine(high, low)) catch unreachable else null;
}

/// Bounded canonical encoding from little endian UTF-16. Splitting an
/// astral character may increase bytes relative to the original boundary.
/// Check capacity before copying each scalar, avoiding std's assert-only API.
pub fn fromUtf16Le(output: []u8, input: []const u16) Error!usize {
    var used: usize = 0;
    var i: usize = 0;
    while (i < input.len) {
        var cp: u21 = std.mem.littleToNative(u16, input[i]);
        i += 1;
        if (lead(cp) and i < input.len) {
            const next = std.mem.littleToNative(u16, input[i]);
            if (trail(next)) {
                cp = combine(cp, next);
                i += 1;
            }
        }
        const value = try encode(cp);
        if (value.len > output.len - used) return error.OutputLimit;
        @memcpy(output[used..][0..value.len], value.slice());
        used += value.len;
    }
    return used;
}

pub fn length(input: []const u8) Error!usize {
    const valid = std.unicode.Wtf8View.init(input) catch return error.InvalidUtf8;
    var it = valid.iterator();
    var units: usize = 0;
    while (it.nextCodepoint()) |scalar| units += if (scalar > 0xffff) @as(usize, 2) else 1;
    return units;
}

test "code units and points disagree intentionally inside astral scalars" {
    const text = "Aé🐝B";
    try std.testing.expectEqual(5, try length(text));
    for ([_]u16{ 'A', 0xe9, 0xd83d, 0xdc1d, 'B' }, 0..) |want, index|
        try std.testing.expectEqual(@as(?u16, want), try unitAt(text, index));
    try std.testing.expectEqual(@as(?u21, 0x1f41d), try pointAt(text, 2));
    try std.testing.expectEqual(@as(?u21, 0xdc1d), try pointAt(text, 3));
    try std.testing.expectEqual(@as(?u21, null), try pointAt(text, 5));
}

test "one-code-unit string output preserves BMP scalars and isolated surrogates" {
    const input = "Aé🐝B";
    try std.testing.expectEqualStrings("é", (try charAt(input, 1)).?.slice());
    try std.testing.expectEqualStrings("B", (try charAt(input, 4)).?.slice());
    try std.testing.expectEqualStrings("\xed\xa0\xbd", (try charAt(input, 2)).?.slice());
    try std.testing.expectEqualStrings("\xed\xb0\x9d", (try charAt(input, 3)).?.slice());
    try std.testing.expectEqual(@as(?Char, null), try charAt(input, 5));
    try std.testing.expectEqual(@as(?Char, null), try charAt(input, std.math.maxInt(usize)));
}

test "malformed storage is not turned into replacement characters" {
    try std.testing.expectError(error.InvalidUtf8, unitAt("a\xed\xa0", 0));
    try std.testing.expectError(error.InvalidUtf8, length("\xc0\x80"));
    try std.testing.expectEqual(@as(?u16, null), try unitAt("", 0));
}

test "canonical join and bounded serialization preserve all units" {
    const high = (try encode(0xd83d));
    const low = (try encode(0xdc1d));
    try std.testing.expectEqualStrings("🐝", joinedBoundary(high.slice(), low.slice()).?.slice());
    try std.testing.expectEqual(null, joinedBoundary(low.slice(), high.slice()));
    const units = [_]u16{ std.mem.nativeToLittle(u16, 0xdc1d), std.mem.nativeToLittle(u16, 0xd83d), std.mem.nativeToLittle(u16, 0xdc1d) };
    var out: [7]u8 = undefined;
    try std.testing.expectEqual(@as(usize, 7), try fromUtf16Le(&out, &units));
    try std.testing.expectEqualStrings("\xed\xb0\x9d🐝", &out);
    try std.testing.expectError(error.OutputLimit, fromUtf16Le(out[0..6], &units));
}
