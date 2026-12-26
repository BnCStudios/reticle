//! Every Content-Security-Policy of a page has to allow what the page does.

const std = @import("std");
const engine_mod = @import("engine");

const testing = std.testing;

const page_url = "https://site.example/page";

fn meta(comptime policy: []const u8) []const u8 {
    return "<meta http-equiv=\"Content-Security-Policy\" content=\"" ++ policy ++ "\">";
}

/// Loads a page and returns its engine. Its scripts report through the console.
fn openPage(header: ?[]const u8, html: []const u8) !engine_mod.BrowserEngine {
    var engine = try engine_mod.BrowserEngine.init(testing.allocator, .{ .viewport_width = 200, .viewport_height = 100 });
    errdefer engine.deinit();
    try engine.navigateHtmlWithHeaders(page_url, html, .{ .content_security_policy = header });
    return engine;
}

fn expectLogged(engine: *const engine_mod.BrowserEngine, expected: []const u8) !void {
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

/// Checks the colors of `#a` and `#b`, black for "none", for script and in the laid out page.
fn expectShown(engine: *engine_mod.BrowserEngine, a: []const u8, b: []const u8) !void {
    for ([_][]const u8{ "a", "b" }, [_][]const u8{ a, b }) |id, expected| {
        errdefer std.debug.print("#{s}\n", .{id});
        var buf: [96]u8 = undefined;
        const color = try engine.evalJs(try std.fmt.bufPrint(&buf, "getComputedStyle(document.getElementById('{s}')).color", .{id}));
        try testing.expectEqualStrings(if (std.mem.eql(u8, expected, "none")) "rgb(0, 0, 0)" else expected, color.string.bytes);

        const page = try engine.ensureLayout();
        const box = engine_mod.devtools.findLayoutNodeForDom(page, engine.dom().getElementById(id).?).?;
        const painted = page.tree.nodes.items[box].style.color;
        try testing.expectEqual(std.mem.eql(u8, expected, "rgb(0, 128, 0)"), painted.g == 128);
    }
}

/// `expectShown`, and the number of violations.
fn expectColors(engine: *engine_mod.BrowserEngine, a: []const u8, b: []const u8, violations: usize) !void {
    try expectShown(engine, a, b);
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

/// Loads a page where `#a` has a green style attribute, runs a script that knows both elements, and
/// checks which one is green.
fn expectAttribute(header: ?[]const u8, script: []const u8, a: bool, b: bool) !void {
    errdefer std.debug.print("policy: {s}\nscript: {s}\n", .{ header orelse "none", script });
    var engine = try openPage(header, "<!doctype html><html><head></head><body><p id=\"a\" style=\"color:rgb(0,128,0)\">a</p><p id=\"b\">b</p></body></html>");
    defer engine.deinit();
    _ = try engine.evalJs("var a = document.getElementById('a'), b = document.getElementById('b'), green = 'color:rgb(0,128,0)';");
    _ = try engine.evalJs(script);
    try expectShown(&engine, if (a) set else "none", if (b) set else "none");
    for ([_][]const u8{ "a", "b" }, [_]bool{ a, b }) |name, is_set| {
        var buf: [64]u8 = undefined;
        const own = try engine.evalJs(try std.fmt.bufPrint(&buf, "document.getElementById('{s}').style.color", .{name}));
        try testing.expectEqualStrings(if (is_set) set else "", own.string.bytes);
    }
}

test "a style attribute needs the permission of the policies, and element.style does not" {
    // Each of these is what Chrome 158 does.
    const mark = "b.setAttribute('style', green)";
    const hash = "'sha256-fUGBZ6Hz0VlS/6aIJM3No6c3Dyvoi0BdcHTCqUdzymw='";
    for ([_]struct { ?[]const u8, bool }{
        .{ null, true },
        .{ "style-src 'unsafe-inline'", true },
        .{ "style-src 'self'", false },
        .{ "default-src 'self' 'unsafe-inline'", true },
        .{ "default-src 'self'", false },
        .{ "style-src-attr 'none'", false },
        .{ "style-src-elem 'none'", true },
        .{ "style-src 'none'; style-src-attr 'unsafe-inline'", true },
        .{ "style-src " ++ hash, false },
        .{ "style-src 'unsafe-hashes' " ++ hash, true },
        .{ "style-src 'unsafe-inline' 'nonce-a'", false },
        .{ "style-src 'unsafe-inline', style-src 'none'", false },
    }) |case| {
        const policy, const allowed = case;
        try expectAttribute(policy, mark, allowed, allowed);
        try expectAttribute(policy, "b.style.color = 'rgb(0,128,0)'", allowed, true);
    }
    const none = "style-src 'none'";
    for ([_]struct { []const u8, bool, bool }{
        .{ "b.style.cssText = green", false, true },
        .{ "b.style = green", false, true },
        .{ "b.style.setProperty('color', 'rgb(0,128,0)')", false, true },
        .{ "b.outerHTML = '<p id=b style=\"' + green + '\">b</p>'", false, false },
        .{ "b.innerHTML = '<i style=\"' + green + '\">b</i>'; b.firstChild.id = 'b'; b.id = ''", false, false },
        .{ "var p = document.createElement('p'); p.setAttribute('style', green); p.id = 'b'; p.textContent = 'b'; b.replaceWith(p)", false, false },
        .{ "var x = document.createAttribute('style'); x.value = green; b.setAttributeNode(x)", false, false },
        .{ "a.getAttributeNode('style').value += ';'", false, false },
        // Script goes on from what applies, and the same text again is no change.
        .{ "a.style.top = '1px'", false, false },
        .{ "b.style = green; a.style.top = '1px'; b.setAttribute('style', b.getAttribute('style'))", false, true },
        .{ "b.style = green; b.setAttribute('style', green)", false, false },
        .{ "b.style = green; b.remove(); document.body.append(b)", false, true },
        .{ "a.style = green; b.replaceWith(b = a.cloneNode(true)); b.id = 'b'", true, true },
    }) |case| try expectAttribute(none, case[0], case[1], case[2]);
    // Here Chrome forgets what it blocked.
    try expectAttribute(none, "b.replaceWith(b = a.cloneNode(true)); b.id = 'b'", false, false);
    // A policy that comes later changes nothing before the attribute does.
    const later = "var m = document.createElement('meta'); m.setAttribute('http-equiv', 'Content-Security-Policy'); m.setAttribute('content', \"style-src 'none'\"); document.head.append(m);";
    try expectAttribute(null, later, true, false);
    try expectAttribute(null, later ++ "a.style.top = '1px'; a.setAttribute('style', a.getAttribute('style'));", true, false);
    try expectAttribute(null, later ++ mark, true, false);
}

test "a blocked style attribute keeps its text and is reported" {
    var engine = try openPage(null, "<!doctype html><html><head></head><body style='top:1px'>" ++ comptime meta("style-src 'none'") ++ "</body></html>");
    defer engine.deinit();
    try testing.expectEqual(0, engine.cspViolations().len);
    var other = try openPage(null, "<!doctype html><html><head>" ++ comptime meta("style-src 'none'") ++ "</head><body style='top:1px'><svg width='4' height='4'><rect width='4' height='4' style='fill:#00f'/></svg></body></html>");
    defer other.deinit();
    try testing.expectEqual(2, other.cspViolations().len);
    try testing.expectEqual(.style_src_attr, other.cspViolations()[0].directive);
    const text = try other.evalJs("document.body.getAttribute('style') + document.body.style.length + document.querySelectorAll('[style*=fill]').length");
    try testing.expectEqualStrings("top:1px01", text.string.bytes);
    // An image of markup has no blue either.
    const page = try other.ensureLayout();
    try testing.expectEqual(1, page.images.items.len);
    try testing.expectEqualSlices(u8, &.{ 0, 0, 0, 255 }, page.images.items[0].pixels[0..4]);
    // Page content cannot name what the engine puts into the page for the renderer.
    try expectAttribute("style-src 'none'", "b.setAttribute('data-zbe-style', green); b.setAttribute('style', green)", false, false);
}

/// Loads a page whose script can use `add(tag, text, nonce)`, `policy(text)` and `green`.
fn openStylePage(header: ?[]const u8) !engine_mod.BrowserEngine {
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

/// Opens an EventSource at `/events` and a WebSocket at `/ws`, then gets a message on both.
fn expectStreams(header: ?[]const u8, url: []const u8, expected: []const u8, violations: usize) !void {
    var engine = try engine_mod.BrowserEngine.init(testing.allocator, .{ .viewport_width = 200, .viewport_height = 100 });
    defer engine.deinit();
    try engine.addEventSourceRoute(.{ .url = "/events", .initial_chunk = "data: one\n\n" });
    try engine.addWebSocketRoute(.{ .url = url });
    try engine.navigateHtmlWithHeaders(page_url, "<!doctype html><html><body></body></html>", .{ .content_security_policy = header });
    var buf: [1024]u8 = undefined;
    _ = try engine.evalJs(try std.fmt.bufPrint(&buf,
        \\var log = ''; function note(name) {{ return function(e) {{ log += name + e.type + (e.data || '') + this.readyState + ' '; }}; }}
        \\var es = new EventSource('/events'); var ws = new WebSocket('{s}'); log += es.readyState + '' + ws.readyState + ' ';
        \\['open', 'message', 'error', 'close'].forEach(function(type) {{ es.addEventListener(type, note('es-')); ws.addEventListener(type, note('ws-')); }});
    , .{url}));
    _ = try engine.pushEventSourceChunk("/events", "data: two\n\n");
    try engine.deliverWebSocketText(url, "two");
    try testing.expectEqualStrings(expected, (try engine.evalJs("log")).string.bytes);
    try testing.expectEqual(violations, engine.cspViolations().len);
}

test "EventSource and WebSocket obey connect-src" {
    const url = "wss://site.example/ws";
    const both = "00 es-open1 es-messageone1 ws-open1 es-messagetwo1 ws-messagetwo1 ";
    // As in Chrome, a blocked socket is closed at once and gets `error` but no `close`.
    const neither = "03 es-error2 ws-error3 ";
    const only_es = "03 es-open1 es-messageone1 ws-error3 es-messagetwo1 ";
    const only_ws = "00 es-error2 ws-open1 ws-messagetwo1 ";
    try expectStreams(null, url, both, 0);
    try expectStreams("connect-src 'none'", url, neither, 2);
    try expectStreams("default-src 'none'", url, neither, 2);
    try expectStreams("connect-src 'self'", url, both, 0);
    try expectStreams("connect-src 'self', connect-src https:", url, only_es, 1);
    try expectStreams("connect-src https://site.example", url, only_es, 1);
    try expectStreams("connect-src wss://site.example", url, only_ws, 1);
    try expectStreams("connect-src 'self'", "wss://other.example/ws", only_es, 1);
}

/// Opens both streams in a script that then throws, and lets the network speak before anything else runs.
fn expectStreamsAfterThrow(header: ?[]const u8, first: enum { event_source, web_socket }, expected: []const u8) !void {
    const url = "wss://site.example/ws";
    var engine = try engine_mod.BrowserEngine.init(testing.allocator, .{ .viewport_width = 200, .viewport_height = 100 });
    defer engine.deinit();
    try engine.addEventSourceRoute(.{ .url = "/events", .initial_chunk = "data: one\n\n" });
    try engine.addWebSocketRoute(.{ .url = url });
    try engine.navigateHtmlWithHeaders(page_url, "<!doctype html><html><body></body></html>", .{ .content_security_policy = header });
    _ = try engine.evalJs("var log = ''; function note(name) { return function(e) { log += name + e.type + (e.data || '') + this.readyState + ' '; }; }");
    const thrown = engine.evalJs(
        \\var es = new EventSource('/events'); var ws = new WebSocket('wss://site.example/ws');
        \\['open', 'message', 'error', 'close'].forEach(function(type) { es.addEventListener(type, note('es-')); ws.addEventListener(type, note('ws-')); });
        \\throw new Error('page');
    );
    try testing.expect(std.meta.isError(thrown));
    if (first == .web_socket) try engine.deliverWebSocketText(url, "two");
    _ = try engine.pushEventSourceChunk("/events", "data: two\n\n");
    if (first == .event_source) try engine.deliverWebSocketText(url, "two");
    try testing.expectEqualStrings(expected, (try engine.evalJs("log")).string.bytes);
}

test "a script that throws does not let a blocked stream open" {
    try expectStreamsAfterThrow("connect-src 'none'", .event_source, "es-error2 ws-error3 ");
    try expectStreamsAfterThrow("connect-src 'none'", .web_socket, "es-error2 ws-error3 ");
    try expectStreamsAfterThrow(null, .event_source, "es-open1 es-messageone1 ws-open1 es-messagetwo1 ws-messagetwo1 ");
    try expectStreamsAfterThrow(null, .web_socket, "es-open1 es-messageone1 ws-open1 ws-messagetwo1 es-messagetwo1 ");
}

test "a blocked or unopened stream takes no data by itself" {
    const streaming = engine_mod.streaming;
    var engine = try openPage("connect-src 'none'", "<!doctype html><html><body></body></html>");
    defer engine.deinit();
    const wire = try streaming.encodeWsFrameAlloc(testing.allocator, .text, true, "two", null, streaming.default_max_ws_frame_bytes);
    defer testing.allocator.free(wire);
    const host = &engine.state.bridge.streaming_host.?;
    for ([_]bool{ true, false }) |blocked| {
        if (!blocked) try engine.setCspHeader(null);
        try testing.expect(std.meta.isError(engine.evalJs(
            \\var log = ''; var es = new EventSource('/events'); var ws = new WebSocket('wss://site.example/ws');
            \\es.onopen = es.onmessage = ws.onopen = ws.onmessage = function(e) { log += e.type; }; throw new Error('page');
        )));
        const streams = host.state;
        const es = for (&streams.es_slots) |*slot| {
            if (slot.in_use and slot.ready_state != 2) break slot;
        } else unreachable;
        // The microtask that opens or fails them has not run.
        if (blocked) try testing.expectEqual(@as(usize, 0), try streaming.pushEventSourceChunk(host, es, "data: two\n\n"));
        for (&streams.ws_slots) |*slot| try streaming.deliverWebSocketWireFrame(host, slot, wire);
        try testing.expectEqualStrings("", (try engine.evalJs("log")).string.bytes);
    }
}

const opening = [_][]const u8{
    "made = new EventSource('/events')",
    "made = new WebSocket('wss://site.example/ws')",
    "made = indexedDB.open('db')",
    "made = indexedDB.deleteDatabase('db')",
    "made = db.transaction('store')",
};

/// A page with an open database, whose policy allows the streams of `opening`.
fn openOpeningPage(allocator: std.mem.Allocator) !engine_mod.BrowserEngine {
    var engine = try engine_mod.BrowserEngine.init(allocator, .{ .viewport_width = 160, .viewport_height = 80 });
    errdefer engine.deinit();
    try engine.navigateHtmlWithHeaders(page_url, "<!doctype html><html><body></body></html>", .{ .content_security_policy = "connect-src 'self'" });
    _ = try engine.evalJs("var made = null; var db; var req = indexedDB.open('base'); req.onupgradeneeded = function() { req.result.createObjectStore('store'); }; req.onsuccess = function() { db = req.result; };");
    return engine;
}

fn expectSlots(engine: *engine_mod.BrowserEngine, streams: usize) !void {
    var found: usize = 0;
    for (engine.state.streaming.es_slots) |slot| found += @intFromBool(slot.in_use);
    for (engine.state.streaming.ws_slots) |slot| found += @intFromBool(slot.in_use);
    try testing.expectEqual(streams, found);
    const storage = &engine.state.bridge.storage_host.?;
    for (storage.pending_opens) |slot| try testing.expect(!slot.in_use);
    for (storage.open_txs) |slot| try testing.expect(!slot.in_use);
    try testing.expectEqual(@as(usize, 0), engine.cspViolations().len);
}

test "a constructor whose microtask cannot be queued keeps no slot" {
    for (opening) |code| {
        errdefer std.debug.print("{s}\n", .{code});
        var engine = try openOpeningPage(testing.allocator);
        defer engine.deinit();
        const limit = &engine.state.js.inner.limits.max_microtasks;
        const before = limit.*;
        limit.* = 0;
        try testing.expectError(error.MicrotaskLimitExceeded, engine.evalJs(code));
        limit.* = before;
        _ = try engine.evalJs("0");
        try expectSlots(&engine, 0);
        _ = try engine.evalJs(code);
        try testing.expect((try engine.evalJs("made !== null")).bool_val);
    }
}

test "a constructor that runs out of memory keeps no slot and reports no violation" {
    for (opening) |code| {
        var fail_at: usize = 0;
        while (true) : (fail_at += 1) {
            errdefer std.debug.print("{s}, allocation {d}\n", .{ code, fail_at });
            var failing = testing.FailingAllocator.init(testing.allocator, .{});
            {
                var engine = try openOpeningPage(failing.allocator());
                defer engine.deinit();
                failing.fail_index = failing.alloc_index + fail_at;
                const result = engine.evalJs(code);
                failing.fail_index = std.math.maxInt(usize);
                if (result) |_| {} else |err| try testing.expectEqual(error.OutOfMemory, err);
                const made: usize = @intFromBool((try engine.evalJs("made !== null")).bool_val);
                try expectSlots(&engine, if (std.mem.indexOf(u8, code, "new") != null) made else 0);
            }
            try testing.expectEqual(failing.allocated_bytes, failing.freed_bytes);
            if (!failing.has_induced_failure) break;
        }
        try testing.expect(fail_at > 5);
    }
}

const code_from_strings = "<script>" ++
    "function t(f) { try { return f(); } catch (e) { return e.name; } }" ++
    "console.log([t(() => eval('1 + 1')), t(() => (0, eval)('3')), t(() => Function('return 4')()), t(() => new (async () => {}).constructor('') && 5), eval(6)].join())" ++
    "</script>";

test "the policies decide about eval and functions made from text" {
    const page = "<body>" ++ code_from_strings ++ "</body>";
    try expectScripts(null, page, "2,3,4,5,6");
    try expectScripts("img-src 'none'", page, "2,3,4,5,6");
    try expectScripts("script-src 'unsafe-inline' 'unsafe-eval'", page, "2,3,4,5,6");
    try expectScripts("default-src 'unsafe-inline' 'unsafe-eval'", page, "2,3,4,5,6");
    const refused = "EvalError,EvalError,EvalError,EvalError,6";
    try expectScripts("script-src 'unsafe-inline'", page, refused);
    try expectScripts("default-src 'unsafe-inline'", page, refused);
    try expectScripts("script-src 'unsafe-inline' 'unsafe-eval', script-src 'unsafe-inline'", page, refused);
    try expectScripts("default-src 'unsafe-eval' 'unsafe-inline'; script-src 'unsafe-inline'", page, refused);
    // A policy in the document applies from its place on.
    try expectScripts(null, "<head>" ++ code_from_strings ++ meta("script-src 'unsafe-inline'") ++ code_from_strings ++ "</head>", "2,3,4,5,6" ++ refused);
}

test "refused code from strings is a violation" {
    var engine = try openPage("script-src 'unsafe-inline'", "<body><script>try { eval('console.log(1)') } catch (e) { console.log(e.name) }</script></body>");
    defer engine.deinit();
    try expectLogged(&engine, "EvalError");
    try testing.expectEqual(1, engine.cspViolations().len);
    try testing.expectEqualStrings("eval", engine.cspViolations()[0].blocked_uri);
    try testing.expectEqual(.script_src, engine.cspViolations()[0].directive);
}

test "the policies decide about event handlers in attributes" {
    const page = "<body><p id=p onclick=\"console.log('ran')\"></p><script>const p = document.getElementById('p'), click = () => p.dispatchEvent(new Event('click')); click(); p.setAttribute('onclick', \"console.log('set')\"); click(); p.onclick = () => console.log('fn'); click()</script></body>";
    const sha256 = "'sha256-qwQmtFAWfhoZmFFtfI5A/ayUGESTJnPhDUYpggSf/dQ='";
    try expectScripts(null, page, "ransetfn");
    try expectScripts("script-src 'unsafe-inline'", page, "ransetfn");
    try expectScripts("script-src 'unsafe-inline'; script-src-attr 'none'", page, "fn");
    try expectScripts("script-src 'unsafe-inline', script-src-attr 'none'", page, "fn");
    try expectScripts("script-src 'none'; script-src-elem 'unsafe-inline'", page, "fn");
    // The text that is refused does not replace the text that was allowed.
    try expectScripts("script-src-elem 'unsafe-inline'; script-src-attr 'unsafe-hashes' " ++ sha256, page, "ranranfn");
    try expectScripts("script-src-elem 'unsafe-inline'; script-src-attr " ++ sha256, page, "fn");
    const body = "<body onload=\"console.log('ran')\"></body>";
    try expectScripts(null, body, "ran");
    try expectScripts("script-src-attr 'none'", body, "");
    // A policy in the document applies to what comes after it.
    try expectScripts(null, "<head>" ++ meta("script-src-attr 'none'") ++ "</head>" ++ page, "fn");
}

test "a refused event handler is a violation" {
    var engine = try openPage("script-src-attr 'none'", "<body><p id=p onclick=\"console.log('ran')\"></p><script>for (let i = 0; i < 2; i++) document.getElementById('p').dispatchEvent(new Event('click'))</script></body>");
    defer engine.deinit();
    try expectLogged(&engine, "");
    try testing.expectEqual(1, engine.cspViolations().len);
    try testing.expectEqualStrings("inline", engine.cspViolations()[0].blocked_uri);
    try testing.expectEqual(.script_src_attr, engine.cspViolations()[0].directive);
}
