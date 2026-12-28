//! What `XMLHttpRequest` must not do or tell, by the policies of the page and of the servers.

const std = @import("std");
const engine_mod = @import("engine");
const input_support_mod = @import("input_support.zig");
const requests = @import("xml_http_request.zig");
const Network = @import("hosted_fetch.zig").Network;

const BrowserEngine = engine_mod.BrowserEngine;
const H = engine_mod.FetchHeader;
const expectJs = input_support_mod.expectJs;
const loads = engine_mod.loads;
const run = requests.run;
const testing = std.testing;

const failed = "1 loadstart0/0 4 error0/0 loadend0/0 ";

fn shared(comptime origin: []const u8, comptime more: []const H) []const H {
    return &[_]H{.{ .name = "Access-Control-Allow-Origin", .value = origin }} ++ more;
}

fn redirect(comptime to: []const u8) engine_mod.FetchAnswer {
    return .{ .status = 302, .headers = shared("*", &.{.{ .name = "Location", .value = to }}) };
}

test "connect-src holds for the address and for each redirect" {
    var network: Network = .{};
    defer network.deinit();
    var engine = try network.open(testing.allocator);
    defer engine.deinit();
    try engine.navigateHtml("https://site.example/", "<!doctype html><meta http-equiv=Content-Security-Policy content=\"connect-src 'self' https://b.test\"><script>var out = '';" ++ requests.helpers ++ "</script>");
    try run(&engine, "var x = ask('GET', 'https://c.test/')");
    _ = try engine.tickTimers(0);
    try expectJs(&engine, "out", failed);
    try testing.expectEqual(0, network.asked.items.len);

    try run(&engine, "x = ask('GET', '/a')");
    try network.answer(&engine, redirect("https://b.test/b"));
    try network.expectLast("GET https://b.test/b|accept=*/*|origin=https://site.example");
    try network.answer(&engine, redirect("https://c.test/c"));
    try testing.expectEqual(2, network.asked.items.len);
    _ = try engine.tickTimers(0);
    try expectJs(&engine, "out + x.responseURL", failed);
}

test "a page from a safe connection asks no other for anything" {
    var network: Network = .{};
    defer network.deinit();
    var engine = try requests.open(&network);
    defer engine.deinit();
    try run(&engine, "ask('GET', 'http://plain.test/'); show(fetch('http://plain.test/'))");
    _ = try engine.tickTimers(0);
    try expectJs(&engine, "out", "1 loadstart0/0 TypeError: Failed to fetch;4 error0/0 loadend0/0 ");
    try testing.expectEqual(0, network.asked.items.len);
    for ([_][]const u8{ "ask('GET', '/a')", "show(fetch('/a'))" }) |begin| {
        const before = network.asked.items.len;
        try run(&engine, begin);
        try network.answer(&engine, redirect("http://plain.test/"));
        _ = try engine.tickTimers(0);
        try expectJs(&engine, "/error0|TypeError/.test(out)", "true");
        try testing.expectEqual(before + 1, network.asked.items.len);
    }
    // Nobody is on the way to the computer itself.
    try run(&engine, "ask('GET', 'http://localhost:8080/')");
    try network.expectLast("GET http://localhost:8080/|accept=*/*|origin=https://site.example");

    try engine.navigateHtml("http://site.example/", "<script>var out = '';" ++ requests.helpers ++ "ask('GET', 'http://plain.test/')</script>");
    try network.expectLast("GET http://plain.test/|accept=*/*|origin=http://site.example");
}

test "a server is asked before it gets what a form could not send" {
    var network: Network = .{};
    defer network.deinit();
    var engine = try requests.open(&network);
    defer engine.deinit();
    const begin = "ask('PATCH', 'https://other.test/a', null, (x) => { x.setRequestHeader('X-B', '1'); x.setRequestHeader('X-A', '2') })";
    const agreed = [_]H{ .{ .name = "Access-Control-Allow-Methods", .value = "PATCH" }, .{ .name = "Access-Control-Allow-Headers", .value = "x-a, x-b" } };
    for ([_]?engine_mod.FetchAnswer{
        null,
        .{ .status = 200 },
        .{ .status = 404, .headers = shared("*", &agreed) },
        .{ .status = 200, .headers = shared("https://b.test", &agreed) },
        .{ .status = 200, .headers = shared("*", agreed[0..1]) },
        .{ .status = 200, .headers = shared("*", agreed[1..2]) },
        .{ .status = 302, .headers = shared("*", &agreed ++ [_]H{.{ .name = "Location", .value = "https://other.test/b" }}) },
    }) |answer| {
        const before = network.asked.items.len;
        try run(&engine, begin);
        try network.expectLast("OPTIONS https://other.test/a|accept=*/*|access-control-request-method=PATCH|access-control-request-headers=x-a,x-b|origin=https://site.example");
        try network.answer(&engine, answer);
        try expectJs(&engine, "out", failed);
        try testing.expectEqual(before + 1, network.asked.items.len);
    }
    try run(&engine, begin);
    try network.answer(&engine, .{ .status = 200, .headers = shared("*", &agreed) });
    try network.expectLast("PATCH https://other.test/a|x-b=1|x-a=2|accept=*/*|origin=https://site.example");
}

test "a page cannot set the headers that are for the browser" {
    var network: Network = .{};
    defer network.deinit();
    var engine = try requests.open(&network);
    defer engine.deinit();
    try run(&engine, "ask('GET', '/a', null, (x) => { for (const name of ['Accept-Charset', 'accept-encoding', 'Access-Control-Request-Headers', 'Access-Control-Request-Method', 'Connection', 'Content-Length', 'Cookie', 'Cookie2', 'Date', 'DNT', 'Expect', 'HOST', 'Keep-Alive', 'Origin', 'Referer', 'Set-Cookie', 'TE', 'Trailer', 'Transfer-Encoding', 'Upgrade', 'Via', 'Proxy-A', 'Sec-A', 'X-Own']) x.setRequestHeader(name, 'v') })");
    try network.expectLast("GET https://site.example/a|x-own=v|accept=*/*");
    // Nor see the cookies that an answer sets.
    try network.answer(&engine, .{ .status = 200, .headers = &.{.{ .name = "Set-Cookie", .value = "secret=1; HttpOnly" }} });
    try run(&engine, "var y = ask('GET', '/a')");
    try network.answer(&engine, .{ .status = 200, .headers = &.{.{ .name = "Set-Cookie", .value = "secret=1; HttpOnly" }} });
    try expectJs(&engine, "[y.getResponseHeader('set-cookie'), y.getAllResponseHeaders(), document.cookie].join('|')", "||");
}

test "cookies go to another origin only when the page asks for it, and then it must agree by name" {
    var network: Network = .{};
    defer network.deinit();
    var engine = try requests.open(&network);
    defer engine.deinit();
    _ = try engine.setCookieHeader("https://other.test/", "k=v; Path=/; Secure; SameSite=None", true);
    const agreed = [_]H{.{ .name = "Access-Control-Allow-Credentials", .value = "true" }};
    const setting = [_]H{.{ .name = "Set-Cookie", .value = "k=w; Path=/; Secure; SameSite=None" }};

    // Neither sent nor taken.
    try run(&engine, "var x = ask('GET', 'https://other.test/a')");
    try network.expectLast("GET https://other.test/a|accept=*/*|origin=https://site.example");
    try network.answer(&engine, .{ .status = 200, .headers = shared("*", &setting), .body = "public" });
    try expectJs(&engine, "x.responseText", "public");
    const begin = "x = ask('GET', 'https://other.test/a', null, (x) => { x.withCredentials = true })";
    for ([_][]const H{ shared("*", &agreed), shared("https://site.example", &.{}), shared("https://site.example", &.{.{ .name = "Access-Control-Allow-Credentials", .value = "True" }}) }) |headers| {
        try run(&engine, begin);
        try network.expectLast("GET https://other.test/a|accept=*/*|origin=https://site.example|cookie=k=v");
        try network.answer(&engine, .{ .status = 200, .headers = headers, .body = "secret" });
        try expectJs(&engine, "out + x.responseText + x.status", failed ++ "0");
    }
    try run(&engine, begin);
    try network.answer(&engine, .{ .status = 200, .headers = shared("https://site.example", &(agreed ++ setting)), .body = "private" });
    try expectJs(&engine, "x.responseText", "private");
    try run(&engine, begin);
    try network.expectLast("GET https://other.test/a|accept=*/*|origin=https://site.example|cookie=k=w");
}

test "an answer has to have room" {
    var limits: engine_mod.EngineLimits = .{};
    limits.js.heap.max_single_array_buffer_bytes = 100;
    limits.js.heap.max_array_buffer_bytes = 250;
    var network: Network = .{};
    defer network.deinit();
    var engine = try BrowserEngine.init(testing.allocator, .{ .limits = limits, .fetcher = .{ .ctx = &network, .start = Network.start } });
    defer engine.deinit();
    try engine.navigateHtml("https://site.example/", "<script>var out = '', kept = [];" ++ requests.helpers ++ "</script>");
    // Text would count as a string.
    const body: [101]u8 = @splat(0xff);
    for ([_][]const u8{ "ask('GET', '/a')", "fetch('/a').catch((e) => { out = '" ++ failed ++ "' })" }) |begin| {
        try run(&engine, begin);
        try network.answer(&engine, .{ .status = 200, .body = &body });
        try expectJs(&engine, "out", failed);
    }
    for (0..3) |_| {
        try run(&engine, "kept.push(ask('GET', '/a'))");
        try network.answer(&engine, .{ .status = 200, .body = body[0..100] });
    }
    try expectJs(&engine, "out + kept.map((x) => x.status + '/' + x.responseText.length).join()", failed ++ "200/100,200/100,0/0");
    try run(&engine, "fetch('/a').then((r) => r.text()).then((t) => { out = 'got ' + t.length }, (e) => { out = e.name })");
    try network.answer(&engine, .{ .status = 200, .body = body[0..100] });
    _ = try engine.tickTimers(0);
    try expectJs(&engine, "out", "TypeError");
}

/// Answers what a page waits for, by the last part of the address.
const Loader = struct {
    engine: ?*BrowserEngine = null,
    later: std.ArrayList(u64) = .empty,
    /// Where an address that ends in `/way` leads to, one after the other.
    way: []const []const u8 = &.{},
    way_headers: []const engine_mod.FetchHeader = shared("*", &.{}),

    fn load(ctx: ?*anyopaque, request: loads.Request) anyerror!loads.Reply {
        const self: *Loader = @ptrCast(@alignCast(ctx.?));
        const cors: []const engine_mod.FetchHeader = shared("*", &.{});
        if (!request.is_blocking) {
            try self.later.append(testing.allocator, request.id);
            return .later;
        }
        if (std.mem.endsWith(u8, request.url, "/wait")) {
            // Everything else of the page is ready by now.
            for (self.later.items) |id| try self.engine.?.finishLoad(id, .{ .body = "log.push('script')" });
            return .{ .answer = .{ .body = "waited" } };
        }
        if (std.mem.endsWith(u8, request.url, "/way")) {
            if (std.mem.indexOf(u8, request.url, "/tells/") == null) for (self.way) |to| if (!try request.redirects.allows(to)) return .failed;
            return .{ .answer = .{ .url = self.way[self.way.len - 1], .body = "followed", .headers = self.way_headers } };
        }
        if (std.mem.endsWith(u8, request.url, "/plain")) return self.follow(request, "http://plain.test/", cors);
        if (std.mem.endsWith(u8, request.url, "/other")) return self.follow(request, "https://other.test/", cors);
        if (std.mem.endsWith(u8, request.url, "/large")) return .{ .answer = .{ .body = &@as([101]u8, @splat(0xff)) } };
        return .{ .answer = .{ .body = "secret" } };
    }

    /// A host that asks before it follows, and one that only says where it went.
    fn follow(_: *Loader, request: loads.Request, to: []const u8, headers: []const engine_mod.FetchHeader) !loads.Reply {
        if (std.mem.indexOf(u8, request.url, "/asks/") != null and !try request.redirects.allows(to)) return .failed;
        return .{ .answer = .{ .url = to, .body = "followed", .headers = headers } };
    }

    fn open(self: *Loader, comptime policy: []const u8) !BrowserEngine {
        var limits: engine_mod.EngineLimits = .{};
        limits.js.heap.max_single_array_buffer_bytes = 100;
        var engine = try BrowserEngine.init(testing.allocator, .{ .limits = limits, .loader = .{ .ctx = self, .load = load } });
        errdefer engine.deinit();
        try engine.navigateHtml("https://site.example/", policy ++ "<body><script>var log = []; const get = (url, change) => { const x = new XMLHttpRequest(); x.open('GET', url, false); if (change) change(x); try { x.send() } catch (e) { return e.name + x.status } return x.responseText }</script>");
        return engine;
    }
};

test "a page that waits for an answer gets no more than one that does not" {
    var loader: Loader = .{};
    var engine = try loader.open("");
    defer engine.deinit();
    try expectJs(&engine, "get('/asks/other')", "followed");
    for ([_][]const u8{ "/asks/plain", "/tells/plain", "http://plain.test/", "https://other.test/secret", "/large" }) |url| {
        const script = try std.fmt.allocPrint(testing.allocator, "get('{s}')", .{url});
        defer testing.allocator.free(script);
        errdefer std.debug.print("{s}\n", .{url});
        try expectJs(&engine, script, "NetworkError0");
    }
    try expectJs(&engine, "get('/a', (x) => x.setRequestHeader('Cookie', 'a=b'))", "secret");

    var strict = try loader.open("<meta http-equiv=Content-Security-Policy content=\"connect-src 'self'\">");
    defer strict.deinit();
    try expectJs(&strict, "[get('/a'), get('/asks/other'), get('/tells/other'), get('https://other.test/other')].join()", "secret,NetworkError0,NetworkError0,NetworkError0");
}

test "a page that waits does not learn where a foreign server redirects to" {
    var loader: Loader = .{};
    var engine = try loader.open("");
    defer engine.deinit();
    const own = "https://site.example/b";
    const get = "get('/way', (x) => { x.onload = () => log.push(x.responseURL) })";
    for ([_]struct { []const u8, []const []const u8, []const u8 }{
        .{ get, &.{own}, "followed" },
        .{ get, &.{"https://a.test/"}, "followed" },
        .{ get, &.{ own, "https://a.test/#part" }, "followed" },
        .{ get, &.{ "https://a.test/", "https://b.test/?token" }, "NetworkError0" },
        .{ get, &.{ "https://a.test/", own }, "NetworkError0" },
        .{ "get('https://a.test/way')", &.{"https://b.test/?token"}, "NetworkError0" },
        .{ "get('https://a.test/way')", &.{own}, "NetworkError0" },
        .{ "get('https://a.test/tells/way')", &.{"https://b.test/?token"}, "NetworkError0" },
        // Chrome goes on when the first answer has the permission, which is not known here.
        .{ "get('https://a.test/way')", &.{"https://a.test/b"}, "NetworkError0" },
    }) |case| {
        const script, loader.way, const expected = case;
        errdefer std.debug.print("{s} {s}\n", .{ script, loader.way[loader.way.len - 1] });
        try expectJs(&engine, script, expected);
    }
    try expectJs(&engine, "log.join()", own ++ ",https://a.test/,https://a.test/");
    loader.way = &.{"https://a.test/"};
    loader.way_headers = &.{};
    try expectJs(&engine, "get('/way')", "NetworkError0");
}

test "which server is foreign to a request that waits is up to the document that asks" {
    const asking = "<script>const get = (url) => { const x = new XMLHttpRequest(); x.open('GET', url, false); try { x.send() } catch (e) { return e.name } return x.responseText }; " ++
        "parent.postMessage(['https://site.example', 'https://a.test'].map((server) => get(server + '/way')).join(), '*')</script>";
    var loader: Loader = .{};
    defer loader.later.deinit(testing.allocator);
    for ([_]struct { []const u8, []const []const u8, []const u8 }{
        .{ "", &.{"https://site.example/b"}, "followed,NetworkError" },
        // It has no origin, so that every server is foreign.
        .{ "sandbox", &.{"https://site.example/b"}, "NetworkError,NetworkError" },
        .{ "src", &.{"https://a.test/b"}, "NetworkError,followed" },
        .{ "src", &.{"https://site.example/b"}, "NetworkError,followed" },
        .{ "src", &.{ "https://site.example/b", "https://a.test/b" }, "NetworkError,NetworkError" },
    }) |case| {
        const kind, loader.way, const expected = case;
        errdefer std.debug.print("{s} {s}\n", .{ kind, loader.way[loader.way.len - 1] });
        loader.later.clearRetainingCapacity();
        var engine = try loader.open("");
        defer engine.deinit();
        const script = try std.mem.concat(testing.allocator, u8, &.{ "onmessage = (e) => log.push(e.data); const f = document.createElement('iframe'); if ('", kind, "' === 'sandbox') f.setAttribute('sandbox', 'allow-scripts'); " ++
            "if ('", kind, "' === 'src') f.src = 'https://a.test/frame'; else f.srcdoc = `", asking, "`; document.body.append(f)" });
        defer testing.allocator.free(script);
        _ = try engine.evalJs(script);
        for (0..3) |_| _ = try engine.tickTimers(20);
        for (loader.later.items) |id| try engine.finishLoad(id, .{ .body = asking });
        for (0..3) |_| _ = try engine.tickTimers(20);
        try expectJs(&engine, "log.join()", expected);
    }
}

test "nothing else of the page runs while it waits for an answer" {
    var loader: Loader = .{};
    defer loader.later.deinit(testing.allocator);
    var engine = try loader.open("");
    defer engine.deinit();
    loader.engine = &engine;
    _ = try engine.evalJs(
        \\const script = document.createElement('script'); script.src = 'late.js'; document.head.append(script);
    );
    _ = try engine.tickTimers(0);
    try testing.expectEqual(1, loader.later.items.len);
    _ = try engine.evalJs(
        \\const frame = document.createElement('iframe'); frame.srcdoc = '<script>parent.log.push("frame")<\/script>'; document.body.append(frame);
        \\setTimeout(() => log.push('timer')); requestAnimationFrame(() => log.push('picture')); Promise.resolve().then(() => log.push('promise'));
        \\const x = new XMLHttpRequest(); x.onload = () => { log.push('load'); Promise.resolve().then(() => log.push('own promise')) };
        \\x.open('GET', '/wait', false); x.send(); log.push(x.responseText);
    );
    try expectJs(&engine, "log.slice(0, 4).join()", "load,waited,promise,own promise");
    for (0..4) |_| _ = try engine.tickTimers(20);
    try expectJs(&engine, "['timer', 'picture', 'script', 'frame'].map((name) => log.indexOf(name) > 3).join()", "true,true,true,true");
}
