//! Clock-free ECMAScript Date arithmetic, UTC only.
//! ECMA-262 (2026) §21.4.1 and the pinned Chromium Date reference.
const std = @import("std");

pub const max_epoch_ms: i64 = 8_640_000_000_000_000;
pub const ms_per_day: i64 = 86_400_000;
const ms_per_hour = 3_600_000;
const ms_per_minute = 60_000;
const ms_per_second = 1000;

pub const Time = union(enum) {
    invalid,
    epoch_ms: i64,

    pub fn clip(raw_time: f64) Time {
        if (!std.math.isFinite(raw_time) or @abs(raw_time) > @as(f64, @floatFromInt(max_epoch_ms))) return .invalid;
        // Converting through an integer both truncates and canonicalizes -0.
        return .{ .epoch_ms = @intFromFloat(@trunc(raw_time)) };
    }

    pub fn number(self: Time) f64 {
        return switch (self) {
            .invalid => std.math.nan(f64),
            .epoch_ms => |ms| @floatFromInt(ms),
        };
    }
};

pub const Field = enum { year, month, date, hours, minutes, seconds, milliseconds };
pub const Operation = enum {
    Date,
    UTC,
    getTime,
    valueOf,
    getUTCDate,
    getUTCDay,
    getUTCFullYear,
    getUTCHours,
    getUTCMilliseconds,
    getUTCMinutes,
    getUTCMonth,
    getUTCSeconds,
    setTime,
    setUTCDate,
    setUTCFullYear,
    setUTCHours,
    setUTCMilliseconds,
    setUTCMinutes,
    setUTCMonth,
    setUTCSeconds,
    toISOString,
    toString,
    toPrimitive,
    parse,

    pub fn length(op: Operation) f64 {
        if (op == .Date or op == .UTC) return 7;
        if (op == .setTime or op == .toPrimitive or op == .parse) return 1;
        return if (op.setterFields()) |fields| @floatFromInt(fields.len) else 0;
    }

    pub fn setterFields(op: Operation) ?[]const Field {
        return switch (op) {
            .setUTCDate => &.{.date},
            .setUTCFullYear => &.{ .year, .month, .date },
            .setUTCHours => &.{ .hours, .minutes, .seconds, .milliseconds },
            .setUTCMilliseconds => &.{.milliseconds},
            .setUTCMinutes => &.{ .minutes, .seconds, .milliseconds },
            .setUTCMonth => &.{ .month, .date },
            .setUTCSeconds => &.{ .seconds, .milliseconds },
            else => null,
        };
    }
};

pub const Inputs = struct {
    // Month values are zero-based; date values are one-based.
    year: f64 = std.math.nan(f64),
    month: f64 = 0,
    date: f64 = 1,
    hours: f64 = 0,
    minutes: f64 = 0,
    seconds: f64 = 0,
    milliseconds: f64 = 0,

    pub fn set(self: *Inputs, field: Field, value: f64) void {
        switch (field) {
            inline else => |name| @field(self, @tagName(name)) = value,
        }
    }
};

pub const Fields = struct {
    year: i64,
    month: u8,
    date: u8,
    weekday: u8,
    hours: u8,
    minutes: u8,
    seconds: u8,
    milliseconds: u16,

    pub fn input(self: Fields) Inputs {
        return .{
            .year = @floatFromInt(self.year),
            .month = @floatFromInt(self.month),
            .date = @floatFromInt(self.date),
            .hours = @floatFromInt(self.hours),
            .minutes = @floatFromInt(self.minutes),
            .seconds = @floatFromInt(self.seconds),
            .milliseconds = @floatFromInt(self.milliseconds),
        };
    }
};

fn startOfMonth(year: i64, month_1: i64) i64 {
    const shifted_year = year - @as(i64, @intFromBool(month_1 <= 2));
    const era = @divFloor(shifted_year, 400);
    const within = shifted_year - era * 400;
    const march = month_1 + @as(i64, if (month_1 > 2) -3 else 9);
    const day_of_year = @divTrunc(153 * march + 2, 5);
    const day_of_era = within * 365 + @divTrunc(within, 4) - @divTrunc(within, 100) + day_of_year;
    // The civil-cycle origin is adjusted to the ECMAScript epoch.
    return era * 146_097 + day_of_era - 719_468;
}

pub fn split(ms: i64) Fields {
    const day = @divFloor(ms, ms_per_day);
    const within = @mod(ms, ms_per_day);
    const shifted_days = day + 719_468;
    const era = @divFloor(shifted_days, 146_097);
    const day_of_era = shifted_days - era * 146_097;
    const year_of_era = @divTrunc(day_of_era - @divTrunc(day_of_era, 1460) +
        @divTrunc(day_of_era, 36_524) - @divTrunc(day_of_era, 146_096), 365);
    const day_of_year = day_of_era - (365 * year_of_era + @divTrunc(year_of_era, 4) - @divTrunc(year_of_era, 100));
    const march_month = @divTrunc(5 * day_of_year + 2, 153);
    const month_1 = march_month + @as(i64, if (march_month < 10) 3 else -9);
    const year = year_of_era + era * 400 + @as(i64, @intFromBool(month_1 <= 2));
    return .{
        .year = year,
        .month = @intCast(month_1 - 1),
        .date = @intCast(day_of_year - @divTrunc(153 * march_month + 2, 5) + 1),
        .weekday = @intCast(@mod(day + 4, 7)),
        .hours = @intCast(@divTrunc(within, ms_per_hour)),
        .minutes = @intCast(@mod(@divTrunc(within, ms_per_minute), 60)),
        .seconds = @intCast(@mod(@divTrunc(within, ms_per_second), 60)),
        .milliseconds = @intCast(@mod(within, ms_per_second)),
    };
}

pub fn utc(inputs: Inputs, legacy_year_mapping: bool) Time {
    return Time.clip(unclipped(inputs, legacy_year_mapping));
}

pub fn utcWithOffset(inputs: Inputs, offset_minutes: i32) Time {
    @setFloatMode(.strict);
    const delta: f64 = @floatFromInt(@as(i64, offset_minutes) * ms_per_minute);
    // Clip the instant, never the wall-clock components. At a large offset,
    // a nominal wall time outside the fence can still be a valid instant.
    return Time.clip(unclipped(inputs, false) - delta);
}

fn unclipped(inputs: Inputs, legacy_year_mapping: bool) f64 {
    @setFloatMode(.strict);
    var year = inputs.year;
    if (legacy_year_mapping and std.math.isFinite(year)) {
        year = @trunc(year);
        if (year >= 0 and year <= 99) year += 1900;
    }
    // These MakeDay input fences are observable in the pinned Chromium
    // runtime even when another operand would bring the final sum in range.
    if (!std.math.isFinite(year) or @abs(year) > 1_000_000 or
        !std.math.isFinite(inputs.month) or @abs(inputs.month) > 10_000_000 or
        !std.math.isFinite(inputs.date) or !std.math.isFinite(inputs.hours) or
        !std.math.isFinite(inputs.minutes) or !std.math.isFinite(inputs.seconds) or
        !std.math.isFinite(inputs.milliseconds)) return std.math.nan(f64);
    const m: i64 = @intFromFloat(@trunc(inputs.month));
    const y = @as(i64, @intFromFloat(@trunc(year))) + @divFloor(m, 12);
    const month_start: f64 = @floatFromInt(startOfMonth(y, @mod(m, 12) + 1));
    // Preserve the specified floating-point evaluation order. Large
    // components can legitimately cancel before final TimeClip.
    const day = month_start + @trunc(inputs.date) - 1;
    const hours = @trunc(inputs.hours) * ms_per_hour;
    const minutes = @trunc(inputs.minutes) * ms_per_minute;
    const seconds = @trunc(inputs.seconds) * ms_per_second;
    const time = ((hours + minutes) + seconds) + @trunc(inputs.milliseconds);
    return day * ms_per_day + time;
}

fn digits(result: []u8, value: u64) void {
    var n = value;
    var i = result.len;
    while (i > 0) {
        i -= 1;
        result[i] = '0' + @as(u8, @intCast(n % 10));
        n /= 10;
    }
    std.debug.assert(n == 0);
}

pub fn iso(time: Time, out: *[27]u8) ?[]const u8 {
    const ms = switch (time) {
        .invalid => return null,
        .epoch_ms => |n| n,
    };
    if (ms < -max_epoch_ms or ms > max_epoch_ms) return null;
    const fields = split(ms);
    const expanded = fields.year < 0 or fields.year > 9999;
    const year_len: usize = if (expanded) 7 else 4;
    if (expanded) {
        out[0] = if (fields.year < 0) '-' else '+';
        digits(out[1..7], @abs(fields.year));
    } else digits(out[0..4], @intCast(fields.year));
    const text = out[year_len..][0..20];
    @memcpy(text, "-00-00T00:00:00.000Z");
    digits(text[1..3], fields.month + 1);
    digits(text[4..6], fields.date);
    digits(text[7..9], fields.hours);
    digits(text[10..12], fields.minutes);
    digits(text[13..15], fields.seconds);
    digits(text[16..19], fields.milliseconds);
    return out[0 .. year_len + text.len];
}

test "TimeClip, UTC rounding, Gregorian extremes and IEEE operation order" {
    var out: [27]u8 = undefined;
    try std.testing.expectEqual(@as(i64, 0), Time.clip(-0.999).epoch_ms);
    try std.testing.expectEqualStrings("-271821-04-20T00:00:00.000Z", iso(.{ .epoch_ms = -max_epoch_ms }, &out).?);
    try std.testing.expectEqualStrings("+275760-09-13T00:00:00.000Z", iso(.{ .epoch_ms = max_epoch_ms }, &out).?);
    try std.testing.expectEqualStrings("1969-12-31T23:59:59.999Z", iso(.{ .epoch_ms = -1 }, &out).?);
    try std.testing.expectEqual(@as(u8, 3), split(-1).weekday);
    try std.testing.expectEqualStrings("1900-03-01T00:00:00.000Z", iso(utc(.{ .year = 1900, .month = 1, .date = 29 }, true), &out).?);
    try std.testing.expectEqualStrings("2000-02-29T00:00:00.000Z", iso(utc(.{ .year = 2000, .month = 1, .date = 29 }, true), &out).?);
    try std.testing.expectEqual(@as(i64, 29312), utc(.{
        .year = 1970,
        .hours = 80_063_993_375,
        .minutes = 29,
        .seconds = 1,
        .milliseconds = -288_230_376_151_711_740.0,
    }, true).epoch_ms);
    try std.testing.expectEqual(@as(i64, 34_447_360), utc(.{
        .year = 1970,
        .date = 213_503_982_336,
        .milliseconds = -18_446_744_073_709_552_000.0,
    }, true).epoch_ms);
}
