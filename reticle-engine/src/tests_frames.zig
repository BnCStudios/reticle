//! Frames: their windows and documents, what script may see of them, and when they load.

const std = @import("std");
const engine_mod = @import("engine");

const BrowserEngine = engine_mod.BrowserEngine;
const loads = engine_mod.loads;
const testing = std.testing;

const page_url = "https://site.example/dir/page.html";

const File = struct { url: []const u8, body: []const u8, headers: []const engine_mod.FetchHeader = &.{} };

const script_type = [_]engine_mod.FetchHeader{.{ .name = "content-type", .value = "text/javascript" }};

const running = "<script>onmessage = e => { if (typeof e.data !== 'string') return; let got; try { got = eval(e.data) } catch (error) { got = error.name + (error instanceof DOMException ? ' DOM' : '') } if (got !== 'later') e.source.postMessage({ got: String(got) }, '*') }</script>";

const files = [_]File{
    // It runs what it is sent.
    .{ .url = "https://other.example/run.html", .body = running },
    .{ .url = "https://third.example/run.html", .body = running },
    .{ .url = "https://sub.site.example/run.html", .body = running },
    .{ .url = "https://site.example/dir/run.html", .body = running },
    .{ .url = "https://other.example/around.html", .body = "<body><iframe src=https://site.example/dir/run.html></iframe>" ++ running },
    .{ .url = "https://site.example/dir/ancestor.html", .body = "<title>shown</title>", .headers = &.{ .{ .name = "content-security-policy", .value = "frame-ancestors https://site.example" }, .{ .name = "x-frame-options", .value = "DENY" } } },
    .{ .url = "https://site.example/dir/both.html", .body = "<title>shown</title>", .headers = &.{ .{ .name = "X-Frame-Options", .value = "SAMEORIGIN" }, .{ .name = "x-frame-options", .value = "ALLOWALL" } } },
    .{ .url = "https://site.example/dir/same.html", .body = "<title>shown</title>", .headers = &.{.{ .name = "X-Frame-Options", .value = " SameOrigin , sameorigin" }} },
    .{ .url = "https://site.example/dir/unknown.html", .body = "<title>shown</title>", .headers = &.{.{ .name = "X-Frame-Options", .value = "allow-from x" }} },
    .{ .url = "https://site.example/dir/tell-self.html", .body = "<script>parent.postMessage('self', '*')</script>", .headers = &.{.{ .name = "content-security-policy", .value = "frame-ancestors 'self'" }} },
    .{ .url = "https://site.example/dir/tell-same.html", .body = "<script>parent.postMessage('same', '*')</script>", .headers = &.{.{ .name = "x-frame-options", .value = "SAMEORIGIN" }} },
    .{ .url = "https://site.example/dir/tell-box.html", .body = "<script>parent.postMessage('box ' + origin, '*')</script>", .headers = &.{.{ .name = "content-security-policy", .value = "sandbox allow-scripts; frame-ancestors 'self'" }} },
    .{ .url = "https://site.example/dir/tell-any.html", .body = "<script>parent.postMessage('any', '*')</script>" },
    .{ .url = "https://site.example/dir/sandbox.html", .body = running, .headers = &.{.{ .name = "content-security-policy", .value = "script-src 'self' 'unsafe-inline' 'unsafe-eval'; sandbox allow-scripts" }} },
    .{ .url = "https://site.example/dir/no-images.html", .body = running, .headers = &.{.{ .name = "content-security-policy", .value = "img-src 'none'" }} },
    .{ .url = "https://site.example/dir/a.html", .body = "<!doctype html><title>A</title><body class=a><p id=p>text</p><script>var name1 = 'a', made = [1]; function read() { return [name1, document.title, location.pathname].join() } class Local {}</script>" },
    .{ .url = "https://site.example/dir/b.html", .body = "<title>B</title><script>var name1 = 'b'; function read() { return name1 }</script>" },
    .{ .url = "https://site.example/other/c.html", .body = "<script>var name1 = 'c'</script>" },
    .{ .url = "https://site.example/dir/nested.html", .body = "<iframe src=a.html></iframe><script>addEventListener('load', () => parent.note('nested ' + frames[0].name1))</script>" },
    .{ .url = "https://site.example/dir/self.html", .body = "<script>top.count = (top.count || 0) + 1</script><iframe src=self.html></iframe>" },
    .{ .url = "https://site.example/m.js", .body = "globalThis.ran = import.meta.url; export const at = location.pathname", .headers = &script_type },
    .{ .url = "https://site.example/dir/m.js", .body = "globalThis.ran = import.meta.url; export const at = location.pathname", .headers = &script_type },
    .{ .url = "https://site.example/dir/deep/m.js", .body = "globalThis.ran = import.meta.url; export const at = location.pathname", .headers = &script_type },
    .{ .url = "https://site.example/dir/deep/d.html", .body = "<body><script>one = 1</script><script>two = 2</script>" },
    .{ .url = "https://site.example/s.js", .body = "zero = 0" },
    .{ .url = "https://site.example/dir/deep/e.html", .body = "<body><script src=/s.js></script>" },
    .{ .url = "https://site.example/dir/notes.txt", .body = "a < b & c", .headers = &.{.{ .name = "Content-Type", .value = "text/plain" }} },
    .{ .url = "https://site.example/dir/denied.html", .body = "<script>top.ran = 'denied'</script>", .headers = &.{.{ .name = "X-Frame-Options", .value = "DENY" }} },
    .{ .url = "https://site.example/dir/ancestors.html", .body = "<script>top.ran = 'ancestors'</script>", .headers = &.{.{ .name = "content-security-policy", .value = "default-src *; Frame-Ancestors 'none'" }} },
    .{ .url = "https://site.example/dir/policy.html", .body = "<script>top.ran = 'policy'</script><p>", .headers = &.{.{ .name = "content-security-policy", .value = "script-src 'none'" }} },
    .{ .url = "https://site.example/dir/t.html", .body = "<body><script src=t.js></script><script>var inline = () => { throw 'inline' }</script>" },
    .{ .url = "https://site.example/dir/t.js", .body = "var fail = () => { throw 'file' }, make = w => w.eval(\"() => { throw 'made' }\"), leave = () => { const f = frameElement; f.remove(); throw 'left' }", .headers = &script_type },
    .{ .url = "https://site.example/dir/muted.html", .body = "<script src=https://other.example/x.js></script>" },
    .{ .url = "https://other.example/x.js", .body = "var secret = () => { throw 'secret' }, refuse = () => { Promise.reject('secret') }, later = async () => { throw 'secret' }", .headers = &script_type },
    .{ .url = "https://site.example/dir/x.xhtml", .body = "<?xml version='1.0'?><!DOCTYPE html [<!ENTITY e 'by entity'>]><html xmlns='http://www.w3.org/1999/xhtml'><head><title>X</title><script>var name1 = 'x', made = document.createElement('DIV').localName;</script><style/></head><body><p id='p'>&e;<b/></p><script><![CDATA[parent.note(document.contentType, 1 < 2 && made)]]></script></body></html>", .headers = xhtml },
    .{ .url = "https://site.example/dir/broken.xhtml", .body = "<html xmlns='http://www.w3.org/1999/xhtml'><body><p id='p'>before</p><b></body></html>", .headers = xhtml },
    .{ .url = "https://site.example/dir/deep.xhtml", .body = "<!DOCTYPE a [<!ENTITY a '01234567890123456789'><!ENTITY b '&a;&a;&a;&a;&a;&a;&a;&a;&a;&a;'><!ENTITY c '&b;&b;&b;&b;&b;&b;&b;&b;&b;&b;'><!ENTITY d '&c;&c;&c;&c;&c;&c;&c;&c;&c;&c;'><!ENTITY e '&d;&d;&d;&d;&d;&d;&d;&d;&d;&d;'><!ENTITY f '&e;&e;&e;&e;&e;&e;&e;&e;&e;&e;'>]><a>&f;</a>", .headers = &.{.{ .name = "Content-Type", .value = "application/xml" }} },
    .{ .url = "https://site.example/dir/policy.xhtml", .body = "<html xmlns='http://www.w3.org/1999/xhtml'><head><meta http-equiv='content-security-policy' content=\"script-src 'none'\"/><script>top.ran = 'policy'</script></head><body/></html>", .headers = xhtml },
    .{ .url = "https://other.example/page.html", .body = "<title>secret</title><script>try { top.ran = 'other' } catch (e) {}</script>" },
};

const xhtml: []const engine_mod.FetchHeader = &.{.{ .name = "Content-Type", .value = "application/xhtml+xml; charset=utf-8" }};

test "top navigation remembers the sandboxed frame that asked" {
    const Frame = struct {
        fn load(_: ?*anyopaque, request: loads.Request) anyerror!loads.Reply {
            return .{ .answer = .{ .url = request.url, .body = "<script>top.location='https://bank.example/transfer'</script>" } };
        }
    };
    var engine = try BrowserEngine.init(testing.allocator, .{ .loader = .{ .ctx = null, .load = Frame.load } });
    defer engine.deinit();
    try engine.navigateHtml("https://bank.example/", "<iframe sandbox='allow-scripts allow-top-navigation' src='https://evil.example/ad'></iframe>");
    _ = try engine.tickTimers(0);
    var nav = engine.takeUnloadedNavigation() orelse return error.NoNavigation;
    defer nav.deinit(testing.allocator);
    try testing.expectEqualStrings("https://bank.example/transfer", nav.url);
    const source = nav.initiator orelse return error.MissingInitiator;
    try testing.expectEqualStrings("https://evil.example/ad", source.url);
    try testing.expect(source.is_opaque and source.is_cross_site);
}

/// The files of a site, and what was asked for.
pub const Site = struct {
    asked: std.ArrayList(u8) = .empty,
    /// Who asked for what.
    askers: std.ArrayList(u8) = .empty,
    /// Where a request for `moved.html` ends.
    target: []const u8 = "https://other.example/page.html",

    fn load(ctx: ?*anyopaque, request: loads.Request) anyerror!loads.Reply {
        const self: *Site = @ptrCast(@alignCast(ctx.?));
        try self.askers.print(testing.allocator, "{s}{s}{s} {s}\n", .{ request.from.url, if (request.from.is_opaque) " opaque" else "", if (request.from.is_cross_site) " foreign" else "", request.url });
        try self.asked.print(testing.allocator, "{t} {s}\n", .{ request.kind, request.url });
        var url = request.url;
        if (std.mem.endsWith(u8, url, "moved.html")) {
            if (!try request.redirects.allows(self.target)) return .failed;
            url = self.target;
        }
        for (files) |file| if (std.mem.eql(u8, file.url, url)) return .{ .answer = .{ .url = url, .body = file.body, .headers = file.headers } };
        return .failed;
    }

    pub fn open(self: *Site, html: []const u8, headers: engine_mod.ResponseHeaders, stress: bool) !BrowserEngine {
        var limits: engine_mod.EngineLimits = .{};
        limits.js.heap.stress = stress;
        var engine = try BrowserEngine.init(testing.allocator, .{ .limits = limits, .loader = .{ .ctx = self, .load = load } });
        errdefer engine.deinit();
        try engine.navigateHtmlWithHeaders(page_url, html, headers);
        for (0..4) |_| _ = try engine.tickTimers(50);
        return engine;
    }

    pub fn deinit(self: *Site) void {
        self.asked.deinit(testing.allocator);
        self.askers.deinit(testing.allocator);
    }
};

pub const helpers =
    \\<script>
    \\  var seen = [], note = (...what) => void seen.push(...what), out = () => seen.map(String).join();
    \\  onerror = m => note(m);
    \\  var thrown = f => { try { return f() } catch (e) { return e.name + (e instanceof DOMException ? ' DOM' : '') } };
    \\  var add = (attributes, then, parent = document.body) => { const f = document.createElement('iframe'), { sandbox, ...rest } = attributes; if (sandbox !== undefined) f.setAttribute('sandbox', sandbox); Object.assign(f, rest); if (then) f.onload = () => { f.onload = null; then(f) }; parent.append(f); return f };
    \\  // Runs `code` in the window of a frame, whatever its origin is.
    \\  var ask = (w, code) => new Promise(done => { addEventListener('message', function hear(e) { if (e.source !== w) return; removeEventListener('message', hear); done(e.data.got) }); w.postMessage(code, '*') });
    \\</script>
    \\<body>
;

/// Each script runs in a page of its own. What it notes has to be `expected` in the end.
pub fn expectAll(cases: []const struct { []const u8, []const u8 }) !void {
    var failed = false;
    for ([_]bool{ false, true }) |stress| for (cases) |case| {
        const script, const expected = case;
        const html = try std.mem.concat(testing.allocator, u8, &.{ "<!doctype html>", helpers, "<script>", script, "</script>" });
        defer testing.allocator.free(html);
        var site: Site = .{};
        defer site.deinit();
        var engine = try site.open(html, .{}, stress);
        defer engine.deinit();
        const result = try engine.evalJs("out()");
        if (std.mem.eql(u8, result.string.bytes, expected)) continue;
        std.debug.print("{s}{s}\n  expected {s}\n  got      {s}\n", .{ if (stress) "(collecting) " else "", script, expected, result.string.bytes });
        const console = engine.consoleRing();
        for (0..console.len()) |i| std.debug.print("  console  {s}\n", .{console.get(i).?.message});
        failed = true;
    };
    try testing.expect(!failed);
}

test "a frame has an empty document of its own as soon as it is inserted" {
    try expectAll(&.{
        .{ "const f = add({}); note(f.contentDocument.URL, f.contentDocument.body.localName, f.contentDocument.readyState, f.contentDocument === document, f.contentDocument === f.contentDocument)", "about:blank,body,complete,false,true" },
        .{ "const f = document.createElement('iframe'); note(f.contentDocument, f.contentWindow); document.body.append(f); note(f.contentWindow === frames[0]); f.remove(); note(f.contentDocument, f.contentWindow, frames.length)", "null,null,true,null,null,0" },
        .{ "const w = add({}).contentWindow; note(w.Array === Array, w.Node === Node, w.document.body instanceof w.HTMLElement, w.document.body instanceof HTMLElement, w.eval('[]') instanceof w.Array)", "false,false,true,false,true" },
        .{ "const w = add({}).contentWindow; note(w.window === w, w.self === w, w.document.defaultView === w, w.parent === window, w.top === window, w.frameElement === document.querySelector('iframe'), w.globalThis === w)", "true,true,true,true,true,true,true" },
        .{ "const w = add({}).contentWindow; note(w === window, Object.getPrototypeOf(w) === w.Window.prototype, String(w), w.eval('this') === w, w.eval('this === window'))", "false,true,[object Window],true,true" },
        .{ "const a = add({}), b = add({}); note(length, frames.length, window[0] === a.contentWindow, window[1] === b.contentWindow, window[2]); a.remove(); note(length, window[0] === b.contentWindow, window[1], 1 in window)", "2,2,true,true,undefined,1,true,undefined,false" },
        .{ "note(parent === window, top === window, frameElement, length); const d = Object.getOwnPropertyDescriptor(window, 'top'); note(d.configurable, d.set); parent = 5; length = 'x'; note(parent, length)", "true,true,null,0,false,undefined,5,x" },
        .{ "const w = add({}).contentWindow; w.eval('var here = 1; let there = 2'); note(w.here, w.there, typeof here); w.document.body.innerHTML = '<iframe></iframe>'; note(w.length, w[0].parent === w, w[0].top === window, w[0].frameElement === w.document.body.firstChild)", "1,undefined,undefined,1,true,true,true" },
        .{ "const t = document.createElement('template'); t.innerHTML = '<iframe></iframe>'; note(t.content.firstChild.contentWindow, length); const d = new DOMParser().parseFromString('<iframe>', 'text/html'); note(d.querySelector('iframe').contentDocument)", "null,0,null" },
    });
}

test "a script sees the windows of the frames before it" {
    try expectAll(&.{
        .{ "const make = () => [document.createElement('iframe'), document.createElement('script')]; const div = document.createElement('div'); globalThis.f = null; for (const swap of [0, 1]) { const [frame, script] = make(); f = frame; script.textContent = 'note(!!f.contentWindow)'; div.append(...(swap ? [script, frame] : [frame, script])); document.body.append(div); note(!!f.contentWindow); div.remove(); div.textContent = '' }", "true,true,false,true" },
        .{ "const s = document.createElement('script'), f = document.createElement('iframe'); s.textContent = 'document.querySelector(\"iframe\").remove()'; document.body.append(s, f); note(f.contentWindow, length)", "null,0" },
    });
}

test "a frame loads the document at its address, and tells when it has" {
    try expectAll(&.{
        .{ "const f = add({ src: 'a.html' }, () => note(f.contentWindow.read(), f.contentDocument.body.className, f.contentDocument.readyState)); note(f.contentDocument.URL)", "about:blank,a,A,/dir/a.html,a,complete" },
        .{ "const f = add({ src: 'a.html' }); const w = f.contentWindow, d = f.contentDocument; f.onload = () => note(f.contentWindow === w, f.contentDocument === d, w.name1, w.document === f.contentDocument, d.defaultView)", "true,false,a,true,null" },
        .{ "add({ src: 'a.html' }, f => { const w = f.contentWindow, old = w.read; f.onload = () => note(f.contentWindow === w, w.name1, w.read(), old(), old === w.read); f.src = 'b.html' })", "true,b,b,a,A,/dir/a.html,false" },
        .{ "add({ srcdoc: '<p>one</p><script>parent.note(document.URL, document.baseURI, location.href, origin)<\\/script>' }, f => note(f.contentDocument.body.firstChild.textContent, f.contentDocument.compatMode))", "about:srcdoc,https://site.example/dir/page.html,about:srcdoc,https://site.example,one,CSS1Compat" },
        .{ "add({ srcdoc: '<p>x<table>' }, f => note(f.contentDocument.body.innerHTML))", "<p>x</p><table></table>" },
        .{ "add({ srcdoc: '<script>document.write(\"<p>x<table>\")<\\/script>' }, f => note(f.contentDocument.compatMode, f.contentDocument.body.innerHTML))", "CSS1Compat,<p>x</p><table></table>" },
        .{ "add({ src: 'b.html', srcdoc: 'x' }, f => { note(f.contentDocument.body.textContent); f.onload = () => note(f.contentWindow.name1); f.src = 'a.html'; setTimeout(() => { note('still', f.contentDocument.body.textContent); f.removeAttribute('srcdoc') }, 5) })", "x,still,x,a" },
        .{ "const f = add({}); f.onload = () => note('late', f.contentDocument.URL); f.src = 'a.html'; f.src = 'b.html'", "late,https://site.example/dir/b.html" },
        .{ "add({ src: 'notes.txt' }, f => note(f.contentDocument.body.textContent, f.contentDocument.body.firstChild.localName))", "a < b & c,pre" },
        .{ "add({ src: 'a.html#p' }, f => note(f.contentWindow.location.hash, f.contentDocument.URL))", "#p,https://site.example/dir/a.html#p" },
        .{ "add({ src: 'a.html' }, f => { f.onload = () => note(f.contentWindow.location.pathname, f.contentWindow.name1); f.contentWindow.location = 'b.html' })", "/dir/b.html,b" },
        .{ "add({ src: '/other/c.html' }, f => { f.onload = () => note(f.contentWindow.name1, f.contentWindow.location.pathname); f.contentWindow.location.assign('b.html') })", "b,/dir/b.html" },
        .{ "const f = add({}); f.onload = () => note(f.contentWindow.name1); f.contentWindow.location.replace('b.html')", "b" },
        .{ "add({ src: 'a.html' }, f => { f.onload = () => note(f.contentWindow.name1, history.length); f.contentWindow.location.href = 'https://site.example/dir/b.html' })", "b,1" },
        .{ "const f = add({ src: 'a.html' }); note(document.readyState); addEventListener('load', () => note('page', f.contentWindow.name1)); f.onload = () => note('frame')", "loading,frame,page,a" },
        .{ "addEventListener('load', () => note('page')); add({ src: 'nested.html' }, () => note('frame'))", "nested a,frame,page" },
        .{ "add({ src: 'javascript:parent.note(1)' }, f => note(f.contentDocument.URL))", "about:blank" },
        .{ "add({ src: 'gone.html' }, f => note(f.contentDocument, 'told'))", "null,told" },
        .{ "let sync = 0; const f = document.createElement('iframe'); f.onload = () => sync++; document.body.append(f); note(sync); f.src = 'about:blank'; note(sync); setTimeout(() => note(sync), 5)", "1,1,2" },
        .{ "add({ src: 'self.html' }); setTimeout(() => note(count), 20)", "2" },
    });
}

test "a frame reads XML as XML" {
    try expectAll(&.{
        .{
            "add({ src: 'x.xhtml' }, f => { const d = f.contentDocument; note(d.title, d.getElementById('p').firstChild.data, d.body.localName, d.compatMode, f.contentWindow.name1, d.getElementsByTagName('P').length) })",
            "application/xhtml+xml,DIV,X,by entity,body,CSS1Compat,x,0",
        },
        // What is wrong stands in the document, with what was read before.
        .{
            "add({ src: 'broken.xhtml' }, f => { const d = f.contentDocument; note(d.querySelectorAll('parsererror').length, d.getElementById('p').textContent) })",
            "1,before",
        },
        .{
            "add({ src: 'deep.xhtml' }, f => { const d = f.contentDocument; note(d.contentType, d.documentElement.textContent.includes('amplification'), d.documentElement.textContent.length < 2e6) })",
            "application/xml,true,true",
        },
        .{ "add({ src: 'policy.xhtml' }, f => note(typeof ran, f.contentDocument.scripts.length))", "undefined,1" },
        .{
            "add({ src: 'x.xhtml' }, f => { const d = f.contentDocument; note(thrown(() => d.write('<b>')), thrown(() => d.open()), d.getElementById('p').textContent) })",
            "application/xhtml+xml,DIV,InvalidStateError,InvalidStateError,by entity",
        },
        // Nodes go from one kind of document to the other, which keep their own rules.
        .{
            "add({ src: 'x.xhtml' }, f => { const p = document.body.appendChild(f.contentDocument.getElementById('p')); note(p.ownerDocument === document, document.createElement('DIV').localName, f.contentDocument.createElement('DIV').localName, p.outerHTML); f.remove(); note(f.contentDocument) })",
            "application/xhtml+xml,DIV,true,div,DIV,<p id=\"p\">by entity<b></b></p>,null",
        },
    });
}

test "frames in the markup are there for the scripts after them" {
    var site: Site = .{};
    defer site.deinit();
    var engine = try site.open("<!doctype html><script>before = length</script><iframe name=one src=a.html onload='loaded = true'></iframe><script>after = [length, document.querySelector('iframe').contentDocument.URL, typeof loaded].join()</script><iframe srcdoc='&lt;p>'></iframe><script>last = length</script>", .{}, false);
    defer engine.deinit();
    try testing.expectEqualStrings("0;1,about:blank,undefined;2;true;a", (try engine.evalJs("[before, after, last, loaded, frames[0].name1].join(';')")).string.bytes);
    try testing.expectEqualStrings("frame https://site.example/dir/a.html\n", site.asked.items);
}

test "nodes, functions and events go from one window to another" {
    try expectAll(&.{
        .{ "const w = add({}).contentWindow, d = w.document; const p = document.createElement('p'); d.body.append(p); note(p.ownerDocument === d, p.isConnected, p instanceof HTMLElement, d.querySelector('p') === p, d.adoptNode(p) === p, p.parentNode)", "true,true,true,true,true,null" },
        .{ "const w = add({}).contentWindow; const b = w.document.createElement('b'); document.body.append(b); note(b.ownerDocument === document, b instanceof w.HTMLElement, document.body.lastChild === b); b.style.color = 'red'; note(getComputedStyle(b).color)", "true,true,true,rgb(255, 0, 0)" },
        .{ "const w = add({}).contentWindow, d = w.document; d.body.addEventListener('x', e => note(e.type, e.target === d.body, e instanceof Event, e instanceof w.Event)); w.addEventListener('x', function (e) { note(this === w, e.currentTarget === w) }); d.body.dispatchEvent(new Event('x', { bubbles: true }))", "x,true,true,false,true,true" },
        .{ "const w = add({}).contentWindow; addEventListener('x', () => note('page')); w.addEventListener('x', () => note('frame')); w.dispatchEvent(new w.Event('x')); dispatchEvent(new Event('x'))", "frame,page" },
        .{ "const w = add({}).contentWindow; w.onx = 1; w.onclick = () => note('w'); onclick = () => note('page'); for (const v of [w, window]) v.document.body.dispatchEvent(new Event('click', { bubbles: true }))", "w,page" },
        .{ "const w = add({}).contentWindow, d = w.document; d.body.innerHTML = '<p onclick=\"parent.note(this === p1, typeof add, event.type)\" id=p1>'; w.p1 = d.getElementById('p1'); w.p1.dispatchEvent(new w.Event('click'))", "true,undefined,click" },
        .{ "const w = add({}).contentWindow, d = w.document; const s = d.createElement('script'); s.textContent = 'var inner = [typeof add, document.currentScript.localName, this === window]'; d.body.append(s); note(w.inner, typeof inner)", "undefined,script,true,undefined" },
        .{ "const w = add({}).contentWindow; const s = w.document.createElement('script'); s.textContent = 'where = document.URL'; document.body.append(s); note(where, w.where)", "https://site.example/dir/page.html,undefined" },
        .{ "const w = add({}).contentWindow; note(Object.prototype.toString.call(Node.prototype.cloneNode.call(w.document.body)), Element.prototype.getAttribute.call(w.document.body, 'x'), Node.prototype.appendChild.call(w.document.body, document.createElement('i')).ownerDocument === w.document)", "[object HTMLBodyElement],null,true" },
        .{ "const w = add({}).contentWindow; note(thrown(() => { try { w.document.createElement('1') } catch (e) { note(e instanceof w.DOMException, e instanceof DOMException); throw e } }))", "true,false,InvalidCharacterError" },
        .{ "const w = add({}).contentWindow; w.onerror = m => (note('frame ' + m), true); onerror = m => (note('page ' + m), true); w.setTimeout(new w.Function('throw 1')); setTimeout(() => { throw 2 })", "frame Uncaught 1,page Uncaught 2" },
        .{ "const w = add({}).contentWindow; w.onunhandledrejection = e => note('frame ' + e.reason, e instanceof w.PromiseRejectionEvent); onunhandledrejection = e => note('page ' + e.reason); w.eval('Promise.reject(1)'); Promise.reject(2); setTimeout(() => { w.eval('Promise.reject(3)'); w.frameElement.remove() }, 5)", "page 2,frame 1,true" },
        .{ "const w = add({}).contentWindow; const id = w.setTimeout(() => note('ran'), 1); clearTimeout(id); setTimeout(() => note('mine'), 2)", "ran,mine" },
        .{ "const w = add({}).contentWindow; note(w.localStorage === localStorage); w.localStorage.a = 1; localStorage.setItem('b', 2); note(localStorage.getItem('b'), w.localStorage.getItem('b'))", "false,2,2" },
        .{ "add({ srcdoc: '<style>p { color: rgb(1, 2, 3) }</style><p>' }, f => { const p = f.contentDocument.querySelector('p'); note(f.contentWindow.getComputedStyle(p).color, f.contentWindow.innerWidth, getComputedStyle(document.body).color) })", "rgb(1, 2, 3),300,rgb(0, 0, 0)" },
        .{ "add({ srcdoc: '<style>p { color: red }</style>' }, f => note(1)); setTimeout(() => note(2), 9)", "1,2" },
        .{ "const w = add({}).contentWindow; const o = new w.Function('return document')(); note(o === w.document, new w.Function('return this')() === w, (0, w.eval)('typeof add'))", "true,true,undefined" },
    });
}

test "code imports into the window that it is made for, from where the script is that makes it" {
    try expectAll(&.{
        .{ "add({ src: 'deep/d.html' }, f => { const w = f.contentWindow; w.told = v => note(v.at, w.ran); w.failed = e => note(String(e)); w.eval(\"import('../m.js').then(told, failed)\") })", "/dir/deep/d.html,https://site.example/m.js" },
        // What the document of the frame says itself is relative to that.
        .{ "add({ src: 'deep/d.html' }, f => { const w = f.contentWindow, b = w.document.body; w.told = v => note(v.at, w.ran); w.failed = e => note(String(e)); b.setAttribute('onclick', \"import('../m.js').then(told, failed)\"); b.onclick() })", "/dir/deep/d.html,https://site.example/dir/m.js" },
        .{ "add({ src: 'deep/e.html' }, f => { const w = f.contentWindow, b = w.document.body; w.told = v => note(v.at, w.ran); w.failed = e => note(String(e)); b.setAttribute('onclick', \"import('../m.js').then(told, failed)\"); b.onclick() })", "/dir/deep/e.html,https://site.example/dir/m.js" },
        .{ "add({ src: 'deep/d.html' }, f => { const w = f.contentWindow, b = w.document.body; w.told = v => note(v.at, w.ran); w.failed = e => note(String(e)); b.setAttribute('onclick', \"eval(`import('../m.js').then(told, failed)`)\"); b.onclick() })", "/dir/deep/d.html,https://site.example/dir/m.js" },
        // The other way round, also when the window of the script is gone.
        .{ "add({ src: 'deep/d.html' }, f => { const g = new f.contentWindow.Function('w', 'return w.eval(`() => import(\"./m.js\")`)')(window); note(typeof g); f.remove(); for (let i = 0; i < 40; i++) add({}).remove(); setTimeout(() => g().then(v => note(v.at, ran), e => note(String(e))), 5) })", "function,/dir/page.html,https://site.example/dir/m.js" },
    });
}

test "a window hears where a script of another one is from" {
    const hear = "const hear = w => { w.onerror = (m, file) => (note(m, file), true) }; hear(window); const load = (src, then) => { const s = document.createElement('script'); s.src = src; s.onload = then; document.body.append(s) }; ";
    inline for (.{
        // The script is that of the frame, the window that of the page.
        .{ "add({ src: 't.html' }, f => { const w = f.contentWindow; setTimeout(w.fail); setTimeout(w.inline); document.body.addEventListener('x', w.fail); hear(w) })", "Uncaught file,https://site.example/dir/t.js,Uncaught inline,https://site.example/dir/t.html" },
        // The other way round. The frame has no scripts of its own.
        .{ "load('t.js', () => { const w = add({}).contentWindow; hear(w); w.setTimeout(fail); w.setTimeout(() => { throw 'inline' }) })", "Uncaught file,https://site.example/dir/t.js,Uncaught inline,https://site.example/dir/page.html" },
        // Made for the frame by a script of the page.
        .{ "load('t.js', () => { const w = add({}).contentWindow; setTimeout(make(w)); setTimeout(w.eval(\"() => { throw 'made' }\")) })", "Uncaught made,https://site.example/dir/t.js,Uncaught made,about:blank" },
        // The frame is gone, and its number may be that of another window.
        .{ "add({ src: 't.html' }, f => { const w = f.contentWindow; setTimeout(w.fail, 5); setTimeout(w.inline, 6); f.remove(); for (let i = 0; i < 40; i++) add({}).remove() })", "Uncaught file,https://site.example/dir/t.js,Uncaught inline,https://site.example/dir/t.html" },
        .{ "add({ src: 't.html' }, f => { setTimeout(f.contentWindow.leave) })", "Uncaught left,https://site.example/dir/t.js" },
        .{ "add({ src: 't.html' }, f => { const g = f.contentWindow.fail; f.src = 'b.html'; f.onload = () => setTimeout(g) })", "Uncaught file,https://site.example/dir/t.js" },
        // What the page may not see stays so in every window.
        .{ "add({ src: 'muted.html' }, f => { const w = f.contentWindow; hear(w); setTimeout(w.secret); w.setTimeout(w.secret); setTimeout(() => w.secret()) })", "Script error.,,Script error.,,Script error.," },
        .{ "load('https://other.example/x.js', () => { const w = add({}).contentWindow; hear(w); w.setTimeout(secret); w.setTimeout(new w.Function('f', 'return () => f()')(secret)) })", "Script error.,,Script error.," },
        .{ "add({ src: 'muted.html' }, f => { const w = f.contentWindow; setTimeout(w.secret, 5); f.remove() })", "Script error.," },
        .{ "add({ src: 'muted.html' }, f => { const w = f.contentWindow; for (const v of [w, window]) v.onunhandledrejection = e => note(e.reason); setTimeout(w.refuse); w.setTimeout(w.refuse); setTimeout(w.later); setTimeout(() => { Promise.reject('mine') }) })", "mine" },
    }) |case| try expectAll(&.{.{ hear ++ case[0], case[1] }});
}

test "what the parser makes later comes back into its place in every window" {
    const order = "note([...box.children].map(e => e.localName).join(' '))";
    const change = "const at = id => document.getElementById(id); const [two, b, u] = ['two', 'b', 'u'].map(at); ";
    inline for (.{
        // Among nodes that were there before the document, and some that script has made since.
        .{ "two.remove(); b.remove(); box.prepend(mine); box.insertBefore(document.createElement('i'), u)", "p script i script u" },
        .{ "two.remove(); b.remove(); u.remove(); box.prepend(mine); box.append(document.createElement('i'))", "p script i script" },
        // The document of a frame has its numbers after those of the one around it.
        .{ "two.remove(); b.remove(); u.remove(); box.append(document.createElement('iframe'))", "script iframe script" },
    }) |case| {
        const inner = "<body><div id=box><script>var note = parent.note, mine = parent.old; " ++ change ++ case[0] ++ "<\\/script><script id=two>" ++ order ++ "<\\/script><b id=b></b><u id=u></u></div>";
        try expectAll(&.{.{ "var old = document.createElement('p'); add({ srcdoc: `" ++ inner ++ "` })", case[1] }});
    }
    var site: Site = .{};
    defer site.deinit();
    // Both frames get their documents while the second script waits.
    var engine = try site.open("<!doctype html><script>var seen = [], note = v => seen.push(v)</script><body><div id=box><iframe srcdoc='&lt;p>&lt;script>parent.note(1)&lt;/script>'></iframe><script>var f = box.firstChild, two = document.getElementById('two'); two.remove(); two.b = document.getElementById('b'); two.b.remove(); document.getElementById('u').remove(); const g = document.createElement('iframe'); g.srcdoc = '<p>'; box.append(g); g.contentDocument.body.append(f.nextSibling)</script><script src=/m.js></script><script id=two>" ++ order ++ "</script><b id=b></b><u id=u></u></div>", .{}, false);
    defer engine.deinit();
    try testing.expectEqualStrings("iframe script iframe script,1", (try engine.evalJs("String(seen)")).string.bytes);
}

test "code that imports can be made for a window without scripts" {
    try expectAll(&.{
        .{ "const w = add({}).contentWindow; w.told = v => note(v.at, w.ran, typeof ran); w.failed = e => note(String(e)); w.eval(\"import('./m.js').then(told, failed)\")", "blank,https://site.example/dir/m.js,undefined" },
        .{ "const w = add({}).contentWindow; w.told = v => note(v.at, w.ran, typeof ran); w.failed = e => note(String(e)); w.Function(\"import('./m.js').then(told, failed)\")()", "blank,https://site.example/dir/m.js,undefined" },
    });
}

test "a window without its document imports nothing" {
    try expectAll(&.{
        .{ "const f = add({}), w = f.contentWindow; f.remove(); note(typeof w.eval(\"import('./m.js')\")); w.eval(\"import('./m.js')\").catch(e => note(String(e), e instanceof w.Error))", "object,Error: Cannot import module from an inactive browsing context.,true" },
        .{ "add({ src: 'deep/d.html' }, f => { const w = f.contentWindow, g = w.eval(\"() => import('./m.js')\"); f.remove(); g().then(() => note('came'), e => note(e.name)) })", "Error" },
        .{ "add({ src: 'deep/d.html' }, f => { const w = f.contentWindow; w.eval(\"import('./m.js')\").then(() => note('came'), () => note('failed')); f.remove(); setTimeout(() => note('end'), 9) })", "end" },
    });
}

test "a window has the name of its frame, or the one that script gives it" {
    try expectAll(&.{
        .{ "const f = add({ name: 'a' }), w = f.contentWindow; note(w.name); w.name = 'b'; note(w.name, f.name); f.src = 'a.html'; f.onload = () => { note(w.name); f.name = 'c'; note(w.name); f.remove(); note(w.name) }", "a,b,a,b,c," },
        .{ "note(name, typeof name); name = { toString: () => 5 }; note(name, window.name === '5')", ",string,5,true" },
    });
    var site: Site = .{};
    defer site.deinit();
    var engine = try site.open("<script>name = 'kept'</script>", .{}, false);
    defer engine.deinit();
    try engine.navigateHtml("https://site.example/two.html", "");
    try testing.expectEqualStrings("kept", (try engine.evalJs("name")).string.bytes);
    try engine.navigateHtml("https://other.example/", "");
    try testing.expectEqualStrings("", (try engine.evalJs("name")).string.bytes);
}

test "the names and the events of a frame are those of its own window" {
    try expectAll(&.{
        .{ "const f = add({ name: 'inside' }), w = f.contentWindow, d = f.contentDocument; d.body.innerHTML = '<p id=one></p>'; note(w.one === d.body.firstChild, typeof one, window.inside === w); const p = document.createElement('p'); p.id = 'two'; document.body.append(p); note(window.two === p, typeof w.two); d.body.append(p); note(typeof two, w.two === p); w.name = 'other'; note(typeof inside, window.other === w); f.remove(); note(typeof window.other)", "true,undefined,true,true,undefined,undefined,true,undefined,true,undefined" },
        .{ "const w = add({}).contentWindow, d = w.document, e = d.createEvent('MouseEvent'); note(e instanceof w.MouseEvent, e instanceof MouseEvent, Object.getPrototypeOf(new w.KeyboardEvent('x')) === w.KeyboardEvent.prototype, new MouseEvent('x', { view: w }).view === w, new FocusEvent('x', { relatedTarget: d.body }).relatedTarget === d.body, new w.FocusEvent('x', { relatedTarget: w }).relatedTarget === w); e.initMouseEvent('go', true, true, window, 1, 2, 3, 4, 5); d.body.addEventListener('go', got => note(got === e, got.view === window, got.target === d.body, w.event === e, window.event)); d.body.dispatchEvent(e)", "true,false,true,true,true,true,true,true,true,true,undefined" },
        .{ "const w = add({}).contentWindow, d = w.document; d.body.innerHTML = '<input type=checkbox><select><option>a<option>b</select>'; const [b, s] = d.body.children; b.addEventListener('click', e => note(e.constructor === w.PointerEvent, e.view === w, e.isTrusted, b.checked)); HTMLElement.prototype.click.call(b); note(b.checked, s.options.length, s.options instanceof w.HTMLOptionsCollection); s.selectedIndex = 1; note(s.options.selectedIndex, s.value, b.relList === undefined)", "true,true,false,true,true,2,true,1,b,true" },
    });
}

test "lists, styles and sheets go with their node to another window" {
    try expectAll(&.{
        .{ "const d = add({}).contentDocument, p = d.createElement('p'); d.body.append(p); const kids = p.childNodes, all = p.getElementsByTagName('i'), names = p.attributes, list = p.classList, data = p.dataset; note(kids.length, all.length); document.body.append(p); p.append(document.createElement('i'), 'x'); p.className = 'a b'; p.dataset.at = 1; note(kids.length, kids[1].data, all[0].localName, names.length, names[0].value, list[1], data.at, list.contains('a')); p.textContent = ''; note(kids.length, kids[0], all[0], NodeList.prototype.item.call(kids, 0))", "0,0,2,x,i,2,a b,b,1,true,0,undefined,undefined,null" },
        .{ "const d = add({}).contentDocument, doc = new d.defaultView.DOMParser().parseFromString('<p><i></i></p>', 'text/html'), p = doc.querySelector('p'), kids = p.childNodes; note(kids.length, kids[0].localName); Node.prototype.removeChild.call(p, kids[0]); note(kids.length, kids[0])", "1,i,0,undefined" },
        .{ "const d = add({}).contentDocument; d.head.innerHTML = '<style>p { color: red }</style>'; const s = d.head.firstChild, sheet = s.sheet, rule = sheet.cssRules[0], p = d.body.appendChild(d.createElement('p')); note(d.styleSheets.length, document.styleSheets.length); rule.style.color = 'rgb(1, 2, 3)'; Object.getOwnPropertyDescriptor(CSSStyleDeclaration.prototype, 'color').set.call(rule.style, 'rgb(4, 5, 6)'); note(d.defaultView.getComputedStyle(p).color); CSSStyleSheet.prototype.insertRule.call(sheet, 'p { width: 7px }'); note(sheet.cssRules.length, d.defaultView.getComputedStyle(p).width); document.head.append(s); note(s.sheet === sheet, s.sheet.cssRules.length, d.styleSheets.length, document.styleSheets.length)", "1,0,rgb(4, 5, 6),2,7px,false,1,0,1" },
        .{ "const d = add({}).contentDocument, a = d.createAttribute('x'); a.value = 1; document.body.setAttributeNode(document.adoptNode(a)); note(a.ownerElement === document.body, document.body.attributes.x === a, a.ownerDocument === document); const p = d.createElement('p'); document.body.append(p); p.style.color = 'red'; note(p.getAttribute('style')); p.setAttribute('style', 'width: 1px'); note(p.style.width, p.style.length, p.style[0])", "true,true,true,color: red;,1px,1,width" },
        .{ "const d = add({}).contentDocument; const r = Element.prototype.getBoundingClientRect.call(d.body); note(typeof r.width, r instanceof d.defaultView.DOMRect); const x = Document.prototype.querySelectorAll.call(d, 'body'); note(x[0] === d.body, d.forms.length, d.images.length, HTMLCollection.prototype.item.call(d.body.children, 0))", "number,true,true,0,0,null" },
    });
}

test "a frame that is gone does nothing more, and what script has of it still works" {
    try expectAll(&.{
        .{ "const f = add({}), w = f.contentWindow, d = f.contentDocument; w.setTimeout(() => note('timer')); w.requestAnimationFrame(() => note('frame')); f.remove(); note(w.parent, w.top, w.frameElement, d.defaultView, w.document === d, d.body.localName, d.URL)", "null,null,null,null,true,body,about:blank" },
        .{ "const f = add({ src: 'a.html' }, () => { const w = f.contentWindow, p = f.contentDocument.getElementById('p'); f.remove(); for (let i = 0; i < 50; i++) add({}).remove(); setTimeout(() => note(p.textContent, p.ownerDocument.title, w.read(), p.ownerDocument.getElementById('p') === p, p instanceof w.HTMLElement), 5) })", "text,A,a,A,/dir/a.html,true,true" },
        .{ "const f = add({ src: 'a.html' }); f.onload = () => note('never'); f.remove(); addEventListener('load', () => note('page'))", "page" },
        .{ "const f = add({}), w = f.contentWindow; document.body.append(document.createElement('div')); document.body.lastChild.append(f); note(f.contentWindow === w, f.contentWindow === frames[0], length)", "false,true,1" },
        .{ "const f = add({ srcdoc: '<script>var p = parent; p.note(1); frameElement.remove(); p.note(document.defaultView); setTimeout(() => p.note(2))<\\/script><script>parent.note(3)<\\/script>' }, () => note('load')); addEventListener('load', () => note('page'))", "1,null,page" },
        .{ "const outer = add({}), inner = add({}, null, outer.contentDocument.body); const w = inner.contentWindow; w.setTimeout(() => note('timer')); outer.remove(); note(w.parent, inner.contentWindow, length)", "null,null,0" },
        .{ "const f = add({ src: 'a.html' }, () => { const w = f.contentWindow; w.addEventListener('gone', () => note('heard')); f.onload = () => { w.dispatchEvent(new w.Event('gone')); note(w.name1) }; f.src = 'b.html' })", "b" },
        .{ "const f = add({}), w = f.contentWindow, d = f.contentDocument; const hear = who => new w.Function(`parent0.note('${who}')`); w.parent0 = window; d.body.addEventListener('x', hear('frame')); d.body.addEventListener('x', () => note('page')); d.body.onx = 1; d.body.onclick = hear('handler'); const tell = () => { d.body.dispatchEvent(new Event('x')); d.body.dispatchEvent(new Event('click')) }; tell(); f.remove(); tell()", "frame,page,handler,page" },
        .{ "const f = add({ srcdoc: '<iframe src=a.html></iframe>' }, () => note('outer', f.contentWindow[0].name1))", "outer,a" },
        // The engine goes back to the realms of both once the handler is done, whatever was collected meanwhile.
        .{ "const outer = add({ srcdoc: '<iframe src=a.html onload=\"parent.drop()\"></iframe>' }, () => note('never')); window.drop = () => { outer.remove(); for (let i = 0; i < 50; i++) add({}).remove(); note('dropped', length) }", "dropped,0" },
        .{ "const f = add({ srcdoc: '<iframe src=a.html></iframe><script>addEventListener(\"load\", () => parent.note(length)); frames[0].frameElement.remove()<\\/script>' }, () => note('outer'))", "0,outer" },
    });
}

test "a frame keeps to the policy of the page that has it" {
    const Case = struct { policy: []const u8, attributes: []const u8, expected: []const u8 };
    for ([_]Case{
        .{ .policy = "frame-src 'none'", .attributes = "src=a.html", .expected = "undefined,null,1" },
        .{ .policy = "child-src https://other.example", .attributes = "src=a.html", .expected = "undefined,null,1" },
        .{ .policy = "frame-src 'self'", .attributes = "src=a.html", .expected = "a,A,1" },
        .{ .policy = "frame-src 'self'", .attributes = "src=moved.html", .expected = "undefined,null,1" },
        // A document out of the markup of the page has the policy of the page.
        .{ .policy = "script-src 'nonce-x'", .attributes = "srcdoc='<title>T</title><script>top.name1 = 1</script>'", .expected = "undefined,T,1" },
        .{ .policy = "script-src 'nonce-x'", .attributes = "srcdoc='<title>T</title><script nonce=x>top.name1 = 1</script>'", .expected = "1,T,1" },
        .{ .policy = "script-src 'nonce-x'", .attributes = "srcdoc='<title>T</title><script nonce=x>try { eval(1); eval(`1`); top.name1 = `made` } catch (e) { top.name1 = e.name }</script>'", .expected = "EvalError,T,1" },
        .{ .policy = "script-src 'nonce-x' 'unsafe-eval'", .attributes = "srcdoc='<title>T</title><script nonce=x>top.name1 = eval(`1 + 1`)</script>'", .expected = "2,T,1" },
        .{ .policy = "script-src 'nonce-x'", .attributes = "src=a.html", .expected = "a,A,1" },
    }) |case| {
        errdefer std.debug.print("{s} / {s}\n", .{ case.policy, case.attributes });
        var site: Site = .{};
        defer site.deinit();
        const html = try std.fmt.allocPrint(testing.allocator, "<!doctype html><script nonce=x>var loaded = 0; addEventListener('load', () => loaded++)</script><iframe {s}></iframe>", .{case.attributes});
        defer testing.allocator.free(html);
        var engine = try site.open(html, .{ .content_security_policy = case.policy }, false);
        defer engine.deinit();
        const result = try engine.evalJs("const f = document.querySelector('iframe'), d = f.contentDocument; [d && window.name1 || (d ? f.contentWindow.name1 : undefined), d && d.title, loaded].map(String).join()");
        try testing.expectEqualStrings(case.expected, result.string.bytes);
    }
    try expectAll(&.{
        .{ "ran = 'none'; add({ src: 'policy.html' }, f => note(ran, f.contentDocument.querySelector('p') !== null))", "none,true" },
    });
}

test "a page that makes frames without end keeps to its limits" {
    var site: Site = .{};
    defer site.deinit();
    var engine = try site.open("<!doctype html><body>", .{}, false);
    defer engine.deinit();
    _ = try engine.evalJs("var made = 0; for (let i = 0; i < 600; i++) { const f = document.createElement('iframe'); document.body.append(f); if (f.contentWindow) made++ }");
    try testing.expectEqualStrings("511,511", (try engine.evalJs("[made, length].join()")).string.bytes);
    // They are free again once the page is without them.
    _ = try engine.evalJs("document.body.textContent = ''; var kept = []; for (let i = 0; i < 1e5; i++) kept = [kept]; kept = null");
    engine.state.js.inner.collect();
    _ = try engine.tickTimers(10);
    try testing.expectEqual(1, engine.state.bridge.shared.bridges.items.len);
    try testing.expectEqual(0, engine.state.common.closed.items.len);
    try testing.expectEqualStrings("0,true", (try engine.evalJs("const f = document.createElement('iframe'); [length, (document.body.append(f), !!f.contentDocument)].join()")).string.bytes);
    // Each of them in the one before.
    _ = try engine.evalJs("var depth = 0; for (let d = document; d; depth++) { const f = d.createElement('iframe'); d.body.append(f); d = f.contentDocument }");
    try testing.expectEqualStrings("17", (try engine.evalJs("String(depth)")).string.bytes);
}

test "a new page takes the frames of the old one with it" {
    var site: Site = .{};
    defer site.deinit();
    var engine = try site.open("<!doctype html><iframe src=a.html></iframe><iframe srcdoc='<iframe></iframe>'></iframe><script>var gone; addEventListener('load', () => { const f = document.createElement('iframe'); document.body.append(f); gone = f.contentWindow; f.remove() })</script>", .{}, false);
    defer engine.deinit();
    engine.state.js.inner.collect();
    _ = try engine.tickTimers(10);
    // The page, three frames, and the window that script holds on to.
    try testing.expectEqual(5, engine.state.bridge.shared.bridges.items.len);
    try engine.navigateHtml("https://site.example/two.html", "<!doctype html><iframe></iframe>");
    try testing.expectEqualStrings("1,about:blank,1", (try engine.evalJs("[length, frames[0].document.URL, frames[0].top === window ? 1 : 0].join()")).string.bytes);
    try testing.expectEqual(2, engine.state.bridge.shared.bridges.items.len);
}
