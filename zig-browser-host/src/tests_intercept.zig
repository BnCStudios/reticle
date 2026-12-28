//! Requests that a client of DevTools holds, changes and answers.

const std = @import("std");
const host_mod = @import("host");
const test_server = @import("test_server.zig");

const Context = host_mod.Context;
const Host = host_mod.Host;
const Page = host_mod.Page;
const Route = test_server.Route;
const Value = std.json.Value;
const headerOf = test_server.headerOf;
const testing = std.testing;
const io = testing.io;

const html = "Content-Type: text/html\r\n";
const script = "Content-Type: text/javascript\r\n";
const everything = "{\"handleAuthRequests\":true,\"patterns\":[{\"urlPattern\":\"*\"}]}";

/// Two servers, and a page with a client.
const World = struct {
    first: test_server.Server,
    second: test_server.Server,
    host: Host,
    context: Context,
    page: *Page,
    arena: std.heap.ArenaAllocator,
    woken: std.Io.Event = .unset,
    events: std.ArrayList(Value) = .empty,
    /// What the client says while a script waits, one after the other.
    words: []const []const u8 = &.{},

    fn init(self: *World, routes: []const Route, options: host_mod.Options, has_client: bool) !void {
        self.arena = .init(testing.allocator);
        errdefer self.arena.deinit();
        self.woken = .unset;
        self.events = .empty;
        self.words = &.{};
        try self.first.start(testing.allocator, io, routes);
        errdefer self.first.stop();
        try self.second.start(testing.allocator, io, routes);
        errdefer self.second.stop();
        self.host = try .init(testing.allocator, io, options);
        self.context = .init(testing.allocator);
        self.page = try .create(&self.host, &self.context, .{
            .wake = .{ .ctx = self, .call = wake },
            .client = if (has_client) .{ .ctx = self, .call = speak } else null,
        });
        _ = try self.call("Network.enable", "{}");
    }

    fn deinit(self: *World) void {
        self.page.destroy();
        self.context.deinit();
        self.host.deinit();
        self.second.stop();
        self.first.stop();
        self.arena.deinit();
    }

    fn wake(ctx: *anyopaque) void {
        const self: *World = @ptrCast(@alignCast(ctx));
        self.woken.set(io);
    }

    /// Answers the request that waits.
    fn speak(ctx: *anyopaque) anyerror!bool {
        const self: *World = @ptrCast(@alignCast(ctx));
        if (self.words.len == 0) return false;
        const method = self.words[0];
        self.words = self.words[1..];
        _ = try self.on(try self.event("Fetch.requestPaused"), method, "");
        return true;
    }

    fn url(self: *World, server: *const test_server.Server, target: []const u8) ![]const u8 {
        return std.fmt.allocPrint(self.arena.allocator(), "http://127.0.0.1:{d}{s}", .{ server.port, target });
    }

    /// The other server is in `location.hash`.
    fn start(self: *World, target: []const u8) !void {
        const arena = self.arena.allocator();
        try self.page.start(try self.url(&self.first, try std.fmt.allocPrint(arena, "{s}#{d}", .{ target, self.second.port })));
    }

    fn send(self: *World, method: []const u8, params: []const u8) !std.json.ObjectMap {
        const arena = self.arena.allocator();
        const text = try self.page.engine.devtoolsDispatch(arena, try std.fmt.allocPrint(arena, "{{\"id\":1,\"method\":\"{s}\",\"params\":{s}}}", .{ method, params }));
        return (try std.json.parseFromSliceLeaky(Value, arena, text, .{})).object;
    }

    fn call(self: *World, method: []const u8, params: []const u8) !std.json.ObjectMap {
        const given = try self.send(method, params);
        errdefer std.debug.print("{s} {s}: {f}\n", .{ method, params, std.json.fmt(Value{ .object = given }, .{}) });
        return (given.get("result") orelse return error.Refused).object;
    }

    fn refusal(self: *World, method: []const u8, params: []const u8) ![]const u8 {
        errdefer std.debug.print("{s} {s}\n", .{ method, params });
        const given = try self.send(method, params);
        return (given.get("error") orelse return error.NotRefused).object.get("message").?.string;
    }

    /// Says something about a held request. `more` is the rest of the parameters, each with a comma before.
    fn on(self: *World, paused: Value, method: []const u8, more: []const u8) !std.json.ObjectMap {
        return self.call(method, try self.about(paused, more));
    }

    fn about(self: *World, paused: Value, more: []const u8) ![]const u8 {
        return std.fmt.allocPrint(self.arena.allocator(), "{{\"requestId\":\"{s}\"{s}}}", .{ paused.object.get("requestId").?.string, more });
    }

    fn collect(self: *World) !void {
        const arena = self.arena.allocator();
        while (self.page.engine.popDevToolsEvent()) |text| {
            defer testing.allocator.free(text);
            try self.events.append(arena, try std.json.parseFromSliceLeaky(Value, arena, text, .{ .allocate = .alloc_always }));
        }
    }

    /// The parameters of the first event of that name that no test has looked at, or null.
    fn seen(self: *World, method: []const u8) !?Value {
        try self.collect();
        for (self.events.items, 0..) |one, i| if (std.mem.eql(u8, one.object.get("method").?.string, method)) {
            return self.events.orderedRemove(i).object.get("params").?;
        };
        return null;
    }

    fn event(self: *World, method: []const u8) !Value {
        errdefer std.debug.print("event: {s}\n", .{method});
        while (true) {
            if (try self.seen(method)) |found| return found;
            self.woken.reset();
            const pause = try self.page.step();
            if (try self.seen(method)) |found| return found;
            try self.wait(pause);
        }
    }

    fn wait(self: *World, after: ?u64) !void {
        const pause = after orelse 60_000;
        if (pause == 0) return;
        const woken = self.woken.waitTimeout(io, .{ .duration = .{ .raw = .fromMilliseconds(@intCast(@min(pause, 60_000))), .clock = .awake } });
        woken catch |err| if (err != error.Timeout or pause >= 60_000) return err;
    }

    fn until(self: *World, condition: []const u8) !void {
        errdefer {
            const got = self.page.engine.evalJs("String(typeof got == 'undefined' ? document.title : got)") catch null;
            std.debug.print("until: {s}, not {s}\n", .{ condition, if (got) |value| value.string.bytes else "" });
        }
        while (true) {
            self.woken.reset();
            const pause = try self.page.step();
            const value = try self.page.engine.evalJs(condition);
            if (value == .bool_val and value.bool_val) return;
            try self.wait(pause);
        }
    }

    /// The document at `target`, and nothing held.
    fn open(self: *World, target: []const u8) !void {
        try self.start(target);
        try self.until("document.readyState == 'complete' && location.protocol == 'http:'");
        self.events.clearRetainingCapacity();
        try self.collect();
        self.events.clearRetainingCapacity();
    }
};

fn textAt(value: Value, path: []const []const u8) []const u8 {
    var at = value;
    for (path) |name| at = at.object.get(name).?;
    return at.string;
}

fn eql(expected: []const u8, value: Value, path: []const []const u8) !void {
    try testing.expectEqualStrings(expected, textAt(value, path));
}

test "a client sees each request before it is sent, and changes what is sent" {
    const routes = [_]Route{
        .{ "/", .{ .headers = html ++ "Set-Cookie: k=v\r\n", .body = "<title>a</title>" } },
        .{ "/data", .{ .body = "data" } },
    };
    var own: World = undefined;
    try own.init(&routes, .{}, true);
    defer own.deinit();
    _ = try own.call("Fetch.enable", everything);

    try own.start("/");
    const document = try own.event("Fetch.requestPaused");
    try testing.expectEqual(0, own.first.count());
    try eql("Document", document, &.{"resourceType"});
    try eql(try own.url(&own.first, "/"), document, &.{ "request", "url" });
    try testing.expect(textAt(document, &.{ "request", "headers", "User-Agent" }).len > 0);
    // Clients put the events of a request together by its name.
    const sent = try own.event("Network.requestWillBeSent");
    try eql(textAt(document, &.{"networkId"}), sent, &.{"requestId"});
    try eql(textAt(document, &.{"networkId"}), sent, &.{"loaderId"});
    _ = try own.on(document, "Fetch.continueRequest", "");
    try own.until("document.title == 'a'");
    try eql(textAt(document, &.{"networkId"}), try own.event("Network.responseReceived"), &.{"requestId"});
    try testing.expectEqual(null, try own.seen("Network.requestWillBeSent"));

    _ = try own.page.engine.evalJs("var got; fetch('/data', { method: 'POST', body: 'asked', headers: { 'X-One': '1', 'X-Two': '2' } }).then(r => r.text()).then(t => got = t)");
    const asked = try own.event("Fetch.requestPaused");
    try eql("Fetch", asked, &.{"resourceType"});
    try eql("asked", asked, &.{ "request", "postData" });
    try eql("1", asked, &.{ "request", "headers", "x-one" });
    // The client is not shown them.
    try testing.expectEqual(null, asked.object.get("request").?.object.get("headers").?.object.get("cookie"));
    const announced = try own.event("Network.requestWillBeSent");
    try eql(textAt(asked, &.{"networkId"}), announced, &.{"requestId"});
    try eql("asked", announced, &.{ "request", "postData" });
    try testing.expectEqual(null, own.first.request("POST /data"));
    // "changed" in base64.
    _ = try own.on(asked, "Fetch.continueRequest", ",\"method\":\"PUT\",\"postData\":\"Y2hhbmdlZA==\",\"headers\":[{\"name\":\"X-Three\",\"value\":\"3\"},{\"name\":\"Host\",\"value\":\"elsewhere\"},{\"name\":\"Content-Length\",\"value\":\"9\"}]");
    try own.until("got == 'data'");
    const request = own.first.request("PUT /data").?;
    try testing.expect(std.mem.endsWith(u8, request, "\r\n\r\nchanged"));
    try testing.expectEqual(null, headerOf(request, "x-one"));
    try testing.expectEqualStrings("3", headerOf(request, "x-three").?);
    try testing.expectEqualStrings("k=v", headerOf(request, "cookie").?);
    try testing.expect(!std.mem.eql(u8, "elsewhere", headerOf(request, "host").?));
}

test "a client answers in the place of the server" {
    const routes = [_]Route{.{ "/real", .{ .body = "real" } }};
    var own: World = undefined;
    try own.init(&routes, .{}, true);
    defer own.deinit();
    _ = try own.call("Fetch.enable", everything);
    try own.start("/");
    // <title>made</title><script>var got; function get(u) { got = ''; fetch(u).then(async r => got = r.status + r.statusText + r.headers.get('x-a') + await r.text()).catch(e => got = e.name) }</script>
    const page = "PHRpdGxlPm1hZGU8L3RpdGxlPjxzY3JpcHQ+dmFyIGdvdDsgZnVuY3Rpb24gZ2V0KHUpIHsgZ290ID0gJyc7IGZldGNoKHUpLnRoZW4oYXN5bmMgciA9PiBnb3QgPSByLnN0YXR1cyArIHIuc3RhdHVzVGV4dCArIHIuaGVhZGVycy5nZXQoJ3gtYScpICsgYXdhaXQgci50ZXh0KCkpLmNhdGNoKGUgPT4gZ290ID0gZS5uYW1lKSB9PC9zY3JpcHQ+";
    _ = try own.on(try own.event("Fetch.requestPaused"), "Fetch.fulfillRequest", ",\"responseCode\":201,\"responseHeaders\":[{\"name\":\"Content-Type\",\"value\":\"text/html\"},{\"name\":\"Set-Cookie\",\"value\":\"c=d\"},{\"name\":\"Content-Security-Policy\",\"value\":\"connect-src 'self'\"}],\"body\":\"" ++ page ++ "\"");
    try own.until("document.title == 'made' && document.cookie == 'c=d'");
    try testing.expectEqual(201, own.page.status);

    _ = try own.page.engine.evalJs("get('/data')");
    _ = try own.on(try own.event("Fetch.requestPaused"), "Fetch.fulfillRequest", ",\"responseCode\":404,\"responsePhrase\":\"Gone away\",\"responseHeaders\":[{\"name\":\"X-A\",\"value\":\"b\"}],\"body\":\"bWluZQ==\"");
    try own.until("got == '404Gone awaybmine'");
    // Its redirect leads to a request that is held again, and is told of as one of the same request.
    _ = try own.page.engine.evalJs("get('/from')");
    const from = try own.event("Fetch.requestPaused");
    _ = try own.on(from, "Fetch.fulfillRequest", ",\"responseCode\":302,\"responseHeaders\":[{\"name\":\"Location\",\"value\":\"/real\"}]");
    const to = try own.event("Fetch.requestPaused");
    try eql(textAt(from, &.{"networkId"}), to, &.{"networkId"});
    try eql(try own.url(&own.first, "/real"), to, &.{ "request", "url" });
    const told = while (true) {
        const sent = try own.event("Network.requestWillBeSent");
        if (sent.object.contains("redirectResponse")) break sent;
    };
    try eql(textAt(from, &.{"networkId"}), told, &.{"requestId"});
    try eql(try own.url(&own.first, "/from"), told, &.{ "redirectResponse", "url" });
    _ = try own.on(to, "Fetch.continueRequest", "");
    try own.until("got == '200OKnullreal'");
    try testing.expectEqual(1, own.first.count());
    // The policy that the client gave to the page counts for its other answers.
    const other = try own.url(&own.second, "/real");
    _ = try own.page.engine.evalJs("get('/away')");
    const more = try std.fmt.allocPrint(own.arena.allocator(), ",\"responseCode\":302,\"responseHeaders\":[{{\"name\":\"Location\",\"value\":\"{s}\"}}]", .{other});
    _ = try own.on(try own.event("Fetch.requestPaused"), "Fetch.fulfillRequest", more);
    try own.until("got == 'TypeError'");
    try testing.expectEqual(null, try own.seen("Fetch.requestPaused"));
    try testing.expectEqual(0, own.second.count());
}

test "another address is checked like a redirect" {
    const routes = [_]Route{
        .{ "/", .{ .headers = html ++ "Set-Cookie: k=v; Path=/a\r\n", .body = "<title>a</title>" } },
        .{ "/strict", .{ .headers = html ++ "Content-Security-Policy: connect-src 'self'; script-src 'self' 'unsafe-inline'\r\n", .body = "<title>a</title>" } },
        .{ "/shared", .{ .headers = "Access-Control-Allow-Origin: *\r\n", .body = "shared" } },
        .{ "/closed", .{ .body = "closed" } },
        .{ "/a", .{ .body = "own" } },
        .{ "/s.js", .{ .headers = script, .body = "got = 'ran'" } },
    };
    const add = "var got; const s = document.createElement('script'); s.src = '/asked.js'; s.onerror = () => got = 'error'; document.head.append(s)";
    const get = "var got; fetch('/asked').then(async r => got = r.type + await r.text()).catch(e => got = e.name)";
    const Case = struct {
        page: []const u8,
        run: []const u8,
        target: []const u8,
        is_other: bool = false,
        /// Where the server of the page counts as being.
        is_public: bool = false,
        expected: []const u8,
        is_asked: bool = true,
    };
    for ([_]Case{
        .{ .page = "/", .run = get, .target = "/a", .expected = "basicown" },
        .{ .page = "/", .run = get, .target = "/shared", .is_other = true, .expected = "corsshared" },
        .{ .page = "/", .run = get, .target = "/closed", .is_other = true, .expected = "TypeError" },
        .{ .page = "/strict", .run = get, .target = "/shared", .is_other = true, .expected = "TypeError", .is_asked = false },
        .{ .page = "/", .run = get, .target = "/shared", .is_other = true, .is_public = true, .expected = "TypeError", .is_asked = false },
        .{ .page = "/", .run = add, .target = "/s.js", .is_other = true, .expected = "ran" },
        .{ .page = "/strict", .run = add, .target = "/s.js", .expected = "ran" },
        .{ .page = "/strict", .run = add, .target = "/s.js", .is_other = true, .expected = "error", .is_asked = false },
        .{ .page = "/", .run = add, .target = "/s.js", .is_other = true, .is_public = true, .expected = "error", .is_asked = false },
    }) |case| {
        errdefer std.debug.print("{s} {s} {s}\n", .{ case.page, case.run, case.target });
        var own: World = undefined;
        try own.init(&routes, .{}, true);
        defer own.deinit();
        const page_server = try own.url(&own.first, "");
        own.host.options.space_overrides = &.{.{ .server = page_server, .space = if (case.is_public) .public else .loopback }};
        try own.open(case.page);
        _ = try own.call("Fetch.enable", everything);
        _ = try own.page.engine.evalJs(case.run);
        const target = try own.url(if (case.is_other) &own.second else &own.first, case.target);
        const more = try std.fmt.allocPrint(own.arena.allocator(), ",\"url\":\"{s}#x\",\"headers\":[{{\"name\":\"X-Mine\",\"value\":\"1\"}}]", .{target});
        _ = try own.on(try own.event("Fetch.requestPaused"), "Fetch.continueRequest", more);
        try own.until(try std.fmt.allocPrint(own.arena.allocator(), "got == '{s}'", .{case.expected}));
        // It was held once, and nobody redirected.
        try testing.expectEqual(null, try own.seen("Fetch.requestPaused"));
        while (try own.seen("Network.requestWillBeSent")) |sent| try testing.expect(!sent.object.contains("redirectResponse"));
        const line = try std.fmt.allocPrint(own.arena.allocator(), "GET {s} ", .{case.target});
        const request = (if (case.is_other) &own.second else &own.first).request(line);
        try testing.expectEqual(case.is_asked, request != null);
        if (request) |asked| {
            try testing.expectEqualStrings("1", headerOf(asked, "x-mine").?);
            // The cookies are those of the new address.
            try testing.expectEqualStrings(if (std.mem.eql(u8, case.target, "/a")) "k=v" else "", headerOf(asked, "cookie") orelse "");
        }
        try testing.expectEqual(null, own.first.request("GET /asked"));
    }
}

test "a document goes to another address, and not to a file" {
    const routes = [_]Route{.{ "/b", .{ .headers = html, .body = "<title>b</title>" } }};
    var own: World = undefined;
    try own.init(&routes, .{}, true);
    defer own.deinit();
    _ = try own.call("Fetch.enable", everything);
    try own.start("/a");
    const paused = try own.event("Fetch.requestPaused");
    for ([_][]const u8{ "file:///etc/hostname", "data:text/html,a", "/b", "http://" }) |bad| {
        try testing.expectEqualStrings("Invalid URL", try own.refusal("Fetch.continueRequest", try own.about(paused, try std.fmt.allocPrint(own.arena.allocator(), ",\"url\":\"{s}\"", .{bad}))));
    }
    _ = try own.on(paused, "Fetch.continueRequest", try std.fmt.allocPrint(own.arena.allocator(), ",\"url\":\"{s}\"", .{try own.url(&own.first, "/b")}));
    try own.until("document.title == 'b' && location.pathname == '/b'");
    try testing.expectEqual(1, own.first.count());
}

test "a held request takes one of the places" {
    const routes = [_]Route{.{ "/", .{ .headers = html, .body = "<title>a</title><img src=/1.png><img src=/2.png><img src=/3.png><img src=/4.png>" } }};
    var own: World = undefined;
    try own.init(&routes, .{ .max_requests = 2 }, true);
    defer own.deinit();
    _ = try own.call("Fetch.enable", "{\"patterns\":[{\"urlPattern\":\"*.png\",\"resourceType\":\"Image\"},{\"resourceType\":\"Script\"}]}");
    try own.start("/");
    const one = try own.event("Fetch.requestPaused");
    const two = try own.event("Fetch.requestPaused");
    for (0..3) |_| _ = try own.page.step();
    try testing.expectEqual(null, try own.seen("Fetch.requestPaused"));
    // The names of the reasons are what clients compare.
    _ = try own.on(one, "Fetch.failRequest", ",\"errorReason\":\"InternetDisconnected\"");
    const failure = try own.event("Network.loadingFailed");
    try eql("net::ERR_INTERNET_DISCONNECTED", failure, &.{"errorText"});
    try eql(textAt(one, &.{"networkId"}), failure, &.{"requestId"});
    const three = try own.event("Fetch.requestPaused");
    try testing.expectEqual(null, try own.seen("Fetch.requestPaused"));
    _ = try own.on(two, "Fetch.failRequest", ",\"errorReason\":\"Aborted\"");
    try testing.expect((try own.event("Network.loadingFailed")).object.get("canceled").?.bool);
    _ = try own.event("Fetch.requestPaused");
    try testing.expectEqual(1, own.first.count());
    // Without a client that looks, all go on.
    _ = try own.call("Fetch.disable", "{}");
    try own.until("document.readyState == 'complete'");
    try testing.expectEqual(3, own.first.count());
    try testing.expectEqualStrings("Fetch domain is not enabled", try own.refusal("Fetch.continueRequest", try own.about(three, "")));
}

test "a request of a frame is held under the name of the frame" {
    const routes = [_]Route{
        .{ "/", .{ .headers = html, .body = "<iframe src=/old></iframe>" } },
        .{ "/old", .{ .headers = html, .body = "old" } },
        .{ "/new", .{ .headers = html, .body = "new<img src=/a.png><script>fetch('/data').then(r => r.text()).then(t => parent.got = t)</script>" } },
        .{ "/data", .{ .headers = html, .body = "data" } },
    };
    var own: World = undefined;
    try own.init(&routes, .{}, true);
    defer own.deinit();
    _ = try own.call("Page.enable", "{}");
    try own.open("/");
    _ = try own.call("Fetch.enable", "{}");
    _ = try own.page.engine.evalJs("document.body.innerHTML = '<iframe src=/old></iframe>'");
    const frame = textAt(try own.event("Page.frameAttached"), &.{"frameId"});
    const document = try own.event("Fetch.requestPaused");
    try eql("Document", document, &.{"resourceType"});
    try eql(frame, document, &.{"frameId"});
    // Clients know by the name of the request that it is for the document.
    const told = try own.event("Network.requestWillBeSent");
    const loader = textAt(told, &.{"loaderId"});
    try eql(loader, document, &.{"networkId"});
    try eql(loader, told, &.{"requestId"});
    _ = try own.on(document, "Fetch.continueRequest", try std.fmt.allocPrint(own.arena.allocator(), ",\"url\":\"{s}\"", .{try own.url(&own.first, "/new")}));
    for ([_][]const u8{ "Fetch", "Image" }) |kind| {
        const paused = try own.event("Fetch.requestPaused");
        try eql(kind, paused, &.{"resourceType"});
        try eql(frame, paused, &.{"frameId"});
        const sent = try own.event("Network.requestWillBeSent");
        try eql(frame, sent, &.{"frameId"});
        try eql(loader, sent, &.{"loaderId"});
        try eql(textAt(paused, &.{"networkId"}), sent, &.{"requestId"});
        _ = try own.on(paused, "Fetch.continueRequest", "");
    }
    try own.until("window.got == 'data'");
    try eql(frame, try own.event("Page.frameNavigated"), &.{ "frame", "id" });
    // What a frame may ask for is checked for the frame: another server cannot come in through it.
    _ = try own.page.engine.evalJs("got = 0; document.body.innerHTML = '<iframe src=/old onload=\"got = String(this.contentDocument)\"></iframe>'");
    const other = try std.fmt.allocPrint(own.arena.allocator(), ",\"url\":\"{s}\"", .{try own.url(&own.second, "/new")});
    _ = try own.on(try own.event("Fetch.requestPaused"), "Fetch.continueRequest", other);
    // What that asks for in turn: its script and its picture.
    for (0..2) |_| _ = try own.on(try own.event("Fetch.requestPaused"), "Fetch.continueRequest", "");
    try own.until("got == 'null'");
}

test "a client decides while a script waits for its file" {
    const routes = [_]Route{
        .{ "/", .{ .headers = html, .body = "<script>var out = ''</script><script src=/1.js></script><script src=/2.js></script><script src=/3.js></script><script>out += 'end'</script>" } },
        .{ "/1.js", .{ .headers = script, .body = "out += 1" } },
        .{ "/2.js", .{ .headers = script, .body = "out += 2" } },
        .{ "/3.js", .{ .headers = script, .body = "out += 3" } },
    };
    for ([_]struct { bool, []const []const u8, []const u8, usize }{
        .{ true, &.{ "Fetch.continueRequest", "Fetch.continueRequest", "Fetch.continueRequest" }, "123end", 4 },
        // One that stops caring, and a program without a client.
        .{ true, &.{"Fetch.continueRequest"}, "1end", 2 },
        .{ false, &.{}, "end", 1 },
    }) |case| {
        var own: World = undefined;
        try own.init(&routes, .{}, case[0]);
        defer own.deinit();
        own.words = case[1];
        _ = try own.call("Fetch.enable", "{\"patterns\":[{\"urlPattern\":\"*.js\"}]}");
        try own.start("/");
        try own.until("document.readyState == 'complete' && location.protocol == 'http:'");
        try testing.expectEqualStrings(case[2], (try own.page.engine.evalJs("out")).string.bytes);
        try testing.expectEqual(case[3], own.first.count());
    }
}

test "a client gives a name and a password, or none" {
    const routes = [_]Route{
        .{ "/", .{ .status = "401 Unauthorized", .headers = html ++ "WWW-Authenticate: Basic realm=\"the vault\"\r\n", .body = "<title>who</title>" } },
        .{ "/other", .{ .status = "401 Unauthorized", .headers = "WWW-Authenticate: Digest realm=\"x\"\r\n", .body = "" } },
    };
    var own: World = undefined;
    try own.init(&routes, .{}, true);
    defer own.deinit();
    _ = try own.call("Fetch.enable", everything);
    try own.start("/");
    const paused = try own.event("Fetch.requestPaused");
    try testing.expectEqualStrings("Invalid state for this method", try own.refusal("Fetch.continueWithAuth", try own.about(paused, ",\"authChallengeResponse\":{\"response\":\"Default\"}")));
    _ = try own.on(paused, "Fetch.continueRequest", "");
    const first = try own.event("Fetch.authRequired");
    try eql("the vault", first, &.{ "authChallenge", "realm" });
    try eql(try own.url(&own.first, ""), first, &.{ "authChallenge", "origin" });
    try testing.expectEqualStrings("Invalid state for this method", try own.refusal("Fetch.continueRequest", try own.about(first, "")));
    _ = try own.on(first, "Fetch.continueWithAuth", ",\"authChallengeResponse\":{\"response\":\"ProvideCredentials\",\"username\":\"me\",\"password\":\"it\"}");
    // This server is never content.
    const second = try own.event("Fetch.authRequired");
    try testing.expectEqual(2, own.first.count());
    try testing.expectEqualStrings("Basic bWU6aXQ=", headerOf(own.first.requests.items[1], "authorization").?);
    _ = try own.on(second, "Fetch.continueWithAuth", ",\"authChallengeResponse\":{\"response\":\"CancelAuth\"}");
    try own.until("document.title == 'who'");
    try testing.expectEqual(401, own.page.status);
    try testing.expectEqual(2, own.first.count());

    _ = try own.page.engine.evalJs("var got; fetch('/other').then(r => got = r.status)");
    _ = try own.on(try own.event("Fetch.requestPaused"), "Fetch.continueRequest", "");
    try own.until("got == 401");
    try testing.expectEqual(null, try own.seen("Fetch.authRequired"));
}

test "nobody is asked for a password for what a sandbox wants" {
    const routes = [_]Route{
        .{ "/", .{ .headers = html, .body = "<title>free</title>" } },
        .{ "/sandbox", .{ .headers = html ++ "Content-Security-Policy: sandbox allow-scripts\r\n", .body = "<title>shut</title>" } },
        .{ "/closed", .{ .status = "401 Unauthorized", .headers = "WWW-Authenticate: Basic realm=\"x\"\r\n", .body = "" } },
    };
    for ([_][]const u8{ "/", "/sandbox" }, [_][]const u8{ "free", "shut" }, [_]bool{ true, false }) |path, title, is_asked| {
        var own: World = undefined;
        try own.init(&routes, .{}, true);
        defer own.deinit();
        try own.start(path);
        var ready_buf: [64]u8 = undefined;
        try own.until(try std.fmt.bufPrint(&ready_buf, "document.title == '{s}'", .{title}));
        _ = try own.call("Fetch.enable", everything);
        _ = try own.page.engine.evalJs("var got; fetch('/closed', { mode: 'no-cors' }).then(r => got = r.type)");
        _ = try own.on(try own.event("Fetch.requestPaused"), "Fetch.continueRequest", "");
        if (is_asked) {
            _ = try own.on(try own.event("Fetch.authRequired"), "Fetch.continueWithAuth", ",\"authChallengeResponse\":{\"response\":\"CancelAuth\"}");
            try own.until("got == 'basic'");
        } else {
            try own.until("got == 'opaque'");
            try testing.expectEqual(null, try own.seen("Fetch.authRequired"));
        }
    }
}

test "a client looks at an answer and changes it" {
    const routes = [_]Route{
        .{ "/", .{ .headers = html, .body = "<title>a</title><script>var got; function get(u) { got = ''; fetch(u).then(async r => got = r.status + (r.headers.get('x-a') || '') + await r.text()).catch(e => got = e.name) }</script>" } },
        .{ "/data", .{ .headers = "X-A: b\r\n", .body = "data" } },
    };
    var own: World = undefined;
    try own.init(&routes, .{}, true);
    defer own.deinit();
    try own.open("/");
    _ = try own.call("Fetch.enable", "{\"patterns\":[{\"urlPattern\":\"*/data\",\"requestStage\":\"Response\"}]}");
    _ = try own.page.engine.evalJs("get('/data')");
    const first = try own.event("Fetch.requestPaused");
    try testing.expectEqual(200, first.object.get("responseStatusCode").?.integer);
    const body = try own.on(first, "Fetch.getResponseBody", "");
    try testing.expectEqualStrings("ZGF0YQ==", body.get("body").?.string);
    const stream = (try own.on(first, "Fetch.takeResponseBodyAsStream", "")).get("stream").?.string;
    const read = try std.fmt.allocPrint(own.arena.allocator(), "{{\"handle\":\"{s}\",\"size\":3}}", .{stream});
    for ([_]struct { []const u8, bool }{ .{ "ZGF0", false }, .{ "YQ==", true }, .{ "", true } }) |part| {
        const got = try own.call("IO.read", read);
        try testing.expectEqualStrings(part[0], got.get("data").?.string);
        try testing.expectEqual(part[1], got.get("eof").?.bool);
    }
    for ([_][]const u8{ "\"offset\":-1", "\"size\":-1" }) |wrong| _ = try own.refusal("IO.read", try std.fmt.allocPrint(own.arena.allocator(), "{{\"handle\":\"{s}\",{s}}}", .{ stream, wrong }));
    const end = try own.call("IO.read", try std.fmt.allocPrint(own.arena.allocator(), "{{\"handle\":\"{s}\",\"offset\":2}}", .{stream}));
    try testing.expectEqualStrings("dGE=", end.get("data").?.string);
    const closed = (try own.on(first, "Fetch.takeResponseBodyAsStream", "")).get("stream").?.string;
    const close = try std.fmt.allocPrint(own.arena.allocator(), "{{\"handle\":\"{s}\"}}", .{closed});
    _ = try own.call("IO.close", close);
    for ([_][]const u8{ "IO.read", "IO.close" }) |method| try testing.expectEqualStrings("Invalid stream handle", try own.refusal(method, close));
    // One is open.
    var last: []const u8 = "";
    for (1..64) |_| last = (try own.on(first, "Fetch.takeResponseBodyAsStream", "")).get("stream").?.string;
    try testing.expectEqualStrings("Too many streams are open", try own.refusal("Fetch.takeResponseBodyAsStream", try own.about(first, "")));
    _ = try own.call("IO.close", try std.fmt.allocPrint(own.arena.allocator(), "{{\"handle\":\"{s}\"}}", .{last}));
    _ = try own.on(first, "Fetch.takeResponseBodyAsStream", "");
    try testing.expectEqualStrings("Invalid state for this method", try own.refusal("Fetch.continueRequest", try own.about(first, ",\"method\":\"PUT\"")));
    _ = try own.on(first, "Fetch.continueResponse", ",\"responseCode\":203,\"responseHeaders\":[{\"name\":\"X-A\",\"value\":\"c\"}]");
    try own.until("got == '203cdata'");
    // The answer has gone to the page.
    try testing.expectEqualStrings("Invalid stream handle", try own.refusal("IO.read", read));
    _ = try own.page.engine.evalJs("get('/data')");
    _ = try own.on(try own.event("Fetch.requestPaused"), "Fetch.fulfillRequest", ",\"responseCode\":200,\"body\":\"bWluZQ==\"");
    try own.until("got == '200mine'");
    // Nothing there to look at or to change: the server is gone.
    _ = try own.call("Fetch.enable", everything);
    _ = try own.page.engine.evalJs("get('http://127.0.0.1:1/data')");
    const asked = try own.event("Fetch.requestPaused");
    try testing.expectEqualStrings("Can only get response body on requests captured after headers received.", try own.refusal("Fetch.getResponseBody", try own.about(asked, "")));
    try testing.expectEqualStrings("Can only get response body on requests captured after headers received.", try own.refusal("Fetch.takeResponseBodyAsStream", try own.about(asked, "")));
    _ = try own.on(asked, "Fetch.continueRequest", ",\"interceptResponse\":true");
    const failed = try own.event("Fetch.requestPaused");
    try eql("Failed", failed, &.{"responseErrorReason"});
    try testing.expectEqualStrings("There is no answer to change", try own.refusal("Fetch.continueResponse", try own.about(failed, ",\"responseCode\":200")));
    _ = try own.on(failed, "Fetch.continueRequest", "");
    try own.until("got == 'TypeError'");
    try eql("net::ERR_CONNECTION_REFUSED", try own.event("Network.loadingFailed"), &.{"errorText"});
}

test "a navigation that a client ends says why" {
    var own: World = undefined;
    try own.init(&.{}, .{}, true);
    defer own.deinit();
    _ = try own.call("Fetch.enable", everything);
    try own.start("/");
    const paused = try own.event("Fetch.requestPaused");
    _ = try own.on(paused, "Fetch.failRequest", ",\"errorReason\":\"BlockedByClient\"");
    const failure = try own.event("Network.loadingFailed");
    try eql("net::ERR_BLOCKED_BY_CLIENT", failure, &.{"errorText"});
    try eql(textAt(paused, &.{"networkId"}), failure, &.{"requestId"});
    try testing.expectEqual(error.BlockedByClient, own.page.navigation_error.?);
    // The next one has another name, and one that is given up is told of.
    try own.start("/");
    const next = try own.event("Fetch.requestPaused");
    try testing.expect(!std.mem.eql(u8, textAt(paused, &.{"networkId"}), textAt(next, &.{"networkId"})));
    own.page.stop();
    try eql("net::ERR_ABORTED", try own.event("Network.loadingFailed"), &.{"errorText"});
    try testing.expectEqualStrings("Invalid InterceptionId.", try own.refusal("Fetch.continueRequest", try own.about(next, "")));
    try testing.expectEqual(0, own.first.count());
}

test "what cannot be done to a request is refused and leaves it waiting" {
    const routes = [_]Route{.{ "/", .{ .headers = html, .body = "<title>a</title>" } }};
    var own: World = undefined;
    try own.init(&routes, .{}, true);
    defer own.deinit();
    for ([_][]const u8{ "{\"patterns\":1}", "{\"patterns\":[1]}", "{\"patterns\":[{\"requestStage\":\"Later\"}]}" }) |bad| _ = try own.refusal("Fetch.enable", bad);
    try testing.expectEqualStrings("Fetch domain is not enabled", try own.refusal("Fetch.failRequest", "{\"requestId\":\"interception-1\",\"errorReason\":\"Failed\"}"));
    _ = try own.call("Fetch.enable", "{}");
    try own.start("/");
    const paused = try own.event("Fetch.requestPaused");
    for ([_][2][]const u8{
        .{ "Fetch.continueRequest", ",\"method\":\"BREW\"" },
        .{ "Fetch.continueRequest", ",\"postData\":\"?\"" },
        .{ "Fetch.continueRequest", ",\"headers\":{}" },
        .{ "Fetch.continueRequest", ",\"headers\":[{\"name\":\"a\"}]" },
        .{ "Fetch.continueRequest", ",\"headers\":[{\"name\":\"a b\",\"value\":\"\"}]" },
        .{ "Fetch.continueRequest", ",\"headers\":[{\"name\":\"a\",\"value\":\"b\\r\\nc: d\"}]" },
        .{ "Fetch.fulfillRequest", "" },
        .{ "Fetch.fulfillRequest", ",\"responseCode\":99" },
        .{ "Fetch.fulfillRequest", ",\"responseCode\":70000" },
        .{ "Fetch.fulfillRequest", ",\"responseCode\":200,\"responsePhrase\":\"a\\r\\nb\"" },
        .{ "Fetch.fulfillRequest", ",\"responseCode\":200,\"body\":\"a\"" },
        .{ "Fetch.fulfillRequest", ",\"responseCode\":200,\"responseHeaders\":[{\"name\":\"\",\"value\":\"\"}]" },
        .{ "Fetch.failRequest", "" },
        .{ "Fetch.failRequest", ",\"errorReason\":\"Tired\"" },
        .{ "Fetch.continueResponse", "" },
        .{ "Fetch.continueWithAuth", "" },
    }) |bad| _ = try own.refusal(bad[0], try own.about(paused, bad[1]));
    for ([_][]const u8{ "{}", "{\"requestId\":\"interception-\"}", "{\"requestId\":\"interception-99999999999999999999\"}", "{\"requestId\":\"interception-7\"}" }) |bad| _ = try own.refusal("Fetch.continueRequest", bad);
    try testing.expectEqual(0, own.first.count());
    _ = try own.on(paused, "Fetch.continueRequest", "");
    try own.until("document.title == 'a'");
}

test "headers and a name that a client adds are in every request" {
    const routes = [_]Route{
        .{ "/from", .{ .status = "302 Found", .headers = "Location: /\r\n" } },
        .{ "/", .{ .headers = html, .body = "<title>a</title><script src=/s.js></script>" } },
        .{ "/s.js", .{ .headers = script, .body = "fetch('/data', { headers: { 'X-Mine': 'of the page' } })" } },
        .{ "/data", .{} },
    };
    var own: World = undefined;
    try own.init(&routes, .{}, true);
    defer own.deinit();
    _ = try own.refusal("Network.setExtraHTTPHeaders", "{\"headers\":{\"a\":\"b\\nc\"}}");
    _ = try own.refusal("Network.setExtraHTTPHeaders", "{\"headers\":{\"a\":1}}");
    _ = try own.refusal("Network.setUserAgentOverride", "{}");
    _ = try own.call("Network.setExtraHTTPHeaders", "{\"headers\":{\"X-Mine\":\"1\",\"Host\":\"elsewhere\"}}");
    _ = try own.call("Network.setUserAgentOverride", "{\"userAgent\":\"mine\",\"acceptLanguage\":\"de\"}");
    try own.start("/from");
    try own.until("document.title == 'a' && document.readyState == 'complete'");
    while (own.first.count() < 4) try own.wait(try own.page.step());
    for (own.first.requests.items) |request| {
        errdefer std.debug.print("{s}\n", .{request});
        try testing.expectEqualStrings("1", headerOf(request, "x-mine").?);
        try testing.expectEqualStrings("mine", headerOf(request, "user-agent").?);
        try testing.expectEqualStrings("de", headerOf(request, "accept-language").?);
        try testing.expect(!std.mem.eql(u8, "elsewhere", headerOf(request, "host").?));
    }
}

test "a client gets the bodies of documents and files as servers sent them" {
    const routes = [_]Route{
        .{ "/", .{ .headers = "Content-Type: text/html; charset=windows-1252\r\n", .body = "<title>\xe4</title><script src=/s.js></script><img src=/i.png>" } },
        .{ "/s.js", .{ .headers = script, .body = "document.title += navigator.userAgent + navigator.languages" } },
        .{ "/i.png", .{ .headers = "Content-Type: image/png\r\n", .body = "ab" } },
        .{ "/data", .{ .headers = "Content-Type: application/json\r\n", .body = "{\"a\": \"<b>\"}" } },
    };
    const bodies = struct {
        fn next(own: *World, kind: []const u8) !Value {
            while (true) {
                const answer = try own.event("Network.responseReceived");
                try testing.expectEqualStrings(answer.object.get("requestId").?.string, (try own.event("Network.loadingFinished")).object.get("requestId").?.string);
                if (std.mem.eql(u8, kind, answer.object.get("type").?.string)) return .{ .object = try own.on(answer, "Network.getResponseBody", "") };
            }
        }
    };
    var own: World = undefined;
    try own.init(&routes, .{ .user_agent = "Own/1", .accept_language = "de,en;q=0.5" }, false);
    defer own.deinit();
    try own.start("/");
    const document = try bodies.next(&own, "Document");
    try eql("<title>ä</title><script src=/s.js></script><img src=/i.png>", document, &.{"body"});
    try testing.expect(!document.object.get("base64Encoded").?.bool);
    try eql("document.title += navigator.userAgent + navigator.languages", try bodies.next(&own, "Script"), &.{"body"});
    try eql("YWI=", try bodies.next(&own, "Image"), &.{"body"});
    try own.until("document.title == 'äOwn/1de,en'");
    try testing.expectEqualStrings("Own/1", headerOf(own.first.request("GET /s.js ").?, "user-agent").?);
    try own.start("/data");
    // Not the document that shows it.
    try eql("{\"a\": \"<b>\"}", try bodies.next(&own, "Document"), &.{"body"});
}

test "a client says from where the user comes, and its policy how much of that is told" {
    const routes = [_]Route{
        .{ "/from", .{ .status = "302 Found", .headers = "Location: /\r\n" } },
        .{ "/", .{ .headers = html, .body = "<title>a</title>" } },
    };
    var own: World = undefined;
    try own.init(&routes, .{}, false);
    defer own.deinit();
    for ([_][3][]const u8{
        .{ "http://other.example/b?c#d", "", "http://other.example/" },
        .{ "http://other.example/b?c#d", "unsafe-url", "http://other.example/b?c" },
        .{ "http://other.example/b", "no-referrer", "" },
    }) |case| {
        const before = own.first.count();
        try own.page.startFor(&.{ .method = .GET, .url = @constCast(try own.url(&own.first, "/from")), .body = &.{}, .referrer = .{ .url = @constCast(case[0]), .policy = case[1] } });
        while (own.first.count() < before + 2) try own.wait(try own.page.step());
        for (own.first.requests.items[before..]) |request| try testing.expectEqualStrings(case[2], headerOf(request, "referer") orelse "");
        try own.until("document.title == 'a' && document.readyState == 'complete'");
    }
}
