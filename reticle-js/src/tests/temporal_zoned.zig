//! Temporal: ZonedDateTime, PlainYearMonth, PlainMonthDay and Now.

const expectAll = @import("date.zig").expectAll;

test "ZonedDateTime: making and showing" {
    try expectAll(.{}, &.{
        .{ "new Temporal.ZonedDateTime(0n, 'UTC')", "1970-01-01T00:00:00+00:00[UTC]" },
        .{ "new Temporal.ZonedDateTime(-1n, '+05:30')", "1970-01-01T05:29:59.999999999+05:30[+05:30]" },
        .{ "new Temporal.ZonedDateTime(0n)", "TypeError" },
        .{ "new Temporal.ZonedDateTime(0n, 'Nowhere/Here')", "RangeError" },
        .{ "new Temporal.ZonedDateTime(8640000000000000000001n, 'UTC')", "RangeError" },
        .{ "Temporal.ZonedDateTime(0n, 'UTC')", "TypeError" },
        .{ "Temporal.ZonedDateTime.from('2020-02-29T12:30-02:00[-02:00]')", "2020-02-29T12:30:00-02:00[-02:00]" },
        .{ "Temporal.ZonedDateTime.from('2020-02-29T12:30-02:00[-03:00]')", "RangeError" },
        .{ "Temporal.ZonedDateTime.from('2020-02-29T12:30-02:00[-03:00]', { offset: 'use' })", "2020-02-29T11:30:00-03:00[-03:00]" },
        .{ "Temporal.ZonedDateTime.from('2020-02-29T12:30')", "RangeError" },
        .{ "Temporal.ZonedDateTime.from({ year: 2020, month: 13, day: 1, timeZone: 'UTC' })", "2020-12-01T00:00:00+00:00[UTC]" },
        .{ "Temporal.ZonedDateTime.from('2020-01-01T00:00[UTC]').toString({ timeZoneName: 'never', offset: 'never', smallestUnit: 'minute' })", "2020-01-01T00:00" },
        .{ "new Temporal.ZonedDateTime(0n, 'UTC') < 1", "TypeError" },
    });
}

test "ZonedDateTime: parts and arithmetic" {
    try expectAll(.{}, &.{
        .{ "(() => { const z = Temporal.ZonedDateTime.from('2020-02-29T12:30:01.002003004+01:00[+01:00]'); return [z.monthCode, z.dayOfYear, z.hoursInDay, z.offset, z.offsetNanoseconds, z.epochMilliseconds, z.nanosecond] })()", "M02,60,24,+01:00,3600000000000,1582975801002,4" },
        .{ "Temporal.ZonedDateTime.from('2020-01-31T00:00[UTC]').add({ months: 1, hours: 25 })", "2020-03-01T01:00:00+00:00[UTC]" },
        .{ "Temporal.ZonedDateTime.from('2020-03-31T00:00[UTC]').subtract({ months: 1 })", "2020-02-29T00:00:00+00:00[UTC]" },
        .{ "Temporal.ZonedDateTime.from('2020-01-01T00:00[UTC]').until('2021-03-01T01:00[UTC]', { largestUnit: 'year' })", "P1Y2MT1H" },
        .{ "Temporal.ZonedDateTime.from('2020-01-01T00:00[UTC]').until('2020-01-02T00:00[+01:00]')", "PT23H" },
        .{ "Temporal.ZonedDateTime.from('2020-01-01T00:00[UTC]').until('2020-01-02T00:00[+01:00]', { largestUnit: 'day' })", "RangeError" },
        .{ "Temporal.ZonedDateTime.from('2020-01-01T12:00[UTC]').round('day')", "2020-01-02T00:00:00+00:00[UTC]" },
        .{ "Temporal.ZonedDateTime.from('2020-01-01T12:00[UTC]').startOfDay()", "2020-01-01T00:00:00+00:00[UTC]" },
        .{ "Temporal.ZonedDateTime.from('2020-01-01T12:00[UTC]').withTimeZone('-08:00')", "2020-01-01T04:00:00-08:00[-08:00]" },
        .{ "Temporal.ZonedDateTime.from('2020-01-01T12:00[UTC]').with({ day: 31, hour: 1 })", "2020-01-31T01:00:00+00:00[UTC]" },
        .{ "Temporal.ZonedDateTime.from('2020-01-01T12:00[UTC]').withPlainTime('01:02').toPlainDateTime()", "2020-01-01T01:02:00" },
        .{ "Temporal.ZonedDateTime.compare('2020-01-01T00:00[UTC]', '2020-01-01T00:00[+01:00]')", "1" },
        .{ "Temporal.ZonedDateTime.from('2020-01-01T00:00[UTC]').equals('2020-01-01T01:00[+01:00]')", "false" },
        .{ "Temporal.ZonedDateTime.from('2020-01-01T00:00[UTC]').getTimeZoneTransition('next')", "null" },
        .{ "Temporal.Instant.fromEpochMilliseconds(0).toZonedDateTimeISO('-01:00')", "1969-12-31T23:00:00-01:00[-01:00]" },
        .{ "Temporal.PlainDate.from('2020-01-01').toZonedDateTime({ timeZone: 'UTC', plainTime: '02:03' })", "2020-01-01T02:03:00+00:00[UTC]" },
    });
}

test "PlainYearMonth" {
    try expectAll(.{}, &.{
        .{ "new Temporal.PlainYearMonth(2020, 2)", "2020-02" },
        .{ "Temporal.PlainYearMonth.from('2020-02-29')", "2020-02" },
        .{ "Temporal.PlainYearMonth.from({ year: 2020, monthCode: 'M12' })", "2020-12" },
        .{ "Temporal.PlainYearMonth.from({ year: 2020, month: 13 }, { overflow: 'reject' })", "RangeError" },
        .{ "new Temporal.PlainYearMonth(275760, 10)", "RangeError" },
        .{ "Temporal.PlainYearMonth.from('2020-02').add({ months: 11 })", "2021-01" },
        .{ "Temporal.PlainYearMonth.from('2020-02').add({ days: 1 })", "RangeError" },
        .{ "Temporal.PlainYearMonth.from('2020-02').until('2021-04')", "P1Y2M" },
        .{ "Temporal.PlainYearMonth.from('2020-02').since('2021-04', { largestUnit: 'month' })", "-P14M" },
        .{ "Temporal.PlainYearMonth.from('2020-02').toPlainDate({ day: 31 })", "2020-02-29" },
        .{ "Temporal.PlainYearMonth.from('2020-02').daysInMonth", "29" },
        .{ "Temporal.PlainYearMonth.from('2020-02').with({ month: 3 })", "2020-03" },
        .{ "Temporal.PlainYearMonth.compare('2020-02', '2020-03')", "-1" },
    });
}

test "PlainMonthDay" {
    try expectAll(.{}, &.{
        .{ "new Temporal.PlainMonthDay(2, 29)", "02-29" },
        .{ "new Temporal.PlainMonthDay(2, 30)", "RangeError" },
        .{ "Temporal.PlainMonthDay.from('--12-25')", "12-25" },
        .{ "Temporal.PlainMonthDay.from({ monthCode: 'M02', day: 31 })", "02-29" },
        .{ "Temporal.PlainMonthDay.from({ month: 2, day: 31, year: 2021 })", "02-28" },
        .{ "Temporal.PlainMonthDay.from('02-29').toPlainDate({ year: 2021 })", "2021-02-28" },
        .{ "Temporal.PlainMonthDay.from('02-29').with({ day: 1 })", "02-01" },
        .{ "Temporal.PlainMonthDay.from('02-29').equals('2024-02-29')", "true" },
        .{ "[Temporal.PlainDate.from('2020-05-06').toPlainMonthDay(), Temporal.PlainDate.from('2020-05-06').toPlainYearMonth()].join(' ')", "05-06 2020-05" },
    });
}

test "Now" {
    try expectAll(.{ .initial_now_ms = 1_600_000_000_123 }, &.{
        .{ "Temporal.Now.instant()", "2020-09-13T12:26:40.123Z" },
        .{ "Temporal.Now.plainDateISO('+12:00')", "2020-09-14" },
        .{ "Temporal.Now.plainDateTimeISO('UTC')", "2020-09-13T12:26:40.123" },
        .{ "Temporal.Now.plainTimeISO('-01:00')", "11:26:40.123" },
        .{ "Temporal.Now.zonedDateTimeISO('UTC').epochMilliseconds", "1600000000123" },
        .{ "Temporal.Now.timeZoneId()", "UTC" },
        .{ "Object.prototype.toString.call(Temporal.Now)", "[object Temporal.Now]" },
    });
}
