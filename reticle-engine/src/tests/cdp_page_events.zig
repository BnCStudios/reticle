//! What a client hears of the scripts of a page, and its search in the document.

const std = @import("std");
const engine_mod = @import("engine");
const Client = @import("cdp_client.zig").Client;

const testing = std.testing;

/// Each `consoleAPICalled` and `exceptionThrown` as a line.
fn told(c: *Client) ![]const u8 {
    const a = c.arena.allocator();
    var out: std.ArrayList(u8) = .empty;
    while (c.engine.popDevToolsEvent()) |event| {
        defer c.engine.state.allocator.free(event);
        const root = (try std.json.parseFromSliceLeaky(std.json.Value, a, event, .{ .allocate = .alloc_always })).object;
        const params = root.get("params").?.object;
        if (params.get("args")) |args| {
            try testing.expectEqual(@as(i64, @intCast(c.engine.state.bridge.context.number)), params.get("executionContextId").?.integer);
            try out.print(a, "{s}:", .{params.get("type").?.string});
            for (args.array.items) |arg| try out.print(a, " {s}", .{textOf(arg.object)});
        } else if (params.get("exceptionDetails")) |details| {
            try out.print(a, "{s} {s} at {s}", .{ details.object.get("text").?.string, textOf(details.object.get("exception").?.object), details.object.get("url").?.string });
        } else continue;
        try out.append(a, '\n');
    }
    return out.items;
}

fn textOf(val: std.json.ObjectMap) []const u8 {
    if (val.get("description")) |text| return text.string;
    if (val.get("value")) |own| if (own == .string) return own.string;
    return val.get("type").?.string;
}

fn expectTold(c: *Client, script: []const u8, expected: []const u8) !void {
    errdefer std.debug.print("for {s}\n", .{script});
    _ = try c.engine.evalJs(script);
    try testing.expectEqualStrings(expected, try told(c));
}

const url = "https://site.example/";

test "a client hears what the page says to its console" {
    for ([_]bool{ false, true }) |stress| {
        var c: Client = try .init(.{ .limits = .{ .js = .{ .heap = .{ .stress = stress } } } });
        defer c.deinit();
        try c.engine.navigateHtml(url, "<!doctype html><p id=p>x</p><script>console.log('before')</script>");
        _ = try c.send("Runtime.enable");
        _ = try told(&c);
        try expectTold(&c, "console.log('a', 1, { b: 2 }, [1, 2], p, undefined, Symbol('s'), Object.create(null)); console.log()", "log: a 1 Object Array(2) p#p undefined Symbol(s) Object\nlog:\n");
        try expectTold(&c, "console.debug(1); console.info(2); console.warn(3); console.error(new TypeError('t')); console.dir(4); console.dirxml(5); console.table([6]); console.trace(); console.clear()", "debug: 1\ninfo: 2\nwarning: 3\nerror: TypeError: t\ndir: 4\ndirxml: 5\ntable: Array(1)\ntrace: console.trace\nclear:\n");
        try expectTold(&c, "console.group('g'); console.groupCollapsed(); console.groupEnd(); console.assert(true, 'no'); console.assert(0, 'yes', 1); console.assert(); console.profile(); console.profileEnd(); console.timeStamp()", "startGroup: g\nstartGroupCollapsed: console.groupCollapsed\nendGroup: console.groupEnd\nassert: yes 1\nassert: console.assert\n");
        try expectTold(&c, "console.count(); console.count('x'); console.count('x'); console.countReset('x'); console.count('x'); console.countReset('y')", "count: default: 1\ncount: x: 1\ncount: x: 2\ncount: x: 1\nwarning: Count for 'y' does not exist\n");
        try expectTold(&c, "console.time('t'); console.time('t'); console.timeLog('t', 'more', 7); console.timeEnd('t'); console.timeEnd('t')", "warning: Timer 't' already exists\nlog: t: 0 ms more 7\ntimeEnd: t: 0 ms\nwarning: Timer 't' does not exist\n");
        // The log of the host has the texts, also for what has none.
        const ring = c.engine.consoleRing();
        try testing.expectEqualStrings("before", ring.get(0).?.message);
        try testing.expectEqualStrings("a 1 [object Object] 1,2 [object HTMLParagraphElement] undefined Symbol(s) [object Object]", ring.get(1).?.message);
        _ = try c.send("Runtime.disable");
        try expectTold(&c, "console.log(1)", "");
    }
}

test "a client hears of exceptions that nothing caught" {
    for ([_]bool{ false, true }) |stress| {
        var c: Client = try .init(.{ .limits = .{ .js = .{ .heap = .{ .stress = stress } } } });
        defer c.deinit();
        _ = try c.send("Runtime.enable");
        try c.engine.navigateHtml(url, "<!doctype html><script>addEventListener('error', e => { [1].map(x => ({ x })); if (e.message.includes('mine')) e.preventDefault() }); throw new RangeError('far')</script><script>throw 'text'</script><script>throw new Error('mine')</script><script>(</script><script>setTimeout(() => nowhere(), 1)</script>");
        _ = try c.engine.tickTimers(5);
        try testing.expectEqualStrings("Uncaught RangeError: far at " ++ url ++ "\nUncaught text at " ++ url ++ "\nUncaught SyntaxError: Unexpected end of input at " ++ url ++ "\nUncaught ReferenceError: nowhere is not defined at " ++ url ++ "\n", try told(&c));
        _ = try c.engine.evalJs("Promise.reject(new Error('lost')); Promise.reject(1).catch(() => {})");
        _ = try c.engine.tickTimers(5);
        try testing.expectEqualStrings("Uncaught (in promise) Error: lost at " ++ url ++ "\n", try told(&c));
    }
}

test "a page that talks without end only pushes out what it said" {
    var c: Client = try .init(.{});
    defer c.deinit();
    try c.engine.navigateHtml(url, "<!doctype html>");
    _ = try c.send("Runtime.enable");
    _ = try told(&c);
    _ = try c.engine.evalJs("for (let i = 0; i < 2000; i++) { console.log({ i }); console.count(i) } console.log('x'.repeat(3e6))");
    try testing.expect(c.engine.state.devtools.events.len() <= c.engine.state.devtools.events.max_events);
    const said = try told(&c);
    try testing.expect(std.mem.endsWith(u8, said, "log: Object\n"));
    try expectTold(&c, "console.log('on')", "log: on\n");
}

test "a search finds names, attributes, texts and selectors" {
    var c: Client = try .init(.{});
    defer c.deinit();
    try c.engine.navigateHtml(url, "<!doctype html><body><main id=one><a class=link href=/Main>go</a><b>Main text</b><!--main--></main><p class=x>y</p>");
    const id = struct {
        fn of(client: *Client, selector: []const u8) !u64 {
            return client.engine.state.devtools.numberOf((try client.engine.dom().querySelector(client.arena.allocator(), selector)).?);
        }
    }.of;
    const a = c.arena.allocator();
    try c.expect("DOM.performSearch {\"query\":\" main \"}", "\"result\":{\"searchId\":\"search-1\",\"resultCount\":4}");
    const text = c.engine.dom().get((try c.engine.dom().querySelector(a, "b")).?).?;
    try c.expect("DOM.getSearchResults {\"searchId\":\"search-1\",\"fromIndex\":0,\"toIndex\":4}", try std.fmt.allocPrint(a, "\"result\":{{\"nodeIds\":[{d},{d},{d},{d}]}}", .{ try id(&c, "main"), try id(&c, "a"), c.engine.state.devtools.numberOf(text.first_child), c.engine.state.devtools.numberOf(text.next_sibling) }));
    for ([_]struct { []const u8, []const u8 }{ .{ "<main>", "main" }, .{ "p.x", "p" }, .{ "\\\"link\\\"", "a" }, .{ "#one > b", "b" } }, 2..) |case, n| {
        try c.expect(try std.fmt.allocPrint(a, "DOM.performSearch {{\"query\":\"{s}\"}}", .{case[0]}), try std.fmt.allocPrint(a, "\"result\":{{\"searchId\":\"search-{d}\",\"resultCount\":1}}", .{n}));
        try c.expect(try std.fmt.allocPrint(a, "DOM.getSearchResults {{\"searchId\":\"search-{d}\",\"fromIndex\":0,\"toIndex\":1}}", .{n}), try std.fmt.allocPrint(a, "\"result\":{{\"nodeIds\":[{d}]}}", .{try id(&c, case[1])}));
    }
    const range = "\"error\":{\"code\":-32000,\"message\":\"Invalid search result range\"}";
    for ([_][]const u8{ "0,\"toIndex\":5", "1,\"toIndex\":1", "-1,\"toIndex\":1", "0" }) |part| try c.expect(try std.fmt.allocPrint(a, "DOM.getSearchResults {{\"searchId\":\"search-1\",\"fromIndex\":{s}}}", .{part}), range);
    try c.expect("DOM.discardSearchResults {\"searchId\":\"search-1\"}", "\"result\":{}");
    try c.expect("DOM.getSearchResults {\"searchId\":\"search-1\",\"fromIndex\":0,\"toIndex\":1}", "\"error\":{\"code\":-32000,\"message\":\"No search session with given id found\"}");
    try c.engine.navigateHtml(url, "<!doctype html>");
    try c.expect("DOM.getSearchResults {\"searchId\":\"search-2\",\"fromIndex\":0,\"toIndex\":1}", "\"error\":{\"code\":-32000,\"message\":\"No search session with given id found\"}");
}

test "a client can put a document in the place of what the page has" {
    for ([_]bool{ false, true }) |stress| {
        var c: Client = try .init(.{ .limits = .{ .js = .{ .heap = .{ .stress = stress } } } });
        defer c.deinit();
        try c.engine.navigateHtml(url, "<!doctype html><title>old</title><p id=old>x</p><script>var kept = 1; document.addEventListener('click', () => { kept = 2 })</script>");
        _ = try c.send("Page.enable");
        _ = try c.send("Runtime.enable");
        _ = try c.heard();
        try c.expect("Page.setDocumentContent {\"frameId\":\"F1\",\"html\":\"<!doctype html><title>new</title><p id=p>one</p><script>var ran = p.textContent; addEventListener('load', () => { ran += ' loaded' }); Promise.resolve().then(() => { ran += ' later' })</script><script>throw new Error('mine')</script><p>two\"}", "\"result\":{}");
        _ = try c.engine.tickTimers(1);
        try testing.expectEqualStrings("Runtime.exceptionThrown\nPage.domContentEventFired\nPage.loadEventFired\nPage.frameStoppedLoading\n", try c.heard());
        try c.value("document.body.click(); [ran, kept, document.title, document.compatMode, document.querySelectorAll('p').length, document.getElementById('old'), location.href, document.readyState].join('|')", "one later loaded|1|new|CSS1Compat|2||" ++ url ++ "|complete");
        try c.expect("Page.setDocumentContent {\"frameId\":\"F1\",\"html\":\"\"}", "\"result\":{}");
        try c.value("document.documentElement.outerHTML", "<html><head></head><body></body></html>");
        try c.expect("Page.setDocumentContent {\"frameId\":\"F2\",\"html\":\"\"}", "\"error\":{\"code\":-32000,\"message\":\"No frame for given id found\"}");
        // A script without an end does not keep the rest of the document out.
        try c.expect("Page.setDocumentContent {\"frameId\":\"F1\",\"html\":\"<script>for (;;);</script><b>x</b>\"}", "\"result\":{}");
        try c.value("String(document.querySelector('b')?.textContent)", "x");
    }
}

test "a binding tells the client what each document calls it with" {
    for ([_]bool{ false, true }) |stress| {
        var c: Client = try .init(.{ .limits = .{ .js = .{ .heap = .{ .stress = stress } } } });
        defer c.deinit();
        try c.expect("Runtime.addBinding {\"name\":\"tell\"}", "\"result\":{}");
        _ = try c.send("Runtime.enable");
        try c.engine.navigateHtml(url, "<!doctype html><script>tell('first \\u00e9')</script>");
        try c.expect("Runtime.addBinding {\"name\":\"tell\"}", "\"result\":{}");
        try c.expect("Runtime.addBinding {\"name\":\"once\",\"executionContextId\":2}", "\"result\":{}");
        try c.value("var threw = f => { try { f() } catch (e) { return e.name + ': ' + e.message } }; once('second'); [tell.name, String(threw(() => tell(1))), threw(() => tell('a', 'b')), tell('third')].join('|')", "tell|TypeError: Invalid arguments: should be exactly one string.|TypeError: Invalid arguments: should be exactly one string.|");
        try testing.expectEqualStrings("tell first \u{e9} 2\nonce second 2\ntell third 2\n", try calls(&c));
        try c.expect("Runtime.removeBinding {\"name\":\"tell\"}", "\"result\":{}");
        try c.value("tell('still'); ''", "");
        try testing.expectEqualStrings("tell still 2\n", try calls(&c));
        try c.engine.navigateHtml(url, "<!doctype html>");
        try c.value("typeof tell + typeof once", "undefinedundefined");
        try c.expect("Runtime.addBinding {\"name\":\"x\",\"executionContextId\":2}", "\"error\":{\"code\":-32000,\"message\":\"Cannot find context with specified id\"}");
    }
}

fn calls(c: *Client) ![]const u8 {
    const a = c.arena.allocator();
    var out: std.ArrayList(u8) = .empty;
    while (c.engine.popDevToolsEvent()) |event| {
        defer c.engine.state.allocator.free(event);
        const root = (try std.json.parseFromSliceLeaky(std.json.Value, a, event, .{ .allocate = .alloc_always })).object;
        if (!std.mem.eql(u8, root.get("method").?.string, "Runtime.bindingCalled")) continue;
        const params = root.get("params").?.object;
        try out.print(a, "{s} {s} {d}\n", .{ params.get("name").?.string, params.get("payload").?.string, params.get("executionContextId").?.integer });
    }
    return out.items;
}

test "a client sets, reads and deletes cookies" {
    var c: Client = try .init(.{});
    defer c.deinit();
    try c.engine.navigateHtml("https://www.site.example/a/b", "<!doctype html>");
    try c.expect("Network.setCookie {\"name\":\"own\",\"value\":\"1\",\"url\":\"https://www.site.example/a/x\"}", "\"result\":{\"success\":true}");
    try c.expect("Network.setCookies {\"cookies\":[{\"name\":\"wide\",\"value\":\"2\",\"domain\":\".site.example\",\"path\":\"/\",\"secure\":true,\"httpOnly\":true,\"sameSite\":\"None\",\"expires\":4000000000.5},{\"name\":\"host\",\"value\":\"3\",\"domain\":\"site.example\",\"expires\":-1}]}", "\"result\":{}");
    try c.value("document.cookie", "own=1");
    const answer = try c.send("Network.getCookies");
    try Client.expectPart(answer, "\"value\":\"1\",\"domain\":\"www.site.example\",\"path\":\"/a\",\"secure\":true");
    try Client.expectPart(answer, "\"value\":\"2\",\"domain\":\".site.example\",\"path\":\"/\",\"secure\":true,\"httpOnly\":true,\"sameSite\":\"None\",\"session\":false");
    try testing.expect(std.mem.indexOf(u8, answer, "host") == null);
    const bad = "\"error\":{\"code\":-32602,\"message\":\"Invalid cookie fields\"}";
    for ([_][]const u8{
        "{\"name\":\"a\",\"value\":\"b; Domain=site.example\",\"url\":\"https://www.site.example/\"}",
        "{\"name\":\"a=b\",\"value\":\"c\",\"url\":\"https://www.site.example/\"}",
        "{\"name\":\"a\",\"value\":\"b\",\"domain\":\"user@site.example\"}",
        "{\"name\":\"a\",\"value\":1,\"domain\":\"site.example\"}",
    }) |params| try c.expect(try std.fmt.allocPrint(c.arena.allocator(), "Network.setCookie {s}", .{params}), bad);
    try c.expect("Network.setCookie {\"name\":\"a\",\"value\":\"b\"}", "\"error\":{\"code\":-32602,\"message\":\"At least one of the url and domain needs to be specified\"}");
    try c.expect("Network.deleteCookies {\"name\":\"own\",\"url\":\"https://www.site.example/\",\"path\":\"/other\"}", "\"result\":{}");
    try c.value("document.cookie", "own=1");
    try c.expect("Network.deleteCookies {\"name\":\"own\",\"url\":\"https://www.site.example/\"}", "\"result\":{}");
    try c.value("document.cookie", "");
    try testing.expectEqual(2, c.engine.state.cookies.count());
    try c.expect("Network.clearBrowserCookies", "\"result\":{}");
    try testing.expectEqual(0, c.engine.state.cookies.count());
}

test "a client hears of the new frame before its document" {
    var c: Client = try .init(.{});
    defer c.deinit();
    for ([_][]const u8{ "Page.enable", "DOM.getDocument" }) |message| _ = try c.send(message);
    try c.engine.navigateHtml(url, "<!doctype html>");
    var navigated: ?usize = null;
    var updated: ?usize = null;
    var i: usize = 0;
    while (c.engine.popDevToolsEvent()) |event| : (i += 1) {
        defer c.engine.state.allocator.free(event);
        if (std.mem.indexOf(u8, event, "Page.frameNavigated") != null) navigated = i;
        if (std.mem.indexOf(u8, event, "DOM.documentUpdated") != null) updated = i;
    }
    try testing.expectEqual(std.math.Order.lt, std.math.order(navigated.?, updated.?));
}

fn loadFile(_: ?*anyopaque, request: engine_mod.loads.Request) anyerror!engine_mod.loads.Reply {
    const script: []const engine_mod.FetchHeader = &.{.{ .name = "content-type", .value = "text/javascript" }};
    if (std.mem.endsWith(u8, request.url, "/f.js")) return .{ .answer = .{ .url = request.url, .headers = script, .body = "heard = 0; onerror = () => { heard++ }; setTimeout(() => { throw 'file' }, 1); addEventListener('go', () => { throw 'told' })" } };
    if (std.mem.endsWith(u8, request.url, "/x.js")) return .{ .answer = .{ .url = request.url, .headers = script, .body = "throw 'far'" } };
    if (std.mem.endsWith(u8, request.url, "/in.html")) return .{ .answer = .{ .url = request.url, .body = "<script src=/f.js></script>" } };
    return .failed;
}

test "a client hears where an exception is from, in every world" {
    for ([_]bool{ false, true }) |stress| {
        var c: Client = try .init(.{ .loader = .{ .load = loadFile }, .limits = .{ .js = .{ .heap = .{ .stress = stress } } } });
        defer c.deinit();
        _ = try c.send("Runtime.enable");
        _ = try c.send("Page.addScriptToEvaluateOnNewDocument {\"source\":\"addEventListener('go', () => { throw 'world' })\",\"worldName\":\"util\"}");
        try c.engine.navigateHtml(url, "<!doctype html><script src=/f.js></script><script>setTimeout(() => { throw 'inline' }, 2)</script><script src=https://other.example/x.js></script>");
        _ = try c.engine.tickTimers(5);
        try testing.expectEqualStrings("Uncaught far at " ++ url ++ "\nUncaught file at " ++ url ++ "f.js\nUncaught inline at " ++ url ++ "\n", try told(&c));
        // The world of the page and that of a frame, where a script of the page starts the events.
        try c.value("{ const f = document.createElement('iframe'); f.src = 'in.html'; document.body.append(f) } 'x'", "x");
        for (0..4) |_| _ = try c.engine.tickTimers(10);
        try testing.expectEqualStrings("Uncaught file at " ++ url ++ "f.js\n", try told(&c));
        try c.value("heard = frames[0].heard = 0; dispatchEvent(new Event('go')); 'x'", "x");
        try testing.expectEqualStrings("Uncaught world at " ++ url ++ "\nUncaught told at " ++ url ++ "f.js\n", try told(&c));
        try c.value("frames[0].dispatchEvent(new Event('go')); 'x'", "x");
        try testing.expectEqualStrings("Uncaught world at " ++ url ++ "in.html\nUncaught told at " ++ url ++ "f.js\n", try told(&c));
        // One of the scripts of each window, and none of a world.
        try c.value("[heard, frames[0].heard].join()", "1,1");
    }
}
