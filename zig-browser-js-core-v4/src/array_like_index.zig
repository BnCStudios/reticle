//! ECMAScript Array-like positions and lengths, not Array exotic length.
//! Coercions are owned by the caller and performed in algorithm order.
const std = @import("std");

pub const max_length: u64 = (1 << 53) - 1;
pub const max_array_length: u32 = std.math.maxInt(u32);

pub fn length(integer: f64) u64 {
    return @intFromFloat(@min(@max(0, integer), @as(f64, @floatFromInt(max_length))));
}

pub fn grow(original: u64, extra: u64) ?u64 {
    // Callers pass a ToLength value, already in the safe-integer domain.
    if (extra > max_length - original) return null;
    return original + extra;
}

/// Relative index clamped to the inclusive range [0, length]. Infinities
/// survive ToIntegerOrInfinity and are intentionally saturated here.
pub fn clamp(integer: f64, size: u64) u64 {
    const end: f64 = @floatFromInt(size);
    return @intFromFloat(if (integer < 0) @max(end + integer, 0) else @min(integer, end));
}

pub fn at(integer: f64, size: u64) ?u64 {
    const end: f64 = @floatFromInt(size);
    const actual = if (integer < 0) end + integer else integer;
    if (actual < 0 or actual >= end) return null;
    return @intFromFloat(actual);
}

pub fn firstSearch(integer: f64, size: u64, backward: bool) ?u64 {
    if (size == 0) return null;
    const end: f64 = @floatFromInt(size);
    const initial = if (integer < 0) end + integer else integer;
    if ((backward and initial < 0) or (!backward and initial >= end)) return null;
    return @intFromFloat(@min(@max(initial, 0), end - 1));
}

/// 2^32−1 is a named property even on an Array. The decimal spelling of
/// that key and wider keys must be shared across reads, writes and deletes.
pub fn exoticIndex(position: u64) ?u32 {
    return if (position < max_array_length) @intCast(position) else null;
}

test "safe-integer position domain remains separate from Array exotic indices" {
    try std.testing.expectEqual(max_length, length(std.math.inf(f64)));
    try std.testing.expectEqual(@as(u64, 0), length(-0.0));
    try std.testing.expectEqual(@as(u64, 0), length(-std.math.inf(f64)));
    try std.testing.expectEqual(@as(?u64, max_length), grow(max_length - 1, 1));
    try std.testing.expectEqual(@as(?u64, null), grow(max_length, 1));
    try std.testing.expectEqual(@as(?u32, max_array_length - 1), exoticIndex(max_array_length - 1));
    try std.testing.expectEqual(@as(?u32, null), exoticIndex(max_array_length));
    try std.testing.expectEqual(@as(?u64, max_length - 1), at(-1, max_length));
    try std.testing.expectEqual(@as(?u64, null), at(std.math.inf(f64), max_length));
    try std.testing.expectEqual(@as(u64, max_length - 1), clamp(-1, max_length));
    try std.testing.expectEqual(@as(?u64, max_length - 1), firstSearch(std.math.inf(f64), max_length, true));
    try std.testing.expectEqual(@as(?u64, null), firstSearch(std.math.inf(f64), max_length, false));
}
