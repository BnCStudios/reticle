//! What a page hears of rejected promises that nothing handles.

const std = @import("std");
const engine_mod = @import("engine");

const BrowserEngine = engine_mod.BrowserEngine;
const loads = engine_mod.loads;
const testing = std.testing;

const page_url = "https://site.example/page";

const muted_file =
    \\var handle = (p) => { p.catch(() => {}); }, mutedFail = async () => { alice_9120; };
    \\Promise.reject('secret'); mutedFail(); setTimeout(() => { Promise.reject('late secret'); });
;

fn load(_: ?*anyopaque, request: loads.Request) anyerror!loads.Reply {
    return if (std.mem.endsWith(u8, request.url, "muted.js")) .{ .answer = .{ .body = muted_file } } else .failed;
}

const listen =
    \\<!doctype html><script>
    \\var log = [], note = (text) => { log.push(text); }, kept = {};
    \\var after = (f) => setTimeout(f, 10);
    \\addEventListener('unhandledrejection', (e) => { note('unhandled ' + e.reason); });
    \\addEventListener('rejectionhandled', (e) => { note('handled ' + e.reason); });
    \\</script><body>
;

fn open(html: []const u8, limits: engine_mod.EngineLimits) !BrowserEngine {
    var engine = try BrowserEngine.init(testing.allocator, .{ .limits = limits, .loader = .{ .load = load } });
    errdefer engine.deinit();
    const text = try std.mem.concat(testing.allocator, u8, &.{ listen, html });
    defer testing.allocator.free(text);
    try engine.navigateHtml(page_url, text);
    return engine;
}

fn openStressed(html: []const u8) !BrowserEngine {
    var limits: engine_mod.EngineLimits = .{};
    limits.js.heap.stress = true;
    return open(html, limits);
}

fn expectLog(engine: *BrowserEngine, expected: []const u8) !void {
    try testing.expectEqualStrings(expected, (try engine.evalJs("log.splice(0).join()")).string.bytes);
}

fn logged(engine: *const BrowserEngine, text: []const u8) usize {
    const ring = engine.state.console;
    var count: usize = 0;
    for (0..ring.len()) |i| {
        if (std.mem.indexOf(u8, ring.get(i).?.message, text) != null) count += 1;
    }
    return count;
}

test "the window hears of promises that nothing handles" {
    for ([_][2][]const u8{
        .{ "Promise.reject(1); Promise.reject(2)", "unhandled 1,unhandled 2" },
        .{ "new Promise((_, reject) => setTimeout(reject, 1, 1))", "unhandled undefined" },
        .{ "(async () => { throw 1; })()", "unhandled 1" },
        .{ "Promise.reject(1).then(() => {})", "unhandled 1" },
        .{ "Promise.reject(1).catch(() => { throw 2; })", "unhandled 2" },
        .{ "Promise.all([Promise.reject(1)])", "unhandled 1" },
        .{ "queueMicrotask(() => { Promise.reject(1); })", "unhandled 1" },
        .{ "Promise.reject(1).catch(() => {})", "" },
        .{ "var p = Promise.reject(1); Promise.resolve().then(() => 0).then(() => { p.catch(() => {}); })", "" },
        .{ "(async () => { try { await Promise.reject(1); } catch { } })()", "" },
        // Handled while the window hears of the first one.
        .{ "var a = Promise.reject(1), b = Promise.reject(2); addEventListener('unhandledrejection', () => { b.catch(() => {}); }, { once: true })", "unhandled 1" },
        .{ "var p = Promise.reject(1); addEventListener('unhandledrejection', () => { p.catch(() => note('caught')); })", "unhandled 1,caught" },
        .{ "var p = Promise.reject(1); after(() => { p.catch(() => note('caught')); note('end'); })", "unhandled 1,end,caught,handled 1" },
        .{ "var p = Promise.reject(1); after(() => { p.catch(() => {}); p.catch(() => {}); })", "unhandled 1,handled 1" },
        // More rejections of a listener are a task of their own.
        .{ "Promise.reject(1); Promise.reject(2); addEventListener('unhandledrejection', () => { Promise.reject(3); }, { once: true })", "unhandled 1,unhandled 2,unhandled 3" },
        .{ "onunhandledrejection = (e) => note([e.type, e instanceof PromiseRejectionEvent, e.promise === kept.p, e.cancelable, e.bubbles, e.isTrusted, e.target === window]); kept.p = Promise.reject(1)", "unhandled 1,unhandledrejection,true,true,true,false,true,true" },
        .{ "onrejectionhandled = (e) => note([e.promise === kept.p, e.cancelable, e.isTrusted]); kept.p = Promise.reject(1); after(() => kept.p.then())", "unhandled 1,handled 1,true,false,true,unhandled 1" },
        // Before the document is complete, and after the task before.
        .{ "document.onreadystatechange = () => note(document.readyState); Promise.reject(1)", "interactive,unhandled 1,complete" },
        .{
            \\var add = (id) => { const made = document.createElement('script'); made.src = ''; made.onerror = () => note('error ' + id); document.body.append(made); };
            \\after(() => { note('timer'); Promise.reject(1); add('a'); Promise.reject(2); }); after(() => { add('b'); Promise.reject(3); });
            ,
            "timer,error a,unhandled 1,unhandled 2,error b,unhandled 3",
        },
        .{
            \\var add = (id) => { const made = document.createElement('script'); made.src = ''; made.onerror = () => note('error ' + id); document.body.append(made); };
            \\var p = Promise.reject(1); after(() => { add('a'); p.catch(() => note('caught')); add('b'); });
            ,
            "unhandled 1,caught,error a,handled 1,error b",
        },
        .{
            \\var add = (id) => { const made = document.createElement('script'); made.setAttribute('src', ''); made.addEventListener('error', () => note('error ' + id)); document.body.append(made); };
            \\requestAnimationFrame(() => { note('frame 1'); Promise.reject(1); Promise.resolve(0).then(() => note('job 1')); add(1); });
            \\requestAnimationFrame(() => { note('frame 2'); Promise.resolve(0).then(() => note('job 2')); add(2); });
            ,
            "frame 1,job 1,frame 2,job 2,error 1,unhandled 1,error 2",
        },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        const html = try std.mem.concat(testing.allocator, u8, &.{ "<script>", case[0], "</script>" });
        defer testing.allocator.free(html);
        var engine = try openStressed(html);
        defer engine.deinit();
        _ = try engine.tickTimers(20);
        try expectLog(&engine, case[1]);
    }
}

test "the console has what the page does not deal with" {
    var engine = try openStressed("<script>addEventListener('unhandledrejection', (e) => { if (e.reason === 'dealt') e.preventDefault(); });" ++
        "Promise.reject('dealt'); Promise.reject('open'); Promise.reject(new RangeError('far')); Promise.reject('caught').catch(() => {});</script>");
    defer engine.deinit();
    try expectLog(&engine, "unhandled dealt,unhandled open,unhandled RangeError: far");
    try testing.expectEqual(2, logged(&engine, "(in promise)"));
    try testing.expectEqual(1, logged(&engine, "Uncaught (in promise) open"));
    try testing.expectEqual(1, logged(&engine, "Uncaught (in promise) RangeError: far"));
}

test "nobody hears of the promises of a script with muted errors" {
    var engine = try openStressed("<script src=https://other.example/muted.js></script>" ++
        "<script>var p = Promise.reject('mine'), q = Promise.reject('other'); handle(Promise.reject('handled'));</script>");
    defer engine.deinit();
    _ = try engine.tickTimers(20);
    try expectLog(&engine, "unhandled mine,unhandled other");
    // Such a script handles it.
    _ = try engine.evalJs("handle(p); q.catch(() => {})");
    _ = try engine.tickTimers(20);
    try expectLog(&engine, "handled other");
    try testing.expectEqual(0, logged(&engine, "secret"));
}

test "script makes a PromiseRejectionEvent" {
    var engine = try openStressed("<script>var p = Promise.resolve(), make = (...all) => { try { return new PromiseRejectionEvent(...all); } catch (e) { return e.name; } };</script>");
    defer engine.deinit();
    for ([_][2][]const u8{
        .{ "const e = make('x', { promise: p, reason: 7, bubbles: true, cancelable: true }); [e.type, e.promise === p, e.reason, e.bubbles, e.cancelable, e.isTrusted, e instanceof Event].join()", "x,true,7,true,true,false,true" },
        .{ "const f = make('x', { promise: p }); [f.reason, f.bubbles, f.cancelable, Object.prototype.toString.call(f)].join()", ",false,false,[object PromiseRejectionEvent]" },
        .{ "[make('x'), make('x', {}), make('x', { promise: 1 }), make('x', null), make()].join()", "TypeError,TypeError,[object PromiseRejectionEvent],TypeError,TypeError" },
        .{ "var kind; try { PromiseRejectionEvent('x', { promise: p }); } catch (e) { kind = e.name; } kind", "TypeError" },
        .{ "var seen; addEventListener('x', (e) => { seen = e.reason; }, { once: true }); dispatchEvent(make('x', { promise: p, reason: 'sent' })); seen", "sent" },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        try testing.expectEqualStrings(case[1], (try engine.evalJs(case[0])).string.bytes);
    }
}

test "handled promises take no room from the others" {
    var engine = try open("<script>for (let i = 0; i < 1000; i++) Promise.reject(i).catch(() => {}); Promise.reject('last');</script>", .{});
    defer engine.deinit();
    try expectLog(&engine, "unhandled last");
    // Those that found no room are counted.
    _ = try engine.evalJs("for (let i = 0; i < 1000; i++) Promise.reject(i)");
    try testing.expectEqual(1, logged(&engine, "does not hear of 744"));
    _ = try engine.tickTimers(0);
    try testing.expectEqual(256, (try engine.evalJs("log.splice(0).length")).number);
}

test "a page that only rejects does not hold the engine" {
    var limits: engine_mod.EngineLimits = .{};
    limits.js.max_instructions = 200_000;
    var engine = try open("<script>addEventListener('unhandledrejection', () => { Promise.reject('more'); });</script>", limits);
    defer engine.deinit();
    _ = try engine.evalJs("Promise.reject('first')");
    const fired = try engine.tickTimers(0);
    try testing.expectEqual(engine.state.timers.max_fires_per_tick, fired);

    // The listeners of one task have one budget, and the page goes on after it.
    try engine.navigateHtml(page_url, listen ++ "<script>var runs = 0; addEventListener('unhandledrejection', () => { runs++; for (let i = 0; i < 10000; i++); }); for (let i = 0; i < 100; i++) (kept[i] = Promise.reject(i));</script>");
    const runs = (try engine.evalJs("runs")).number;
    try testing.expect(runs > 1 and runs < 20);
    _ = try engine.evalJs("log = []; kept[99].catch(() => {})");
    _ = try engine.tickTimers(0);
    try expectLog(&engine, "handled 99");
}

test "tasks that wait have a limit, and go with their document" {
    var engine = try open("", .{});
    defer engine.deinit();
    for (0..20) |_| _ = try engine.evalJs("for (let i = 0; i < 250; i++) Promise.reject(i)");
    try testing.expectEqual(4096, engine.state.bridge.rejections.waiting().len);
    try testing.expect(logged(&engine, "does not hear of") > 0);
    _ = try engine.tickTimers(0);
    try testing.expectEqual(0, engine.state.bridge.rejections.waiting().len);
    try testing.expectEqual(4096, (try engine.evalJs("log.splice(0).length")).number);

    _ = try engine.evalJs("Promise.reject('old')");
    try engine.navigateHtml(page_url, listen);
    try testing.expectEqual(0, engine.state.bridge.rejections.waiting().len);
    _ = try engine.tickTimers(0);
    try expectLog(&engine, "");
}

test "the page goes on when there was no memory to tell of a rejection" {
    var fail_at: usize = 0;
    while (true) : (fail_at += 1) {
        var failing: testing.FailingAllocator = .init(testing.allocator, .{});
        var engine = try BrowserEngine.init(failing.allocator(), .{});
        defer engine.deinit();
        try engine.navigateHtml(page_url, listen);
        failing.fail_index = failing.alloc_index + fail_at;
        const outcome = scenario(&engine);
        const has_failed = failing.has_induced_failure;
        failing.fail_index = std.math.maxInt(usize);
        if (outcome) |_| {} else |err| try testing.expectEqual(error.OutOfMemory, err);
        _ = try engine.tickTimers(20);
        _ = try engine.evalJs("log = []; Promise.reject('next')");
        _ = try engine.tickTimers(0);
        try testing.expect(std.mem.endsWith(u8, (try engine.evalJs("log.join()")).string.bytes, "unhandled next"));
        if (!has_failed) break;
    }
}

fn scenario(engine: *BrowserEngine) !void {
    _ = try engine.evalJs("var p = Promise.reject(1); after(() => { p.catch(() => {}); })");
    _ = try engine.tickTimers(20);
}
