//! Fetches that the host carries out: what it is asked to send, and what script sees of the answers.

const std = @import("std");
const engine_mod = @import("engine");

const BrowserEngine = engine_mod.BrowserEngine;
const testing = std.testing;

const page_url = "https://site.example/dir/page?q#f";

/// Keeps every request as text and answers when it is told to.
pub const Network = struct {
    gpa: std.mem.Allocator = testing.allocator,
    asked: std.ArrayList([]u8) = .empty,
    ids: std.ArrayList(u64) = .empty,
    cancelled: usize = 0,

    pub fn deinit(self: *Network) void {
        for (self.asked.items) |text| self.gpa.free(text);
        self.asked.deinit(self.gpa);
        self.ids.deinit(self.gpa);
    }

    pub fn start(ctx: ?*anyopaque, request: engine_mod.FetchRequest) anyerror!void {
        const self: *Network = @ptrCast(@alignCast(ctx.?));
        if (std.mem.endsWith(u8, request.url, "/down")) return error.Down;
        var out: std.Io.Writer.Allocating = .init(self.gpa);
        errdefer out.deinit();
        out.writer.print("{s} {s}", .{ request.method, request.url }) catch return error.OutOfMemory;
        for (request.headers) |h| out.writer.print("|{s}={s}", .{ h.name, h.value }) catch return error.OutOfMemory;
        if (request.body.len > 0) out.writer.print("|{s}", .{request.body}) catch return error.OutOfMemory;
        try self.ids.append(self.gpa, request.id);
        const text = try out.toOwnedSlice();
        errdefer self.gpa.free(text);
        try self.asked.append(self.gpa, text);
    }

    fn cancel(ctx: ?*anyopaque, _: u64) void {
        const self: *Network = @ptrCast(@alignCast(ctx.?));
        self.cancelled += 1;
    }

    pub fn open(self: *Network, gpa: std.mem.Allocator) !BrowserEngine {
        var limits: engine_mod.EngineLimits = .{};
        limits.js.heap.stress = true;
        return self.openWith(gpa, limits);
    }

    pub fn openWith(self: *Network, gpa: std.mem.Allocator, limits: engine_mod.EngineLimits) !BrowserEngine {
        var engine = try BrowserEngine.init(gpa, .{ .limits = limits, .fetcher = .{ .ctx = self, .start = start, .cancel = cancel } });
        errdefer engine.deinit();
        try engine.navigateHtml(page_url, "<!doctype html><script>var out = ''; const show = async (p) => { try { const r = await p;" ++
            "out += [r.status, r.type, r.redirected, r.url, r.headers.get('x-a'), r.headers.get('set-cookie'), await r.text()].join(' ') + ';' } catch (e) { out += e.name + ': ' + e.message + ';' } }</script>");
        return engine;
    }

    pub fn expectLast(self: *const Network, expected: []const u8) !void {
        try testing.expectEqualStrings(expected, self.asked.items[self.asked.items.len - 1]);
    }

    /// Answers the last request.
    pub fn answer(self: *const Network, engine: *BrowserEngine, given: ?engine_mod.FetchAnswer) !void {
        try engine.finishFetch(self.ids.items[self.ids.items.len - 1], given);
        _ = try engine.tickTimers(0);
    }
};

fn run(engine: *BrowserEngine, script: []const u8) !void {
    _ = try engine.evalJs("out = ''");
    _ = try engine.evalJs(script);
}

fn expectOut(engine: *BrowserEngine, expected: []const u8) !void {
    try testing.expectEqualStrings(expected, (try engine.evalJs("out")).string.bytes);
}

const H = engine_mod.FetchHeader;

test "a fetch waits for the answer of the host" {
    var network: Network = .{};
    defer network.deinit();
    var engine = try network.open(testing.allocator);
    defer engine.deinit();
    _ = try engine.setCookieHeader(page_url, "k=v; Path=/; HttpOnly", true);

    try run(&engine, "show(fetch('../a?b#c', { headers: { 'X-One': '1', Cookie: 'no', Host: 'no', 'Sec-Fetch-Mode': 'no' } }))");
    try network.expectLast("GET https://site.example/a?b|x-one=1|accept=*/*|cookie=k=v");
    try testing.expectEqual(1, engine.openFetches());
    _ = try engine.tickTimers(100);
    try expectOut(&engine, "");
    try testing.expectEqual(null, engine.nextDueMs());
    try network.answer(&engine, .{ .status = 201, .headers = &[_]H{ .{ .name = "X-A", .value = "1" }, .{ .name = "x-a", .value = "2" }, .{ .name = "Set-Cookie", .value = "n=w" } }, .body = "body" });
    try expectOut(&engine, "201 basic false https://site.example/a?b 1, 2  body;");
    try testing.expectEqual(0, engine.openFetches());

    try run(&engine, "show(fetch('/post', { method: 'post', body: new URLSearchParams({ a: 'b c' }) }))");
    try network.expectLast("POST https://site.example/post|content-type=application/x-www-form-urlencoded;charset=UTF-8|accept=*/*|origin=https://site.example|cookie=k=v; n=w|a=b+c");
    // The host has no answer.
    try network.answer(&engine, null);
    try expectOut(&engine, "TypeError: Failed to fetch;");
    try run(&engine, "show(fetch('/down'))");
    _ = try engine.tickTimers(0);
    try expectOut(&engine, "TypeError: Failed to fetch;");
    try run(&engine, "show(fetch('file:///etc/passwd')); show(fetch('/x', { method: 'TRACE' }))");
    _ = try engine.tickTimers(0);
    try expectOut(&engine, "TypeError: Failed to fetch;TypeError: Failed to fetch;");
    try testing.expectEqual(2, network.asked.items.len);
}

test "a request that only reads has no body, and what is wrong with a request rejects" {
    var network: Network = .{};
    defer network.deinit();
    var engine = try network.open(testing.allocator);
    defer engine.deinit();
    const fetched = "TypeError: Failed to execute 'fetch' on 'Window': Request with GET/HEAD method cannot have body.;";
    for ([_][]const u8{ "{ body: 'x' }", "{ method: 'head', body: '' }", "{ method: 'GET', body: new URLSearchParams() }" }) |init| {
        var buffer: [128]u8 = undefined;
        try run(&engine, try std.fmt.bufPrint(&buffer, "show(fetch('/a', {s}))", .{init}));
        try expectOut(&engine, fetched);
    }
    try run(&engine, "show(fetch(new Request('/a', { method: 'POST', body: 'x' }), { method: 'GET' }))");
    try expectOut(&engine, fetched);
    try run(&engine, "try { new Request('/a', { body: 'x' }) } catch (e) { out += e.message }");
    try expectOut(&engine, "Failed to construct 'Request': Request with GET/HEAD method cannot have body.");
    try run(&engine, "show(fetch('/a', { method: { toString() { throw new RangeError('mine') } } }))");
    try expectOut(&engine, "RangeError: mine;");
    try testing.expectEqual(0, network.asked.items.len);

    try run(&engine, "out += [new Request('/a', { body: null }), new Request(new Request('/a')), new Request('/a').clone()].map((r) => r.method)");
    try expectOut(&engine, "GET,GET,GET");
    try run(&engine, "show(fetch('/a', { method: 'HEAD', body: undefined }))");
    try testing.expectEqual(1, network.asked.items.len);
}

test "script sees of a foreign answer what the server shares" {
    var network: Network = .{};
    defer network.deinit();
    var engine = try network.open(testing.allocator);
    defer engine.deinit();
    _ = try engine.setCookieHeader("https://other.test/", "k=v; Secure; SameSite=None", true);
    const shared = [_]H{ .{ .name = "Access-Control-Allow-Origin", .value = "https://site.example" }, .{ .name = "X-A", .value = "1" } };

    try run(&engine, "show(fetch('https://other.test/a'))");
    try network.expectLast("GET https://other.test/a|accept=*/*|origin=https://site.example");
    try network.answer(&engine, .{ .status = 200, .body = "secret" });
    try expectOut(&engine, "TypeError: Failed to fetch;");

    try run(&engine, "show(fetch('https://other.test/a'))");
    try network.answer(&engine, .{ .status = 200, .headers = &shared, .body = "told" });
    try expectOut(&engine, "200 cors false https://other.test/a   told;");
    try run(&engine, "show(fetch('https://other.test/a'))");
    try network.answer(&engine, .{ .status = 200, .headers = &(shared ++ [_]H{.{ .name = "Access-Control-Expose-Headers", .value = "x-a, set-cookie" }}), .body = "told" });
    try expectOut(&engine, "200 cors false https://other.test/a 1  told;");

    // With credentials, the server has to agree to them too.
    try run(&engine, "show(fetch('https://other.test/a', { credentials: 'include' }))");
    try network.expectLast("GET https://other.test/a|accept=*/*|origin=https://site.example|cookie=k=v");
    try network.answer(&engine, .{ .status = 200, .headers = &shared, .body = "secret" });
    try expectOut(&engine, "TypeError: Failed to fetch;");

    try run(&engine, "show(fetch('https://other.test/a', { mode: 'no-cors', headers: { 'X-One': '1' } }))");
    try network.expectLast("GET https://other.test/a|accept=*/*");
    try network.answer(&engine, .{ .status = 200, .headers = &shared, .body = "secret" });
    try expectOut(&engine, "0 opaque false    ;");
    try run(&engine, "show(fetch('https://other.test/a', { mode: 'same-origin' }))");
    try expectOut(&engine, "TypeError: Failed to fetch: cross-origin request forbidden in same-origin mode;");
}

test "a preflight goes first, and only its consent sends the request" {
    var network: Network = .{};
    defer network.deinit();
    var engine = try network.open(testing.allocator);
    defer engine.deinit();
    const put = "show(fetch('https://other.test/a', { method: 'PUT', body: 'x', headers: { 'X-Two': '2', 'X-One': '1' } }))";
    const consent = [_]H{
        .{ .name = "Access-Control-Allow-Origin", .value = "*" },
        .{ .name = "Access-Control-Allow-Methods", .value = "PUT" },
        .{ .name = "Access-Control-Allow-Headers", .value = "X-One, x-two" },
    };
    const refusals = [_]?engine_mod.FetchAnswer{
        null,
        .{ .status = 404, .headers = &consent },
        .{ .status = 200, .headers = consent[1..] },
        .{ .status = 200, .headers = consent[0..2] },
        .{ .status = 200, .headers = &.{ consent[0], consent[2] } },
        .{ .status = 302, .headers = &(consent ++ [_]H{.{ .name = "Location", .value = "/b" }}) },
    };
    for (refusals, 1..) |refusal, asked| {
        try run(&engine, put);
        try network.expectLast("OPTIONS https://other.test/a|accept=*/*|access-control-request-method=PUT|access-control-request-headers=x-one,x-two|origin=https://site.example");
        try network.answer(&engine, refusal);
        try expectOut(&engine, "TypeError: Failed to fetch;");
        try testing.expectEqual(asked, network.asked.items.len);
    }
    try run(&engine, put);
    try network.answer(&engine, .{ .status = 204, .headers = &consent });
    try expectOut(&engine, "");
    try network.expectLast("PUT https://other.test/a|x-two=2|x-one=1|content-type=text/plain;charset=UTF-8|accept=*/*|origin=https://site.example|x");
    try network.answer(&engine, .{ .status = 200, .headers = consent[0..1], .body = "done" });
    try expectOut(&engine, "200 cors false https://other.test/a   done;");
}

fn to(comptime location: []const u8) [2]H {
    return .{ .{ .name = "location", .value = location }, .{ .name = "access-control-allow-origin", .value = "*" } };
}

test "each step of a redirect is decided on its own" {
    var network: Network = .{};
    defer network.deinit();
    var engine = try network.open(testing.allocator);
    defer engine.deinit();
    _ = try engine.setCookieHeader(page_url, "k=v; Path=/", true);

    // Nothing that belongs to the first server goes to the second, and the body goes with the method.
    try run(&engine, "show(fetch('/a', { method: 'POST', body: 'x', headers: { Authorization: 'me' } }))");
    try network.answer(&engine, .{ .status = 302, .headers = &to("https://other.test/b#f") });
    try network.expectLast("GET https://other.test/b|accept=*/*|origin=https://site.example");
    // From one foreign server to another, the page is not named any more.
    try network.answer(&engine, .{ .status = 307, .headers = &to("https://third.test/c") });
    try network.expectLast("GET https://third.test/c|accept=*/*|origin=null");
    // Back home it is a stranger as well.
    try network.answer(&engine, .{ .status = 307, .headers = &to("https://site.example/d") });
    try network.expectLast("GET https://site.example/d|accept=*/*|origin=null");
    try network.answer(&engine, .{ .status = 200, .headers = to("")[1..], .body = "end" });
    try expectOut(&engine, "200 cors true https://site.example/d   end;");

    try run(&engine, "show(fetch('/a', { method: 'PUT', body: 'x' }))");
    try network.answer(&engine, .{ .status = 307, .headers = &to("b") });
    try network.expectLast("PUT https://site.example/b|content-type=text/plain;charset=UTF-8|accept=*/*|origin=https://site.example|cookie=k=v|x");
    try network.answer(&engine, .{ .status = 303, .headers = &to("c") });
    try network.expectLast("GET https://site.example/c|accept=*/*|cookie=k=v");
    try network.answer(&engine, null);

    // A foreign server that does not share its answer cannot send on either.
    try run(&engine, "show(fetch('https://other.test/a'))");
    try network.answer(&engine, .{ .status = 302, .headers = to("https://site.example/")[0..1] });
    try expectOut(&engine, "TypeError: Failed to fetch;");
    try run(&engine, "show(fetch('/a', { mode: 'same-origin' }))");
    try network.answer(&engine, .{ .status = 302, .headers = &to("https://other.test/") });
    try expectOut(&engine, "TypeError: Failed to fetch;");
    for ([_][]const H{ &to("file:///a"), &to("javascript:1"), &to("//") }) |headers| {
        try run(&engine, "show(fetch('/a'))");
        try network.answer(&engine, .{ .status = 302, .headers = headers });
        try expectOut(&engine, "TypeError: Failed to fetch;");
    }

    try run(&engine, "show(fetch('/a', { redirect: 'error' }))");
    try network.answer(&engine, .{ .status = 302, .headers = &to("b") });
    try expectOut(&engine, "TypeError: Failed to fetch;");
    try run(&engine, "show(fetch('/a', { redirect: 'manual' }))");
    try network.answer(&engine, .{ .status = 302, .headers = &to("b"), .body = "secret" });
    try expectOut(&engine, "0 opaqueredirect false https://site.example/a   ;");

    try run(&engine, "show(fetch('/a'))");
    const before = network.asked.items.len;
    while (engine.openFetches() > 0) try network.answer(&engine, .{ .status = 302, .headers = &to("/a") });
    try testing.expectEqual(20, network.asked.items.len - before);
    try expectOut(&engine, "TypeError: Failed to fetch;");
}

test "the policy of the page holds for every step of a redirect" {
    var network: Network = .{};
    defer network.deinit();
    var engine = try network.open(testing.allocator);
    defer engine.deinit();
    try engine.setCspHeader("connect-src https://site.example/a https://third.test/only");
    try run(&engine, "show(fetch('/a'))");
    // A path counts for what the page asks for, not for where a redirect leads.
    try network.answer(&engine, .{ .status = 302, .headers = &to("https://third.test/b") });
    try network.answer(&engine, .{ .status = 302, .headers = &to("https://other.test/secret") });
    try expectOut(&engine, "TypeError: Failed to fetch;");
    try testing.expectEqual(2, network.asked.items.len);
    try testing.expectEqual(1, engine.cspViolations().len);
    try testing.expectEqualStrings("https://site.example/a", engine.cspViolations()[0].blocked_uri);
}

test "nothing comes of a fetch that was aborted or whose page has gone" {
    var network: Network = .{};
    defer network.deinit();
    var engine = try network.open(testing.allocator);
    defer engine.deinit();
    try run(&engine, "var c = new AbortController(); show(fetch('/a', { signal: c.signal })); show(fetch('/b')); c.abort()");
    try expectOut(&engine, "AbortError: The operation was aborted;");
    try testing.expectEqual(1, network.cancelled);
    try engine.finishFetch(network.ids.items[0], .{ .status = 200, .body = "late" });
    _ = try engine.tickTimers(0);
    try expectOut(&engine, "AbortError: The operation was aborted;");

    try engine.navigateHtml(page_url, "<script>var out = ''; fetch('/c').then((r) => r.text()).then((t) => out += t)</script>");
    try testing.expectEqual(1, engine.openFetches());
    // The answer for the page before.
    try engine.finishFetch(network.ids.items[1], .{ .status = 200, .body = "old" });
    try network.answer(&engine, .{ .status = 200, .body = "new" });
    try expectOut(&engine, "new");
}

test "a page cannot open fetches without end" {
    var network: Network = .{};
    defer network.deinit();
    var engine = try network.open(testing.allocator);
    defer engine.deinit();
    try run(&engine, "for (let i = 0; i < 300; i++) show(fetch('/' + i))");
    try testing.expect(network.asked.items.len <= 256);
    for (0..4) |_| _ = try engine.tickTimers(0);
    try testing.expectEqual(network.asked.items.len, engine.openFetches());
}

test "two engines can have their cookies in common" {
    var jar: @import("storage").CookieJar = .init(testing.allocator, .{});
    defer jar.deinit();
    var one = try BrowserEngine.init(testing.allocator, .{ .shared_cookies = &jar });
    defer one.deinit();
    var other = try BrowserEngine.init(testing.allocator, .{ .shared_cookies = &jar });
    defer other.deinit();
    try one.navigateHtml(page_url, "<script>document.cookie = 'a=b'</script>");
    try other.navigateHtml(page_url, "");
    try testing.expectEqualStrings("a=b", (try other.evalJs("document.cookie")).string.bytes);
}

test "running out of memory in a fetch leaves the engine usable" {
    var network: Network = .{};
    defer network.deinit();
    var failing: std.testing.FailingAllocator = .init(testing.allocator, .{});
    var engine = try network.open(failing.allocator());
    defer engine.deinit();
    var fail_at: usize = 0;
    var is_through = false;
    while (!is_through) : (fail_at += 1) {
        failing.fail_index = failing.alloc_index + fail_at;
        is_through = if (steps(&network, &engine)) |_| true else |err| switch (err) {
            error.OutOfMemory => false,
            else => return err,
        };
        failing.fail_index = std.math.maxInt(usize);
        while (engine.openFetches() > 0) {
            for (network.ids.items) |id| try engine.finishFetch(id, null);
            _ = try engine.tickTimers(0);
        }
        try testing.expect(fail_at < 5_000);
    }
    try testing.expect(fail_at > 20);
}

/// A preflight, a redirect and an answer.
fn steps(network: *Network, engine: *BrowserEngine) !void {
    const asked = network.asked.items.len;
    try run(engine, "show(fetch('https://other.test/a', { method: 'PUT', body: 'x', headers: { Authorization: 'me' } }))");
    const consent = [_]H{ .{ .name = "access-control-allow-headers", .value = "authorization" }, .{ .name = "access-control-allow-methods", .value = "PUT" }, .{ .name = "access-control-allow-origin", .value = "*" }, .{ .name = "location", .value = "https://third.test/" } };
    for ([_]u16{ 200, 303, 200 }) |status| try network.answer(engine, .{ .status = status, .headers = &consent, .body = "done" });
    // Script can catch what the engine lacks, and then there is less to ask for.
    if (network.asked.items.len != asked + 3) return error.OutOfMemory;
}

test "the host answers a fetch of a frame by its number, until the frame is gone" {
    var network: Network = .{};
    defer network.deinit();
    var engine = try network.open(testing.allocator);
    defer engine.deinit();
    try run(&engine, "var f = document.createElement('iframe'); document.documentElement.append(f); show(f.contentWindow.fetch('in')); show(fetch('out'))");
    try testing.expectEqualStrings("GET https://site.example/dir/in|accept=*/*", network.asked.items[0]);
    try testing.expectEqual(2, engine.openFetches());
    try testing.expect(network.ids.items[0] != network.ids.items[1]);
    try engine.finishFetch(network.ids.items[0], .{ .status = 201 });
    try testing.expectEqual(0, engine.nextDueMs());
    _ = try engine.tickTimers(0);
    try expectOut(&engine, "201 basic false https://site.example/dir/in   ;");
    try network.answer(&engine, .{ .status = 200 });
    try expectOut(&engine, "201 basic false https://site.example/dir/in   ;200 basic false https://site.example/dir/out   ;");

    try run(&engine, "show(f.contentWindow.fetch('late'))");
    try testing.expectEqual(1, engine.openFetches());
    _ = try engine.evalJs("f.remove()");
    try testing.expectEqual(1, network.cancelled);
    try testing.expectEqual(0, engine.openFetches());
    try network.answer(&engine, .{ .status = 200 });
    try expectOut(&engine, "");
}

test "a page has as many fetches as it may have, whatever window they are of" {
    var network: Network = .{};
    defer network.deinit();
    var engine = try network.open(testing.allocator);
    defer engine.deinit();
    try run(&engine, "var f = document.createElement('iframe'); document.documentElement.append(f); for (let i = 0; i < 200; i++) { f.contentWindow.fetch('a').catch(() => out += 'x'); fetch('b').catch(() => out += 'x') }");
    try testing.expectEqual(256, network.asked.items.len);
    // One tick does not tell of all of them.
    for (0..2) |_| _ = try engine.tickTimers(0);
    try testing.expectEqual(144, (try engine.evalJs("out.length")).number);
    _ = try engine.evalJs("f.remove(); out = ''; for (let i = 0; i < 200; i++) fetch('c').catch(() => out += 'x')");
    _ = try engine.tickTimers(0);
    try testing.expectEqual(72, (try engine.evalJs("out.length")).number);
}
