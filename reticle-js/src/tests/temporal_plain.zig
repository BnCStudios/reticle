const std = @import("std");
const js = @import("../root.zig");
const date_tests = @import("date.zig");
const support = @import("support.zig");

const testing = std.testing;
const expectAll = date_tests.expectAll;
const evalStr = support.evalStr;

test "PlainTime: making and showing" {
    try expectAll(.{}, &.{
        .{ "new Temporal.PlainTime()", "00:00:00" },
        .{ "new Temporal.PlainTime(1, 2, 3, 4, 5, 6)", "01:02:03.004005006" },
        .{ "new Temporal.PlainTime(1.9, undefined, -0.5)", "01:00:00" },
        .{ "new Temporal.PlainTime(24)", "RangeError" },
        .{ "new Temporal.PlainTime(0, Infinity)", "RangeError" },
        .{ "Temporal.PlainTime()", "TypeError" },
        .{ "Temporal.PlainTime.from({ hour: 25, minute: -3 })", "23:00:00" },
        .{ "Temporal.PlainTime.from({ hour: 25 }, { overflow: 'reject' })", "RangeError" },
        .{ "Temporal.PlainTime.from({ hours: 2 })", "TypeError" },
        .{ "Temporal.PlainTime.from(12)", "TypeError" },
        .{ "Temporal.PlainTime.from('T12:34:60')", "12:34:59" },
        .{ "Temporal.PlainTime.from('1214')", "RangeError" },
        .{ "Temporal.PlainTime.from('12:34', { overflow: 'x' })", "RangeError" },
        .{ "Temporal.PlainTime.from(new Temporal.PlainDateTime(2020, 1, 1, 5))", "05:00:00" },
        .{ "Temporal.PlainTime.from('23:59:59.9').toString({ smallestUnit: 'second', roundingMode: 'ceil' })", "00:00:00" },
        .{ "Temporal.PlainTime.from('23:59').toString({ fractionalSecondDigits: 2 })", "23:59:00.00" },
        .{ "Temporal.PlainTime.from('23:59').toString({ smallestUnit: 'hour' })", "RangeError" },
        .{ "Temporal.PlainTime.from('23:59') < 3", "TypeError" },
    });
}

test "PlainTime: arithmetic" {
    try expectAll(.{}, &.{
        .{ "Temporal.PlainTime.from('23:00').add({ hours: 2, days: 5 })", "01:00:00" },
        .{ "Temporal.PlainTime.from('01:00').subtract('PT2H0.000000001S')", "22:59:59.999999999" },
        .{ "Temporal.PlainTime.from('01:00').with({ minute: 61 })", "01:59:00" },
        .{ "Temporal.PlainTime.from('01:00').with({ minute: 1, calendar: 'iso8601' })", "TypeError" },
        .{ "Temporal.PlainTime.from('01:00').with(Temporal.PlainTime.from('02:00'))", "TypeError" },
        .{ "Temporal.PlainTime.from('01:00').until('23:30', { largestUnit: 'minute' })", "PT1350M" },
        .{ "Temporal.PlainTime.from('01:00').since('23:30', { smallestUnit: 'hour', roundingMode: 'ceil' })", "-PT22H" },
        .{ "Temporal.PlainTime.from('01:00').until('02:00', { smallestUnit: 'day' })", "RangeError" },
        .{ "Temporal.PlainTime.from('23:45').round({ smallestUnit: 'minute', roundingIncrement: 30 })", "00:00:00" },
        .{ "Temporal.PlainTime.from('23:45').round({ smallestUnit: 'minute', roundingIncrement: 45 })", "RangeError" },
        .{ "Temporal.PlainTime.from('23:45').equals('23:45')", "true" },
        .{ "Temporal.PlainTime.compare('23:45', '12:00')", "1" },
    });
}

test "PlainDate: making and showing" {
    try expectAll(.{}, &.{
        .{ "new Temporal.PlainDate(2020, 2, 29)", "2020-02-29" },
        .{ "new Temporal.PlainDate(2021, 2, 29)", "RangeError" },
        .{ "new Temporal.PlainDate(2021, 2)", "RangeError" },
        .{ "new Temporal.PlainDate(2021, 2, 1, 'ISO8601').calendarId", "iso8601" },
        .{ "new Temporal.PlainDate(2021, 2, 1, 'x')", "RangeError" },
        .{ "new Temporal.PlainDate(2021, 2, 1, 5)", "TypeError" },
        .{ "new Temporal.PlainDate(-271821, 4, 19)", "-271821-04-19" },
        .{ "new Temporal.PlainDate(-271821, 4, 18)", "RangeError" },
        .{ "new Temporal.PlainDate(1e300, 1, 1)", "RangeError" },
        .{ "Temporal.PlainDate.from({ year: 2021, month: 14, day: 40 })", "2021-12-31" },
        .{ "Temporal.PlainDate.from({ year: 2021, month: 2, day: 29 }, { overflow: 'reject' })", "RangeError" },
        .{ "Temporal.PlainDate.from({ year: 2021, monthCode: 'M02', day: 9 })", "2021-02-09" },
        .{ "Temporal.PlainDate.from({ year: 2021, monthCode: 'M02', month: 3, day: 9 })", "RangeError" },
        .{ "Temporal.PlainDate.from({ year: 2021, monthCode: 'M02L', day: 9 })", "RangeError" },
        .{ "Temporal.PlainDate.from({ year: 2021, monthCode: 'M13', day: 9 })", "RangeError" },
        .{ "Temporal.PlainDate.from({ year: 2021, month: 0, day: 9 })", "RangeError" },
        .{ "Temporal.PlainDate.from({ month: 1, day: 9 })", "TypeError" },
        .{ "Temporal.PlainDate.from({ year: 2021, day: 9 })", "TypeError" },
        .{ "Temporal.PlainDate.from('2020-01-02T03:04+05:00[UTC][u-ca=iso8601]')", "2020-01-02" },
        .{ "Temporal.PlainDate.from('2020-01-02T03:04Z')", "RangeError" },
        .{ "Temporal.PlainDate.from('2020-01-02[u-ca=x]')", "RangeError" },
        .{ "Temporal.PlainDate.from('2020-01-02').toString({ calendarName: 'critical' })", "2020-01-02[!u-ca=iso8601]" },
        .{ "JSON.stringify(Temporal.PlainDate.from('2020-01-02'))", "\"2020-01-02\"" },
    });
}

test "PlainDate: getters" {
    try evalStr(testing.allocator,
        \\['2020-12-31', '2021-01-03', '2018-12-31'].map(text => {
        \\  const d = Temporal.PlainDate.from(text);
        \\  return [d.year, d.month, d.monthCode, d.day, d.dayOfWeek, d.dayOfYear, d.weekOfYear, d.yearOfWeek, d.daysInWeek,
        \\    d.daysInMonth, d.daysInYear, d.monthsInYear, d.inLeapYear, d.era, d.eraYear].join();
        \\}).join(' ')
    , "2020,12,M12,31,4,366,53,2020,7,31,366,12,true,, 2021,1,M01,3,7,3,53,2020,7,31,365,12,false,, 2018,12,M12,31,1,365,1,2019,7,31,365,12,false,,");
}

test "PlainDate: arithmetic" {
    try expectAll(.{}, &.{
        .{ "Temporal.PlainDate.from('2020-01-31').add({ months: 1 })", "2020-02-29" },
        .{ "Temporal.PlainDate.from('2020-01-31').add({ months: 1 }, { overflow: 'reject' })", "RangeError" },
        .{ "Temporal.PlainDate.from('2020-01-31').add({ hours: 47 })", "2020-02-01" },
        .{ "Temporal.PlainDate.from('2020-03-31').subtract({ years: 1, months: 1, days: 1 })", "2019-02-27" },
        .{ "Temporal.PlainDate.from('+275760-09-13').add({ days: 1 })", "RangeError" },
        .{ "Temporal.PlainDate.from('2020-02-29').with({ year: 2021 })", "2021-02-28" },
        .{ "Temporal.PlainDate.from('2020-02-29').with({ month: 5 })", "2020-05-29" },
        .{ "Temporal.PlainDate.from('2020-02-29').until('2024-02-28', { largestUnit: 'year' })", "P3Y11M30D" },
        .{ "Temporal.PlainDate.from('2020-01-01').until('2021-07-02', { largestUnit: 'year', smallestUnit: 'month', roundingMode: 'ceil' })", "P1Y7M" },
        .{ "Temporal.PlainDate.from('2020-01-01').since('2021-07-02', { smallestUnit: 'week', roundingIncrement: 4 })", "-P76W" },
        .{ "Temporal.PlainDate.from('2020-01-01').until('2021-01-01', { smallestUnit: 'hour' })", "RangeError" },
        .{ "Temporal.PlainDate.from('2020-01-01').toPlainDateTime('12:30')", "2020-01-01T12:30:00" },
        .{ "Temporal.PlainDate.from('-271821-04-19').toPlainDateTime()", "RangeError" },
        .{ "Temporal.PlainDate.compare('2020-01-01', new Temporal.PlainDateTime(2020, 1, 1, 9))", "0" },
        .{ "Temporal.PlainDate.from('2020-01-01').equals('2020-01-02')", "false" },
    });
}

test "PlainDateTime: making, showing and arithmetic" {
    try expectAll(.{}, &.{
        .{ "new Temporal.PlainDateTime(2020, 1, 2, 3, 4, 5, 6, 7, 8)", "2020-01-02T03:04:05.006007008" },
        .{ "new Temporal.PlainDateTime(-271821, 4, 19)", "RangeError" },
        .{ "new Temporal.PlainDateTime(-271821, 4, 19, 0, 0, 0, 0, 0, 1)", "-271821-04-19T00:00:00.000000001" },
        .{ "Temporal.PlainDateTime.from({ year: 2020, month: 13, day: 1, hour: 30 })", "2020-12-01T23:00:00" },
        .{ "Temporal.PlainDateTime.from('2020-01-02')", "2020-01-02T00:00:00" },
        .{ "Temporal.PlainDateTime.from('2020-01-31T23:00').add({ months: 1, hours: 2 })", "2020-03-01T01:00:00" },
        .{ "Temporal.PlainDateTime.from('2020-03-01T01:00').subtract('PT2H')", "2020-02-29T23:00:00" },
        .{ "Temporal.PlainDateTime.from('2020-01-01T12:00').until('2020-03-01T11:00', { largestUnit: 'month' })", "P1M28DT23H" },
        .{ "Temporal.PlainDateTime.from('2020-01-01T12:00').until('2020-01-31T23:59', { largestUnit: 'month', smallestUnit: 'day', roundingMode: 'ceil' })", "P1M" },
        .{ "Temporal.PlainDateTime.from('2020-01-01T12:00').since('2020-01-03T11:00')", "-P1DT23H" },
        .{ "Temporal.PlainDateTime.from('2020-01-01T12:00').round('day')", "2020-01-02T00:00:00" },
        .{ "Temporal.PlainDateTime.from('2020-01-01T12:00').round({ smallestUnit: 'day', roundingIncrement: 2 })", "RangeError" },
        .{ "Temporal.PlainDateTime.from('2020-01-01T12:00').round('week')", "RangeError" },
        .{ "Temporal.PlainDateTime.from('2020-01-01T12:00').withPlainTime()", "2020-01-01T00:00:00" },
        .{ "Temporal.PlainDateTime.from('2020-01-01T12:00').with({ day: 9, second: 3 })", "2020-01-09T12:00:03" },
        .{ "Temporal.PlainDateTime.from('2020-12-31T23:59:59.9').toString({ smallestUnit: 'minute', roundingMode: 'halfUp' })", "RangeError" },
        .{ "Temporal.PlainDateTime.from('2020-12-31T23:59:59.9').toString({ smallestUnit: 'minute', roundingMode: 'ceil' })", "2021-01-01T00:00" },
        .{ "Temporal.PlainDateTime.from('2020-01-01T12:00').toPlainDate()", "2020-01-01" },
        .{ "Temporal.PlainDateTime.from('2020-01-01T12:00').toPlainTime()", "12:00:00" },
        .{ "Temporal.PlainDateTime.from('2020-01-01T12:00').withCalendar('2020-01[u-ca=iso8601]')", "2020-01-01T12:00:00" },
        .{ "Temporal.PlainDateTime.from('2020-01-01T12:00').withCalendar('japanese')", "RangeError" },
    });
}

test "Duration: relativeTo" {
    try expectAll(.{}, &.{
        .{ "Temporal.Duration.from('P1M').total({ unit: 'day', relativeTo: '2020-02-01' })", "29" },
        .{ "Temporal.Duration.from('P45D').total({ unit: 'month', relativeTo: '2020-01-01' })", "1.4827586206896552" },
        .{ "Temporal.Duration.from('P40DT12H').round({ largestUnit: 'month', relativeTo: '2020-01-01' })", "P1M9DT12H" },
        .{ "Temporal.Duration.from('P1Y6M').round({ smallestUnit: 'year', roundingMode: 'halfEven', relativeTo: '2021-01-01' })", "P1Y" },
        .{ "Temporal.Duration.compare('P1M', 'P30D', { relativeTo: '2020-02-01' })", "-1" },
        .{ "Temporal.Duration.compare('P1M', 'P30D', { relativeTo: { year: 2020, month: 1, day: 1 } })", "1" },
        .{ "Temporal.Duration.compare('P1M', 'P30D')", "RangeError" },
        .{ "Temporal.Duration.from('P1M').total({ unit: 'day', relativeTo: '2020-02-01T00:00+05:30[+05:30]' })", "29" },
        .{ "Temporal.Duration.from('P1M').total({ unit: 'day', relativeTo: '2020-02-01T00:00+05:00[+05:30]' })", "RangeError" },
        .{ "Temporal.Duration.from('P1M').total({ unit: 'day', relativeTo: '2020-02-01T00:00Z' })", "RangeError" },
        .{ "Temporal.Duration.from('P1M').total({ unit: 'day', relativeTo: { year: 2020, month: 2, day: 1, timeZone: 'UTC', offset: '+01:00' } })", "RangeError" },
        .{ "Temporal.Duration.from('P1D').round({ smallestUnit: 'week', roundingMode: 'ceil', relativeTo: '+275760-09-12' })", "RangeError" },
        .{ "Temporal.Duration.from('P1M').total({ unit: 'day', relativeTo: 5 })", "TypeError" },
    });
}

test "plain dates and times: objects are read in the order of the alphabet" {
    try evalStr(testing.allocator,
        \\const log = [];
        \\const spy = target => new Proxy(target, { get(t, k) { if (typeof k === 'string') log.push(k); return t[k] } });
        \\Temporal.PlainDateTime.from(spy({ year: 2020, month: 1, day: 1 }), spy({}));
        \\log.push('|');
        \\Temporal.PlainTime.from('01:00').with(spy({ hour: 1 }), spy({}));
        \\log.push('|');
        \\new Temporal.Duration().round({ largestUnit: 'day', relativeTo: spy({ year: 2020, month: 1, day: 1 }) });
        \\log.join()
    , "calendar,day,hour,microsecond,millisecond,minute,month,monthCode,nanosecond,second,year,overflow,|," ++
        "calendar,timeZone,hour,microsecond,millisecond,minute,nanosecond,second,overflow,|," ++
        "calendar,day,hour,microsecond,millisecond,minute,month,monthCode,nanosecond,offset,second,timeZone,year");
}

test "plain dates and times: running out of memory leaves the engine usable" {
    try testing.checkAllAllocationFailures(testing.allocator, struct {
        fn run(allocator: std.mem.Allocator) !void {
            var eng = try js.Engine.init(allocator, .{});
            defer eng.deinit();
            _ = try eng.eval("Temporal.PlainDate.from('2020-01-01').toPlainDateTime({ hour: 1 }).until('2021-01-01').toString()");
        }
    }.run, .{});
}

test "plain dates and times: long texts are charged" {
    for ([_][]const u8{ "PlainTime.from(s)", "PlainDate.from(s)", "PlainDateTime.from(s)", "PlainDate.from('2020-01-01').withCalendar(s)" }) |call| {
        var eng = try js.Engine.init(testing.allocator, .{ .max_instructions = 20_000 });
        defer eng.deinit();
        const source = try std.fmt.allocPrint(testing.allocator, "const s = '['.repeat(1000000); for (let i = 0; i < 100; i++) try {{ Temporal.{s} }} catch {{}}", .{call});
        defer testing.allocator.free(source);
        try testing.expectError(error.InstructionLimitExceeded, eng.eval(source));
    }
}
