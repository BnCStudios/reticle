//! What script can do to the objects of the page that stand for something of the engine: calling
//! their members on other objects, and setting properties that look like the engine's.

const std = @import("std");
const engine_mod = @import("engine");
const input_support_mod = @import("tests/input_support.zig");

const BrowserEngine = engine_mod.BrowserEngine;
const testing = std.testing;
const expectJs = input_support_mod.expectJs;

/// One object of each kind, by name.
const objects =
    \\var made = {}, el = document.createElement('input'), box = document.createElement('div');
    \\box.className = 'a'; box.append(el, 'text', document.createComment('c'));
    \\document.body.append(box);
    \\made.document = document; made.input = el; made.text = box.childNodes[1]; made.shadow = document.createElement('p').attachShadow({ mode: 'open' });
    \\made.nodes = box.childNodes; made.children = box.children; made.classes = box.classList;
    \\made.attributes = box.attributes; made.attribute = box.attributes[0]; made.style = getComputedStyle(box);
    \\made.local = localStorage; made.session = sessionStorage;
    \\made.controller = new AbortController(); made.signal = made.controller.signal;
    \\made.source = new EventSource('https://example.test/events'); made.socket = new WebSocket('wss://example.test/socket');
    \\made.location = location; made.fonts = document.fonts;
    \\made.range = IDBKeyRange.bound(1, 5);
    \\made.event = new Event('x'); made.target = new EventTarget(); made.error = new DOMException('m', 'NotFoundError');
    \\caches.open('first').then(cache => { made.cache = cache });
    \\var opening = indexedDB.open('db', 1);
    \\opening.onupgradeneeded = () => {
    \\  opening.result.createObjectStore('kept').createIndex('by', 'n');
    \\  opening.result.createObjectStore('other').put({ n: 1 }, 1);
    \\};
    \\opening.onsuccess = () => {
    \\  made.database = opening.result;
    \\  made.transaction = made.database.transaction(['kept', 'other'], 'readwrite');
    \\  made.store = made.transaction.objectStore('kept');
    \\  made.index = made.store.index('by');
    \\};
;

fn open(stress: bool) !BrowserEngine {
    var limits: engine_mod.EngineLimits = .{};
    limits.js.heap.stress = stress;
    var engine = try BrowserEngine.init(testing.allocator, .{ .viewport_width = 320, .viewport_height = 240, .limits = limits });
    errdefer engine.deinit();
    try engine.navigateHtml("https://example.test/", "<!doctype html><html><body></body></html>");
    _ = try engine.evalJs(objects);
    try expectJs(&engine, "[Object.keys(made).length, 'cache' in made, 'index' in made].join()", "27,true,true");
    return engine;
}

test "members of the page's objects throw on any other object" {
    var engine = try open(false);
    defer engine.deinit();
    try expectJs(&engine,
        \\var accepted = [], waiting = 0, tried = 0, seen = new Set();
        \\function attempt(label, call, receiver) {
        \\  tried++;
        \\  try { var result = call.call(receiver, 'x', 'y', 'z') } catch (e) {
        \\    if (!(e instanceof TypeError)) accepted.push(label + ' threw ' + e.name);
        \\    return;
        \\  }
        \\  if (!(result instanceof Promise)) return accepted.push(label);
        \\  waiting++;
        \\  result.then(() => accepted.push(label), e => { waiting--; if (!(e instanceof TypeError)) accepted.push(label + ' rejected ' + e.name) });
        \\}
        \\function members(name, of) {
        \\  for (var at = of; at && at !== Object.prototype && at !== Error.prototype; at = Object.getPrototypeOf(at)) for (var key of Object.getOwnPropertyNames(at)) {
        \\    var d = Object.getOwnPropertyDescriptor(at, key);
        \\    // These do nothing instead: Web IDL, [LegacyLenientThis].
        \\    if (['constructor', 'onmouseenter', 'onmouseleave', 'onreadystatechange'].includes(key)) continue;
        \\    for (var kind of ['value', 'get', 'set']) {
        \\      var f = d[kind];
        \\      if (typeof f !== 'function' || seen.has(f) || Array.prototype[key] === f) continue;
        \\      seen.add(f);
        \\      var foreign = { undefined: undefined, null: null, number: 1, string: 's', array: [], function: function () {}, plain: {}, heir: Object.create(of), other: name === 'signal' ? made.controller : made.signal };
        \\      for (var r in foreign) attempt(name + ' ' + kind + ' ' + key + ' on ' + r, f, foreign[r]);
        \\    }
        \\  }
        \\}
        \\var left = Object.keys(made).map(name => [name, made[name]]);
        \\for (var i of Object.getOwnPropertyNames(window)) if (typeof window[i] === 'function' && window[i].prototype instanceof Node) left.push([i, window[i].prototype]);
        \\left.length > 90
    , "true");
    // One script may not do so much.
    for (0..100) |_| _ = try engine.evalJs("for (var i = 0; i < 4 && left.length; i++) members(...left.pop())");
    try expectJs(&engine, "[left.length, tried > 1000].join()", "0,true");
    try expectJs(&engine, "[accepted.length, waiting].join() + ' ' + accepted.join('\\n')", "0,0 ");
}

test "script does not see what the engine keeps in its objects" {
    var engine = try open(false);
    defer engine.deinit();
    try expectJs(&engine,
        \\var shown = [];
        \\for (var name in made) for (var at = made[name]; at && at !== Object.prototype; at = Object.getPrototypeOf(at)) {
        \\  for (var key of Reflect.ownKeys(at)) if (typeof key === 'string' && key.startsWith('__')) shown.push(name + ' ' + key);
        \\}
        \\shown.join()
    , "");
}

test "without the names of what stands for a node nothing changes" {
    var engine = try open(false);
    defer engine.deinit();
    try expectJs(&engine,
        \\var names = ['__zbe_nid', '__zbe_style_of', '__zbe_storage_area', '__zbe_signal_id'], out = [];
        \\for (var name in made) for (var n of names) delete made[name][n];
        \\out.push(made.classes.length, made.attributes.length, made.attribute.value, made.attribute.ownerElement === box, made.style.display, made.nodes.length);
        \\for (var n of names) document[n] = box[n] = 1;
        \\made.classes.add('b'); made.attribute.value += 'c';
        \\out.push(box.className, document.documentElement.className);
        \\out.join()
    , "1,1,a,true,block,3,a bc,");
}

test "a closed shadow root stays closed" {
    var engine = try open(false);
    defer engine.deinit();
    try expectJs(&engine,
        \\var host = document.createElement('p'), secret = host.attachShadow({ mode: 'closed' });
        \\secret.innerHTML = '<b>hidden</b>';
        \\function getter(of, name) { return Object.getOwnPropertyDescriptor(of, name).get }
        \\var tried = 0, seen = [], reads = [getter(ShadowRoot.prototype, 'innerHTML'), getter(Element.prototype, 'innerHTML'), getter(Node.prototype, 'textContent'), getter(Node.prototype, 'firstChild')];
        \\for (var id = 0; id < 40; id++) for (var forged of [{ __zbe_nid: id }, Object.assign(Object.create(ShadowRoot.prototype), { __zbe_nid: id }), Object.assign(host.cloneNode(), { __zbe_nid: id })]) for (var read of reads) {
        \\  tried++;
        \\  try { var got = read.call(forged); if (got) seen.push(got) } catch (e) { if (!(e instanceof TypeError)) seen.push(e) }
        \\}
        \\[tried, seen.length, host.shadowRoot, secret.textContent].join()
    , "480,0,,hidden");
}

test "members of one kind of node throw on another" {
    var engine = try open(false);
    defer engine.deinit();
    try expectJs(&engine,
        \\var text = made.text, out = [];
        \\for (var [of, name, node] of [[ShadowRoot.prototype, 'host', box], [HTMLInputElement.prototype, 'checked', box], [HTMLElement.prototype, 'focus', text], [Element.prototype, 'shadowRoot', document],
        \\  [Element.prototype, 'attachShadow', made.shadow], [HTMLFormElement.prototype, 'submit', el], [HTMLInputElement.prototype, 'select', box], [Document.prototype, 'cookie', box]]) {
        \\  var member = Object.getOwnPropertyDescriptor(of, name), call = member.get || member.value;
        \\  try { call.call(node, { mode: 'open' }); out.push(name + ' worked') } catch (e) { out.push(e.message) }
        \\}
        \\[out.length, [...new Set(out)]].join()
    , "8,Illegal invocation");
}

test "the methods of event targets work on the window and on targets of the page" {
    var engine = try open(false);
    defer engine.deinit();
    try expectJs(&engine,
        \\var seen = [], add = EventTarget.prototype.addEventListener, send = EventTarget.prototype.dispatchEvent;
        \\var object = { handleEvent(e) { seen.push(this === object, e.target === window) } };
        \\add.call(window, 'one', object); add.call(undefined, 'two', e => seen.push(e.type), { once: true });
        \\window.addEventListener.call(box, 'three', e => seen.push(e.currentTarget === box));
        \\send.call(window, new Event('one')); send.call(null, new Event('two')); send.call(window, new Event('two')); box.dispatchEvent(new Event('three'));
        \\removeEventListener('one', object); dispatchEvent(new Event('one'));
        \\class Own extends EventTarget {}
        \\var own = new Own(); own.addEventListener('x', () => {}); made.attribute.addEventListener('x', () => {});
        \\seen.push(own.dispatchEvent(new Event('x')));
        \\for (var wrong of [{}, Object.create(window), Object.create(box), made.signal]) try { add.call(wrong, 'x', object); seen.push('added') } catch (e) { seen.push(e.name) }
        \\seen.join()
    , "true,true,two,true,true,TypeError,TypeError,TypeError,TypeError");
}

test "properties that script sets do not make an object stand for something else" {
    var engine = try open(false);
    defer engine.deinit();
    try expectJs(&engine,
        \\var out = [], names = ['nid', 'style_of', 'storage_area', 'signal_id', 'es_id', 'ws_id', 'tx_id', 'store_name', 'idb_kr', 'idb_closed', 'cache_name'];
        \\for (var name in made) for (var n of names) for (var v of [1, 0, -1, 1e300, NaN, 'other', true]) made[name]['__zbe_' + n] = v;
        \\for (var o of [made.database, made.store, made.index, made.transaction]) { o.name = 'other'; o.mode = 'readonly'; }
        \\made.range.lower = 3; made.range.upper = 4;
        \\out.push(made.range.includes(1), made.range.includes(6));
        \\out.push(el.parentNode === box, el.nodeName, made.style.display, document.body.lastChild === box);
        \\localStorage.setItem('k', 'local'); out.push(sessionStorage.getItem('k'), localStorage.length);
        \\made.controller.signal = AbortSignal.timeout(1000); made.controller.abort(); out.push(made.signal.aborted, made.controller.signal.aborted);
        \\made.socket.close(); out.push(made.socket.readyState, made.source.readyState);
        \\out.join()
    , "true,false,true,INPUT,block,true,,12,true,false,3,0");
    try expectJs(&engine,
        \\var later = [];
        \\var tx = made.database.transaction('kept', 'readwrite'), store = tx.objectStore('kept');
        \\store.name = 'other'; store.__zbe_tx_id = 0; tx.__zbe_tx_id = 0;
        \\store.count().onsuccess = e => later.push('stored ' + e.target.result);
        \\var other = tx.objectStore('kept').index('by'); other.name = 'none'; other.__zbe_store_name = 'other';
        \\other.count().onsuccess = e => later.push('indexed ' + e.target.result);
        \\made.cache.put('/a', new Response('b')).then(() => caches.open('other')).then(c => c.keys()).then(k => later.push('cached ' + k.length));
        \\'started'
    , "started");
    try expectJs(&engine, "later.join()", "cached 0,stored 0,indexed 0");
    try expectJs(&engine,
        \\['__zbe_nid', '__zbe_style_of'].map(name => {
        \\  var fake = { [name]: 1 };
        \\  try { return Object.getOwnPropertyDescriptor(Node.prototype, 'nodeName').get.call(fake) } catch (e) { return e.name }
        \\}).join()
    , "TypeError,TypeError");
}

test "what the engine keeps in objects is not freed too early" {
    var engine = try open(true);
    defer engine.deinit();
    try expectJs(&engine,
        \\var style = getComputedStyle(document.body.appendChild(document.createElement('i'))), stop = new AbortController(), aborted = 0;
        \\stop.signal.addEventListener('abort', () => aborted++); stop.signal = null;
        \\for (var i = 0; i < 50; i++) document.createElement('p').setAttribute('t' + i, 'v' + i);
        \\stop.abort();
        \\[aborted, style.display, el.parentNode === box, made.style.display, made.attribute.ownerElement === box, made.attribute.value, made.classes === box.classList, made.nodes[0] === el].join()
    , "1,inline,true,block,true,a,true,true");
    try expectJs(&engine, "var n = 0; made.cache.keys().then(k => { n = 1 + k.length }); 'started'", "started");
    try expectJs(&engine, "n", "1");
    try expectJs(&engine,
        \\var got = [], store = made.database.transaction('kept', 'readwrite').objectStore('kept'), index = store.index('by');
        \\store.put({ n: 2 }, 7).onsuccess = e => got.push(e.target.result);
        \\index.count().onsuccess = e => got.push(e.target.result);
        \\var range = IDBKeyRange.bound('a' + 1, 'b' + 2); store.count(IDBKeyRange.bound('a' + 1, 'b' + 2)).onsuccess = e => got.push(e.target.result);
        \\for (var i = 0; i < 50; i++) document.createElement('p').setAttribute('t' + i, 'v' + i);
        \\[range.includes('a2'), made.range.includes(6)].join()
    , "true,false");
    try expectJs(&engine, "got.join()", "7,1,0");
}

test "the number of records that script asks for can be any number" {
    var engine = try open(false);
    defer engine.deinit();
    try expectJs(&engine,
        \\var got = [], s = made.database.transaction('other').objectStore('other');
        \\for (var n of [1.9, 1, 0, undefined, 4294967295]) for (var m of ['getAll', 'getAllKeys']) s[m](null, n).onsuccess = e => got.push(e.target.result.length);
        \\for (var n of [Infinity, 1e300, NaN, -1]) for (var m of ['getAll', 'getAllKeys']) try { s[m](null, n); got.push('done') } catch (e) { got.push(e instanceof TypeError) }
        \\'started'
    , "started");
    try expectJs(&engine, "got.join()", "true,true,true,true,true,true,true,true,1,1,1,1,1,1,1,1,1,1");
}

test "the inspector shows what script put into an object, under any name" {
    var engine = try open(false);
    defer engine.deinit();
    const shown = try engine.devtoolsDispatch(testing.allocator,
        \\{"id":1,"method":"Runtime.evaluate","params":{"expression":"made.range.__zbe_own = 1; made.range","returnByValue":true}}
    );
    defer testing.allocator.free(shown);
    try testing.expect(std.mem.indexOf(u8, shown, "{\"lower\":1,\"upper\":5,\"lowerOpen\":false,\"upperOpen\":false,\"__zbe_own\":1}") != null);
}
