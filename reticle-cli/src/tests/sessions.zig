//! Contexts, targets and sessions, as the libraries use them.

const std = @import("std");
const client_mod = @import("client.zig");

const Client = client_mod.Client;
const World = client_mod.World;
const testing = std.testing;
const io = testing.io;

/// The order in which the events of these names came, with the type of the target.
fn expectEvents(client: *Client, expected: []const []const u8) !void {
    for (expected) |line| {
        const cut = std.mem.indexOfScalar(u8, line, ' ').?;
        const event = client.events.orderedRemove(for (client.events.items, 0..) |*one, i| {
            if (std.mem.startsWith(u8, one.method, "Target.")) break i;
        } else return testing.expectEqualStrings(line, "nothing"));
        const info = event.params.object.get("targetInfo");
        errdefer std.debug.print("{s}: {f}\n", .{ event.method, std.json.fmt(event.params, .{}) });
        try testing.expectEqualStrings(line[0..cut], event.method["Target.".len..]);
        if (info) |given| try testing.expectEqualStrings(line[cut + 1 ..], given.object.get("type").?.string);
    }
}

test "a client that sees a tab first" {
    var world: World = undefined;
    try world.start(&.{}, .{});
    defer world.stop();
    const client = try world.client();
    defer client.close();
    const contexts = (try client.call(null, "Target.getBrowserContexts", "{}")).object;
    try testing.expectEqual(0, contexts.get("browserContextIds").?.array.items.len);
    _ = try client.call(null, "Target.setDiscoverTargets", "{\"discover\":true,\"filter\":[{}]}");
    try expectEvents(client, &.{ "targetCreated page", "targetCreated tab" });
    const attach = "{\"waitForDebuggerOnStart\":true,\"flatten\":true,\"autoAttach\":true,\"filter\":";
    _ = try client.call(null, "Target.setAutoAttach", attach ++ "[{\"type\":\"page\",\"exclude\":true},{}]}");
    try expectEvents(client, &.{"attachedToTarget tab"});

    const context = (try client.call(null, "Target.createBrowserContext", "{}")).object.get("browserContextId").?.string;
    const params = try std.fmt.allocPrint(client.arena.allocator(), "{{\"url\":\"about:blank\",\"browserContextId\":\"{s}\"}}", .{context});
    const target = (try client.call(null, "Target.createTarget", params)).object.get("targetId").?.string;
    for ([_][]const u8{ "tab", "page" }) |kind| try testing.expectEqualStrings(kind, (try client.event(null, "Target.targetCreated")).params.object.get("targetInfo").?.object.get("type").?.string);
    const tab = (try client.event(null, "Target.attachedToTarget"));
    try testing.expect(tab.params.object.get("waitingForDebugger").?.bool);
    try testing.expectEqualStrings(context, tab.params.object.get("targetInfo").?.object.get("browserContextId").?.string);
    _ = try client.call(tab.string("sessionId"), "Target.setAutoAttach", attach ++ "[{}]}");
    const page = (try client.event(tab.string("sessionId"), "Target.attachedToTarget"));
    try testing.expectEqualStrings(target, page.params.object.get("targetInfo").?.object.get("targetId").?.string);
    _ = try client.call(tab.string("sessionId"), "Runtime.runIfWaitingForDebugger", "{}");
    _ = try client.call(page.string("sessionId"), "Runtime.runIfWaitingForDebugger", "{}");
    _ = try client.call(page.string("sessionId"), "Page.enable", "{}");

    client.events.clearRetainingCapacity();
    const dispose = try std.fmt.allocPrint(client.arena.allocator(), "{{\"browserContextId\":\"{s}\"}}", .{context});
    _ = try client.call(null, "Target.disposeBrowserContext", dispose);
    try expectEvents(client, &.{ "detachedFromTarget page", "targetDestroyed page", "detachedFromTarget tab", "targetDestroyed tab" });
    try testing.expectEqualStrings("Failed to find browser context with given id", try client.refusal(null, "Target.disposeBrowserContext", dispose));
    try testing.expectEqualStrings("Session with given id not found.", try client.refusal(page.string("sessionId"), "Page.enable", "{}"));
}

/// A session with the browser that belongs to another one.
fn attachBelow(client: *Client, session: ?[]const u8) ![]const u8 {
    return (try client.call(session, "Target.attachToBrowserTarget", "{}")).object.get("sessionId").?.string;
}

test "a client that attaches once more has a session of its own" {
    var world: World = undefined;
    try world.start(&.{}, .{});
    defer world.stop();
    const client = try world.client();
    defer client.close();
    const page = try client.openPage();
    const more = (try client.call(null, "Target.attachToTarget", try client.arena.allocator().print("{{\"targetId\":\"{s}\",\"flatten\":true}}", .{page.target}))).object.get("sessionId").?.string;
    try testing.expect(!std.mem.eql(u8, more, page.session));
    _ = try page.call("Runtime.enable", "{}");
    _ = try page.call("Runtime.evaluate", "{\"expression\":\"console.log(1)\"}");
    _ = try client.event(page.session, "Runtime.consoleAPICalled");
    try testing.expectEqual(null, client.seen(more, "Runtime.consoleAPICalled"));
    _ = try client.call(null, "Target.detachFromTarget", try client.arena.allocator().print("{{\"sessionId\":\"{s}\"}}", .{more}));
    try testing.expectEqualStrings("Session with given id not found.", try client.refusal(more, "Page.enable", "{}"));
    try page.expect("String(1 + 1)", "2");
    try testing.expectEqualStrings("'Page.nothing' wasn't found", try client.refusal(page.session, "Page.nothing", "{}"));
}

test "a full console flush reaches both Runtime sessions without disconnecting" {
    var world: World = undefined;
    try world.startWith(std.heap.smp_allocator, &.{}, .{});
    defer world.stop();
    const client = try world.client();
    defer client.close();
    const page = try client.openPage();
    const more = (try client.call(null, "Target.attachToTarget", try client.arena.allocator().print("{{\"targetId\":\"{s}\",\"flatten\":true}}", .{page.target}))).object.get("sessionId").?.string;
    _ = try page.call("Runtime.enable", "{}");
    _ = try client.call(more, "Runtime.enable", "{}");
    _ = try page.call("Runtime.evaluate", "{\"expression\":\"for(let i=0;i<16384;i++)console.log(i)\"}");
    _ = try client.call(more, "Runtime.evaluate", "{\"expression\":\"1\"}");
    for ([_][]const u8{ page.session, more }) |session| {
        var count: usize = 0;
        for (client.events.items) |event| {
            if (std.mem.eql(u8, event.method, "Runtime.consoleAPICalled") and std.mem.eql(u8, event.session.?, session)) count += 1;
        }
        try testing.expectEqual(16_384, count);
    }
}

test "a reply keeps its route through ancestor detach and context disposal" {
    var world: World = undefined;
    try world.start(&.{}, .{});
    defer world.stop();
    const client = try world.client();
    defer client.close();
    for ([_][]const u8{ "Target.detachFromTarget", "Target.disposeBrowserContext" }) |method| {
        const page = try client.openPage();
        const inner = try attachBelow(client, try attachBelow(client, page.session));
        client.events.clearRetainingCapacity();
        const params = try std.fmt.allocPrint(client.arena.allocator(), "{{\"sessionId\":\"{s}\",\"browserContextId\":\"{s}\"}}", .{ page.session, page.context });
        const request = try client.send(inner, method, params);
        const answer = try client.answer(request);
        try testing.expectEqual(request, answer.object.get("id").?.integer);
        try testing.expectEqualStrings(inner, answer.object.get("sessionId").?.string);
        try testing.expectEqual(0, answer.object.get("result").?.object.count());
        try testing.expectEqualStrings(page.session, (try client.event(null, "Target.detachedFromTarget")).string("sessionId"));
        for ([_][]const u8{ page.session, inner }) |gone| try testing.expectEqualStrings("Session with given id not found.", try client.refusal(gone, "Target.getTargets", "{}"));
    }
}

test "sessions go only so deep" {
    var world: World = undefined;
    try world.start(&.{}, .{});
    defer world.stop();
    const client = try world.client();
    defer client.close();
    const first = try attachBelow(client, null);
    var last = first;
    for (1..16) |_| last = try attachBelow(client, last);
    try testing.expectEqualStrings("Too many sessions within each other", try client.refusal(last, "Target.attachToBrowserTarget", "{}"));
    try testing.expectEqualStrings("Too many sessions within each other", try client.refusal(last, "Target.attachToTarget", try startParams(client)));
    // What attaches by itself still does, and other clients open pages.
    _ = try client.call(last, "Target.setAutoAttach", "{\"autoAttach\":true,\"flatten\":true}");
    _ = try client.event(last, "Target.attachedToTarget");
    _ = try client.call(null, "Target.createTarget", "{\"url\":\"about:blank\"}");
    _ = try client.event(last, "Target.attachedToTarget");
    const params = try std.fmt.allocPrint(client.arena.allocator(), "{{\"sessionId\":\"{s}\"}}", .{first});
    _ = try client.call(null, "Target.detachFromTarget", params);
    try testing.expectEqualStrings(first, (try client.event(null, "Target.detachedFromTarget")).string("sessionId"));
    try testing.expectEqualStrings("Session with given id not found.", try client.refusal(last, "Target.getTargets", "{}"));
}

test "a page waits for the sessions before it goes to its address" {
    var world: World = undefined;
    try world.start(&.{.{ "/", .{ .headers = "Content-Type: text/html\r\n", .body = "<script>document.title = first + 'there'</script>" } }}, .{});
    defer world.stop();
    const client = try world.client();
    defer client.close();
    _ = try client.call(null, "Target.setAutoAttach", "{\"autoAttach\":true,\"waitForDebuggerOnStart\":true,\"flatten\":true}");
    _ = try client.event(null, "Target.attachedToTarget");
    const url = try world.url("/");
    defer testing.allocator.free(url);
    const params = try std.fmt.allocPrint(client.arena.allocator(), "{{\"url\":\"{s}\"}}", .{url});
    _ = try client.call(null, "Target.createTarget", params);
    const session = (try client.event(null, "Target.attachedToTarget")).string("sessionId");
    _ = try client.call(session, "Page.enable", "{}");
    _ = try client.call(session, "Page.addScriptToEvaluateOnNewDocument", "{\"source\":\"window.first = '!'\"}");
    // Time enough for a page that does not wait.
    _ = try client.call(session, "Runtime.evaluate", "{\"awaitPromise\":true,\"expression\":\"new Promise(done => setTimeout(done, 300))\"}");
    try testing.expectEqual(0, world.site.count());
    _ = try client.call(session, "Runtime.runIfWaitingForDebugger", "{}");
    _ = try client.event(session, "Page.loadEventFired");
    try testing.expectEqualStrings("!there", (try client.call(session, "Runtime.evaluate", "{\"expression\":\"document.title\"}")).object.get("result").?.object.get("value").?.string);
}

test "two clients of one page" {
    var world: World = undefined;
    try world.start(&.{}, .{});
    defer world.stop();
    const clients = [_]*Client{ try world.client(), try world.client() };
    defer for (clients) |client| client.close();
    const target = (try clients[0].call(null, "Target.createTarget", "{\"url\":\"about:blank\"}")).object.get("targetId").?.string;
    const params = try std.fmt.allocPrint(clients[0].arena.allocator(), "{{\"targetId\":\"{s}\",\"flatten\":true}}", .{target});
    var sessions: [2][]const u8 = undefined;
    for (clients, &sessions) |client, *session| {
        session.* = (try client.call(null, "Target.attachToTarget", params)).object.get("sessionId").?.string;
        // The second one hears of the context that the first one knows already.
        _ = try client.call(session.*, "Runtime.enable", "{}");
        _ = try client.event(session.*, "Runtime.executionContextCreated");
    }
    try testing.expectEqual(null, clients[0].seen(sessions[0], "Runtime.executionContextCreated"));

    // Both ask with the same number and wait. The second one is done first.
    const wait = "{\"awaitPromise\":true,\"returnByValue\":true,\"expression\":\"new Promise(done => window.";
    try clients[0].sendAs(500, sessions[0], "Runtime.evaluate", wait ++ "one = done)\"}");
    _ = try clients[0].call(sessions[0], "Runtime.evaluate", "{\"expression\":\"0\"}");
    try clients[1].sendAs(500, sessions[1], "Runtime.evaluate", wait ++ "two = done)\"}");
    _ = try clients[1].call(sessions[1], "Runtime.evaluate", "{\"expression\":\"two('second')\"}");
    _ = try clients[0].call(sessions[0], "Runtime.evaluate", "{\"expression\":\"0\"}");
    try testing.expect(!clients[0].answers.contains(500));
    _ = try clients[1].call(sessions[1], "Runtime.evaluate", "{\"expression\":\"one('first')\"}");
    for (clients, [_][]const u8{ "first", "second" }) |client, expected| {
        const result = (try client.answer(500)).object.get("result").?.object.get("result").?;
        try testing.expectEqualStrings(expected, result.object.get("value").?.string);
    }

    // What one turns off goes on for the other.
    _ = try clients[1].call(sessions[1], "Runtime.disable", "{}");
    _ = try clients[1].call(sessions[1], "Page.navigate", "{\"url\":\"data:text/html,x\"}");
    _ = try clients[0].event(sessions[0], "Runtime.executionContextsCleared");
    _ = try clients[1].call(sessions[1], "Runtime.evaluate", "{\"expression\":\"0\"}");
    try testing.expectEqual(null, clients[1].seen(sessions[1], "Runtime.executionContextsCleared"));
}

test "what a client leaves behind" {
    var world: World = undefined;
    try world.start(&.{}, .{});
    defer world.stop();
    const first = try world.client();
    const page = page: {
        defer first.close();
        const page = try first.openPage();
        _ = page;
        // The page of the start, which stays, gets a script and a size.
        const session = (try first.call(null, "Target.attachToTarget", try startParams(first))).object.get("sessionId").?.string;
        _ = try first.call(session, "Runtime.enable", "{}");
        _ = try first.call(session, "Page.addScriptToEvaluateOnNewDocument", "{\"source\":\"window.left = 1\"}");
        _ = try first.call(session, "Emulation.setDeviceMetricsOverride", "{\"width\":300,\"height\":200,\"deviceScaleFactor\":1,\"mobile\":false}");
        break :page session;
    };
    _ = page;
    const second = try world.client();
    defer second.close();
    // The browser hears of the end of a connection in its own time.
    while ((try second.call(null, "Target.getTargets", "{}")).object.get("targetInfos").?.array.items.len > 1) try std.Io.sleep(io, .fromMilliseconds(5), .awake);
    const session = (try second.call(null, "Target.attachToTarget", try startParams(second))).object.get("sessionId").?.string;
    _ = try second.call(session, "Runtime.enable", "{}");
    _ = try second.event(session, "Runtime.executionContextCreated");
    _ = try second.call(session, "Page.navigate", "{\"url\":\"data:text/html,x\"}");
    const left = try second.call(session, "Runtime.evaluate", "{\"expression\":\"typeof left + innerWidth\"}");
    try testing.expectEqualStrings("undefined1280", left.object.get("result").?.object.get("value").?.string);
}

/// To attach to the page of the start.
fn startParams(client: *Client) ![]const u8 {
    const targets = (try client.call(null, "Target.getTargets", "{}")).object.get("targetInfos").?.array.items;
    return std.fmt.allocPrint(client.arena.allocator(), "{{\"targetId\":\"{s}\",\"flatten\":true}}", .{targets[0].object.get("targetId").?.string});
}

test "messages that nobody can answer" {
    var world: World = undefined;
    try world.start(&.{}, .{ .browser = .{ .limits = .{ .max_message_bytes = 4096 } } });
    defer world.stop();
    const client = try world.client();
    defer client.close();
    for ([_][2][]const u8{
        .{ "{", "Message must be a valid JSON" },
        .{ "{\"method\":\"Page.enable\"}", "Message must have integer 'id' property" },
    }) |case| {
        try client.sendText(case[0]);
        try testing.expectEqualStrings(case[1], (try client.answer(0)).object.get("error").?.object.get("message").?.string);
    }
    try testing.expectEqualStrings("'Browser.nothing' wasn't found", try client.refusal(null, "Browser.nothing", "{}"));
    try testing.expectEqualStrings("Invalid parameters", try client.refusal(null, "Target.createTarget", "{\"url\":1}"));
    try testing.expectEqualStrings("Only flat sessions are supported", try client.refusal(null, "Target.setAutoAttach", "{\"autoAttach\":true}"));
    try testing.expectEqualStrings("No target with given id found", try client.refusal(null, "Target.closeTarget", "{\"targetId\":\"x\"}"));

    const page = try client.openPage();
    const long: [3000]u8 = comptime @splat('a');
    // Within the limit of the connection, and so within that of the page.
    try page.expect("'" ++ &long ++ "'.length + ''", "3000");
    const longer: [5000]u8 = comptime @splat('a');
    try client.sendText(&longer);
    try testing.expectError(error.ClosedForSize, client.answer(-1));
}

test "each session hears where the nodes are that it gets the numbers of" {
    var world: World = undefined;
    try world.start(&.{}, .{});
    defer world.stop();
    var clients: [3]*Client = undefined;
    for (&clients) |*client| client.* = try world.client();
    defer for (clients) |client| client.close();
    const target = (try clients[0].call(null, "Target.createTarget", "{\"url\":\"data:text/html,<main></main>\"}")).object.get("targetId").?.string;
    const params = try std.fmt.allocPrint(clients[0].arena.allocator(), "{{\"targetId\":\"{s}\",\"flatten\":true}}", .{target});
    var sessions: [3][]const u8 = undefined;
    for (clients, &sessions) |client, *session| session.* = (try client.call(null, "Target.attachToTarget", params)).object.get("sessionId").?.string;
    const wait = "{\"awaitPromise\":true,\"expression\":\"new Promise(done => { const at = () => document.querySelector('main') ? done() : setTimeout(at, 5); at() })\"}";
    _ = try clients[2].call(sessions[2], "Runtime.evaluate", wait);
    for (clients[0..2], sessions[0..2]) |client, session| _ = try client.call(session, "DOM.getDocument", "{}");

    const search = "{\"query\":\".new\"}";
    _ = try clients[2].call(sessions[2], "Runtime.evaluate", "{\"expression\":\"document.querySelector('main').innerHTML = '<div><a class=new></a></div>'\"}");
    for (clients, sessions, [_]bool{ true, true, false }, 0..) |client, session, hears, i| {
        const found = (try client.call(session, "DOM.performSearch", search)).object.get("searchId").?.string;
        const range = try std.fmt.allocPrint(client.arena.allocator(), "{{\"searchId\":\"{s}\",\"fromIndex\":0,\"toIndex\":1}}", .{found});
        const id = (try client.call(session, "DOM.getSearchResults", range)).object.get("nodeIds").?.array.items[0].integer;
        // The one after it has heard nothing of that.
        for (clients[i + 1 ..], sessions[i + 1 ..]) |other, name| {
            _ = try other.call(name, "Runtime.evaluate", "{\"expression\":\"0\"}");
            try testing.expectEqual(null, other.seen(name, "DOM.setChildNodes"));
        }
        var last: i64 = 0;
        while (client.seen(session, "DOM.setChildNodes")) |event| last = event.params.object.get("nodes").?.array.items[0].object.get("nodeId").?.integer;
        try testing.expectEqual(if (hears) id else 0, last);
    }

    // One that turns the events off, and one that leaves its session.
    const adds = "{\"expression\":\"document.querySelector('.new').append(document.createElement('i')); document.querySelector('main').append('x')\"}";
    _ = try clients[0].call(sessions[0], "DOM.disable", "{}");
    _ = try clients[2].call(sessions[2], "Runtime.evaluate", adds);
    _ = try clients[1].event(sessions[1], "DOM.childNodeCountUpdated");
    _ = try clients[0].call(sessions[0], "Runtime.evaluate", "{\"expression\":\"0\"}");
    const leave = try std.fmt.allocPrint(clients[1].arena.allocator(), "{{\"sessionId\":\"{s}\"}}", .{sessions[1]});
    _ = try clients[1].call(null, "Target.detachFromTarget", leave);
    clients[1].events.clearRetainingCapacity();
    _ = try clients[2].call(sessions[2], "Runtime.evaluate", adds);
    _ = try clients[1].call(null, "Browser.getVersion", "{}");
    for (clients) |client| for (client.events.items) |event| try testing.expect(!std.mem.startsWith(u8, event.method, "DOM.childNode"));
}

test "a client has no more sessions than it may, and others are not in its way" {
    var world: World = undefined;
    try world.start(&.{}, .{ .browser = .{ .max_sessions = 4 } });
    defer world.stop();
    const client = try world.client();
    defer client.close();
    const other = try world.client();
    defer other.close();
    const outer = try attachBelow(client, null);
    const inner = try attachBelow(client, outer);
    _ = try client.call(inner, "Target.setAutoAttach", "{\"autoAttach\":true,\"waitForDebuggerOnStart\":false,\"flatten\":true}");
    try testing.expectEqualStrings("Too many sessions", try client.refusal(inner, "Target.attachToBrowserTarget", "{}"));
    try testing.expectEqualStrings("Too many sessions", try client.refusal(inner, "Target.setAutoAttach", "{\"autoAttach\":true,\"flatten\":true,\"filter\":[{}]}"));
    // The page that it would attach to by itself is there all the same.
    try (try other.openPage()).expect("'on'", "on");
    _ = try client.call(null, "Target.detachFromTarget", try std.fmt.allocPrint(client.arena.allocator(), "{{\"sessionId\":\"{s}\"}}", .{inner}));
    _ = try attachBelow(client, outer);
}

test "an unexpected worker exit retires attached targets before releasing the worker" {
    var world: World = undefined;
    try world.start(&.{}, .{});
    defer world.stop();
    const client = try world.client();
    defer client.close();
    const page = try client.openPage();
    try page.expect("'ready'", "ready");
    // Same exit notification as an order queue allocation failure. The
    // browser has not been asked to dispose of the context.
    world.server.browser.findContext(page.context).?.worker.stop();
    _ = try client.event(page.session, "Inspector.targetCrashed");
    _ = try client.event(null, "Target.detachedFromTarget");
    const contexts = try client.call(null, "Target.getBrowserContexts", "{}");
    try testing.expectEqual(0, contexts.object.get("browserContextIds").?.array.items.len);
    try testing.expectEqualStrings("Session with given id not found.", try client.refusal(page.session, "Page.enable", "{}"));
    try (try client.openPage()).expect("'alive'", "alive");
}
