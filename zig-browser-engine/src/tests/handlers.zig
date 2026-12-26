//! Event handlers as attributes and properties, `new EventTarget()`, `window.event` and the `error`
//! event of the window. What is expected is what HTML and DOM say.

const std = @import("std");
const engine_mod = @import("engine");

const BrowserEngine = engine_mod.BrowserEngine;
const testing = std.testing;

const Case = struct { []const u8, []const u8 };

fn openPage(limits: engine_mod.EngineLimits, html: []const u8) !BrowserEngine {
    var engine = try BrowserEngine.init(testing.allocator, .{ .viewport_width = 200, .viewport_height = 100, .limits = limits });
    errdefer engine.deinit();
    try engine.navigateHtml("https://site.example/a", html);
    return engine;
}

fn matches(limits: engine_mod.EngineLimits, html: []const u8, expected: []const u8) !bool {
    var engine = try openPage(limits, html);
    defer engine.deinit();
    const result = try engine.evalJs("String(window.out)");
    if (std.mem.eql(u8, result.string.bytes, expected)) return true;
    std.debug.print("{s}\n  expected {s}\n  got      {s}\n", .{ html, expected, result.string.bytes });
    const ring = engine.consoleRing();
    for (0..ring.len()) |i| std.debug.print("  console  {s}\n", .{ring.get(i).?.message});
    return false;
}

/// Runs each script on a page of its own, also with a collection wherever there can be one.
fn expectAll(cases: []const Case) !void {
    var failed = false;
    for (cases) |case| {
        const html = try std.fmt.allocPrint(testing.allocator, "<!doctype html><body><p id=p></p>{s} const log = []; {s}</script></body>", .{ helpers, case[0] });
        defer testing.allocator.free(html);
        if (!try matches(.{}, html, case[1])) failed = true;
        if (!try matches(.{ .js = .{ .heap = .{ .stress = true } } }, html, case[1])) failed = true;
    }
    try testing.expect(!failed);
}

/// Gives scripts the elements with an id, and `click`.
const helpers = "<script>for (const own of document.querySelectorAll('[id]')) window[own.id] = own;" ++
    "function click(target) { return target.dispatchEvent(new Event('click', { bubbles: true, cancelable: true })); }";

/// The same for whole pages, whose scripts have the `helpers`.
fn expectPages(cases: []const Case) !void {
    var failed = false;
    for (cases) |case| {
        const html = try std.mem.replaceOwned(u8, testing.allocator, case[0], "<script>", helpers);
        defer testing.allocator.free(html);
        if (!try matches(.{}, html, case[1])) failed = true;
        if (!try matches(.{ .js = .{ .heap = .{ .stress = true } } }, html, case[1])) failed = true;
    }
    try testing.expect(!failed);
}

test "handlers in the markup run with the event, their element and its form in reach" {
    try expectPages(&.{
        .{ "<body><p id=p onclick=\"out = [event.type, this.id, id, nodeName, arguments.length].join()\"></p><script>click(p)</script>", "click,p,p,P,1" },
        .{ "<body><p id=p onclick=\"out = event === window.event\"></p><script>click(p)</script>", "true" },
        .{ "<body><form id=f><input id=i onclick=\"out = [word, id, URL === document.URL].join()\"></form><script>f.word = 'of form'; document.word = 'of document'; f.id = 'g'; click(i)</script>", "of form,i,true" },
        .{ "<body><form id=f><p id=p onclick=\"out = word\"></p></form><script>f.word = 'of form'; var word = 'of window'; click(p)</script>", "of window" },
        .{ "<body><form id=f></form><button id=b form=f type=button onclick=\"out = word\"></button><script>f.word = 'of form'; click(b)</script>", "of form" },
        .{ "<body><p id=p onclick=\"word = 'new'\"></p><script>p.word = 'old'; click(p); out = [p.word, typeof word].join()</script>", "new,undefined" },
        .{ "<body><p id=p onclick=\"out = 1 // </p>\n\"></p><script>click(p)</script>", "1" },
        .{ "<body><p id=p ONCLICK=\"out = 'heard'\"></p><script>p.dispatchEvent(new Event('click'))</script>", "heard" },
        .{ "<body><p id=p onclick=\"var a = 1; function g() { return a; } out = g()\"></p><script>click(p); out += typeof a</script>", "1undefined" },
        .{ "<body><p id=p onclick='out = 1'></p><script>out = [typeof p.onclick, p.onclick.name, p.onclick.length, p.onclick === p.onclick, String(p.onclick)].join('|')</script>", "function|onclick|1|true|function onclick(event) {\nout = 1\n}" },
        .{ "<body><svg id=s onclick='out = evt.type'></svg><script>s.dispatchEvent(new Event('click'))</script>", "click" },
        .{ "<body><p id=p onfoo='out = 1' onreadystatechange='out = 1' onhashchange='out = 1'></p><script>for (const t of ['foo', 'readystatechange', 'hashchange']) p.dispatchEvent(new Event(t)); out = [typeof out, p.onfoo, p.onhashchange].join()</script>", "undefined,," },
    });
}

test "a handler has its place among the listeners from when it was first set" {
    const listen = "p.addEventListener('click', () => log.push('a')); ";
    const after = "p.addEventListener('click', () => log.push('b')); ";
    try expectAll(&.{
        .{ listen ++ "p.onclick = () => log.push('h');" ++ after ++ "click(p); out = log", "a,h,b" },
        .{ listen ++ "p.onclick = () => log.push('h');" ++ after ++ "p.onclick = () => log.push('i'); click(p); out = log", "a,i,b" },
        .{ listen ++ "p.onclick = () => log.push('h');" ++ after ++ "p.onclick = null; p.onclick = () => log.push('i'); click(p); out = log", "a,b,i" },
        .{ listen ++ "p.setAttribute('onclick', \"log.push('h')\");" ++ after ++ "p.setAttribute('onclick', \"log.push('i')\"); click(p); out = log", "a,i,b" },
        .{ listen ++ "p.setAttribute('onclick', \"log.push('h')\");" ++ after ++ "p.removeAttribute('onclick'); click(p); out = [log, p.onclick].join()", "a,b," },
        .{ listen ++ "p.setAttribute('onclick', '}{');" ++ after ++ "log.push(p.onclick); p.setAttribute('onclick', \"log.push('h')\"); click(p); out = log", ",a,h,b" },
        .{ "p.onclick = () => log.push('h'); p.addEventListener('click', () => log.push('c'), true); click(p); out = log", "c,h" },
        .{ "p.addEventListener('click', () => { p.onclick = () => log.push('new'); }, { once: true }); p.onclick = () => log.push('old'); click(p); out = log", "new" },
        .{ "p.addEventListener('click', () => { p.onclick = () => log.push('late'); }, { once: true }); click(p); log.push('-'); click(p); out = log", "-,late" },
        .{ "p.addEventListener('click', () => { p.onclick = null; }); p.onclick = () => log.push('h'); click(p); out = log.length", "0" },
        .{ "p.addEventListener('click', () => { p.onclick = null; p.onclick = () => log.push('again'); }, { once: true }); p.onclick = () => log.push('h'); click(p); log.push('-'); click(p); out = log", "-,again" },
        .{ "p.addEventListener('click', (e) => e.stopImmediatePropagation()); p.onclick = () => log.push('h'); document.body.onclick = () => log.push('body'); click(p); out = log.length", "0" },
        .{ "p.onclick = (e) => { log.push('h'); e.stopImmediatePropagation(); };" ++ after ++ "click(p); out = log", "h" },
        .{ "p.onclick = (e) => { log.push('h'); e.stopPropagation(); };" ++ after ++ "document.body.onclick = () => log.push('body'); click(p); out = log", "h,b" },
        .{ "for (const [n, o] of [['p', p], ['body', document.body], ['doc', document], ['win', window]]) o.onclick = (e) => log.push(n + e.eventPhase); click(p); out = log", "p2,body3,doc3,win3" },
        .{ "document.body.onfocusin = 1; window.onfocus = () => log.push('win'); p.onfocus = () => log.push('p'); p.dispatchEvent(new Event('focus')); out = log", "p" },
    });
    try expectPages(&.{
        .{ "<body><p id=p onclick=\"log.push('h')\"></p><script>const log = []; p.addEventListener('click', () => log.push('a')); click(p); out = log</script>", "h,a" },
        .{ "<body><p id=p onclick=\"log.push('h')\"></p><script>const log = []; p.addEventListener('click', () => log.push('a')); p.setAttribute('onclick', \"log.push('i')\"); click(p); p.onclick = () => log.push('j'); click(p); out = log</script>", "i,a,j,a" },
        .{ "<body><p id=p onclick=\"log.push('h')\"></p><script>const log = []; p.removeAttribute('onclick'); click(p); log.push(p.onclick === null); out = log</script>", "true" },
        .{ "<body><p id=p onclick=\"log.push('h')\"></p><script>const log = []; p.onclick = null; click(p); out = [log.length, p.getAttribute('onclick')]</script>", "0,log.push('h')" },
    });
}

test "what a handler returns can cancel the event" {
    try expectAll(&.{
        .{ "const send = (f) => { p.onping = 1; p.onclick = f; return p.dispatchEvent(new Event('click', { cancelable: true })); }; out = [send(() => false), send(() => {}), send(() => 0), send(() => null), send(() => true), send(() => '')]", "false,true,true,true,true,true" },
        .{ "p.onclick = () => false; out = p.dispatchEvent(new Event('click'))", "true" },
        .{ "p.onclick = () => false; p.addEventListener('click', (e) => { out = e.defaultPrevented; }); p.dispatchEvent(new Event('click', { cancelable: true }))", "true" },
        .{ "p.setAttribute('onclick', 'return false'); out = p.dispatchEvent(new Event('click', { cancelable: true }))", "false" },
        .{ "const send = (o, r) => { o.onerror = () => r; return o.dispatchEvent(new ErrorEvent('error', { cancelable: true })); }; out = [send(window, true), send(window, false), send(p, true), send(p, false)]", "false,true,true,false" },
        .{ "window.onerror = () => true; out = window.dispatchEvent(new Event('error', { cancelable: true }))", "true" },
    });
    try expectPages(&.{
        .{ "<body><input id=c onclick='return false'><script>out = click(c)</script>", "false" },
    });
}

test "the property takes objects and gives null for the rest" {
    try expectAll(&.{
        .{ "const o = { handleEvent() { log.push('no'); } }; p.onclick = o; click(p); out = [p.onclick === o, log.length]", "true,0" },
        .{ "p.onclick = () => 1; p.onclick = 5; out = [p.onclick]", "" },
        .{ "p.onclick = 'log.push(1)'; click(p); out = [p.onclick === null, log.length]", "true,0" },
        .{ "try { HTMLElement.prototype.onclick; } catch (e) { log.push(e.name); } log.push(HTMLElement.prototype.onmouseenter); try { p.__lookupSetter__('onclick').call({}, 1); } catch (e) { log.push(e.name); } out = log", "TypeError,,TypeError" },
        .{ "const d = Object.getOwnPropertyDescriptor(HTMLElement.prototype, 'onclick'); out = [d.get.name, d.set.name, d.get.length, d.set.length, d.enumerable, d.configurable, 'value' in d]", "get onclick,set onclick,0,1,true,true,false" },
        .{ "out = [[HTMLElement, SVGElement, MathMLElement, Document].map((c) => Object.hasOwn(c.prototype, 'onclick')), Object.hasOwn(window, 'onclick'), 'onclick' in Element.prototype, 'onhashchange' in p, 'onhashchange' in document.body, 'onhashchange' in window, 'onreadystatechange' in document, 'onreadystatechange' in window].join()", "true,true,true,true,true,false,false,true,true,true,false" },
        .{ "const seen = new Set(); for (const k in p) if (k.startsWith('on')) seen.add(k); out = [seen.has('onclick'), seen.has('onload'), seen.has('onpopstate'), seen.size > 80]", "true,true,false,true" },
        .{ "p.onwebkitanimationend = (e) => log.push(e.type); for (const t of ['webkitanimationend', 'webkitAnimationEnd']) p.dispatchEvent(new Event(t)); out = log", "webkitAnimationEnd" },
        .{ "const t = document.createTextNode(''); t.onclick = () => log.push(1); t.dispatchEvent(new Event('click')); out = log.length", "0" },
        .{ "const n = p.cloneNode(true); p.onclick = () => log.push(1); click(p.cloneNode()); out = log.length", "0" },
        .{ "const a = document.createAttribute('onclick'); a.value = \"log.push('a')\"; p.setAttributeNode(a); click(p); a.value = \"log.push('b')\"; click(p); p.removeAttributeNode(a); click(p); out = log", "a,b" },
        .{ "p.setAttributeNS('urn:x', 'x:onclick', 'log.push(1)'); click(p); out = log.length", "0" },
        .{ "p.toggleAttribute('onclick'); out = typeof p.onclick", "function" },
        .{ "p.innerHTML = '<b id=b onclick=\"log.push(this.id)\"></b>'; const b = p.firstChild; click(b); click(b.cloneNode()); out = log", "b,b" },
    });
}

test "the body stands for the window with some of its handlers" {
    try expectPages(&.{
        .{ "<body onload=\"out = [this === window, event.target === document].join()\">", "true,true" },
        .{ "<script>window.onload = () => { out = 'window'; }</script><body onload=\"out = 'body'\">", "body" },
        .{ "<body onload=\"out = 'body'\"><script>window.onload = () => { out = 'window'; }</script>", "window" },
        .{ "<body onload=\"out = 'body'\"><script>out = [document.body.onload === window.onload, typeof onload].join(); document.body.onload = null; out += window.onload</script>", "true,functionnull" },
        .{ "<body onresize=\"out = 'heard'\"><script>dispatchEvent(new Event('resize'))</script>", "heard" },
        .{ "<body onclick=\"out = this === document.body\"><script>click(document.body)</script>", "true" },
        .{ "<body onerror=\"out = [event, source, lineno, colno, error].join()\"><script>dispatchEvent(new ErrorEvent('error', { message: 'm', filename: 'f', lineno: 1, colno: 2, error: 3 }))</script>", "m,f,1,2,3" },
        .{ "<body onfocus=\"out = 1\"><script>out = 0; document.body.dispatchEvent(new Event('focus'))</script>", "0" },
        .{ "<body><script>document.body.setAttribute('onhashchange', 'out = this === window'); dispatchEvent(new Event('hashchange'))</script>", "true" },
        .{ "<body onblur='out = 1'><script>out = 0; document.body.removeAttribute('onblur'); dispatchEvent(new Event('blur')); out += String(onblur)</script>", "0null" },
        .{ "<body><script>const b = document.createElement('body'); b.onblur = () => {}; out = b.onblur === window.onblur && typeof onblur</script>", "function" },
    });
}

test "text that is no function is reported once and is no handler" {
    try expectAll(&.{
        .{ "window.onerror = (m) => { log.push(m.split(':')[0]); return true; }; p.setAttribute('onclick', '}{'); log.push('set'); click(p); click(p); log.push(p.onclick); out = log", "set,Uncaught SyntaxError," },
        .{ "window.onerror = (m) => { log.push(m.split(':')[0]); return true; }; p.setAttribute('onclick', '}, function () {'); log.push(p.onclick, p.onclick); out = log", "Uncaught SyntaxError,," },
        .{ "window.onerror = () => { p.onclick = () => log.push('of onerror'); return true; }; p.setAttribute('onclick', '('); p.onclick; click(p); out = log", "of onerror" },
    });
}

test "an error that no script catches is an event of the window" {
    const ping = "p.addEventListener('ping', () => { throw new RangeError('boom'); }); ";
    const send = "p.dispatchEvent(new Event('ping')); ";
    try expectAll(&.{
        .{ ping ++ "window.onerror = function (m, f, l, c, e) { log.push(m, typeof f, typeof l, typeof c, e instanceof RangeError, arguments.length, this === window); return true; };" ++ send ++ "out = log", "Uncaught RangeError: boom,string,number,number,true,5,true" },
        .{ ping ++ "addEventListener('error', (e) => { log.push(e instanceof ErrorEvent, e.isTrusted, e.cancelable, e.bubbles, e.message, e.error.message, e.target === window); e.preventDefault(); });" ++ send ++ "out = log", "true,true,true,false,Uncaught RangeError: boom,boom,true" },
        .{ "p.addEventListener('ping', () => { throw 5; }); window.onerror = (m, f, l, c, e) => { log.push(m, e); return true; };" ++ send ++ "out = log", "Uncaught 5,5" },
        // One that comes while an error is reported is not sent again.
        .{ ping ++ "let runs = 0; window.onerror = () => { runs++; throw 1; };" ++ send ++ send ++ "out = runs", "2" },
        .{ ping ++ "let runs = 0; window.onerror = () => { runs++;" ++ send ++ "return true; };" ++ send ++ "out = runs", "1" },
        .{ "window.onerror = (m) => { log.push(m); return true; }; const s = document.createElement('p'); s.onclick = () => { throw 'in a handler'; }; s.addEventListener('click', () => log.push('next')); click(s); out = log", "Uncaught in a handler,next" },
        .{ "const e = new ErrorEvent('error', { message: 'm', lineno: 4 }); out = [e.message, e.filename, e.lineno, e.colno, e.error, e instanceof Event, Object.prototype.toString.call(e)]", "m,,4,0,,true,[object ErrorEvent]" },
    });
    try expectPages(&.{
        .{ "<script>const log = []; window.onerror = (m) => { log.push(m); return true; };</script><body><script>throw new Error('top')</script><script>out = log</script>", "Uncaught Error: top" },
        .{ "<script>window.onerror = (m) => { out = m.split(':')[0]; return true; };</script><body><script>var = 1</script>", "Uncaught SyntaxError" },
    });
}

test "an error that the page handles is not logged" {
    for ([_]struct { []const u8, usize }{
        .{ "", 1 },
        .{ "window.onerror = () => true;", 0 },
        .{ "window.onerror = () => false;", 1 },
        .{ "addEventListener('error', (e) => e.preventDefault());", 0 },
    }) |case| {
        const html = try std.fmt.allocPrint(testing.allocator, "<body><script>{s} throw new Error('boom')</script>", .{case[0]});
        defer testing.allocator.free(html);
        var engine = try openPage(.{}, html);
        defer engine.deinit();
        const ring = engine.consoleRing();
        var errors: usize = 0;
        for (0..ring.len()) |i| {
            if (ring.get(i).?.level == .err) errors += 1;
        }
        errdefer std.debug.print("{s}\n", .{html});
        try testing.expectEqual(case[1], errors);
    }
}

test "script can make objects that hear events" {
    try expectAll(&.{
        .{ "const t = new EventTarget(); t.addEventListener('ping', function (e) { log.push(this === t, e.target === t, e.currentTarget === t, e.eventPhase, e.composedPath()[0] === t, e.composedPath().length, e.isTrusted); }); const e = new Event('ping'); log.push(t.dispatchEvent(e), e.target === t, e.currentTarget, e.eventPhase, e.composedPath().length); out = log", "true,true,true,2,true,1,false,true,true,,0,0" },
        .{ "class T extends EventTarget { constructor() { super(); this.n = 1; } } const t = new T(); t.addEventListener('ping', (e) => { t.n++; e.preventDefault(); }); out = [t.dispatchEvent(new CustomEvent('ping', { cancelable: true })), t.n, t instanceof EventTarget]", "false,2,true" },
        .{ "const t = new EventTarget(), f = () => log.push('f'); t.addEventListener('a', f); t.addEventListener('a', f); t.addEventListener('a', f, true); t.dispatchEvent(new Event('a')); t.removeEventListener('a', f); t.dispatchEvent(new Event('a')); t.removeEventListener('a', f, true); t.dispatchEvent(new Event('a')); out = log.length", "3" },
        .{ "const t = new EventTarget(); t.addEventListener('a', () => log.push('once'), { once: true }); t.addEventListener('a', { handleEvent(e) { log.push(e.type); } }); t.addEventListener('a', (e) => { e.stopImmediatePropagation(); }); t.addEventListener('a', () => log.push('never')); t.dispatchEvent(new Event('a')); t.dispatchEvent(new Event('a')); out = log", "once,a,a" },
        .{ "const t = new EventTarget(); t.addEventListener('a', (e) => { e.preventDefault(); log.push(e.defaultPrevented); }, { passive: true }); t.dispatchEvent(new Event('a', { cancelable: true })); out = log", "false" },
        .{ "const t = new EventTarget(); t.addEventListener('a', () => { t.addEventListener('a', () => log.push('added')); log.push('first'); }, { once: true }); t.dispatchEvent(new Event('a')); log.push('-'); t.dispatchEvent(new Event('a')); out = log", "first,-,added" },
        .{ "window.onerror = (m) => { log.push(m); return true; }; const t = new EventTarget(); t.addEventListener('a', () => { throw 1; }); t.addEventListener('a', () => log.push('next')); t.dispatchEvent(new Event('a')); out = log", "Uncaught 1,next" },
        .{ "const t = new EventTarget(), e = new Event('a'); t.addEventListener('a', () => { try { t.dispatchEvent(e); } catch (x) { log.push(x.name); } }); t.dispatchEvent(e); out = log", "InvalidStateError" },
        .{ "try { EventTarget(); } catch (e) { log.push(e.name); } try { new EventTarget().dispatchEvent({}); } catch (e) { log.push(e.name); } out = log", "TypeError,TypeError" },
        .{ "for (const t of [new EventTarget(), p]) { const c = new AbortController(), o = { signal: c.signal }; t.addEventListener('a', () => log.push(1), o); t.addEventListener('a', () => { log.push(2); c.abort(); }, o); t.addEventListener('a', () => log.push(3), o); t.dispatchEvent(new Event('a')); t.dispatchEvent(new Event('a')); t.addEventListener('a', () => log.push(4), o); t.dispatchEvent(new Event('a')); } out = log", "1,2,1,2" },
        .{ "const f = () => log.push('f'); for (const t of [new EventTarget(), p]) { const c = new AbortController(); t.addEventListener('a', f, { signal: c.signal }); c.abort(); t.addEventListener('a', f); t.dispatchEvent(new Event('a')); } out = log", "f,f" },
        .{ "for (const t of [new EventTarget(), p]) for (const signal of [null, {}, 1]) try { t.addEventListener('a', null, { signal }); } catch (e) { log.push(e.name); } out = log.length + log[0]", "6TypeError" },
        .{ "for (let i = 0; i < 3000; i++) { const c = new AbortController(); p.addEventListener('a', () => log.push(i), { signal: c.signal }); c.abort(); } p.dispatchEvent(new Event('a')); out = log.length", "0" },
        // Nothing keeps a target but the script.
        .{ "for (let i = 0; i < 50; i++) { const t = new EventTarget(); t.addEventListener('a', () => t); } out = 'done'", "done" },
    });
}

test "the older names of what an event tells and does" {
    try expectAll(&.{
        .{ "const e = new Event('a', { cancelable: true, bubbles: true }); log.push(e.cancelBubble, e.returnValue, e.srcElement); p.addEventListener('a', () => { log.push(e.srcElement === p); e.cancelBubble = false; log.push(e.cancelBubble); e.cancelBubble = true; e.returnValue = true; log.push(e.cancelBubble, e.returnValue); e.returnValue = false; }); document.body.addEventListener('a', () => log.push('no')); p.dispatchEvent(e); out = log.concat(e.cancelBubble, e.returnValue, e.defaultPrevented)", "false,true,,true,false,true,true,false,false,true" },
        .{ "const e = new Event('a'); p.addEventListener('a', () => log.push('heard')); e.stopPropagation(); log.push(e.cancelBubble, p.dispatchEvent(e), e.cancelBubble); p.dispatchEvent(e); out = log", "true,true,false,heard" },
    });
}

test "window.event is the event that is being heard" {
    try expectAll(&.{
        .{ "let e = new Event('a'); p.addEventListener('a', () => log.push(window.event === e, event === e)); p.dispatchEvent(e); log.push(window.event); out = log", "true,true," },
        .{ "let e = new Event('a'); p.addEventListener('a', () => { document.body.dispatchEvent(new Event('b')); log.push(event.type); }); document.body.addEventListener('b', () => log.push(event.type)); p.dispatchEvent(e); out = log", "b,a" },
        .{ "p.addEventListener('a', () => { throw 1; }); p.dispatchEvent(new Event('a')); out = window.event", "undefined" },
        .{ "const r = p.attachShadow({ mode: 'open' }), i = document.createElement('i'); r.append(i); i.addEventListener('a', () => log.push(window.event === undefined)); p.addEventListener('a', () => log.push(window.event.type)); i.dispatchEvent(new Event('a', { bubbles: true, composed: true })); out = log", "true,a" },
        .{ "const t = new EventTarget(); t.addEventListener('a', () => log.push(event.type)); t.dispatchEvent(new Event('a')); out = log", "a" },
    });
}

test "loops of events end with the budget of the script" {
    for ([_][]const u8{
        "p.onclick = () => {}; while (true) click(p);",
        "p.setAttribute('onclick', ''); while (true) click(p);",
        "while (true) { p.setAttribute('onclick', 'x' + Math.random()); p.onclick; }",
        "p.onclick = () => click(p); while (true) click(p);",
        "window.onerror = () => true; p.onclick = () => { throw 1; }; while (true) click(p);",
        "const t = new EventTarget(); t.addEventListener('a', () => {}); while (true) t.dispatchEvent(new Event('a'));",
        "const t = new EventTarget(); while (true) t.addEventListener('a', () => {});",
        "const t = new EventTarget(); t.addEventListener('a', () => t.dispatchEvent(new Event('a'))); while (true) t.dispatchEvent(new Event('a'));",
        "window.onclick = () => {}; while (true) window.dispatchEvent(new Event('click'));",
    }) |script| {
        errdefer std.debug.print("{s}\n", .{script});
        const html = try std.fmt.allocPrint(testing.allocator, "<body><p id=p></p>{s} {s} out = 'went on'</script>", .{ helpers, script });
        defer testing.allocator.free(html);
        var engine = try openPage(.{ .js = .{ .max_instructions = 200_000 } }, html);
        defer engine.deinit();
        try testing.expectEqualStrings("undefined2", (try engine.evalJs("String(window.out) + (1 + 1)")).string.bytes);
    }
}

test "handlers that run out of memory leave a working engine" {
    const Run = struct {
        fn run(allocator: std.mem.Allocator) !void {
            var engine = try BrowserEngine.init(allocator, .{ .viewport_width = 200, .viewport_height = 100 });
            defer engine.deinit();
            try engine.navigateHtml("https://site.example/a",
                \\<body onload="n = 1"><form id=f><input id=i onclick="n = form"></form><script>
                \\var n, t = new EventTarget(); t.addEventListener('a', () => click(i)); t.dispatchEvent(new Event('a'));
                \\i.setAttribute('onclick', 'throw 1'); window.onerror = () => true; click(i); i.onclick = null;
                \\</script>
            );
        }
    };
    // Every allocation would take minutes. These are spread over the whole run.
    var counting: std.testing.FailingAllocator = .init(testing.allocator, .{});
    try Run.run(counting.allocator());
    const total = counting.alloc_index;
    var at: usize = 0;
    while (at < total) : (at += @max(1, total / 400)) {
        var failing: std.testing.FailingAllocator = .init(testing.allocator, .{ .fail_index = at });
        Run.run(failing.allocator()) catch |err| switch (err) {
            error.OutOfMemory => {},
            else => return err,
        };
        try testing.expectEqual(failing.allocated_bytes, failing.freed_bytes);
    }
}
