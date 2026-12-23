//! Pure BigInt builtin identities and boundary conversions. The VM owns
//! ToPrimitive calls, JS errors, script authorization and all limb handles.
const std = @import("std");

pub const Op = enum {
    ctor,
    asUintN,
    asIntN,
    toString,
    toLocaleString,
    valueOf,

    pub fn name(op: Op) []const u8 {
        return if (op == .ctor) "BigInt" else @tagName(op);
    }

    pub fn arity(op: Op) f64 {
        return switch (op) {
            .asUintN, .asIntN => 2,
            .ctor => 1,
            .toString, .toLocaleString, .valueOf => 0,
        };
    }
};

pub fn index(number: f64) ?u64 {
    // ToIntegerOrInfinity canonicalizes NaN and negative zero to zero.
    const width = if (std.math.isNan(number)) 0 else @trunc(number);
    if (!std.math.isFinite(width) or width < 0 or width > 9007199254740991)
        return null;
    return @intFromFloat(width);
}

pub fn radix(number: f64) ?u8 {
    // A missing/undefined radix is handled by the caller, not by ToNumber.
    const value = if (std.math.isNan(number)) 0 else @trunc(number);
    if (!(value >= 2 and value <= 36)) return null;
    return @intFromFloat(value);
}

test "BigInt width and radix conversions respect finite truncation and exact maxima" {
    try std.testing.expectEqual(@as(?u64, 0), index(-0.9));
    try std.testing.expectEqual(@as(?u64, 0), index(std.math.nan(f64)));
    try std.testing.expectEqual(@as(?u64, 9007199254740991), index(9007199254740991));
    try std.testing.expect(index(-1) == null and index(9007199254740992) == null);
    try std.testing.expect(index(std.math.inf(f64)) == null);
    try std.testing.expectEqual(@as(?u8, 2), radix(2.9));
    try std.testing.expectEqual(@as(?u8, 36), radix(36.8));
    try std.testing.expect(radix(1.9) == null and radix(37) == null and radix(std.math.nan(f64)) == null);
}
