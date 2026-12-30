//! Frames of other origins: what the scripts on both sides see of each other, messages between them,
//! sandboxes, and what a third party keeps.

const std = @import("std");
const frames = @import("tests_frames.zig");

const Site = frames.Site;
const expectAll = frames.expectAll;
const testing = std.testing;

const other = "{ src: 'https://other.example/run.html' }";

test "of a document of another origin script sees only a few things" {
    const all = "note(f.contentDocument, thrown(() => w.document), thrown(() => w.eval), thrown(() => { w.x = 1; return 'set' }), thrown(() => w[0]), thrown(() => 'x' in w), thrown(() => delete w.x), Object.keys(w).length, thrown(() => Object.getOwnPropertyDescriptor(w, 'document')), thrown(() => JSON.stringify(w)), Object.getPrototypeOf(w), thrown(() => { Object.defineProperty(w, 'x', { value: 1 }); return 'defined' }), Reflect.setPrototypeOf(w, {}), w === f.contentWindow, w === frames[0], w.location === w.location, thrown(() => w.location.href), thrown(() => w.location.assign), thrown(() => String(w.location)))";
    const seen = "null,SecurityError DOM,SecurityError DOM,SecurityError DOM,SecurityError DOM,SecurityError DOM,SecurityError DOM,0,SecurityError DOM,SecurityError DOM,null,SecurityError DOM,false,true,true,true,SecurityError DOM,SecurityError DOM,SecurityError DOM";
    inline for (.{
        "{ src: 'https://other.example/page.html' }",
        "{ src: 'denied.html' }",
        "{ src: 'ancestors.html' }",
        "{ src: 'both.html' }",
        "{ src: 'missing.html' }",
        "{ src: 'moved.html' }",
        "{ src: 'data:text/html,<script>parent.ran = 1<\\/script>' }",
        "{ srcdoc: '<script>parent.ran = 1<\\/script>', sandbox: 'allow-scripts' }",
    }) |attributes| {
        try expectAll(&.{.{ "const f = add(" ++ attributes ++ "), w = f.contentWindow; f.onload = () => { " ++ all ++ "; note(typeof ran) }", seen ++ ",undefined" }});
    }
    try expectAll(&.{
        .{ "add(" ++ other ++ ", f => { const w = f.contentWindow; note(w.window === w, w.self === w, w.frames === w, w.parent === window, w.top === window, w.opener, w.closed, w.length, w.then); f.remove(); note(w.closed, w.parent, w.top, w.length, w.self === w); w.postMessage(1, '*'); w.location = 'a.html' })", "true,true,true,true,true,null,false,0,undefined,true,null,null,0,true" },
        .{ "add(" ++ other ++ ", f => { const w = f.contentWindow, d = Object.getOwnPropertyDescriptor(w, 'parent'), p = Object.getOwnPropertyDescriptor(w, 'postMessage'), l = Object.getOwnPropertyDescriptor(w, 'location'); note(typeof d.get, d.set, d.enumerable, d.configurable, typeof p.value, p.writable, typeof l.set, w.postMessage === w.postMessage, w.postMessage !== postMessage, w.postMessage instanceof Function, Object.isExtensible(w), thrown(() => Object.preventExtensions(w)), Object.getOwnPropertyNames(w.location)) })", "function,undefined,false,true,function,false,function,true,true,true,true,TypeError,href,replace,then" },
        .{ "add({ src: 'https://other.example/around.html' }, f => { const w = f.contentWindow; note(w.length, w[0].parent === w, w[0].top === window, 0 in w, thrown(() => 1 in w), Object.keys(w), w[0].read) })", "1,true,true,true,SecurityError DOM,0,undefined" },
        .{ "const f = add(" ++ other ++ "), w = f.contentWindow; f.onload = () => { const p = w.location; f.onload = () => (f.onload = null, note(w === f.contentWindow, w.read(), w.document === f.contentDocument, thrown(() => { p.href = 'b.html'; return 1 }))); f.src = 'a.html' }", "true,a,A,/dir/a.html,true,1" },
        .{ "const f = add(" ++ other ++ ", () => Promise.resolve(f.contentWindow).then(w => note(w === f.contentWindow)))", "true" },
        .{ "add({ src: 'a.html' }, f => { const w = f.contentWindow, g = w.read, d = f.contentDocument; f.onload = () => note(thrown(() => w.read), g(), d.title, thrown(() => w.getComputedStyle)); f.src = 'https://other.example/page.html' })", "SecurityError DOM,a,A,/dir/a.html,A,SecurityError DOM" },
        // A function of the page called on the window of the frame.
        .{ "add(" ++ other ++ ", f => { const w = f.contentWindow; note(thrown(() => getComputedStyle.call(w, document.body) && 1), thrown(() => addEventListener.call(w, 'message', () => note('heard'))), thrown(() => Object.getOwnPropertyDescriptor(window, 'name').get.call(w)), thrown(() => structuredClone(w)), thrown(() => structuredClone([window])), thrown(() => structuredClone(location))) })", "1,TypeError,,DataCloneError DOM,DataCloneError DOM,DataCloneError DOM" },
    });
}

test "the script in a frame of another origin sees as little of the page" {
    try expectAll(&.{
        .{ "secret = 1; add(" ++ other ++ ", async f => { const w = f.contentWindow; for (const code of ['origin', 'thrown = 0; parent.secret', 'top.document', 'parent === top', 'parent === e.source', 'frameElement', 'parent.frames[0] === window', 'parent[0] === self', 'Object.keys(parent)', 'parent.length', 'parent.name1 = 1', 'top.location.href', 'top.location = \"b.html\"', 'parent.location.replace(\"b.html\")', 'e.origin', 'parent.postMessage instanceof Function', 'parent.constructor']) note(await ask(w, code)); note(location.pathname) })", "https://other.example,SecurityError DOM,SecurityError DOM,true,true,null,true,true,0,1,SecurityError DOM,SecurityError DOM,SecurityError DOM,SecurityError DOM,https://site.example,true,SecurityError DOM,/dir/page.html" },
        // Two of one origin that is not that of the page, and one of the origin of the page inside another.
        .{ "add(" ++ other ++ ", async f => { const g = await new Promise(done => add(" ++ other ++ ", done)); note(await ask(f.contentWindow, 'here = 5; parent[1].there = 6; parent[1] !== window')); note(await ask(g.contentWindow, 'there + parent[0].here')); note(await ask(g.contentWindow, 'parent[0].document.URL')) })", "true,11,https://other.example/run.html" },
        .{ "secret = 7; add({ src: 'https://other.example/around.html' }, async f => { note(thrown(() => f.contentWindow[0].document)); note(thrown(() => f.contentWindow[0].origin)) })", "[object HTMLDocument],https://site.example" },
        .{ "const f = add({ src: 'https://third.example/run.html', name: 'x' }); add(" ++ other ++ ", async g => { note(await ask(g.contentWindow, 'parent.x === parent[0]')); note(await ask(g.contentWindow, 'parent.x.document')); note(await ask(g.contentWindow, 'parent.y')); f.onload = async () => { f.onload = null; note(await ask(g.contentWindow, 'parent.x.document.URL')) }; f.src = 'https://other.example/page.html' })", "true,SecurityError DOM,SecurityError DOM,https://other.example/page.html" },
        // A frame in a shadow tree is nobody's to see.
        .{ "add(" ++ other ++ ", async f => { const w = f.contentWindow; note(await ask(w, 'const d = document.createElement(\"div\"); d.attachShadow({ mode: \"open\" }).innerHTML = \"<iframe name=hidden><\\/iframe>\"; document.body.append(d, Object.assign(document.createElement(\"iframe\"), { name: \"seen\" })); length')); note(w.length, w[0] === w.seen, Object.keys(w), thrown(() => w.hidden), thrown(() => w[1])) })", "1,1,true,0,SecurityError DOM,SecurityError DOM" },
        // What one frame keeps of another shows no more when the other gets a document of the page.
        .{ "secret = 1; const f = add({ src: 'https://third.example/run.html' }); add(" ++ other ++ ", async g => { note(await ask(g.contentWindow, 'kept = parent[0]; at = kept.location; kept.document')); f.onload = async () => { note(f.contentWindow.name1, await ask(g.contentWindow, 'kept.document'), await ask(g.contentWindow, 'kept.name1'), await ask(g.contentWindow, 'at.href'), await ask(g.contentWindow, 'kept === parent[0]')) }; f.src = 'a.html' })", "SecurityError DOM,a,SecurityError DOM,SecurityError DOM,SecurityError DOM,true" },
    });
}

test "a window sends copies of values to others" {
    const pair = "const a = add({ src: 'a.html' }); addEventListener('load', () => { const w = a.contentWindow, hear = f => w.addEventListener('message', f); ";
    try expectAll(&.{
        .{ "onmessage = e => note(e.data, e.origin, e.source === window, e.isTrusted, e.lastEventId, e.ports.length, Object.isFrozen(e.ports), e instanceof MessageEvent, e.type, e.target === window); postMessage('x', '*'); note('first')", "first,x,https://site.example,true,true,,0,true,true,message,true" },
        .{ pair ++ "const sent = { list: [1, , 3], map: new Map([[1, 2]]), date: new Date(5) }; sent.self = sent; hear(e => { const d = e.data; note(d !== sent, d.self === d, d.list.length, 1 in d.list, d.map.get(1), d.date.getTime(), d instanceof w.Object, d.list instanceof w.Array, d.date instanceof w.Date, e instanceof w.MessageEvent, e.source === window) }); w.postMessage(sent, '/'); sent.list = 0 })", "true,true,3,false,2,5,true,true,true,true,true" },
        .{ pair ++ "hear(e => note(e.data)); w.postMessage(1, 'https://site.example/some/path'); w.postMessage(2, 'https://site.example:444'); w.postMessage(3, 'https://other.example'); w.postMessage(4); w.postMessage(5, { targetOrigin: '*' }); w.postMessage(6, {}); w.postMessage(7, undefined); note(thrown(() => w.postMessage(8, 'site')), thrown(() => w.postMessage(9, '')), thrown(() => w.postMessage()), thrown(() => w.postMessage(() => 1, '*')), thrown(() => w.postMessage(document, '*')), thrown(() => w.postMessage({ get x() { throw new RangeError } }, '*'))) })", "SyntaxError,SyntaxError,TypeError,DataCloneError,DataCloneError,RangeError,1,4,5,6,7" },
        .{ pair ++ "const b = new Uint8Array([1, 2]).buffer; hear(e => note(e.data.byteLength, e.data instanceof w.ArrayBuffer, new Uint8Array(e.data)[1])); w.postMessage(b, '*', [b]); note(b.byteLength, thrown(() => w.postMessage(1, '*', [b])), thrown(() => w.postMessage(1, '*', [{}])), thrown(() => w.postMessage(1, { transfer: 1 }))) })", "0,DataCloneError,DataCloneError,TypeError,2,true,2" },
        // What comes from another origin leads to nothing of that, and what goes there to nothing of the page.
        .{ "add(" ++ other ++ ", async f => { const w = f.contentWindow, got = await ask(w, 'parent.postMessage({ got: { list: [1] } }, \"*\"); \"later\"'); note(got instanceof Object, got.list instanceof Array, got.constructor.constructor('return this')() === window); note(await ask(w, 'addEventListener(\"message\", e => { if (e.data.list) parent.postMessage(e.data.constructor === Object && e.data.list.constructor === Array, \"*\") }); 1')); onmessage = e => note(e.data); w.postMessage({ list: [1] }, '*') })", "true,true,true,1,true" },
        // The document that it is for has gone by then.
        .{ "add({ src: 'a.html' }, f => { f.contentWindow.onmessage = () => note('heard'); f.contentWindow.postMessage(1, '*'); f.remove(); const g = add({}); g.contentWindow.onmessage = () => note('heard'); g.contentWindow.postMessage({ get x() { g.remove() } }, '*'); setTimeout(() => note('done'), 5) })", "done" },
        .{ "add(" ++ other ++ ", async f => { const w = f.contentWindow; w.postMessage(\"e.source.postMessage({ got: 'no' }, '*')\", 'https://site.example'); note(await ask(w, 'origin')); note(await ask(w, \"parent.postMessage({ got: 'no' }, 'https://other.example'); parent.postMessage({ got: 'no' }, '/'); 'yes'\")) }); onmessage = e => note(e.data.got, e.origin, e.source === frames[0])", "https://other.example,https://other.example,true,https://other.example,yes,https://other.example,true,yes" },
        // The function belongs to one window, and the script that calls it to another.
        .{ pair ++ "hear(e => note(e.source === window)); w.postMessage(1, '*'); w.postMessage.call(w, 2, '*'); [3].forEach(n => w.postMessage(n, '*')); w.eval('postMessage(4, \"*\")') })", "true,true,true,false" },
        .{ "const e = new MessageEvent('x', { data: 1, origin: 'o', lastEventId: 5, source: window, bubbles: true }); note(e.data, e.origin, e.lastEventId === '5', e.source === window, e.bubbles, new MessageEvent('y').data, thrown(() => new MessageEvent('z', { source: {} })), thrown(() => new MessageEvent('z', { ports: 1 })))", "1,o,true,true,true,null,TypeError,TypeError" },
        // Those that wait can make more of them, without an end.
        .{ "let n = 0; onmessage = e => { if (++n < 300) postMessage(n, '*'); else note(n) }; postMessage(0, '*')", "300" },
    });
}

test "a sandbox forbids what its attribute does not allow" {
    const boxed = "const box = (sandbox, attributes, then) => add({ sandbox, ...attributes }, then); ";
    try expectAll(&.{
        .{ boxed ++ "ran = 0; box('', { srcdoc: '<title>T</title><noscript><b></b></noscript><script>parent.ran = 1<\\/script><img src=x onerror=\"parent.ran = 2\">' }, f => note(ran, f.contentDocument, thrown(() => f.contentWindow.document)))", "0,null,SecurityError DOM" },
        .{ boxed ++ "ran = 0; box('allow-same-origin', { srcdoc: '<title>T</title><body onclick=\"parent.ran = 3\"><noscript><b></b></noscript><script>parent.ran = 1<\\/script>' }, f => { const d = f.contentDocument, w = f.contentWindow; note(ran, d.title, d.querySelector('noscript b') !== null, w.origin, d.body.onclick); d.body.addEventListener('x', () => note('heard')); d.body.addEventListener('x', new w.Function('parent.ran = 4')); d.body.dispatchEvent(new Event('x')); d.body.dispatchEvent(new Event('click')); d.body.onclick = new w.Function('parent.ran = 5'); d.body.dispatchEvent(new Event('click')); const s = d.createElement('script'); s.textContent = 'parent.ran = 6'; d.body.append(s); note(ran) })", "0,T,true,https://site.example,null,heard,0" },
        .{ boxed ++ "box('allow-scripts', { src: 'run.html' }, async f => { const w = f.contentWindow; for (const code of ['origin', 'location.origin', 'parent.document', 'localStorage', 'sessionStorage.x', 'document.cookie', 'document.cookie = 1', 'document.domain', 'parent.location = \"b.html\"', 'e.origin']) note(await ask(w, code)); note(await ask(w, 'const f = document.createElement(\"iframe\"); document.body.append(f); f.contentDocument')); note(await ask(w, 'thrown = 0; frames[0].document')) })", "null,https://site.example,SecurityError DOM,SecurityError DOM,SecurityError DOM,SecurityError DOM,SecurityError DOM,,SecurityError DOM,https://site.example,null,SecurityError DOM" },
        .{ boxed ++ "box('allow-scripts allow-same-origin', { src: 'run.html' }, async f => { const w = f.contentWindow; note(f.contentDocument !== null, await ask(w, 'parent.document.URL'), await ask(w, 'parent.location.href = \"b.html\"'), await ask(w, 'parent.location = \"b.html\"'), await ask(w, 'localStorage.x = 1')); const g = add({ src: 'a.html' }, async () => note(await ask(w, 'parent[1].location = \"b.html\"'))) })", "true,https://site.example/dir/page.html,SecurityError,SecurityError,1,SecurityError" },
        // Documents that are XML are no way around it.
        .{ boxed ++ "box('allow-same-origin', { src: 'x.xhtml' }, f => { const d = f.contentDocument, w = f.contentWindow, p = d.getElementById('p'); note(d.contentType, d.title, typeof w.name1); p.setAttribute('onclick', 'parent.ran = 1'); p.dispatchEvent(new Event('click')); const s = d.createElement('script'); s.textContent = 'parent.ran = 2'; d.documentElement.append(s); note(typeof ran) })", "application/xhtml+xml,X,undefined,undefined" },
        .{ "const page = \"data:application/xhtml+xml,<html xmlns='http://www.w3.org/1999/xhtml'><script>parent.postMessage(document.contentType + ' ' + origin, '*')<\\/script></html>\"; onmessage = e => note(e.data, e.origin); add({ src: page }, f => { note(f.contentDocument); add({ src: page, sandbox: 'allow-scripts' }, () => { note(2); add({ src: page, sandbox: '' }, () => { note(3); seen.sort() }) }) })", "2,3,application/xhtml+xml null,application/xhtml+xml null,null,null,null" },
        .{ "const f = document.createElement('iframe'), list = f.sandbox; f.sandbox = 'allow-scripts x'; note(list === f.sandbox, f.getAttribute('sandbox'), list.length, list.supports('Allow-Scripts'), list.supports('x'), HTMLIFrameElement.prototype.hasOwnProperty('sandbox'), 'sandbox' in document.body); list.remove('x'); f.src = 'run.html'; f.onload = async () => { f.onload = null; note(f.getAttribute('sandbox'), f.contentDocument, await ask(f.contentWindow, 'origin')) }; document.body.append(f)", "true,allow-scripts x,2,true,false,true,false,allow-scripts,null,null" },
        // It goes on to what is inside, also when the attribute is gone.
        .{ boxed ++ "box('allow-scripts allow-same-origin', { src: 'run.html' }, async f => { f.removeAttribute('sandbox'); const w = f.contentWindow; w.document.body.innerHTML = '<iframe src=run.html></iframe>'; w.frames[0].frameElement.onload = async () => note(await new Promise(done => { onmessage = e => done(e.data.got); w.frames[0].postMessage('top.location = \"b.html\"', '*') })) })", "SecurityError" },
        // Messages say "null", and only a target of its own reaches it.
        .{ boxed ++ "box('allow-scripts', { src: 'run.html' }, f => { const w = f.contentWindow; onmessage = e => note(e.data.got || e.data, e.origin); w.postMessage('1', 'https://site.example'); w.postMessage('2', '/'); w.postMessage('3', '*'); w.postMessage(\"parent.postMessage('own', '/'); postMessage('4', '/'); 'later'\", '*'); setTimeout(() => note('done'), 5) })", "3,null,done" },
        .{ "add({ src: 'sandbox.html' }, async f => note(f.contentDocument, await ask(f.contentWindow, 'origin'), await ask(f.contentWindow, 'parent.document')))", "null,null,SecurityError DOM" },
        // A window with another origin can still be sent elsewhere by the page.
        .{ boxed ++ "box('allow-scripts', { src: 'run.html' }, f => { const w = f.contentWindow; f.onload = () => ask(w, 'location.pathname + location.hash').then(note); w.location = 'https://other.example/run.html#1' })", "/run.html#1" },
        .{ "add(" ++ other ++ ", f => { const w = f.contentWindow; w.location = 'https://other.example/run.html#x'; setTimeout(async () => { note(await ask(w, 'location.hash')); f.onload = async () => note(f.contentDocument, await ask(w, 'e.origin')); w.location.replace('https://third.example/run.html') }, 5) })", "#x,null,https://site.example" },
        // It can go to an empty document, but not to one of the page.
        .{ "add(" ++ other ++ ", f => { f.onload = () => note(f.contentDocument, thrown(() => f.contentWindow.document)); f.contentWindow.postMessage('location = \"about:blank\"; \"later\"', '*') })", "null,SecurityError DOM" },
        .{ "add(" ++ other ++ ", f => { f.onload = () => note(f.contentDocument.URL); f.contentWindow.location = 'about:blank' })", "about:blank" },
    });
}

test "nothing else tells one origin of the other" {
    const names = "'document,innerWidth,innerHeight,outerWidth,scrollX,scrollY,pageYOffset,screen,screenX,devicePixelRatio,visualViewport,navigator,history,frameElement,name,origin,performance,event,localStorage,sessionStorage,indexedDB,caches,customElements,getSelection,getComputedStyle,matchMedia,onmessage,onerror,status,eval,Array,constructor,toString,__proto__,hasOwnProperty,secret'.split(',')";
    const tell = "const results = o => [...new Set(names.flatMap(n => [thrown(() => o[n]), thrown(() => { o[n] = 1; return 'set' }), thrown(() => n in o), thrown(() => Object.getOwnPropertyDescriptor(o, n))]))]; ";
    try expectAll(&.{
        .{ "const names = " ++ names ++ "; " ++ tell ++ "add(" ++ other ++ ", async f => { note(results(f.contentWindow), results(f.contentWindow.location)); note(await ask(f.contentWindow, `const names = ${JSON.stringify(names)}; " ++ tell ++ "const thrown = f => { try { return f() } catch (e) { return e.name + (e instanceof DOMException ? ' DOM' : '') } }; results(parent) + '|' + results(parent.location)`)) })", "SecurityError DOM,SecurityError DOM,SecurityError DOM|SecurityError DOM" },
        // What is thrown belongs to who asks, and does not say where the other one is.
        .{ "add(" ++ other ++ ", f => { try { f.contentWindow.document } catch (e) { note(e.constructor === DOMException, e.message.includes('https://site.example'), e.message.includes('other')) } })", "true,true,false" },
        // Errors stay where they happen, and are told of as if nothing had been loaded there.
        .{ "add(" ++ other ++ ", async f => { const w = f.contentWindow; note(await ask(w, 'heard = 0; onerror = () => { heard++ }; setTimeout(() => { throw new Error(\"private\") }); Promise.reject(1); 1')); setTimeout(() => { throw new Error('mine') }); setTimeout(async () => note(await ask(w, 'heard')), 5) }); onunhandledrejection = () => note('told')", "1,Uncaught Error: mine,1" },
        // Whether a document came, was refused or may not be shown, its frame says the same.
        .{ "const said = {}; for (const name of ['https://other.example/page.html', 'https://gone.example/', 'missing.html', 'denied.html', 'ancestors.html', 'moved.html']) { const f = document.createElement('iframe'), own = said[name] = []; f.onload = () => own.push('load', f.contentWindow.length, f.contentDocument, thrown(() => f.contentWindow.location.href), f.getBoundingClientRect().height); f.onerror = () => own.push('error'); f.src = name; document.body.append(f) } setTimeout(() => note(new Set(Object.values(said).map(String)).size, Object.values(said)[0]), 20)", "1,load,0,,SecurityError DOM,154" },
        // The focus of a document is its own.
        .{ "add(" ++ other ++ ", async f => { const w = f.contentWindow; const i = document.createElement('input'); document.body.append(i); i.focus(); note(w.focus(), w.blur(), w.close(), w.closed); note(await ask(w, 'const i = document.createElement(\"input\"); document.body.append(i); i.focus(); parent.focus(); parent.blur(); parent.close(); document.activeElement === i')); note(document.activeElement === i || document.activeElement === f, closed, thrown(() => w.document)) })", "undefined,undefined,undefined,false,true,true,false,SecurityError DOM" },
        // No address runs a script in the window of another origin.
        .{ "const run = 'javascript:(parent === window ? window : parent).postMessage({ got: 1 }, \"*\")'; add(" ++ other ++ ", f => { onmessage = e => note('ran', e.data.got); f.contentWindow.location = run; f.contentWindow.location.href = run; f.contentWindow.location.replace(run); f.src = run; setTimeout(() => note('done', thrown(() => f.contentWindow.document && 1)), 10) })", "done,SecurityError DOM" },
        // An address says nothing of a redirect or of what a document made of its own.
        .{ "const f = add({ src: 'moved.html' }, () => note(f.src, thrown(() => f.contentWindow.location.toString)))", "https://site.example/dir/moved.html,SecurityError DOM" },
    });
}

test "there is no way around a view" {
    try expectAll(&.{
        .{ "add(" ++ other ++ ", f => { const w = f.contentWindow, p = new Proxy(w, {}); note(thrown(() => { with (w) { return document } }), thrown(() => { with (w) { secret = 1 } return 'set' }), Reflect.ownKeys(w).filter(k => typeof k === 'string').length, w instanceof Window, w instanceof Object, Window.prototype.isPrototypeOf(w), thrown(() => p.document), thrown(() => 'document' in p), thrown(() => Object.getOwnPropertyDescriptor(p, 'document')), thrown(() => Object.create(w).document), thrown(() => Reflect.get(w, 'document', window)), thrown(() => ({ ...w }).document), thrown(() => Object.assign({}, w).document)) })", "SecurityError DOM,SecurityError DOM,14,false,false,false,SecurityError DOM,SecurityError DOM,SecurityError DOM,SecurityError DOM,SecurityError DOM,undefined,undefined" },
        // Functions and errors are of who asks, and so is all that they lead to.
        .{ "add(" ++ other ++ ", f => { const w = f.contentWindow, get = n => Object.getOwnPropertyDescriptor(w, n).get, l = w.location; let e; try { w.document } catch (error) { e = error } let r; try { l.replace() } catch (error) { r = error } note([get('parent'), get('location'), Object.getOwnPropertyDescriptor(w, 'location').set, w.postMessage, l.replace, e.constructor, r.constructor].map(g => g.constructor('return document')() === document && g instanceof Function)) })", "true,true,true,true,true,true,true" },
        // What script has of a document that has gone does not lead to the next one.
        .{ "const f = add({ src: 'a.html' }, () => { const w = f.contentWindow, d = f.contentDocument, p = d.getElementById('p'), kept = w.eval('(() => { const known = window; return { read: () => document.title, self: () => { try { return String(known.document.title) } catch (e) { return e.name } }, code: c => eval(c) } })()'); f.onload = () => { note(kept.read(), kept.self(), kept.code('document.title'), p.ownerDocument === d, d.defaultView, p.isConnected, thrown(() => w.document), thrown(() => kept.code('parent') && 1), JSON.stringify([kept.read(), d.documentElement.outerHTML]).includes('secret')); f.onload = null }; f.src = 'https://other.example/page.html' })", "A,SecurityError,A,true,null,true,SecurityError DOM,null,false" },
        // A message is for the document that was there.
        .{ "onmessage = e => note(e.data.got || e.data, e.origin); add({ src: 'run.html' }, f => { const w = f.contentWindow; for (const to of ['https://site.example', 'https://other.example', '*']) w.postMessage('\"old\"', to); w.location = 'https://other.example/run.html'; f.onload = () => { w.postMessage('\"wrong\"', 'https://site.example'); w.postMessage('\"new\"', 'https://other.example'); setTimeout(() => note('done'), 5) } })", "old,https://site.example,old,https://site.example,new,https://other.example,done" },
    });
}

test "a document without an origin keeps nothing" {
    const tries = "const told = async f => { try { return String(await f()) } catch (e) { return e.name } }; const kept = async () => [await told(() => localStorage), await told(() => sessionStorage), await told(() => document.cookie), await told(() => { document.cookie = 'a=1' }), await told(() => { document.domain = 'site.example' }), await told(() => { document.domain = 'example' }), await caches.open('x').then(() => 'opened', () => 'refused'), await new Promise(done => { const r = indexedDB.open('x'); r.onsuccess = () => done('opened'); r.onerror = () => done('refused') })].join(); ";
    const all = "SecurityError,SecurityError,SecurityError,SecurityError,SecurityError,SecurityError,refused,refused";
    const boxed = "onmessage = e => note(e.origin, e.data); ";
    try expectAll(&.{
        .{ boxed ++ "add({ sandbox: 'allow-scripts', srcdoc: `<script>" ++ tries ++ "kept().then(k => parent.postMessage(k, '*'))<\\/script>` })", "null," ++ all },
        .{ boxed ++ "add({ src: 'data:text/html,' + encodeURIComponent(`<script>" ++ tries ++ "kept().then(k => parent.postMessage(k, '*'))<\\/script>`) })", "null," ++ all },
        // One inside it neither.
        .{ boxed ++ "add({ sandbox: 'allow-scripts', srcdoc: `<iframe srcdoc=\"<script>top.postMessage([origin, parent === top, (() => { try { return parent.document } catch (e) { return e.name } })(), (() => { try { return localStorage } catch (e) { return e.name } })()].join(), '*')<\\/script>\"></iframe>` })", "null,null,false,SecurityError,SecurityError" },
    });
}

test "a sandbox lets a frame send the page elsewhere only if it says so" {
    const Case = struct { sandbox: []const u8, to: []const u8, result: []const u8, url: ?[]const u8 };
    for ([_]Case{
        .{ .sandbox = "allow-scripts allow-top-navigation", .to = "https://third.example/", .result = "1", .url = "https://third.example/" },
        .{ .sandbox = "allow-scripts allow-top-navigation", .to = "javascript:document.title='ran'", .result = "1", .url = null },
        .{ .sandbox = "allow-scripts", .to = "https://third.example/", .result = "SecurityError DOM", .url = null },
        // The function that throws is one of the page then.
        .{ .sandbox = "allow-scripts allow-same-origin", .to = "https://third.example/", .result = "SecurityError", .url = null },
        .{ .sandbox = "allow-scripts allow-top-navigation-by-user-activation", .to = "https://third.example/", .result = "SecurityError DOM", .url = null },
    }) |case| {
        errdefer std.debug.print("{s} to {s}\n", .{ case.sandbox, case.to });
        var site: Site = .{};
        defer site.deinit();
        const html = try std.fmt.allocPrint(testing.allocator, "<!doctype html>{s}<script>add({{ sandbox: '{s}', src: 'run.html' }}, async f => note(await ask(f.contentWindow, `top.location = \"{s}\"; 1`)))</script>", .{ frames.helpers, case.sandbox, case.to });
        defer testing.allocator.free(html);
        var engine = try site.open(html, .{}, false);
        defer engine.deinit();
        try testing.expectEqualStrings(case.result, (try engine.evalJs("out() + document.title")).string.bytes);
        var wanted = engine.takeUnloadedNavigation();
        defer if (wanted) |*nav| nav.deinit(testing.allocator);
        try testing.expectEqualStrings(case.url orelse "nowhere", if (wanted) |nav| nav.url else "nowhere");
    }
}

test "the policy of a page can put it into a sandbox" {
    const html = "<!doctype html><title>T</title>" ++ frames.helpers ++ "<form action=/sent><input name=a></form><script>add({ srcdoc: '<title>in</title>' }, f => note(origin, thrown(() => localStorage), thrown(() => document.cookie), thrown(() => { document.domain = 'site.example' }), f.contentDocument, thrown(() => f.contentWindow.document))); document.forms[0].submit()</script>";
    inline for (.{
        .{ "sandbox allow-scripts", "null,SecurityError DOM,SecurityError DOM,SecurityError DOM,null,SecurityError DOM", false },
        .{ "script-src 'unsafe-inline'; sandbox allow-scripts allow-same-origin allow-forms", "https://site.example,[object Storage],,undefined,[object HTMLDocument],[object HTMLDocument]", true },
        .{ "sandbox allow-same-origin allow-forms", null, false },
    }) |case| {
        const policy, const seen, const is_sent = case;
        errdefer std.debug.print("{s}\n", .{policy});
        var site: Site = .{};
        defer site.deinit();
        var engine = try site.open(html, .{ .content_security_policy = policy }, false);
        defer engine.deinit();
        if (@as(?[]const u8, seen)) |expected| {
            try testing.expectEqualStrings(expected, (try engine.evalJs("out()")).string.bytes);
        } else try testing.expectEqualStrings("undefined", (try engine.evalJs("typeof out")).string.bytes);
        var wanted = engine.takeUnloadedNavigation();
        defer if (wanted) |*nav| nav.deinit(testing.allocator);
        try testing.expectEqual(is_sent, wanted != null);
    }
}

test "nobody is 'self' for a page without an origin" {
    inline for (.{
        .{ "script-src 'unsafe-inline'", "any,box null,same,self" },
        .{ "sandbox allow-scripts", "any" },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        var site: Site = .{};
        defer site.deinit();
        var engine = try site.open("<!doctype html>" ++ frames.helpers ++ "<script>onmessage = e => note(e.data); for (const name of ['self', 'same', 'box', 'any']) add({ src: `tell-${name}.html` })</script>", .{ .content_security_policy = case[0] }, false);
        defer engine.deinit();
        try testing.expectEqualStrings(case[1], (try engine.evalJs("String(seen.sort())")).string.bytes);
    }
}

test "a document says which others may show it" {
    try expectAll(&.{
        .{ "for (const name of ['ancestor', 'same', 'unknown', 'both', 'denied']) add({ src: name + '.html' }, f => note(name, f.contentDocument && f.contentDocument.title))", "ancestor,shown,same,shown,unknown,shown,both,null,denied,null" },
        // Every document around has a say, not only the one with the frame.
        .{ "add({ src: 'https://other.example/around.html' }, async f => { const w = f.contentWindow; for (const name of ['ancestor', 'same', 'unknown']) { await ask(w[0], `new Promise(done => { const f = document.createElement('iframe'); f.src = '${name}.html'; f.onload = () => { parent.parent.postMessage({ got: '${name} ' + (f.contentDocument && f.contentDocument.title) }, '*') }; document.body.append(f) }); 'later'`).then(note) } })", "ancestor null,same null,unknown shown" },
    });
}

test "a third party gets data and cookies of its own" {
    var site: Site = .{};
    defer site.deinit();
    const html = "<!doctype html>" ++ frames.helpers ++
        "<script>localStorage.setItem('mine', 1); add({ src: 'https://other.example/run.html' }, async f => { const w = f.contentWindow; " ++
        "note(await ask(w, 'String([localStorage.getItem(\"mine\"), localStorage.getItem(\"theirs\"), document.cookie])')); await ask(w, 'localStorage.setItem(\"framed\", 1); document.cookie = \"lax=1\"; document.cookie = \"none=1; SameSite=None; Secure\"'); note(await ask(w, 'document.cookie + localStorage.getItem(\"framed\")')); " ++
        "const s = await new Promise(done => add({ src: 'https://sub.site.example/run.html' }, done)); note(await ask(s.contentWindow, 'document.cookie = \"near=1\"; document.cookie')) })</script>";
    var engine = try site.open("<!doctype html><script>localStorage.setItem('theirs', 1); document.cookie = 'strict=1; SameSite=Strict'; document.cookie = 'any=1; SameSite=None; Secure'</script>", .{}, false);
    defer engine.deinit();
    try engine.navigateHtml("https://other.example/", "<!doctype html><script>localStorage.setItem('theirs', 1); document.cookie = 'strict=1; SameSite=Strict'; document.cookie = 'any=1; SameSite=None; Secure'</script>");
    try engine.navigateHtml("https://site.example/dir/page.html", html);
    for (0..6) |_| _ = try engine.tickTimers(50);
    try testing.expectEqualStrings(",,any=1|any=1; none=11|near=1", (try engine.evalJs("seen.join('|')")).string.bytes);
    try engine.navigateHtml("https://other.example/", "");
    try testing.expectEqualStrings("1,", (try engine.evalJs("String([localStorage.getItem('theirs'), localStorage.getItem('framed')])")).string.bytes);
}

test "the host learns which document asks for a file" {
    var site: Site = .{};
    defer site.deinit();
    var engine = try site.open("<!doctype html>" ++ frames.helpers ++ "<script>add({ src: 'https://other.example/run.html' }, f => f.contentWindow.postMessage('new Image().src = \"/i.png\"; location = \"https://third.example/run.html\"; \"later\"', '*')); " ++
        "const f = document.createElement('iframe'); f.setAttribute('sandbox', 'allow-scripts'); f.srcdoc = '<img src=/s.png>'; document.body.append(f); add({ srcdoc: '<img src=/d.png>' })</script>", .{}, false);
    defer engine.deinit();
    for ([_][]const u8{
        "https://site.example/dir/page.html https://other.example/run.html\n",
        "https://other.example/run.html foreign https://other.example/i.png\n",
        "https://other.example/run.html foreign https://third.example/run.html\n",
        "https://site.example/dir/page.html opaque foreign https://site.example/s.png\n",
        "https://site.example/dir/page.html https://site.example/d.png\n",
    }) |line| if (std.mem.indexOf(u8, site.askers.items, line) == null) {
        std.debug.print("missing {s}got\n{s}\n", .{ line, site.askers.items });
        return error.TestUnexpectedResult;
    };
}

test "a document without a server is of the one that sent the frame there" {
    const Case = struct { policy: ?[]const u8 = null, script: []const u8, asked: []const []const u8 = &.{}, not_asked: []const u8 = "", said: ?[]const u8 = null };
    for ([_]Case{
        // The page allows only its own pictures, and the frame says nothing of them.
        .{
            .policy = "img-src 'self'",
            .script = "add(" ++ other ++ ", f => f.contentWindow.postMessage('location = \"data:text/html,<img src=https://other.example/1.png>\"; \"later\"', '*'))",
            .asked = &.{"https://other.example/run.html opaque foreign https://other.example/1.png\n"},
        },
        // The other way around, with a sandbox.
        .{
            .script = "add({ src: 'sandbox.html' }, f => f.contentWindow.postMessage('location = \"data:text/html,<script src=https://other.example/x.js></script><script src=https://site.example/s.js></script><form></form><script>document.forms[0].submit()</script>\"; \"later\"', '*'))",
            .asked = &.{"https://site.example/dir/sandbox.html opaque foreign https://site.example/s.js\n"},
            .not_asked = "x.js",
            .said = "form blocked: the frame is sandboxed",
        },
        // Of the same origin, but with a policy of its own.
        .{
            .script = "add({ src: 'no-images.html' }, f => f.contentWindow.postMessage('location = \"data:text/html,<img src=https://site.example/2.png><script src=https://site.example/s.js></script>\"; \"later\"', '*'))",
            .asked = &.{"https://site.example/dir/no-images.html opaque foreign https://site.example/s.js\n"},
            .not_asked = "2.png",
        },
        .{
            .script = "add({ src: 'no-images.html' }, f => { f.onload = () => { f.contentDocument.body.innerHTML = '<img src=https://site.example/3.png>'; new Image().src = 'https://site.example/4.png' }; f.contentWindow.postMessage('location = \"about:blank\"; \"later\"', '*') })",
            .asked = &.{"https://site.example/dir/page.html https://site.example/4.png\n"},
            .not_asked = "3.png",
        },
        // Nobody knows its policies any more.
        .{
            .script = "add({ src: 'a.html' }, f => { add({}); f.contentWindow.eval('parent.frames[1].location = \"data:text/html,<img src=https://site.example/5.png>\"; frameElement.remove()') })",
            .not_asked = "5.png",
            .said = "navigation stopped: the document that asked for it is gone",
        },
    }) |case| for ([_]bool{ false, true }) |stress| {
        errdefer std.debug.print("{s}\n", .{case.script});
        // The end of a script in the text of another one.
        const script = try std.mem.replaceOwned(u8, testing.allocator, case.script, "</script>", "<\\/script>");
        defer testing.allocator.free(script);
        const html = try std.mem.concat(testing.allocator, u8, &.{ "<!doctype html>", frames.helpers, "<script>", script, "</script>" });
        defer testing.allocator.free(html);
        var site: Site = .{};
        defer site.deinit();
        var engine = try site.open(html, .{ .content_security_policy = case.policy }, stress);
        defer engine.deinit();
        errdefer std.debug.print("{s}\n", .{site.askers.items});
        for (case.asked) |line| try testing.expect(std.mem.indexOf(u8, site.askers.items, line) != null);
        if (case.not_asked.len > 0) try testing.expect(std.mem.indexOf(u8, site.askers.items, case.not_asked) == null);
        const wanted = case.said orelse continue;
        const console = engine.consoleRing();
        for (0..console.len()) |i| {
            if (std.mem.eql(u8, console.get(i).?.message, wanted)) break;
        } else return error.NotSaid;
    };
}
