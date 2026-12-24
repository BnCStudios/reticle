//! The units of Temporal, and rounding to multiples of them.

const std = @import("std");

/// From the largest to the smallest.
pub const Unit = enum {
    year,
    month,
    week,
    day,
    hour,
    minute,
    second,
    millisecond,
    microsecond,
    nanosecond,

    pub fn isCalendar(self: Unit) bool {
        return @backingInt(self) < @backingInt(Unit.day);
    }

    pub fn isDate(self: Unit) bool {
        return @backingInt(self) <= @backingInt(Unit.day);
    }

    pub fn larger(self: Unit, other: Unit) Unit {
        return if (@backingInt(self) < @backingInt(other)) self else other;
    }

    /// Nanoseconds in a day, which always has 24 hours here, or in a smaller unit.
    pub fn nanoseconds(self: Unit) i64 {
        return switch (self) {
            .year, .month, .week => unreachable,
            .day => 86_400_000_000_000,
            .hour => 3_600_000_000_000,
            .minute => 60_000_000_000,
            .second => 1_000_000_000,
            .millisecond => 1_000_000,
            .microsecond => 1_000,
            .nanosecond => 1,
        };
    }

    /// How many make up the next larger unit; null for dates.
    pub fn perLarger(self: Unit) ?i64 {
        return switch (self) {
            .year, .month, .week, .day => null,
            .hour => 24,
            .minute, .second => 60,
            .millisecond, .microsecond, .nanosecond => 1000,
        };
    }
};

pub const RoundingMode = enum {
    ceil,
    floor,
    expand,
    trunc,
    halfCeil,
    halfFloor,
    halfExpand,
    halfTrunc,
    halfEven,

    /// The mode that gives the negated result for a negated number.
    pub fn negated(self: RoundingMode) RoundingMode {
        return switch (self) {
            .ceil => .floor,
            .floor => .ceil,
            .halfCeil => .halfFloor,
            .halfFloor => .halfCeil,
            else => self,
        };
    }
};

/// Round `x` to a multiple of `increment`, which is positive.
pub fn round(x: i128, increment: i128, mode: RoundingMode) i128 {
    const quotient = @divTrunc(x, increment);
    const rest = @rem(x, increment);
    if (rest == 0) return x;
    const is_negative = x < 0;
    const away = switch (mode) {
        .ceil => !is_negative,
        .floor => is_negative,
        .expand => true,
        .trunc => false,
        else => switch (std.math.order(2 * @abs(rest), @abs(increment))) {
            .gt => true,
            .lt => false,
            .eq => switch (mode) {
                .halfCeil => !is_negative,
                .halfFloor => is_negative,
                .halfExpand => true,
                .halfTrunc => false,
                else => @rem(quotient, 2) != 0,
            },
        },
    };
    const step: i128 = if (!away) 0 else if (is_negative) -1 else 1;
    return (quotient + step) * increment;
}

/// Round a point in time: "away from zero" means later, also before 1970.
pub fn roundAsIfPositive(x: i128, increment: i128, mode: RoundingMode) i128 {
    const below = @divFloor(x, increment) * increment;
    // An even multiple keeps `halfEven` what it is.
    const pair = 2 * increment;
    const base = @divFloor(below, pair) * pair;
    return base + round(x - base, increment, mode);
}

/// `x / divisor`, rounded once to the nearest float. `divisor` is positive.
/// `x` has less than 96 bits.
pub fn ratio(x: i128, divisor: i64) f64 {
    // Leaves far more bits than a float has, whatever the divisor.
    const shift = 160;
    const scaled = @as(u256, @abs(x)) << shift;
    const wide: u256 = @intCast(divisor);
    var bits = scaled / wide;
    const inexact = scaled % wide != 0;
    // 64 bits, of which the last one also stands for all that are cut off.
    const width = 256 - @as(u32, @clz(bits));
    const extra: u8 = @intCast(width -| 64);
    const lost = inexact or bits & ((@as(u256, 1) << extra) - 1) != 0;
    bits >>= extra;
    const top = @as(u64, @intCast(bits)) | @intFromBool(lost);
    const result = std.math.ldexp(@as(f64, @floatFromInt(top)), @as(i32, extra) - shift);
    return if (x < 0) -result else result;
}

test "rounding modes" {
    const Case = struct { RoundingMode, [6]i128 };
    const inputs = [_]i128{ -25, -15, -11, 11, 15, 25 };
    for ([_]Case{
        .{ .ceil, .{ -20, -10, -10, 20, 20, 30 } },
        .{ .floor, .{ -30, -20, -20, 10, 10, 20 } },
        .{ .expand, .{ -30, -20, -20, 20, 20, 30 } },
        .{ .trunc, .{ -20, -10, -10, 10, 10, 20 } },
        .{ .halfCeil, .{ -20, -10, -10, 10, 20, 30 } },
        .{ .halfFloor, .{ -30, -20, -10, 10, 10, 20 } },
        .{ .halfExpand, .{ -30, -20, -10, 10, 20, 30 } },
        .{ .halfTrunc, .{ -20, -10, -10, 10, 10, 20 } },
        .{ .halfEven, .{ -20, -20, -10, 10, 20, 20 } },
    }) |case| {
        for (inputs, case[1]) |input, expected| {
            try std.testing.expectEqual(expected, round(input, 10, case[0]));
            try std.testing.expectEqual(-expected, round(-input, 10, case[0].negated()));
        }
    }
    try std.testing.expectEqual(-10, roundAsIfPositive(-11, 10, .trunc) + 10);
    try std.testing.expectEqual(-10, roundAsIfPositive(-11, 10, .expand));
    try std.testing.expectEqual(-10, roundAsIfPositive(-15, 10, .halfExpand));
    try std.testing.expectEqual(-20, roundAsIfPositive(-15, 10, .halfTrunc));
    try std.testing.expectEqual(-20, roundAsIfPositive(-15, 10, .halfEven));
    try std.testing.expectEqual(-20, roundAsIfPositive(-25, 10, .halfEven));
}

test "a ratio is rounded once" {
    try std.testing.expectEqual(1.0 / 3.0, ratio(1, 3));
    try std.testing.expectEqual(-2.5, ratio(-5, 2));
    try std.testing.expectEqual(0, ratio(0, 7));
    try std.testing.expectEqual(1.0 / 86_400_000_000_000.0, ratio(1, 86_400_000_000_000));
    try std.testing.expectEqual(9007199254740992, ratio(9007199254740993, 1));
    // Just above half of the last place.
    try std.testing.expectEqual(9007199254740994, ratio(9007199254740993 * 1_000_000_000 + 1, 1_000_000_000));
}
