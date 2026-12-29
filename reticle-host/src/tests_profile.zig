//! What `Options.profile` changes, with a page of 127.0.0.1 and a frame of localhost, which are two sites.

const std = @import("std");
const host_mod = @import("host");
const test_server = @import("test_server.zig");

const headerOf = test_server.headerOf;
const testing = std.testing;

const html = "Content-Type: text/html\r\n";
/// What a document may keep. `t` takes what a refusal throws.
const asks = "<script>const t = (f) => { try { return f() } catch (e) { return e.name } };" ++
    "const kept = [t(() => { localStorage.a = 1; return localStorage.a }), t(() => { sessionStorage.a = 2; return sessionStorage.a }), typeof indexedDB, typeof caches, navigator.cookieEnabled, navigator.globalPrivacyControl].join()</script>";
const routes = [_]test_server.Route{
    .{ "/", .{ .headers = html ++ "Referrer-Policy: unsafe-url\r\n", .body = "<!doctype html><script>var got = ''; onmessage = (e) => got = e.data</script>" ++ asks } },
    .{ "/frame", .{ .headers = html, .body = asks ++ "<script>parent.postMessage(kept, '*')</script>" } },
    .{ "/near", .{ .headers = "Access-Control-Allow-Origin: *\r\n", .body = "" } },
    .{ "/image", .{ .headers = "", .body = "" } },
    .{ "/sent", .{ .headers = "Access-Control-Allow-Origin: *\r\nAccess-Control-Allow-Headers: x-own\r\n", .body = "" } },
    .{ "/next", .{ .headers = html, .body = asks } },
};

fn check(profile: host_mod.Profile, own: []const u8, guest: []const u8, cookies: []const u8) !void {
    const is_private = profile == .privacy;
    const gpa = testing.allocator;
    var server: test_server.Server = undefined;
    try server.start(gpa, testing.io, &routes);
    defer server.stop();
    var host: host_mod.Host = try .init(gpa, testing.io, .{ .profile = profile });
    defer host.deinit();
    var context: host_mod.Context = .init(gpa);
    defer context.deinit();
    const page: *host_mod.Page = try .create(&host, &context, .{});
    defer page.destroy();
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const address = try std.fmt.allocPrint(arena, "http://127.0.0.1:{d}/?secret", .{server.port});
    _ = try page.goto(address, .{});
    _ = try page.engine.evalJs(try std.fmt.allocPrint(arena,
        \\const far = 'http://localhost:{d}';
        \\document.body.append(Object.assign(document.createElement('iframe'), {{ src: far + '/frame' }}), Object.assign(new Image(), {{ src: far + '/image' }}));
        \\fetch('/near'); fetch(far + '/sent', {{ headers: {{ 'x-own': '1' }} }});
    , .{server.port}));
    _ = try page.settle(.{});
    try testing.expectEqualStrings(own, (try page.engine.evalJs("kept")).string.bytes);
    try testing.expectEqualStrings(guest, (try page.engine.evalJs("got")).string.bytes);
    _ = try page.engine.evalJs("location.href = far + '/next'");
    _ = try page.settle(.{});
    // Visited itself, the other site keeps what it wants.
    try testing.expectEqualStrings(own, (try page.engine.evalJs("kept")).string.bytes);

    for ([_][]const u8{ "GET /?secret ", "GET /near ", "GET /frame ", "GET /image ", "OPTIONS /sent ", "GET /sent ", "GET /next " }, 0..) |line, i| {
        errdefer std.debug.print("{t}: {s}\n", .{ profile, line });
        const asked = server.request(line) orelse return error.NotAsked;
        try testing.expectEqualDeep(@as(?[]const u8, if (is_private) "1" else null), headerOf(asked, "sec-gpc"));
        const is_told = i == 1 or i > 1 and !is_private;
        try testing.expectEqualDeep(@as(?[]const u8, if (is_told) address else null), headerOf(asked, "referer"));
    }

    // Only secure servers may set cookies for other sites.
    const far = "https://far.example/";
    _ = try context.cookies.setCookieFrom(far, "visited=1; Secure; SameSite=None", 0, .{ .is_http_api = true });
    _ = try context.cookies.setCookieFrom(far, "framed=1; Secure; SameSite=None", 0, .{ .is_http_api = true, .is_same_site = false });
    try testing.expectEqualStrings(cookies, try page.cookiesFor(arena, far, .{ .is_same_site = false }));
    // On a visit all that was kept is sent.
    try testing.expectEqualStrings(if (is_private) "visited=1" else "visited=1; framed=1", try page.cookiesFor(arena, far, .{ .is_same_site = false, .is_top_level_navigation = true }));
}

test "compat leaves other sites their cookies, storage and referrers" {
    try check(.compat, "1,2,object,object,true,", "1,2,object,object,true,", "visited=1; framed=1");
}

test "privacy keeps other sites inside a page from knowing the user" {
    try check(.privacy, "1,2,object,object,true,true", "SecurityError,SecurityError,undefined,undefined,false,true", "");
}
