//! The `with` statement.

const std = @import("std");
const support = @import("support.zig");
const vm_mod = @import("../vm.zig");

const expectAll = support.expectScripts;
const testing = std.testing;

const helpers = "function t(f) { try { f(); } catch (e) { return e.name; } return 'none'; }\n";

test "names inside with are properties first" {
    try expectAll(&.{
        .{ "var x = 1, y = 2; const o = { x: 10 }; let r; with (o) { r = x + y; x = 11; y = 3; } [r, o.x, x, y, 'y' in o].join()", "12,11,1,3,false" },
        .{ "const o = { a: 1, b: 'q' }; with (o) { a++; --a; a += 5; b ||= 'z'; b &&= 'w'; a ??= 9; } o.a + o.b", "6w" },
        .{ "const o = { a: 1 }; let r; with (o) { r = [a++, ++a, a--, a, typeof a, typeof missing]; } r.join()", "1,3,3,2,number,undefined" },
        .{ "const o = { a: 1 }; let r; with (o) { r = [delete a, typeof a, delete missing]; } r.join() + ('a' in o)", "true,undefined,truefalse" },
        .{ "function f() { var v = 1; with ({ v: 2 }) { var v = 3; var w = 4; } return v + ',' + w; } f()", "1,4" },
        .{ "let i = 1; with ({ i: 2, j: 3 }) { let i = 5; j = i; var seen = j; } seen", "5" },
        .{ "var r = []; with ({ a: 1 }) with ({ b: 2 }) { r.push(a, b); { const a = 9; r.push(a); } } r.join()", "1,2,9" },
        .{ "with ([1, 2]) { length + join('-') }", "21-2" },
        .{ "with ('abc') { length }", "3" },
        .{ helpers ++ "t(() => { with (null) ; }) + t(() => { with (undefined) ; })", "TypeErrorTypeError" },
    });
}

test "closures, calls and destructuring inside with" {
    try expectAll(&.{
        .{ "const o = { x: 1 }; let g, h; with (o) { g = function () { return x; }; h = () => { x = 7; }; } o.x = 5; const a = g(); h(); a + ',' + o.x", "5,7" },
        .{ "const o = { k: 'K', m() { return this === o ? this.k : 'no'; } }; let r; with (o) { r = [m(), m(...[1]), m``, m?.(), (() => m())()]; } r.join()", "K,K,K,K,K" },
        .{ "function f() { 'use strict'; return this; } let r; with ({}) { r = f(); } String(r)", "undefined" },
        .{ "const o = { a: 0, b: 0, c: 0, k: 0 }; const seen = []; with (o) { [a, b = 4] = [1]; ({ c } = { c: 3 }); for (k of [5, 6]) seen.push(k); } [o.a, o.b, o.c, o.k, seen].join()", "1,4,3,6,5,6" },
        .{ "const o = { n: 4 }; let r; with (o) { class A { f = n; m() { return n; } static s = n; } r = new A().f + new A().m() + A.s; } r", "12" },
        .{ "const o = { x: 2 }; let r; with (o) { r = eval('x = 3; var z = x; x + z'); } r + ',' + z + ',' + o.x", "6,3,3" },
        .{ "const o = { x: 1 }; function f() { with (o) { for (const v of [1, 2, 3]) { if (v === 2) break; } return x; } } const r = f(); var x = 'g'; r + x", "1g" },
        .{ "let r; with ({ q: 1 }) { try { throw q; } catch (e) { r = e + q; } finally { r += q; } } r + typeof q", "3undefined" },
        .{ "const o = { x: 1 }; out: { with (o) { break out; } } typeof x + eval('1; with (o) { x; }') + String(eval('1; with (o) ;'))", "undefined1undefined" },
    });
}

test "the object is asked in the order of the standard" {
    try expectAll(&.{
        .{ "const o = { x: 1, y: 2, [Symbol.unscopables]: { x: true } }; var x = 'v'; with (o) { x + y }", "v2" },
        .{ "var values = 'v'; with ([]) { values + typeof push }", "vfunction" },
        .{ "const o = { x: 1 }; with (o) { x = (delete o.x, 2); } o.x", "2" },
        .{ helpers ++ "const o = { x: 1 }; t(() => { with (o) { (function () { 'use strict'; x = (delete o.x, 2); })(); } }) + ('x' in o)", "ReferenceErrorfalse" },
        .{
            \\const log = [];
            \\const p = new Proxy({ x: 1 }, { has(o, k) { log.push('has ' + String(k)); return k in o; }, get(o, k) { log.push('get ' + String(k)); return o[k]; }, set(o, k, v) { log.push('set ' + String(k)); o[k] = v; return true; } });
            \\with (p) { x; x = 2; }
            \\log.filter(l => !l.includes('log')).join()
            ,
            "has x,get Symbol(Symbol.unscopables),has x,get x,has x,get Symbol(Symbol.unscopables),has x,set x",
        },
        .{ "const asked = []; class A { constructor(x) { this.x = x; } } let r; with (new Proxy({}, { has(o, k) { asked.push(k); return false; } })) { class B extends A {} r = new B(4).x; } r + asked.join()", "4A,r" },
        .{ "const u = Array.prototype[Symbol.unscopables]; [Object.getPrototypeOf(u), u.flat, u.concat, Object.keys(u).length].join()", ",true,,16" },
    });
}

test "strict code has no with" {
    try expectAll(&.{
        .{ helpers ++ "t(() => eval('\"use strict\"; with ({}) ;')) + t(() => Function('\"use strict\"; with ({}) ;')) + t(() => eval('with ({}) let\\n[a] = 1')) + t(() => eval('with ({}) function f() {}'))", "SyntaxErrorSyntaxErrorSyntaxErrorSyntaxError" },
        .{ helpers ++ "t(() => eval('class A { m() { with ({}) ; } }')) + t(() => eval('with = 1'))", "SyntaxErrorSyntaxError" },
    });
}

test "lookups inside with are charged" {
    var vm = try vm_mod.Vm.init(testing.allocator, .{ .max_instructions = 50_000 });
    defer vm.deinit();
    try testing.expectError(error.InstructionLimitExceeded, vm.eval("var x = 1; with ({}) { while (true) x; }"));
    try testing.expectEqual(0, vm.stack.items.len);
}

test "a destructuring target inside with is found before the value for it" {
    try expectAll(&.{
        .{ "var x = 0; const o = { x: 1 }; with (o) { [x = (delete o.x, 2)] = []; } [x, o.x].join()", "0,2" },
        .{ "var x = 0; const o = { x: 1 }; with (o) { [...x] = { *[Symbol.iterator]() { delete o.x; yield 2; yield 3; } }; } [x, o.x].join('/')", "0/2,3" },
        .{ "var x = 0; const o = { x: 1 }; with (o) { ({ x = (delete o.x, 2) } = {}); } [x, o.x].join()", "0,2" },
        .{ "var x = 0; const o = { x: 1 }; with (o) { ({ a: x } = { get a() { delete o.x; return 2; } }); } [x, o.x].join()", "0,2" },
        .{ "var x = 0; const o = { x: 1 }; with (o) { ({ ['a']: x = (delete o.x, 2), ...o.rest } = { b: 3 }); } [x, o.x, o.rest.b].join()", "0,2,3" },
        .{ "var x = 0; const o = { x: 1 }; with (o) { ({ a: o.a, ...x } = { a: 1, get b() { delete o.x; return 2; } }); } [x, o.x.b, o.x.a].join()", "0,2," },
        .{ "var x = 0; const o = { x: 1 }; with (o) { var [x = (delete o.x, 2)] = []; } [x, o.x].join()", "0,2" },
        .{ "var x = 0; const o = { x: 1 }; with (o) { var { a: x = (delete o.x, 2), ...y } = { b: 3 }; } [x, o.x, y.b].join()", "0,2,3" },
        .{ "var x = 0; const o = { x: 1 }; with (o) { for ([x = (delete o.x, 2)] of [[]]) ; } [x, o.x].join()", "0,2" },
        .{ "const o = { a: 0, b: 0, c: 0 }; with (o) { [a, [b, { c }], , ...[a]] = [1, [2, { c: 3 }], 4, 5]; } [o.a, o.b, o.c].join()", "5,2,3" },
        .{ "let closed = 0; const o = { x: 1 }; try { with (o) { [x = (() => { throw 1; })()] = { [Symbol.iterator]() { return { next: () => ({ value: undefined }), return() { closed++; return {}; } }; } }; } } catch (e) { closed += '' + e; } closed + ',' + o.x", "11,1" },
        .{ "function* g(o) { with (o) { [x = yield 1] = []; } } const o = { x: 1 }; const i = g(o); i.next(); delete o.x; i.next(7); o.x", "7" },
        .{
            \\const log = [];
            \\const o = new Proxy({ x: 1 }, { has(t, k) { if (k === 'x') log.push('has x'); return k in t; } });
            \\with (o) {
            \\  ({ [(log.push('key'), { toString() { log.push('name'); return 'a'; } })]: x } = { get a() { log.push('get'); return 1; } });
            \\  [x] = { [Symbol.iterator]: () => ({ next() { log.push('next'); return { done: true }; } }) };
            \\}
            \\log.join()
            ,
            "key,name,has x,get,has x,has x,next,has x",
        },
    });
}

test "strict evaluated code inside with" {
    const gone = helpers ++ "const o = { x: 1, get [Symbol.unscopables]() { delete this.x; return {}; } }; ";
    try expectAll(&.{
        .{ gone ++ "t(() => { with (o) { eval('\"use strict\"; x'); } })", "ReferenceError" },
        .{ gone ++ "t(() => { with (o) { eval('\"use strict\"; typeof x'); } })", "ReferenceError" },
        .{ gone ++ "t(() => { with (o) { eval('\"use strict\"; x()'); } })", "ReferenceError" },
        .{ gone ++ "t(() => { with (o) { eval('\"use strict\"; x += 1'); } })", "ReferenceError" },
        .{ gone ++ "t(() => { with (o) { (function () { 'use strict'; typeof x; })(); } })", "ReferenceError" },
        .{ gone ++ "with (o) { String(x) }", "undefined" },
        .{ gone ++ "with (o) { typeof x }", "undefined" },
    });
}

test "a method named eval keeps its object" {
    try expectAll(&.{
        .{ "const o = { eval() { return this === o; } }; with (o) { eval() }", "true" },
        .{ "const o = { eval(...a) { return (this === o) + a.join(); } }; with (o) { [eval(...[1, 2]), eval?.(3), eval`4`].join() }", "true1,2,true3,true4" },
        .{ "const o = { eval, v: 5 }; with (o) { var r = eval('var w = v; w + 1'); } r + w", "11" },
        .{ "let r; with ({}) { r = eval('1') + eval(...['2']) + ((eval) => eval())(function () { 'use strict'; return String(this); }); } r", "3undefined" },
    });
}
