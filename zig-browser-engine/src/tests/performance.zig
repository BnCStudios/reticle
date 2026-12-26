const std = @import("std");
const engine_mod = @import("engine");

const BrowserEngine = engine_mod.BrowserEngine;
const testing = std.testing;

/// A clock whose time passes when somebody looks.
const Watch = struct {
    us: u64 = 7_777,
    step_us: u64 = 0,
    epoch_ms: i64 = 1_800_000_000_000,

    fn clock(self: *Watch) engine_mod.Clock {
        return .{ .ctx = self, .steady_us = steady, .epoch_ms = epoch };
    }

    fn pass(self: *Watch, ms: u32) void {
        self.us += ms * std.time.us_per_ms;
        self.epoch_ms += ms;
    }

    fn steady(ctx: *anyopaque) u64 {
        const self: *Watch = @ptrCast(@alignCast(ctx));
        self.us += self.step_us;
        return self.us;
    }

    fn epoch(ctx: *anyopaque) i64 {
        const self: *Watch = @ptrCast(@alignCast(ctx));
        return self.epoch_ms;
    }
};

const page = "<!doctype html><p>x</p>";

fn expectText(engine: *BrowserEngine, expected: []const u8, source: []const u8) !void {
    const script = try std.fmt.allocPrint(testing.allocator, "String((function () {{ try {{ return {s}; }} catch (e) {{ return e.name; }} }})())", .{source});
    defer testing.allocator.free(script);
    errdefer std.debug.print("{s}\n", .{source});
    try testing.expectEqualStrings(expected, (try engine.evalJs(script)).string.bytes);
}

test "a real clock goes on while a script runs" {
    var watch: Watch = .{ .step_us = 100 };
    var engine = try BrowserEngine.init(testing.allocator, .{ .clock = watch.clock(), .limits = .{ .js = .{} } });
    defer engine.deinit();
    try engine.navigateHtml("https://clock.example/", page);
    try expectText(&engine, "true", "(function () { var from = Date.now(), at = from, last = from; while (at - from < 20) { at = Date.now(); if (at < last) return false; last = at; } return at - from === 20 && new Date() - from >= 20; })()");
    try expectText(&engine, "true", "(function () { var from = performance.now(); while (performance.now() - from < 20) {} return performance.now() - from < 25; })()");

    // When it does not go on, the script ends like any other that never does.
    watch.step_us = 0;
    try testing.expectError(error.InstructionLimitExceeded, engine.evalJs("var from = Date.now(); while (Date.now() - from < 20) {}"));
}

test "without a clock no time passes while a script runs" {
    var engine = try BrowserEngine.init(testing.allocator, .{});
    defer engine.deinit();
    try engine.navigateHtml("https://clock.example/", page);
    _ = try engine.tickTimers(25);
    try std.Io.sleep(testing.io, .fromMilliseconds(3), .awake);
    try expectText(&engine, "1700000000025,25,true", "(function () { var from = Date.now(), at = performance.now(), sum = 0; for (var i = 0; i < 20000; i++) sum += i; return [from, at, Date.now() === from && performance.now() === at && performance.mark('m').startTime === at]; })()");
    try std.Io.sleep(testing.io, .fromMilliseconds(3), .awake);
    _ = try engine.tickTimers(0);
    try expectText(&engine, "1700000000025,25", "[Date.now(), performance.now()]");
}

test "timers are due by the real clock" {
    var watch: Watch = .{};
    var engine = try BrowserEngine.init(testing.allocator, .{ .clock = watch.clock() });
    defer engine.deinit();
    try engine.navigateHtml("https://clock.example/", page);
    try expectText(&engine, "1800000000000,1800000000000,0", "[Date.now(), performance.timeOrigin, performance.now()]");

    watch.pass(30);
    _ = try engine.evalJs("var from = Date.now(), fired = []; setTimeout(function () { fired.push(Date.now() - from, performance.now()); setTimeout(function () { fired.push(Date.now() - from); }, 50); }, 100);");
    watch.pass(99);
    try testing.expectEqual(0, try engine.tickTimers(0));
    watch.pass(11);
    try testing.expectEqual(1, try engine.tickTimers(0));
    // The second one waits from when it was made, not from when the first one was due.
    watch.pass(49);
    try testing.expectEqual(0, try engine.tickTimers(0));
    watch.pass(1);
    try testing.expectEqual(1, try engine.tickTimers(0));
    try expectText(&engine, "110,140,160", "fired");

    // Set back a little it waits; an hour is what the user wants.
    watch.epoch_ms -= 500;
    _ = try engine.tickTimers(0);
    try expectText(&engine, "1800000000190", "Date.now()");
    watch.epoch_ms -= 3_600_000;
    _ = try engine.tickTimers(0);
    try expectText(&engine, "1799996399690,190", "[Date.now(), performance.now()]");

    // The next document begins now.
    watch.pass(10);
    try engine.navigateHtml("https://clock.example/next", page);
    watch.us += 1_250;
    try expectText(&engine, "1799996399700,1.2", "[performance.timeOrigin, performance.now()]");

    // It takes the time that the user has set by then, without a tick between.
    watch.epoch_ms += 7_200_000;
    try engine.navigateHtml("https://clock.example/last", "<!doctype html><script>var began = Date.now();</script>");
    try expectText(&engine, "1800003599700,1800003599700", "[began, performance.timeOrigin]");
}

test "performance has marks and measures" {
    var engine = try BrowserEngine.init(testing.allocator, .{});
    defer engine.deinit();
    try engine.navigateHtml("https://clock.example/", page);
    _ = try engine.tickTimers(40);
    const cases = [_][2][]const u8{
        .{ "1700000000000,40,true", "[performance.timeOrigin, performance.now(), window.performance === performance]" },
        .{ "a,mark,40,0,", "(function (m) { return [m.name, m.entryType, m.startTime, m.duration, m.detail]; })(performance.mark('a'))" },
        .{ "true,true,true", "[performance.mark('b', {startTime: 12.5, detail: {x: 1}}) instanceof PerformanceMark, performance.getEntriesByName('b')[0] instanceof PerformanceEntry, performance.getEntriesByName('b')[0].detail.x === 1]" },
        .{ "b,a", "performance.getEntries().map(function (e) { return e.name; })" },
        .{ "12.5,27.5", "(function (m) { return [m.startTime, m.duration]; })(performance.measure('m', 'b', 'a'))" },
        .{ "0,40", "(function (m) { return [m.startTime, m.duration]; })(performance.measure('m'))" },
        .{ "0,40", "(function (m) { return [m.startTime, m.duration]; })(performance.measure('m', 'navigationStart'))" },
        .{ "5,7,d", "(function (m) { return [m.startTime, m.duration, m.detail]; })(performance.measure('o', {start: 5, duration: 7, detail: 'd'}))" },
        .{ "10,2.5", "(function (m) { return [m.startTime, m.duration]; })(performance.measure('o', {end: 'b', duration: 2.5}))" },
        .{ "0,12.5", "(function (m) { return [m.startTime, m.duration]; })(performance.measure('o', {}, 'b'))" },
        .{ "m,m,o,o,o,m", "performance.getEntriesByType('measure').map(function (e) { return e.name; }).sort(function () { return 0; }).slice(0, 2).concat(performance.getEntriesByName('o', 'measure').map(function (e) { return e.name; }), performance.getEntriesByName('m')[2].name)" },
        .{ "0", "performance.getEntriesByName('o', 'mark').length + performance.getEntriesByType('paint').length" },
        .{ "{\"name\":\"b\",\"entryType\":\"mark\",\"startTime\":12.5,\"duration\":0,\"detail\":{\"x\":1}}", "JSON.stringify(performance.getEntriesByName('b')[0])" },
        .{ "{\"timeOrigin\":1700000000000}", "JSON.stringify(performance)" },
        .{ "SyntaxError", "performance.measure('x', 'none')" },
        .{ "SyntaxError", "performance.mark('fetchStart')" },
        .{ "InvalidAccessError", "performance.measure('x', 'fetchStart')" },
        .{ "TypeError", "performance.mark()" },
        .{ "TypeError", "performance.mark('x', {startTime: -1})" },
        .{ "TypeError", "performance.mark('x', {startTime: NaN})" },
        .{ "TypeError", "performance.mark('x', 5)" },
        .{ "TypeError", "performance.measure('x', {detail: 1})" },
        .{ "TypeError", "performance.measure('x', {start: 1}, 'a')" },
        .{ "TypeError", "performance.measure('x', {start: 1, end: 2, duration: 1})" },
        .{ "TypeError", "performance.now.call({})" },
        .{ "TypeError", "new PerformanceMeasure()" },
        .{ "TypeError", "PerformanceMark('x')" },
        .{ "DataCloneError", "performance.mark('x', {detail: function () {}})" },
        .{ "n,8,8", "(function (count) { var m = new PerformanceMark('n', {startTime: 8}); return [m.name, m.startTime, performance.getEntries().length]; })()" },
        .{ "[object Performance] [object PerformanceMark]", "String(performance) + ' ' + performance.getEntriesByName('a')[0]" },
        .{ "b", "(performance.clearMarks('a'), performance.getEntriesByType('mark').map(function (e) { return e.name; }))" },
        .{ "b", "(performance.clearMeasures(), performance.getEntries().map(function (e) { return e.name; }))" },
        .{ "0", "(performance.clearMarks(), performance.getEntries().length)" },
    };
    for (cases) |case| try expectText(&engine, case[0], case[1]);
}

test "marks stay when memory is collected, and end at the limits" {
    var engine = try BrowserEngine.init(testing.allocator, .{ .limits = .{ .js = .{ .heap = .{ .stress = true } } } });
    defer engine.deinit();
    try engine.navigateHtml("https://clock.example/", page);
    try expectText(&engine, "49,done", "(function () { for (var i = 0; i < 50; i++) performance.mark('m' + i, {detail: {i: i}}); var all = performance.getEntries(); return [all[49].detail.i, 'done']; })()");
    try testing.expectError(error.InstructionLimitExceeded, engine.evalJs("for (;;) performance.measure('x', 'm0');"));
}

fn markingScenario(allocator: std.mem.Allocator) !void {
    var engine = try BrowserEngine.init(allocator, .{});
    defer engine.deinit();
    _ = try engine.evalJs("performance.mark('a', {detail: [1]}); performance.measure('b', 'a'); performance.getEntries();");
}

test "performance without memory" {
    try testing.checkAllAllocationFailures(testing.allocator, markingScenario, .{});
}
