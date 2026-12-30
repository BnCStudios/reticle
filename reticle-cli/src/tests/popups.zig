//! Windows that pages open.

const std = @import("std");
const client_mod = @import("client.zig");

const Client = client_mod.Client;
const Event = client_mod.Event;
const Page = client_mod.Page;
const World = client_mod.World;
const io = std.testing.io;
const testing = std.testing;

const html = "Content-Type: text/html\r\n";
const listening = "<script>var got = []; onmessage = e => { got.push(e.data); from = e.source; origin_ = e.origin }</script>";
const routes = [_]@import("site").Route{
    .{ "/", .{ .headers = html, .body = "<title>opener</title><a id=blank target=_blank href=/child>x</a><a id=named target=side href=/child>x</a>" ++
        "<a id=tied target=_blank rel=opener href=/child>x</a><form id=form method=post target=_blank action=/posted><input name=q value='x y'></form>" ++ listening } },
    .{ "/child", .{ .headers = html, .body = "<title>child</title>" ++ listening ++ "<script>opener?.postMessage('here', '*')</script>" } },
    .{ "/other", .{ .headers = html, .body = "<title>other</title>" } },
    .{ "POST /posted", .{ .headers = html, .body = "<title>posted</title>" } },
    .{ "/sandboxed", .{ .headers = html, .body = "<iframe sandbox='allow-scripts allow-popups' src=/inner></iframe>" ++
        "<iframe sandbox='allow-scripts allow-same-origin' src=/inner></iframe>" ++
        "<iframe sandbox='allow-scripts allow-same-origin allow-popups' src=/inner></iframe>" ++ listening } },
    .{ "/inner", .{ .headers = html, .body = "<script>onmessage = () => parent.postMessage(String(open('/child') !== null), '*')</script>" } },
};

/// A script that counts as something that the user did.
fn act(page: Page, script: []const u8) ![]const u8 {
    const params = try page.client.arena.allocator().print("{{\"expression\":{f},\"returnByValue\":true,\"userGesture\":true}}", .{std.json.fmt(script, .{})});
    const result = (try page.call("Runtime.evaluate", params)).object.get("result").?;
    return (result.object.get("value") orelse return error.TestUnexpectedResult).string;
}

fn until(page: Page, script: []const u8, expected: []const u8) !void {
    while (!std.mem.eql(u8, (try page.value(script)).string, expected)) try std.Io.sleep(io, .fromMilliseconds(5), .awake);
}

fn openSite(world: *World, client: *Client, path: []const u8) !Page {
    const page = try client.openPage();
    const url = try world.url(path);
    defer testing.allocator.free(url);
    _ = try page.go(url);
    try until(page, "document.readyState", "complete");
    return page;
}

/// The next window, which waits.
fn nextWindow(opener: Page) !struct { page: Page, info: std.json.ObjectMap } {
    const attached = try opener.client.event(null, "Target.attachedToTarget");
    const info = attached.params.object.get("targetInfo").?.object;
    try testing.expectEqualStrings(opener.target, info.get("openerId").?.string);
    try testing.expectEqualStrings(opener.context, info.get("browserContextId").?.string);
    try testing.expect(attached.params.object.get("waitingForDebugger").?.bool);
    return .{ .info = info, .page = .{ .client = opener.client, .context = opener.context, .target = info.get("targetId").?.string, .session = attached.string("sessionId") } };
}

fn letGo(page: Page) !void {
    _ = try page.call("Runtime.runIfWaitingForDebugger", "{}");
}

test "a window waits for its clients, and the two talk to each other" {
    var world: World = undefined;
    try world.start(&routes, .{});
    defer world.stop();
    const client = try world.client();
    defer client.close();
    const first = try openSite(&world, client, "/");
    _ = try first.call("Page.enable", "{}");
    try testing.expectEqualStrings("object,false,true,0,true", try act(first, "w = open('/child', 'side', 'width=300,height=200'); [typeof w, w.closed, w === w.window, w.length, w.opener === null].join()"));
    const told = try client.event(first.session, "Page.windowOpen");
    try testing.expectEqualStrings("side", told.string("windowName"));
    try testing.expect(std.mem.endsWith(u8, told.string("url"), "/child"));
    try testing.expectEqualStrings("width=300", told.params.object.get("windowFeatures").?.array.items[0].string);

    const next = try nextWindow(first);
    const second = next.page;
    try testing.expect(next.info.get("canAccessOpener").?.bool);
    try testing.expectEqualStrings(first.target, next.info.get("openerFrameId").?.string);
    try second.expect("location.href + innerWidth + ' ' + innerHeight + name", "about:blank300 200side");
    const tree = try second.call("Page.getFrameTree", "{}");
    try testing.expectEqualStrings(":", tree.object.get("frameTree").?.object.get("frame").?.object.get("url").?.string);
    _ = try second.call("Page.enable", "{}");
    try letGo(second);
    const shown = try client.event(second.session, "Page.frameNavigated");
    try testing.expect(std.mem.endsWith(u8, shown.params.object.get("frame").?.object.get("url").?.string, "/child"));
    try until(first, "got.join()", "here");
    try first.expect("String(from === w)", "true");
    try second.expect("[document.title, typeof opener, opener.closed].join()", "child,object,false");
    const sent = world.site.request("GET /child ").?;
    try testing.expect(std.mem.indexOf(u8, sent, "\r\nReferer: http://127.0.0.1:") != null);

    // What goes over is a copy.
    _ = try first.value("got = []; w.postMessage((a => (a.self = a, a))({ list: [1, , 'z'], when: new Date(5), map: new Map([[1n, new Set(['s'])]]), bytes: new Uint8Array([7, 8]), re: /a/g, bad: new RangeError('no') }), location.origin), 1");
    try until(second, "String(got.length)", "1");
    try second.expect("m = got[0]; [m.self === m, m.list.length, 1 in m.list, m.list[2], m.when.getTime(), m.map.get(1n).has('s'), m.bytes[1], m.re.flags, m.bad instanceof RangeError, m.bad.message, origin_ === location.origin].join()", "true,3,false,z,5,true,8,g,true,no,true");
    _ = try second.value("from.postMessage('back', '*'), 1");
    try until(first, "got.join()", "back");
    try first.expect("try { w.postMessage(() => 1, '*') } catch (e) { e.name }", "DataCloneError");
    try first.expect("try { w.document } catch (e) { e.name }", "SecurityError");
    // For documents of another origin only.
    _ = try first.value("w.postMessage('lost', 'https://other.test'); w.postMessage('last', '*'), 1");
    try until(second, "String(got.at(-1))", "last");
    try second.expect("String(got.length)", "2");

    // The name finds it again, and a script can send it on and close it.
    try testing.expectEqualStrings("true", try act(first, "String(open('/other', 'side') === w)"));
    try until(second, "document.title", "other");
    _ = try first.value("w.location = '/child', 1");
    try until(second, "document.title", "child");
    try testing.expectEqual(null, client.seen(null, "Target.attachedToTarget"));
    try first.expect("w.close(); String(w.closed)", "true");
    while (!std.mem.eql(u8, (try client.event(null, "Target.detachedFromTarget")).string("targetId"), second.target)) {}
    try first.expect("w.postMessage('nobody', '*'); String(w.closed)", "true");
}

test "links and forms open windows that know nothing of their opener, unless they say so" {
    var world: World = undefined;
    try world.start(&routes, .{});
    defer world.stop();
    const client = try world.client();
    defer client.close();
    const first = try openSite(&world, client, "/");
    for ([_]struct { []const u8, []const u8, bool }{
        .{ "blank.click(), ''", "child", false },
        .{ "tied.click(), ''", "child", true },
        .{ "named.click(), ''", "child", true },
        .{ "form.submit(), ''", "posted", false },
        .{ "String(open('/other', '', 'noopener'))", "other", false },
    }) |case| {
        const script, const title, const is_known = case;
        const answer = try act(first, script);
        if (answer.len > 0) try testing.expectEqualStrings("null", answer);
        const next = try nextWindow(first);
        try testing.expectEqual(is_known, next.info.get("canAccessOpener").?.bool);
        try letGo(next.page);
        try until(next.page, "document.title", title);
        try next.page.expect("String(opener !== null)", if (is_known) "true" else "false");
    }
    const form = world.site.request("POST /posted ").?;
    try testing.expect(std.mem.endsWith(u8, form, "\r\n\r\nq=x+y"));
    // The page itself stayed.
    try first.expect("document.title", "opener");
}

test "no window without the user, out of a sandbox, or beyond the limit" {
    var world: World = undefined;
    try world.start(&routes, .{});
    defer world.stop();
    const client = try world.client();
    defer client.close();
    const first = try openSite(&world, client, "/");
    try first.expect("blank.click(); String(open('/child'))", "null");
    // One for each thing that the user does.
    try testing.expectEqualStrings("true,null", try act(first, "[open('about:blank') !== null, String(open('about:blank'))].join()"));
    try testing.expectEqualStrings("SyntaxError", try act(first, "try { open('http://[') } catch (e) { e.name }"));
    var opened: usize = 1;
    while (std.mem.eql(u8, try act(first, "String(open() !== null)"), "true")) opened += 1;
    try testing.expectEqual(32, opened);

    const second = try openSite(&world, client, "/sandboxed");
    while (client.seen(null, "Target.attachedToTarget") != null) {}
    // What the user did in the page counts for a frame of its origin, if its sandbox lets it.
    for ([_][]const u8{ "false", "false,false", "false,false,true" }, 0..) |expected, i| {
        _ = try act(second, try client.arena.allocator().print("frames[{d}].postMessage('', '*'), ''", .{i}));
        try until(second, "String(got.length)", try client.arena.allocator().print("{d}", .{i + 1}));
        try second.expect("got.join()", expected);
    }
    try letGo((try nextWindow(second)).page);
    // The sandbox of the frame goes along.
    _ = try second.call("Runtime.enable", "{}");
    // The frames may come in any order. Only one has no origin.
    const inner = while (true) {
        const context = (try client.event(second.session, "Runtime.executionContextCreated")).params.object.get("context").?.object;
        if (std.mem.eql(u8, context.get("origin").?.string, "://")) break context;
    };
    _ = try second.call("Runtime.evaluate", try client.arena.allocator().print("{{\"expression\":\"open('/child'), 1\",\"contextId\":{d},\"userGesture\":true}}", .{inner.get("id").?.integer}));
    const third = (try nextWindow(second)).page;
    try letGo(third);
    try until(third, "document.title", "child");
    try third.expect("try { localStorage.length, 'free' } catch (e) { e.name }", "SecurityError");
}

test "a window that a script has opened closes itself, and one that a person opened stays" {
    var world: World = undefined;
    try world.start(&routes, .{});
    defer world.stop();
    const client = try world.client();
    defer client.close();
    const first = try openSite(&world, client, "/");
    _ = try act(first, "w = open('/child'), ''");
    const second = (try nextWindow(first)).page;
    try letGo(second);
    try until(second, "document.title", "child");
    _ = try second.value("setTimeout(close), 1");
    try until(first, "String(w.closed)", "true");
    _ = try first.go(try client.arena.allocator().print("http://127.0.0.1:{d}/other", .{world.site.port}));
    try first.expect("close(); document.title + closed", "otherfalse");
}

test "a page hears of what another one stores" {
    var world: World = undefined;
    try world.start(&routes, .{});
    defer world.stop();
    const client = try world.client();
    defer client.close();
    const first = try openSite(&world, client, "/other");
    const params = try client.arena.allocator().print("{{\"url\":\"http://127.0.0.1:{d}/other\",\"browserContextId\":\"{s}\"}}", .{ world.site.port, first.context });
    _ = try client.call(null, "Target.createTarget", params);
    const attached = try client.event(null, "Target.attachedToTarget");
    const second: Page = .{ .client = client, .context = first.context, .target = "", .session = attached.string("sessionId") };
    try letGo(second);
    try until(second, "document.title", "other");
    // Nobody asks the first page anything until it has heard of it.
    _ = try first.call("Runtime.enable", "{}");
    _ = try first.value("onstorage = e => console.log([e.key, e.oldValue, e.newValue, e.storageArea === localStorage].join()), 1");
    _ = try second.value("heard = 0; onstorage = () => heard++; localStorage.a = 1; localStorage.a = 2, 1");
    for ([_][]const u8{ "a,,1,true", "a,1,2,true" }) |expected| {
        const told = try client.event(first.session, "Runtime.consoleAPICalled");
        try testing.expectEqualStrings(expected, told.params.object.get("args").?.array.items[0].object.get("value").?.string);
    }
    try second.expect("String(heard)", "0");
}
