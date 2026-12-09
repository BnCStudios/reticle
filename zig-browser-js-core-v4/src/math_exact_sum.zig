const std = @import("std");

/// Exact integer accumulation in units of the smallest positive binary64.
/// At most 2098 magnitude bits per input and 32 more for a full Array length.
pub const Sum = struct {
    const Acc = i2144;
    const Mag = u2144;
    finite: Acc = 0,
    negative_zero_only: bool = true,
    has_nan: bool = false,
    pos_inf: bool = false,
    neg_inf: bool = false,

    pub fn add(self: *Sum, n: f64) void {
        const bits: u64 = @bitCast(n);
        const negative = bits >> 63 != 0;
        const exponent: u11 = @truncate(bits >> 52);
        const fraction = bits & ((@as(u64, 1) << 52) - 1);
        if (exponent == 2047) {
            if (fraction != 0) {
                self.has_nan = true;
            } else if (negative) {
                self.neg_inf = true;
            } else {
                self.pos_inf = true;
            }
            return;
        }
        if (exponent == 0 and fraction == 0) {
            if (!negative) self.negative_zero_only = false;
            return;
        }
        self.negative_zero_only = false;
        const significand = if (exponent == 0) fraction else fraction | (@as(u64, 1) << 52);
        const exact = @as(Acc, significand) << @as(u12, exponent -| 1);
        self.finite += if (negative) -exact else exact;
    }

    pub fn finish(self: Sum) f64 {
        if (self.has_nan or (self.neg_inf and self.pos_inf)) return std.math.nan(f64);
        if (self.pos_inf) return std.math.inf(f64);
        if (self.neg_inf) return -std.math.inf(f64);
        if (self.finite == 0) return if (self.negative_zero_only) -0.0 else 0.0;
        const mag: Mag = @abs(self.finite);
        const sign: u64 = if (self.finite < 0) @as(u64, 1) << 63 else 0;
        var high: u12 = 2143 - @as(u12, @intCast(@clz(mag)));
        if (high < 52) return @bitCast(sign | @as(u64, @intCast(mag)));
        const discard: u12 = high - 52;
        var mantissa: u64 = @intCast(mag >> discard);
        if (discard > 0) {
            const halfway = @as(Mag, 1) << (discard - 1);
            const remainder = mag & ((@as(Mag, 1) << discard) - 1);
            if (remainder > halfway or (remainder == halfway and mantissa & 1 != 0)) mantissa += 1;
        }
        if (mantissa == @as(u64, 1) << 53) {
            mantissa >>= 1;
            high += 1;
        }
        if (high >= 2098) return if (sign == 0) std.math.inf(f64) else -std.math.inf(f64);
        return @bitCast(sign | (@as(u64, high - 51) << 52) | (mantissa & ((@as(u64, 1) << 52) - 1)));
    }
};

test "exact sum rounds once after cancellation, including at the overflow frontier" {
    const max = std.math.floatMax(f64);
    var sum: Sum = .{};
    try std.testing.expect(std.math.signbit(sum.finish()));
    sum.add(max);
    sum.add(max);
    sum.add(1);
    sum.add(-max);
    sum.add(-max);
    try std.testing.expectEqual(@as(f64, 1), sum.finish());
    sum = .{};
    sum.add(max);
    sum.add(0x1p970);
    try std.testing.expectEqual(std.math.inf(f64), sum.finish());
    sum.add(-std.math.floatTrueMin(f64));
    try std.testing.expectEqual(max, sum.finish());
}
