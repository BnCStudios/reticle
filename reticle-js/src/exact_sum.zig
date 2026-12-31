//! A sum of numbers without rounding errors, for `Math.sumPrecise`.

const std = @import("std");

/// The exponent of the smallest number, and so that of the lowest bit here.
const lowest = -1074;
/// Bits for every finite number, and for 2^53 of the largest.
const limb_count = (1024 - lowest + 53 + 63) / 64 + 1;

/// In two's complement, the lowest limb first.
pub const ExactSum = struct {
    limbs: [limb_count]u64 = @splat(0),

    /// `n` must be finite.
    pub fn add(self: *ExactSum, n: f64) void {
        const bits: u64 = @bitCast(n);
        const exponent: usize = @intCast(bits >> 52 & 0x7ff);
        const fraction = bits & ((1 << 52) - 1);
        const mantissa = if (exponent == 0) fraction else fraction | 1 << 52;
        const shift = exponent -| 1;
        const wide = @as(u128, mantissa) << @intCast(shift % 64);
        const parts = [2]u64{ @truncate(wide), @truncate(wide >> 64) };
        const is_negative = std.math.signbit(n);
        var carry: u1 = 0;
        for (self.limbs[shift / 64 ..], 0..) |*limb, i| {
            if (i >= parts.len and carry == 0) break;
            const part = if (i < parts.len) parts[i] else 0;
            const first = if (is_negative) @subWithOverflow(limb.*, part) else @addWithOverflow(limb.*, part);
            const second = if (is_negative) @subWithOverflow(first[0], carry) else @addWithOverflow(first[0], carry);
            limb.* = second[0];
            carry = first[1] | second[1];
        }
    }

    /// The nearest number; of two that are as near, the even one.
    pub fn round(self: *const ExactSum) f64 {
        var limbs = self.limbs;
        const is_negative = limbs[limb_count - 1] >> 63 == 1;
        if (is_negative) {
            var carry: u1 = 1;
            for (&limbs) |*limb| limb.*, carry = @addWithOverflow(~limb.*, carry);
        }
        var top: usize = limb_count;
        while (top > 0 and limbs[top - 1] == 0) top -= 1;
        if (top == 0) return 0;
        const length = top * 64 - @clz(limbs[top - 1]);
        var mantissa: u64 = limbs[0];
        var dropped: usize = 0;
        if (length > 53) {
            dropped = length - 53;
            const low = limbs[dropped / 64];
            const high = if (dropped / 64 + 1 < limb_count) limbs[dropped / 64 + 1] else 0;
            mantissa = @truncate((@as(u128, high) << 64 | low) >> @intCast(dropped % 64));
            mantissa &= (1 << 53) - 1;
            const half = dropped - 1;
            const half_bit = @as(u64, 1) << @intCast(half % 64);
            const is_half = limbs[half / 64] & half_bit != 0;
            const has_more = limbs[half / 64] & (half_bit - 1) != 0 or !std.mem.allEqual(u64, limbs[0 .. half / 64], 0);
            if (is_half and (has_more or mantissa & 1 == 1)) mantissa += 1;
        }
        const size = std.math.ldexp(@as(f64, @floatFromInt(mantissa)), @as(i32, @intCast(dropped)) + lowest);
        return if (is_negative) -size else size;
    }
};

fn expectSum(expected: f64, numbers: []const f64) !void {
    var sum: ExactSum = .{};
    for (numbers) |n| sum.add(n);
    try std.testing.expectEqual(expected, sum.round());
}

test "sums are exact until they are rounded once" {
    try expectSum(0, &.{});
    try expectSum(0.30000000000000004, &.{ 0.1, 0.2 });
    try expectSum(1, &.{ 1e308, 1, -1e308 });
    try expectSum(std.math.floatMax(f64), &.{ std.math.floatMax(f64), std.math.floatMax(f64), -std.math.floatMax(f64) });
    try expectSum(std.math.inf(f64), &.{ std.math.floatMax(f64), std.math.floatMax(f64) });
    try expectSum(-3 * std.math.floatTrueMin(f64), &.{ -std.math.floatTrueMin(f64), -2 * std.math.floatTrueMin(f64) });
    // Halfway, rounded to even, and with a little more.
    try expectSum(9007199254740992, &.{ 9007199254740992, 1 });
    try expectSum(9007199254740994, &.{ 9007199254740992, 1, 1e-300 });
    try expectSum(-9007199254740994, &.{ -1e-300, -1, -9007199254740992 });
    try expectSum(1e-16, &.{ 1, 1e-16, -1 });
}
