//! When what an assignment changes is evaluated, and what a name means by then.

const support = @import("support.zig");

const expectAll = support.expectScripts;

const helpers = "function t(f) { try { f(); } catch (e) { return e.name || e; } return 'none'; }\n" ++
    "const log = []; const l = (k, v) => (log.push(k), v); const key = (k) => ({ toString() { log.push(k + ' text'); return k; } });\n";

test "a destructuring target that is a member is evaluated before the value" {
    try expectAll(&.{
        .{ helpers ++ "const o = {}; const from = { [Symbol.iterator]: () => ({ next() { l('step'); return { done: false, value: undefined }; }, return() { l('close'); return {}; } }) }; [l('object', o)[l('key', key('k'))] = l('default', 5)] = from; log.join() + o.k", "object,key,step,default,k text,close5" },
        .{ helpers ++ "const o = {}; ({ [l('from', key('a'))]: l('object', o)[l('key', key('k'))] = l('default', 5) } = { get a() { l('get'); } }); log.join() + o.k", "from,a text,object,key,get,default,k text5" },
        .{ helpers ++ "const o = {}; ({ a: o.a, ...l('object', o)[l('key', key('k'))] } = { a: 1, get b() { return l('get', 2); } }); log.join() + o.a + o.k.b + o.k.a", "object,key,get,k text12undefined" },
        .{ "const o = {}; [o.a, , [o.b, ...o.c], { x: o.d, y: [o.e] = [6] }] = [1, 2, [3, 4, 5], { x: 7 }]; JSON.stringify(o)", "{\"a\":1,\"b\":3,\"c\":[4,5],\"d\":7,\"e\":6}" },
        .{ helpers ++ "const from = { [Symbol.iterator]: () => ({ next() { l('step'); return { done: true }; }, return() { l('close'); return {}; } }) }; t(() => { [l('a', {})[(() => { throw 'thrown'; })()]] = from; }) + log.join()", "throwna,close" },
        .{ helpers ++ "let closed = 0; function* g() { [{}[yield]] = { [Symbol.iterator]: () => ({ return() { closed++; return {}; } }) }; } const i = g(); i.next(); const r = i.return(7); [r.value, r.done, closed].join()", "7,true,1" },
        .{ "const o = {}; for (o.x of [1, 2]) ; for (o['y'] in { k: 1 }) ; for ([o.z] of [[3]]) ; o.x + o.y + o.z", "2k3" },
        .{ "class A { #p = 1; m() { [this.#p] = [5]; ({ q: this.#p } = { q: this.#p + 1 }); return this.#p; } } new A().m()", "6" },
    });
}

test "a member is checked before its key is converted" {
    try expectAll(&.{
        .{ helpers ++ "let n = null; [t(() => { n[key('k')] += l('right', 1); }), t(() => { n[key('k')]++; }), t(() => { n[key('k')] ??= 1; }), log.length].join()", "TypeError,TypeError,TypeError,0" },
        .{ helpers ++ "const o = { k: 1 }; o[key('k')] += 1; o[key('k')]++; --o[key('k')]; o[key('k')] &&= 9; log.join() + o.k", "k text,k text,k text,k text9" },
        .{ "const a = [1, 2]; const s = Symbol(); a[s] = 1; a[1] += 5; a[0]++; a['1'] -= 1; a[s]++; a[-0]--; a[true] = 'x'; a[true] += 'y'; [a, a[s], a.true].join()", "1,6,2,xy" },
    });
}

// Chrome 158 differs from ECMA-262 here: it finds the variable only after the value.
test "eval beside an assignment does not change what is assigned" {
    try expectAll(&.{
        .{ "var x = 1; const inner = (function () { x = (eval('var x = 2;'), 5); return x; })(); inner + ',' + x", "2,5" },
        .{ "(function () { let x = 1; const inner = (function () { x = (eval('var x = 2;'), 5); return x; })(); return inner + ',' + x; })()", "2,5" },
        .{ "var x = 3; const inner = (function () { x *= (eval('var x = 2;'), 4); return x; })(); inner + ',' + x", "2,12" },
        .{ "var x = 0; const inner = (function () { x ||= (eval('var x = 2;'), 4); x++; return x++; })(); inner + ',' + x", "3,4" },
        .{ "var x = 0; const inner = (function () { [x = (eval('var x = 2;'), 4)] = []; ({ x = 9 } = {}); return x; })(); inner + ',' + x", "9,4" },
        .{ helpers ++ "(function () { eval('var x = 1'); x = (delete x, 2); return x + typeof globalThis.x; })()", "2undefined" },
        .{ helpers ++ "t(() => { 'use strict'; with_eval = (eval('1'), 1); }) + t(function () { const c = 1; c = eval('2'); }) + t(function () { d = eval('2'); let d; })", "ReferenceErrorTypeErrorReferenceError" },
        .{ helpers ++ "function f() { made = eval('3'); return made + globalThis.made; } f()", "6" },
        .{ helpers ++ "with ({ y: 1 }) { t(function () { y = (eval('var y'), 2); return y; }); y }", "2" },
        .{ helpers ++ "const o = { x: 1 }; let r; with (o) { r = (function () { 'use strict'; return t(() => { unknown = (globalThis.unknown = 1); }); })(); } r", "ReferenceError" },
    });
}

test "super as a target" {
    try expectAll(&.{
        .{ "class A { set x(v) { this.got = 'set ' + v; } get x() { return 5; } } class B extends A { get x() { return 1; } m() { super.x = 2; const a = this.got; super.x += 1; const b = this.got; super.x++; return [a, b, this.got].join(); } } new B().m()", "set 2,set 6,set 6" },
        .{ "class A {} class B extends A { m() { super.y = 3; ({ a: super.z, b: super['w'] } = { a: 4, b: 5 }); [super.v] = [6]; return [this.y, this.z, this.w, this.v, Object.hasOwn(this, 'y'), 'y' in A.prototype].join(); } } new B().m()", "3,4,5,6,true,false" },
        .{ helpers ++ "const o = { __proto__: null, m() { super.x = 1; } }; t(() => o.m())", "TypeError" },
        .{ helpers ++ "const o = { __proto__: { get x() { return 1; } }, m() { 'use strict'; super.x = 1; }, n() { super.x = 1; } }; t(() => o.m()) + t(() => o.n())", "TypeErrornone" },
    });
}

test "a name in parentheses names no function" {
    try expectAll(&.{
        .{ "let a, b, c, d; (a) = function () {}; b = function () {}; [(c) = () => {}, d = () => {}] = []; [a.name, b.name, c.name, d.name].join()", ",b,,d" },
    });
}

test "super properties are found before anything else happens" {
    try expectAll(&.{
        .{ helpers ++ "class A {} class B extends A { constructor() { super[(l('key'), super())]; } } t(() => new B()) + log.length", "ReferenceError0" },
        .{ helpers ++ "const o = { m() { delete super[key('k')]; } }; class C { static m() { delete super.x; } } Object.setPrototypeOf(C, null); t(() => o.m()) + t(() => C.m()) + log.length", "ReferenceErrorReferenceError0" },
        .{ "class A { tag(s) { return s[0] + (this instanceof B); } m() { return 'm' + (this instanceof B); } } class B extends A { m() { return [super.tag`t`, super.m?.(), super.n?.(), super.m?.name, super['m'](...[])].join(); } } new B().m()", "ttrue,mtrue,,m,mtrue" },
    });
}

// Chrome 158 differs from ECMA-262 here: it looks up what `super` means only when it
// constructs or assigns.
test "super means what it did when it was evaluated" {
    const pair = "let log = ''; const from = (n) => ({ set x(v) { log += 'set ' + n + v + ' '; }, get x() { log += 'get ' + n + ' '; return 1; } }); const a = from('a'), b = from('b'); const to = (v) => (Object.setPrototypeOf(o, b), v);\n";
    try expectAll(&.{
        .{ pair ++ "const o = { __proto__: a, m() { super.x = to(5); } }; o.m(); log", "set a5 " },
        .{ pair ++ "const o = { __proto__: a, m() { super.x += to(5); } }; o.m(); log", "get a set a6 " },
        .{ pair ++ "const o = { __proto__: a, m() { super['x'] &&= to(5); } }; o.m(); log", "get a set a5 " },
        .{ pair ++ "const o = { __proto__: a, m() { return super[{ toString: () => to('x') }]++; } }; o.m() + log", "1get a set a2 " },
        .{ pair ++ "const o = { __proto__: a, m() { return --super[{ toString: () => to('x') }]; } }; o.m() + log", "0get a set a0 " },
        .{ pair ++ "const o = { __proto__: a, m() { super[to('x')] = 5; } }; o.m(); log", "set b5 " },
        .{ pair ++ "const o = { __proto__: a, m() { [super.x = to(5)] = []; } }; o.m(); log", "set a5 " },
        .{ pair ++ "const o = { __proto__: a, m() { ({ x: super.x = to(5) } = {}); } }; o.m(); log", "set a5 " },
        .{ pair ++ "const o = { __proto__: a, m() { const f = () => { super.x = to(5); }; f(); } }; o.m(); log", "set a5 " },
        .{ helpers ++ "const o = { __proto__: null, m() { super.x = l('right', 1); }, n() { super[key('k')]++; } }; t(() => o.m()) + t(() => o.n()) + log.join()", "TypeErrorTypeErrorright" },
        .{ "class A { set x(v) { this.got = v; } } class B extends A { constructor() { super(); super.x = 5; super.y ??= 6; } } const n = new B(); [n.got, n.y].join()", "5,6" },
    });
    const classes = "class A { constructor(v) { this.v = 'A' + v; } } class B { constructor(v) { this.v = 'B' + v; } } const to = (p) => (Object.setPrototypeOf(C, p), 1);\n";
    try expectAll(&.{
        .{ classes ++ "class C extends A { constructor() { super(to(B)); } } new C().v + new C().v", "A1B1" },
        .{ classes ++ "class C extends A { constructor() { super(...[to(B)]); } } new C().v + new C().v", "A1B1" },
        .{ classes ++ "class C extends A { constructor() { super(to(null)); } } new C().v", "A1" },
        .{ helpers ++ "class A {} class C extends A { constructor() { super(l('argument')); } } Object.setPrototypeOf(C, null); t(() => new C()) + log.join()", "TypeErrorargument" },
        .{ classes ++ "class C extends A {} to(B); new C(7).v", "B7" },
    });
}

// Chrome 158 differs from ECMA-262 here, as with `eval` beside an assignment.
test "eval in a function around it does not change what is assigned" {
    const go = " eval('var x = 2'); yield; } const i = g(); const inner = i.next().value(); inner + ',' + x";
    try expectAll(&.{
        .{ "var x = 1; function* g() { yield () => { x = (i.next(), 5); return x; };" ++ go, "2,5" },
        .{ "var x = 1; function* g() { yield function () { 'use strict'; x += (i.next(), 5); return x; };" ++ go, "2,6" },
        .{ "var x = 1; function* g() { yield () => () => { [x = (i.next(), 5)] = []; return x; };" ++ " eval('var x = 2'); yield; } const i = g(); const inner = i.next().value()(); inner + ',' + x", "2,5" },
        .{ "var x = 1; function* g() { yield eval('() => { x = (i.next(), 5); return x; }');" ++ go, "2,5" },
        .{ "var x = 1; const inner = (function () { eval(\"x = (eval('var x = 2'), 5)\"); return x; })(); inner + ',' + x", "2,5" },
        .{ "var x = 1; const inner = (function () { const add = () => eval('var x = 2'); return (() => { x = (add(), 5); return x; })(); })(); inner + ',' + x", "5,5" },
    });
}
