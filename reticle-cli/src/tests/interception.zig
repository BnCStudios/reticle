//! Sessions that decide about the requests of a page.

const std = @import("std");
const client_mod = @import("client.zig");

const Client = client_mod.Client;
const Event = client_mod.Event;
const Page = client_mod.Page;
const World = client_mod.World;
const testing = std.testing;

const html = "Content-Type: text/html\r\n";
pub const routes = [_]@import("site").Route{
    .{ "/", .{ .headers = html, .body = "<script>var out = ''</script><script src=/a.js></script><script src=/b.js></script><title>first</title>" } },
    .{ "/two", .{ .headers = html, .body = "<title>second</title>" } },
    .{ "/framed", .{ .headers = html, .body = "<iframe></iframe><script>var out = ''</script><script src=/a.js></script>" } },
    .{ "/a.js", .{ .headers = "Content-Type: text/javascript\r\n", .body = "out += 'a'" } },
    .{ "/b.js", .{ .headers = "Content-Type: text/javascript\r\n", .body = "out += 'b'" } },
};
const scripts = "{\"handleAuthRequests\":true,\"patterns\":[{\"urlPattern\":\"*.js\"}]}";

fn about(client: *Client, paused: Event, more: []const u8) ![]const u8 {
    return std.fmt.allocPrint(client.arena.allocator(), "{{\"requestId\":\"{s}\"{s}}}", .{ paused.string("requestId"), more });
}

/// The page while its first script waits. The answer to the navigation is not read.
pub fn hold(world: *const World, page: Page) !Event {
    _ = try page.call("Page.enable", "{}");
    _ = try page.call("Fetch.enable", scripts);
    const url = try world.url("/");
    defer testing.allocator.free(url);
    _ = try page.go(url);
    return page.client.event(page.session, "Fetch.requestPaused");
}

test "a client decides while a script waits, and other messages keep their turn" {
    var world: World = undefined;
    try world.start(&routes, .{});
    defer world.stop();
    const client = try world.client();
    defer client.close();
    const page = try client.openPage();
    const first = try hold(&world, page);
    // It can only be answered when both scripts have run.
    const asked = try client.send(page.session, "Runtime.evaluate", "{\"expression\":\"out + document.title\",\"returnByValue\":true}");
    _ = try page.call("Fetch.continueRequest", try about(client, first, ""));
    const second = try client.event(page.session, "Fetch.requestPaused");
    try testing.expect(!client.answers.contains(asked));
    try testing.expectEqualStrings("Invalid InterceptionId.", try client.refusal(page.session, "Fetch.continueRequest", try about(client, first, "")));
    // out += 'mine'
    _ = try page.call("Fetch.fulfillRequest", try about(client, second, ",\"responseCode\":200,\"body\":\"b3V0ICs9ICdtaW5lJw==\""));
    const value = (try client.answer(asked)).object.get("result").?.object.get("result").?.object.get("value").?.string;
    try testing.expectEqualStrings("aminefirst", value);
}

test "a client reads the answer for a waiting script in parts" {
    var world: World = undefined;
    try world.start(&routes, .{});
    defer world.stop();
    const client = try world.client();
    defer client.close();
    const page = try client.openPage();
    const first = try hold(&world, page);
    _ = try page.call("Fetch.continueRequest", try about(client, first, ",\"interceptResponse\":true"));
    const answered = try client.event(page.session, "Fetch.requestPaused");
    const stream = (try page.call("Fetch.takeResponseBodyAsStream", try about(client, answered, ""))).object.get("stream").?.string;
    const read = try std.fmt.allocPrint(client.arena.allocator(), "{{\"handle\":\"{s}\"}}", .{stream});
    try testing.expectEqualStrings("b3V0ICs9ICdhJw==", (try page.call("IO.read", read)).object.get("data").?.string);
    _ = try page.call("IO.close", read);
    _ = try page.call("Fetch.disable", "{}");
    try page.expect("out", "ab");
}

test "a script still waits when a client sends a frame somewhere" {
    var world: World = undefined;
    try world.start(&routes, .{});
    defer world.stop();
    const client = try world.client();
    defer client.close();
    const page = try client.openPage();
    _ = try page.call("Page.enable", "{}");
    _ = try page.call("Fetch.enable", scripts);
    const url = try world.url("/framed");
    defer testing.allocator.free(url);
    _ = try page.go(url);
    const paused = try client.event(page.session, "Fetch.requestPaused");
    const frame = (try client.event(page.session, "Page.frameAttached")).string("frameId");
    const two = try world.url("/two");
    defer testing.allocator.free(two);
    const sent = try client.send(page.session, "Page.navigate", try std.fmt.allocPrint(client.arena.allocator(), "{{\"url\":\"{s}\",\"frameId\":\"{s}\"}}", .{ two, frame }));
    _ = try page.call("Fetch.continueRequest", try about(client, paused, ""));
    const there = (try client.answer(sent)).object.get("result").?.object;
    try testing.expectEqualStrings(frame, there.get("frameId").?.string);
    try testing.expect(there.get("errorText") == null);
    try page.expect("out + frames[0].document.title", "asecond");
}

test "only one session decides, and its end lets the requests go" {
    var world: World = undefined;
    try world.start(&routes, .{});
    defer world.stop();
    const client = try world.client();
    defer client.close();
    const second = try world.client();
    defer second.close();
    const page = try client.openPage();
    const params = try std.fmt.allocPrint(client.arena.allocator(), "{{\"targetId\":\"{s}\",\"flatten\":true}}", .{page.target});
    const other = (try second.call(null, "Target.attachToTarget", params)).object.get("sessionId").?.string;
    try testing.expectEqualStrings("Fetch domain is not enabled", try client.refusal(page.session, "Fetch.continueRequest", "{\"requestId\":\"interception-1\"}"));
    const paused = try hold(&world, page);
    // Even while the script waits.
    _ = try second.refusal(other, "Fetch.enable", "{}");
    try testing.expectEqualStrings("Fetch domain is not enabled", try second.refusal(other, "Fetch.continueRequest", try about(client, paused, "")));
    try testing.expectEqual(null, second.seen(other, "Fetch.requestPaused"));
    const detach = try std.fmt.allocPrint(client.arena.allocator(), "{{\"sessionId\":\"{s}\"}}", .{page.session});
    _ = try client.call(null, "Target.detachFromTarget", detach);
    const left: Page = .{ .client = second, .context = page.context, .target = page.target, .session = other };
    try left.expect("out + document.title", "abfirst");
    _ = try second.call(other, "Fetch.enable", "{}");
}

test "what ends a script ends its wait for a client as well" {
    const endless = "{\"expression\":\"for (let i = 0; ; i++) Math.abs(i)\"}";
    var world: World = undefined;
    try world.start(&routes, .{});
    defer world.stop();
    const client = try world.client();
    defer client.close();
    const page = try client.openPage();
    const arena = client.arena.allocator();
    for ([_][]const u8{ "Page.stopLoading", "Runtime.terminateExecution" }) |method| {
        _ = try hold(&world, page);
        _ = try page.call(method, "{}");
        // Neither file came.
        try page.expect("out + document.title", "first");
        // The other one was held as well.
        client.events.clearRetainingCapacity();
    }
    // The order for a page beside the one that waits comes out of the inbox before its script begins.
    const params = try std.fmt.allocPrint(arena, "{{\"url\":\"about:blank\",\"browserContextId\":\"{s}\"}}", .{page.context});
    const other = (try client.call(null, "Target.createTarget", params)).object.get("targetId").?.string;
    const beside = while (true) {
        const attached = try client.event(null, "Target.attachedToTarget");
        if (std.mem.eql(u8, attached.params.object.get("targetInfo").?.object.get("targetId").?.string, other)) break attached.string("sessionId");
    };
    const first = try hold(&world, page);
    const hanging = try client.send(beside, "Runtime.evaluate", endless);
    const ending = try client.send(beside, "Runtime.terminateExecution", "{}");
    _ = try page.call("Fetch.continueRequest", try about(client, first, ""));
    const second = try client.event(page.session, "Fetch.requestPaused");
    _ = try page.call("Fetch.continueRequest", try about(client, second, ""));
    const refusal = (try client.answer(hanging)).object.get("error") orelse return error.NotRefused;
    try testing.expectEqualStrings("Execution was terminated", refusal.object.get("message").?.string);
    try testing.expect((try client.answer(ending)).object.contains("result"));
    try page.expect("out + document.title", "abfirst");
}

test "a page whose script waits can be left and closed" {
    var world: World = undefined;
    try world.start(&routes, .{});
    defer world.stop();
    const client = try world.client();
    defer client.close();
    const page = try client.openPage();
    _ = try hold(&world, page);
    const url = try world.url("/two");
    defer testing.allocator.free(url);
    _ = try page.go(url);
    try page.expect("document.title", "second");
    // The other script was not asked for behind the client's back.
    try testing.expectEqual(2, world.site.count());
    _ = try hold(&world, page);
    const close = try std.fmt.allocPrint(client.arena.allocator(), "{{\"targetId\":\"{s}\"}}", .{page.target});
    _ = try client.call(null, "Target.closeTarget", close);
    // The whole browser ends as well while a script waits.
    _ = try hold(&world, try client.openPage());
}

test "two paused tabs in one context decide independently" {
    var world: World = undefined;
    try world.start(&routes, .{});
    defer world.stop();
    const client = try world.client();
    defer client.close();
    const a = try client.openPage();
    const params = try client.arena.allocator().print("{{\"url\":\"about:blank\",\"browserContextId\":\"{s}\"}}", .{a.context});
    const target = (try client.call(null, "Target.createTarget", params)).object.get("targetId").?.string;
    const attached = try client.event(null, "Target.attachedToTarget");
    try testing.expectEqualStrings(target, attached.params.object.get("targetInfo").?.object.get("targetId").?.string);
    const b: Page = .{ .client = client, .context = a.context, .target = target, .session = attached.string("sessionId") };
    const first = try hold(&world, a);
    const pending = try client.send(a.session, "Runtime.evaluate", "{\"expression\":\"out\",\"returnByValue\":true}");
    const second = try hold(&world, b);
    // IDs have meaning only on their own page.
    try testing.expectEqualStrings(first.string("requestId"), second.string("requestId"));
    const invalid = try about(client, second, ",\"headers\":[{\"name\":\"hOsT\",\"value\":\"example.org\"}]");
    try testing.expectEqualStrings("Unsafe header: Host", try client.refusal(b.session, "Fetch.continueRequest", invalid));
    _ = try b.call("Fetch.disable", "{}");
    try b.expect("out + document.title", "abfirst");
    try testing.expect(!client.answers.contains(pending));
    _ = try a.call("Fetch.fulfillRequest", try about(client, first, ",\"responseCode\":200,\"body\":\"b3V0ICs9ICdtaW5lJw==\""));
    _ = try a.call("Fetch.disable", "{}");
    const reply = (try client.answer(pending)).object;
    try testing.expectEqualStrings(a.session, reply.get("sessionId").?.string);
    try testing.expectEqualStrings("mineb", reply.get("result").?.object.get("result").?.object.get("value").?.string);
}
