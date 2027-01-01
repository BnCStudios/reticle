//! Pages from a server on this machine.

const std = @import("std");
const host_mod = @import("host");
const net = @import("net");
const test_server = @import("test_server.zig");

const Context = host_mod.Context;
const Host = host_mod.Host;
const Page = host_mod.Page;
const Route = test_server.Route;
const headerOf = test_server.headerOf;
const testing = std.testing;

/// Two servers, which are two origins of one site, and a page.
const Net = struct {
    first: test_server.Server,
    second: test_server.Server,
    host: Host,
    context: Context,
    page: *Page,

    fn init(self: *Net, routes: []const Route, options: host_mod.Options) !void {
        try self.first.start(testing.allocator, testing.io, routes);
        errdefer self.first.stop();
        try self.second.start(testing.allocator, testing.io, routes);
        errdefer self.second.stop();
        self.host = try .init(testing.allocator, testing.io, options);
        self.context = .init(testing.allocator);
        self.page = try .create(&self.host, &self.context, .{});
    }

    fn deinit(self: *Net) void {
        self.page.destroy();
        self.context.deinit();
        self.host.deinit();
        self.second.stop();
        self.first.stop();
    }

    /// The other server is in `location.hash`.
    fn goto(self: *Net, target: []const u8, options: host_mod.GotoOptions) !host_mod.Visit {
        return visit(self, self.page, target, options);
    }

    fn visit(self: *Net, page: *Page, target: []const u8, options: host_mod.GotoOptions) !host_mod.Visit {
        var buf: [256]u8 = undefined;
        return page.goto(try std.fmt.bufPrint(&buf, "http://127.0.0.1:{d}{s}#{d}", .{ self.first.port, target, self.second.port }), options);
    }
};

fn expectJs(page: *Page, script: []const u8, expected: []const u8) !void {
    errdefer std.debug.print("script: {s}\n", .{script});
    try testing.expectEqualStrings(expected, (try page.engine.evalJs(script)).string.bytes);
}

const html = "Content-Type: text/html; charset=utf-8\r\n";
/// `out` collects what happened, and `other` is the origin of the other server.
const start = "<!doctype html><script>var out = [], other = 'http://127.0.0.1:' + location.hash.slice(1);" ++
    "function on(e) { out.push(e.target.id + ' ' + e.type) }" ++
    "const show = (p) => p.then(async (r) => out.push(r.status + ' ' + r.statusText + ' ' + await r.text()), (e) => out.push(e.name))</script>";

test "a page gets its files, several at a time" {
    var routes: std.ArrayList(Route) = .empty;
    defer routes.deinit(testing.allocator);
    var body: std.Io.Writer.Allocating = .init(testing.allocator);
    defer body.deinit();
    try body.writer.writeAll(start ++ "<script id=s src=/s.js></script><link rel=stylesheet href=/s.css><p id=p>text</p>");
    for (0..12) |i| try body.writer.print("<img id=i{d} src=/i{d} onerror=on(event)>", .{ i, i });
    try routes.append(testing.allocator, .{ "/", .{ .headers = html, .body = body.written() } });
    try routes.append(testing.allocator, .{ "/s.js", .{ .headers = "Content-Type: text/javascript\r\n", .body = "out.push('ran')" } });
    try routes.append(testing.allocator, .{ "/s.css", .{ .headers = "Content-Type: text/css\r\n", .body = "p { color: rgb(1, 2, 3) }" } });
    var names: [12][8]u8 = undefined;
    for (&names, 0..) |*name, i| try routes.append(testing.allocator, .{ try std.fmt.bufPrint(name, "/i{d}", .{i}), .{ .status = "404 Not Found", .delay_ms = 150 } });

    var servers: Net = undefined;
    try servers.init(routes.items, .{ .max_requests_per_server = 4 });
    defer servers.deinit();
    const visit = try servers.goto("/", .{});
    try testing.expectEqual(host_mod.Visit{ .status = 200, .end = .settled }, visit);
    try expectJs(servers.page, "out[0] + ' ' + out.length + ' ' + getComputedStyle(document.getElementById('p')).color", "ran 13 rgb(1, 2, 3)");
    try testing.expectEqual(4, servers.first.most_active);
    const asked = servers.first.request("GET /s.js ").?;
    try testing.expectEqualStrings("*/*", headerOf(asked, "accept").?);
    // The fragment stays here.
    var buf: [64]u8 = undefined;
    try testing.expectEqualStrings(try std.fmt.bufPrint(&buf, "http://127.0.0.1:{d}/", .{servers.first.port}), headerOf(asked, "referer").?);
    try testing.expectEqual(null, headerOf(asked, "cookie"));
}

test "cookies come with every step of a redirect and belong to the context" {
    const routes = [_]Route{
        .{ "/start", .{ .status = "302 Found", .headers = "Location: /page\r\nSet-Cookie: a=1; HttpOnly\r\nSet-Cookie: b=2\r\n" } },
        .{ "/page", .{ .headers = html ++ "Set-Cookie: c=3\r\n", .body = start ++ "<script src=/moved.js></script><script>out.push(document.cookie)</script>" } },
        .{ "/moved.js", .{ .status = "301 Moved", .headers = "Location: s.js\r\nSet-Cookie: d=4\r\n" } },
        .{ "/s.js", .{ .headers = "Content-Type: text/javascript\r\nSet-Cookie: e=5\r\n", .body = "out.push('ran')" } },
    };
    var servers: Net = undefined;
    try servers.init(&routes, .{});
    defer servers.deinit();
    _ = try servers.goto("/start", .{});
    try expectJs(servers.page, "location.pathname + location.hash.length + out.join()", "/page6ran,b=2; c=3; d=4; e=5");
    try testing.expectEqual(null, headerOf(servers.first.request("GET /start ").?, "cookie"));
    try testing.expectEqualStrings("a=1; b=2", headerOf(servers.first.request("GET /page ").?, "cookie").?);
    try testing.expectEqualStrings("a=1; b=2; c=3; d=4", headerOf(servers.first.request("GET /s.js ").?, "cookie").?);

    const neighbour: *Page = try .create(&servers.host, &servers.context, .{});
    defer neighbour.destroy();
    _ = try servers.visit(neighbour, "/page", .{});
    try expectJs(neighbour, "document.cookie", "b=2; c=3; d=4; e=5");
    var apart: Context = .init(testing.allocator);
    defer apart.deinit();
    const stranger: *Page = try .create(&servers.host, &apart, .{});
    defer stranger.destroy();
    _ = try servers.visit(stranger, "/s.js", .{});
    try expectJs(stranger, "document.cookie", "e=5");
}

test "fetch goes over the network with the rules of the engine" {
    const routes = [_]Route{
        .{ "/", .{ .headers = html, .body = start ++ "<script>(async () => {" ++
            "await show(fetch('/json', { headers: { 'X-Own': '1' } }));" ++
            "await show(fetch('/post', { method: 'POST', body: '{\"a\":1}', headers: { 'Content-Type': 'application/json' } }));" ++
            "await show(fetch(other + '/json')); await show(fetch(other + '/shared', { method: 'PATCH' }));" ++
            "await show(fetch('/moved')); await show(fetch('/none')); await show(fetch('http://127.0.0.1:1/')); out.push('end') })()</script>" } },
        .{ "/json", .{ .status = "200 Fine", .body = "[1]" } },
        .{ "/post", .{ .status = "201 Created", .body = "made" } },
        .{ "OPTIONS /shared", .{ .status = "204 No Content", .headers = "Access-Control-Allow-Origin: *\r\nAccess-Control-Allow-Methods: PATCH\r\n" } },
        .{ "PATCH /shared", .{ .headers = "Access-Control-Allow-Origin: *\r\n", .body = "patched" } },
        .{ "/moved", .{ .status = "302 Found", .headers = "Location: /json?moved\r\n" } },
    };
    var servers: Net = undefined;
    try servers.init(&routes, .{});
    defer servers.deinit();
    const visit = try servers.goto("/", .{});
    try testing.expectEqual(.settled, visit.end);
    try expectJs(servers.page, "out.join('|')", "200 Fine [1]|201 Created made|TypeError|200 OK patched|200 Fine [1]|404 Not Found gone|TypeError|end");
    try testing.expectEqualStrings("1", headerOf(servers.first.request("GET /json ").?, "x-own").?);
    const posted = servers.first.request("POST /post ").?;
    try testing.expect(std.mem.endsWith(u8, posted, "\r\n\r\n{\"a\":1}"));
    try testing.expectEqualStrings("application/json", headerOf(posted, "content-type").?);
    // Of a foreign server only the origin of the page is known.
    try testing.expect(std.mem.endsWith(u8, headerOf(servers.second.request("PATCH /shared ").?, "referer").?, "/"));
    try testing.expectEqualStrings("0", headerOf(servers.second.request("PATCH /shared ").?, "content-length").?);
}

test "a page of the public web reaches no private address, not over a redirect either" {
    var routes = [_]Route{
        .{ "/", .{ .headers = html, .body = start } },
        .{ "/s.js", .{ .headers = "Content-Type: text/javascript\r\nAccess-Control-Allow-Origin: *\r\n", .body = "out.push('ran')" } },
        .{ "/away", .{ .status = "302 Found" } },
    };
    var servers: Net = undefined;
    try servers.init(&routes, .{});
    defer servers.deinit();
    var location_buf: [128]u8 = undefined;
    routes[2][1].headers = try std.fmt.bufPrint(&location_buf, "Location: http://127.0.0.1:{d}/s.js\r\n", .{servers.second.port});
    var server_buf: [64]u8 = undefined;
    var overrides = [_]host_mod.SpaceOverride{.{ .server = try std.fmt.bufPrint(&server_buf, "http://127.0.0.1:{d}", .{servers.first.port}), .space = .loopback }};
    servers.host.options.space_overrides = &overrides;

    for ([_]struct { net.policy.AddressSpace, []const u8, usize }{
        .{ .loopback, "200 OK out.push('ran'),ran,script load", 3 },
        .{ .local, "TypeError,script error", 0 },
        .{ .public, "TypeError,script error", 0 },
    }) |case| for ([_][]const u8{ "other + '/s.js'", "'/away'" }) |target| {
        overrides[0].space = case[0];
        // What was learned of a server before is not forgotten, so this goes from near to far.
        _ = try servers.goto("/", .{});
        const asked = servers.second.count();
        const script = try std.fmt.allocPrint(testing.allocator, "show(fetch({s})); const e = document.createElement('script'); e.id = 'script'; " ++
            "e.onload = e.onerror = on; e.src = {s}; document.head.append(e)", .{ target, target });
        defer testing.allocator.free(script);
        _ = try servers.page.engine.evalJs(script);
        _ = try servers.page.settle(.{});
        try expectJs(servers.page, "out.sort().join()", case[1]);
        _ = try servers.page.engine.evalJs("location.href = other + '/s.js'");
        _ = try servers.page.settle(.{});
        try testing.expectEqual(if (case[0] == .loopback) null else @as(?anyerror, error.PrivateIpBlocked), servers.page.navigation_error);
        try testing.expectEqual(asked + case[2], servers.second.count());
    };
    _ = try servers.page.engine.evalJs("location.href = '/away'");
    _ = try servers.page.settle(.{});
    try testing.expectEqual(error.PrivateIpBlocked, servers.page.navigation_error.?);
    try testing.expectError(error.PrivateIpBlocked, servers.goto("/away", .{}));
    // A server that seemed public once stays so, wherever its name leads by now.
    servers.host.options.space_overrides = &.{};
    const asked = servers.second.count();
    _ = try servers.goto("/", .{});
    _ = try servers.page.engine.evalJs("show(fetch(other + '/s.js'))");
    _ = try servers.page.settle(.{});
    try expectJs(servers.page, "out.join()", "TypeError");
    try testing.expectEqual(asked, servers.second.count());

    servers.host.options.private_addresses = .always;
    _ = try servers.goto("/", .{});
    _ = try servers.page.engine.evalJs("show(fetch(other + '/s.js'))");
    _ = try servers.page.settle(.{});
    try expectJs(servers.page, "out.join()", "200 OK out.push('ran')");
    servers.host.options.private_addresses = .never;
    try testing.expectError(error.PrivateIpBlocked, servers.goto("/", .{}));
    // The page before is still there.
    try expectJs(servers.page, "out.length + location.pathname", "1/");
}

test "what a program found on a public server leads to no private one" {
    var routes = [_]Route{
        .{ "/", .{ .headers = html, .body = "here" } },
        .{ "/away", .{ .status = "302 Found" } },
    };
    var servers: Net = undefined;
    try servers.init(&routes, .{});
    defer servers.deinit();
    var bufs: [3][128]u8 = undefined;
    const second = try std.fmt.bufPrint(&bufs[0], "http://127.0.0.1:{d}/", .{servers.second.port});
    routes[1][1].headers = try std.fmt.bufPrint(&bufs[1], "Location: {s}\r\n", .{second});
    const away = try std.fmt.bufPrint(&bufs[2], "http://127.0.0.1:{d}/away", .{servers.first.port});
    const gpa = testing.allocator;

    for ([_]?net.policy.AddressSpace{ .public, .local }) |space| {
        try testing.expectError(error.PrivateIpBlocked, servers.page.gotoWithin(space, second, .{}));
        try testing.expectError(error.PrivateIpBlocked, host_mod.getFile(&servers.host, gpa, second, .{ .space = space }));
    }
    servers.host.options.space_overrides = &.{.{ .server = away[0 .. away.len - "/away".len], .space = .public }};
    try testing.expectError(error.PrivateIpBlocked, host_mod.getFile(&servers.host, gpa, away, .{}));
    try testing.expectEqual(0, servers.second.count());

    servers.host.options.space_overrides = &.{};
    servers.host.options.max_requests_per_server_in_all = 1;
    const file = try host_mod.getFile(&servers.host, gpa, away, .{});
    defer gpa.free(file.body);
    try testing.expectEqualStrings("here", file.body);
    _ = try servers.page.gotoWithin(.loopback, away, .{});
    try testing.expectEqual(.loopback, servers.page.spaceOf());
}

test "a frame of a public server reaches no private address through the page around it" {
    var servers: Net = undefined;
    try servers.init(&.{
        .{ "/", .{ .headers = html, .body = start } },
        .{ "/frame", .{ .headers = "Content-Type: text/html\r\nSet-Cookie: lax=1\r\nReferrer-Policy: no-referrer\r\n", .body = "<body><script>const s = document.createElement('script'); s.onload = s.onerror = e => fetch(s.src, { mode: 'no-cors' }).then(r => r.type, () => 'refused').then(t => parent.postMessage(e.type + ' ' + t, '*')); s.src = decodeURIComponent(location.search.slice(1)); document.body.append(s)</script>" } },
        .{ "/s.js", .{ .headers = "Content-Type: text/javascript\r\n", .body = "" } },
    }, .{});
    defer servers.deinit();
    var server_buf: [64]u8 = undefined;
    var overrides = [_]host_mod.SpaceOverride{.{ .server = try std.fmt.bufPrint(&server_buf, "http://127.0.0.1:{d}", .{servers.second.port}), .space = .loopback }};
    servers.host.options.space_overrides = &overrides;
    // From near to far, as what was learned of a server stays.
    for ([_]net.policy.AddressSpace{ .loopback, .public }, [_][]const u8{ "load opaque", "error refused" }, [_]usize{ 2, 0 }) |space, expected, more| {
        overrides[0].space = space;
        _ = try servers.goto("/", .{});
        const asked = servers.first.count();
        _ = try servers.page.engine.evalJs("onmessage = e => out.push(e.data, e.origin === other); const f = document.createElement('iframe'); f.src = other + '/frame?' + encodeURIComponent(origin + '/s.js'); document.body.append(f)");
        _ = try servers.page.settle(.{});
        var buf: [32]u8 = undefined;
        try expectJs(servers.page, "out.join()", try std.fmt.bufPrint(&buf, "{s},true", .{expected}));
        try testing.expectEqual(asked + more, servers.first.count());
    }
}

test "a document without a server reaches what the one that made it does" {
    // It tells the page whether a script of the server here, a script from a file and a fetch came.
    const frame =
        \\<body><script>
        \\const [way, near, file] = decodeURIComponent(location.search.slice(1)).split(' ');
        \\const code = `const load = u => new Promise(done => { const s = document.createElement('script'); s.onload = s.onerror = e => done(e.type); s.src = u; document.body.append(s) });
        \\  (async () => top.postMessage([await load('${near}'), await load('${file}'), await fetch('${near}', { mode: 'no-cors' }).then(r => r.type, () => 'refused')].join(' '), '*'))()`;
        \\const markup = `<body><script>${code}<\/script>`;
        \\const inner = srcdoc => document.body.append(Object.assign(document.createElement('iframe'), { srcdoc }));
        \\if (way === 'data') location = 'data:text/html,' + encodeURIComponent(markup);
        \\if (way === 'srcdoc') inner(markup);
        \\if (way === 'opened') inner(`<script>const d = parent.document; d.open(); d.write(${JSON.stringify(markup).replaceAll('</', '<\\/')}); d.close()<\/script>`);
        \\</script>
    ;
    var servers: Net = undefined;
    try servers.init(&.{
        .{ "/", .{ .headers = html, .body = start } },
        .{ "/frame", .{ .headers = html, .body = frame } },
        .{ "/s.js", .{ .headers = "Content-Type: text/javascript\r\n", .body = "" } },
    }, .{});
    defer servers.deinit();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "page.html", .data = start });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "a.js", .data = "" });
    var files: [2][]u8 = undefined;
    for ([_][]const u8{ "page.html", "a.js" }, &files) |name, *address| {
        const path = try tmp.dir.realPathFileAlloc(testing.io, name, testing.allocator);
        defer testing.allocator.free(path);
        address.* = try host_mod.addressOf(testing.allocator, testing.io, path);
    }
    defer for (files) |address| testing.allocator.free(address);

    var server_buf: [64]u8 = undefined;
    var overrides = [_]host_mod.SpaceOverride{.{ .server = try std.fmt.bufPrint(&server_buf, "http://127.0.0.1:{d}", .{servers.second.port}), .space = .loopback }};
    servers.host.options.space_overrides = &overrides;
    // From near to far, as what was learned of a server stays.
    for ([_]net.policy.AddressSpace{ .loopback, .public }, [_][]const u8{ "load error opaque", "error error refused" }, [_]usize{ 2, 0 }) |space, expected, more| {
        overrides[0].space = space;
        for ([_]bool{ false, true }) |is_file| for ([_][]const u8{ "data", "srcdoc", "opened" }) |way| {
            errdefer std.debug.print("{t} {s}{s}\n", .{ space, way, if (is_file) " in a file" else "" });
            _ = if (is_file) try servers.page.goto(files[0], .{}) else try servers.goto("/", .{});
            const asked = servers.first.count();
            const script = try std.fmt.allocPrint(testing.allocator, "onmessage = e => out.push(e.data); const f = document.createElement('iframe'); f.src = 'http://127.0.0.1:{d}/frame?' + encodeURIComponent('{s} http://127.0.0.1:{d}/s.js {s}'); document.body.append(f)", .{ servers.second.port, way, servers.first.port, files[1] });
            defer testing.allocator.free(script);
            _ = try servers.page.engine.evalJs(script);
            _ = try servers.page.settle(.{});
            try expectJs(servers.page, "out.join()", expected);
            try testing.expectEqual(asked + more, servers.first.count());
        };
    }
}

test "a frame of a public server does not go to a private address itself" {
    var servers: Net = undefined;
    try servers.init(&.{
        .{ "/", .{ .headers = html, .body = start } },
        .{ "/frame", .{ .headers = html, .body = "<script>location = decodeURIComponent(location.search.slice(1))</script>" } },
        .{ "/there", .{ .headers = html, .body = "<script>parent.postMessage('there', '*')</script>" } },
    }, .{});
    defer servers.deinit();
    var server_buf: [64]u8 = undefined;
    var overrides = [_]host_mod.SpaceOverride{.{ .server = try std.fmt.bufPrint(&server_buf, "http://127.0.0.1:{d}", .{servers.second.port}), .space = .loopback }};
    servers.host.options.space_overrides = &overrides;
    for ([_]net.policy.AddressSpace{ .loopback, .public }, [_][]const u8{ "there", "" }, [_]usize{ 1, 0 }) |space, expected, more| {
        overrides[0].space = space;
        _ = try servers.goto("/", .{});
        const asked = servers.first.count();
        _ = try servers.page.engine.evalJs("onmessage = e => out.push(e.data); const f = document.createElement('iframe'); f.src = other + '/frame?' + encodeURIComponent(origin + '/there'); document.body.append(f)");
        _ = try servers.page.settle(.{});
        try expectJs(servers.page, "out.join()", expected);
        try testing.expectEqual(asked + more, servers.first.count());
    }
}

test "a frame of another site gets and keeps only the cookies that are for it" {
    var servers: Net = undefined;
    try servers.init(&.{
        .{ "/", .{ .headers = html, .body = start } },
        .{ "/set", .{ .headers = html ++ "Set-Cookie: strict=1; SameSite=Strict\r\nSet-Cookie: lax=1; SameSite=Lax\r\nSet-Cookie: unset=1\r\n", .body = "" } },
        .{ "/frame", .{ .headers = html ++ "Set-Cookie: framed=1\r\nSet-Cookie: framed_lax=1; SameSite=Lax\r\n", .body = "<img src=/near.png><script>const s = document.createElement('img'); s.src = '/back?' + location.search.slice(1); document.body.append(s); fetch('/fetched')</script>" } },
        .{ "/near.png", .{ .headers = "Set-Cookie: near=1\r\n", .body = "" } },
        .{ "/fetched", .{ .headers = "Set-Cookie: fetched=1\r\n", .body = "" } },
        .{ "/back", .{ .status = "302 Found", .headers = "Location: /home.png\r\nSet-Cookie: back=1\r\n", .body = "" } },
        .{ "/home.png", .{ .headers = "Set-Cookie: home=1\r\n", .body = "" } },
    }, .{});
    defer servers.deinit();
    // The same server under two names, which are two sites.
    var buf: [96]u8 = undefined;
    const elsewhere = try std.fmt.bufPrint(&buf, "http://localhost:{d}/set", .{servers.second.port});
    _ = try servers.page.goto(elsewhere, .{});
    try expectJs(servers.page, "document.cookie", "strict=1; lax=1; unset=1");
    _ = try servers.goto("/", .{});
    _ = try servers.page.engine.evalJs("const f = document.createElement('iframe'); f.src = 'http://localhost:' + location.hash.slice(1) + '/frame'; document.body.append(f)");
    _ = try servers.page.settle(.{});
    for ([_][]const u8{ "GET /frame", "GET /near.png ", "GET /back", "GET /home.png ", "GET /fetched " }) |name| {
        errdefer std.debug.print("{s}\n", .{name});
        try testing.expectEqual(null, headerOf(servers.second.request(name) orelse return error.NotAsked, "cookie"));
    }
    _ = try servers.page.goto(elsewhere, .{});
    try expectJs(servers.page, "document.cookie", "strict=1; lax=1; unset=1");
}

test "which site a request is of does not depend on the redirects before" {
    const set = "Set-Cookie: strict=1; SameSite=Strict\r\nSet-Cookie: lax=1; SameSite=Lax\r\nSet-Cookie: unset=1\r\n";
    var routes = [_]Route{
        .{ "/", .{ .headers = html ++ set, .body = start } },
        .{ "/away", .{ .status = "302 Found" } },
        .{ "/back", .{ .status = "302 Found" } },
        .{ "/home", .{ .headers = html ++ "Access-Control-Allow-Origin: null\r\nAccess-Control-Allow-Credentials: true\r\nSet-Cookie: late=1; SameSite=Strict\r\nSet-Cookie: later=1\r\n", .body = "" } },
        .{ "/seen", .{ .headers = html, .body = "" } },
    };
    const all = "strict=1; lax=1; unset=1";
    // As Chrome 158 answers.
    for ([_]struct { []const u8, []const u8 }{
        .{ "document.body.append(Object.assign(new Image(), { src: '/away' }))", "" },
        .{ "fetch('/away', { credentials: 'include' }).catch(() => {})", "" },
        .{ "document.body.append(Object.assign(document.createElement('iframe'), { src: '/away' }))", "" },
        .{ "location.href = '/away'", "between=1; between_lax=1" },
    }) |case| {
        const code, const kept_between = case;
        errdefer std.debug.print("{s}\n", .{code});
        var servers: Net = undefined;
        try servers.init(&routes, .{});
        defer servers.deinit();
        var bufs: [3][256]u8 = undefined;
        routes[1][1].headers = try std.fmt.bufPrint(&bufs[0], "Location: http://localhost:{d}/back\r\n", .{servers.second.port});
        routes[2][1].headers = try std.fmt.bufPrint(&bufs[1], "Access-Control-Allow-Origin: http://127.0.0.1:{d}\r\nAccess-Control-Allow-Credentials: true\r\n" ++
            "Set-Cookie: between=1; SameSite=Strict\r\nSet-Cookie: between_lax=1\r\nLocation: http://127.0.0.1:{d}/home\r\n", .{ servers.first.port, servers.first.port });
        _ = try servers.goto("/", .{});
        _ = try servers.page.engine.evalJs(code);
        _ = try servers.page.settle(.{});
        try testing.expectEqual(null, headerOf(servers.second.request("GET /back ") orelse return error.NotAsked, "cookie"));
        try testing.expectEqualStrings(all, headerOf(servers.first.request("GET /home ") orelse return error.NotAsked, "cookie") orelse "");
        try expectJs(servers.page, "document.cookie", all ++ "; late=1; later=1");
        _ = try servers.page.goto(try std.fmt.bufPrint(&bufs[2], "http://localhost:{d}/seen", .{servers.second.port}), .{});
        try expectJs(servers.page, "document.cookie", kept_between);
    }
}

test "an answer to a navigation keeps its cookies wherever it was asked for" {
    const set = "Set-Cookie: strict=1; SameSite=Strict\r\nSet-Cookie: lax=1; SameSite=Lax\r\nSet-Cookie: unset=1\r\n";
    const routes = [_]Route{
        .{ "/", .{ .headers = html, .body = start } },
        .{ "/set", .{ .headers = html ++ set, .body = "" } },
        .{ "/seen", .{ .headers = html, .body = "" } },
    };
    var servers: Net = undefined;
    try servers.init(&routes, .{});
    defer servers.deinit();
    for ([_][]const u8{ "/set", "/seen" }) |path| {
        _ = try servers.goto("/", .{});
        var buf: [96]u8 = undefined;
        _ = try servers.page.engine.evalJs(try std.fmt.bufPrint(&buf, "location.href = 'http://localhost:{d}{s}'", .{ servers.second.port, path }));
        _ = try servers.page.settle(.{});
        try expectJs(servers.page, "location.pathname + ' ' + document.cookie", if (path.len == 4) "/set strict=1; lax=1; unset=1" else "/seen strict=1; lax=1; unset=1");
    }
    // They stay, but a page of another site does not get the strict one sent.
    try testing.expectEqualStrings("lax=1; unset=1", headerOf(servers.second.request("GET /seen ") orelse return error.NotAsked, "cookie").?);
}

test "a public server leads no request of a local page back to the local network" {
    var routes = [_]Route{
        .{ "/", .{ .headers = html, .body = start } },
        .{ "/s.js", .{ .headers = "Content-Type: text/javascript\r\nAccess-Control-Allow-Origin: *\r\n", .body = "out.push('ran')" } },
        .{ "/back", .{ .status = "302 Found" } },
    };
    var servers: Net = undefined;
    try servers.init(&routes, .{});
    defer servers.deinit();
    var location_buf: [128]u8 = undefined;
    routes[2][1].headers = try std.fmt.bufPrint(&location_buf, "Access-Control-Allow-Origin: *\r\nLocation: http://127.0.0.1:{d}/s.js\r\n", .{servers.first.port});
    var server_bufs: [2][64]u8 = undefined;
    var overrides = [_]host_mod.SpaceOverride{
        .{ .server = try std.fmt.bufPrint(&server_bufs[0], "http://127.0.0.1:{d}", .{servers.first.port}), .space = .local },
        .{ .server = try std.fmt.bufPrint(&server_bufs[1], "http://127.0.0.1:{d}", .{servers.second.port}), .space = .local },
    };
    servers.host.options.space_overrides = &overrides;
    for ([_]struct { net.policy.AddressSpace, []const u8, usize }{
        .{ .local, "200 OK out.push('ran'),ran,script load", 3 },
        .{ .public, "TypeError,script error", 1 },
    }) |case| {
        overrides[1].space = case[0];
        const asked = servers.first.count();
        _ = try servers.goto("/", .{});
        _ = try servers.page.engine.evalJs("show(fetch(other + '/back')); const e = document.createElement('script'); e.id = 'script'; " ++
            "e.onload = e.onerror = on; e.src = other + '/back'; document.head.append(e)");
        _ = try servers.page.settle(.{});
        try expectJs(servers.page, "out.sort().join()", case[1]);
        try testing.expectEqual(asked + case[2], servers.first.count());
    }
    try testing.expectEqual(4, servers.second.count());
}

test "a page stays with its requests when the engine does not take the next one" {
    const routes = [_]Route{
        .{ "/", .{ .headers = html, .body = start } },
        .{ "/slow", .{ .delay_ms = 300, .body = "body" } },
    };
    var servers: Net = undefined;
    try servers.init(&routes, .{});
    defer servers.deinit();
    _ = try servers.goto("/", .{});
    _ = try servers.page.engine.evalJs("show(fetch('/slow'))");
    servers.page.engine.setSsrfMode(.public_web);
    try testing.expectError(error.SsrfBlocked, servers.goto("/", .{}));
    servers.page.engine.setSsrfMode(.disabled);
    try testing.expectEqual(.settled, try servers.page.settle(.{}));
    try expectJs(servers.page, "out.join()", "200 OK body");
}

test "a policy of the page holds after a redirect" {
    const routes = [_]Route{
        .{ "/", .{ .headers = html ++ "Content-Security-Policy: script-src 'self' 'unsafe-inline'; form-action 'self'\r\n", .body = start ++
            "<script id=a src=/own.js onload=on(event) onerror=on(event)></script><script id=b src=/away.js async onload=on(event) onerror=on(event)></script>" ++
            "<script id=c src=/away.js onload=on(event) onerror=on(event)></script>" } },
        .{ "/own.js", .{ .status = "302 Found", .headers = "Location: /s.js\r\n" } },
        .{ "/away.js", .{ .status = "302 Found" } },
        .{ "/s.js", .{ .headers = "Content-Type: text/javascript\r\n", .body = "out.push('ran')" } },
    };
    var changed = routes;
    var servers: Net = undefined;
    try servers.init(&changed, .{});
    defer servers.deinit();
    var buf: [128]u8 = undefined;
    changed[2][1].headers = try std.fmt.bufPrint(&buf, "Location: http://127.0.0.1:{d}/s.js\r\n", .{servers.second.port});
    _ = try servers.goto("/", .{});
    try expectJs(servers.page, "out.sort().join()", "a load,b error,c error,ran");
    _ = try servers.page.engine.evalJs("document.body.innerHTML = '<form method=post action=/away.js></form>'; document.querySelector('form').submit()");
    _ = try servers.page.settle(.{});
    try testing.expectEqual(error.RedirectNotAllowed, servers.page.navigation_error.?);
    try testing.expectEqual(0, servers.second.count());
}

test "a form in a frame is posted, and goes on as the server says" {
    const shown = "<script>parent.postMessage(location.pathname, '*')</script>";
    var servers: Net = undefined;
    try servers.init(&.{
        .{ "/a", .{ .headers = html, .body = start ++ "<iframe name=in></iframe><form method=post target=in action=/kept><input name=q value='x y'></form>" } },
        .{ "POST /kept", .{ .status = "307 Temporary Redirect", .headers = "Location: /form\r\n" } },
        .{ "POST /form", .{ .status = "302 Found", .headers = "Location: /b\r\n" } },
        .{ "GET /b", .{ .headers = html, .body = shown } },
    }, .{});
    defer servers.deinit();
    _ = try servers.goto("/a", .{});
    _ = try servers.page.engine.evalJs("onmessage = e => out.push(e.data); document.forms[0].submit()");
    _ = try servers.page.settle(.{});
    try expectJs(servers.page, "out.join() + location.pathname", "/b/a");
    for ([_][]const u8{ "POST /kept ", "POST /form " }) |line| {
        const form = servers.first.request(line).?;
        try testing.expect(std.mem.endsWith(u8, form, "\r\n\r\nq=x+y"));
        try testing.expectEqualStrings("application/x-www-form-urlencoded", headerOf(form, "content-type").?);
        try testing.expect(std.mem.startsWith(u8, headerOf(form, "origin").?, "http://127.0.0.1:"));
    }
    const last = servers.first.request("GET /b ").?;
    try testing.expect(std.mem.endsWith(u8, last, "\r\n\r\n"));
    try testing.expectEqual(null, headerOf(last, "content-type"));
}

test "pages send the user on, and only the last one stays in the history" {
    const routes = [_]Route{
        .{ "/a", .{ .headers = html, .body = start ++ "<form id=f method=post action=/form><input name=q value='x y'></form>" } },
        .{ "POST /form", .{ .status = "303 See Other", .headers = "Location: /b\r\n" } },
        .{ "/b", .{ .headers = html, .body = "<img src=/slow><script>location.href = '/c?1'</script>" } },
        .{ "/c", .{ .headers = html, .body = start } },
        .{ "/slow", .{ .delay_ms = 60_000 } },
        .{ "/nothing", .{ .status = "204 No Content" } },
        .{ "/pdf", .{ .headers = "Content-Type: application/pdf\r\n" } },
        .{ "/round", .{ .status = "302 Found", .headers = "Location: /round\r\n" } },
    };
    var servers: Net = undefined;
    try servers.init(&routes, .{});
    defer servers.deinit();
    _ = try servers.goto("/a", .{});
    _ = try servers.page.engine.evalJs("document.getElementById('f').submit()");
    // The slow image belongs to a page that has gone.
    try testing.expectEqual(.settled, try servers.page.settle(.{ .timeout_ms = 30_000 }));
    try expectJs(servers.page, "location.pathname + location.search + history.length", "/c?12");
    const form = servers.first.request("POST /form ").?;
    try testing.expect(std.mem.endsWith(u8, form, "\r\n\r\nq=x+y"));
    try testing.expectEqualStrings("application/x-www-form-urlencoded", headerOf(form, "content-type").?);
    try testing.expect(headerOf(form, "origin") != null);

    for ([_]struct { []const u8, anyerror }{
        .{ "/nothing", error.NoContent },
        .{ "/pdf", error.UnsupportedContentType },
        .{ "/round", error.TooManyRedirects },
    }) |case| try testing.expectError(case[1], servers.goto(case[0], .{}));
    try expectJs(servers.page, "location.pathname", "/c");
    const missing = try servers.goto("/missing", .{});
    try testing.expectEqual(404, missing.status);
    try expectJs(servers.page, "document.body.textContent", "gone");
    _ = try servers.page.reload(.{});
    try expectJs(servers.page, "location.pathname + history.length", "/missing3");
}

test "a server that does not answer costs no more than the time that was given" {
    const routes = [_]Route{
        .{ "/", .{ .headers = html, .body = start ++ "<script id=s src=/never onerror=on(event)></script><script>out.push('went on')</script><img src=/never>" } },
        .{ "/never", .{ .delay_ms = 60_000 } },
    };
    var servers: Net = undefined;
    try servers.init(&routes, .{});
    defer servers.deinit();
    const began = std.Io.Clock.awake.now(testing.io);
    const visit = try servers.goto("/", .{ .timeout_ms = 700 });
    try testing.expectEqual(.timeout, visit.end);
    try expectJs(servers.page, "out.join()", "s error,went on");
    try testing.expectError(error.Timeout, servers.goto("/never", .{ .timeout_ms = 200 }));
    try testing.expect(began.untilNow(testing.io, .awake).toMilliseconds() < 20_000);
}

test "a server says who may know where a request came from" {
    const routes = [_]Route{
        .{ "/", .{ .headers = html ++ "Referrer-Policy: no-referrer\r\n", .body = start ++ "<script src=/s.js></script>" } },
        .{ "/s.js", .{ .headers = "Content-Type: text/javascript\r\n" } },
    };
    var servers: Net = undefined;
    try servers.init(&routes, .{});
    defer servers.deinit();
    _ = try servers.goto("/", .{});
    try testing.expectEqual(null, headerOf(servers.first.request("GET /s.js ").?, "referer"));
}

test "with virtual time the page waits for the network and not the other way round" {
    const routes = [_]Route{
        .{ "/", .{ .headers = html, .body = start ++ "<script>const from = Date.now(); setTimeout(() => out.push('timer'), 100); show(fetch('/slow')).then(() => out.push(Date.now() - from))</script>" } },
        .{ "/slow", .{ .delay_ms = 400, .body = "body" } },
    };
    var servers: Net = undefined;
    try servers.init(&routes, .{});
    defer servers.deinit();
    const page: *Page = try .create(&servers.host, &servers.context, .{ .time = .{ .virtual = 1_000_000_000_000 } });
    defer page.destroy();
    _ = try servers.visit(page, "/", .{});
    try expectJs(page, "out.join()", "200 OK body,0,timer");
}

test "a sandboxed frame navigating the top cannot send the bank's Strict cookie" {
    inline for (.{
        "<script>top.location='http://127.0.0.1:{d}/transfer'</script>",
        "<a target=_top href='http://127.0.0.1:{d}/transfer'>pay</a><script>document.querySelector('a').click()</script>",
        "<script>open('http://127.0.0.1:{d}/transfer','_top')</script>",
    }) |action| {
        errdefer std.debug.print("frame: {s}\n", .{action});
        var routes = [_]Route{
            .{ "/bank", .{ .headers = html ++ "Set-Cookie: strict=1; SameSite=Strict\r\nSet-Cookie: lax=1; SameSite=Lax\r\n" } },
            .{ "/ad", .{ .headers = html } },
            .{ "/transfer", .{ .headers = html, .body = "done" } },
        };
        var servers: Net = undefined;
        try servers.init(&routes, .{});
        defer servers.deinit();
        var buffers: [2][256]u8 = undefined;
        routes[0][1].body = try std.fmt.bufPrint(&buffers[0], "<iframe sandbox='allow-scripts allow-top-navigation' src='http://localhost:{d}/ad'></iframe>", .{servers.second.port});
        routes[1][1].body = try std.fmt.bufPrint(&buffers[1], action, .{servers.first.port});
        _ = try servers.goto("/bank", .{});
        _ = try servers.page.settle(.{});
        const request = servers.first.request("GET /transfer ") orelse return error.NotAsked;
        try testing.expectEqualStrings("lax=1", headerOf(request, "cookie") orelse "");
        try testing.expect(std.mem.startsWith(u8, headerOf(request, "referer") orelse "", "http://localhost:"));
    }
}

test "an opaque frame posting to the top stays opaque through redirects" {
    var servers: Net = undefined;
    try servers.init(&.{
        .{ "/bank", .{ .headers = html ++ "Set-Cookie: strict=1; SameSite=Strict\r\n", .body = start ++ "<iframe sandbox='allow-forms allow-scripts allow-top-navigation' src=/sender></iframe>" } },
        .{ "/sender", .{ .headers = html, .body = "<form method=post target=_top action=/hop><input name=q value=1></form><script>document.forms[0].submit()</script>" } },
        .{ "POST /hop", .{ .status = "307 Temporary Redirect", .headers = "Location: /final\r\n" } },
        .{ "POST /final", .{ .headers = html, .body = "done" } },
    }, .{});
    defer servers.deinit();
    _ = try servers.goto("/bank", .{});
    _ = try servers.page.settle(.{});
    for ([_][]const u8{ "POST /hop ", "POST /final " }) |line| {
        const request = servers.first.request(line) orelse return error.TestUnexpectedResult;
        try testing.expectEqualStrings("null", headerOf(request, "origin").?);
        try testing.expectEqual(null, headerOf(request, "cookie"));
        try testing.expect(std.mem.endsWith(u8, headerOf(request, "referer").?, "/sender"));
    }
}

test "a slow navigation keeps the document deadline until the answer is an attachment" {
    const Observer = struct {
        done: std.Io.Event = .unset,
        received: u64 = 0,

        fn note(ctx: *anyopaque, event: host_mod.DownloadEvent) void {
            const self: *@This() = @ptrCast(@alignCast(ctx));
            switch (event) {
                .begun => {},
                .progress => |p| {
                    if (p.state == .in_progress) return;
                    if (p.state == .completed) self.received = p.received;
                    self.done.set(testing.io);
                },
            }
        }
    };
    var observer: Observer = .{};
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const path = try tmp.dir.realPathFileAlloc(testing.io, ".", testing.allocator);
    defer testing.allocator.free(path);
    var downloads: host_mod.Downloads = .{ .gpa = testing.allocator, .io = testing.io, .listener = .{ .ctx = &observer, .call = Observer.note } };
    var servers: Net = undefined;
    const body = "abcdefgh";
    try servers.init(&.{
        .{ "/page", .{ .headers = html, .body = body, .byte_delay_ms = 100 } },
        .{ "/save", .{ .headers = html ++ "Content-Disposition: attachment; filename=test.txt\r\n", .body = body, .byte_delay_ms = 100 } },
    }, .{ .request_timeout_ms = 400 });
    defer servers.deinit();
    // Adopted jobs still use the host when the download list is drained.
    defer downloads.deinit();
    try downloads.set(.allow, path);
    servers.page.downloads = &downloads;
    defer servers.page.downloads = null;
    try testing.expectError(error.Timeout, servers.goto("/page", .{ .timeout_ms = 5000 }));
    try testing.expectError(error.IsDownload, servers.goto("/save", .{ .timeout_ms = 5000 }));
    try observer.done.waitTimeout(testing.io, .{ .duration = .{ .raw = .fromSeconds(5), .clock = .awake } });
    try testing.expectEqual(body.len, observer.received);
}

/// Names each server differently once it has refused the page.
const Names = struct {
    refused: std.ArrayList(u8) = .empty,
    asked: usize = 0,

    fn of(ctx: *anyopaque, url: []const u8) []const u8 {
        const self: *Names = @ptrCast(@alignCast(ctx));
        return if (self.refused.items.len > 0 and std.mem.startsWith(u8, url, self.refused.items)) "Other/1" else "Own/1";
    }

    fn isRefused(ctx: *anyopaque, answer: *const host_mod.Agents.Answer) anyerror!bool {
        const self: *Names = @ptrCast(@alignCast(ctx));
        self.asked += 1;
        if (answer.status != 403) return false;
        self.refused.clearRetainingCapacity();
        try self.refused.appendSlice(testing.allocator, answer.url[0..std.mem.lastIndexOfScalar(u8, answer.url, '/').?]);
        return true;
    }
};

test "a refused page is asked for once more from the start, under the name that its server gets" {
    var routes = [_]Route{
        .{ "GET /from", .{ .status = "302 Found" } },
        .{ "GET /refuses", .{ .status = "403 Forbidden", .headers = html, .body = "<p>no</p><img src=/file>" } },
        .{ "POST /refuses", .{ .status = "403 Forbidden", .headers = html, .body = "<p>no</p>" } },
        .{ "GET /file", .{ .status = "403 Forbidden" } },
    };
    var names: Names = .{};
    defer names.refused.deinit(testing.allocator);
    var servers: Net = undefined;
    try servers.init(&routes, .{ .user_agent = "Own/1", .agents = .{ .ctx = &names, .of = Names.of, .isRefused = Names.isRefused } });
    defer servers.deinit();
    var buf: [128]u8 = undefined;
    routes[0][1].headers = try std.fmt.bufPrint(&buf, "Location: http://localhost:{d}/refuses\r\n", .{servers.second.port});
    try testing.expectEqual(403, (try servers.goto("/from", .{})).status);
    const wanted = [_]struct { *test_server.Server, []const []const u8 }{
        .{ &servers.first, &.{ "GET /from |Own/1", "GET /from |Own/1" } },
        .{ &servers.second, &.{ "GET /refuses |Own/1", "GET /refuses |Other/1", "GET /file |Other/1" } },
    };
    for (wanted) |case| {
        try testing.expectEqual(case[1].len, case[0].requests.items.len);
        for (case[1], case[0].requests.items) |line, request| {
            const bar = std.mem.indexOfScalar(u8, line, '|').?;
            try testing.expectStringStartsWith(request, line[0..bar]);
            try testing.expectEqualStrings(line[bar + 1 ..], headerOf(request, "user-agent").?);
        }
    }
    // Neither the second answer nor a file of the page is a question, and nor is the answer to a form.
    try testing.expectEqual(2, names.asked);
    try expectJs(servers.page, "navigator.userAgent", "Other/1");
    _ = try servers.page.engine.evalJs("document.body.innerHTML = '<form method=post action=/refuses>'; document.forms[0].submit()");
    _ = try servers.page.settle(.{});
    try testing.expectEqual(2, names.asked);
    try testing.expectEqual(4, servers.second.count());
}
