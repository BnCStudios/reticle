//! Bounded ECMAScript Uint8Array hexadecimal codec.
//! Takes borrowed input and caller-owned output only: no heap, allocator,
//! observable conversions, or transaction ownership belongs in this module.
const std = @import("std");
const string_units = @import("string_units.zig");

pub const DecodeStatus = enum { done, invalid_wtf8, odd_length, invalid_digit, work_limit };
pub const DecodeResult = struct {
    status: DecodeStatus,
    read: usize = 0,
    written: usize = 0,
    steps: usize = 0,
};

fn digit(c: u8) ?u8 {
    return switch (c) {
        '0'...'9' => c - '0',
        'a'...'f' => c - 'a' + 10,
        'A'...'F' => c - 'A' + 10,
        else => null,
    };
}

/// Input is a canonical internal JS string (WTF-8). Parity uses UTF-16
/// code units, not encoded byte count. A failed pair never writes output;
/// prior complete pairs remain available to the caller even on refusal.
/// Once output is full, no later pairs are inspected.
/// A successfully decoded hex prefix consists only of ASCII, so its
/// byte cursor also measures its successfully consumed UTF-16 code units.
pub fn decodePrefix(input: []const u8, output: []u8, max_steps: usize) DecodeResult {
    const units = string_units.length(input) catch return .{ .status = .invalid_wtf8 };
    if (units % 2 != 0) return .{ .status = .odd_length };

    var result = DecodeResult{ .status = .done };
    const count = @min(units / 2, output.len);
    while (result.written < count) {
        if (result.steps == max_steps) {
            result.status = .work_limit;
            return result;
        }
        result.steps += 1;
        // WTF-8 always has at least as many bytes as UTF-16 code units.
        // Each earlier pair was ASCII, and therefore exactly two bytes.
        const hi = digit(input[result.read]);
        const lo = digit(input[result.read + 1]);
        if (hi == null or lo == null) {
            result.status = .invalid_digit;
            return result;
        }
        output[result.written] = hi.? << 4 | lo.?;
        result.written += 1;
        result.read += 2;
    }
    return result;
}

pub const EncodeStatus = enum { done, output_limit, work_limit };
pub const EncodeResult = struct {
    status: EncodeStatus,
    written: usize = 0,
    steps: usize = 0,
};

/// Emits lowercase ASCII. Rejects insufficient output capacity before
/// writing or charging. On work exhaustion, complete emitted pairs remain
/// in scratch but are not a successful result.
pub fn encodeLower(input: []const u8, output: []u8, max_steps: usize) EncodeResult {
    if (input.len > output.len / 2) return .{ .status = .output_limit };
    const digits = "0123456789abcdef";
    var result = EncodeResult{ .status = .done };
    for (input) |byte| {
        if (result.steps == max_steps) {
            result.status = .work_limit;
            return result;
        }
        result.steps += 1;
        output[result.written] = digits[byte >> 4];
        output[result.written + 1] = digits[byte & 0xf];
        result.written += 2;
    }
    return result;
}

test "hex prefixes preserve capacity boundaries and complete bytes" {
    var bytes: [5]u8 = @splat(0xff);
    try std.testing.expectEqual(DecodeResult{ .status = .done, .read = 8, .written = 4, .steps = 4 }, decodePrefix("00A1bcDf", &bytes, 4));
    try std.testing.expectEqualSlices(u8, &.{ 0, 0xa1, 0xbc, 0xdf, 0xff }, &bytes);

    bytes = @splat(0xff);
    try std.testing.expectEqual(DecodeResult{ .status = .done, .read = 2, .written = 1, .steps = 1 }, decodePrefix("23??", bytes[1..2], 1));
    try std.testing.expectEqualSlices(u8, &.{ 0xff, 0x23, 0xff, 0xff, 0xff }, &bytes);
    try std.testing.expectEqual(DecodeResult{ .status = .done }, decodePrefix("??", bytes[1..1], 0));

    try std.testing.expectEqual(DecodeResult{ .status = .invalid_digit, .read = 2, .written = 1, .steps = 2 }, decodePrefix("1F4?55", &bytes, 2));
    try std.testing.expectEqualSlices(u8, &.{ 0x1f, 0x23, 0xff, 0xff, 0xff }, &bytes);
    try std.testing.expectEqual(DecodeResult{ .status = .work_limit, .read = 2, .written = 1, .steps = 1 }, decodePrefix("ea??", &bytes, 1));
    try std.testing.expectEqualSlices(u8, &.{ 0xea, 0x23, 0xff, 0xff, 0xff }, &bytes);
}

test "decode parity is based on UTF-16 and precedes writes and fuel" {
    var bytes: [3]u8 = @splat(0xff);
    try std.testing.expectEqual(DecodeResult{ .status = .odd_length }, decodePrefix("FFé", &bytes, 0));
    try std.testing.expectEqual(DecodeResult{ .status = .odd_length }, decodePrefix("a", bytes[0..0], 0));
    try std.testing.expectEqual(DecodeResult{ .status = .odd_length }, decodePrefix("FF\xed\xa0\x80", &bytes, 5));
    try std.testing.expectEqual(DecodeResult{ .status = .invalid_wtf8 }, decodePrefix("\xff", &bytes, 5));
    try std.testing.expectEqualSlices(u8, &.{ 0xff, 0xff, 0xff }, &bytes);

    try std.testing.expectEqual(DecodeResult{ .status = .invalid_digit, .read = 2, .written = 1, .steps = 2 }, decodePrefix("FF🐝", &bytes, 2));
    try std.testing.expectEqual(DecodeResult{ .status = .done, .read = 2, .written = 1, .steps = 1 }, decodePrefix("21🐝", bytes[0..1], 1));
    try std.testing.expectEqualSlices(u8, &.{ 0x21, 0xff, 0xff }, &bytes);
}

test "encode lowercase exact spans and checks output capacity before mutation" {
    var ascii: [8]u8 = @splat('!');
    try std.testing.expectEqual(EncodeResult{ .status = .done, .written = 6, .steps = 3 }, encodeLower(&.{ 0, 0xab, 0xf1 }, ascii[1..7], 3));
    try std.testing.expectEqualStrings("!00abf1!", &ascii);
    try std.testing.expectEqual(EncodeResult{ .status = .output_limit }, encodeLower(&.{ 0xff, 0xff }, ascii[1..4], 0));
    try std.testing.expectEqualStrings("!00abf1!", &ascii);
    try std.testing.expectEqual(EncodeResult{ .status = .work_limit, .written = 2, .steps = 1 }, encodeLower(&.{ 0xff, 0xff }, ascii[1..5], 1));
    try std.testing.expectEqualStrings("!ffabf1!", &ascii);
    try std.testing.expectEqual(EncodeResult{ .status = .done }, encodeLower(&.{}, ascii[0..0], 0));
}
