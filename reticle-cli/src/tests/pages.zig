//! What clients do with pages.

const std = @import("std");
const client_mod = @import("client.zig");

const Client = client_mod.Client;
const Page = client_mod.Page;
const World = client_mod.World;
const testing = std.testing;
const io = testing.io;

const html = "Content-Type: text/html\r\n";

/// What Playwright sends to a new page, without waiting for answers.
fn burst(page: Page) !void {
    var ids: [12]i64 = undefined;
    const messages = [ids.len][2][]const u8{
        .{ "Page.enable", "{}" },
        .{ "Page.getFrameTree", "{}" },
        .{ "Log.enable", "{}" },
        .{ "Page.setLifecycleEventsEnabled", "{\"enabled\":true}" },
        .{ "Runtime.enable", "{}" },
        .{ "Network.enable", "{}" },
        .{ "Target.setAutoAttach", "{\"autoAttach\":true,\"waitForDebuggerOnStart\":true,\"flatten\":true}" },
        .{ "Emulation.setFocusEmulationEnabled", "{\"enabled\":true}" },
        .{ "Browser.getWindowForTarget", "{}" },
        .{ "Emulation.setDeviceMetricsOverride", "{\"mobile\":false,\"width\":640,\"height\":480,\"deviceScaleFactor\":1}" },
        .{ "Network.setCacheDisabled", "{\"cacheDisabled\":true}" },
        .{ "Runtime.runIfWaitingForDebugger", "{}" },
    };
    for (messages, &ids) |message, *id| id.* = try page.client.send(page.session, message[0], message[1]);
    for (messages, ids) |message, id| {
        errdefer std.debug.print("{s}\n", .{message[0]});
        try testing.expect((try page.client.answer(id)).object.contains("result"));
    }
}

test "the first input that a new browser fills" {
    var world: World = undefined;
    try world.start(&.{.{ "/", .{ .headers = html, .body = "<title>Form</title><label>City<input></label>" } }}, .{});
    defer world.stop();
    const client = try world.client();
    defer client.close();
    const url = try world.url("/");
    defer testing.allocator.free(url);
    const arena = client.arena.allocator();
    // As large as the script that Playwright begins with.
    var script: std.ArrayList(u8) = .empty;
    try script.appendSlice(arena, "(() => { const parts = {};\n");
    var number: usize = 0;
    while (script.items.len < 334_000) : (number += 1) try script.print(arena, "parts.f{d} = function (a, b) {{ return a ? [b, {d}] : {{ a, b }}; }};\n", .{ number, number });
    try script.appendSlice(arena, "return { count: Object.keys(parts).length, fill(input) { input.focus(); input.select(); return input.value; } }; })()");
    const params = try std.fmt.allocPrint(arena, "{{\"expression\":{f}}}", .{std.json.fmt(script.items, .{})});

    // The first context may do no less than the later ones.
    for (0..3) |_| {
        const page = try client.openPage();
        try burst(page);
        _ = try page.go(url);
        while (!std.mem.eql(u8, (try client.event(page.session, "Page.lifecycleEvent")).string("name"), "networkIdle")) {}
        const tool = (try page.call("Runtime.evaluate", params)).object.get("result").?.object.get("objectId").?.string;
        const call = try std.fmt.allocPrint(arena, "{{\"objectId\":\"{s}\",\"returnByValue\":true,\"awaitPromise\":true,\"functionDeclaration\":\"function () {{ return this.count + this.fill(document.querySelector('input')) }}\"}}", .{tool});
        const count = (try page.call("Runtime.callFunctionOn", call)).object.get("result").?.object.get("value").?.string;
        try testing.expectEqual(number, try std.fmt.parseInt(usize, count, 10));
        _ = try page.call("Input.insertText", "{\"text\":\"Paris\"}");
        try page.expect("document.querySelector('input').value", "Paris");
        // More than that fails in every context alike.
        const heavy = try page.call("Runtime.evaluate", "{\"expression\":\"'a'.repeat(1 << 28)\",\"returnByValue\":true}");
        try testing.expect(heavy.object.contains("exceptionDetails"));
    }
}

test "the answer to a navigation comes before the document" {
    var world: World = undefined;
    try world.start(&.{
        .{ "/from", .{ .status = "302 Found", .headers = "Location: /to\r\n" } },
        .{ "/to", .{ .headers = html ++ "X-Mine: yes\r\n", .body = "<title>To</title>" } },
        .{ "/slow", .{ .headers = html, .body = "<title>Slow</title>", .delay_ms = 60_000 } },
    }, .{});
    defer world.stop();
    const client = try world.client();
    defer client.close();
    const page = try client.openPage();
    try burst(page);
    const first = try world.url("/from");
    defer testing.allocator.free(first);
    const slow = try world.url("/slow");
    defer testing.allocator.free(slow);
    client.events.clearRetainingCapacity();
    const loader = (try page.go(first)).get("loaderId").?.string;
    for (client.events.items) |*event| try testing.expect(!std.mem.startsWith(u8, event.method, "Page.frameNavigated"));
    const frame = (try client.event(page.session, "Page.frameNavigated")).params.object.get("frame").?.object;
    try testing.expectEqualStrings(loader, frame.get("loaderId").?.string);
    try testing.expectEqualStrings(page.target, frame.get("id").?.string);
    try testing.expect(std.mem.endsWith(u8, frame.get("url").?.string, "/to"));
    const response = (try client.event(page.session, "Network.responseReceived"));
    try testing.expectEqualStrings(loader, response.string("requestId"));
    try testing.expectEqualStrings("yes", response.params.object.get("response").?.object.get("headers").?.object.get("X-Mine").?.string);

    // The page goes on while the next document is on its way, and another wish ends that.
    const params = try std.fmt.allocPrint(client.arena.allocator(), "{{\"url\":\"{s}\"}}", .{slow});
    const waiting = try client.send(page.session, "Page.navigate", params);
    try page.expect("document.title", "To");
    try testing.expect((try page.go("http://127.0.0.1:1/")).get("errorText") != null);
    try testing.expectEqualStrings("net::ERR_ABORTED", (try client.answer(waiting)).object.get("result").?.object.get("errorText").?.string);
    try testing.expectEqualStrings("net::ERR_CONNECTION_REFUSED", (try page.go("http://127.0.0.1:1/")).get("errorText").?.string);
    try page.expect("document.title", "To");
    const again = try client.send(page.session, "Page.navigate", params);
    _ = try page.call("Page.stopLoading", "{}");
    try testing.expectEqualStrings("net::ERR_ABORTED", (try client.answer(again)).object.get("result").?.object.get("errorText").?.string);
}

test "back, forward and again" {
    var world: World = undefined;
    try world.start(&.{
        .{ "/a", .{ .headers = html, .body = "<title>A</title>" } },
        .{ "/b", .{ .headers = html, .body = "<title>B</title>" } },
    }, .{});
    defer world.stop();
    const client = try world.client();
    defer client.close();
    const page = try client.openPage();
    _ = try page.call("Page.enable", "{}");
    for ([_][]const u8{ "/a", "/b" }) |path| {
        const url = try world.url(path);
        defer testing.allocator.free(url);
        _ = try page.go(url);
    }
    var history = (try page.call("Page.getNavigationHistory", "{}")).object;
    const index: usize = @intCast(history.get("currentIndex").?.integer);
    const entries = history.get("entries").?.array.items;
    try testing.expectEqual(index + 1, entries.len);
    try testing.expect(std.mem.endsWith(u8, entries[index - 1].object.get("url").?.string, "/a"));
    const params = try std.fmt.allocPrint(client.arena.allocator(), "{{\"entryId\":{d}}}", .{entries[index - 1].object.get("id").?.integer});
    client.events.clearRetainingCapacity();
    _ = try page.call("Page.navigateToHistoryEntry", params);
    _ = try client.event(page.session, "Page.loadEventFired");
    try page.expect("document.title", "A");
    try testing.expectEqualStrings("No entry with passed id", try client.refusal(page.session, "Page.navigateToHistoryEntry", "{\"entryId\":77}"));

    const before = world.site.count();
    _ = try page.call("Page.reload", "{}");
    _ = try client.event(page.session, "Page.loadEventFired");
    try testing.expectEqual(before + 1, world.site.count());
    history = (try page.call("Page.getNavigationHistory", "{}")).object;
    try testing.expectEqual(@as(i64, @intCast(index)) - 1, history.get("currentIndex").?.integer);
}

test "a page that computes does not hold up another context" {
    var world: World = undefined;
    try world.start(&.{}, .{});
    defer world.stop();
    const client = try world.client();
    defer client.close();
    const busy = try client.openPage();
    const free = try client.openPage();
    const id = try client.send(busy.session, "Runtime.evaluate", "{\"expression\":\"const end = Date.now() + 400; while (Date.now() < end); 'done'\"}");
    try free.expect("'here'", "here");
    try testing.expect(!client.answers.contains(id));
    try testing.expectEqualStrings("done", (try client.answer(id)).object.get("result").?.object.get("result").?.object.get("value").?.string);
}

test "a client gets at a page whose script does not end" {
    const endless = "for (let i = 0; ; i++) Math.abs(i)";
    var world: World = undefined;
    try world.start(&.{
        .{ "/", .{ .headers = html, .body = "<title>Waits</title><script src=/a.js></script><script src=/b.js></script>" } },
        .{ "/a.js", .{ .body = "", .delay_ms = 1_000_000 } },
        .{ "/b.js", .{ .body = "", .delay_ms = 1_000_000 } },
    }, .{});
    defer world.stop();
    const client = try world.client();
    defer client.close();
    const arena = client.arena.allocator();
    const page = try client.openPage();
    const url = try world.url("/");
    defer testing.allocator.free(url);
    const gone = try client.send(page.session, "Page.navigate", try std.fmt.allocPrint(arena, "{{\"url\":\"{s}\"}}", .{url}));
    while (world.site.count() < 2) try std.Io.sleep(io, .fromMilliseconds(5), .awake);
    // The files take longer than a request may.
    var before = std.Io.Clock.awake.now(io);
    _ = try page.call("Page.stopLoading", "{}");
    try testing.expect((try client.answer(gone)).object.contains("result"));
    try page.expect("document.title", "Waits");
    try testing.expect(msSince(before) < 15_000);

    // A small part of what the limits let a script do.
    before = std.Io.Clock.awake.now(io);
    try page.expect("for (let i = 0; i < 1e5; i++) Math.abs(i); 'part'", "part");
    const soon_ms = 10 * msSince(before) + 200;

    const terminated = "Execution was terminated";
    try testing.expectEqualStrings(terminated, try client.refusal(page.session, "Runtime.evaluate", "{\"timeout\":20,\"expression\":\"" ++ endless ++ "\"}"));
    try testing.expectEqualStrings(terminated, try client.refusal(page.session, "Runtime.evaluate", "{\"timeout\":20,\"expression\":\"/(a*)*(a*)*b/.test('a'.repeat(5000))\"}"));
    // The next one has no such end, and the page is as it was.
    try page.expect("const end = Date.now() + 50; while (Date.now() < end); 'fine'", "fine");
    // What waits behind the script ends it, also when there are two.
    for ([_][]const u8{ "Page.stopLoading", "Runtime.terminateExecution" }) |method| {
        var ids: [2]i64 = undefined;
        for (&ids) |*id| id.* = try client.send(page.session, "Runtime.evaluate", "{\"expression\":\"" ++ endless ++ "\"}");
        _ = try page.call(method, "{}");
        for (ids) |id| try testing.expectEqualStrings(terminated, try refusalOf(try client.answer(id)));
        try page.expect("'here'", "here");
    }

    // A page that is left gives its scripts a little time.
    for ([_][2][]const u8{ .{ "Page.navigate", "{\"url\":\"about:blank\"}" }, .{ "Page.reload", "{}" } }) |leaving| {
        const short = try client.send(page.session, "Runtime.evaluate", "{\"expression\":\"{ const end = Date.now() + 100; while (Date.now() < end); 'short' }\"}");
        const left = try client.send(page.session, leaving[0], leaving[1]);
        try testing.expectEqualStrings("short", ((try client.answer(short)).object.get("result") orelse return error.Refused).object.get("result").?.object.get("value").?.string);
        _ = try client.answer(left);
        // The limits can end one before that, but not all of them.
        var hanging: i64 = undefined;
        for (0..4) |_| hanging = try client.send(page.session, "Runtime.evaluate", "{\"expression\":\"" ++ endless ++ "\"}");
        _ = try page.call(leaving[0], leaving[1]);
        try testing.expectEqualStrings(terminated, try refusalOf(try client.answer(hanging)));
    }

    // It is for one page, also when another one has the same thread.
    const beside = try std.fmt.allocPrint(arena, "{{\"url\":\"about:blank\",\"browserContextId\":\"{s}\"}}", .{page.context});
    const other = (try client.call(null, "Target.createTarget", beside)).object.get("targetId").?.string;
    const long = try client.send(page.session, "Runtime.evaluate", "{\"expression\":\"const until = Date.now() + 100; while (Date.now() < until); 'done'\"}");
    _ = try client.call(null, "Target.closeTarget", try std.fmt.allocPrint(arena, "{{\"targetId\":\"{s}\"}}", .{other}));
    try testing.expectEqualStrings("done", ((try client.answer(long)).object.get("result") orelse return error.Refused).object.get("result").?.object.get("value").?.string);

    // A script of the page itself: its timer is due before the page looks for messages again.
    const timer = "{\"expression\":\"setTimeout(() => { " ++ endless ++ " }); const late = Date.now() + 20; while (Date.now() < late);\"}";
    _ = try page.call("Runtime.evaluate", timer);
    before = std.Io.Clock.awake.now(io);
    _ = try page.call("Page.stopLoading", "{}");
    const stopped_ms = msSince(before);
    // The other pages of the context get their thread back when the one that hangs is closed.
    for (0..4) |_| _ = try client.send(page.session, "Runtime.evaluate", "{\"expression\":\"" ++ endless ++ "\"}");
    before = std.Io.Clock.awake.now(io);
    _ = try client.call(null, "Target.closeTarget", try std.fmt.allocPrint(arena, "{{\"targetId\":\"{s}\"}}", .{page.target}));
    _ = try client.call(null, "Storage.getCookies", try std.fmt.allocPrint(arena, "{{\"browserContextId\":\"{s}\"}}", .{page.context}));
    const closed_ms = msSince(before);
    errdefer std.debug.print("stopped after {d} ms, closed after {d}, not {d}\n", .{ stopped_ms, closed_ms, soon_ms });
    try testing.expect(stopped_ms < soon_ms and closed_ms < soon_ms);
}

fn msSince(before: std.Io.Timestamp) i64 {
    return before.durationTo(std.Io.Clock.awake.now(io)).toMilliseconds();
}

fn refusalOf(answer: std.json.Value) ![]const u8 {
    return (answer.object.get("error") orelse return error.NotRefused).object.get("message").?.string;
}

test "cookies of a context" {
    var world: World = undefined;
    try world.start(&.{.{ "/", .{ .headers = html ++ "Set-Cookie: theirs=1; HttpOnly\r\n", .body = "x" } }}, .{});
    defer world.stop();
    const client = try world.client();
    defer client.close();
    const pages = [_]Page{ try client.openPage(), try client.openPage() };
    const url = try world.url("/");
    defer testing.allocator.free(url);
    const arena = client.arena.allocator();
    const context = try std.fmt.allocPrint(arena, "\"browserContextId\":\"{s}\"", .{pages[0].context});
    const set = try std.fmt.allocPrint(arena, "{{{s},\"cookies\":[{{\"name\":\"ours\",\"value\":\"2\",\"url\":\"{s}\",\"expires\":-1}},{{\"name\":\"wide\",\"value\":\"3\",\"domain\":\".site.example\",\"path\":\"/p\",\"secure\":true,\"httpOnly\":true,\"sameSite\":\"Strict\",\"expires\":4000000000}}]}}", .{ context, url });
    _ = try client.call(null, "Storage.setCookies", set);
    for (pages) |page| _ = try page.go(url);
    try testing.expect(std.mem.indexOf(u8, world.site.requests.items[0], "ours=2") != null);
    try testing.expect(std.mem.indexOf(u8, world.site.requests.items[1], "ours=2") == null);

    const get = try std.fmt.allocPrint(arena, "{{{s}}}", .{context});
    const cookies = (try client.call(null, "Storage.getCookies", get)).object.get("cookies").?.array.items;
    try testing.expectEqual(3, cookies.len);
    const wide = cookies[1].object;
    try testing.expectEqualStrings(".site.example", wide.get("domain").?.string);
    try testing.expectEqualStrings("/p", wide.get("path").?.string);
    try testing.expectEqualStrings("Strict", wide.get("sameSite").?.string);
    try testing.expect(wide.get("secure").?.bool and wide.get("httpOnly").?.bool and !wide.get("session").?.bool);
    try testing.expectEqualStrings("127.0.0.1", cookies[0].object.get("domain").?.string);
    try testing.expect(cookies[0].object.get("session").?.bool);

    // On the session of a page the context is known.
    try testing.expectEqual(1, (try pages[1].call("Storage.getCookies", "{}")).object.get("cookies").?.array.items.len);
    for ([_][]const u8{
        "{\"cookies\":[{\"name\":\"a\",\"value\":\"b; Domain=site.example\",\"domain\":\"other.example\"}]}",
        "{\"cookies\":[{\"name\":\"a\",\"value\":\"b\"}]}",
        "{\"cookies\":[{\"name\":\"a\",\"value\":\"b\",\"domain\":\"user@site.example\"}]}",
    }) |params| try testing.expectEqualStrings("Invalid cookie fields", try client.refusal(null, "Storage.setCookies", params));
    _ = try client.call(null, "Storage.clearCookies", get);
    try testing.expectEqual(0, (try client.call(null, "Storage.getCookies", get)).object.get("cookies").?.array.items.len);
}

test "a sandboxed frame cannot navigate or close its parent's named popup" {
    var world: World = undefined;
    try world.start(&.{
        .{ "/", .{ .headers = html, .body = "<iframe sandbox='allow-scripts' src='/inner'></iframe>" } },
        .{ "/inner", .{ .headers = html, .body = "<script>onmessage=()=>{try{open('/other','side')?.close()}catch{}parent.postMessage('done','*')}</script>" } },
        .{ "/child", .{ .headers = html, .body = "<title>child</title>" } },
        .{ "/other", .{ .headers = html, .body = "<title>other</title>" } },
    }, .{});
    defer world.stop();
    const client = try world.client();
    defer client.close();
    const page = try client.openPage();
    _ = try page.call("Page.enable", "{}");
    const url = try world.url("/");
    defer testing.allocator.free(url);
    _ = try page.go(url);
    _ = try client.event(page.session, "Page.loadEventFired");
    _ = try page.call("Runtime.evaluate", "{\"expression\":\"w=open('/child','side');0\",\"userGesture\":true}");
    const popup = (try client.event(null, "Target.attachedToTarget")).string("sessionId");
    _ = try client.call(popup, "Page.enable", "{}");
    _ = try client.call(popup, "Runtime.runIfWaitingForDebugger", "{}");
    _ = try client.event(popup, "Page.loadEventFired");
    try page.expect("new Promise(done => { onmessage = e => done(e.data); frames[0].postMessage('go','*') })", "done");
    try page.expect("String(w.closed)", "false");
    const reply = try client.call(popup, "Runtime.evaluate", "{\"expression\":\"document.title\"}");
    try testing.expectEqualStrings("child", reply.object.get("result").?.object.get("value").?.string);
    try testing.expect(world.site.request("GET /other ") == null);
}

test "a deferred engine reply keeps its admission until delivery" {
    var world: World = undefined;
    try world.start(&.{}, .{ .browser = .{ .limits = .{ .max_waiting_items = 1 } } });
    defer world.stop();
    const client = try world.client();
    defer client.close();
    const page = try client.openPage();
    const pending = try client.send(page.session, "Runtime.evaluate", "{\"expression\":\"new Promise(resolve => setTimeout(resolve, 100, 42))\",\"awaitPromise\":true,\"returnByValue\":true}");
    // A browser method needs no page turn. Only admission keeps it behind
    // the promise, even after the engine has returned to the event loop.
    _ = try client.call(null, "Browser.getVersion", "{}");
    try testing.expect(client.answers.contains(pending));
    const result = (try client.answer(pending)).object.get("result").?.object.get("result").?;
    try testing.expectEqual(42, result.object.get("value").?.integer);
}

fn invalid(page: Page, method: []const u8, params: []const u8) !void {
    const reply = try page.client.answer(try page.client.send(page.session, method, params));
    errdefer std.debug.print("{s} {s}: {f}\n", .{ method, params, std.json.fmt(reply, .{}) });
    const failure = reply.object.get("error") orelse return error.ExpectedRefusal;
    try testing.expectEqual(-32602, failure.object.get("code").?.integer);
}

test "CDP permissions and emulation validate values without changing the previous zone" {
    var world: World = undefined;
    try world.start(&.{}, .{});
    defer world.stop();
    const client = try world.client();
    defer client.close();
    const page = try client.openPage();
    const params = try std.fmt.allocPrint(client.arena.allocator(), "{{\"browserContextId\":\"{s}\",\"permissions\":[]}}", .{page.context});
    _ = try client.call(null, "Browser.grantPermissions", params);
    _ = try client.refusal(null, "Browser.grantPermissions", "{\"browserContextId\":\"absent\",\"permissions\":[]}");
    try invalid(page, "Browser.grantPermissions", "{}");
    try invalid(page, "Browser.grantPermissions", "{\"permissions\":[3]}");
    try invalid(page, "Browser.grantPermissions", "{\"origin\":\"bad\",\"permissions\":[]}");
    try invalid(page, "Browser.grantPermissions", "{\"permissions\":[\"unknown\"]}");
    _ = try page.call("Emulation.setLocaleOverride", "{\"locale\":\"en_US\"}");
    _ = try page.call("Emulation.setLocaleOverride", "{}");
    try invalid(page, "Emulation.setLocaleOverride", "{\"locale\":true}");
    const geo = try client.answer(try client.send(page.session, "Emulation.setGeolocationOverride", "{\"latitude\":1,\"longitude\":-2.5,\"accuracy\":0}"));
    const failure = geo.object.get("error") orelse return error.ExpectedRefusal;
    try testing.expectEqual(-32000, failure.object.get("code").?.integer);
    try testing.expectEqualStrings("Geolocation is not supported", failure.object.get("message").?.string);
    _ = try page.call("Emulation.setGeolocationOverride", "{\"latitude\":1,\"longitude\":2}");
    try invalid(page, "Emulation.setGeolocationOverride", "{\"latitude\":-91,\"longitude\":0,\"accuracy\":0}");
    _ = try page.call("Emulation.setGeolocationOverride", "{}");
    _ = try page.call("Emulation.setTimezoneOverride", "{\"timezoneId\":\"Asia/Tokyo\"}");
    for ([_][]const u8{ "Paris", "Berlin", "Rome", "Madrid", "Amsterdam" }) |city| {
        const zone = try std.fmt.allocPrint(client.arena.allocator(), "{{\"timezoneId\":\"Europe/{s}\"}}", .{city});
        try invalid(page, "Emulation.setTimezoneOverride", zone);
    }
    // Refusing a DST zone leaves Tokyo in force on both sides of the summer transition.
    try page.expect("String(new Date('2026-07-01T12:00:00Z').getTimezoneOffset())", "-540");
    try page.expect("String(new Date('2026-01-01T12:00:00Z').getTimezoneOffset())", "-540");
    try invalid(page, "Emulation.setTimezoneOverride", "{\"timezoneId\":\"Not/AZone\"}");
    try invalid(page, "Emulation.setTimezoneOverride", "{}");
    try page.expect("String(new Date().getTimezoneOffset())", "-540");
    _ = try page.call("Emulation.setTimezoneOverride", "{\"timezoneId\":\"\"}");
    try page.expect("String(new Date().getTimezoneOffset())", "0");
}

test "CDP prints the current page to a PDF without resizing it" {
    var world: World = undefined;
    try world.start(&.{}, .{});
    defer world.stop();
    const client = try world.client();
    defer client.close();
    const page = try client.openPage();
    _ = try page.value("document.title = 'Two'; document.body.innerHTML = '<a href=https://example.org/print>Printed</a>'; window.before = innerWidth");
    const result = try page.call("Page.printToPDF", "{\"landscape\":true,\"printBackground\":true}");
    const encoded = result.object.get("data").?.string;
    const decoder = std.base64.standard.Decoder;
    const bytes = try client.arena.allocator().alloc(u8, try decoder.calcSizeForSlice(encoded));
    try decoder.decode(bytes, encoded);
    try testing.expectStringStartsWith(bytes, "%PDF-1.7\n");
    try testing.expectStringEndsWith(bytes, "%%EOF\n");
    try testing.expect(std.mem.find(u8, bytes, "/URI(https://example.org/print)") != null);
    try testing.expect(std.mem.find(u8, bytes, "/MediaBox[0 0 792 612 ]") != null);
    try testing.expect(std.mem.find(u8, bytes, "/Title<FEFF00540077006F>") != null);
    try page.expect("String(innerWidth === before && !matchMedia('print').matches)", "true");
    for ([_][]const u8{ "{\"scale\":0}", "{\"scale\":0.1}", "{\"paperHeight\":100}", "{\"marginLeft\":9}", "{\"paperHeight\":-1}", "{\"landscape\":3}", "{\"transferMode\":\"ReturnAsStream\"}" }) |bad|
        try invalid(page, "Page.printToPDF", bad);
}

test "CDP prints a PNG before the first screenshot" {
    var world: World = undefined;
    const body = "<img width=16 height=16 src='data:image/png;base64," ++
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=='>";
    try world.start(&.{.{ "/", .{ .headers = html, .body = body } }}, .{});
    defer world.stop();
    const client = try world.client();
    defer client.close();
    const page = try client.openPage();
    const url = try world.url("/");
    defer testing.allocator.free(url);
    _ = try page.call("Page.enable", "{}");
    _ = try page.go(url);
    _ = try client.event(page.session, "Page.loadEventFired");
    const encoded = (try page.call("Page.printToPDF", "{}")).object.get("data").?.string;
    const decoder = std.base64.standard.Decoder;
    const bytes = try client.arena.allocator().alloc(u8, try decoder.calcSizeForSlice(encoded));
    try decoder.decode(bytes, encoded);
    try testing.expect(std.mem.find(u8, bytes, "/Subtype/Image/Width 1/Height 1/") != null);
}

test "each PDF print has room for the iframe again" {
    var engine = try @import("engine").BrowserEngine.init(testing.allocator, .{ .limits = .{ .max_image_bytes = 40 * 20 * 4 } });
    defer engine.deinit();
    try engine.navigateHtml("https://example.org/", "<iframe style='display:block;border:0;width:40px;height:20px' srcdoc=\"<body style='background:red'>\"></iframe>");
    for (0..4) |_| _ = try engine.tickTimers(20);
    const screen = engine.preferences();
    var print = screen;
    print.medium = .print;
    for (0..3) |_| {
        engine.setPreferences(print);
        defer engine.setPreferences(screen);
        var out: std.Io.Writer.Allocating = .init(testing.allocator);
        defer out.deinit();
        const result = try @import("../reading.zig").writePdf(testing.allocator, &engine, .{}, &out.writer);
        try testing.expect(!result.truncated);
        try testing.expect(std.mem.find(u8, out.written(), "/Subtype/Image/Width 40/Height 20/") != null);
    }
}

fn clickFile(page: Page) !void {
    for ([_][]const u8{ "mousePressed", "mouseReleased" }) |kind| {
        const params = try std.fmt.allocPrint(page.client.arena.allocator(), "{{\"type\":\"{s}\",\"x\":20,\"y\":20,\"button\":\"left\",\"clickCount\":1}}", .{kind});
        _ = try page.call("Input.dispatchMouseEvent", params);
    }
}

test "CDP intercepts a file chooser after an uncancelled click" {
    var world: World = undefined;
    try world.start(&.{}, .{});
    defer world.stop();
    const client = try world.client();
    defer client.close();
    const page = try client.openPage();
    try invalid(page, "Page.setInterceptFileChooserDialog", "{\"enabled\":1}");
    _ = try page.call("Page.setInterceptFileChooserDialog", "{\"enabled\":true}");
    _ = try page.value("document.body.innerHTML = '<input type=file multiple style=\"position:absolute;left:0;top:0;width:200px;height:50px\">'");
    _ = try page.value("document.addEventListener('click', e => e.preventDefault(), {once:true}); 0");
    try clickFile(page);
    try testing.expect(client.seen(page.session, "Page.fileChooserOpened") == null);
    try clickFile(page);
    const opened = try client.event(page.session, "Page.fileChooserOpened");
    try testing.expectEqualStrings("selectMultiple", opened.string("mode"));
    try testing.expectEqualStrings(page.target, opened.string("frameId"));
    try testing.expect(opened.params.object.get("backendNodeId").?.integer > 0);
    _ = try page.call("Page.setInterceptFileChooserDialog", "{\"enabled\":false}");
    try clickFile(page);
    try testing.expect(client.seen(page.session, "Page.fileChooserOpened") == null);
}

test "CDP intercepts a file chooser from the keyboard and a user-activated script" {
    var world: World = undefined;
    try world.start(&.{}, .{});
    defer world.stop();
    const client = try world.client();
    defer client.close();
    const page = try client.openPage();
    _ = try page.call("Page.setInterceptFileChooserDialog", "{\"enabled\":true}");
    _ = try page.value("document.body.innerHTML = '<button style=\"position:absolute;left:0;top:0;width:100px;height:50px\">Upload</button><input type=file style=\"position:absolute;left:150px\">'; " ++
        "window.file = document.querySelector('input'); document.querySelector('button').onclick = () => file.click(); file.click(); 0");
    try testing.expect(client.seen(page.session, "Page.fileChooserOpened") == null);
    try clickFile(page);
    const opened = try client.event(page.session, "Page.fileChooserOpened");
    try testing.expectEqualStrings("selectSingle", opened.string("mode"));
    _ = try page.value("file.focus(); 0");
    _ = try page.call("Input.dispatchKeyEvent", "{\"type\":\"keyDown\",\"key\":\"Enter\",\"code\":\"Enter\"}");
    const enter = try client.event(page.session, "Page.fileChooserOpened");
    try testing.expectEqual(opened.params.object.get("backendNodeId").?.integer, enter.params.object.get("backendNodeId").?.integer);
    _ = try page.call("Input.dispatchKeyEvent", "{\"type\":\"keyDown\",\"key\":\" \",\"code\":\"Space\"}");
    try testing.expect(client.seen(page.session, "Page.fileChooserOpened") == null);
    _ = try page.call("Input.dispatchKeyEvent", "{\"type\":\"keyUp\",\"key\":\" \",\"code\":\"Space\"}");
    const space = try client.event(page.session, "Page.fileChooserOpened");
    try testing.expectEqual(opened.params.object.get("backendNodeId").?.integer, space.params.object.get("backendNodeId").?.integer);
}

test "CDP reports a console source and HTTP errors without subscribing to Network" {
    var world: World = undefined;
    try world.start(&.{
        .{ "/", .{ .headers = html, .body = "<script>console.error('bad')</script><script src=/missing.js></script>" } },
        .{ "/missing.js", .{ .status = "404 Not Found" } },
    }, .{});
    defer world.stop();
    const client = try world.client();
    defer client.close();
    const page = try client.openPage();
    _ = try page.call("Runtime.enable", "{}");
    _ = try page.call("Log.enable", "{}");
    const url = try world.url("/");
    defer testing.allocator.free(url);
    _ = try page.go(url);
    const console = try client.event(page.session, "Runtime.consoleAPICalled");
    const frames = console.params.object.get("stackTrace").?.object.get("callFrames").?.array.items;
    try testing.expectEqualStrings(url, frames[0].object.get("url").?.string);
    const entry = (try client.event(page.session, "Log.entryAdded")).params.object.get("entry").?.object;
    try testing.expectStringEndsWith(entry.get("url").?.string, "/missing.js");
    try testing.expect(client.seen(page.session, "Network.responseReceived") == null);
}
