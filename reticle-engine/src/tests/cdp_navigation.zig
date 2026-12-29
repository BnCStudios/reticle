//! `Page.navigate` with a host that loads documents, and what a client hears of the network.

const std = @import("std");
const engine_mod = @import("engine");
const Client = @import("cdp_client.zig").Client;

const loads = engine_mod.loads;
const testing = std.testing;

const go = "Page.navigate {\"frameId\":\"F1\",\"url\":";

/// The next events of the network as they are, but for the numbers of time.
fn network(c: *Client) ![]const u8 {
    const a = c.arena.allocator();
    var out: std.ArrayList(u8) = .empty;
    while (c.engine.popDevToolsEvent()) |event| {
        defer testing.allocator.free(event);
        const root = (try std.json.parseFromSliceLeaky(std.json.Value, a, event, .{ .allocate = .alloc_always })).object;
        const method = (root.get("method") orelse continue).string;
        if (!std.mem.startsWith(u8, method, "Network.")) continue;
        const params = root.get("params").?.object;
        try out.print(a, "{s} {s}", .{ method["Network.".len..], params.get("requestId").?.string });
        if (params.get("loaderId")) |loader| try out.print(a, " {s} {s} {s}", .{ loader.string, params.get("frameId").?.string, params.get("type").?.string });
        if (params.get("request")) |request| try out.print(a, " {s} {s} for {s}", .{ request.object.get("method").?.string, request.object.get("url").?.string, params.get("documentURL").?.string });
        if (params.get("response")) |response| {
            const r = response.object;
            try testing.expect(!params.get("hasExtraInfo").?.bool);
            try out.print(a, " {d} {s} {s} {s} {f}", .{ r.get("status").?.integer, r.get("statusText").?.string, r.get("mimeType").?.string, r.get("url").?.string, std.json.fmt(r.get("headers").?, .{}) });
        }
        if (params.get("encodedDataLength")) |length| try out.print(a, " {d}", .{length.integer});
        if (params.get("errorText")) |text| try out.print(a, " {s}", .{text.string});
        try out.append(a, '\n');
    }
    return out.items;
}

test "the answer comes with the document that the host loads" {
    var c: Client = try .init(.{});
    defer c.deinit();
    for ([_][]const u8{ "Page.enable", "Runtime.enable", "Network.enable" }) |message| _ = try c.send(message);
    _ = try c.heard();

    try c.expect(go ++ "\"https://site.example/a?b#c\"}", "later");
    try c.expectHeard("");
    var wanted = c.engine.takeUnloadedNavigation().?;
    defer wanted.deinit(testing.allocator);
    try testing.expectEqualStrings("https://site.example/a?b#c", wanted.url);
    const headers = [_]engine_mod.FetchHeader{ .{ .name = "Content-Type", .value = "text/html" }, .{ .name = "Set-Cookie", .value = "a=1" }, .{ .name = "set-cookie", .value = "b=2" } };
    try c.engine.navigateHtmlWithHeaders(wanted.url, "<title>no</title>", .{ .status = 404, .status_text = "Not Found", .all = &headers });

    const url = "https://site.example/a?b#c";
    const first = c.engine.popDevToolsEvent().?;
    defer testing.allocator.free(first);
    try testing.expectEqualStrings("{\"method\":\"Network.requestWillBeSent\",\"params\":{\"requestId\":\"loader-2\",\"timestamp\":0,\"loaderId\":\"loader-2\",\"type\":\"Document\",\"frameId\":\"F1\",\"documentURL\":\"" ++ url ++ "\",\"request\":{\"url\":\"" ++ url ++ "\",\"method\":\"GET\",\"headers\":{},\"mixedContentType\":\"none\",\"initialPriority\":\"High\",\"referrerPolicy\":\"strict-origin-when-cross-origin\"},\"wallTime\":1700000000,\"initiator\":{\"type\":\"other\"},\"redirectHasExtraInfo\":false,\"hasUserGesture\":false}}", first);
    const second = c.engine.popDevToolsEvent().?;
    defer testing.allocator.free(second);
    const shown = second[std.mem.indexOf(u8, second, "\"status\"").?..std.mem.indexOf(u8, second, ",\"connectionReused\"").?];
    try testing.expectEqualStrings("\"status\":404,\"statusText\":\"Not Found\",\"mimeType\":\"text/html\",\"charset\":\"\",\"headers\":{\"Content-Type\":\"text/html\",\"Set-Cookie\":\"a=1\\nb=2\"}", shown);
    try c.expectHeard(
        \\answer 7 "result":{"frameId":"F1","loaderId":"loader-2","isDownload":false}}
        \\Runtime.executionContextsCleared
        \\Page.frameNavigated loader-2 https://site.example/a?b#c
        \\Runtime.executionContextCreated 2 https://site.example
        \\Page.domContentEventFired
        \\Page.loadEventFired
        \\Page.frameStoppedLoading
        \\
    );
}

test "a navigation that comes to nothing" {
    var c: Client = try .init(.{});
    defer c.deinit();
    try c.expect(go ++ "\"https://no.example/\"}", "later");
    try c.expect(go ++ "\"https://site.example/\"}", "later");
    try c.expectHeard("answer 7 \"result\":{\"frameId\":\"F1\",\"errorText\":\"net::ERR_ABORTED\",\"isDownload\":false}}\n");
    try c.engine.failNavigation("net::ERR_CONNECTION_REFUSED");
    try c.expectHeard("answer 7 \"result\":{\"frameId\":\"F1\",\"errorText\":\"net::ERR_CONNECTION_REFUSED\",\"isDownload\":false}}\n");
    // Nobody waits any more.
    try c.engine.failNavigation("net::ERR_CONNECTION_REFUSED");
    try c.engine.navigateHtml("https://site.example/", "");
    try c.expectHeard("");
    try c.expect("Page.navigate {\"frameId\":\"F2\",\"url\":\"about:blank\"}", "\"error\":{\"code\":-32000,\"message\":\"No frame with given id found\"}");
    try c.expect("Page.navigate", "\"error\":{\"code\":-32602,\"message\":\"url: a string is required\"}");
    try c.expect(go ++ "\"about:blank\"}", "\"result\":{\"frameId\":\"F1\",\"loaderId\":\"loader-3\",\"isDownload\":false}");
}

test "a document can change its address" {
    var c: Client = try .init(.{});
    defer c.deinit();
    try c.engine.navigateHtml("https://site.example/", "");
    _ = try c.send("Page.enable");
    try c.expect(go ++ "\"https://site.example/#two\"}", "\"result\":{\"frameId\":\"F1\",\"isDownload\":false}");
    _ = try c.engine.evalJs("history.pushState(null, '', '/three')");
    _ = try c.engine.evalJs("history.back()");
    for ([_][]const u8{
        "{\"method\":\"Page.navigatedWithinDocument\",\"params\":{\"frameId\":\"F1\",\"url\":\"https://site.example/#two\",\"navigationType\":\"fragment\"}}",
        "{\"method\":\"Page.navigatedWithinDocument\",\"params\":{\"frameId\":\"F1\",\"url\":\"https://site.example/three\",\"navigationType\":\"historyApi\"}}",
        "{\"method\":\"Page.navigatedWithinDocument\",\"params\":{\"frameId\":\"F1\",\"url\":\"https://site.example/#two\",\"navigationType\":\"fragment\"}}",
    }) |expected| {
        const event = while (c.engine.popDevToolsEvent()) |event| {
            if (std.mem.startsWith(u8, event, "{\"method\":\"Page.navigated")) break event;
            testing.allocator.free(event);
        } else return testing.expectEqualStrings(expected, "no event");
        defer testing.allocator.free(event);
        try testing.expectEqualStrings(expected, event);
    }
}

const Host = struct {
    later: u64 = 0,

    fn load(ctx: ?*anyopaque, request: loads.Request) anyerror!loads.Reply {
        const self: *Host = @ptrCast(@alignCast(ctx.?));
        if (std.mem.endsWith(u8, request.url, "gone.js")) return .failed;
        if (std.mem.endsWith(u8, request.url, ".css")) return .{ .answer = .{ .headers = &.{.{ .name = "content-type", .value = "text/css; charset=utf-8" }}, .body = "p{}" } };
        self.later = request.id;
        return .later;
    }
};

test "a client hears of the files of a page" {
    var host: Host = .{};
    var c: Client = try .init(.{ .loader = .{ .ctx = &host, .load = Host.load } });
    defer c.deinit();
    _ = try c.send("Network.enable");
    try c.engine.navigateHtml("https://site.example/", "<link rel=stylesheet href=/s.css><script src=/gone.js></script><script>const s = document.createElement('script'); s.src = '/late.js'; document.body.append(s)</script>");
    const all = try network(&c);
    for ([_][]const u8{
        "requestWillBeSent loader-2 loader-2 F1 Document GET https://site.example/ for https://site.example/\n",
        "responseReceived loader-2 loader-2 F1 Document 200 OK text/html https://site.example/ {\"content-type\":\"text/html\"}\nloadingFinished loader-2 167\n",
        " loader-2 F1 Stylesheet GET https://site.example/s.css for https://site.example/\n",
        " loader-2 F1 Stylesheet 200 OK text/css https://site.example/s.css {\"content-type\":\"text/css; charset=utf-8\"}\n",
        " loader-2 F1 Script GET https://site.example/gone.js for https://site.example/\n",
        " net::ERR_FAILED\n",
        " loader-2 F1 Script GET https://site.example/late.js for https://site.example/\n",
    }) |line| if (std.mem.indexOf(u8, all, line) == null) try testing.expectEqualStrings(line, all);
    try c.engine.finishLoad(host.later, .{ .status = 503, .body = "12345" });
    const a = c.arena.allocator();
    const id = host.later;
    try testing.expectEqualStrings(try std.fmt.allocPrint(a, "responseReceived req-{d} loader-2 F1 Script 503 Service Unavailable  https://site.example/late.js {{}}\nloadingFinished req-{d} 5\n", .{ id, id }), try network(&c));
}

test "a client says from where the user comes" {
    var c: Client = try .init(.{});
    defer c.deinit();
    try c.expect("Page.navigate {\"url\":\"https://site.example/a\",\"referrer\":\"https://other.example/b\",\"referrerPolicy\":\"unsafeUrl\"}", "later");
    var wanted = c.engine.takeUnloadedNavigation().?;
    defer wanted.deinit(testing.allocator);
    try testing.expectEqualStrings("https://other.example/b", wanted.referrer.?.url);
    try testing.expectEqualStrings("unsafe-url", wanted.referrer.?.policy);
    try c.expect("Page.navigate {\"url\":\"https://site.example/a\",\"referrer\":\"\"}", "later");
    var other = c.engine.takeUnloadedNavigation().?;
    defer other.deinit(testing.allocator);
    try testing.expectEqual(null, other.referrer);
    const wrong = "\"error\":{\"code\":-32602,\"message\":\"Invalid ";
    try c.expect("Page.navigate {\"url\":\"https://site.example/a\",\"referrer\":\"nowhere\"}", wrong ++ "referrerURL\"}");
    try c.expect("Page.navigate {\"url\":\"https://site.example/a\",\"referrerPolicy\":\"unsafe-url\"}", wrong ++ "referrerPolicy\"}");
}
