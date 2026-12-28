//! What clients of DevTools hear of requests that the host carries out, and what they may ask of it.

const std = @import("std");
const engine_mod = @import("engine");

const BrowserEngine = engine_mod.BrowserEngine;
const testing = std.testing;

const page_url = "https://site.example/page";

const Network = struct {
    asked: [8]struct { id: u64, network_id: u64, is_preflight: bool, is_xhr: bool } = undefined,
    count: usize = 0,

    fn start(ctx: ?*anyopaque, request: engine_mod.FetchRequest) anyerror!void {
        const self: *Network = @ptrCast(@alignCast(ctx.?));
        self.asked[self.count] = .{ .id = request.id, .network_id = request.network_id, .is_preflight = request.is_preflight, .is_xhr = request.is_xhr };
        self.count += 1;
    }

    fn last(self: *const Network) u64 {
        return self.asked[self.count - 1].id;
    }
};

fn open(network: *Network) !BrowserEngine {
    return openWith(.{ .fetcher = .{ .ctx = network, .start = Network.start } });
}

fn openWith(options: engine_mod.engine.EngineOptions) !BrowserEngine {
    var engine: BrowserEngine = try .init(testing.allocator, options);
    errdefer engine.deinit();
    try engine.navigateHtml(page_url, "<title>a</title>");
    try dispatch(&engine, "Network.enable", "{}", "\"result\":{}");
    while (engine.popDevToolsEvent()) |event| testing.allocator.free(event);
    return engine;
}

fn dispatch(engine: *BrowserEngine, method: []const u8, params: []const u8, expected: []const u8) !void {
    const message = try std.fmt.allocPrint(testing.allocator, "{{\"id\":1,\"method\":\"{s}\",\"params\":{s}}}", .{ method, params });
    defer testing.allocator.free(message);
    const answer = try engine.devtoolsDispatch(testing.allocator, message);
    defer testing.allocator.free(answer);
    errdefer std.debug.print("{s}\n", .{answer});
    try testing.expect(std.mem.indexOf(u8, answer, expected) != null);
}

/// The next event has that name and all of `parts`.
fn expectEvent(engine: *BrowserEngine, method: []const u8, parts: []const []const u8) !void {
    const event = engine.popDevToolsEvent() orelse return error.NoEvent;
    defer testing.allocator.free(event);
    errdefer std.debug.print("{s}\n", .{event});
    try testing.expectEqualStrings(method, event["{\"method\":\"".len..][0..method.len]);
    for (parts) |part| try testing.expect(std.mem.indexOf(u8, event, part) != null);
}

fn expectQuiet(engine: *BrowserEngine) !void {
    try testing.expectEqual(0, engine.devtoolsEventCount());
}

test "a preflight has events of its own, and a failure its reason" {
    var network: Network = .{};
    var engine = try open(&network);
    defer engine.deinit();
    _ = try engine.evalJs("var got; fetch('https://other.example/', { method: 'PUT' }).catch(e => got = e.name)");
    try expectEvent(&engine, "Network.requestWillBeSent", &.{ "\"type\":\"Fetch\"", "\"method\":\"PUT\"" });
    try expectEvent(&engine, "Network.requestWillBeSent", &.{ "\"type\":\"Preflight\"", "\"method\":\"OPTIONS\"" });
    try testing.expect(network.asked[0].is_preflight);
    try engine.finishFetch(network.last(), .{ .status = 204, .headers = &.{
        .{ .name = "Access-Control-Allow-Origin", .value = "https://site.example" },
        .{ .name = "Access-Control-Allow-Methods", .value = "PUT" },
    } });
    _ = try engine.tickTimers(0);
    try testing.expectEqual(2, network.count);
    try testing.expect(!network.asked[1].is_preflight);
    try testing.expect(network.asked[0].network_id != network.asked[1].network_id);
    const name = try std.fmt.allocPrint(testing.allocator, "\"requestId\":\"req-{d}\"", .{network.asked[0].network_id});
    defer testing.allocator.free(name);
    try expectEvent(&engine, "Network.responseReceived", &.{ name, "\"status\":204" });
    try expectEvent(&engine, "Network.loadingFinished", &.{name});
    engine.failFetch(network.last(), "net::ERR_CONNECTION_RESET");
    _ = try engine.tickTimers(0);
    try expectEvent(&engine, "Network.loadingFailed", &.{"\"errorText\":\"net::ERR_CONNECTION_RESET\""});
    try expectQuiet(&engine);
    try testing.expectEqualStrings("TypeError", (try engine.evalJs("got")).string.bytes);
}

test "an XMLHttpRequest is told of once, also one that the page waits for" {
    const File = struct {
        fn load(_: ?*anyopaque, request: engine_mod.loads.Request) anyerror!engine_mod.loads.Reply {
            try testing.expectEqual(.request, request.kind);
            return if (std.mem.endsWith(u8, request.url, "/gone")) .{ .failed_as = "net::ERR_CONNECTION_REFUSED" } else .{ .answer = .{ .body = "now" } };
        }
    };
    var network: Network = .{};
    var engine = try openWith(.{ .fetcher = .{ .ctx = &network, .start = Network.start }, .loader = .{ .ctx = null, .load = File.load } });
    defer engine.deinit();
    _ = try engine.evalJs("var x = new XMLHttpRequest(); x.open('POST', '/a'); x.setRequestHeader('X-Own', 'b'); x.send('body')");
    try expectEvent(&engine, "Network.requestWillBeSent", &.{ "\"type\":\"XHR\"", "\"method\":\"POST\"", "\"x-own\":\"b\"", "\"postData\":\"body\"" });
    try testing.expect(network.asked[0].is_xhr);
    try engine.finishFetch(network.last(), .{ .status = 200, .body = "c" });
    _ = try engine.tickTimers(0);
    try expectEvent(&engine, "Network.responseReceived", &.{"\"type\":\"XHR\""});
    try expectEvent(&engine, "Network.loadingFinished", &.{});
    _ = try engine.evalJs("x.open('GET', '/b'); x.send()");
    engine.failFetch(network.last(), "net::ERR_CONNECTION_RESET");
    _ = try engine.tickTimers(0);
    try expectEvent(&engine, "Network.requestWillBeSent", &.{});
    try expectEvent(&engine, "Network.loadingFailed", &.{ "\"type\":\"XHR\"", "net::ERR_CONNECTION_RESET" });
    try expectQuiet(&engine);

    try testing.expectEqualStrings("now", (try engine.evalJs("x.open('GET', '/d', false); x.send(); x.responseText")).string.bytes);
    try expectEvent(&engine, "Network.requestWillBeSent", &.{ "\"type\":\"XHR\"", "/d" });
    try expectEvent(&engine, "Network.responseReceived", &.{"\"type\":\"XHR\""});
    try expectEvent(&engine, "Network.loadingFinished", &.{});
    try testing.expectEqualStrings("NetworkError", (try engine.evalJs("x.open('GET', '/gone', false); try { x.send() } catch (e) { e.name }")).string.bytes);
    try expectEvent(&engine, "Network.requestWillBeSent", &.{"/gone"});
    try expectEvent(&engine, "Network.loadingFailed", &.{"net::ERR_CONNECTION_REFUSED"});
    try expectQuiet(&engine);
}

test "a request that was sent elsewhere by a client is no redirect of the server" {
    var network: Network = .{};
    var engine = try open(&network);
    defer engine.deinit();
    const to = [_]engine_mod.FetchHeader{.{ .name = "Location", .value = "https://site.example/new" }};
    // A server could not do that to a fetch that wants no redirects.
    _ = try engine.evalJs("var got = ''; fetch('/old', { redirect: 'error' }).then(r => got = r.url)");
    try expectEvent(&engine, "Network.requestWillBeSent", &.{"/old"});
    try engine.finishFetch(network.last(), .{ .status = 307, .headers = &to, .is_moved = true });
    _ = try engine.tickTimers(0);
    try expectQuiet(&engine);
    try testing.expectEqual(2, network.count);
    try testing.expectEqual(network.asked[0].network_id, network.asked[1].network_id);
    try engine.finishFetch(network.last(), .{ .status = 200 });
    _ = try engine.tickTimers(0);
    try testing.expectEqualStrings("https://site.example/new", (try engine.evalJs("got")).string.bytes);
    try expectEvent(&engine, "Network.responseReceived", &.{"/new"});
    try expectEvent(&engine, "Network.loadingFinished", &.{});
    // A preflight has to come from the server that it is about.
    _ = try engine.evalJs("fetch('https://other.example/', { method: 'PUT' }).catch(e => got = e.name)");
    try engine.finishFetch(network.last(), .{ .status = 307, .headers = &to, .is_moved = true });
    _ = try engine.tickTimers(0);
    try testing.expectEqual(3, network.count);
    try testing.expectEqualStrings("TypeError", (try engine.evalJs("got")).string.bytes);
}

test "the request of a document is told of once, under the name of its loader" {
    var network: Network = .{};
    var engine = try open(&network);
    defer engine.deinit();
    try engine.noteAskedDocument(.{ .url = "https://site.example/from" });
    try expectEvent(&engine, "Network.requestWillBeSent", &.{ "\"requestId\":\"loader-3\"", "\"loaderId\":\"loader-3\"" });
    // The present document still has its own.
    _ = try engine.evalJs("fetch('/a')");
    try expectEvent(&engine, "Network.requestWillBeSent", &.{"\"loaderId\":\"loader-2\""});
    try engine.noteAskedDocument(.{ .url = "https://site.example/to", .redirect = .{ .url = "https://site.example/from", .status = 302, .status_text = "Found" } });
    try expectEvent(&engine, "Network.requestWillBeSent", &.{ "\"requestId\":\"loader-3\"", "\"redirectResponse\":{\"url\":\"https://site.example/from\",\"status\":302,\"statusText\":\"Found\"" });
    try engine.navigateHtml("https://site.example/to", "<title>b</title>");
    try expectEvent(&engine, "Network.responseReceived", &.{"\"requestId\":\"loader-3\""});
    try expectEvent(&engine, "Network.loadingFinished", &.{"\"requestId\":\"loader-3\""});
    // One that nothing comes of keeps its name for itself.
    try engine.noteAskedDocument(.{ .url = "https://site.example/gone" });
    engine.dropAskedDocument();
    engine.dropAskedDocument();
    while (engine.popDevToolsEvent()) |event| {
        defer testing.allocator.free(event);
        if (std.mem.indexOf(u8, event, "loadingFailed") == null) continue;
        try testing.expect(std.mem.indexOf(u8, event, "\"requestId\":\"loader-4\"") != null);
        break;
    } else return error.NoEvent;
    try expectQuiet(&engine);
    try engine.navigateHtml("https://site.example/next", "<title>c</title>");
    while (engine.popDevToolsEvent()) |event| {
        defer testing.allocator.free(event);
        try testing.expect(std.mem.indexOf(u8, event, "loader-4") == null);
    }
}

test "requests that no host holds cannot be intercepted" {
    var network: Network = .{};
    var engine = try open(&network);
    defer engine.deinit();
    try dispatch(&engine, "Fetch.enable", "{}", "cannot be intercepted");
    try dispatch(&engine, "Fetch.disable", "{}", "\"result\":{}");
    try dispatch(&engine, "Fetch.continueRequest", "{\"requestId\":\"interception-1\"}", "not enabled");
}

fn noDecision(_: ?*anyopaque, _: u64, _: engine_mod.devtools.intercept.Decision) anyerror!?[]const u8 {
    return error.Unexpected;
}
fn noRelease(_: ?*anyopaque) anyerror!void {}
fn noBody(_: ?*anyopaque, _: u64) ?[]const u8 {
    return null;
}

fn enableWith(gpa: std.mem.Allocator) !void {
    var engine: BrowserEngine = try .init(gpa, .{ .interceptor = .{ .ctx = null, .decide = noDecision, .release = noRelease, .body = noBody } });
    defer engine.deinit();
    for ([_][]const u8{
        "{\"id\":1,\"method\":\"Fetch.enable\",\"params\":{\"patterns\":[{\"urlPattern\":\"a*\",\"resourceType\":\"Script\"},{}]}}",
        "{\"id\":2,\"method\":\"Network.setExtraHTTPHeaders\",\"params\":{\"headers\":{\"a\":\"b\",\"c\":\"d\"}}}",
        "{\"id\":3,\"method\":\"Network.setUserAgentOverride\",\"params\":{\"userAgent\":\"a\",\"acceptLanguage\":\"b\"}}",
    }) |message| for (0..2) |_| gpa.free(try engine.devtoolsDispatch(gpa, message));
}

test "running out of memory leaves what a client has set in one piece" {
    // Only where these messages are, as the engine itself has thousands of places.
    var counting: std.testing.FailingAllocator = .init(testing.allocator, .{});
    {
        var engine: BrowserEngine = try .init(counting.allocator(), .{});
        engine.deinit();
    }
    const made = counting.alloc_index;
    counting = .init(testing.allocator, .{});
    try enableWith(counting.allocator());
    for (made..counting.alloc_index) |i| {
        var failing: std.testing.FailingAllocator = .init(testing.allocator, .{ .fail_index = i });
        enableWith(failing.allocator()) catch |err| try testing.expectEqual(error.OutOfMemory, err);
        try testing.expectEqual(failing.allocated_bytes, failing.freed_bytes);
    }
}
