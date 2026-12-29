const std = @import("std");
const js = @import("../root.zig");
const support = @import("support.zig");

const testing = std.testing;
const evalStr = support.evalStr;
const expectAll = @import("date.zig").expectAll;

test "Temporal.Duration: making one" {
    try expectAll(.{}, &.{
        .{ "new Temporal.Duration(1, 2, 3, 4, 5, 6, 7, 8, 9, 10)", "P1Y2M3W4DT5H6M7.00800901S" },
        .{ "new Temporal.Duration()", "PT0S" },
        .{ "new Temporal.Duration(undefined, -1)", "-P1M" },
        .{ "Temporal.Duration()", "TypeError" },
        .{ "new Temporal.Duration(1.5)", "RangeError" },
        .{ "new Temporal.Duration(1, -1)", "RangeError" },
        .{ "new Temporal.Duration(Infinity)", "RangeError" },
        .{ "new Temporal.Duration(4294967296)", "RangeError" },
        .{ "new Temporal.Duration(0, 0, 0, 0, 0, 0, 9007199254740992)", "RangeError" },
        .{ "new Temporal.Duration(0, 0, 0, 0, 0, 0, 0, 1e300)", "RangeError" },
        .{ "Object.is(new Temporal.Duration(-0).years, 0)", "true" },
        .{ "Temporal.Duration.from('PT1.5H').minutes", "30" },
        .{ "Temporal.Duration.from({ hours: '2', nanoseconds: 1 })", "PT2H0.000000001S" },
        .{ "Temporal.Duration.from({ hour: 2 })", "TypeError" },
        .{ "Temporal.Duration.from(5)", "TypeError" },
        .{ "Temporal.Duration.from('1h')", "RangeError" },
        .{ "Temporal.Duration.from('P1D').with({ hours: 3 })", "P1DT3H" },
        .{ "Temporal.Duration.from('P1D').with({ hours: -3 })", "RangeError" },
        .{ "Temporal.Duration.from('-P1D').sign", "-1" },
        .{ "Temporal.Duration.from('P0D').blank", "true" },
        .{ "Temporal.Duration.from('-P1DT2H').abs()", "P1DT2H" },
        .{ "Temporal.Duration.from('P1DT2H').negated()", "-P1DT2H" },
        .{ "Object.is(new Temporal.Duration(1).negated().days, 0)", "true" },
        .{ "Temporal.Duration.from('PT1S') < 1", "TypeError" },
        .{ "Object.prototype.toString.call(Temporal) + Object.prototype.toString.call(new Temporal.Duration())", "[object Temporal][object Temporal.Duration]" },
        .{ "structuredClone(new Temporal.Duration())", "DataCloneError" },
    });
}

test "Temporal.Duration: arithmetic" {
    try expectAll(.{}, &.{
        .{ "Temporal.Duration.from('PT50M').add('PT20M')", "PT70M" },
        .{ "Temporal.Duration.from('PT1H50M').add({ minutes: 20 })", "PT2H10M" },
        .{ "Temporal.Duration.from('P1D').subtract('PT1H')", "PT23H" },
        .{ "Temporal.Duration.from('P1M').add('PT1H')", "RangeError" },
        .{ "Temporal.Duration.from({ seconds: 9007199254740991 }).add('PT1S')", "RangeError" },
        .{ "Temporal.Duration.compare('PT60M', 'PT1H')", "0" },
        .{ "Temporal.Duration.compare('PT1H', 'P1D')", "-1" },
        .{ "Temporal.Duration.compare('P1M', 'P1M')", "0" },
        .{ "Temporal.Duration.compare('P1M', 'P1D')", "RangeError" },
        .{ "Temporal.Duration.from('PT130M').round({ largestUnit: 'hours' })", "PT2H10M" },
        .{ "Temporal.Duration.from('PT2H29M').round('hour')", "PT2H" },
        .{ "Temporal.Duration.from('PT2H30M').round('hour')", "PT3H" },
        .{ "Temporal.Duration.from('PT2H30M').round({ smallestUnit: 'hour', roundingMode: 'halfEven' })", "PT2H" },
        .{ "Temporal.Duration.from('PT47H').round({ largestUnit: 'day', smallestUnit: 'minute' })", "P1DT23H" },
        .{ "Temporal.Duration.from('P1DT13H').round('day')", "P2D" },
        .{ "Temporal.Duration.from('PT17S').round({ smallestUnit: 'second', roundingIncrement: 15 })", "PT15S" },
        .{ "Temporal.Duration.from('PT17S').round({ smallestUnit: 'second', roundingIncrement: 7 })", "RangeError" },
        .{ "Temporal.Duration.from('PT17S').round({ smallestUnit: 'second', roundingIncrement: 60 })", "RangeError" },
        .{ "Temporal.Duration.from('PT17S').round({ smallestUnit: 'hour', largestUnit: 'second' })", "RangeError" },
        .{ "Temporal.Duration.from('PT17S').round({})", "RangeError" },
        .{ "Temporal.Duration.from('PT17S').round()", "TypeError" },
        .{ "Temporal.Duration.from('PT17S').round('week')", "RangeError" },
        .{ "Temporal.Duration.from('PT90M').total('hour')", "1.5" },
        .{ "Temporal.Duration.from('PT1H').total({ unit: 'days' }) === 1 / 24", "true" },
        .{ "Temporal.Duration.from('PT9007199254740991.999999999S').total('ns')", "RangeError" },
        .{ "Temporal.Duration.from('PT9007199254740991.999999999S').total('second')", "9007199254740992" },
        .{ "Temporal.Duration.from('PT1H').total({})", "RangeError" },
    });
}

test "Temporal.Duration: text" {
    try expectAll(.{}, &.{
        .{ "Temporal.Duration.from('PT1.23456789S').toString({ fractionalSecondDigits: 3 })", "PT1.234S" },
        .{ "Temporal.Duration.from('PT1.23456789S').toString({ smallestUnit: 'ms', roundingMode: 'ceil' })", "RangeError" },
        .{ "Temporal.Duration.from('PT1.23456789S').toString({ smallestUnit: 'milliseconds', roundingMode: 'ceil' })", "PT1.235S" },
        .{ "Temporal.Duration.from('PT59.9S').toString({ smallestUnit: 'second', roundingMode: 'ceil' })", "PT60S" },
        .{ "Temporal.Duration.from('PT1H59M59.9S').toString({ smallestUnit: 'second', roundingMode: 'ceil' })", "PT2H0S" },
        .{ "Temporal.Duration.from('PT1S').toString({ smallestUnit: 'minute' })", "RangeError" },
        .{ "Temporal.Duration.from('PT1S').toString({ fractionalSecondDigits: 10 })", "RangeError" },
        .{ "Temporal.Duration.from('PT1S').toString({ fractionalSecondDigits: '1' })", "RangeError" },
        .{ "Temporal.Duration.from('PT1S').toString(null)", "TypeError" },
        .{ "JSON.stringify({ d: Temporal.Duration.from({ milliseconds: 1500 }) })", "{\"d\":\"PT1.5S\"}" },
    });
}

test "Temporal: options are read in order, each once" {
    try evalStr(testing.allocator,
        \\const log = [];
        \\const spy = o => new Proxy(o, { get(t, k) { log.push(k); return t[k] } });
        \\const d = Temporal.Duration.from(spy({ hours: 1 }));
        \\d.round(spy({ smallestUnit: 'hour' }));
        \\d.toString(spy({}));
        \\d.total(spy({ unit: 'hour' }));
        \\const i = new Temporal.Instant(0n);
        \\i.until(i, spy({}));
        \\i.round(spy({ smallestUnit: 'hour' }));
        \\i.toString(spy({}));
        \\log.join()
    , "days,hours,microseconds,milliseconds,minutes,months,nanoseconds,seconds,weeks,years," ++
        "largestUnit,relativeTo,roundingIncrement,roundingMode,smallestUnit," ++
        "fractionalSecondDigits,roundingMode,smallestUnit,relativeTo,unit," ++
        "largestUnit,roundingIncrement,roundingMode,smallestUnit," ++
        "roundingIncrement,roundingMode,smallestUnit," ++
        "fractionalSecondDigits,roundingMode,smallestUnit,timeZone");
}

test "Temporal.Instant" {
    try expectAll(.{}, &.{
        .{ "new Temporal.Instant(-1n)", "1969-12-31T23:59:59.999999999Z" },
        .{ "new Temporal.Instant(-1n).epochMilliseconds", "-1" },
        .{ "new Temporal.Instant(-1n).epochNanoseconds", "-1" },
        .{ "new Temporal.Instant('5').epochNanoseconds", "5" },
        .{ "new Temporal.Instant(5)", "TypeError" },
        .{ "Temporal.Instant(5n)", "TypeError" },
        .{ "new Temporal.Instant(8640000000000000000000n).epochNanoseconds", "8640000000000000000000" },
        .{ "new Temporal.Instant(-8640000000000000000000n)", "-271821-04-20T00:00:00Z" },
        .{ "new Temporal.Instant(8640000000000000000001n)", "RangeError" },
        .{ "new Temporal.Instant(-(2n ** 127n))", "RangeError" },
        .{ "new Temporal.Instant(2n ** 128n)", "RangeError" },
        .{ "Temporal.Instant.fromEpochMilliseconds(1.5)", "RangeError" },
        .{ "Temporal.Instant.fromEpochMilliseconds(-1500)", "1969-12-31T23:59:58.5Z" },
        .{ "Temporal.Instant.from('2020-01-01T00:00+01:00')", "2019-12-31T23:00:00Z" },
        .{ "Temporal.Instant.from('2020-01-01T00:00+00:00:00.5[Europe/Paris]')", "2019-12-31T23:59:59.5Z" },
        .{ "Temporal.Instant.from('2020-01-01T00:00')", "RangeError" },
        .{ "Temporal.Instant.from({ toString() { return '1970-01-01T00Z' } }).epochMilliseconds", "0" },
        .{ "Temporal.Instant.from(5)", "TypeError" },
        .{ "Temporal.Instant.compare('1970-01-01T00Z', '1970-01-01T01Z')", "-1" },
        .{ "new Temporal.Instant(0n).equals('1970-01-01T01+01')", "true" },
        .{ "new Temporal.Instant(0n).add('PT1H')", "1970-01-01T01:00:00Z" },
        .{ "new Temporal.Instant(0n).subtract({ nanoseconds: 1 })", "1969-12-31T23:59:59.999999999Z" },
        .{ "new Temporal.Instant(0n).add('P1D')", "RangeError" },
        .{ "new Temporal.Instant(8640000000000000000000n).add('PT1S')", "RangeError" },
        .{ "new Date(1500).toTemporalInstant()", "1970-01-01T00:00:01.5Z" },
        .{ "new Date(NaN).toTemporalInstant()", "RangeError" },
    });
}

test "Temporal.Instant: differences, rounding and text" {
    const setup =
        \\const a = Temporal.Instant.from('1969-12-31T22:30:15.5Z'), b = Temporal.Instant.from('1970-01-01T01:00Z');
    ;
    var eng = try js.Engine.init(testing.allocator, .{});
    defer eng.deinit();
    _ = try eng.eval(setup);
    for ([_][2][]const u8{
        .{ "a.until(b)", "PT8984.5S" },
        .{ "b.until(a, { largestUnit: 'auto' })", "-PT8984.5S" },
        .{ "a.since(b, { largestUnit: 'hour' })", "-PT2H29M44.5S" },
        .{ "a.until(b, { largestUnit: 'hour', smallestUnit: 'minute', roundingMode: 'ceil' })", "PT2H30M" },
        .{ "a.since(b, { largestUnit: 'hour', smallestUnit: 'minute', roundingMode: 'ceil' })", "-PT2H29M" },
        .{ "a.since(b, { smallestUnit: 'hour', roundingMode: 'halfExpand' })", "-PT2H" },
        .{ "a.round('hour')", "1969-12-31T23:00:00Z" },
        .{ "a.round({ smallestUnit: 'minute', roundingMode: 'trunc' })", "1969-12-31T22:30:00Z" },
        .{ "a.round({ smallestUnit: 'hour', roundingIncrement: 24 })", "1970-01-01T00:00:00Z" },
        .{ "a.toString({ smallestUnit: 'minute' })", "1969-12-31T22:30Z" },
        .{ "a.toString({ fractionalSecondDigits: 0, roundingMode: 'expand' })", "1969-12-31T22:30:16Z" },
        .{ "a.toString({ fractionalSecondDigits: 2, timeZone: '-01:30' })", "1969-12-31T21:00:15.50-01:30" },
        .{ "a.toString({ timeZone: 'utc' })", "1969-12-31T22:30:15.5+00:00" },
        .{ "a.toString({ timeZone: '2020-01-01T00:00Z[+02:00]' })", "1970-01-01T00:30:15.5+02:00" },
        .{ "JSON.stringify(b)", "\"1970-01-01T01:00:00Z\"" },
    }) |case| {
        const source = try std.fmt.allocPrint(testing.allocator, "String({s})", .{case[0]});
        defer testing.allocator.free(source);
        const res = try eng.eval(source);
        try testing.expectEqualStrings(case[1], res.string.bytes);
    }
    for ([_][]const u8{
        "a.until(b, { largestUnit: 'day' })",                          "a.until(b, { largestUnit: 'second', smallestUnit: 'hour' })",
        "a.until(b, { smallestUnit: 'hour', roundingIncrement: 24 })", "a.round({})",
        "a.round('day')",                                              "a.round({ smallestUnit: 'hour', roundingIncrement: 5 })",
        "a.toString({ smallestUnit: 'hour' })",                        "a.toString({ timeZone: '+01:00:00' })",
        "a.toString({ timeZone: '2020-01-01' })",
    }) |source| {
        const wrapped = try std.fmt.allocPrint(testing.allocator, "(() => {{ try {{ {s} }} catch (e) {{ return e.name }} }})()", .{source});
        defer testing.allocator.free(wrapped);
        try testing.expectEqualStrings("RangeError", (try eng.eval(wrapped)).string.bytes);
    }
}

test "Date and Temporal: the prototype comes from new.target after the arguments were checked" {
    try evalStr(testing.allocator,
        \\const log = [];
        \\const spy = name => new Proxy(function () {}, { get(t, k) { log.push(name); return k === 'prototype' ? Array.prototype : t[k] } });
        \\const arg = { valueOf() { log.push('arg'); return 1 } };
        \\const made = [[Date, 'd'], [Temporal.Duration, 'p']].map(([c, name]) => Reflect.construct(c, [arg], spy(name)));
        \\try { Reflect.construct(Temporal.Instant, [9n ** 99n], spy('i')) } catch (e) { log.push(e.name) }
        \\log.join() + made.every(o => Object.getPrototypeOf(o) === Array.prototype) + Date.prototype.getTime.call(made[0])
    , "arg,d,arg,p,RangeErrortrue1");
}

test "Temporal: running out of memory leaves the engine usable" {
    try testing.checkAllAllocationFailures(testing.allocator, struct {
        fn run(allocator: std.mem.Allocator) !void {
            var eng = try js.Engine.init(allocator, .{});
            defer eng.deinit();
            _ = try eng.eval("Temporal.Instant.from('2020-01-01T00Z').until(new Temporal.Instant(0n)).toString()");
        }
    }.run, .{});
}

test "Temporal: long texts are charged" {
    var eng = try js.Engine.init(testing.allocator, .{ .max_instructions = 20_000 });
    defer eng.deinit();
    try testing.expectError(error.InstructionLimitExceeded, eng.eval(
        \\const s = 'P' + '1'.repeat(1000000);
        \\for (let i = 0; i < 100; i++) try { Temporal.Duration.from(s) } catch {}
    ));
}
