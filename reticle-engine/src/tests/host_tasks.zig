//! What the host starts is a task with an instruction budget of its own. What script makes the host
//! do belongs to the task of that script, and jobs run only when no script is on the stack.

const std = @import("std");
const engine_mod = @import("engine");
const storage_mod = @import("storage");
const support = @import("input_support.zig");

const BrowserEngine = engine_mod.BrowserEngine;
const testing = std.testing;
const expectJs = support.expectJs;

const events_url = "https://form.example/events";
const socket_url = "wss://form.example/ws";

/// `burn` uses more than half of the budget of a task.
const max_instructions = 40_000;

const prelude =
    \\<!doctype html><html><body><form id="f"><input id="q"><button id="go" type="button">Go</button></form><script>
    \\var f = document.getElementById('f'), q = document.getElementById('q'), go = document.getElementById('go');
    \\var log = ''; function on(el, type, fn) { el.addEventListener(type, fn); }
    \\function job(s) { queueMicrotask(function() { log += s; }); }
    \\function both(s) { return function() { log += s; job(s.toLowerCase()); }; }
    \\function burn() { var x = 0; while (x < 200000) x += 1; }
    \\
;

fn openPage(comptime script: []const u8) !BrowserEngine {
    var engine = try BrowserEngine.init(testing.allocator, .{
        .viewport_width = 320,
        .viewport_height = 240,
        .limits = .{ .js = .{ .max_instructions = max_instructions } },
    });
    errdefer engine.deinit();
    for ([_][]const u8{ "/a", "/b", "/c" }) |path| {
        var buf: [64]u8 = undefined;
        try engine.addFetchRoute(.{ .url = try std.fmt.bufPrint(&buf, "https://form.example{s}", .{path}), .body = "ok", .delay_ms = 10 });
    }
    try engine.addEventSourceRoute(.{ .url = events_url });
    try engine.addWebSocketRoute(.{ .url = socket_url });
    try engine.navigateHtml(support.page_url, prelude ++ script ++ "</script></body></html>");
    return engine;
}

fn consoleCount(engine: *const BrowserEngine, text: []const u8) usize {
    const ring = engine.state.console;
    var count: usize = 0;
    for (0..ring.len()) |i| {
        if (std.mem.indexOf(u8, ring.get(i).?.message, text) != null) count += 1;
    }
    return count;
}

fn expectQuiet(engine: *const BrowserEngine) !void {
    try testing.expectEqual(@as(usize, 0), consoleCount(engine, "error"));
}

test "two burns do not fit in one task, so that the tests below tell one budget from two" {
    var engine = try openPage("");
    defer engine.deinit();
    _ = try engine.evalJs("burn()");
    try testing.expectError(error.InstructionLimitExceeded, engine.evalJs("burn(); burn()"));
}

test "whatever script makes the host dispatch spends the budget of that script" {
    for ([_][]const u8{
        "on(f, 'reset', function() {}); burn(); f.reset(); burn();",
        "on(go, 'x', function() {}); burn(); go.dispatchEvent(new Event('x')); burn();",
        "on(go, 'x', function() {}); while (true) go.dispatchEvent(new Event('x'));",
        "on(window, 'x', function() {}); while (true) window.dispatchEvent(new Event('x'));",
        "on(q, 'focus', function() {}); while (true) { q.focus(); q.blur(); }",
        "on(f, 'submit', function(e) { e.preventDefault(); }); while (true) f.requestSubmit();",
        "on(f, 'reset', function(e) { e.preventDefault(); }); while (true) f.reset();",
        "q.required = true; on(q, 'invalid', function() {}); while (true) q.checkValidity();",
        "while (true) { var c = new AbortController(); c.signal.onabort = function() {}; c.abort(); }",
        "Object.defineProperty(window, 'own', { get: function() { go.dispatchEvent(new Event('x')); return 1; } }); on(go, 'x', function() {}); while (true) own;",
        "on(go, 'x', { get handleEvent() { return function() {}; } }); while (true) go.dispatchEvent(new Event('x'));",
    }) |script| {
        var engine = try openPage("");
        defer engine.deinit();
        errdefer std.debug.print("script: {s}\n", .{script});
        try testing.expectError(error.InstructionLimitExceeded, engine.evalJs(script));
        // The next task is not affected.
        _ = try engine.evalJs("burn()");
    }
}

test "script pays for every address that it has parsed" {
    const loop = "for (var i = 0; i < 1000; i++) ";
    const before = "var a = document.createElement('img'), link = document.createElement('link'); a.src = link.href = 'x'; ";
    for ([_]struct { []const u8, bool }{
        .{ "a.id", false },
        .{ "location.href", false },
        .{ "a.src", true },
        .{ "link.href", true },
        .{ "a.src = 'y'", true },
        .{ "location.host", true },
        .{ "location.pathname", true },
    }) |case| {
        var engine = try openPage("");
        defer engine.deinit();
        errdefer std.debug.print("script: {s}\n", .{case[0]});
        const script = try std.mem.concat(testing.allocator, u8, &.{ before, loop, case[0] });
        defer testing.allocator.free(script);
        const result = engine.evalJs(script);
        if (case[1]) try testing.expectError(error.InstructionLimitExceeded, result) else _ = try result;
    }
}

test "a dispatch in a timer, a frame, a job or a listener spends the budget of its task" {
    const endless = "function endless() { while (true) go.dispatchEvent(new Event('x')); } on(go, 'x', function() {}); on(go, 'click', endless);";
    var engine = try openPage(endless);
    defer engine.deinit();
    try testing.expectError(error.InstructionLimitExceeded, support.clickId(&engine, "go"));
    _ = try engine.evalJs("setTimeout(endless, 1); setTimeout(function() { log += 'next'; }, 2); 1");
    _ = try engine.tickTimers(5);
    try testing.expectEqual(@as(usize, 1), consoleCount(&engine, "timer error: InstructionLimitExceeded"));
    try expectJs(&engine, "log", "next");
    _ = try engine.evalJs("requestAnimationFrame(endless); 1");
    _ = try engine.tickTimers(50);
    try testing.expectEqual(@as(usize, 1), consoleCount(&engine, "rAF error: InstructionLimitExceeded"));
    try testing.expectError(error.InstructionLimitExceeded, engine.evalJs("queueMicrotask(endless)"));
}

test "timers, frames, fetch results and signal timeouts that are due together have a budget each" {
    var engine = try openPage(
        \\function done(s) { return function() { burn(); log += s; }; }
        \\setTimeout(done('t'), 10); setTimeout(done('t'), 10);
        \\requestAnimationFrame(done('r')); requestAnimationFrame(done('r'));
        \\fetch('/a').then(done('f')); fetch('/b').then(done('f')); fetch('/c').then(done('f'));
        \\AbortSignal.timeout(10).onabort = done('s'); AbortSignal.timeout(10).onabort = done('s');
    );
    defer engine.deinit();
    _ = try engine.tickTimers(100);
    try expectQuiet(&engine);
    try expectJs(&engine, "log", "ssfffttrr");
}

test "events of the user and messages have a budget each" {
    var engine = try openPage(
        \\on(go, 'mousedown', function() { burn(); log += 'd'; }); on(go, 'mouseup', function() { burn(); log += 'u'; });
        \\on(go, 'click', function() { burn(); log += 'c'; });
        \\var es = new EventSource('https://form.example/events'); es.onmessage = function(e) { burn(); log += e.data; };
    );
    defer engine.deinit();
    _ = try support.clickId(&engine, "go");
    try expectJs(&engine, "log", "duc");
    _ = try engine.pushEventSourceChunk(events_url, "data: 1\n\ndata: 2\n\ndata: 3\n\n");
    try expectJs(&engine, "log", "duc123");
    try expectQuiet(&engine);
}

test "the load event and storage events of another context have a budget each" {
    var shared = storage_mod.StorageManager.init(testing.allocator, .{});
    defer shared.deinit();
    const limits = engine_mod.EngineLimits{ .js = .{ .max_instructions = max_instructions } };
    var writer = try BrowserEngine.init(testing.allocator, .{ .context_id = 1, .shared_storage = &shared, .limits = limits });
    defer writer.deinit();
    var reader = try BrowserEngine.init(testing.allocator, .{ .context_id = 2, .shared_storage = &shared, .limits = limits });
    defer reader.deinit();
    try writer.navigateHtml(support.page_url, prelude ++ "</script></body></html>");
    try reader.navigateHtml(support.page_url, prelude ++ "on(window, 'load', function() { burn(); log += 'load'; });" ++
        "on(window, 'storage', function(e) { burn(); log += e.newValue; }); burn();</script></body></html>");
    try expectJs(&reader, "log", "load");
    _ = try writer.evalJs("localStorage.setItem('k', '1'); localStorage.setItem('k', '2')");
    try testing.expectEqual(@as(usize, 2), try reader.deliverStorageEvents());
    try expectJs(&reader, "log", "load12");
    try expectQuiet(&reader);
}

test "the host is not asked whether to stop before there is a script" {
    const Host = struct {
        asked: usize = 0,

        fn isDue(ctx: *anyopaque) bool {
            const self: *@This() = @ptrCast(@alignCast(ctx));
            self.asked += 1;
            return self.asked > 3;
        }
    };
    var host: Host = .{};
    var engine = try BrowserEngine.init(testing.allocator, .{ .stop = .{ .ctx = &host, .is_due = Host.isDue } });
    defer engine.deinit();
    try testing.expectEqual(0, host.asked);
    try engine.navigateHtml(support.page_url, "<!doctype html><title>made</title>");
    try testing.expectError(error.InstructionLimitExceeded, engine.evalJs("for (;;) ;"));
    try testing.expect(host.asked > 3);
}

test "the listeners of one event share a budget" {
    var engine = try openPage("on(go, 'click', burn); on(go, 'click', burn.bind(null)); on(f, 'click', function() { log += 'outer'; });");
    defer engine.deinit();
    try testing.expectError(error.InstructionLimitExceeded, support.clickId(&engine, "go"));
    try expectJs(&engine, "log", "");
}

test "jobs run after each listener of an event of the user, and after the whole of a dispatch of script" {
    const listeners = "on(go, 'click', both('A')); on(go, 'click', both('B')); on(f, 'click', both('C'));" ++
        "function click() { go.dispatchEvent(new Event('click', { bubbles: true })); }";
    var engine = try openPage(listeners);
    defer engine.deinit();
    _ = try support.clickId(&engine, "go");
    try expectJs(&engine, "log", "AaBbCc");
    _ = try engine.evalJs("log = ''; click(); log += '|'");
    try expectJs(&engine, "log", "ABC|abc");
    _ = try engine.evalJs("log = ''; setTimeout(function() { click(); log += '|'; }, 1); 1");
    _ = try engine.tickTimers(5);
    try expectJs(&engine, "log", "ABC|abc");
    // A native function as the callback of the host is on the stack as well.
    _ = try engine.evalJs("log = ''; setTimeout(go.dispatchEvent.bind(go, new Event('click', { bubbles: true })), 1); 1");
    _ = try engine.tickTimers(5);
    try expectJs(&engine, "log", "ABCabc");
}

test "a dispatch inside a listener of the user leaves the jobs until that listener is over" {
    var engine = try openPage("on(go, 'click', function() { log += '('; go.dispatchEvent(new Event('x')); log += ')'; }); on(go, 'click', both('Z')); on(go, 'x', both('A')); on(go, 'x', both('B'));");
    defer engine.deinit();
    _ = try support.clickId(&engine, "go");
    try expectJs(&engine, "log", "(AB)abZz");
}

test "jobs run after each listener of a window event of the host, and after a dispatch on the window by script" {
    var engine = try openPage("on(window, 'load', both('A')); on(window, 'load', both('B'));");
    defer engine.deinit();
    try expectJs(&engine, "log", "AaBb");
    _ = try engine.evalJs("log = ''; window.dispatchEvent(new Event('load')); log += '|'");
    try expectJs(&engine, "log", "AB|ab");
}

test "jobs run after each listener of a signal that timed out, and after the whole of an abort by script" {
    const listen = "function listen(s) { s.onabort = both('A'); on(s, 'abort', both('B')); on(s, 'abort', both('C')); }";
    var engine = try openPage(listen ++ "listen(AbortSignal.timeout(5));");
    defer engine.deinit();
    _ = try engine.tickTimers(10);
    try expectJs(&engine, "log", "AaBbCc");
    _ = try engine.evalJs("log = ''; var c = new AbortController(); listen(c.signal); c.abort(); log += '|'");
    try expectJs(&engine, "log", "ABC|abc");
}

test "jobs run after each fetch result and each callback of a message" {
    var engine = try openPage(
        \\fetch('/a').then(both('A')).then(both('X')); fetch('/b').then(both('B'));
        \\var ws = new WebSocket('wss://form.example/ws'); ws.onmessage = both('M'); on(ws, 'message', both('N'));
    );
    defer engine.deinit();
    _ = try engine.tickTimers(20);
    try expectJs(&engine, "log", "AaXxBb");
    _ = try engine.evalJs("log = ''");
    try engine.deliverWebSocketText(socket_url, "m");
    try expectJs(&engine, "log", "MmNn");
}

test "a page survives an endless listener of a signal and an endless getter of a fetch result" {
    var engine = try openPage(
        \\AbortSignal.timeout(1).onabort = function() { while (true) {} };
        \\AbortSignal.timeout(2).onabort = function() { queueMicrotask(function() { while (true) {} }); };
        \\AbortSignal.timeout(3).onabort = both('S');
        \\fetch('/a').then(function(r) { Object.defineProperty(Object.getPrototypeOf(r), 'then', { configurable: true, get: function() { while (true) {} } }); });
        \\setTimeout(function() { fetch('/b'); fetch('/c'); }, 11); setTimeout(both('T'), 50);
    );
    defer engine.deinit();
    _ = try engine.tickTimers(60);
    try expectJs(&engine, "log", "SsTt");
    try testing.expect(consoleCount(&engine, "InstructionLimitExceeded") >= 4);
}

test "what a callback of the host still needs outlives the jobs between callbacks" {
    var engine = try BrowserEngine.init(testing.allocator, .{
        .viewport_width = 320,
        .viewport_height = 240,
        .limits = .{ .js = .{ .heap = .{ .max_heap_objects = 4000 } } },
    });
    defer engine.deinit();
    try engine.addWebSocketRoute(.{ .url = socket_url });
    try engine.navigateHtml(support.page_url, prelude ++ "</script></body></html>");
    _ = try engine.evalJs(
        \\function churn() { var n = 0; (function next() { for (var i = 0; i < 100; i++) ({ i: [i] }); if (++n < 100) queueMicrotask(next); })(); }
        \\(function() {
        \\  var s = AbortSignal.timeout(5);
        \\  s.onabort = function(e) { e.target.onabort = null; churn(); };
        \\  s.addEventListener('abort', function first(e) { e.target.removeEventListener('abort', first); churn(); });
        \\  s.addEventListener('abort', function(e) { log += e.type + e.target.aborted; });
        \\  s = null;
        \\})();
        \\(function() {
        \\  var ws = new WebSocket('wss://form.example/ws');
        \\  ws.onmessage = function(e) { e.target.onmessage = null; e.target.close(); churn(); };
        \\  ws.addEventListener('message', function(e) { log += e.type + e.data; });
        \\})();
    );
    try engine.deliverWebSocketText(socket_url, "m");
    try expectJs(&engine, "log", "messagem");
    _ = try engine.tickTimers(10);
    try expectJs(&engine, "log", "messagemaborttrue");
}

test "what ordinary pages do fits in a task" {
    var engine = try BrowserEngine.init(testing.allocator, .{});
    defer engine.deinit();
    try engine.navigateHtml(support.page_url,
        \\<!doctype html><html><body><div id="d"></div><script>
        \\var numbers = [], rows = [], html = '';
        \\for (var i = 0; i < 20000; i++) { numbers.push(i * 7919 % 10007); rows.push({ id: i, name: 'row ' + i % 977 }); }
        \\numbers.sort(function(a, b) { return a - b; });
        \\rows.sort(function(a, b) { return a.name < b.name ? -1 : a.name > b.name ? 1 : a.id - b.id; });
        \\for (var i = 0; i < 3000; i++) html += '<p>' + rows[i].name + '</p>';
        \\document.getElementById('d').innerHTML = html;
        \\for (var i = 0, n = 0; i < 500000; i++) n += i & 1;
        \\</script></body></html>
    );
    try expectQuiet(&engine);
    try expectJs(&engine, "[numbers[0], numbers[19999], rows[1].name, document.querySelectorAll('p').length, n].join()", "0,10006,row 0,3000,250000");
}

test "a page full of endless callbacks does not keep the host from its work" {
    var engine = try BrowserEngine.init(testing.allocator, .{ .limits = .{ .js = .{ .max_instructions = 400_000, .min_instructions = 2_000 } } });
    defer engine.deinit();
    try engine.navigateHtml(support.page_url,
        \\<!doctype html><html><body><script>
        \\var rounds = 0, most = 0, short = 0; function endless() { for (var own = 0;; own++) { rounds++; if (own > most) most = own; } }
        \\for (var i = 0; i < 100; i++) setTimeout(endless, 1);
        \\setTimeout(function() { short++; }, 2);
        \\</script></body></html>
    );
    _ = try engine.tickTimers(5);
    try testing.expectEqual(@as(usize, 100), consoleCount(&engine, "timer error: InstructionLimitExceeded"));
    try expectJs(&engine, "short + ',' + (most > 1000) + ',' + (rounds < 3 * most)", "1,true,true");
}

test "a script pays for what it makes the engine do with the document" {
    const setup = "<!doctype html><html><body><div id='d'></div><script>var d = document.getElementById('d'), n = 0, h = '';" ++
        "for (var i = 0; i < 500; i++) h += '<p>text</p>'; d.innerHTML = h;</script></body></html>";
    // Each round changes the document. As many instructions as these take about as long.
    inline for (.{
        .{ 1_000, "getComputedStyle(d).color" },
        .{ 10_000, "getComputedStyle(d).width" },
        .{ 200, "document.getElementById('none')" },
        .{ 500, "d.getHTML()" },
        .{ 500, "d.innerHTML" },
        .{ 200, "document.title" },
    }) |case| {
        var engine = try BrowserEngine.init(testing.allocator, .{ .limits = .{ .js = .{ .max_instructions = 200_000 } } });
        defer engine.deinit();
        try engine.navigateHtml(support.page_url, setup);
        try testing.expectError(error.InstructionLimitExceeded, engine.evalJs("for (;; n++) { d.className = 'c' + n; " ++ case[1] ++ "; }"));
        const rounds = (try engine.evalJs("n")).number;
        errdefer std.debug.print("{s}: {d} rounds\n", .{ case[1], rounds });
        try testing.expect(rounds > 0 and rounds <= 200_000 / case[0]);
    }
}

test "timers and frames that script takes back leave nothing behind" {
    var engine = try openPage("");
    defer engine.deinit();
    _ = try engine.evalJs("for (var i = 0; i < 500; i++) { clearTimeout(setTimeout(burn, 1)); cancelAnimationFrame(requestAnimationFrame(burn)); } setTimeout(both('t'), 1); 1");
    try testing.expectEqual(@as(usize, 1), engine.state.timers.entries.items.len);
    try testing.expectEqual(@as(usize, 0), engine.state.timers.raf_entries.items.len);
    _ = try engine.tickTimers(5);
    try expectJs(&engine, "log", "tt");
}
