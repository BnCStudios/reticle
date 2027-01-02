//! `customElements`: what scripts can define, and when their elements hear of it.

const std = @import("std");
const engine_mod = @import("engine");
const Client = @import("cdp_client.zig").Client;

const BrowserEngine = engine_mod.BrowserEngine;
const testing = std.testing;

const page_url = "https://site.example/a";

const helpers =
    \\<script>
    \\const log = [], errors = [];
    \\onerror = (text, file, line, column, error) => { errors.push(error && error.name || text); return true };
    \\const thrown = (f) => { try { f(); return 'nothing' } catch (e) { return e.name + (e instanceof DOMException ? ' DOM' : '') } };
    \\const take = () => log.splice(0).join();
    \\const told = (name, ...observed) => class extends HTMLElement {
    \\  static observedAttributes = observed;
    \\  constructor() { super(); log.push(name + ' new ' + this.id) }
    \\  connectedCallback() { log.push(name + ' in ' + this.id) }
    \\  disconnectedCallback() { log.push(name + ' out ' + this.id) }
    \\  adoptedCallback(from, to) { log.push(name + ' moved ' + (from === document) + (to === document)) }
    \\  attributeChangedCallback(key, old, now, space) { log.push([name, key, old, now, space].join(' ')) }
    \\};
    \\</script>
;

fn open(html: []const u8, stress: bool) !BrowserEngine {
    var limits: engine_mod.EngineLimits = .{};
    limits.js.heap.stress = stress;
    var engine = try BrowserEngine.init(testing.allocator, .{ .limits = limits });
    errdefer engine.deinit();
    try engine.navigateHtml(page_url, html);
    _ = try engine.tickTimers(50);
    return engine;
}

/// Each page leaves its answer in `out`, with and without a collection wherever there can be one.
fn expectPages(cases: []const struct { []const u8, []const u8 }) !void {
    var failed = false;
    for ([_]bool{ false, true }) |stress| for (cases) |case| {
        const body, const expected = case;
        const html = try std.mem.concat(testing.allocator, u8, &.{ "<!doctype html>" ++ helpers ++ "<body>", body });
        defer testing.allocator.free(html);
        var engine = try open(html, stress);
        defer engine.deinit();
        const result = try engine.evalJs("String(window.out)");
        if (std.mem.eql(u8, result.string.bytes, expected)) continue;
        std.debug.print("{s}\n  stress   {}\n  expected {s}\n  got      {s}\n", .{ body, stress, expected, result.string.bytes });
        for (0..engine.state.console.len()) |i| std.debug.print("  console  {s}\n", .{engine.state.console.get(i).?.message});
        failed = true;
    };
    try testing.expect(!failed);
}

fn expectAll(cases: []const struct { []const u8, []const u8 }) !void {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const pages = try arena.allocator().dupe(@TypeOf(cases[0]), cases);
    for (pages) |*page| page[0] = try std.mem.concat(arena.allocator(), u8, &.{ "<script>", page[0], "</script>" });
    try expectPages(@ptrCast(pages));
}

test "a registry tells what was defined" {
    try expectAll(&.{
        .{ "class A extends HTMLElement {} const made = customElements.define('a-b', A); out = [made, customElements.get('a-b') === A, customElements.get('a-c'), customElements.getName(A), customElements.getName(class extends A {})].join()", ",true,,a-b," },
        .{ "out = [customElements === window.customElements, customElements instanceof CustomElementRegistry, String(customElements), thrown(() => new CustomElementRegistry()), customElements.get('')].join()", "true,true,[object CustomElementRegistry],TypeError," },
        .{ "const d = Object.getOwnPropertyDescriptor(window, 'customElements'); out = [typeof d.get, d.set, d.enumerable, customElements.define.length, customElements.get.length, customElements.whenDefined.length].join()", "function,,true,2,1,1" },
        .{ "const C = CustomElementRegistry.prototype; out = [thrown(() => C.get.call({}, 'a-b')), thrown(() => customElements.getName({})), thrown(() => customElements.getName()), thrown(() => customElements.define('a-b'))].join()", "TypeError,TypeError,TypeError,TypeError" },
    });
}

test "a definition needs a valid name of its own and a constructor of its own" {
    try expectAll(&.{
        .{ "out = ['annotation-xml', 'color-profile', 'font-face', 'font-face-src', 'font-face-uri', 'font-face-format', 'font-face-name', 'missing-glyph'].map(name => thrown(() => customElements.define(name, class {}))).every(text => text === 'SyntaxError DOM')", "true" },
        .{ "out = ['', 'a', 'div', '-', 'A-b', 'a-B', '1-a', '-a', 'a-b c', 'a-b/', 'a-b>', 'a-\\0', 'a-\\t', '\\u00e9-a'].filter(name => thrown(() => customElements.define(name, class {})) !== 'SyntaxError DOM').length", "0" },
        .{ "const names = ['a-', 'a-b', 'a--b', 'a1-2', 'a-.', 'a-_', 'a-\\u00b7', 'a-\\u00e9', 'e\\u203f-', 'a-\\u2070', 'a-\\u4e2d\\u6587', 'emotion-\\u{1f60d}', 'font-face-x']; out = names.filter(name => { const C = class extends HTMLElement {}; customElements.define(name, C); return customElements.get(name) === C && new C().localName === name }).length === names.length", "true" },
        .{ "class A extends HTMLElement {} customElements.define('a-b', A); out = [thrown(() => customElements.define('a-b', class extends HTMLElement {})), thrown(() => customElements.define('a-c', A)), customElements.get('a-c'), customElements.get('a-b') === A].join()", "NotSupportedError DOM,NotSupportedError DOM,,true" },
        .{ "out = [1, {}, 'f', null, () => {}, ({ m() {} }).m, async function () {}].map(c => thrown(() => customElements.define('a-b', c))).join()", "TypeError,TypeError,TypeError,TypeError,TypeError,TypeError,TypeError" },
        // A callable proxy and a bound function do have constructors.
        .{ "class A extends HTMLElement {} customElements.define('a-b', new Proxy(A, {})); out = customElements.get('a-b') !== A", "true" },
        .{ "const E = (prototype) => { const f = function () {}; f.prototype = prototype; return f }; out = [thrown(() => customElements.define('a-b', E(1))), thrown(() => customElements.define('a-b', E({ connectedCallback: 1 }))), thrown(() => customElements.define('a-b', E({ get adoptedCallback() { throw new RangeError() } }))), customElements.get('a-b')].join()", "TypeError,TypeError,RangeError," },
        // Checks come before anything of the constructor is read.
        .{ "let reads = 0; const C = new Proxy(class {}, { get(t, k) { reads++; return t[k] } }); thrown(() => customElements.define('bad', C)); out = reads", "0" },
    });
}

test "define reads a constructor in order, and once" {
    try expectAll(&.{
        .{
            "const see = (target) => new Proxy(target, { get(t, k) { log.push(k); return t[k] } }); function A() {} A.formAssociated = true; A.observedAttributes = ['x']; A.prototype = see({ attributeChangedCallback() {} }); customElements.define('a-b', see(A)); out = take()",
            "prototype,connectedCallback,disconnectedCallback,adoptedCallback,attributeChangedCallback,observedAttributes,disabledFeatures,formAssociated,formAssociatedCallback,formResetCallback,formDisabledCallback,formStateRestoreCallback",
        },
        .{ "let n = 0; class A extends HTMLElement { static get observedAttributes() { n++; return ['x'] } } customElements.define('a-b', A); out = n", "0" },
        .{ "const of = (value) => class extends HTMLElement { attributeChangedCallback() {} static observedAttributes = value }; out = [1, {}, null, [Symbol()]].map(v => thrown(() => customElements.define('a-b', of(v)))).join()", "TypeError,TypeError,TypeError,TypeError" },
        .{ "class A extends HTMLElement { attributeChangedCallback(k) { log.push(k) } static get observedAttributes() { return (function* () { yield 'x'; yield 'y' })() } } customElements.define('a-b', A); const a = new A(); for (const k of 'xyz') a.setAttribute(k, 1); out = take()", "x,y" },
        // What a definition is made of does not change later.
        .{ "const names = ['x']; class A extends HTMLElement { connectedCallback() { log.push('first') } attributeChangedCallback(k) { log.push(k) } static observedAttributes = names } customElements.define('a-b', A); names.push('y'); A.prototype.connectedCallback = () => log.push('second'); const a = new A(); a.setAttribute('x', 1); a.setAttribute('y', 1); document.body.append(a); out = take()", "x,first" },
        // Nothing can be defined in the middle of a definition.
        .{ "class A extends HTMLElement { static get disabledFeatures() { log.push(thrown(() => customElements.define('a-c', class extends HTMLElement {}))); return [] } } customElements.define('a-b', A); customElements.define('a-c', class extends HTMLElement {}); out = take() + !!customElements.get('a-c')", "NotSupportedError DOMtrue" },
        .{ "class A extends HTMLElement { static get disabledFeatures() { throw new RangeError() } } out = [thrown(() => customElements.define('a-b', A)), customElements.get('a-b'), thrown(() => customElements.define('a-b', class extends HTMLElement {}))].join()", "RangeError,,nothing" },
    });
}

test "whenDefined waits for a definition" {
    try expectAll(&.{
        .{ "class A extends HTMLElement {} const p = customElements.whenDefined('a-b'); p.then(c => { out = [c === A, p === customElements.whenDefined('a-b')].join() }); out = 'early'; setTimeout(() => customElements.define('a-b', A), 5)", "true,false" },
        .{ "const p = customElements.whenDefined('a-b'); out = [p === customElements.whenDefined('a-b'), p === customElements.whenDefined('a-c'), p instanceof Promise].join()", "true,false,true" },
        .{ "class A extends HTMLElement {} customElements.define('a-b', A); customElements.whenDefined('a-b').then(c => { out = c === A })", "true" },
        .{ "out = []; for (const name of ['', 'a', 'A-b', 'font-face']) customElements.whenDefined(name).catch(e => out.push(e.name, e instanceof DOMException))", "SyntaxError,true,SyntaxError,true,SyntaxError,true,SyntaxError,true" },
        .{ "customElements.whenDefined({ toString() { throw new RangeError() } }).catch(e => { out = e.name })", "RangeError" },
        // The elements of the page are upgraded first.
        .{ "document.body.append(document.createElement('a-b')); customElements.whenDefined('a-b').then(() => { log.push('promise'); out = take() }); customElements.define('a-b', told('a')); log.push('end')", "a new ,a in ,end,promise" },
    });
}

test "a definition upgrades the elements of the page in the order of the tree" {
    try expectPages(&.{
        .{
            "<a-b id=1><a-b id=2></a-b></a-b><div id=host><a-b id=6></a-b></div><a-b id=7></a-b><template><a-b id=8></a-b></template><script>" ++
                "const r = host.attachShadow({ mode: 'closed' }); r.innerHTML = '<a-b id=3></a-b><div><a-b id=5></a-b></div>'; r.lastChild.insertAdjacentHTML('beforebegin', '<a-b id=4></a-b>'); const gone = document.createElement('a-b'); gone.id = 9; customElements.define('a-b', told('a')); out = take()</script>",
            "a new 1,a in 1,a new 2,a in 2,a new 3,a in 3,a new 4,a in 4,a new 5,a in 5,a new 6,a in 6,a new 7,a in 7",
        },
        // Attributes come before the connection, in their order, and only those asked for.
        .{ "<a-b id=1 x=1 y=2 z=3></a-b><script>customElements.define('a-b', told('a', 'z', 'x')); out = take()</script>", "a new 1,a x  1 ,a z  3 ,a in 1" },
        .{ "<a-b id=1></a-b><script>const e = document.querySelector('a-b'), A = told('a'); out = [e instanceof HTMLElement, e.constructor.name]; customElements.define('a-b', A); out.push(e instanceof A, document.querySelector('a-b') === e); out = out.join()</script>", "true,HTMLElement,true,true" },
        // What the constructor of an element of the parser does wrong leaves an unknown one.
        .{ "<script>customElements.define('a-b', class extends HTMLElement { constructor() { super(); throw new RangeError() } })</script><a-b id=1></a-b><script>const e = document.querySelector('a-b'); out = [e instanceof HTMLUnknownElement, e.id, errors].join()</script>", "true,1,RangeError" },
        // Microtasks run after each of them, and so do the callbacks for what those change.
        .{ "<script>customElements.define('a-b', class extends HTMLElement { static observedAttributes = ['k']; constructor() { super(); Promise.resolve().then(() => this.setAttribute('k', 1)) } attributeChangedCallback() { log.push('k') } })</script><a-b id=1></a-b><a-b></a-b><script>out = take()</script>", "k,k" },
        // They cannot write where the parser reads.
        .{ "<script>customElements.define('a-b', class extends HTMLElement { constructor() { super(); for (const f of ['open', 'write', 'writeln', 'close']) log.push(thrown(() => document[f]('x'))) } connectedCallback() { log.push(thrown(() => document.write('x'))) } })</script><a-b></a-b><script>document.write('<a-b></a-b>'); out = [document.querySelectorAll('a-b').length, log.length, new Set(log).size, log[0]].join()</script>", "2,10,1,InvalidStateError DOM" },
        // The parser makes those of later scripts after them.
        .{ "<script>customElements.define('a-b', class extends HTMLElement { constructor() { super(); log.push(this.id + this.childNodes.length) } connectedCallback() { log.push('in') } })</script><a-b id=1><i></i></a-b><script>log.push('script')</script><a-b id=2></a-b><script>out = take()</script>", "11,in,script,20,in" },
    });
}

test "upgrade works on trees that are not in the page" {
    try expectAll(&.{
        .{ "const d = document.createElement('div'); const a = d.appendChild(document.createElement('a-b')), b = d.appendChild(document.createElement('a-b')); a.id = 'a'; b.id = 'b'; a.attachShadow({ mode: 'open' }).append(Object.assign(document.createElement('a-b'), { id: 'c' })); customElements.define('a-b', told('x')); log.push('defined'); customElements.upgrade(d); customElements.upgrade(d); out = take()", "defined,x new a,x new c,x new b" },
        .{ "out = [thrown(() => customElements.upgrade()), thrown(() => customElements.upgrade({})), customElements.upgrade(document)].join()", "TypeError,TypeError," },
        // An element that is not upgraded yet is when it gets into the page.
        .{ "const a = document.createElement('a-b'); customElements.define('a-b', told('x')); log.push('defined'); document.body.append(a); out = take()", "defined,x new ,x in " },
    });
}

test "elements hear of the page and of their attributes" {
    try expectAll(&.{
        .{ "customElements.define('a-b', told('a', 'k')); const a = document.createElement('a-b'); document.body.append(a); a.remove(); document.body.append(a); const d = document.createElement('div'); d.append(a); document.body.append(d); document.body.innerHTML = ''; out = take()", "a new ,a in ,a out ,a in ,a out ,a in ,a out " },
        .{ "customElements.define('a-b', told('a', 'k', 'class', 'style')); const a = document.createElement('a-b'); take(); a.setAttribute('k', 1); a.setAttribute('k', 1); a.setAttribute('other', 1); a.toggleAttribute('k'); a.className = 'c'; a.classList.add('d'); a.setAttributeNS('urn:x', 'p:k', 2); a.removeAttribute('none'); a.removeAttribute('class'); a.style.color = 'red'; out = take()", "a k  1 ,a k 1 1 ,a k 1  ,a class  c ,a class c c d ,a k  2 urn:x,a class c d  ,a style  color: red; " },
        // Before the next statement, but after all of the call.
        .{ "class A extends HTMLElement { connectedCallback() { log.push(this.parentNode.childNodes.length) } } customElements.define('a-b', A); const d = document.createElement('div'); document.body.append(d); d.append(new A(), new A(), 'x'); log.push('next'); d.innerHTML = '<a-b></a-b><a-b></a-b>'; out = take()", "3,3,next,2,2" },
        // `adoptedCallback` goes between the other two.
        .{ "customElements.define('a-b', told('a')); const a = document.createElement('a-b'); document.body.append(a); take(); const d = document.implementation.createHTMLDocument(''); d.body.append(a); out = take(); document.adoptNode(a); out += '|' + take()", "a out ,a moved truefalse,a in |a out ,a moved falsetrue" },
        .{ "customElements.define('a-b', told('a', 'k')); document.body.innerHTML = '<a-b id=1 k=v></a-b>'; const c = document.body.firstChild.cloneNode(true); out = take()", "a new 1,a k  v ,a in 1,a new 1,a k  v " },
    });
}

test "callbacks can change what they hear of" {
    try expectAll(&.{
        // The inner changes are told of before the call that made them returns.
        .{ "class A extends HTMLElement { static observedAttributes = ['k']; connectedCallback() { log.push('in'); this.setAttribute('k', 1); log.push('set'); this.remove(); log.push('removed') } disconnectedCallback() { log.push('out') } attributeChangedCallback() { log.push('k') } } customElements.define('a-b', A); document.body.append(new A()); out = take()", "in,k,set,out,removed" },
        // The second one is upgraded after it left.
        .{ "class A extends HTMLElement { connectedCallback() { const next = this.nextSibling; log.push('in ' + this.id); if (next) next.remove() } disconnectedCallback() { log.push('out ' + this.id) } } customElements.define('a-b', A); document.body.innerHTML = '<a-b id=1></a-b><a-b id=2></a-b><a-b id=3></a-b>'; out = take()", "in 1,in 3" },
        .{ "let n = 0; class A extends HTMLElement { static observedAttributes = ['k']; attributeChangedCallback(k, old, now) { if (++n < 50) this.setAttribute('k', n) } } customElements.define('a-b', A); new A().setAttribute('k', 0); out = n", "50" },
        // An error is reported and stops nothing else.
        .{ "class A extends HTMLElement { connectedCallback() { log.push('in ' + this.id); throw new RangeError() } } customElements.define('a-b', A); document.body.innerHTML = '<a-b id=1></a-b><a-b id=2></a-b>'; log.push('next'); out = take() + errors.join()", "in 1,in 2,nextRangeError,RangeError" },
        // The change stays when the call that made it throws.
        .{ "customElements.define('a-b', told('a')); const a = document.createElement('a-b'), d = document.createElement('div'); document.body.append(d); take(); out = thrown(() => d.append(a, d)) + take()", "HierarchyRequestError DOM" },
        // One that waits for its upgrade gets it before the script that moved it goes on.
        .{ "document.body.innerHTML = '<a-b id=1></a-b><a-b id=2></a-b>'; class A extends HTMLElement { constructor() { super(); log.push('new ' + this.id); const next = document.getElementById('2'); next.remove(); document.body.append(next); log.push('end ' + this.id) } } customElements.define('a-b', A); out = take()", "new 1,new 2,end 2,end 1" },
        // Elements with callbacks to come are kept, whoever has them.
        .{ "class A extends HTMLElement { disconnectedCallback() { log.push(this.textContent) } } customElements.define('a-b', A); const d = document.createElement('div'); document.body.append(d); d.innerHTML = '<a-b>1</a-b><a-b>2</a-b><a-b>3</a-b>'; d.innerHTML = ''; out = take()", "1,2,3" },
    });
}

test "a class makes elements with new and with createElement" {
    try expectAll(&.{
        .{ "class A extends HTMLElement { constructor(n) { super(); this.n = n } } customElements.define('a-b', A); const a = new A(5); out = [a.n, a.localName, a.tagName, a.outerHTML, a.ownerDocument === document, a instanceof A, Object.getPrototypeOf(a) === A.prototype, a.matches('a-b')].join()", "5,a-b,A-B,<a-b></a-b>,true,true,true,true" },
        .{ "class A extends HTMLElement {} customElements.define('a-b', A); const made = [document.createElement('a-b'), document.createElement('A-B'), document.createElementNS('http://www.w3.org/1999/xhtml', 'p:a-b'), document.createElementNS('urn:x', 'a-b')]; out = made.map(e => (e instanceof A) + e.tagName).join()", "trueA-B,trueA-B,trueP:A-B,falsea-b" },
        .{ "class A extends HTMLElement {} out = [thrown(() => new A()), thrown(() => new HTMLElement()), thrown(() => HTMLElement()), thrown(() => new (class extends HTMLDivElement {})())].join()", "TypeError,TypeError,TypeError,TypeError" },
        .{ "class A extends HTMLElement {} customElements.define('a-b', A); class B extends A { get b() { return 1 } } out = thrown(() => new B()); customElements.define('a-c', B); out += new B().b + new B().localName + new A().localName + (new B() instanceof A)", "TypeError1a-ca-btrue" },
        .{ "class A extends HTMLElement {} customElements.define('a-b', A); class Other {} out = Reflect.construct(HTMLElement, [], A).localName + thrown(() => Reflect.construct(HTMLElement, [], Other)) + thrown(() => Reflect.construct(HTMLDivElement, [], A))", "a-bTypeErrorTypeError" },
        // Elements keep what script gave them.
        .{ "class A extends HTMLElement { #own = 7; get own() { return this.#own } } customElements.define('a-b', A); document.body.innerHTML = '<a-b></a-b>'; document.body.firstChild.mark = 1; out = [document.body.firstChild.own, document.body.firstChild.mark].join()", "7,1" },
    });
}

test "createElement reports what a constructor does wrong" {
    try expectAll(&.{
        .{ "class A extends HTMLElement { constructor() { super(); throw new RangeError() } } customElements.define('a-b', A); const a = document.createElement('a-b'); out = [errors, a instanceof HTMLUnknownElement, a instanceof A, a.localName, document.body.appendChild(a) === a, errors.length].join()", "RangeError,true,false,a-b,true,1" },
        .{
            "const wrong = [function () { return {} }, function () { return document.createElement('p') }, class extends HTMLElement { constructor() { super(); this.id = 1 } }, class extends HTMLElement { constructor() { super(); this.append('x') } }, class extends HTMLElement { constructor() { super(); document.body.append(this) } }, class extends HTMLElement { constructor() { super(); document.implementation.createHTMLDocument('').adoptNode(this) } }]; wrong.forEach((c, i) => { customElements.define('a-' + i, c); if (!(document.createElement('a-' + i) instanceof HTMLUnknownElement)) out = i }); window.out ??= errors.join()",
            "TypeError,NotSupportedError,NotSupportedError,NotSupportedError,NotSupportedError,NotSupportedError",
        },
        // An upgrade that fails is not tried again.
        .{ "document.body.innerHTML = '<a-b></a-b>'; const a = document.body.firstChild; class A extends HTMLElement { constructor() { super(); log.push('new'); throw new RangeError() } connectedCallback() { log.push('in') } } customElements.define('a-b', A); document.body.append(a); customElements.upgrade(a); out = [errors, take(), a instanceof A, a instanceof HTMLUnknownElement].join()", "RangeError,new,true,false" },
        .{ "document.body.innerHTML = '<a-b></a-b>'; customElements.define('a-b', class extends HTMLElement { constructor() { super(); return document.createElement('p') } }); out = errors.join()", "TypeError" },
        // `super()` returns an element once.
        .{ "document.body.innerHTML = '<a-b></a-b>'; class A extends HTMLElement { constructor() { super(); log.push(thrown(() => { Reflect.construct(HTMLElement, [], A) })) } } customElements.define('a-b', A); out = take() + errors.join()", "TypeError" },
        .{ "document.body.innerHTML = '<a-b id=1></a-b>'; let first = true; class A extends HTMLElement { constructor() { if (first) { first = false; log.push(new A().id) } super(); log.push(this.id) } } customElements.define('a-b', A); out = take() + errors.join()", "1,1TypeError" },
        .{ "class A extends HTMLElement { static disabledFeatures = ['shadow'] } customElements.define('a-b', A); out = thrown(() => new A().attachShadow({ mode: 'open' })) + thrown(() => document.createElement('a-c').attachShadow({ mode: 'open' }))", "NotSupportedError DOMnothing" },
    });
}

test "a definition can extend an element of HTML" {
    try expectAll(&.{
        .{ "class P extends HTMLParagraphElement {} customElements.define('a-p', P, { extends: 'p' }); const a = new P(), b = document.createElement('p', { is: 'a-p' }), c = document.createElement('a-p'); document.body.innerHTML = '<p is=a-p>'; out = [a.localName, a instanceof P, b instanceof P, b.hasAttribute('is'), b.outerHTML, c instanceof P, document.body.firstChild instanceof P, document.createElement('p') instanceof P, a.outerHTML, a.cloneNode() instanceof P].join()", "p,true,true,false,<p is=\"a-p\"></p>,false,true,false,<p is=\"a-p\"></p>,true" },
        .{ "const of = (name) => thrown(() => customElements.define('a-b', class extends HTMLElement {}, { extends: name })); out = [of('a-c'), of('nothing'), of('p')].join()", "NotSupportedError DOM,NotSupportedError DOM,nothing" },
        // The constructor has to be of the element's interface.
        .{ "class P extends HTMLParagraphElement {} customElements.define('a-p', P, { extends: 'div' }); out = [thrown(() => new P()), document.createElement('div', { is: 'a-p' }) instanceof P, errors.length].join()", "TypeError,false,1" },
        // `is` only counts when the element is made.
        .{ "customElements.define('a-p', class extends HTMLParagraphElement { get custom() { return true } }, { extends: 'p' }); const p = document.createElement('p'); p.setAttribute('is', 'a-p'); document.body.append(p); const q = p.cloneNode(); out = [p.custom, q.custom].join()", "," },
        .{ "const p = document.createElement('p', { is: 'a-p' }); document.body.append(p); class P extends HTMLParagraphElement { connectedCallback() { log.push('in') } } customElements.define('a-p', P, { extends: 'p' }); out = [take(), p instanceof P, p.cloneNode() instanceof P].join()", "in,true,true" },
    });
}

test "document.write and frames have elements of their own" {
    try expectPages(&.{
        .{ "<script>customElements.define('a-b', told('a', 'k')); document.write('<a-b id=1 k=v></a-b>'); log.push('written'); out = take()</script>", "a new 1,a k  v ,a in 1,written" },
        .{ "<div></div>\n<script>\nclass A extends HTMLElement { connectedCallback() { log.push(this.childNodes.length) } }\ncustomElements.define('a-b', A);\ndocument.write('<a-b>x <b>y</b></a-b>');\nout = [document.querySelector('a-b') instanceof A, log].join();\n</script>\n</body>\n</html>\n", "true,2" },
        .{ "<script>customElements.define('a-b', told('a')); document.write('<template><a-b></a-b></template>'); const t = document.querySelector('template'); out = [t.content.firstChild.constructor.name, take()].join()</script></body>", "HTMLElement," },
        // A definition is of one window.
        .{
            "<iframe></iframe><script>const w = frames[0]; class A extends HTMLElement { constructor() { super(); log.push('new') } connectedCallback() { log.push('in ' + (this.ownerDocument === document)) } adoptedCallback(a, b) { log.push('moved ' + (b === w.document)) } } customElements.define('a-b', A);" ++
                "out = [w.customElements === customElements, w.customElements.get('a-b'), w.document.createElement('a-b') instanceof w.HTMLElement, take()]; const a = new A(); w.document.body.append(a); out.push(take(), a instanceof A, thrown(() => w.customElements.define('a-b', w.eval('(class extends HTMLElement {})')))); out = out.join()</script>",
            "false,,true,,new,moved true,in false,true,nothing",
        },
        // Its constructor can be of another one.
        .{ "<iframe></iframe><script>const w = frames[0]; class A extends HTMLElement { constructor() { super(); log.push('new') } } w.document.body.innerHTML = '<a-b></a-b>'; w.customElements.define('a-b', A); out = [take(), w.document.body.firstChild instanceof A, thrown(() => new A())].join()</script>", "new,true,TypeError" },
        // A frame that goes takes its callbacks along.
        .{ "<iframe></iframe><script>const f = document.querySelector('iframe'), w = f.contentWindow; w.log = log; w.eval('customElements.define(\"a-b\", class extends HTMLElement { connectedCallback() { log.push(\"in\") } disconnectedCallback() { log.push(\"out\") } })'); const a = w.document.createElement('a-b'); document.body.append(a); f.remove(); a.remove(); document.body.append(a); out = take()</script>", "in" },
        // Documents without a window have no registry.
        .{ "<script>customElements.define('a-b', told('a')); const d = new DOMParser().parseFromString('<a-b></a-b>', 'text/html'); d.body.append(d.createElement('a-b')); d.body.innerHTML += '<a-b></a-b>'; log.push('made'); document.body.append(d.body.firstChild); out = take()</script>", "made,a new ,a in " },
        .{ "<script>customElements.define('a-b', told('a')); const t = document.createElement('template'); t.innerHTML = '<a-b id=1></a-b>'; log.push('made'); const c = document.importNode(t.content, true); log.push('imported'); document.body.append(t.content.cloneNode(true)); out = take()</script>", "made,a new 1,imported,a new 1,a in 1" },
    });
}

test "a page that is left takes its definitions along" {
    for ([_]bool{ false, true }) |stress| {
        var engine = try open("<body>" ++ helpers ++ "<script>customElements.define('a-b', told('a')); customElements.whenDefined('a-c'); document.body.append(document.createElement('a-b'))</script>", stress);
        defer engine.deinit();
        for (0..3) |_| {
            try engine.navigateHtml(page_url, "<body><a-b></a-b>" ++ helpers ++ "<script>out = [customElements.get('a-b')]; customElements.define('a-b', told('b')); out.push(take()); out = out.join()</script>");
            const result = try engine.evalJs("out");
            try testing.expectEqualStrings(",b new ,b in ", result.string.bytes);
        }
        try testing.expect(engine.dom().nodes.custom.definitions.items.len < 3);
    }
}

test "what a host does to elements is told to them" {
    var engine = try open("<!doctype html>" ++ helpers ++ "<body><script>customElements.define('a-b', told('a', 'k'))</script><a-b id=box></a-b>", true);
    defer engine.deinit();
    _ = try engine.evalJs("take()");
    try testing.expectEqualStrings("", (try engine.evalJs("take()")).string.bytes);
    _ = try engine.evalJs("setTimeout(() => box.setAttribute('k', 1)); Promise.resolve().then(() => box.remove())");
    _ = try engine.tickTimers(50);
    try testing.expectEqualStrings("a out box", (try engine.evalJs("log.join()")).string.bytes);
}

test "an isolated world has no registry, and its changes are told to the page" {
    for ([_]bool{ false, true }) |stress| {
        var c: Client = try .init(.{ .limits = .{ .js = .{ .heap = .{ .stress = stress } } } });
        defer c.deinit();
        try c.engine.navigateHtml(page_url, "<!doctype html>" ++ helpers ++ "<body><script>customElements.define('a-b', told('a', 'k'))</script><a-b id=box></a-b>");
        _ = try c.send("Runtime.enable");
        const made = try c.send("Page.createIsolatedWorld {\"frameId\":\"F1\",\"worldName\":\"util\"}");
        const at = std.mem.indexOf(u8, made, "executionContextId\":").? + "executionContextId\":".len;
        const number = made[at..][0..std.mem.indexOfNone(u8, made[at..], "0123456789").?];
        const script = "const e = document.getElementById('box'); e.setAttribute('k', 1); e.remove(); document.body.append(document.createElement('a-b')); [customElements, e.constructor.name].join()";
        const answer = try c.send(try std.fmt.allocPrint(c.arena.allocator(), "Runtime.evaluate {{\"expression\":{f},\"contextId\":{s}}}", .{ std.json.fmt(script, .{}), number }));
        try testing.expect(std.mem.indexOf(u8, answer, "\",HTMLElement\"") != null);
        try testing.expectEqualStrings("a new box,a in box,a k  1 ,a out box,a new ,a in ", (try c.engine.evalJs("take()")).string.bytes);
    }
}

/// What `document.write` and the others do in `connectedCallback`, which says it in `log`.
const writer =
    \\<script>customElements.define('a-b', class extends HTMLElement {
    \\  connectedCallback() { log.push(thrown(() => document.write('<i>written</i>'))) }
    \\})</script>
;

test "elements of the parser cannot write into the document, those that script inserts can" {
    try expectPages(&.{
        // The parser makes the element.
        .{ writer ++ "<a-b></a-b><p></p><script>out = [take(), document.querySelectorAll('i').length, document.querySelectorAll('p').length].join()</script>", "InvalidStateError DOM,0,1" },
        // So it is for what its callbacks insert.
        .{ writer ++ "<script>customElements.define('c-d', class extends HTMLElement { connectedCallback() { this.append(document.createElement('a-b')) } })</script><c-d></c-d><script>out = [take(), document.querySelectorAll('i').length].join()</script>", "InvalidStateError DOM,0" },
        // A script inserts it while the page loads: what is written comes after the script.
        .{ writer ++ "<p></p><script>document.body.prepend(document.createElement('a-b')); out = [take(), document.querySelectorAll('p + script + i').length].join()</script>", "nothing,1" },
        // And when the page has loaded: writing opens the document anew.
        .{ writer ++ "<p></p><script>onload = () => setTimeout(() => { document.body.append(document.createElement('a-b')); document.close(); out = [take(), document.body.innerHTML].join() })</script>", "nothing,<i>written</i>" },
        .{ writer ++ "<p></p><script>onload = () => setTimeout(() => { customElements.define('e-f', class extends HTMLElement { connectedCallback() { for (const f of ['open', 'write', 'writeln', 'close']) log.push(thrown(() => document[f]('x'))) } }); document.body.append(document.createElement('e-f')); out = [take(), document.body.textContent].join() })</script>", "nothing,nothing,nothing,nothing,xx\n" },
    });
}

test "names of elements that are gone are forgotten" {
    var engine = try open("<!doctype html>" ++ helpers ++ "<body>", true);
    defer engine.deinit();
    _ = try engine.evalJs("customElements.define('a-b', told('a')); for (let i = 0; i < 300; i++) { const e = document.createElement('x-' + i); document.body.append(e); e.remove() }");
    _ = try engine.evalJs("document.body.append(document.createElement('y-y'))");
    const awaited = &engine.state.dom.defined.awaited;
    try testing.expect(awaited.contains("y-y"));
    try testing.expect(awaited.count() <= 2);
}

test "a definition that fails for want of memory leaves one answer" {
    for ([_][]const u8{ "", "customElements.define('x-other', class extends HTMLElement {});" }) |before| {
        var step: usize = 0;
        while (true) : (step += 1) {
            errdefer std.debug.print("allocation {d} after \"{s}\"\n", .{ step, before });
            var failing: testing.FailingAllocator = .init(testing.allocator, .{});
            var engine = try BrowserEngine.init(failing.allocator(), .{});
            defer engine.deinit();
            try engine.navigateHtml(page_url, "<!doctype html><body><x-a id=1></x-a><p><x-a id=2></x-a></p><script>" ++
                "var order = [], settled; const ask = () => promise.then((made) => settled = made === A); class A extends HTMLElement { constructor() { super(); order.push(this.id) } }; const promise = customElements.whenDefined('x-a'); ask()</script>");
            _ = try engine.evalJs(before);

            failing.fail_index = failing.alloc_index + step;
            const first = engine.evalJs("customElements.define('x-a', A)");
            failing.fail_index = std.math.maxInt(usize);
            const is_done = if (first) |_| !failing.has_induced_failure else |_| false;

            // Jobs of the script that failed may be lost, so the promise is asked again.
            _ = try engine.evalJs("ask()");
            const state = try engine.evalJs("const got = customElements.get('x-a'); [got === A, got === undefined, customElements.getName(A), customElements.whenDefined('x-a') === promise, settled].join()");
            const is_defined = std.mem.eql(u8, state.string.bytes, "true,false,x-a,false,true");
            if (!is_defined) {
                try testing.expectEqualStrings("false,true,,true,", state.string.bytes);
                // Nothing is in the way of the next try.
                const retried = try engine.evalJs("customElements.define('x-a', A); order.join()");
                try testing.expectEqualStrings("1,2", retried.string.bytes);
                const after = try engine.evalJs("[customElements.get('x-a') === A, settled].join()");
                try testing.expectEqualStrings("true,true", after.string.bytes);
            }
            if (is_done) {
                try testing.expect(is_defined and step > 8);
                break;
            }
        }
    }
}

test "a promise is settled although reading the constructor for it runs out of memory" {
    var step: usize = 0;
    var stopped: usize = 0;
    while (true) : (step += 1) {
        errdefer std.debug.print("allocation {d}\n", .{step});
        var failing: testing.FailingAllocator = .init(testing.allocator, .{});
        var engine = try BrowserEngine.init(failing.allocator(), .{});
        defer engine.deinit();
        try engine.navigateHtml(page_url, "<!doctype html><script>" ++
            "var is_read = false, state = 'pending', again; class A extends HTMLElement { static get then() { is_read = true; const made = []; for (let i = 0; i < 5000; i++) made.push({ i }) } };" ++
            "const promise = customElements.whenDefined('x-a'); promise.then(() => state = 'fulfilled', () => state = 'rejected')</script>");

        failing.fail_index = failing.alloc_index + step;
        const first = engine.evalJs("customElements.define('x-a', A)");
        failing.fail_index = std.math.maxInt(usize);
        const has_failed = if (first) |_| failing.has_induced_failure else |_| true;

        // The jobs of the script that failed run with the next one.
        _ = try engine.evalJs("0");
        const is_read = (try engine.evalJs("is_read")).isTruthy();
        const text = (try engine.evalJs("[customElements.get('x-a') === A, customElements.getName(A), state].join()")).string.bytes;
        if (!has_failed) {
            try testing.expectEqualStrings("true,x-a,fulfilled", text);
            break;
        }
        if (!is_read) continue;
        stopped += 1;
        try testing.expectEqualStrings("true,x-a,rejected", text);
        // Who asks now gets the answer.
        _ = try engine.evalJs("customElements.whenDefined('x-a').then((made) => again = made === A)");
        try testing.expect((try engine.evalJs("again")).isTruthy());
    }
    try testing.expect(stopped > 0);
}

test "definitions in the order of whenDefined move few of the promises that still wait" {
    const count = 200;
    var engine = try open("<!doctype html>" ++ helpers ++ "<body>", false);
    defer engine.deinit();
    _ = try engine.evalJs("const made = [], right = []; for (let i = 0; i < 200; i++) { made.push(class extends HTMLElement {}); document.body.append(document.createElement('x-' + i), document.createElement('x-' + i)); customElements.whenDefined('x-' + i).then((C) => right.push(C === made[i])) }");
    const awaited = &engine.state.bridge.elements.awaited;
    try testing.expectEqual(count, awaited.count());

    var before: [count][*]const u8 = undefined;
    var moves: usize = 0;
    for (0..count) |i| {
        for (awaited.keys(), before[0..awaited.count()]) |name, *at| at.* = name.ptr;
        var buf: [64]u8 = undefined;
        _ = try engine.evalJs(try std.fmt.bufPrint(&buf, "customElements.define('x-{d}', made[{d}])", .{ i, i }));
        try testing.expectEqual(count - 1 - i, awaited.count());
        for (awaited.keys(), before[0..awaited.count()]) |name, at| moves += @intFromBool(name.ptr != at);
    }
    try testing.expect(moves <= count);
    const right = try engine.evalJs("right.length + ' ' + right.every(Boolean)");
    try testing.expectEqualStrings("200 true", right.string.bytes);
}
