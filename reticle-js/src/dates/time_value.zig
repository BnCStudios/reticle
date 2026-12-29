//! Time values of ECMA-262: milliseconds since 1970 as a float, NaN when invalid.

const std = @import("std");
const civil = @import("civil.zig");

const nan = std.math.nan(f64);

pub const ms_per_second = 1000;
pub const ms_per_minute = 60 * ms_per_second;
pub const ms_per_hour = 60 * ms_per_minute;
pub const ms_per_day = 24 * ms_per_hour;
/// The largest time value.
pub const max = 8.64e15;

/// The local time zone, which the embedder chooses.
pub const Zone = struct {
    /// Minutes to add to UTC, less than a day.
    offset_minutes: i16 = 0,
    name: []const u8 = "Coordinated Universal Time",

    fn offset(self: Zone) f64 {
        return @as(f64, @floatFromInt(self.offset_minutes)) * ms_per_minute;
    }

    pub fn toLocal(self: Zone, utc: f64) f64 {
        return utc + self.offset();
    }

    pub fn toUtc(self: Zone, local: f64) f64 {
        return local - self.offset();
    }
};

pub const Part = enum { year, month, day, hour, minute, second, ms };

/// The parts of a time value, as numbers that script can replace. The month
/// counts from 0.
pub const Parts = std.EnumArray(Part, f64);

pub const Fields = struct {
    date: civil.Date,
    weekday: u8,
    hour: u8,
    minute: u8,
    second: u8,
    ms: u16,

    pub fn parts(self: Fields) Parts {
        return .init(.{
            .year = @floatFromInt(self.date.year),
            .month = @floatFromInt(self.date.month - 1),
            .day = @floatFromInt(self.date.day),
            .hour = @floatFromInt(self.hour),
            .minute = @floatFromInt(self.minute),
            .second = @floatFromInt(self.second),
            .ms = @floatFromInt(self.ms),
        });
    }
};

/// Take a valid time value, or the local time of one, apart.
pub fn fields(time: f64) Fields {
    const t: i64 = @intFromFloat(time);
    const days = @divFloor(t, ms_per_day);
    const rest: u32 = @intCast(t - days * ms_per_day);
    return .{
        .date = civil.fromDays(days),
        .weekday = civil.weekday(days),
        .hour = @intCast(rest / ms_per_hour),
        .minute = @intCast(rest / ms_per_minute % 60),
        .second = @intCast(rest / ms_per_second % 60),
        .ms = @intCast(rest % ms_per_second),
    };
}

/// `MakeDate(MakeDay(...), MakeTime(...))`
pub fn combine(parts: Parts) f64 {
    var whole = parts;
    for (&whole.values) |*part| {
        if (!std.math.isFinite(part.*)) return nan;
        part.* = @trunc(part.*);
    }
    // Further away than any day count that is still a valid time could bring back.
    if (@abs(whole.get(.year)) > 1e6 or @abs(whole.get(.month)) > 1e7) return nan;
    const months: i64 = @as(i64, @intFromFloat(whole.get(.year))) * 12 + @as(i64, @intFromFloat(whole.get(.month)));
    const first = civil.daysToMonth(@divFloor(months, 12), @intCast(@mod(months, 12) + 1));
    const day = @as(f64, @floatFromInt(first)) + whole.get(.day) - 1;
    const time = whole.get(.hour) * ms_per_hour + whole.get(.minute) * ms_per_minute +
        whole.get(.second) * ms_per_second + whole.get(.ms);
    const result = day * ms_per_day + time;
    return if (std.math.isFinite(result)) result else nan;
}

/// `TimeClip`
pub fn clip(time: f64) f64 {
    if (!(@abs(time) <= max)) return nan;
    // The sum turns -0 into 0.
    return @trunc(time) + 0;
}

/// `MakeFullYear`: years 0 to 99 belong to the twentieth century.
pub fn fullYear(year: f64) f64 {
    const whole = @trunc(year);
    return if (whole >= 0 and whole <= 99) 1900 + whole else whole;
}

test "parts survive a round trip" {
    for ([_]f64{ 0, -1, 951782400000, 951868799999, max, -max, -62198755200000 }) |time| {
        try std.testing.expectEqual(time, combine(fields(time).parts()));
    }
    var parts = fields(0).parts();
    parts.set(.month, -1);
    try std.testing.expectEqual(-31.0 * ms_per_day, combine(parts));
    parts.set(.year, 1e300);
    try std.testing.expect(std.math.isNan(combine(parts)));
}
