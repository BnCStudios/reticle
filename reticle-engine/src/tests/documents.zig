//! Documents that script makes, which have no window, and the contents of templates.

const std = @import("std");
const engine_mod = @import("engine");

const BrowserEngine = engine_mod.BrowserEngine;
const testing = std.testing;

const page_url = "https://site.example/a/b?q=1#here";

fn open(html: []const u8, stress: bool) !BrowserEngine {
    var limits: engine_mod.EngineLimits = .{};
    limits.js.heap.stress = stress;
    var engine = try BrowserEngine.init(testing.allocator, .{ .limits = limits });
    errdefer engine.deinit();
    try engine.navigateHtml(page_url, html);
    _ = try engine.tickTimers(50);
    return engine;
}

const helpers =
    \\<script>
    \\const thrown = (f) => { try { f(); return 'nothing' } catch (e) { return e.name + (e instanceof DOMException ? ' DOM' : '') } };
    \\const made = (title) => document.implementation.createHTMLDocument(title);
    \\const parsed = (text) => new DOMParser().parseFromString(text, 'text/html');
    \\const click = (node) => node.dispatchEvent(new Event('click', { bubbles: true }));
    \\const xml = (ns = null, name = '') => document.implementation.createDocument(ns, name);
    \\</script>
;

/// Each script runs in a page of its own and leaves its answer in `out`, with and without a
/// collection wherever there can be one.
fn expectAll(cases: []const struct { []const u8, []const u8 }) !void {
    var failed = false;
    for ([_]bool{ false, true }) |stress| for (cases) |case| {
        const script, const expected = case;
        const html = try std.mem.concat(testing.allocator, u8, &.{ "<!doctype html>" ++ helpers ++ "<body><script>", script, "</script>" });
        defer testing.allocator.free(html);
        var engine = try open(html, stress);
        defer engine.deinit();
        const result = try engine.evalJs("String(window.out)");
        if (std.mem.eql(u8, result.string.bytes, expected)) continue;
        std.debug.print("{s}\n  expected {s}\n  got      {s}\n", .{ script, expected, result.string.bytes });
        for (0..engine.state.console.len()) |i| std.debug.print("  console  {s}\n", .{engine.state.console.get(i).?.message});
        failed = true;
    };
    try testing.expect(!failed);
}

test "createHTMLDocument makes a whole document without a window" {
    try expectAll(&.{
        .{ "const d = made('a <b>'); out = d.documentElement.outerHTML + d.doctype.name + d.childNodes.length", "<html><head><title>a &lt;b&gt;</title></head><body></body></html>html2" },
        .{ "out = [made().head.childNodes.length, made(undefined).head.childNodes.length, made('').head.firstChild.childNodes.length, made(null).title].join()", "0,0,1,null" },
        .{ "const d = made(); out = [d.URL, d.documentURI, d.baseURI, d.contentType, d.characterSet, d.compatMode, d.readyState, d.defaultView, d.location, d.currentScript, d.hidden, d.visibilityState, d.hasFocus(), d.scrollingElement, d.elementFromPoint(1, 1), d.elementsFromPoint(1, 1).length, d.activeElement === d.body].join()", "about:blank,about:blank,about:blank,text/html,UTF-8,CSS1Compat,complete,,,,true,hidden,false,,,0,true" },
        .{ "const d = made(); d.location = '/x'; document.cookie = 'a=1'; d.cookie = 'b=2'; out = [location.pathname, d.cookie, document.cookie, thrown(() => { d.domain = document.domain })].join()", "/a/b,,a=1,SecurityError DOM" },
        .{ "const d = made(); out = [d instanceof HTMLDocument, d instanceof XMLDocument, d.implementation === d.implementation, d.implementation !== document.implementation, d.forms === d.forms, d.forms !== document.forms, d.scripts.length, d.body.isConnected, d.getRootNode() === d, d.ownerDocument].join()", "true,false,true,true,true,true,0,true,true," },
    });
}

test "a page of HTML is a document of HTML" {
    try expectAll(&.{
        .{ "const d = document; out = [d.contentType, d.compatMode, d.constructor.name, Object.prototype.toString.call(d)].join()", "text/html,CSS1Compat,HTMLDocument,[object HTMLDocument]" },
        .{ "const e = document.createElement('DIV'); e.setAttribute('ID', 'a'); out = [e.localName, e.tagName, e.id, e.namespaceURI].join()", "div,DIV,a,http://www.w3.org/1999/xhtml" },
        .{ "const c = document.cloneNode(); out = [c.contentType, c.constructor.name, c.createElement('B').localName].join()", "text/html,HTMLDocument,b" },
        .{ "const o = document.createElement('template').content.ownerDocument; out = [o.contentType, o.constructor.name, o === document].join()", "text/html,HTMLDocument,false" },
        .{ "out = [new Document().constructor.name, new Document().contentType, xml().constructor.name].join()", "Document,application/xml,XMLDocument" },
    });
    var engine = try open("<body>", false);
    defer engine.deinit();
    try testing.expectEqualStrings("BackCompat", (try engine.evalJs("document.compatMode")).string.bytes);
    try testing.expectEqualStrings("<p>x<table></table></p>", (try engine.evalJs("document.body.innerHTML = '<p>x<table>'; document.body.innerHTML")).string.bytes);
}

test "a fragment follows its document's mode even when the doctype changes" {
    try expectAll(&.{
        .{ "const d = parsed('<!DOCTYPE html PUBLIC \"-//W3C//DTD HTML 3.2//EN\">'); d.body.innerHTML = '<p>x<table>'; out = [d.compatMode, d.cloneNode().compatMode, d.body.innerHTML].join()", "BackCompat,BackCompat,<p>x<table></table></p>" },
        .{ "document.doctype.remove(); const e = document.createElement('div'); e.innerHTML = '<p>x<table>'; out = [document.compatMode, e.innerHTML].join()", "CSS1Compat,<p>x</p><table></table>" },
    });
}

test "a frameset is the body of its page, as in Chrome" {
    const said = "const d = document; String([d.compatMode, d.body.tagName, d.scrollingElement && d.scrollingElement.tagName, typeof onresize, d.body.offsetWidth > 0, [...d.documentElement.children].map((e) => e.nodeName).join('+')])";
    for ([_][2][]const u8{
        .{ "<frameset onresize='1' cols='50,*'><frame><frame></frameset>", "BackCompat,FRAMESET,,function,true,HEAD+FRAMESET" },
        .{ "<frameset><frame></frameset><body><p>x", "BackCompat,FRAMESET,,object,true,HEAD+FRAMESET" },
        .{ "x<frameset><frame></frameset>", "BackCompat,BODY,BODY,object,true,HEAD+BODY" },
        .{ "<body><frameset><frame></frameset>", "BackCompat,BODY,BODY,object,true,HEAD+BODY" },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        var engine = try BrowserEngine.init(testing.allocator, .{});
        defer engine.deinit();
        try engine.navigateHtml("https://site.example/", case[0]);
        try testing.expectEqualStrings(case[1], (try engine.evalJs(said)).string.bytes);
    }
}

test "createDocument makes a document of XML" {
    try expectAll(&.{
        .{ "const d = xml('urn:x', 'a:B'); out = [d instanceof XMLDocument, d.contentType, d.compatMode, d.documentElement.localName, d.documentElement.prefix, d.documentElement.namespaceURI, d.documentElement.ownerDocument === d, d.body, d.head, d.title === ''].join()", "true,application/xml,CSS1Compat,B,a,urn:x,true,,,true" },
        .{ "out = [xml('http://www.w3.org/1999/xhtml', 'html').contentType, xml('http://www.w3.org/2000/svg', 'svg').contentType, xml().documentElement].join()", "application/xhtml+xml,image/svg+xml," },
        .{ "const t = document.implementation.createDocumentType('q', '', ''), d = document.implementation.createDocument(null, 'x', t); out = [d.doctype === t, t.ownerDocument === d, thrown(() => document.implementation.createDocument(null, 'x', document.body)), thrown(() => document.implementation.createDocument(null)), thrown(() => xml(null, '1')), thrown(() => xml(null, 'a:b'))].join()", "true,true,TypeError,TypeError,InvalidCharacterError DOM,NamespaceError DOM" },
        .{ "const d = xml('http://www.w3.org/1999/xhtml', 'html'), e = d.createElement('DIV'), n = xml().createElement('DIV'); e.setAttribute('ID', 1); out = [e.tagName, e.namespaceURI === n.namespaceURI, n.namespaceURI, e.getAttributeNames(), e.id, d.createAttribute('A').name, d.createAttribute('A').ownerDocument === d].join()", "DIV,false,,ID,,A,true" },
        .{ "const d = xml('http://www.w3.org/1999/xhtml', 'html'); d.documentElement.append(d.createElement('p'), d.createElement('P')); const n = [d.getElementsByTagName('p').length, d.getElementsByTagName('P').length, d.documentElement.firstChild.tagName]; document.body.append(d.documentElement); out = n.concat(document.getElementsByTagName('P').length, document.body.lastChild.firstChild.tagName).join()", "1,1,p,1,P" },
        .{ "const e = xml('http://www.w3.org/1999/xhtml', 'html').documentElement; out = [e.innerHTML, thrown(() => { e.innerHTML = '<b>' }), thrown(() => { e.outerHTML = '<b>' }), thrown(() => e.insertAdjacentHTML('beforeend', '<b>')), e.getHTML()].join()", ",SyntaxError DOM,nothing,SyntaxError DOM," },
    });
}

test "CDATA sections and processing instructions" {
    try expectAll(&.{
        .{ "const c = xml().createCDATASection('a<'); out = [c.nodeType, c.nodeName, c.nodeValue, c.data, c.length, c.constructor.name, c instanceof Text, c instanceof CharacterData, c.ownerDocument.contentType].join()", "4,#cdata-section,a<,a<,2,CDATASection,true,true,application/xml" },
        .{ "const p = document.createProcessingInstruction('a:b', 'c'); p.data += 'd'; out = [p.nodeType, p.nodeName, p.target, p.nodeValue, p.textContent, p.constructor.name, p instanceof CharacterData, p.ownerDocument === document].join()", "7,a:b,a:b,cd,cd,ProcessingInstruction,true,true" },
        .{ "out = [thrown(() => document.createCDATASection('a')), thrown(() => xml().createCDATASection(']]>')), thrown(() => document.createProcessingInstruction('1', '')), thrown(() => document.createProcessingInstruction('', '')), thrown(() => document.createProcessingInstruction('a', '?>')), thrown(() => new CDATASection()), thrown(() => new ProcessingInstruction())].join()", "NotSupportedError DOM,InvalidCharacterError DOM,InvalidCharacterError DOM,InvalidCharacterError DOM,InvalidCharacterError DOM,TypeError,TypeError" },
        .{ "const d = xml(null, 'x'), e = d.documentElement; e.append('a', '', d.createCDATASection('b'), d.createCDATASection(''), d.createTextNode('c'), 'd', d.createProcessingInstruction('t', 'u')); e.normalize(); out = [...e.childNodes].map((n) => n.nodeType + n.nodeValue).concat(e.textContent, e.firstChild.wholeText).join()", "3a,4b,4,3cd,7u,abcd,abcd" },
        .{ "const d = xml(), c = d.createCDATASection('abc'), r = c.splitText(1); const p = d.createProcessingInstruction('t', 'u'); out = [r.nodeType, r.data, c.nodeType, c.data, c.cloneNode().nodeType, document.importNode(c).nodeType, document.importNode(p).target, p.isEqualNode(p.cloneNode()), p.isEqualNode(d.createProcessingInstruction('u', 'u')), c.isEqualNode(d.createTextNode('a'))].join()", "4,bc,4,a,4,4,t,true,false,false" },
        .{ "const d = xml(null, 'x'), e = document.createElement('div'); d.insertBefore(d.createProcessingInstruction('t', 'u'), d.firstChild); e.append(d.createCDATASection('<&'), d.firstChild); out = [d.childNodes.length, thrown(() => d.append(d.createCDATASection('a'))), e.innerHTML, e.outerHTML].join()", "1,HierarchyRequestError DOM,&lt;&amp;<?t u?>,<div>&lt;&amp;<?t u?></div>" },
    });
}

test "processing instructions serialize alike in JavaScript and DevTools" {
    for ([_]bool{ false, true }) |stress| {
        var engine = try open("<!doctype html><div id=p><?t u<&?><?empty?></div>", stress);
        defer engine.deinit();
        const inner = "<?t u<&?><?empty ?>";
        const outer = "<div id=\"p\">" ++ inner ++ "</div>";
        try testing.expectEqualStrings(inner, (try engine.evalJs("document.getElementById('p').innerHTML")).string.bytes);
        try testing.expectEqualStrings(outer, (try engine.evalJs("document.getElementById('p').outerHTML")).string.bytes);

        const request = try std.fmt.allocPrint(testing.allocator, "{{\"id\":1,\"method\":\"DOM.getOuterHTML\",\"params\":{{\"nodeId\":{d}}}}}", .{engine.state.devtools.numberOf(engine.dom().getElementById("p").?)});
        defer testing.allocator.free(request);
        const response = try engine.devtoolsDispatch(testing.allocator, request);
        defer testing.allocator.free(response);
        const parsed = try std.json.parseFromSlice(std.json.Value, testing.allocator, response, .{});
        defer parsed.deinit();
        try testing.expectEqualStrings(outer, parsed.value.object.get("result").?.object.get("outerHTML").?.string);
    }
}

test "new Document() is empty and no more than a document" {
    try expectAll(&.{
        .{ "const d = new Document(); out = [Object.getPrototypeOf(d) === Document.prototype, d.childNodes.length, d.URL, d.contentType, d.location, d.createElement('A').localName, d.createElement('a').namespaceURI, thrown(() => Document()), thrown(() => new HTMLDocument()), thrown(() => new XMLDocument())].join()", "true,0,about:blank,application/xml,,A,,TypeError,TypeError,TypeError" },
        .{ "class D extends Document {} const d = new D(), e = d.appendChild(d.createElement('x')); out = [d instanceof D, e.ownerDocument === d, d.firstChild === e, d.cloneNode() instanceof D, Object.getPrototypeOf(d.cloneNode()) === Document.prototype].join()", "true,true,true,false,true" },
    });
}

test "DOMParser parses HTML where no script runs and nothing loads" {
    try expectAll(&.{
        .{ "window.ran = 0; const d = parsed('<!doctype html><title> a  b </title><p onclick=\"ran++\">1</p><script>ran++<\\/script><img src=x onerror=\"ran++\"><noscript><i>2</i></noscript>'); click(d.querySelector('p')); d.body.append(d.createElement('script')); d.body.lastChild.text = 'ran++'; setTimeout(() => { out = [ran, d.title, d.URL, d.baseURI, d.compatMode, d.scripts.length, d.querySelector('i').textContent, d.querySelector('noscript').innerHTML, d.querySelector('p').onclick].join() }, 9)", "0,a b,https://site.example/a/b?q=1#here,https://site.example/a/b?q=1#here,CSS1Compat,2,2,<i>2</i>," },
        .{ "let events = 0; const count = (e) => { for (const t of ['load', 'error']) e.addEventListener(t, () => events++); return e }, d = parsed('<img src=x><link rel=stylesheet href=y>'); d.querySelectorAll('img, link').forEach(count); d.body.append(Object.assign(count(d.createElement('img')), { src: 'z' })); setTimeout(() => { const before = events; document.body.append(d.querySelector('img')); setTimeout(() => { out = [before, events].join() }, 9) }, 9)", "0,1" },
        .{ "const d = parsed('<div><template shadowrootmode=open>1</template></div>'), u = Document.parseHTMLUnsafe('<div><template shadowrootmode=open>1</template></div>'); out = [d.querySelector('div').shadowRoot, d.querySelector('template').shadowRootMode, u.querySelector('div').shadowRoot.innerHTML, u.URL, d.compatMode].join()", ",open,1,about:blank,BackCompat" },
        .{ "const p = new DOMParser(); out = ['text/xml', 'application/xml', 'application/xhtml+xml', 'image/svg+xml', 'text/plain', 'TEXT/HTML'].map((t) => thrown(() => p.parseFromString('<a/>', t))).concat(thrown(() => p.parseFromString('')), thrown(() => DOMParser()), thrown(() => p.parseFromString.call({}, '', 'text/html'))).join()", "nothing,nothing,nothing,nothing,TypeError,TypeError,TypeError,TypeError,TypeError" },
        .{ "const d = parsed('<base href=\"https://x.example/y/\"><a href=z>1</a><style>p { color: red }</style><form id=f><input name=n></form><input form=f>'); const a = d.querySelector('a'); out = [d.baseURI, d.querySelector('style').sheet.cssRules.length, d.styleSheets.length, d.forms.f === d.querySelector('form'), document.forms.length].join()", "https://x.example/y/,1,1,true,0" },
    });
}

test "nodes change their document when they are inserted, adopted or imported" {
    try expectAll(&.{
        .{ "const d = made(), e = document.createElement('p'); e.innerHTML = '<b>1</b>'; e.x = 5; const b = e.firstChild; d.body.append(e); const n = [e.ownerDocument === d, b.ownerDocument === d, d.body.firstChild.x, e.isConnected]; e.remove(); n.push(e.ownerDocument === d, e.isConnected); document.body.append(e); out = n.concat(b.ownerDocument === document).join()", "true,true,5,true,true,false,true" },
        .{ "const d = made(), e = document.body.appendChild(document.createElement('p')); out = [d.adoptNode(e) === e, e.parentNode, e.ownerDocument === d, thrown(() => d.adoptNode(document)), d.adoptNode(document.implementation.createDocumentType('a', '', '')).ownerDocument === d].join()", "true,,true,NotSupportedError DOM,true" },
        .{ "const d = made(); d.body.innerHTML = '<p a=1>1<i>2</i></p>'; const p = d.body.firstChild, c = document.importNode(p), e = document.importNode(p, true); out = [c.outerHTML, e.outerHTML, e.firstChild.ownerDocument === document, p.ownerDocument === d, p.cloneNode(true).lastChild.ownerDocument === d, thrown(() => document.importNode(d))].join()", "<p a=\"1\"></p>,<p a=\"1\">1<i>2</i></p>,true,true,true,NotSupportedError DOM" },
        .{ "const d = made(), e = document.createElement('p'); e.id = 'x'; const a = e.getAttributeNode('id'), i = d.importNode(a, true); const n = [i.value, i.ownerDocument === d, a.ownerElement === e]; d.adoptNode(a); out = n.concat(a.ownerDocument === d, a.ownerElement, e.id === '', a.value).join()", "x,true,true,true,,true,x" },
        .{ "const d = made(), h = d.body.appendChild(d.createElement('div')), s = h.attachShadow({ mode: 'open' }); s.innerHTML = '<i></i>'; const n = [s.ownerDocument === d, s.firstChild.ownerDocument === d]; document.body.append(h); out = n.concat(s.ownerDocument === document, s.firstChild.ownerDocument === document, s.firstChild.isConnected).join()", "true,true,true,true,true" },
        .{ "const d = made('t'); d.x = 1; const c = d.cloneNode(true), s = d.cloneNode(); out = [c !== d, c.x, c.title, c.body.ownerDocument === c, s.childNodes.length, s.contentType, c instanceof HTMLDocument, document.cloneNode(true).URL, document.cloneNode(true).location].join()", "true,,t,true,0,text/html,true,https://site.example/a/b?q=1#here," },
    });
}

test "a template keeps its content in a document of its own" {
    try expectAll(&.{
        .{ "document.body.innerHTML = '<template><p>1</p><script>x<\\/script></template>'; const t = document.body.firstChild, c = t.content; c.y = 1; out = [t.childNodes.length, c instanceof DocumentFragment, c === t.content, t.content.y, c.ownerDocument !== document, c.ownerDocument.defaultView, c.firstChild.ownerDocument === c.ownerDocument, c.ownerDocument === document.createElement('template').content.ownerDocument, t.innerHTML, c.firstChild.isConnected, c.parentNode].join()", "0,true,true,1,true,,true,true,<p>1</p><script>x</script>,false," },
        .{ "const t = document.createElement('template'); t.innerHTML = '<td>1</td><template><b>2</b></template>'; const c = t.cloneNode(true), n = t.content.lastChild; out = [c.innerHTML, c.content !== t.content, n.content.ownerDocument === t.content.ownerDocument, t.cloneNode().innerHTML === '', t.outerHTML.length, thrown(() => t.content.append(t)), thrown(() => n.content.append(t))].join()", "<td>1</td><template><b>2</b></template>,true,true,true,60,HierarchyRequestError DOM,HierarchyRequestError DOM" },
        .{ "window.ran = 0; document.body.innerHTML = '<template><img src=x onerror=\"ran++\"></template>'; const t = document.querySelector('template'); t.content.append(Object.assign(document.createElement('script'), { text: 'ran++' })); setTimeout(() => { const before = ran; document.body.append(t.content.lastChild); out = [before, ran, t.content.childNodes.length].join() }, 9)", "0,1,1" },
        .{ "const f = document.createElement('template').content, d = made(); const own = f.ownerDocument; f.append('1'); document.body.append(f); const n = [f.ownerDocument === own, f.childNodes.length]; f.append('2'); out = n.concat(document.adoptNode(f) === f, f.ownerDocument === document, f.firstChild.ownerDocument === document).join()", "true,0,true,true,true" },
        .{ "const d = made(), t = d.createElement('template'); t.innerHTML = '<p>'; const own = t.content.ownerDocument; const n = [own !== d, own.contentType, xml('http://www.w3.org/1999/xhtml', 'html').createElement('template').content.ownerDocument instanceof XMLDocument]; document.body.append(t); out = n.concat(t.content.ownerDocument !== own, t.content.firstChild.ownerDocument === t.content.ownerDocument, t.content.ownerDocument.createElement('template').content.ownerDocument === t.content.ownerDocument).join()", "true,text/html,true,true,true,true" },
    });
    var engine = try open("<!doctype html><template id=t><p id=p>1</p><script>window.ran = 1</script><style>* { color: red }</style></template><script>const t = document.getElementById('t'); window.out = [document.getElementById('p'), t.childNodes.length, t.content.childNodes.length, document.scripts.length, document.styleSheets.length, document.querySelector('p'), t.content.querySelector('p').textContent, window.ran].join()</script>", true);
    defer engine.deinit();
    try testing.expectEqualStrings(",0,3,1,0,,1,", (try engine.evalJs("out")).string.bytes);
}

test "what script gave a document stays as long as a node of it" {
    const collect = "for (let i = 0; i < 40; i++) document.createElement('p').remove();";
    try expectAll(&.{
        .{ "let p = made().body; p.ownerDocument.x = 1; p.ownerDocument.forms.y = 2; p.ownerDocument.addEventListener('z', () => { p.ownerDocument.x++ }); p = p.appendChild(document.createElement('p')); " ++ collect ++ " p.dispatchEvent(new Event('z', { bubbles: true })); out = [p.ownerDocument.x, p.ownerDocument.forms.y].join()", "2,2" },
        .{ "let p = made().createElement('p'); p.ownerDocument.x = 1; p.ownerDocument.body.y = 2; " ++ collect ++ " out = [p.ownerDocument.x, p.ownerDocument.body.y, p.isConnected].join()", "1,2,false" },
        .{ "document.createElement('template').content.ownerDocument.x = 1; " ++ collect ++ " out = document.createElement('template').content.ownerDocument.x", "1" },
        .{ "let c = document.createElement('template').content; c.append(document.createElement('p')); c.firstChild.x = 1; let p = c.firstChild; c.y = 2; c = null; " ++ collect ++ " out = [p.x, p.parentNode.y].join()", "1,2" },
        .{ "let t = document.createElement('template'); t.content.x = 1; t.x = 2; let c = t.content; t = null; " ++ collect ++ " t = document.createElement('div'); t.append(c); out = c.x", "1" },
        .{ "let a = made().createAttribute('q'); a.ownerDocument.x = 1; " ++ collect ++ " out = a.ownerDocument.x", "1" },
        .{ "let i = made('t').implementation; " ++ collect ++ " const d = i.createDocumentType('q', '', '').ownerDocument; out = d.title", "t" },
    });
}

test "handlers of a body in another document are not those of the window" {
    try expectAll(&.{
        .{ "const d = made(); d.body.setAttribute('onload', 'out = 1'); d.body.onresize = () => {}; d.body.onclick = () => { window.clicked = 1 }; click(d.body); const e = parsed('<body onload=\"out = 2\" onhashchange=\"\">'); out = [window.onload, window.onresize, d.body.onresize, d.body.onload, e.body.onhashchange, window.clicked].join()", ",,,,,1" },
        .{ "const d = made(); let n = 0; d.onclick = function (e) { n += this === d && e.target === d.body }; d.addEventListener('click', () => n++); addEventListener('click', () => { n += 100 }); click(d.body); out = [n, d.onclick !== null, document.onclick].join()", "2,true," },
    });
}

test "each document has a title, a body and a direction of its own" {
    try expectAll(&.{
        .{ "document.title = ' a\\n b '; const d = made(); d.title = ' c '; out = [document.title, d.title, d.head.innerHTML, d.head.firstChild.namespaceURI === d.body.namespaceURI].join('|')", "a b|c|<title> c </title>|true" },
        .{ "const d = xml('http://www.w3.org/2000/svg', 'svg'); d.title = 'a'; d.title = 'b'; const e = xml(null, 'x'); e.title = 'c'; const m = made(); m.head.remove(); m.title = 'd'; out = [d.title, d.documentElement.childNodes.length, d.documentElement.firstChild.namespaceURI, e.title, m.title].join('|')", "b|1|http://www.w3.org/2000/svg||" },
        .{ "const d = xml(null, 'foo'); d.documentElement.append(document.createElementNS('http://www.w3.org/1999/xhtml', 'h:title')); d.title = 'c'; out = [d.title, d.documentElement.firstChild.childNodes.length].join()", ",0" },
        .{ "const d = made(), b = document.body, n = d.createElement('body'); n.id = 'n'; d.body = n; d.dir = 'rtl'; out = [d.body === n, document.body === b, d.dir, document.dir, d.documentElement.lastChild.id, thrown(() => { d.body = d.createElement('p') }), thrown(() => { new Document().body = n })].join()", "true,true,rtl,,n,HierarchyRequestError DOM,HierarchyRequestError DOM" },
        .{ "const d = made(), s = new CSSStyleSheet(); d.adoptedStyleSheets = []; out = [thrown(() => { d.adoptedStyleSheets = [s] }), d.adoptedStyleSheets.length].join()", "NotAllowedError DOM,0" },
    });
}

test "setHTMLUnsafe makes shadow roots and runs no scripts" {
    try expectAll(&.{
        .{ "const html = '<div><template shadowrootmode=open><b>1</b></template></div><script>window.ran = 1<\\/script>'; document.body.setHTMLUnsafe(html); const n = [document.body.firstChild.shadowRoot.innerHTML, window.ran]; document.body.innerHTML = html; const d = document.createElement('div'); d.attachShadow({ mode: 'open' }).setHTMLUnsafe('<i>'); out = n.concat(document.body.firstChild.shadowRoot, d.shadowRoot.innerHTML).join()", "<b>1</b>,,,<i></i>" },
    });
}

test "a page can fill the memory of its nodes with documents and go on" {
    var limits: engine_mod.EngineLimits = .{};
    limits.dom.max_nodes = 500;
    var engine = try BrowserEngine.init(testing.allocator, .{ .limits = limits });
    defer engine.deinit();
    try engine.navigateHtml(page_url, "<!doctype html><body>");
    _ = try engine.evalJs("let n = 0; for (let i = 0; i < 400; i++) { const d = document.implementation.createHTMLDocument('t'); n += d.title.length }");
    try testing.expect(std.meta.isError(engine.evalJs("const all = []; while (true) all.push(new Document())")));
    _ = try engine.evalJs("all.length = 0");
    engine.state.js.inner.heap.hurry();
    try testing.expectEqualStrings("t", (try engine.evalJs("document.implementation.createHTMLDocument('t').title")).string.bytes);
}

test "an omitted namespace or text is none" {
    try expectAll(&.{
        .{ "const create = (ns, name) => document.implementation.createDocument(ns, name), d = create(undefined, 'f'), e = document.createElementNS(undefined, 'f'); out = [d.documentElement.namespaceURI, e.namespaceURI, thrown(() => create(undefined, 'a:b')), create(null, undefined).documentElement.localName].join()", ",,NamespaceError DOM,undefined" },
        .{ "const p = document.createElement('p'), t = new Text('x'), a = document.createAttribute('a'); p.textContent = 'x'; p.textContent = undefined; t.nodeValue = undefined; a.value = 'x'; a.nodeValue = undefined; out = [p.childNodes.length, t.data.length, a.value.length].join(); p.innerHTML = undefined; out += p.textContent", "0,0,0undefined" },
    });
}

test "the place of a new node is checked before its kind" {
    try expectAll(&.{
        .{ "const p = document.createElement('p'), other = document.createElement('i'), d = made(); out = [thrown(() => p.insertBefore(d, other)), thrown(() => p.replaceChild(d, other)), thrown(() => d.insertBefore(new Text('x'), other)), thrown(() => p.insertBefore(p, other)), thrown(() => p.insertBefore(d, null))].join()", "NotFoundError DOM,NotFoundError DOM,NotFoundError DOM,HierarchyRequestError DOM,HierarchyRequestError DOM" },
        .{ "const host = document.createElement('div'), root = host.attachShadow({ mode: 'open' }), old = document.createElement('u'); root.innerHTML = '<b>1</b><i>2</i>'; document.body.append(old); document.body.replaceChild(root, old); out = document.body.innerHTML.endsWith('<b>1</b><i>2</i>') + root.innerHTML + thrown(() => root.append(host)); root.append(document.querySelector('b')); document.body.append(root); out += root.childNodes.length + document.body.lastChild.localName", "trueHierarchyRequestError DOM0b" },
    });
}
