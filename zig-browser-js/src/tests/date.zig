const std = @import("std");
const js = @import("../root.zig");
const support = @import("support.zig");

const testing = std.testing;
const evalStr = support.evalStr;

/// The text of each expression, or the name of the error that it throws.
pub fn expectAll(limits: js.Limits, cases: []const [2][]const u8) !void {
    var eng = try js.Engine.init(testing.allocator, limits);
    defer eng.deinit();
    for (cases) |case| {
        errdefer std.debug.print("in {s}\n", .{case[0]});
        const wrapped = try std.fmt.allocPrint(testing.allocator, "(() => {{ try {{ return String({s}) }} catch (e) {{ return e.name }} }})()", .{case[0]});
        defer testing.allocator.free(wrapped);
        const res = try eng.eval(wrapped);
        try testing.expect(res == .string);
        try testing.expectEqualStrings(case[1], res.string.bytes);
    }
}

test "Date: constructor and clock" {
    try expectAll(.{ .initial_now_ms = 1_600_000_000_123 }, &.{
        .{ "new Date().getTime()", "1600000000123" },
        .{ "Date()", "Sun Sep 13 2020 12:26:40 GMT+0000 (Coordinated Universal Time)" },
        .{ "typeof Date(0)", "string" },
        .{ "new Date(2020, 1, 30).toISOString()", "2020-03-01T00:00:00.000Z" },
        .{ "new Date(99, 0).getFullYear()", "1999" },
        .{ "new Date(1e3, 0, 1, 24, 60, 60, 1000).toISOString()", "1000-01-02T01:01:01.000Z" },
        .{ "new Date(8.64e15 + 1)", "Invalid Date" },
        .{ "new Date(1.9).getTime() + new Date(-1.9).getTime()", "0" },
        .{ "1 / new Date(-0).getTime()", "Infinity" },
        .{ "new Date(new Date(5)).getTime()", "5" },
        .{ "new Date({ valueOf() { return 7 } }).getTime()", "7" },
        .{ "new Date({ toString() { return '1970-01-02' }, valueOf() { return {} } }).getTime()", "86400000" },
        .{ "new Date(1n)", "TypeError" },
        .{ "new Date(Symbol())", "TypeError" },
        .{ "Date.UTC(2020)", "1577836800000" },
        .{ "Date.UTC()", "NaN" },
        .{ "Date.UTC(1970, 0, 1, 0, 0, 0, NaN)", "NaN" },
        .{ "Date.UTC(275760, 8, 13, 0, 0, 0, 1)", "NaN" },
        .{ "Date.UTC(1970, 0, 100000001, 0, 0, 0, -1)", "8639999999999999" },
        .{ "Date.UTC(1e308, 1e308, -1e308)", "NaN" },
        .{ "Date.length + Date.name + Date.UTC.length", "7Date7" },
    });
}

test "Date: subclasses, tags and copies" {
    try evalStr(testing.allocator,
        \\class D extends Date { twice() { return 2 * this } }
        \\const d = new D(4);
        \\const c = structuredClone([d, d]);
        \\[d.twice(), d instanceof D, Object.prototype.toString.call(d), c[0] !== d && c[0] === c[1],
        \\ c[0] instanceof Date, +c[0], Object.prototype.toString.call(Date.prototype)].join()
    , "8,true,[object Date],true,true,4,[object Object]");
}

test "Date: getters and setters" {
    try expectAll(.{}, &.{
        .{ "(d => [d.getFullYear(), d.getMonth(), d.getDate(), d.getDay(), d.getHours(), d.getMinutes(), d.getSeconds(), d.getMilliseconds()])(new Date(-1))", "1969,11,31,3,23,59,59,999" },
        .{ "(d => [d.getUTCFullYear(), d.getUTCDay(), d.getYear(), d.getTimezoneOffset()])(new Date(-1))", "1969,3,69,0" },
        .{ "new Date(NaN).getDay() + '' + new Date(NaN).getMonth()", "NaNNaN" },
        .{ "new Date(0).setMonth(13)", "34214400000" },
        .{ "new Date(0).setMonth(1, 29)", "5097600000" },
        .{ "new Date(0).setHours(1, 2, 3, 4)", "3723004" },
        .{ "new Date(5).setSeconds(1)", "1005" },
        .{ "new Date(5).setMinutes(undefined)", "NaN" },
        .{ "new Date(NaN).setFullYear(1971)", "31536000000" },
        .{ "new Date(NaN).setMonth(1)", "NaN" },
        .{ "new Date(0).setYear(71)", "31536000000" },
        .{ "new Date(0).setTime(-0) === 0", "true" },
        .{ "new Date(0).setTime()", "NaN" },
        .{ "new Date(0).setDate(1e300)", "NaN" },
        .{ "Date.prototype.setHours.length + '' + Date.prototype.setUTCFullYear.length + Date.prototype.setDate.length", "431" },
        .{ "Date.prototype.getTime.call({})", "TypeError" },
        .{ "Date.prototype.getTime()", "TypeError" },
    });
}

test "Date: a setter works on the time from before its arguments were converted" {
    try evalStr(testing.allocator,
        \\const d = new Date(NaN), log = [];
        \\const r = d.setMinutes({ valueOf() { log.push('m'); d.setTime(0); return 1 } }, { valueOf() { log.push('s'); return 1 } });
        \\const e = new Date(0);
        \\e.setHours({ valueOf() { e.setTime(NaN); return 1 } });
        \\[log.join(''), r, +d, +e].join()
    , "ms,NaN,0,3600000");
}

test "Date: text" {
    try expectAll(.{}, &.{
        .{ "new Date(0)", "Thu Jan 01 1970 00:00:00 GMT+0000 (Coordinated Universal Time)" },
        .{ "new Date(0).toDateString()", "Thu Jan 01 1970" },
        .{ "new Date(0).toTimeString()", "00:00:00 GMT+0000 (Coordinated Universal Time)" },
        .{ "new Date(0).toUTCString()", "Thu, 01 Jan 1970 00:00:00 GMT" },
        .{ "Date.prototype.toGMTString === Date.prototype.toUTCString", "true" },
        .{ "new Date(-1e14).toDateString()", "Thu Feb 15 -1199" },
        .{ "new Date(-62e12).toUTCString()", "Tue, 19 Apr 0005 09:46:40 GMT" },
        .{ "new Date(-8.64e15).toISOString()", "-271821-04-20T00:00:00.000Z" },
        .{ "new Date(8.64e15).toISOString()", "+275760-09-13T00:00:00.000Z" },
        .{ "new Date(NaN).toISOString()", "RangeError" },
        .{ "new Date(NaN).toLocaleTimeString()", "Invalid Date" },
        .{ "new Date(0).toLocaleString()", "1/1/1970, 12:00:00 AM" },
        .{ "new Date(46800000).toLocaleTimeString()", "1:00:00 PM" },
        .{ "new Date(0).toLocaleDateString()", "1/1/1970" },
        .{ "JSON.stringify([new Date(0), new Date(NaN)])", "[\"1970-01-01T00:00:00.000Z\",null]" },
        .{ "Date.prototype.toJSON.call({ toISOString: 1 })", "TypeError" },
        .{ "new Date(0) + 1", "Thu Jan 01 1970 00:00:00 GMT+0000 (Coordinated Universal Time)1" },
        .{ "new Date(3) - 1", "2" },
        .{ "new Date(3)[Symbol.toPrimitive]('number')", "3" },
        .{ "new Date(3)[Symbol.toPrimitive]('Number')", "TypeError" },
        .{ "Date.prototype[Symbol.toPrimitive].call(1, 'number')", "TypeError" },
    });
}

test "Date.parse: the ISO format" {
    try expectAll(.{ .time_zone = .{ .offset_minutes = 60, .name = "One" } }, &.{
        .{ "Date.parse('1970')", "0" },
        .{ "Date.parse('1970-02')", "2678400000" },
        .{ "Date.parse('1970-01-01')", "0" },
        .{ "Date.parse('1970-01-01T00:00')", "-3600000" },
        .{ "Date.parse('1970-01-01T00:00Z')", "0" },
        .{ "Date.parse('1970-01-01T01:02:03.4567Z')", "3723456" },
        .{ "Date.parse('1970-01-01T00:00:00.5-01:30')", "5400500" },
        .{ "Date.parse('1970-01-01T24:00Z')", "86400000" },
        .{ "Date.parse('1970-01-01T24:01Z')", "NaN" },
        .{ "Date.parse('1970-01-01T25:00Z')", "NaN" },
        .{ "Date.parse('1970-13-01')", "NaN" },
        .{ "Date.parse('+001970-01-01')", "0" },
        .{ "Date.parse('-000000-01-01T00:00Z')", "NaN" },
        .{ "Date.parse('-000001-01-01T00:00Z')", "-62198755200000" },
        .{ "Date.parse('+275760-09-13T00:00:00.001Z')", "NaN" },
        .{ "Date.parse('')", "NaN" },
        .{ "Date.parse()", "NaN" },
    });
}

test "Date.parse: looser forms" {
    try expectAll(.{ .time_zone = .{ .offset_minutes = -90, .name = "West" } }, &.{
        .{ "new Date(0)", "Wed Dec 31 1969 22:30:00 GMT-0130 (West)" },
        .{ "new Date(0).getTimezoneOffset()", "90" },
        .{ "+new Date(1970, 0)", "5400000" },
        .{ "new Date(0).setHours(0)", "-79200000" },
        .{ "new Date(0).setUTCHours(1)", "3600000" },
        .{ "Date.parse(new Date(0))", "0" },
        .{ "Date.parse(new Date(0).toUTCString())", "0" },
        .{ "Date.parse('Jan 1 1970')", "5400000" },
        .{ "Date.parse('1 january 70 UTC')", "0" },
        .{ "Date.parse('1/2/1970 GMT')", "86400000" },
        .{ "Date.parse('1970/1/2 GMT')", "86400000" },
        .{ "Date.parse('1970-1-2 Z')", "86400000" },
        .{ "Date.parse('1970-01-01 00:00Z')", "0" },
        .{ "Date.parse('Thu, 01 Jan 1970 1:02 PM GMT')", "46920000" },
        .{ "Date.parse('Jan 1 1970 12:00 am EST')", "18000000" },
        .{ "Date.parse('Jan 1 1970 13:00 pm UTC')", "NaN" },
        .{ "Date.parse('Jan 1 1970 00:00 GMT+2')", "-7200000" },
        .{ "Date.parse('Jan 1 1970 00:00 -0130')", "5400000" },
        .{ "Date.parse('Jan 1 1970 00:00 +01:30')", "-5400000" },
        .{ "Date.parse('Jan 1 1970 (a (b) c) 00:00:01.25 UTC')", "1250" },
        .{ "Date.parse('Jan\\u00a01\\u20281970 UTC')", "0" },
        .{ "Date.parse('Jan 1 49 UTC') === Date.UTC(2049, 0)", "true" },
        .{ "Date.parse('1 UTC') === Date.UTC(2001, 0)", "true" },
        .{ "Date.parse('Jan 32 1970')", "NaN" },
        .{ "Date.parse('Jan 1 1970 foo')", "NaN" },
        .{ "Date.parse('foo1')", "NaN" },
        .{ "Date.parse('1/1/2020 0:PM 10:20:30.5 UTC')", "1577880620030" },
        .{ "Date.parse('1 2 3 4')", "NaN" },
        .{ "Date.parse('99999999999999999999')", "NaN" },
        .{ "Date.parse('((((')", "NaN" },
        .{ "Date.parse('Jan 1 1970 00:00 GMT+12345')", "NaN" },
    });
}

test "Date: running out of memory leaves the engine usable" {
    const run = struct {
        fn run(allocator: std.mem.Allocator) !void {
            var eng = try js.Engine.init(allocator, .{});
            defer eng.deinit();
            const res = try eng.eval("new Date('Jan 5 2020').toString() + JSON.stringify(new Date(0))");
            try testing.expect(res == .string);
        }
    }.run;
    try testing.checkAllAllocationFailures(testing.allocator, run, .{});
}

test "Date.parse of a long text is charged" {
    var eng = try js.Engine.init(testing.allocator, .{ .max_instructions = 20_000 });
    defer eng.deinit();
    try testing.expectError(error.InstructionLimitExceeded, eng.eval(
        \\const s = '('.repeat(1000000); for (let i = 0; i < 100; i++) Date.parse(s);
    ));
}

test "with a clock the time goes on by itself" {
    const Watch = struct {
        us: u64 = 5_500,

        fn steady(ctx: *anyopaque) u64 {
            const self: *@This() = @ptrCast(@alignCast(ctx));
            self.us += 300;
            return self.us;
        }

        fn epoch(_: *anyopaque) i64 {
            return 0;
        }
    };
    var watch: Watch = .{};
    var engine: js.Engine = try .init(std.testing.allocator, .{ .initial_now_ms = 1_000, .clock = .{ .ctx = &watch, .steady_us = Watch.steady, .epoch_ms = Watch.epoch } });
    defer engine.deinit();
    const seen = try engine.eval("var seen = []; for (var i = 0; i < 10; i++) seen.push(Date.now()); seen.join()");
    try std.testing.expectEqualStrings("1000,1000,1000,1001,1001,1001,1002,1002,1002,1003", seen.string.bytes);
    // What has passed so far no longer counts.
    engine.setNowMs(50);
    try std.testing.expectEqual(50, engine.nowMs());
    engine.advanceNowMs(7);
    try std.testing.expectEqual(57, engine.nowMs());
}
