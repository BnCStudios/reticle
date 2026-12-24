//! Every Content-Security-Policy of a page has to allow what the page does.

const std = @import("std");
const engine_v2 = @import("engine_v2");

const testing = std.testing;

const page_url = "https://site.example/page";

fn meta(comptime policy: []const u8) []const u8 {
    return "<meta http-equiv=\"Content-Security-Policy\" content=\"" ++ policy ++ "\">";
}

/// Loads a page and returns its engine. Its scripts report through the console.
fn openPage(header: ?[]const u8, html: []const u8) !engine_v2.BrowserEngine {
    var engine = try engine_v2.BrowserEngine.init(testing.allocator, .{ .viewport_width = 200, .viewport_height = 100 });
    errdefer engine.deinit();
    try engine.navigateHtmlWithHeaders(page_url, html, .{ .content_security_policy = header });
    return engine;
}

fn expectLogged(engine: *const engine_v2.BrowserEngine, expected: []const u8) !void {
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(testing.allocator);
    const ring = engine.consoleRing();
    for (0..ring.len()) |i| {
        const entry = ring.get(i).?;
        if (entry.level == .log) try out.appendSlice(testing.allocator, entry.message);
    }
    try testing.expectEqualStrings(expected, out.items);
}

fn expectScripts(header: ?[]const u8, comptime html: []const u8, expected: []const u8) !void {
    var engine = try openPage(header, "<!doctype html><html>" ++ html ++ "</html>");
    defer engine.deinit();
    try expectLogged(&engine, expected);
}

const one_script = "<body><script>console.log('ran')</script></body>";

test "a comma in the header separates policies, and each of them applies" {
    try expectScripts("img-src 'self', script-src 'none'", one_script, "");
    try expectScripts("script-src 'none', img-src 'self'", one_script, "");
    try expectScripts("script-src 'unsafe-inline', script-src 'self'", one_script, "");
    try expectScripts("script-src 'unsafe-inline', img-src 'none',, ", one_script, "ran");
}

test "meta policies add to the header and to each other" {
    try expectScripts("img-src 'self'", "<head>" ++ meta("script-src 'none'") ++ "</head>" ++ one_script, "");
    try expectScripts("script-src 'none'", "<head>" ++ meta("script-src 'unsafe-inline'") ++ "</head>" ++ one_script, "");
    try expectScripts(null, "<head>" ++ meta("img-src 'self'") ++ meta("script-src 'none'") ++ "</head>" ++ one_script, "");
    try expectScripts(null, "<head>" ++ meta("script-src 'unsafe-inline'") ++ meta("img-src 'self'") ++ "</head>" ++ one_script, "ran");
}

test "a meta policy applies from its place on, and only in the head" {
    const page = comptime "<head><script>console.log('a')</script>" ++ meta("script-src 'none'") ++ "<script>console.log('b')</script></head><body><script>console.log('c')</script></body>";
    try expectScripts(null, page, "a");
    try expectScripts("script-src 'none'", page, "");
    try expectScripts(null, "<body>" ++ meta("script-src 'none'") ++ "<script>console.log('ran')</script></body>", "ran");
    // Its content is one policy, in which the comma is part of a source.
    try expectScripts(null, "<head>" ++ meta("img-src 'self', script-src 'none'") ++ "</head>" ++ one_script, "ran");
}

test "a meta policy that script inserts applies at once and stays when it is removed" {
    const insert = "var m = document.createElement('meta'); m.setAttribute('http-equiv', 'Content-Security-Policy'); m.setAttribute('content', 'script-src \\'none\\'; connect-src \\'none\\'');";
    try expectScripts(null, "<head><script>" ++ insert ++ "document.querySelector('head').appendChild(m); console.log('a')</script><script>console.log('b')</script></head><body><script>console.log('c')</script></body>", "a");
    var engine = try openPage(null, "<!doctype html><html><head></head><body><script>" ++ insert ++
        "var h = document.querySelector('head'); h.appendChild(m); h.removeChild(m); fetch('https://api.example/1').catch(function() {});</script></body></html>");
    defer engine.deinit();
    try testing.expectEqual(@as(usize, 1), engine.cspViolations().len);
}

test "script before a meta policy may fetch what script after it may not" {
    var engine = try openPage(null, "<!doctype html><html><head><script>fetch('https://api.example/1').catch(function() {});</script>" ++
        comptime meta("connect-src 'none'") ++ "<script>fetch('https://api.example/2').catch(function() {}); setTimeout(function() { fetch('https://api.example/3').catch(function() {}); }, 1);</script></head><body></body></html>");
    defer engine.deinit();
    _ = try engine.tickTimers(5);
    const violations = engine.cspViolations();
    try testing.expectEqual(@as(usize, 2), violations.len);
    try testing.expectEqualStrings("https://api.example/2", violations[0].blocked_uri);
    try testing.expectEqualStrings("https://api.example/3", violations[1].blocked_uri);
}

test "every policy filters images, also after a reload" {
    var engine = try openPage("img-src https:, img-src 'self'", "<!doctype html><html><head>" ++ comptime meta("img-src https://site.example/a.svg") ++
        "</head><body><img src=\"/a.svg\"><img src=\"/b.svg\"><img src=\"https://other.example/a.svg\"></body></html>");
    defer engine.deinit();
    // b.svg fails the meta policy, and the other site fails both that and the second policy.
    try testing.expectEqual(@as(usize, 3), engine.cspViolations().len);
    try testing.expect(try engine.reload());
    try testing.expectEqual(@as(usize, 3), engine.cspViolations().len);
    try testing.expectEqual(@as(usize, 3), engine.cspPolicies().?.entries.items.len);
}

test "a policy that cannot be kept stops the page instead of being ignored" {
    const long = "script-src 'none'; img-src" ++ @as([40_000]u8, @splat(' '));
    try testing.expectError(error.PolicyTooLarge, openPage(long, "<!doctype html><html>" ++ one_script ++ "</html>"));
    const many = comptime blk: {
        const part = "img-src *,".*;
        const parts: [80][part.len]u8 = @splat(part);
        const flat: [80 * part.len]u8 = @bitCast(parts);
        break :blk flat;
    };
    try testing.expectError(error.TooManyPolicies, openPage(&many, "<!doctype html><html>" ++ one_script ++ "</html>"));
}

test "script-src-elem decides for script elements" {
    try expectScripts("script-src 'none'; script-src-elem 'unsafe-inline'", one_script, "ran");
    try expectScripts("script-src 'unsafe-inline'; script-src-elem 'none'", one_script, "");
}

test "form-action stops a submission to another site" {
    for ([_]struct { ?[]const u8, bool }{
        .{ null, true },
        .{ "default-src 'none'", true },
        .{ "form-action https://other.example", true },
        .{ "form-action 'self'", false },
        .{ "form-action https://other.example, form-action 'none'", false },
    }) |case| {
        var engine = try openPage(case[0], "<!doctype html><html><body><form id=\"f\" action=\"https://other.example/go\"><input name=\"q\" value=\"1\"></form></body></html>");
        defer engine.deinit();
        try testing.expectEqual(case[1], try engine.submitForm("#f"));
        try testing.expectEqual(case[1], engine.state.last_submission != null);
        try testing.expectEqual(@as(usize, @intFromBool(!case[1])), engine.cspViolations().len);
    }
}

test "a hash lets one inline script run and turns 'unsafe-inline' off" {
    const sha256 = "'sha256-qwQmtFAWfhoZmFFtfI5A/ayUGESTJnPhDUYpggSf/dQ='";
    const two = "<body><script>console.log('no')</script><script>console.log('ran')</script></body>";
    try expectScripts("script-src " ++ sha256, two, "ran");
    try expectScripts("script-src 'unsafe-inline' " ++ sha256, two, "ran");
    try expectScripts("script-src 'unsafe-inline'", two, "noran");
    try expectScripts("script-src 'unsafe-inline' 'sha256-AAAA'", two, "");
    try expectScripts("script-src 'unsafe-inline' 'strict-dynamic'", two, "");
    // Each policy decides for itself.
    try expectScripts("script-src " ++ sha256, "<head>" ++ meta("script-src 'unsafe-inline'") ++ "</head>" ++ two, "ran");
    try expectScripts("script-src " ++ sha256, "<head>" ++ meta("script-src 'sha256-AAAA'") ++ "</head>" ++ two, "");
}

const green = "<style>#a{color:rgb(0,128,0)}</style>";
const paragraphs = "<p id=\"a\">a</p><p id=\"b\">b</p><p id=\"c\" style=\"color:rgb(0,0,255)\">c</p>";

/// Checks the colors of `#a` and `#b`, for script and in the laid out page, and the number of violations.
fn expectColors(engine: *engine_v2.BrowserEngine, a: []const u8, b: []const u8, violations: usize) !void {
    for ([_][]const u8{ "a", "b" }, [_][]const u8{ a, b }) |id, expected| {
        errdefer std.debug.print("#{s}\n", .{id});
        var buf: [96]u8 = undefined;
        const color = try engine.evalJs(try std.fmt.bufPrint(&buf, "getComputedStyle(document.getElementById('{s}')).color || 'none'", .{id}));
        try testing.expectEqualStrings(expected, if (color == .string) color.string.bytes else "none");

        const page = try engine.ensureLayout();
        const box = engine_v2.devtools.findLayoutNodeForDom(page, engine.dom().getElementById(id).?).?;
        const painted = page.tree.nodes.items[box].style.color;
        try testing.expectEqual(std.mem.eql(u8, expected, "rgb(0, 128, 0)"), painted.g == 128);
    }
    var styles: usize = 0;
    for (engine.cspViolations()) |v| styles += @intFromBool(v.directive == .style_src_elem);
    try testing.expectEqual(violations, styles);
}

const set = "rgb(0, 128, 0)";
const green_hash = "'sha256-7u5hdGkkWgkxh/foI34fEsQbVR6va5H8YiOgaOGPy5k='";

fn expectStyled(header: ?[]const u8, comptime head: []const u8, a: []const u8, b: []const u8, violations: usize) !void {
    errdefer std.debug.print("policy: {s}\n", .{header orelse head});
    var engine = try openPage(header, "<!doctype html><html><head>" ++ head ++ "</head><body>" ++ paragraphs ++ "</body></html>");
    defer engine.deinit();
    try expectColors(&engine, a, b, violations);
}

test "an inline style needs the permission of every policy before it" {
    // Each of these is what Chrome 158 does.
    try expectStyled(null, green, set, "none", 0);
    try expectStyled("img-src 'self'", green, set, "none", 0);
    try expectStyled("style-src 'self'", green, "none", "none", 1);
    try expectStyled("default-src 'self'", green, "none", "none", 1);
    try expectStyled("style-src-elem 'none'", green, "none", "none", 1);
    try expectStyled("style-src 'unsafe-inline'", green, set, "none", 0);
    try expectStyled("style-src 'none'; style-src-elem 'unsafe-inline'", green, set, "none", 0);
    try expectStyled("style-src-elem 'unsafe-inline', style-src-elem 'none'", green, "none", "none", 1);
    const nonces = "<style nonce=\"n1\">#a{color:rgb(0,128,0)}</style><style nonce=\"x\">#b{color:rgb(0,128,0)}</style>";
    try expectStyled("style-src 'nonce-n1' 'unsafe-inline'", nonces, set, "none", 1);
    try expectStyled("style-src " ++ green_hash, green ++ "<style>#b{color:rgb(0,128,0)}</style>", set, "none", 1);
    try expectStyled(null, green ++ comptime meta("style-src 'none'") ++ "<style>#b{color:rgb(0,128,0)}</style>", set, "none", 1);
}

test "what the policies decided about a style lasts until the style changes" {
    var engine = try openPage(null, "<!doctype html><html><head>" ++ green ++ "</head><body>" ++ paragraphs ++ "</body></html>");
    defer engine.deinit();
    _ = try engine.evalJs(
        \\var head = document.querySelector('head');
        \\function add(tag, text, nonce) { var e = document.createElement(tag); if (nonce) e.setAttribute('nonce', nonce); e.textContent = text; head.appendChild(e); return e; }
        \\var m = document.createElement('meta'); m.setAttribute('http-equiv', 'Content-Security-Policy'); m.setAttribute('content', "style-src 'nonce-n1'"); head.appendChild(m);
    );
    try expectColors(&engine, set, "none", 0);
    _ = try engine.evalJs("var s = add('style', '#b{color:rgb(0,128,0)}')");
    try expectColors(&engine, set, "none", 1);
    // A nonce counts when the style is looked at, which a new text causes.
    _ = try engine.evalJs("s.setAttribute('nonce', 'n1')");
    try expectColors(&engine, set, "none", 1);
    _ = try engine.evalJs("s.textContent = '#b { color: rgb(0,128,0) }'");
    try expectColors(&engine, set, set, 1);
    _ = try engine.evalJs("s.setAttribute('nonce', 'zz')");
    try expectColors(&engine, set, set, 1);
    _ = try engine.evalJs("document.querySelector('style').textContent = '#a { color: rgb(0,128,0) }'");
    try expectColors(&engine, "none", set, 2);
}

/// Loads a page whose script can use `add(tag, text, nonce)`, `policy(text)` and `green`.
fn openStylePage(header: ?[]const u8) !engine_v2.BrowserEngine {
    var engine = try openPage(header, "<!doctype html><html><head></head><body>" ++ paragraphs ++ "</body></html>");
    errdefer engine.deinit();
    _ = try engine.evalJs(
        \\var head = document.querySelector('head'), green = '#a{color:rgb(0,128,0)}';
        \\function add(tag, text, nonce) { var e = document.createElement(tag); if (nonce) e.setAttribute('nonce', nonce); if (text) e.textContent = text; head.appendChild(e); return e; }
        \\function policy(text) { var m = document.createElement('meta'); m.setAttribute('http-equiv', 'Content-Security-Policy'); m.setAttribute('content', text); head.appendChild(m); }
    );
    return engine;
}

/// Runs one script and checks the color of `#a` and the number of violations.
fn expectStyleScript(header: ?[]const u8, script: []const u8, a: []const u8, violations: usize) !void {
    errdefer std.debug.print("script: {s}\n", .{script});
    var engine = try openStylePage(header);
    defer engine.deinit();
    _ = try engine.evalJs(script);
    try expectColors(&engine, a, "none", violations);
}

test "a style that is inserted again is decided again" {
    // Each of these is what Chrome 158 does.
    const none = "policy(\"style-src 'none'\");";
    try expectStyleScript(null, "var s = add('style', green); head.removeChild(s);" ++ none ++ "head.appendChild(s);", "none", 1);
    try expectStyleScript(null, "var s = add('style', green);" ++ none ++ "head.appendChild(s);", "none", 1);
    try expectStyleScript(null, "var d = document.createElement('div'); var s = add('style', green); d.appendChild(s); document.body.appendChild(d);" ++ none ++ "document.body.appendChild(d);", "none", 1);
    try expectStyleScript(null, "add('style', green); var b = add('b');" ++ none ++ "head.appendChild(b);", set, 0);
    try expectStyleScript(null, "var s = add('style', green);" ++ none ++ "s.setAttribute('type', 'text/css');", "none", 1);
    try expectStyleScript(null, "var s = add('style', green);" ++ none ++ "s.appendChild(document.createElement('b'));", "none", 1);
    try expectStyleScript(null, "var s = add('style', green);" ++ none ++ "s.setAttribute('media', 'all'); s.textContent = green;", set, 0);
    // The styles of one call come before its policies.
    try expectStyleScript(null, "head.innerHTML = '<meta http-equiv=\"Content-Security-Policy\" content=\"style-src &#39;none&#39;\"><style>' + green + '</style>';", set, 0);
    // Only the text directly in the element counts.
    try expectStyleScript(null, "var b = document.createElement('b'); b.textContent = green; add('style').appendChild(b);", "none", 0);
}

test "a style is decided when it is inserted" {
    // Each of these is what Chrome 158 does, except that it also counts a style without text.
    const nonce = "style-src 'nonce-n1'";
    const later = "s.setAttribute('nonce', 'n1');";
    try expectStyleScript(nonce, "var s = add('style', green);" ++ later, "none", 1);
    try expectStyleScript(nonce, "var s = add('style'); s.textContent = green;" ++ later, "none", 1);
    try expectStyleScript(nonce, "var s = add('style');" ++ later ++ "s.textContent = green;", set, 0);
    try expectStyleScript(nonce, "var s = add('style', green);" ++ later ++ "s.textContent = green;", "none", 1);
    try expectStyleScript(nonce, "var s = add('style', green);" ++ later ++ "s.innerHTML = green;", set, 1);
    try expectStyleScript(nonce, "var s = add('style', green);" ++ later ++ "head.removeChild(s); head.appendChild(s);", set, 1);
    try expectStyleScript(nonce, "var s = add('style', green, 'n1'); s.setAttribute('nonce', 'x');", set, 0);
    try expectStyleScript(nonce, "var s = add('style', green); head.removeChild(s);", "none", 1);
    try expectStyleScript(nonce, "var s; document.addEventListener('ping', function () { s = add('style', green); }); document.dispatchEvent(new Event('ping'));" ++ later, "none", 1);
    try expectStyleScript(nonce, "var h = document.createElement('div'); document.body.appendChild(h); h.attachShadow({mode: 'open'}).innerHTML = '<style>' + green + '</style>';", "none", 1);
}
