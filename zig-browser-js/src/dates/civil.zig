//! Days and dates of the proleptic Gregorian calendar.

const std = @import("std");

pub const Date = struct {
    year: i32,
    /// 1 to 12.
    month: u8,
    /// 1 to 31.
    day: u8,
};

pub fn isLeapYear(year: i64) bool {
    return @mod(year, 4) == 0 and (@mod(year, 100) != 0 or @mod(year, 400) == 0);
}

pub fn daysInMonth(year: i64, month: u8) u8 {
    return switch (month) {
        2 => if (isLeapYear(year)) 29 else 28,
        4, 6, 9, 11 => 30,
        else => 31,
    };
}

/// Days from 1970-01-01 to the first day of a month, which is 1 to 12. The year
/// is at most a few million away from 0.
pub fn daysToMonth(year: i64, month: u8) i64 {
    // Years that begin in March end with the leap day.
    const y = if (month <= 2) year - 1 else year;
    const m: i64 = if (month <= 2) month + 9 else month - 3;
    const era = @divFloor(y, 400);
    const year_of_era = y - era * 400;
    const day_of_year = @divFloor(153 * m + 2, 5);
    const day_of_era = year_of_era * 365 + @divFloor(year_of_era, 4) - @divFloor(year_of_era, 100) + day_of_year;
    return era * 146097 + day_of_era - 719468;
}

pub fn toDays(date: Date) i64 {
    return daysToMonth(date.year, date.month) + date.day - 1;
}

/// The date that is `days` after 1970-01-01. Its year must fit an `i32`.
pub fn fromDays(days: i64) Date {
    const shifted = days + 719468;
    const era = @divFloor(shifted, 146097);
    const day_of_era = shifted - era * 146097;
    const year_of_era = @divFloor(day_of_era - @divFloor(day_of_era, 1460) + @divFloor(day_of_era, 36524) - @divFloor(day_of_era, 146096), 365);
    const day_of_year = day_of_era - (365 * year_of_era + @divFloor(year_of_era, 4) - @divFloor(year_of_era, 100));
    const m = @divFloor(5 * day_of_year + 2, 153);
    const month: u8 = @intCast(if (m < 10) m + 3 else m - 9);
    return .{
        .year = @intCast(era * 400 + year_of_era + @intFromBool(month <= 2)),
        .month = month,
        .day = @intCast(day_of_year - @divFloor(153 * m + 2, 5) + 1),
    };
}

/// 0 is Sunday.
pub fn weekday(days: i64) u8 {
    return @intCast(@mod(days + 4, 7));
}

test "days and dates agree over a whole cycle and at the ends of time" {
    var days = toDays(.{ .year = 1599, .month = 12, .day = 31 });
    var year: i32 = 1600;
    while (year < 2001) : (year += 1) {
        var month: u8 = 1;
        while (month <= 12) : (month += 1) {
            var day: u8 = 1;
            while (day <= daysInMonth(year, month)) : (day += 1) {
                days += 1;
                const date: Date = .{ .year = year, .month = month, .day = day };
                try std.testing.expectEqual(days, toDays(date));
                try std.testing.expectEqual(date, fromDays(days));
            }
        }
    }
    try std.testing.expectEqual(0, toDays(.{ .year = 1970, .month = 1, .day = 1 }));
    try std.testing.expectEqual(4, weekday(0));
    try std.testing.expectEqual(3, weekday(-1));
    try std.testing.expectEqual(Date{ .year = 275760, .month = 9, .day = 13 }, fromDays(100_000_000));
    try std.testing.expectEqual(Date{ .year = -271821, .month = 4, .day = 20 }, fromDays(-100_000_000));
}
