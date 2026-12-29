//! Where redirects may lead: the host asks the engine before each, and the engine looks at the answer.

const std = @import("std");
const engine_mod = @import("engine");

const BrowserEngine = engine_mod.BrowserEngine;
const loads = engine_mod.loads;
const testing = std.testing;

const page_url = "https://site.example/dir/page";
const svg = "<svg xmlns='http://www.w3.org/2000/svg' width='30' height='20'/>";

/// Follows the redirects in `ways`, each from the address before it.
const Host = struct {
    ways: []const [2][]const u8 = &.{},
    body: []const u8 = svg,
    kind: []const u8 = "text/javascript",
    /// Whether it asks the engine before it follows one.
    is_polite: bool = true,
    is_late: bool = false,
    headers: [2]engine_mod.FetchHeader = undefined,
    /// The addresses that a server heard of.
    reached: std.ArrayList(u8) = .empty,
    waiting: ?struct { u64, []const u8 } = null,

    fn load(ctx: ?*anyopaque, request: loads.Request) anyerror!loads.Reply {
        const self: *Host = @ptrCast(@alignCast(ctx.?));
        try self.reach(request.url);
        if (self.is_late and !request.is_blocking) {
            self.waiting = .{ request.id, self.wayFrom(request.url) orelse request.url };
            return .later;
        }
        var url = request.url;
        while (self.wayFrom(url)) |next| : (url = next) {
            if (self.is_polite and !try request.redirects.allows(next)) return .failed;
            try self.reach(next);
        }
        return .{ .answer = self.answer(url) };
    }

    fn wayFrom(self: *const Host, url: []const u8) ?[]const u8 {
        for (self.ways) |way| if (std.mem.eql(u8, way[0], url)) return way[1];
        return null;
    }

    fn answer(self: *Host, url: []const u8) loads.Answer {
        self.headers = .{ .{ .name = "content-type", .value = self.kind }, .{ .name = "access-control-allow-origin", .value = "https://site.example" } };
        return .{ .url = url, .body = self.body, .headers = self.headers[0..if (std.mem.indexOf(u8, url, "shared") != null) 2 else 1] };
    }

    fn reach(self: *Host, url: []const u8) !void {
        try self.reached.print(testing.allocator, "{s} ", .{url});
    }

    fn expectReached(self: *Host, expected: []const u8) !void {
        try testing.expectEqualStrings(expected, std.mem.trimEnd(u8, self.reached.items, " "));
        self.reached.clearRetainingCapacity();
    }

    fn open(self: *Host, html: []const u8, policy: ?[]const u8) !BrowserEngine {
        var limits: engine_mod.EngineLimits = .{};
        limits.js.heap.stress = true;
        var engine = try BrowserEngine.init(testing.allocator, .{ .limits = limits, .ssrf_mode = .public_web, .loader = .{ .ctx = self, .load = load } });
        errdefer engine.deinit();
        const text = try std.mem.concat(testing.allocator, u8, &.{ start, html });
        defer testing.allocator.free(text);
        try engine.navigateHtmlWithHeaders(page_url, text, .{ .content_security_policy = policy });
        return engine;
    }

    fn deinit(self: *Host) void {
        self.reached.deinit(testing.allocator);
    }
};

const start =
    \\<!doctype html><script nonce=n>var seen = [];
    \\for (const type of ['load', 'error']) document.addEventListener(type, (e) => { if (e.target !== document) seen.push(e.target.localName + ' ' + type); }, true);
    \\onerror = (...all) => { seen.push(all.join('|')); };</script>
;

fn expectSeen(engine: *BrowserEngine, expected: []const u8) !void {
    try testing.expectEqualStrings(expected, (try engine.evalJs("seen.splice(0).join()")).string.bytes);
}

const inside = "http://169.254.169.254/latest";
const evil = "https://evil.example/x";

test "a redirect to a forbidden address is not followed, whatever asks" {
    const policy = "default-src 'none'; img-src https://cdn.example/a/; style-src https://cdn.example/a/; script-src 'nonce-n' https://cdn.example/a/";
    for ([_]struct { []const u8, []const u8, []const u8 }{
        .{ "<img src=https://cdn.example/a/1>", "img error", "text/plain" },
        .{ "<link rel=stylesheet href=https://cdn.example/a/1>", "link error", "text/css" },
        .{ "<link rel=stylesheet href=https://cdn.example/a/1><script nonce=n></script>", "link error", "text/css" },
        .{ "<link rel=preload as=image href=https://cdn.example/a/1>", "link error", "text/plain" },
        .{ "<link rel=prefetch href=https://cdn.example/a/1>", "link error", "text/plain" },
        .{ "<script src=https://cdn.example/a/1></script>", "script error", "text/javascript" },
        .{ "<script defer src=https://cdn.example/a/1></script>", "script error", "text/javascript" },
        .{ "<script async src=https://cdn.example/a/1></script>", "script error", "text/javascript" },
        .{ "<script type=module src=https://cdn.example/a/1></script>", "script error", "text/javascript" },
        .{ "<script type=module nonce=x src=https://cdn.example/a/1></script>", "script error", "text/javascript" },
    }) |case| for ([_][]const u8{ inside, evil, "https://127.0.0.1/", "file:///etc/passwd", "data:text/css,p{}", "//cdn.example/a/2" }) |target| for ([_]bool{ true, false }) |is_polite| {
        errdefer std.debug.print("{s} to {s}, asked: {}\n", .{ case[0], target, is_polite });
        var host: Host = .{ .ways = &.{ .{ "https://cdn.example/a/1", "https://cdn.example/b/2" }, .{ "https://cdn.example/b/2", target } }, .kind = case[2], .is_polite = is_polite, .body = "shared" };
        defer host.deinit();
        var engine = try host.open(case[0], policy);
        defer engine.deinit();
        try expectSeen(&engine, case[1]);
        if (is_polite) try host.expectReached("https://cdn.example/a/1 https://cdn.example/b/2");
        // The page does not learn where it led.
        for (engine.cspViolations()) |violation| try testing.expectEqualStrings("https://cdn.example/a/1", violation.blocked_uri);
    };
}

test "a redirect that is allowed is followed, and after it the path in a policy does not count" {
    var host: Host = .{ .ways = &.{.{ "https://cdn.example/a/1", "https://cdn.example/shared/2" }}, .body = "seen.push(1)" };
    defer host.deinit();
    var engine = try host.open("<script src=https://cdn.example/a/1></script><script type=module src=https://cdn.example/a/1></script><script src=https://cdn.example/shared/2></script>", "script-src 'nonce-n' https://cdn.example/a/");
    defer engine.deinit();
    try expectSeen(&engine, "1,script load,1,script load,script error");
    try testing.expectEqual(1, engine.cspViolations().len);
}

test "a nonce and 'strict-dynamic' count for the redirects of their script" {
    var host: Host = .{ .ways = &.{.{ "https://cdn.example/1", "https://other.example/2" }}, .body = "seen.push(1)" };
    defer host.deinit();
    var engine = try host.open("<script nonce=n src=https://cdn.example/1></script><script nonce=n async src=https://cdn.example/1></script><script src=https://cdn.example/1></script><script nonce=n>document.body.append(Object.assign(document.createElement('script'), { src: 'https://cdn.example/1' }))</script>", "script-src 'nonce-n' 'strict-dynamic'");
    defer engine.deinit();
    try expectSeen(&engine, "1,script load,1,script load,script error,1,script load");
}

test "a policy that comes after a request does not count for it" {
    const later = "<meta http-equiv=content-security-policy content=\"default-src 'none'; script-src 'nonce-n'\">";
    var host: Host = .{ .ways = &.{.{ "https://cdn.example/1", "https://other.example/2" }}, .body = "seen.push(1)" };
    defer host.deinit();
    var engine = try host.open("<head><script defer src=https://cdn.example/1></script>" ++ later ++ "</head><script defer src=https://cdn.example/1></script>", null);
    defer engine.deinit();
    try expectSeen(&engine, "1,script load,script error");
}

test "import() and imports follow only allowed redirects" {
    const shared = "https://evil.example/shared";
    const free = "script-src 'unsafe-inline' https://cdn.example";
    for ([_]struct { []const u8, []const u8, bool }{
        .{ free, "https://cdn.example/shared", true },
        .{ free, shared, false },
        .{ free, inside, false },
        // The nonce of the script counts for what it imports.
        .{ "script-src 'nonce-n'", shared, true },
        .{ "script-src 'nonce-n'", inside, false },
    }) |case| for ([_][]const u8{
        "<script nonce=n>import('https://cdn.example/m').then(() => seen.push('came'), (e) => seen.push(e.name))</script>",
        "<script type=module nonce=n>import 'https://cdn.example/m'; seen.push('came')</script>",
    }, [_][]const u8{ "TypeError", "script error" }) |html, failure| {
        const policy, const target, const is_allowed = case;
        errdefer std.debug.print("{s} to {s} with {s}\n", .{ html, target, policy });
        var host: Host = .{ .ways = &.{.{ "https://cdn.example/m", target }}, .body = "" };
        defer host.deinit();
        var engine = try host.open(html, policy);
        defer engine.deinit();
        try expectSeen(&engine, if (is_allowed) "came" else failure);
        if (!is_allowed) try host.expectReached("https://cdn.example/m");
    };
}

test "the host asks later about a request that it answers later" {
    var host: Host = .{ .ways = &.{.{ "https://cdn.example/1", "https://cdn.example/2" }}, .kind = "image/svg+xml", .is_late = true };
    defer host.deinit();
    var engine = try host.open("<img src=https://cdn.example/1>", "img-src https://cdn.example");
    defer engine.deinit();
    const id, const next = host.waiting.?;
    try testing.expect(try engine.allowsRedirect(id, next));
    try testing.expect(try engine.allowsRedirect(id, "HTTPS://CDN.example/3#f"));
    for ([_][]const u8{ evil, inside, "blob:https://cdn.example/x", "", "/2" }) |target| try testing.expect(!try engine.allowsRedirect(id, target));
    try testing.expect(!try engine.allowsRedirect(id + 1, next));
    try engine.finishLoad(id, host.answer(next));
    // It has its answer.
    try testing.expect(!try engine.allowsRedirect(id, next));
    _ = try engine.tickTimers(0);
    try expectSeen(&engine, "img load");

    // An answer that comes from elsewhere without a question, and a request whose page has gone.
    _ = try engine.evalJs("document.images[0].src = 'https://cdn.example/1?'");
    _ = try engine.tickTimers(0);
    try engine.finishLoad(host.waiting.?[0], host.answer(evil));
    _ = try engine.tickTimers(0);
    try expectSeen(&engine, "img error");
    _ = try engine.evalJs("document.images[0].src = 'https://cdn.example/1?2'");
    _ = try engine.tickTimers(0);
    try testing.expect(try engine.allowsRedirect(host.waiting.?[0], next));
    try engine.navigateHtml(page_url, "");
    try testing.expect(!try engine.allowsRedirect(host.waiting.?[0], next));
}

test "what script fetches through the loader goes the same way" {
    var host: Host = .{ .ways = &.{.{ "https://site.example/api", evil }} };
    defer host.deinit();
    var engine = try host.open("", "connect-src 'self'");
    defer engine.deinit();
    try testing.expectEqual(null, try engine.loadNow(.other, "https://site.example/api", .none, engine.rulesFor(.connect_src, null)));
    try host.expectReached("https://site.example/api");
}

test "a detour over another origin makes an answer opaque" {
    const ways = [_][2][]const u8{ .{ "https://site.example/1", "https://other.example/2" }, .{ "https://other.example/2", "https://site.example/3" } };
    var host: Host = .{ .ways = &ways, .kind = "text/css", .body = "p { width: 1px }" };
    defer host.deinit();
    var engine = try host.open("<link rel=stylesheet href=https://site.example/1><link rel=stylesheet href=https://site.example/3>", null);
    defer engine.deinit();
    const read = "[...document.styleSheets].map((s) => { try { return s.cssRules.length } catch (e) { return e.name } }).join()";
    try testing.expectEqualStrings("SecurityError,1", (try engine.evalJs(read)).string.bytes);
    host.is_late = true;
    _ = try engine.evalJs("document.links; const l = document.querySelector('link'); l.href = 'https://site.example/4'");
    _ = try engine.tickTimers(0);
    const id = host.waiting.?[0];
    try testing.expect(try engine.allowsRedirect(id, "https://other.example/2"));
    try testing.expect(try engine.allowsRedirect(id, "https://site.example/3"));
    try engine.finishLoad(id, host.answer("https://site.example/3"));
    _ = try engine.tickTimers(0);
    try testing.expectEqualStrings("SecurityError,1", (try engine.evalJs(read)).string.bytes);
    // Without a detour the first address alone decides.
    for ([_][2][]const u8{ .{ "https://site.example/5", "1,1" }, .{ "https://other.example/6", "SecurityError,1" } }) |case| {
        const code = try std.fmt.allocPrint(testing.allocator, "l.href = '{s}'", .{case[0]});
        defer testing.allocator.free(code);
        _ = try engine.evalJs(code);
        _ = try engine.tickTimers(0);
        try engine.finishLoad(host.waiting.?[0], host.answer(case[0]));
        _ = try engine.tickTimers(0);
        try testing.expectEqualStrings(case[1], (try engine.evalJs(read)).string.bytes);
    }
}

test "a document may be redirected, but a form only where its page allows" {
    var host: Host = .{};
    defer host.deinit();
    var engine = try host.open("<form action=https://site.example/send method=post><button></button></form>", "form-action 'self'");
    defer engine.deinit();
    _ = try engine.evalJs("location.href = '/next'");
    var link = engine.takeUnloadedNavigation().?;
    defer link.deinit(testing.allocator);
    try testing.expect(try engine.allowsNavigationRedirect(evil));
    try testing.expect(!try engine.allowsNavigationRedirect(inside));
    try testing.expect(!try engine.allowsNavigationRedirect("javascript:1"));

    _ = try engine.submitForm("form");
    var form = engine.takeUnloadedNavigation().?;
    defer form.deinit(testing.allocator);
    try testing.expect(try engine.allowsNavigationRedirect("https://site.example/sent"));
    try testing.expect(!try engine.allowsNavigationRedirect(evil));
    try testing.expect(!try engine.allowsNavigationRedirect(inside));
    try testing.expectEqualStrings("https://site.example/send", engine.cspViolations()[0].blocked_uri);

    // A host that did not ask.
    try testing.expectError(error.CspBlocked, engine.navigateHtml(evil, ""));
    try testing.expectError(error.CspBlocked, engine.navigateHtmlWithHeaders(evil ++ "#f", "", .{}));
    try testing.expectEqualStrings(page_url, engine.currentUrl());
    try testing.expectEqualStrings("https://site.example/send", engine.cspViolations()[1].blocked_uri);
    try engine.navigateHtml("https://site.example/sent", "");
    try testing.expect(try engine.allowsNavigationRedirect(evil));
}

test "what the host loads for another reason than the form is not held to the rules of the form" {
    const page = "<form action=https://site.example/send method=post></form><a href=/next>x</a>";
    var host: Host = .{};
    defer host.deinit();
    for ([_]enum { nothing, sent, untaken, dropped, link }{ .nothing, .sent, .untaken, .dropped, .link }) |case| {
        errdefer std.debug.print("{t}\n", .{case});
        var engine = try host.open(page, "form-action 'self'");
        defer engine.deinit();
        if (case != .nothing) _ = try engine.submitForm("form");
        if (case != .nothing and case != .untaken) {
            var form = engine.takeUnloadedNavigation().?;
            form.deinit(testing.allocator);
        }
        switch (case) {
            .nothing, .untaken => {},
            .sent => {
                try engine.navigateHtml("https://site.example/send#f", "");
                continue;
            },
            .dropped => engine.dropUnloadedNavigation(),
            .link => {
                _ = try engine.evalJs("location.href = '/next'");
                var link = engine.takeUnloadedNavigation().?;
                link.deinit(testing.allocator);
            },
        }
        try engine.navigateHtml(evil, "");
        try testing.expectEqualStrings(evil, engine.currentUrl());
    }
}
