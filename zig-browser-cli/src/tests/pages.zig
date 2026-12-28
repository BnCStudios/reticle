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
