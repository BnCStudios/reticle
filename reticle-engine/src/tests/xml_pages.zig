//! Pages of XML: XHTML, SVG and any other. What they are is said by their content type alone.

const std = @import("std");
const engine_mod = @import("engine");

const BrowserEngine = engine_mod.BrowserEngine;
const loads = engine_mod.loads;
const testing = std.testing;

const page_url = "https://site.example/dir/page";
const xhtml = "application/xhtml+xml; charset=utf-8";

fn openWith(options: anytype, text: []const u8, headers: engine_mod.security.ResponseHeaders) !BrowserEngine {
    var engine = try BrowserEngine.init(testing.allocator, .{ .limits = options.limits, .loader = if (@hasField(@TypeOf(options), "loader")) options.loader else null });
    errdefer engine.deinit();
    try engine.navigateHtmlWithHeaders(page_url, text, headers);
    _ = try engine.tickTimers(50);
    return engine;
}

fn open(text: []const u8, content_type: ?[]const u8) !BrowserEngine {
    var limits: engine_mod.EngineLimits = .{};
    limits.js.heap.stress = true;
    return openWith(.{ .limits = limits }, text, .{ .content_type = content_type });
}

fn expectJs(engine: *BrowserEngine, script: []const u8, expected: []const u8) !void {
    const wrapped = try std.fmt.allocPrint(testing.allocator, "String({s})", .{script});
    defer testing.allocator.free(wrapped);
    try testing.expectEqualStrings(expected, (try engine.evalJs(wrapped)).string.bytes);
}

/// `content` in the `html` element of an XHTML page.
fn page(comptime content: []const u8) []const u8 {
    return "<html xmlns=\"http://www.w3.org/1999/xhtml\">" ++ content ++ "</html>";
}

test "only the content type makes a page one of XML" {
    const text = "<?xml version=\"1.0\"?>" ++ comptime page("<body><P>a</P><br/>b</body>");
    const facts = "[document.contentType, document instanceof XMLDocument, document instanceof HTMLDocument, document.compatMode, document.querySelectorAll('P').length, document.querySelectorAll('p').length, document.body.lastChild.nodeName]";
    for ([_]struct { ?[]const u8, []const u8 }{
        .{ null, "text/html,false,true,BackCompat,1,1,#text" },
        .{ "text/html", "text/html,false,true,BackCompat,1,1,#text" },
        .{ "text/plain", "text/html,false,true,BackCompat,1,1,#text" },
        .{ xhtml, "application/xhtml+xml,true,false,CSS1Compat,1,0,#text" },
        .{ " Text/XML ;x", "text/xml,true,false,CSS1Compat,1,0,#text" },
        .{ "application/xml", "application/xml,true,false,CSS1Compat,1,0,#text" },
        .{ "image/svg+xml", "image/svg+xml,true,false,CSS1Compat,1,0,#text" },
        .{ "application/atom+xml", "application/xml,true,false,CSS1Compat,1,0,#text" },
    }) |case| {
        var engine = try open(text, case[0]);
        defer engine.deinit();
        try expectJs(&engine, facts, case[1]);
    }
}

test "scripts of an XHTML page run, in CDATA sections and with any prefix" {
    var engine = try open(comptime page(
        \\<head><title>t</title><script>var seen = [document.readyState]; document.addEventListener('DOMContentLoaded', () => seen.push('content')); addEventListener('load', () => seen.push('load'));</script></head>
        \\<body onload="seen.push('body')"><script><![CDATA[ if (1 < 2 && document.currentScript) seen.push('cdata'); ]]></script>
        \\<h:script xmlns:h="http://www.w3.org/1999/xhtml">seen.push('prefix')</h:script>
        \\<script xmlns="urn:x">seen.push('no')</script><SCRIPT>seen.push('no')</SCRIPT>
        \\<svg xmlns="http://www.w3.org/2000/svg"><script>seen.push('svg')</script></svg>
        \\<template><script>seen.push('no')</script></template></body>
    ), xhtml);
    defer engine.deinit();
    try expectJs(&engine, "seen", "loading,cdata,prefix,svg,content,load,body");
    try expectJs(&engine, "[document.title, document.body.tagName, document.head.localName, document.scripts.length, document.querySelector('template').content.childNodes.length]", "t,body,head,3,1");
}

test "styles of an XHTML page count, and names are exact" {
    var engine = try open(comptime page(
        \\<head><style><![CDATA[ #a > b { width: 40px } DIV { width: 5px } p { width: 60px } ]]></style><style xmlns="urn:x">p { width: 1px }</style></head>
        \\<body><div id="a"><b style="display: block; height: 7px">x</b></div><p id="p">y</p><DIV id="d" style="display: block">z</DIV></body>
    ), xhtml);
    defer engine.deinit();
    try expectJs(&engine, "['a', 'p', 'd'].map((i) => getComputedStyle(document.getElementById(i)).width === '5px')", "false,false,true");
    try expectJs(&engine, "[document.querySelector('b').offsetWidth, document.querySelector('b').offsetHeight, document.getElementById('p').offsetWidth, document.styleSheets.length]", "40,7,60,1");
    // Elements are global variables here too.
    try expectJs(&engine, "[a.localName, p === document.getElementById('p'), typeof q]", "div,true,undefined");
}

test "the namespaces of a style sheet are those of the page" {
    var engine = try open(
        \\<a xmlns="urn:a" xmlns:b="urn:b"><h:style xmlns:h="http://www.w3.org/1999/xhtml">@namespace 'urn:a'; @namespace q 'urn:b';
        \\* { display: block; height: 1px } q|c { display: block; height: 7px } [q|k] { height: 9px } [k] { height: 2px }</h:style>
        \\<b:c/><c/><c b:k=""/><c k=""/><c xmlns="" k=""/></a>
    , "text/xml");
    defer engine.deinit();
    const each = "[...document.documentElement.children].slice(1).map((e) => ";
    try expectJs(&engine, each ++ "getComputedStyle(e).height)", "7px,1px,9px,2px,auto");
    try expectJs(&engine, each ++ "e.getBoundingClientRect().height)", "7,1,9,2,0");
    try expectJs(&engine, "[document.querySelectorAll('c').length, document.querySelectorAll('|c').length, document.querySelectorAll('[*|k]').length, document.querySelectorAll('[k]').length]", "5,1,3,2");
}

test "an SVG page and one of unknown names are laid out" {
    var engine = try open("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"30\" height=\"20\"><rect width=\"30\" height=\"20\"/></svg>", "image/svg+xml");
    defer engine.deinit();
    _ = try engine.ensureLayout();
    try expectJs(&engine, "[document.documentElement.tagName, document.body, document.documentElement.getBoundingClientRect().width]", "svg,,30");
    var other = try open("<a><b xmlns:x='u' x:y='1' style='x'>t</b></a>", "text/xml");
    defer other.deinit();
    _ = try other.ensureLayout();
    try expectJs(&other, "[document.documentElement.constructor.name, document.head, document.body, getComputedStyle(document.documentElement).display, getComputedStyle(document.querySelector('b')).display, document.querySelector('b').getAttributeNS('u', 'y')]", "Element,,,block,inline,1");
}

test "a page that is not well-formed says so and keeps what came before" {
    const Case = struct { []const u8, []const u8, []const u8, []const u8 };
    for ([_]Case{
        .{ comptime page("<body><script>var ran = 1</script><p>a</p><b></body>"), xhtml, "[ran, document.documentElement.firstChild.localName, document.querySelectorAll('parsererror').length, document.querySelector('p').textContent, document.querySelector('parsererror div').textContent]", "1,parsererror,1,a,error on line 1 at column 96: Opening and ending tag mismatch: b line 1 and body\n" },
        .{ "", xhtml, "[document.documentElement, document.childNodes.length]", ",0" },
        .{ "x", "text/xml", "[document.documentElement.localName, document.body.firstChild.localName]", "html,parsererror" },
        .{ "<svg xmlns=\"http://www.w3.org/2000/svg\"><g>", "image/svg+xml", "[...document.body.children].map((e) => e.localName)", "parsererror,svg" },
    }) |case| {
        var engine = try open(case[0], case[1]);
        defer engine.deinit();
        try expectJs(&engine, case[2], case[3]);
        _ = try engine.ensureLayout();
    }
}

test "a page keeps its type when it is loaded again, comes back or comes in chunks" {
    var engine = try open(comptime page("<body><P/></body>"), xhtml);
    defer engine.deinit();
    const facts = "[document.contentType, document.querySelector('P').localName]";
    try testing.expect(try engine.reload());
    try expectJs(&engine, facts, "application/xhtml+xml,P");
    _ = try engine.evalJs("history.pushState(1, '', 'other')");
    try engine.navigateHtml("https://site.example/html", "<P>");
    try expectJs(&engine, facts, "text/html,p");
    try testing.expect(try engine.go(-1));
    try expectJs(&engine, facts, "application/xhtml+xml,P");

    const chunks = [_][]const u8{ "<a xmlns='u", "rn:x'><!-- ", "--><P>\xc3", "\xa4</P></a>" };
    try engine.navigateHtmlStreamedWithHeaders("https://site.example/c", &chunks, .{ .content_type = "text/xml" });
    try expectJs(&engine, "[document.contentType, document.documentElement.namespaceURI, document.querySelector('P').textContent]", "text/xml,urn:x,\u{e4}");

    try engine.addRouteWithHeaders("https://site.example/r", comptime page("<body><P/></body>"), .{ .content_type = xhtml });
    try testing.expect(try engine.navigateToRoute("https://site.example/r"));
    try expectJs(&engine, facts, "application/xhtml+xml,P");
}

test "the markup of an XHTML page is XML" {
    var engine = try open(comptime page("<body><p id=\"p\">a<br/></p><svg xmlns=\"http://www.w3.org/2000/svg\" id=\"s\"/></body>"), xhtml);
    defer engine.deinit();
    _ = try engine.evalJs("var p = document.getElementById('p'), s = document.getElementById('s'); const thrown = (f) => { try { f(); return 'nothing' } catch (e) { return e.name + ' ' + e.code + ' ' + e.message } };");
    try expectJs(&engine, "p.innerHTML", "a<br xmlns=\"http://www.w3.org/1999/xhtml\" />");
    try expectJs(&engine, "(p.innerHTML = '<B>1</B><![CDATA[<]]><?x y?>', [...p.childNodes].map((n) => n.nodeName + n.nodeType + (n.namespaceURI ?? '')))", "B1http://www.w3.org/1999/xhtml,#cdata-section4,x7");
    try expectJs(&engine, "(s.innerHTML = '<g/>', s.firstChild.namespaceURI + s.innerHTML)", "http://www.w3.org/2000/svg<g xmlns=\"http://www.w3.org/2000/svg\"/>");
    try expectJs(&engine, "[thrown(() => { p.innerHTML = '<i>' }), p.childNodes.length]", "SyntaxError 12 The provided markup is invalid XML, and therefore cannot be inserted into an XML document.,3");
    try expectJs(&engine, "(p.innerHTML = '<i/>', p.firstChild.insertAdjacentHTML('beforebegin', '<a/>'), p.insertAdjacentHTML('beforeend', '<c/>'), p.firstChild.insertAdjacentHTML('afterend', 'b'), p.insertAdjacentHTML('afterbegin', '<u/>'), p.lastChild.outerHTML = '<q>2</q>3', [...p.childNodes].map((n) => n.nodeName))", "u,a,#text,i,q,#text");
    try expectJs(&engine, "[thrown(() => p.insertAdjacentHTML('beforeend', '&nbsp;')).slice(0, 14), thrown(() => { p.firstChild.outerHTML = '</p>' }).slice(0, 14), p.childNodes.length]", "SyntaxError 12,SyntaxError 12,6");
    try expectJs(&engine, "(p.setHTMLUnsafe('<I>x<br>'), p.getHTML())", "<i>x<br></i>");
    try expectJs(&engine, "(p.innerHTML = '<script>window.no = 1</script><template><b/></template>', [window.no, p.lastChild.content.firstChild.localName, p.lastChild.childNodes.length])", ",b,0");
}

test "markup given to an XHTML page ends with the limits of the page" {
    var limits: engine_mod.EngineLimits = .{};
    limits.dom.max_nodes = 300;
    for ([_]?[]const u8{ null, xhtml }) |kind| {
        var engine = try openWith(.{ .limits = limits }, comptime page("<body><p id=\"p\"></p></body>"), .{ .content_type = kind });
        defer engine.deinit();
        _ = try engine.evalJs("var p = document.getElementById('p'), seen = ''; p.innerHTML = '<u></u>'; try { p.innerHTML = '<b></b>'.repeat(400) } catch (e) { seen = String(e) }");
        try expectJs(&engine, "/NodeLimitExceeded|TooManyNodes/.test(seen) || seen", "true");
        try expectJs(&engine, "(p.innerHTML = '<b></b>', p.childNodes.length)", "1");
    }
}

const Host = struct {
    asked: std.ArrayList(u8) = .empty,

    fn load(ctx: ?*anyopaque, request: loads.Request) anyerror!loads.Reply {
        const self: *Host = @ptrCast(@alignCast(ctx.?));
        const name = request.url[std.mem.lastIndexOfScalar(u8, request.url, '/').? + 1 ..];
        try self.asked.print(testing.allocator, "{s} ", .{name});
        return .{ .answer = .{
            .status = 200,
            .headers = &.{.{ .name = "content-type", .value = "text/css" }},
            .body = if (std.mem.startsWith(u8, name, "a")) "p { width: 44px }" else "p { height: 33px }",
        } };
    }

    fn open(self: *Host, text: []const u8, headers: engine_mod.security.ResponseHeaders) !BrowserEngine {
        var limits: engine_mod.EngineLimits = .{};
        limits.js.heap.stress = true;
        return openWith(.{ .limits = limits, .loader = @as(loads.Loader, .{ .ctx = self, .load = load }) }, text, headers);
    }

    fn expectAsked(self: *Host, expected: []const u8) !void {
        try testing.expectEqualStrings(expected, std.mem.trimEnd(u8, self.asked.items, " "));
        self.asked.clearRetainingCapacity();
    }
};

const size = "[document.querySelector('p').offsetWidth === 44, document.querySelector('p').offsetHeight === 33]";

test "xml-stylesheet names style sheets of the page" {
    var host: Host = .{};
    defer host.asked.deinit(testing.allocator);
    const text = "<?xml-stylesheet href=\"a.css?1&amp;2\" type=\"text/css\"?><?xml-stylesheet href='b.css' media='print'?>" ++
        "<?xml-stylesheet href='c.xsl' type='text/xsl'?><?xml-stylesheet href='d.css' alternate='yes'?><?xml-stylesheet href='b.css' alternate='yes' title='t'?><?xml-stylesheet bad?>" ++
        comptime page("<body><?xml-stylesheet href='e.css'?><p>x</p></body>");
    var engine = try host.open(text, .{ .content_type = xhtml });
    defer engine.deinit();
    try host.expectAsked("a.css?1&2 b.css b.css");
    try expectJs(&engine, size, "true,false");
    try expectJs(&engine, "[document.styleSheets.length, document.firstChild.sheet === document.styleSheets[0], document.styleSheets[0].ownerNode === document.firstChild, document.styleSheets[1].media.mediaText, document.styleSheets[2].title, document.body.firstChild.sheet]", "3,true,true,print,t,");

    // What script does to them.
    _ = try engine.evalJs("document.childNodes[1].data = \"href='b2.css'\"; document.firstChild.remove(); 1");
    _ = try engine.tickTimers(0);
    try host.expectAsked("b2.css");
    try expectJs(&engine, size, "false,true");
    _ = try engine.evalJs("document.insertBefore(document.createProcessingInstruction('xml-stylesheet', 'href=\"a3.css\"'), document.documentElement); 1");
    _ = try engine.tickTimers(0);
    try host.expectAsked("a3.css");
    try expectJs(&engine, size, "true,true");
}

test "the policy of an XHTML page holds" {
    const text = "<?xml-stylesheet href='a.css'?><?xml-stylesheet href='https://other.example/b.css'?>" ++ comptime page(
        \\<head><h:meta xmlns:h="http://www.w3.org/1999/xhtml" http-equiv="Content-Security-Policy" content="img-src 'none'"/><style>p { height: 33px }</style></head>
        \\<body><script>window.a = 1</script><script nonce="n">window.b = 1</script><h:script xmlns:h="http://www.w3.org/1999/xhtml">window.a = 1</h:script>
        \\<svg xmlns="http://www.w3.org/2000/svg"><script>window.a = 1</script><style>p { height: 33px }</style></svg>
        \\<p style="height: 33px" onclick="window.a = 1">x</p><img src="i.png"/></body>
    );
    var host: Host = .{};
    defer host.asked.deinit(testing.allocator);
    var engine = try host.open(text, .{ .content_type = xhtml, .content_security_policy = "script-src 'nonce-n'; style-src 'self'" });
    defer engine.deinit();
    try host.expectAsked("a.css");
    try expectJs(&engine, "(document.querySelector('p').dispatchEvent(new Event('click')), [window.a, window.b])", ",1");
    try expectJs(&engine, size, "true,false");
    try testing.expect(engine.cspViolations().len >= 7);
}

test "an XHTML page has the budget and the limits of an HTML page" {
    // The endless script ends, and the next one has a budget of its own.
    const endless = "<body><script>window.a = 1; for (;;) window.a++</script><script>window.b = 1</script></body>";
    for ([_]?[]const u8{ null, xhtml }) |kind| {
        var engine = try openWith(.{ .limits = @as(engine_mod.EngineLimits, .{ .js = .{ .max_instructions = 50_000 } }) }, comptime page(endless), .{ .content_type = kind });
        defer engine.deinit();
        try expectJs(&engine, "[window.a > 1, window.b]", "true,1");
    }

    var limits: engine_mod.EngineLimits = .{};
    limits.dom.max_nodes = 400;
    limits.dom.max_html_bytes = 4000;
    const many = comptime page("<body>" ++ times("<b></b>", 500) ++ "</body>");
    const long = comptime page("<body>" ++ times("abcdefgh", 500) ++ "</body>");
    for ([_]?[]const u8{ null, xhtml }) |kind| {
        try testing.expectError(if (kind == null) error.TooManyNodes else error.NodeLimitExceeded, openWith(.{ .limits = limits }, many, .{ .content_type = kind }));
        try testing.expectError(error.InputTooLarge, openWith(.{ .limits = limits }, long, .{ .content_type = kind }));
    }
    var engine = try BrowserEngine.init(testing.allocator, .{ .limits = limits });
    defer engine.deinit();
    const headers: engine_mod.security.ResponseHeaders = .{ .content_type = xhtml };
    try testing.expectError(error.InputTooLarge, engine.navigateHtmlStreamedWithHeaders(page_url, &.{ long[0..2000], long[2000..] }, headers));
    try testing.expectError(error.NodeLimitExceeded, engine.navigateHtmlStreamedWithHeaders(page_url, &.{many}, headers));
    // Entities do not get around them.
    const growing = "<!DOCTYPE a [<!ENTITY b '<c/><c/><c/><c/><c/><c/><c/><c/>'><!ENTITY d '&b;&b;&b;&b;&b;&b;&b;&b;'>]><a>&d;&d;&d;&d;&d;&d;&d;&d;</a>";
    try testing.expectError(error.NodeLimitExceeded, engine.navigateHtmlWithHeaders(page_url, growing, .{ .content_type = "text/xml" }));
    try engine.navigateHtmlWithHeaders(page_url, comptime page("<body>x</body>"), headers);
    try expectJs(&engine, "document.body.textContent", "x");
}

test "script pays for what the entities of a small text stand for" {
    var engine = try openWith(.{ .limits = @as(engine_mod.EngineLimits, .{ .js = .{ .max_instructions = 300_000 } }) }, "<body>", .{ .content_type = null });
    defer engine.deinit();
    _ = try engine.evalJs("const text = '<!DOCTYPE a [<!ENTITY b \"' + 'x'.repeat(2000) + '\"><!ENTITY c \"' + '&b;'.repeat(20) + '\">]><a>' + '&c;'.repeat(20) + '</a>', parse = () => new DOMParser().parseFromString(text, 'text/xml').documentElement.firstChild.length; 1");
    try expectJs(&engine, "parse()", "800000");
    try testing.expectError(error.InstructionLimitExceeded, engine.evalJs("parse(), parse()"));
}

test "script pays for XML that comes to nothing" {
    var limits: engine_mod.EngineLimits = .{};
    limits.js.max_instructions = 300_000;
    limits.dom.max_nodes = 400;
    var engine = try openWith(.{ .limits = limits }, "<body>", .{ .content_type = null });
    defer engine.deinit();
    _ = try engine.evalJs(
        \\const start = '<!DOCTYPE a [<!ENTITY b "' + 'x'.repeat(2000) + '"><!ENTITY c "' + '&b;'.repeat(20) + '">]>';
        \\const forms = [start + '<a b="' + '&c;'.repeat(40) + '"/>', start + '<a>' + '&c;'.repeat(20) + '<i/>'.repeat(500) + '</a>'];
        \\const parse = (text) => { try { return new DOMParser().parseFromString(text, 'text/xml').querySelectorAll('parsererror').length } catch (e) { return 'none' } }; 1
    );
    try expectJs(&engine, "parse(forms[0])", "1");
    try expectJs(&engine, "parse(forms[1])", "none");
    for ([_][]const u8{ "parse(forms[0]), parse(forms[0])", "parse(forms[1]), parse(forms[1])" }) |script| {
        try testing.expectError(error.InstructionLimitExceeded, engine.evalJs(script));
    }
}

test "script pays for markup that gets too long" {
    var limits: engine_mod.EngineLimits = .{};
    limits.js.max_instructions = 6_000_000;
    var engine = try openWith(.{ .limits = limits }, "<body>", .{ .content_type = null });
    defer engine.deinit();
    _ = try engine.evalJs("const uri = 'u'.repeat(1 << 20), holder = document.createElement('a'); for (let i = 0; i < 20; i++) holder.append(document.createElementNS(uri, 'b')); const write = () => { try { return new XMLSerializer().serializeToString(holder).length } catch (e) { return 'none' } }; 1");
    try expectJs(&engine, "write()", "none");
    try testing.expectError(error.InstructionLimitExceeded, engine.evalJs("write(), write()"));
}

test "nothing that a DOCTYPE names is loaded" {
    const text = "<!DOCTYPE html PUBLIC '-//W3C//DTD XHTML 1.1//EN' 'https://site.example/dir/a.dtd' [<!ENTITY % p SYSTEM 'a.pe'>%p;<!ENTITY e SYSTEM 'a.ent'>" ++
        "<!NOTATION n SYSTEM 'a.n'><!ENTITY u SYSTEM 'a.bin' NDATA n>]>" ++ comptime page("<body><p>1&e;2&nbsp;3</p><i:include xmlns:i='http://www.w3.org/2001/XInclude' href='a.xml'/></body>");
    var host: Host = .{};
    defer host.asked.deinit(testing.allocator);
    var engine = try host.open(text, .{ .content_type = xhtml });
    defer engine.deinit();
    try expectJs(&engine, "document.querySelector('p').textContent", "12\u{a0}3");
    try expectJs(&engine, "new DOMParser().parseFromString('<!DOCTYPE a SYSTEM \"a.dtd\" [<!ENTITY e SYSTEM \"a.ent\">]><a>1&e;&f;2</a>', 'text/xml').documentElement.textContent", "12");
    _ = try engine.tickTimers(50);
    try host.expectAsked("");
}

test "a page that is nested too deep says so" {
    for ([_][]const u8{ "<b>", "<b><template>", "<svg xmlns=\"http://www.w3.org/2000/svg\">" }) |tag| {
        var text: std.ArrayList(u8) = .empty;
        defer text.deinit(testing.allocator);
        try text.appendSlice(testing.allocator, "<html xmlns=\"http://www.w3.org/1999/xhtml\"><body>");
        for (0..20_000) |_| try text.appendSlice(testing.allocator, tag);
        var engine = try openWith(.{ .limits = @as(engine_mod.EngineLimits, .{}) }, text.items, .{ .content_type = xhtml });
        defer engine.deinit();
        _ = try engine.ensureLayout();
        try expectJs(&engine, "/Excessive depth/.test(document.querySelector('parsererror').textContent)", "true");
        try expectJs(&engine, "new XMLSerializer().serializeToString(document).length > 700", "true");
    }
}

fn times(comptime text: []const u8, comptime count: usize) []const u8 {
    comptime {
        var out: [text.len * count]u8 = undefined;
        @setEvalBranchQuota(count * 4 + 1000);
        for (0..count) |i| @memcpy(out[i * text.len ..][0..text.len], text);
        const done = out;
        return &done;
    }
}

test "DOMParser and XMLSerializer read and write XML" {
    var engine = try open("<!doctype html><title>t</title>", null);
    defer engine.deinit();
    _ = try engine.evalJs(
        \\const parse = (text, type = 'text/xml') => new DOMParser().parseFromString(text, type), write = (node) => new XMLSerializer().serializeToString(node), round = (text) => write(parse(text));
        \\const thrown = (f) => { try { f(); return 'nothing' } catch (e) { return e.name } };
        \\window.ran = 0; true
    );
    for ([_]struct { []const u8, []const u8 }{
        .{ "['text/xml', 'application/xml', 'application/xhtml+xml', 'image/svg+xml'].map((t) => { const d = parse('<A/>', t); return [d.contentType, d.constructor.name, d.documentElement.tagName, d.URL, d.defaultView] })", "text/xml,XMLDocument,A,https://site.example/dir/page,,application/xml,XMLDocument,A,https://site.example/dir/page,,application/xhtml+xml,XMLDocument,A,https://site.example/dir/page,,image/svg+xml,XMLDocument,A,https://site.example/dir/page," },
        .{ "[parse('').querySelectorAll('parsererror').length, parse('<a>').documentElement.localName, parse('<a>').querySelector('parsererror').namespaceURI, parse('<a/>', 'text/html').contentType]", "1,a,http://www.w3.org/1999/xhtml,text/html" },
        .{ "(() => { const d = parse('<html xmlns=\"http://www.w3.org/1999/xhtml\"><script>ran++</script><img src=\"x\" onerror=\"ran++\"/></html>'); document.body.append(d.documentElement); return [ran, document.body.querySelector('script').text] })()", "0,ran++" },
        .{ "round('<!DOCTYPE a SYSTEM \"b\"><?x y?><a xmlns=\"u\" xmlns:p=\"v\" p:q=\"&lt;&quot;&#10;\">1&amp;<!--c--><p:b/><![CDATA[<]]></a>')", "<!DOCTYPE a SYSTEM \"b\"><?x y?><a xmlns=\"u\" xmlns:p=\"v\" p:q=\"&lt;&quot;&#10;\">1&amp;<!--c--><p:b/><![CDATA[<]]></a>" },
        .{ "[write(document.createElement('br')), write(document.createTextNode('<')), write(document.createDocumentFragment()), write(document.createAttribute('a'))]", "<br xmlns=\"http://www.w3.org/1999/xhtml\" />,&lt;,," },
        .{ "[thrown(() => write()), thrown(() => write({})), thrown(() => XMLSerializer()), thrown(() => XMLSerializer.prototype.serializeToString.call({}, document)), String(new XMLSerializer())]", "TypeError,TypeError,TypeError,TypeError,[object XMLSerializer]" },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        try expectJs(&engine, case[0], case[1]);
    }
}

test "observers hear once of each change that a text of XML makes" {
    var engine = try open(comptime page(
        \\<body><p id="p"><i/>old<b/></p><script><![CDATA[
        \\  const p = document.getElementById('p'), called = (n) => n === null ? '-' : n.nodeName, names = (list) => Array.from(list, called).join('+');
        \\  const watch = (node) => { const o = new MutationObserver(() => {}); o.observe(node, { childList: true, subtree: true }); return o; };
        \\  const lines = (o) => o.takeRecords().map((r) => [called(r.target), names(r.addedNodes), names(r.removedNodes), called(r.previousSibling), called(r.nextSibling)].join(',')).join(' | ');
        \\  const watcher = watch(document), change = (f) => { let failed = ''; try { f() } catch (e) { failed = e.name + ' ' } return failed + lines(watcher) };
        \\]]></script></body>
    ), xhtml);
    defer engine.deinit();
    for ([_][2][]const u8{
        .{ "change(() => { p.innerHTML = '<U a=\"1\"><s/></U>new<!--c--><?q r?>' })", "p,U+#text+#comment+q,i+#text+b,-,-" },
        .{ "change(() => { p.firstChild.outerHTML = '<x/><y/>' })", "p,x+y,U,-,#text" },
        .{ "change(() => p.insertAdjacentHTML('beforeend', '<z/>tail'))", "p,z+#text,,q,-" },
        .{ "change(() => p.lastChild.previousSibling.insertAdjacentHTML('beforebegin', '<v/>'))", "p,v,,q,z" },
        .{ "change(() => { p.querySelector('v').outerHTML = '' })", "p,,v,q,z" },
        // What is not well-formed changes nothing.
        .{ "change(() => { p.innerHTML = '<a>' })", "SyntaxError " },
        .{ "change(() => { p.innerHTML = '' })", "p,,x+y+#text+#comment+q+z+#text,-,-" },
        .{ "change(() => { p.innerHTML = '' })", "" },
        // Parsing a document is no change of it, and later ones are.
        .{ "change(() => { globalThis.other = new DOMParser().parseFromString('<r><c/></r>', 'text/xml') })", "" },
        .{ "globalThis.theirs = watch(other); other.documentElement.innerHTML = '<d/>'; lines(theirs) + ' / ' + lines(watcher)", "r,d,c,-,- / " },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        try testing.expectEqualStrings(case[1], (try engine.evalJs(case[0])).string.bytes);
    }
}

test "nobody writes into a document of XML" {
    const attempts =
        \\var tried = (d) => ['open', 'write', 'writeln', 'close'].map((name) => { try { d[name]('\x3cb>new\x3c/b>'); return 'none' } catch (e) { return e.name + (e instanceof DOMException) } }).join();
    ;
    const refused = "InvalidStateErrortrue,InvalidStateErrortrue,InvalidStateErrortrue,InvalidStateErrortrue";
    // While it is parsed, after it was loaded, and when it is not well-formed.
    for ([_][2][]const u8{
        .{ comptime page("<body><script>" ++ attempts ++ " var early = tried(document)</script><p>a</p></body>"), xhtml },
        .{ "<svg xmlns=\"http://www.w3.org/2000/svg\"><script>" ++ attempts ++ " var early = tried(document)</script><g/></svg>", "image/svg+xml" },
        .{ comptime page("<body><script>" ++ attempts ++ " var early = tried(document)</script><p>a</body>"), xhtml },
    }) |case| {
        var engine = try open(case[0], case[1]);
        defer engine.deinit();
        const before = "document.documentElement.outerHTML";
        try expectJs(&engine, "(globalThis.kept = " ++ before ++ ", document.querySelectorAll('b').length)", "0");
        try expectJs(&engine, "[early, tried(document), " ++ before ++ " === kept, document.readyState]", refused ++ "," ++ refused ++ ",true,complete");
        try expectJs(&engine, "tried(new DOMParser().parseFromString('<a/>', 'text/xml'))", refused);
        try expectJs(&engine, "tried(new DOMParser().parseFromString('<a/>', 'text/html'))", "none,none,none,none");
    }
}

test "slots of an XHTML page show what script gives them" {
    var engine = try open(comptime page("<body><div id=\"h\">text<b id=\"b\" style=\"display:block;height:10px\"/></div></body>"), xhtml);
    defer engine.deinit();
    try expectJs(&engine, "(() => { root = h.attachShadow({ mode: 'open', slotAssignment: 'manual' }); s = root.appendChild(document.createElement('slot')); return [h.offsetHeight, b.offsetHeight] })()", "0,0");
    try expectJs(&engine, "(s.assign(b), [h.offsetHeight, b.offsetHeight])", "10,10");
    try expectJs(&engine, "(s.assign(h.firstChild), [h.offsetHeight > 10, b.offsetHeight])", "true,0");
}

test "slots of an XHTML page show what script gives them in that order" {
    const order = @import("shadow_trees.zig").assigned_order;
    var engine = try open(comptime page("<head/><body><div id=\"host\"/></body>"), xhtml);
    defer engine.deinit();
    _ = try engine.evalJs(order.script);
    for (order.cases) |case| try @import("input_support.zig").expectJs(&engine, case[0], case[1]);
}
