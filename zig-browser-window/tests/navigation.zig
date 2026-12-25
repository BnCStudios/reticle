//! Loading pages, pages the engine cannot show, and what happens after.
const std = @import("std");
const session_mod = @import("session");
const Fixture = @import("fixture.zig").Fixture;
const File = @import("server.zig").File;
const keys = session_mod.keys;
const testing = std.testing;

const style = "<style>button,a,input{display:block;width:200px;height:30px;background:#ccc}</style>";
const back: keys.Key = .{ .vk = keys.vk.left, .modifiers = .{ .alt = true } };

fn link(comptime href: []const u8) []const u8 {
    return style ++ "<a id=\"a\" href=\"" ++ href ++ "\">go</a>";
}

fn button(comptime code: []const u8) []const u8 {
    return style ++ "<button id=\"b\" type=\"button\">go</button><p id=\"o\"></p><script>var o = document.getElementById('o'); document.getElementById('b').addEventListener('click', function () { " ++ code ++ " });</script>";
}

fn sendOn(comptime to: []const u8) []const u8 {
    return "<script>location.href = '" ++ to ++ "';</script>";
}

fn repeated(comptime text: []const u8, count: usize) ![]u8 {
    const out = try testing.allocator.alloc(u8, text.len * count);
    for (0..count) |index| @memcpy(out[index * text.len ..][0..text.len], text);
    return out;
}

fn expectRequests(fixture: *Fixture, wanted: []const []const u8) !void {
    errdefer for (fixture.server.requests[0..fixture.server.count]) |*request| std.debug.print("got: {s}\n", .{request.raw()});
    try testing.expect(fixture.server.exact(wanted));
}

test "a redirect loop ends and stays ended" {
    var fixture: Fixture = try .serve(&.{
        .{ .target = "/", .bytes = link("/x") },
        .{ .target = "/x", .bytes = sendOn("/y") },
        .{ .target = "/y", .bytes = sendOn("/x") },
    }, "/");
    defer fixture.close();
    try fixture.click("a");
    try testing.expectEqual(error.TooManyRedirects, fixture.session.navigation_error orelse error.None);
    try testing.expectEqual(1 + 8, fixture.server.count);
    for (0..3) |_| try fixture.session.tick(10);
    try testing.expectEqual(null, fixture.session.navigation_error);
    try testing.expectEqual(1 + 8, fixture.server.count);
}

test "eight pages in a row load, and only the last one is in the history" {
    var fixture: Fixture = try .serve(&.{
        .{ .target = "/", .bytes = link("/1") },
        .{ .target = "/1", .bytes = sendOn("/2") },
        .{ .target = "/2", .bytes = sendOn("/3") },
        .{ .target = "/3", .bytes = sendOn("/4") },
        .{ .target = "/4", .bytes = sendOn("/5") },
        .{ .target = "/5", .bytes = sendOn("/6") },
        .{ .target = "/6", .bytes = sendOn("/7") },
        .{ .target = "/7", .bytes = sendOn("/8") },
        .{ .target = "/8", .bytes = "end" },
    }, "/");
    defer fixture.close();
    try fixture.click("a");
    try testing.expectEqual(null, fixture.session.navigation_error);
    try fixture.expectPath("/8");
    try fixture.now(.{ .key_down = back });
    try fixture.expectPath("/");
    try fixture.now(.{ .key_up = back });
    try fixture.now(.{ .key_down = .{ .vk = keys.vk.right, .modifiers = .{ .alt = true } } });
    try fixture.expectPath("/8");
    try testing.expectEqual(9, fixture.server.count);
}

test "going back to a page that now sends the user on follows it" {
    var fixture: Fixture = try .serve(&.{
        .{ .target = "/", .bytes = link("/r") },
        .{ .target = "/r", .bytes = "<script>if (localStorage.getItem('seen')) location.href = '/end'; localStorage.setItem('seen', '1');</script>" ++ comptime link("/end") },
        .{ .target = "/end", .bytes = "end" },
    }, "/");
    defer fixture.close();
    try fixture.click("a");
    try fixture.expectPath("/r");
    try fixture.click("a");
    try fixture.expectPath("/end");
    try fixture.tap(back.vk, "", back.modifiers);
    try testing.expectEqual(null, fixture.session.navigation_error);
    try fixture.expectPath("/end");
    try expectRequests(&fixture, &.{ "/", "/r", "/end", "/end" });
    // It is not in the way of going further back.
    try fixture.tap(back.vk, "", back.modifiers);
    try fixture.expectPath("/");
}

test "a link within the page never loads it again" {
    var fixture: Fixture = try .serve(&.{.{ .target = "/", .bytes = style ++
        "<input id=\"q\"><a id=\"a\" href=\"#t\">go</a><p id=\"t\">t</p><script>window.addEventListener('hashchange', function () { history.replaceState(null, '', '/'); });</script>" }}, "/");
    defer fixture.close();
    const doc = fixture.session.engine.dom();
    try fixture.click("q");
    try fixture.tap('A', "a", .{});
    const document = fixture.session.engine.documentId();
    try fixture.click("a");
    try testing.expectEqual(document, fixture.session.engine.documentId());
    try testing.expectEqualStrings("a", doc.get(doc.getElementById("q").?).?.form_state.value.?);
    try expectRequests(&fixture, &.{"/"});
}

test "a link to a place on another page goes to that place" {
    var fixture: Fixture = try .serve(&.{
        .{ .target = "/", .bytes = link("/p?x=1#low") },
        .{ .target = "/p?x=1", .bytes = "<div style=\"height:2000px\">x</div><p id=\"low\">low</p><div style=\"height:900px\"></div><script>console.log(location.hash);</script>" },
    }, "/");
    defer fixture.close();
    try fixture.click("a");
    try fixture.expectPath("/p?x=1#low");
    try fixture.expectConsole("#low\n");
    try testing.expect(fixture.session.engine.state.scroll_y >= 2000);
    try expectRequests(&fixture, &.{ "/", "/p?x=1" });
}

test "a link cannot add lines to the request" {
    var fixture: Fixture = try .serve(&.{ .{ .target = "/", .bytes = link("/z") }, .{ .target = "/z", .bytes = "z" } }, "/");
    defer fixture.close();
    var buffer: [128]u8 = undefined;
    const doc = fixture.session.engine.dom();
    const href = try std.fmt.bufPrint(&buffer, "http://127.0.0.1:{d}/z HTTP/1.1\r\nX-Injected: yes\r\nX-Rest:", .{fixture.server.port});
    try doc.setAttribute(doc.getElementById("a").?, "href", href);
    const document = fixture.session.engine.documentId();
    try fixture.click("a");
    try testing.expectEqual(document, fixture.session.engine.documentId());
    try expectRequests(&fixture, &.{"/"});
    try fixture.expectConsole("navigation stopped: invalid URL\n");
    for ([_][]const u8{ "/z HTTP/1.1\r\nX-Injected: yes\r\nX-Rest:", "/a b", "/a#\x01" }) |target| {
        const url = try std.fmt.bufPrint(&buffer, "http://127.0.0.1:{d}{s}", .{ fixture.server.port, target });
        try testing.expectError(error.InvalidUrl, session_mod.Session.init(testing.allocator, testing.io, url, 480, 360, .{}));
    }
    try expectRequests(&fixture, &.{"/"});
}

test "redirects, other hosts and other types are not opened" {
    var fixture: Fixture = try .serve(&.{
        .{ .target = "/", .bytes = link("/moved") },
        .{ .target = "/moved", .bytes = "", .status = "302 Found", .location = "/target" },
        .{ .target = "/target", .bytes = "target" },
        .{ .target = "/text", .bytes = "<p>text</p>", .content_type = "text/plain" },
    }, "/");
    defer fixture.close();
    const doc = fixture.session.engine.dom();
    const document = fixture.session.engine.documentId();
    for ([_]struct { []const u8, anyerror }{
        .{ "/moved", error.TooManyRedirects },
        .{ "/text", error.UnexpectedContentType },
        .{ "http://127.0.0.1.invalid/", error.NotLoopback },
        .{ "http://127.0.0.10/", error.NotLoopback },
    }) |case| {
        errdefer std.debug.print("href: {s}\n", .{case[0]});
        try doc.setAttribute(doc.getElementById("a").?, "href", case[0]);
        try fixture.click("a");
        try testing.expectEqual(case[1], fixture.session.navigation_error orelse error.None);
        try testing.expectEqual(document, fixture.session.engine.documentId());
    }
    try expectRequests(&fixture, &.{ "/", "/moved", "/text" });
}

test "a form is posted once with its type and body" {
    var fixture: Fixture = try .serve(&.{
        .{ .target = "/", .bytes = style ++ "<form method=\"post\" action=\"/post\"><input name=\"q\" value=\"a b&c\"><button id=\"b\">send</button></form>" },
        .{ .target = "/post", .bytes = "posted" },
    }, "/");
    defer fixture.close();
    try fixture.click("b");
    try fixture.expectPath("/post");
    try testing.expectEqual(2, fixture.server.count);
    const request = fixture.server.requests[1].raw();
    errdefer std.debug.print("{s}\n", .{request});
    try testing.expect(std.mem.startsWith(u8, request, "POST /post HTTP/1.1\r\n"));
    try testing.expect(std.mem.indexOf(u8, request, "\r\nContent-Type: application/x-www-form-urlencoded\r\n") != null);
    try testing.expect(std.mem.endsWith(u8, request, "\r\n\r\nq=a+b%26c"));
}

const ran = "<p id=\"o\">no</p><a id=\"a\" href=\"/\">go</a><script>document.getElementById('o').textContent = 'yes';</script>";
const no_scripts = [_][]const u8{"script-src 'none'"};

test "the server's security policy holds for the first page, links, forms and history" {
    var fixture: Fixture = try .serve(&.{
        .{ .target = "/", .bytes = style ++ "<form method=\"post\" action=\"/post\"><button id=\"b\">send</button></form>" ++ ran, .policies = &no_scripts },
        .{ .target = "/post", .bytes = style ++ ran, .policies = &no_scripts },
        .{ .target = "/open", .bytes = style ++ ran },
    }, "/");
    defer fixture.close();
    try fixture.expectText("o", "no");
    try fixture.expectConsole("csp blocked inline script\n");
    try fixture.click("b");
    try fixture.expectPath("/post");
    try fixture.expectText("o", "no");
    try fixture.click("a");
    try fixture.expectPath("/");
    try fixture.expectText("o", "no");
    try fixture.tap(back.vk, "", back.modifiers);
    try fixture.expectPath("/post");
    try fixture.expectText("o", "no");
    // The policy goes with its page.
    const doc = fixture.session.engine.dom();
    try doc.setAttribute(doc.getElementById("a").?, "href", "/open");
    try fixture.click("a");
    try fixture.expectText("o", "yes");
}

test "a script that the policy blocks does not run in the trial load either" {
    var fixture: Fixture = try .serve(&.{
        .{ .target = "/", .bytes = link("/p") },
        // Only a script that runs makes this page impossible to show.
        .{ .target = "/p", .bytes = "<p id=\"o\">fine</p><script>document.getElementById('o').innerHTML = '<b>x</b>'.repeat(5000);</script>", .policies = &no_scripts },
    }, "/");
    defer fixture.close();
    try fixture.click("a");
    try testing.expectEqual(null, fixture.session.navigation_error);
    try fixture.expectPath("/p");
    try fixture.expectText("o", "fine");
}

test "every security policy of a page applies" {
    const numbered = "<p id=\"o\"></p><a id=\"a\" href=\"/\">go</a>" ++ comptime numberedScripts(3);
    var fixture: Fixture = try .serve(&.{
        .{ .target = "/", .bytes = link("/list") },
        .{ .target = "/list", .bytes = style ++ ran, .policies = &.{"img-src 'self', script-src 'none'"} },
        .{ .target = "/twice", .bytes = style ++ ran, .policies = &.{ "img-src 'self'", "script-src 'none'" } },
        .{ .target = "/meta", .bytes = comptime policyMeta("script-src 'none'") ++ style ++ ran, .policies = &.{"img-src 'self'"} },
        // The header allows scripts 1 and 2, the page itself 2 and 3.
        .{ .target = "/both", .bytes = comptime policyMeta("script-src 'nonce-2' 'nonce-3'") ++ style ++ numbered, .policies = &.{"script-src 'nonce-1' 'nonce-2'"} },
    }, "/");
    defer fixture.close();
    for ([_][2][]const u8{ .{ "/list", "no" }, .{ "/twice", "no" }, .{ "/meta", "no" }, .{ "/both", "2" } }) |case| {
        errdefer std.debug.print("href: {s}\n", .{case[0]});
        const doc = fixture.session.engine.dom();
        try doc.setAttribute(doc.getElementById("a").?, "href", case[0]);
        try fixture.click("a");
        try testing.expectEqual(null, fixture.session.navigation_error);
        try fixture.expectPath(case[0]);
        try fixture.expectText("o", case[1]);
    }
}

fn policyMeta(comptime policy: []const u8) []const u8 {
    return "<meta http-equiv=\"Content-Security-Policy\" content=\"" ++ policy ++ "\">";
}

fn numberedScripts(comptime count: usize) []const u8 {
    var text: []const u8 = "";
    for (1..count + 1) |number| {
        const digit = [_]u8{'0' + number};
        text = text ++ "<script nonce=\"" ++ digit ++ "\">document.getElementById('o').textContent += '" ++ digit ++ "';</script>";
    }
    return text;
}

test "the last navigation that a listener asks for is the one that happens" {
    var fixture: Fixture = try .serve(&.{
        .{ .target = "/", .bytes = comptime button("document.getElementById('f').submit(); location.href = '/last';") ++ "<form id=\"f\" method=\"post\" action=\"/post\"></form>" },
        .{ .target = "/last", .bytes = "last" },
        .{ .target = "/post", .bytes = "posted" },
    }, "/");
    defer fixture.close();
    try fixture.click("b");
    try fixture.expectPath("/last");
    try expectRequests(&fixture, &.{ "/", "/last" });
}

test "a new page that cannot be shown is not opened" {
    const items = try repeated("<li>x</li>", 5000);
    defer testing.allocator.free(items);
    var fixture: Fixture = try .serve(&.{
        .{ .target = "/", .bytes = style ++ "<input id=\"q\"><a id=\"a\" href=\"/list\">go</a>" },
        .{ .target = "/list", .bytes = items },
        .{ .target = "/built", .bytes = "<p id=\"o\"></p><script>localStorage.setItem('ran', '1'); document.getElementById('o').innerHTML = '<b>x</b>'.repeat(5000);</script>" },
        .{ .target = "/long", .bytes = "<p id=\"o\"></p><script>document.getElementById('o').textContent = '&'.repeat(1000000);</script>" },
    }, "/");
    defer fixture.close();
    const session = &fixture.session;
    const doc = session.engine.dom();
    try fixture.click("q");
    try fixture.tap('A', "a", .{});
    const document = session.engine.documentId();
    for ([_]struct { []const u8, anyerror }{
        .{ "/list", error.TooManyChildren },
        .{ "/built", error.TooManyChildren },
        .{ "/long", error.SerializeLimitExceeded },
    }) |case| {
        errdefer std.debug.print("href: {s}\n", .{case[0]});
        try doc.setAttribute(doc.getElementById("a").?, "href", case[0]);
        try fixture.click("a");
        testing.allocator.free(try fixture.render());
        try testing.expectEqual(document, session.engine.documentId());
        try testing.expectEqual(case[1], session.navigation_error orelse error.None);
        try testing.expectEqual(null, session.page_error);
        try fixture.expectPath("/");
        try testing.expectEqualStrings("a", doc.get(doc.getElementById("q").?).?.form_state.value.?);
    }
    // Nothing that its scripts did is kept.
    try testing.expectEqual(null, try session.engine.getStorageItem(.local, "ran"));
}

test "a page that becomes impossible to show is reported, and the person can leave it" {
    const cases = [_]struct { []const u8, anyerror }{
        .{ comptime button("o.innerHTML = '<b>x</b>'.repeat(20000);"), error.TooManyChildren },
        .{ comptime button("o.textContent = '&'.repeat(1000000);"), error.SerializeLimitExceeded },
    };
    for (cases) |case| {
        errdefer std.debug.print("page: {s}\n", .{case[0]});
        var fixture: Fixture = try .serve(&.{ .{ .target = "/", .bytes = link("/big") }, .{ .target = "/big", .bytes = case[0] } }, "/");
        defer fixture.close();
        const session = &fixture.session;
        try fixture.click("a");
        const press = try fixture.press("b");
        try fixture.now(.{ .pointer_down = press });
        try fixture.now(.{ .pointer_up = press });
        const pixels = try fixture.render();
        defer testing.allocator.free(pixels);
        try testing.expectEqual(case[1], session.page_error orelse error.None);
        for (pixels) |pixel| try testing.expectEqual([4]u8{ 255, 255, 255, 255 }, pixel);

        // Nobody can see what this would reach.
        const seen = try session.stamp();
        try fixture.expect("page_not_displayable", seen, .{ .pointer_down = press });
        try fixture.expect("not_pressed", seen, .{ .pointer_up = press });
        try fixture.expect("page_not_displayable", seen, .{ .move = .{ .at = press.at } });
        try fixture.expect("page_not_displayable", seen, .{ .key_down = .{ .vk = ' ' } });
        try fixture.expect("not_pressed", seen, .{ .key_up = .{ .vk = ' ' } });
        try testing.expectEqualStrings("page_not_displayable", (try session.agent("{\"method\":\"observe\"}", true)).refusal.?);
        try session.tick(10);
        try session.resize(500, 300);
        try testing.expectEqual(case[1], session.page_error orelse error.None);

        try fixture.now(.{ .key_down = back });
        try fixture.expectPath("/");
        try testing.expectEqual(null, session.page_error);
        try fixture.now(.{ .key_up = back });
        testing.allocator.free(try fixture.render());
        try fixture.click("a");
        try testing.expectEqual(null, session.navigation_error);
    }
}

test "a page that can be shown again works again" {
    var fixture: Fixture = try .serve(&.{.{ .target = "/", .bytes = button("o.innerHTML = '<b>x</b>'.repeat(5000); setTimeout(function () { o.textContent = 'fine'; }, 50); console.log('click');") }}, "/");
    defer fixture.close();
    try fixture.click("b");
    try testing.expectEqual(error.TooManyChildren, fixture.session.page_error orelse error.None);
    try fixture.session.tick(50);
    try testing.expectEqual(null, fixture.session.page_error);
    try fixture.expectConsole("click\n");
    try fixture.click("b");
    try fixture.expectConsole("click\n");
}

test "a failed navigation from a timer is known" {
    var fixture: Fixture = try .serve(&.{.{ .target = "/", .bytes = "x<script>setTimeout(function () { location.href = '/missing'; }, 10);</script>" }}, "/");
    defer fixture.close();
    try fixture.session.tick(10);
    try testing.expectEqual(error.UnexpectedStatus, fixture.session.navigation_error orelse error.None);
}

test "the time a page takes to load is not the time of its timers" {
    var fixture: Fixture = try .serve(&.{
        .{ .target = "/", .bytes = link("/slow") },
        .{ .target = "/slow", .delay_ms = 400, .bytes = "slow<script>setTimeout(function () { console.log('fired'); }, 300);</script>" },
    }, "/");
    defer fixture.close();
    // What the program measures: loading is part of the time since the last tick.
    const began = std.Io.Timestamp.now(testing.io, .awake);
    try fixture.click("a");
    const elapsed: u64 = @intCast(began.untilNow(testing.io, .awake).toMilliseconds());
    try testing.expect(elapsed >= 400);
    try fixture.session.tick(elapsed);
    try fixture.expectConsole("");
    try fixture.session.tick(299);
    try fixture.session.tick(1);
    try fixture.expectConsole("fired\n");
}

test "a resize is announced and corrects the scroll position" {
    var fixture: Fixture = try .serve(&.{.{ .target = "/", .bytes = "<body style=\"margin:0\"><div id=\"tall\" style=\"height:1000px;width:1000px\">x</div><script>window.addEventListener('resize', function () { console.log('resize'); });</script>" }}, "/");
    defer fixture.close();
    const st = fixture.session.engine.state;
    // The wheel turns towards the user, which goes down the page.
    try fixture.now(.{ .wheel = .{ .at = .{ .x = 5, .y = 5 }, .notches = -2 } });
    try testing.expectApproxEqAbs(200, st.scroll_y, 0.01);
    try fixture.now(.{ .wheel = .{ .at = .{ .x = 5, .y = 5 }, .notches = 1 } });
    try testing.expectApproxEqAbs(100, st.scroll_y, 0.01);
    _ = try fixture.session.engine.scroll(1000, 1000);
    const x = st.scroll_x;
    const y = st.scroll_y;
    try testing.expect(x > 0 and y > 0);
    try fixture.session.resize(480 + 100, 360 + 100);
    try testing.expectApproxEqAbs(x - 100, st.scroll_x, 0.01);
    try testing.expectApproxEqAbs(y - 100, st.scroll_y, 0.01);
    try fixture.expectConsole("resize\n");
}

test "page text that is not UTF-8 leaves the output valid" {
    var fixture: Fixture = try .serve(&.{.{ .target = "/", .bytes = style ++ "<button id=\"b\" type=\"button\">bad \xff\xfe\" byte</button><script>console.log('a' + '\u{e9}'.repeat(1500));</script>" }}, "/");
    defer fixture.close();
    const result = try fixture.session.agent("{\"method\":\"observe\"}", true);
    defer testing.allocator.free(result.page.?);
    try testing.expect(std.unicode.utf8ValidateSlice(result.page.?));
    const Page = struct { controls: []const struct { name: []const u8 } };
    const parsed = try std.json.parseFromSlice(Page, testing.allocator, result.page.?, .{ .ignore_unknown_fields = true });
    defer parsed.deinit();
    try testing.expectEqualStrings("bad \u{fffd}\u{fffd}\" byte", parsed.value.controls[0].name);

    // The engine cuts a long message in the middle of a character.
    const cut = fixture.session.engine.consoleRing().get(0).?.message;
    try testing.expect(!std.unicode.utf8ValidateSlice(cut));
    const message = try session_mod.validUtf8(testing.allocator, cut);
    defer testing.allocator.free(message);
    const line = try std.json.Stringify.valueAlloc(testing.allocator, message, .{});
    defer testing.allocator.free(line);
    try testing.expectStringStartsWith(line, "\"a\u{e9}");
    try testing.expectStringEndsWith(line, "\u{e9}\u{fffd}\"");
}

const real: Fixture.Host = .{ .clock = session_mod.realClock(&testing.io) };

test "a page has the real time, also after a slow page" {
    const page = "<script>console.log(Date.now());</script>";
    const before = realMs();
    var fixture: Fixture = try .serveTo(real, &.{
        .{ .target = "/", .bytes = page ++ comptime link("/slow") },
        .{ .target = "/slow", .delay_ms = 400, .bytes = page ++ "<script>setTimeout(function () { console.log('fired'); }, 300);</script>" },
    }, "/");
    defer fixture.close();
    try expectBetween(before, realMs(), try shownMs(&fixture));

    const clicked = realMs();
    try fixture.click("a");
    const loaded = realMs();
    try expectBetween(clicked + 400, loaded, try shownMs(&fixture));
    // The time it took to load is not the time of its timers.
    try fixture.session.tick(10_000);
    if (realMs() < loaded + 250) try testing.expect(fixture.session.engine.state.timers.activeCount() == 1);
    try std.Io.sleep(testing.io, .fromMilliseconds(310), .awake);
    fixture.session.engine.clearConsole();
    try fixture.session.tick(0);
    try fixture.expectConsole("fired\n");
}

test "the clock of a page follows the clock of the computer" {
    var fixture: Fixture = try .serveTo(real, &.{.{ .target = "/", .bytes = "x" }}, "/");
    defer fixture.close();
    const engine = &fixture.session.engine;
    for ([_]i64{ -3_600_000, 3_600_000 }) |wrong_ms| {
        const before = realMs();
        engine.setEpochMs(before + wrong_ms);
        try fixture.session.tick(0);
        try expectBetween(before, realMs(), engine.epochMs());
    }
    // A little ahead is a rounding difference: it does not go back.
    const ahead = realMs() + 900;
    engine.setEpochMs(ahead);
    try fixture.session.tick(0);
    try testing.expect(engine.epochMs() >= ahead);
}

test "a page that stays does not count the time of a refused page twice" {
    var fixture: Fixture = try .serveTo(real, &.{
        .{ .target = "/", .bytes = link("/broken") },
        .{ .target = "/broken", .delay_ms = 400, .bytes = "<p id=o></p><script>document.getElementById('o').innerHTML = '<b>x</b>'.repeat(5000);</script>" },
    }, "/");
    defer fixture.close();
    try fixture.session.tick(0);
    const before = realMs();
    const began = std.Io.Timestamp.now(testing.io, .awake);
    try fixture.click("a");
    try testing.expectEqual(error.TooManyChildren, fixture.session.navigation_error orelse error.None);
    try fixture.expectPath("/");
    try fixture.session.tick(@intCast(began.untilNow(testing.io, .awake).toMilliseconds()));
    try expectBetween(before + 400, realMs(), fixture.session.engine.epochMs());
}

/// What the page wrote last, which is its time.
fn shownMs(fixture: *Fixture) !i64 {
    const ring = fixture.session.engine.consoleRing();
    try testing.expect(ring.len() > 0);
    return std.fmt.parseInt(i64, ring.get(ring.len() - 1).?.message, 10);
}

fn realMs() i64 {
    return std.Io.Timestamp.now(testing.io, .real).toMilliseconds();
}

fn expectBetween(low: i64, high: i64, actual: i64) !void {
    // The two clocks that are compared do not round alike.
    if (actual < low - 2 or actual > high + 2) {
        std.debug.print("{d} is not in {d}..{d}\n", .{ actual, low, high });
        return error.WrongTime;
    }
}
