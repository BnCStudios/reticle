//! Arithmetic with dates and times that belong to no time zone: adding durations,
//! differences, and rounding differences to calendar units. Dates are those of the
//! ISO 8601 calendar.

const std = @import("std");
const civil = @import("civil.zig");
const durations = @import("duration.zig");
const units = @import("units.zig");

const Date = civil.Date;
const Duration = durations.Duration;
const RoundingMode = units.RoundingMode;
const Unit = units.Unit;

/// Nanoseconds in a day.
pub const day: i64 = Unit.day.nanoseconds();
/// Nanoseconds from 1970 to the last instant, and back to the first.
pub const max_instant: i128 = 100_000_000 * @as(i128, day);

pub const OutOfRange = error{OutOfRange};

/// What to do with a field that is too large.
pub const Overflow = enum { constrain, reject };

/// A date and the nanoseconds since its midnight.
pub const DateTime = struct {
    date: Date,
    time: i64 = 0,

    /// Nanoseconds since 1970, as if this were in UTC.
    pub fn nanoseconds(self: DateTime) i128 {
        return @as(i128, civil.toDays(self.date)) * day + self.time;
    }

    pub fn fromNanoseconds(ns: i128) DateTime {
        return .{ .date = civil.fromDays(@intCast(@divFloor(ns, day))), .time = @intCast(@mod(ns, day)) };
    }

    /// `ISODateTimeWithinLimits`: up to a day beyond the instants, as time zones
    /// can be that far from UTC.
    pub fn check(self: DateTime) OutOfRange!DateTime {
        return if (@abs(self.nanoseconds()) < max_instant + day) self else error.OutOfRange;
    }
};

/// The date that is `days` after 1970-01-01, if a Temporal object can hold it.
pub fn dateFromDays(days: i64) OutOfRange!Date {
    if (days < -100_000_001 or days > 100_000_000) return error.OutOfRange;
    return civil.fromDays(days);
}

/// `ISOYearMonthWithinLimits`: whether a Temporal object can hold a day of the month.
pub fn checkYearMonth(date: Date) OutOfRange!void {
    const month = @as(i64, date.year) * 12 + date.month;
    if (month < -271821 * 12 + 4 or month > 275760 * 12 + 9) return error.OutOfRange;
}

/// `CheckISODaysRange`: a day less than `dateFromDays` allows, for local times next to an offset.
pub fn checkDays(date: Date) OutOfRange!void {
    if (@abs(civil.toDays(date)) > 100_000_000) return error.OutOfRange;
}

/// The part of a duration that is made of days and larger units.
pub const DateDuration = struct {
    years: i64 = 0,
    months: i64 = 0,
    weeks: i64 = 0,
    days: i64 = 0,

    /// Without the days of the duration, which are part of `timeWithDays`.
    pub fn withoutDays(duration: Duration) DateDuration {
        return .{
            .years = @intFromFloat(duration.get(.year)),
            .months = @intFromFloat(duration.get(.month)),
            .weeks = @intFromFloat(duration.get(.week)),
        };
    }

    pub fn of(duration: Duration) DateDuration {
        var result = withoutDays(duration);
        result.days = @intFromFloat(duration.get(.day));
        return result;
    }

    fn sign(self: DateDuration) i2 {
        inline for (.{ self.years, self.months, self.weeks, self.days }) |n| {
            if (n != 0) return if (n < 0) -1 else 1;
        }
        return 0;
    }

    fn get(self: DateDuration, unit: Unit) i64 {
        return switch (unit) {
            .year => self.years,
            .month => self.months,
            .week => self.weeks,
            .day => self.days,
            else => unreachable,
        };
    }

    /// This with `n` of `unit` and nothing of what is smaller.
    fn cut(self: DateDuration, unit: Unit, n: i64) DateDuration {
        return switch (unit) {
            .year => .{ .years = n },
            .month => .{ .years = self.years, .months = n },
            .week => .{ .years = self.years, .months = self.months, .weeks = n },
            .day => .{ .years = self.years, .months = self.months, .weeks = self.weeks, .days = n },
            else => unreachable,
        };
    }
};

/// A number of calendar units and of nanoseconds, with the same sign.
pub const Span = struct {
    date: DateDuration = .{},
    time: i128 = 0,

    pub fn of(duration: Duration) Span {
        return .{ .date = .of(duration), .time = duration.time() };
    }

    fn sign(self: Span) i2 {
        const date_sign = self.date.sign();
        return if (date_sign != 0) date_sign else @intCast(std.math.sign(self.time));
    }

    /// The time in units from `largest` down.
    pub fn toDuration(self: Span, largest: Unit) durations.Invalid!Duration {
        var result: Duration = .{};
        inline for (.{ .year, .month, .week, .day }) |unit| result.fields.set(unit, @floatFromInt(self.date.get(unit)));
        return result.withTime(self.time, largest);
    }
};

/// `CalendarDateAdd`: years and months first, then the day is made to fit, then
/// weeks and days.
pub fn addDate(date: Date, duration: DateDuration, overflow: Overflow) OutOfRange!Date {
    const months = date.month - 1 + duration.months;
    const year = date.year + duration.years + @divFloor(months, 12);
    const month: u8 = @intCast(@mod(months, 12) + 1);
    const last = civil.daysInMonth(year, month);
    if (date.day > last and overflow == .reject) return error.OutOfRange;
    return dateFromDays(civil.daysToMonth(year, month) + @min(date.day, last) - 1 + 7 * duration.weeks + duration.days);
}

pub fn addDays(date: Date, days: i64) OutOfRange!Date {
    return dateFromDays(civil.toDays(date) + days);
}

pub fn orderDates(one: Date, two: Date) std.math.Order {
    return std.math.order(civil.toDays(one), civil.toDays(two));
}

/// `CalendarDateUntil`, in units from `largest` down to days.
pub fn untilDate(one: Date, two: Date, largest: Unit) DateDuration {
    var result: DateDuration = .{};
    var from = one;
    if (largest == .year or largest == .month) {
        var months = @as(i64, two.year - one.year) * 12 + two.month - one.month;
        // The last month counts only when its day is reached.
        if (months > 0 and one.day > two.day) months -= 1;
        if (months < 0 and one.day < two.day) months += 1;
        if (largest == .year) result.years = @divTrunc(months, 12);
        result.months = months - 12 * result.years;
        from = addDate(one, result, .constrain) catch unreachable;
    }
    result.days = civil.toDays(two) - civil.toDays(from);
    if (largest == .week) {
        result.weeks = @divTrunc(result.days, 7);
        result.days -= 7 * result.weeks;
    }
    return result;
}

/// `DifferenceISODateTime`
pub fn until(one: DateTime, two: DateTime, largest: Unit) Span {
    var time: i128 = two.time - one.time;
    var last = two.date;
    // The date and the time have to point the same way.
    const passed = std.math.sign(time);
    if (passed != 0 and passed == std.math.sign(civil.toDays(one.date) - civil.toDays(two.date))) {
        last = civil.fromDays(civil.toDays(last) + @as(i64, @intCast(passed)));
        time -= passed * day;
    }
    var date = untilDate(one.date, last, largest.larger(.day));
    if (!largest.isDate()) {
        time += @as(i128, date.days) * day;
        date.days = 0;
    }
    return .{ .date = date, .time = time };
}

/// `RoundTime`: nanoseconds since midnight, rounded within the next larger unit.
/// The result can be a whole day.
pub fn roundTime(time: i64, increment: i64, unit: Unit, mode: RoundingMode) i64 {
    const size = unit.nanoseconds();
    const whole = size * (unit.perLarger() orelse 1);
    const base = @divFloor(time, whole) * whole;
    return base + @as(i64, @intCast(units.round(time - base, @as(i128, increment) * size, mode)));
}

pub const Rounding = struct {
    largest: Unit,
    smallest: Unit,
    increment: i64 = 1,
    mode: RoundingMode = .trunc,
};

const Nudged = struct {
    span: Span,
    /// The end of the rounded span.
    end: i128,
    /// Whether rounding went on to the next unit.
    expanded: bool,
    total: f64 = 0,
};

/// Where a duration starts that is rounded or measured.
pub const Origin = struct {
    at: DateTime,
    /// The offset of the time zone from UTC in minutes, when there is one.
    offset: ?i16 = null,

    /// The instant of a local time, or nanoseconds as in UTC without a time zone.
    pub fn instant(self: Origin, local: DateTime) OutOfRange!i128 {
        const ns = local.nanoseconds();
        const offset = self.offset orelse return ns;
        const result = ns - offset * Unit.minute.nanoseconds();
        return if (@abs(result) > max_instant) error.OutOfRange else result;
    }

    fn endOf(self: Origin, duration: DateDuration) OutOfRange!i128 {
        return self.instant(.{ .date = try addDate(self.at.date, duration, .constrain), .time = self.at.time });
    }
};

/// `RoundRelativeDuration` of the time from `start` to `end`, which is what
/// `Origin.instant` gives for the end.
pub fn round(span: Span, start: Origin, end: i128, how: Rounding) OutOfRange!Span {
    const in_zone = start.offset != null;
    const nudged = if (how.smallest.isCalendar() or (in_zone and how.smallest == .day))
        try nudgeCalendar(span, start, end, how)
    else if (in_zone and how.largest.isDate())
        try nudgeZoned(span, start, how)
    else
        nudgeTime(span, end, how);
    if (!nudged.expanded or how.smallest == .week) return nudged.span;
    return bubble(nudged, if (span.sign() < 0) -1 else 1, start, how);
}

/// `TotalRelativeDuration`
pub fn total(span: Span, start: Origin, end: i128, unit: Unit) OutOfRange!f64 {
    if (unit.isCalendar() or (unit == .day and start.offset != null)) return (try nudgeCalendar(span, start, end, .{ .largest = unit, .smallest = unit })).total;
    return units.ratio(span.time + @as(i128, span.date.days) * day, unit.nanoseconds());
}

/// `NudgeToDayOrTime`
fn nudgeTime(span: Span, end: i128, how: Rounding) Nudged {
    const exact = span.time + @as(i128, span.date.days) * day;
    const rounded = units.round(exact, @as(i128, how.increment) * how.smallest.nanoseconds(), how.mode);
    const more_days = @divTrunc(rounded, day) - @divTrunc(exact, day);
    var result: Span = .{ .date = span.date, .time = rounded };
    result.date.days = 0;
    if (how.largest.isDate()) {
        result.date.days = @intCast(@divTrunc(rounded, day));
        result.time = @rem(rounded, day);
    }
    return .{
        .span = result,
        .end = end + rounded - exact,
        .expanded = more_days != 0 and std.math.sign(more_days) == std.math.sign(exact),
    };
}

/// `NudgeToZonedTime`: the days stay, and the time is rounded within its day.
fn nudgeZoned(span: Span, start: Origin, how: Rounding) OutOfRange!Nudged {
    const sign: i64 = if (span.sign() < 0) -1 else 1;
    const increment = @as(i128, how.increment) * how.smallest.nanoseconds();
    const day_start = try start.endOf(span.date);
    var next = span.date;
    next.days += sign;
    const day_end = try start.endOf(next);
    const time = units.round(span.time, increment, how.mode);
    const beyond = time - (day_end - day_start);
    if (beyond * sign < 0) return .{ .span = .{ .date = span.date, .time = time }, .end = day_start + time, .expanded = false };
    const rest = units.round(beyond, increment, how.mode);
    return .{ .span = .{ .date = next, .time = rest }, .end = day_end + rest, .expanded = true };
}

/// `NudgeToCalendarUnit`
fn nudgeCalendar(span: Span, start: Origin, end: i128, how: Rounding) OutOfRange!Nudged {
    const sign: i64 = if (span.sign() < 0) -1 else 1;
    const step = how.increment * sign;
    var count = span.date.get(how.smallest);
    if (how.smallest == .week) count += @divTrunc(span.date.days, 7);
    var near = @divTrunc(count, how.increment) * how.increment;
    var near_end = try start.endOf(span.date.cut(how.smallest, near));
    var far_end = try start.endOf(span.date.cut(how.smallest, near + step));
    // Days that were made to fit a month can put the end beyond.
    const shifted = (end - far_end) * sign > 0;
    if (shifted) {
        near += step;
        near_end = far_end;
        far_end = try start.endOf(span.date.cut(how.smallest, near + step));
    }
    const passed = (end - near_end) * sign;
    const whole = (far_end - near_end) * sign;
    // Counted from an even or an odd multiple, for `halfEven`.
    const base = @rem(@divTrunc(near, how.increment), 2) * @as(i128, whole);
    const goes_far = passed == whole or units.round(base + passed * sign, whole, how.mode) != base;
    const chosen = if (goes_far) near + step else near;
    return .{
        .span = .{ .date = span.date.cut(how.smallest, chosen) },
        .end = if (goes_far) far_end else near_end,
        .expanded = goes_far or shifted,
        .total = if (how.increment == 1) units.ratio(near * whole + passed * step, @intCast(whole)) else 0,
    };
}

/// `BubbleRelativeDuration`: turn what rounding filled up into larger units.
fn bubble(nudged: Nudged, sign: i64, start: Origin, how: Rounding) OutOfRange!Span {
    var result = nudged.span;
    var unit = how.smallest.larger(.day);
    while (@backingInt(unit) > @backingInt(how.largest)) {
        unit = @fromBackingInt(@backingInt(unit) - 1);
        if (unit == .week and how.largest != .week) continue;
        const next = result.date.cut(unit, result.date.get(unit) + sign);
        if ((nudged.end - try start.endOf(next)) * sign < 0) break;
        result = .{ .date = next };
    }
    return result;
}

/// The number of an ISO week and the year that it belongs to.
pub fn weekOf(date: Date) struct { week: u8, year: i32 } {
    // The Thursday of a week is in its year.
    const days = civil.toDays(date);
    const thursday = civil.fromDays(days + 3 - @mod(days + 3, 7));
    const day_of_year = civil.toDays(thursday) - civil.daysToMonth(thursday.year, 1);
    return .{ .week = @intCast(@divFloor(day_of_year, 7) + 1), .year = thursday.year };
}

fn d(year: i32, month: u8, day_of_month: u8) Date {
    return .{ .year = year, .month = month, .day = day_of_month };
}

test "adding to dates" {
    const equal = std.testing.expectEqual;
    try equal(d(2020, 2, 29), addDate(d(2020, 1, 31), .{ .months = 1 }, .constrain));
    try equal(error.OutOfRange, addDate(d(2020, 1, 31), .{ .months = 1 }, .reject));
    try equal(d(2019, 3, 9), addDate(d(2020, 2, 29), .{ .years = -1, .weeks = 1, .days = 2 }, .constrain));
    try equal(d(2018, 11, 30), addDate(d(2020, 1, 31), .{ .months = -14 }, .constrain));
    try equal(d(-271821, 4, 19), addDate(d(-271821, 4, 20), .{ .days = -1 }, .reject));
    try equal(error.OutOfRange, addDate(d(-271821, 4, 19), .{ .days = -1 }, .reject));
    try equal(error.OutOfRange, addDate(d(2020, 1, 1), .{ .years = 1 << 32 }, .constrain));
    // Only the result has to be in range.
    try equal(d(2020, 1, 1), addDate(d(2020, 1, 1), .{ .years = 400_000, .days = -146_097_000 }, .constrain));
}

test "a difference leads from one date to the other" {
    var prng: std.Random.DefaultPrng = .init(1);
    const random = prng.random();
    for (0..20_000) |i| {
        const range: i64 = if (i % 2 == 0) 800 else 100_000_000;
        const one = civil.fromDays(random.intRangeAtMost(i64, -range, range));
        const two = civil.fromDays(random.intRangeAtMost(i64, -range, range));
        for ([_]Unit{ .year, .month, .week, .day }) |largest| {
            const span = untilDate(one, two, largest);
            try std.testing.expectEqual(two, try addDate(one, span, .constrain));
            const sign = std.math.sign(civil.toDays(two) - civil.toDays(one));
            for ([_]i64{ span.years, span.months, span.weeks, span.days }) |n| try std.testing.expect(n * sign >= 0);
            try std.testing.expect(@abs(span.months) < 12 or largest == .month);
        }
    }
    try std.testing.expectEqual(DateDuration{ .days = 29 }, untilDate(d(2020, 1, 31), d(2020, 2, 29), .month));
    try std.testing.expectEqual(DateDuration{ .months = -1 }, untilDate(d(2020, 3, 31), d(2020, 2, 29), .month));
}

test "differences of dates with times" {
    const one: DateTime = .{ .date = d(2020, 1, 1), .time = 5 };
    const two: DateTime = .{ .date = d(2020, 1, 3), .time = 2 };
    try std.testing.expectEqual(Span{ .date = .{ .days = 1 }, .time = day - 3 }, until(one, two, .day));
    try std.testing.expectEqual(Span{ .date = .{ .days = -1 }, .time = 3 - day }, until(two, one, .day));
    try std.testing.expectEqual(Span{ .time = 2 * day - 3 }, until(one, two, .hour));
}

test "rounding to calendar units" {
    const start: DateTime = .{ .date = d(2020, 1, 1) };
    const end: DateTime = .{ .date = d(2021, 7, 2) };
    const span = until(start, end, .year);
    const Case = struct { Rounding, DateDuration };
    for ([_]Case{
        .{ .{ .largest = .year, .smallest = .year, .mode = .halfExpand }, .{ .years = 1 } },
        .{ .{ .largest = .year, .smallest = .year, .mode = .ceil }, .{ .years = 2 } },
        .{ .{ .largest = .year, .smallest = .month, .mode = .ceil }, .{ .years = 1, .months = 7 } },
        .{ .{ .largest = .year, .smallest = .month, .mode = .halfExpand, .increment = 12 }, .{ .years = 1 } },
        .{ .{ .largest = .year, .smallest = .month, .mode = .expand, .increment = 12 }, .{ .years = 2 } },
    }) |case| try std.testing.expectEqual(Span{ .date = case[1] }, try round(span, .{ .at = start }, end.nanoseconds(), case[0]));
    try std.testing.expectEqual(1.0 + 182.0 / 365.0, try total(span, .{ .at = start }, end.nanoseconds(), .year));
    try std.testing.expectEqual(548, try total(until(start, end, .day), .{ .at = start }, end.nanoseconds(), .day));
}

test "rounding in a time zone counts from the start of the last day" {
    const start: Origin = .{ .at = .{ .date = d(2020, 1, 1) }, .offset = 0 };
    const hour = Unit.hour.nanoseconds();
    const span: Span = .{ .date = .{ .days = 1 }, .time = 12 * hour };
    const how: Rounding = .{ .largest = .day, .smallest = .hour, .increment = 8, .mode = .halfEven };
    const end = start.at.nanoseconds() + day + 12 * hour;
    try std.testing.expectEqual(Span{ .date = .{ .days = 1 }, .time = 16 * hour }, try round(span, start, end, how));
    try std.testing.expectEqual(Span{ .date = .{ .days = 1 }, .time = 8 * hour }, try round(span, .{ .at = start.at }, end, how));
    const late: Span = .{ .date = .{ .days = 30 }, .time = 23 * hour };
    const month: Rounding = .{ .largest = .month, .smallest = .hour, .increment = 12, .mode = .ceil };
    try std.testing.expectEqual(Span{ .date = .{ .months = 1 } }, try round(late, start, 0, month));
}

test "rounding a time stays within the larger unit" {
    const minute = Unit.minute.nanoseconds();
    try std.testing.expectEqual(60 * minute, roundTime(70 * minute, 20, .minute, .halfEven));
    try std.testing.expectEqual(day, roundTime(day - 1, 1, .hour, .ceil));
    try std.testing.expectEqual(0, roundTime(day - 1, 1, .day, .floor));
}

test "weeks of a year" {
    for ([_]struct { Date, u8, i32 }{
        .{ d(2020, 12, 31), 53, 2020 }, .{ d(2021, 1, 3), 53, 2020 },  .{ d(2021, 1, 4), 1, 2021 },
        .{ d(2018, 12, 31), 1, 2019 },  .{ d(1969, 12, 29), 1, 1970 },
    }) |case| {
        const found = weekOf(case[0]);
        try std.testing.expectEqual(case[1], found.week);
        try std.testing.expectEqual(case[2], found.year);
    }
}
