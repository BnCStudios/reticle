//! Behaviour that original Test262 files showed to be missing or wrong.

const std = @import("std");
const vm_mod = @import("../vm.zig");

const Vm = vm_mod.Vm;

const Case = struct { []const u8, []const u8 };

/// Evaluate each source and compare the result as text.
fn expectAll(cases: []const Case) !void {
    var failed = false;
    for (cases) |case| {
        const source, const expected = case;
        var vm = try Vm.init(std.testing.allocator, .{});
        defer vm.deinit();
        const actual = if (vm.eval(source)) |result| (try vm.valueToString(result)).bytes else |err| blk: {
            const thrown = vm.thrown orelse break :blk @errorName(err);
            break :blk (try vm.valueToString(thrown)).bytes;
        };
        if (std.mem.eql(u8, expected, actual)) continue;
        std.debug.print("{s}\n  expected {s}\n  got      {s}\n", .{ source, expected, actual });
        failed = true;
    }
    try std.testing.expect(!failed);
}

/// Declares `t(f)`, which names the class of what `f` throws.
const helpers =
    \\function t(f) { try { f(); } catch (e) { return e.constructor === globalThisClass(e.name) ? e.name : 'odd ' + e; } return 'none'; }
    \\function globalThisClass(n) { return { TypeError, RangeError, ReferenceError, SyntaxError, EvalError, URIError, Error, AggregateError }[n]; }
    \\
;

test "errors thrown by the engine are instances of their class" {
    try expectAll(&.{
        .{ helpers ++ "t(() => null.x)", "TypeError" },
        .{ helpers ++ "t(() => missing)", "ReferenceError" },
        .{ helpers ++ "t(() => new Array(-1))", "RangeError" },
        .{ helpers ++ "t(() => BigInt('x'))", "SyntaxError" },
        .{ helpers ++ "t(() => { throw new URIError('u'); }) + t(() => { throw EvalError(); })", "URIErrorEvalError" },
        .{ "let e; try { null.x } catch (x) { e = x; } [e instanceof TypeError, e instanceof Error, e instanceof RangeError].join()", "true,true,false" },
        .{ "let e; try { null.x } catch (x) { e = x; } Object.getPrototypeOf(e) === TypeError.prototype", "true" },
        .{ "Object.getPrototypeOf(TypeError.prototype) === Error.prototype && Object.getPrototypeOf(TypeError) === Error", "true" },
        .{ "[TypeError.prototype.name, TypeError.prototype.message === '', TypeError.length, AggregateError.length].join()", "TypeError,true,1,2" },
    });
}

test "own properties of errors" {
    try expectAll(&.{
        .{ "const e = new Error('m'); e.hasOwnProperty('message') + ',' + e.hasOwnProperty('name') + ',' + e.hasOwnProperty('cause')", "true,false,false" },
        .{ "new Error().hasOwnProperty('message')", "false" },
        .{ "const e = new Error('m', { cause: 5 }); Object.getOwnPropertyNames(e).join() + Object.keys(e).length + e.cause", "message,cause05" },
        .{ "const e = new Error('m'); e.code = 7; e.message = 'n'; e.name = 'N'; e.code + String(e)", "7N: n" },
        .{ "const e = new TypeError('m'); delete e.message; String(e) + '|' + e.message", "TypeError|" },
        .{ "Error.prototype.toString.call({ name: 'A', message: 'b' })", "A: b" },
        .{ "class E extends Error { constructor() { super('x'); } } const e = new E(); [e.message, e.name, e.constructor === E, Object.keys(e).length].join()", "x,Error,true,0" },
    });
}

test "constructor properties" {
    try expectAll(&.{
        .{ "function F() {} const f = new F(); [f.constructor === F, F.prototype.constructor === F, Object.keys(F.prototype).length].join()", "true,true,0" },
        .{ "class A {} class B extends A {} [new B().constructor === B, Object.getPrototypeOf(B) === A].join()", "true,true" },
        .{ "[[].constructor === Array, ({}).constructor === Object, new Map().constructor === Map, /x/.constructor === RegExp, 'a'.constructor === String, (() => 1).constructor === Function].join()", "true,true,true,true,true,true" },
        .{ "const seen = []; for (const k in function () {}.prototype) seen.push(k); for (const k in new (class { m() {} })()) seen.push(k); seen.length", "0" },
        .{ "function* g() {} g.prototype.hasOwnProperty('constructor')", "false" },
    });
}

test "Function constructor, prototype and bind" {
    try expectAll(&.{
        .{ helpers ++ "[t(() => Function('return 1')), t(() => new Function('a', 'return a')), t(() => eval('1')), t(() => (0, eval)('1')), eval(5), Function.length].join()", "EvalError,EvalError,EvalError,EvalError,5,1" },
        .{ "[Function.prototype === Object.getPrototypeOf(function () {}), Function instanceof Function, Object instanceof Function].join()", "true,true,true" },
        .{ "function f(a, b, c) { return [this.k, a, b, c].join('-'); } const g = f.bind({ k: 'K' }, 1); g(2, 3) + g.name + g.length", "K-1-2-3bound f2" },
        .{ "function P(x, y) { this.s = x + y; } const Q = P.bind(null, 1); const q = new Q(2); q.s + ',' + (q instanceof P) + ',' + Q.hasOwnProperty('prototype')", "3,true,false" },
        .{ "Function.prototype.call.bind(Array.prototype.join)([1, 2], ';')", "1;2" },
        .{ helpers ++ "t(() => Function.prototype.bind.call({})) + t(() => Function.prototype.toString.call({}))", "TypeErrorTypeError" },
        .{ "Math.max.toString()", "function max() { [native code] }" },
    });
}

test "own properties of functions" {
    try expectAll(&.{
        .{ "function f(a, b) {} Object.getOwnPropertyNames(f).join()", "length,name,prototype" },
        .{ "const d = Object.getOwnPropertyDescriptor(Array.prototype.slice, 'length'); [d.value, d.writable, d.enumerable, d.configurable].join()", "2,false,false,true" },
        .{ "const m = Math.max; m.name = 'x'; const kept = m.name; delete m.name; [kept, m.hasOwnProperty('name'), m.name === ''].join()", "max,false,true" },
        .{ "function f() {} Object.defineProperty(f, 'name', { value: 'n' }); f.name + f.length", "n0" },
        .{ "class A { static name() { return 1; } } A.name() + Object.getOwnPropertyNames(A).length", "4" },
        .{ "const d = Object.getOwnPropertyDescriptor(class {}, 'prototype'); [d.writable, d.enumerable, d.configurable].join()", "false,false,false" },
        .{ "Object.keys(Math).length + Object.keys(Object.prototype).length + Object.keys(Array).length", "0" },
        .{ "function f() {} f.x = 1; Object.keys(f).join() + f.propertyIsEnumerable('x') + f.propertyIsEnumerable('name')", "xtruefalse" },
    });
}

test "built-in objects accept properties" {
    try expectAll(&.{
        .{ "const m = new Map(); m.x = 1; Object.defineProperty(m, 'y', { get: () => 2 }); m.x + m.y + Object.keys(m).join()", "3x" },
        .{ "const r = /a/; r.x = 1; delete r.x; r.x === undefined && r.hasOwnProperty('lastIndex')", "true" },
        .{ "const p = Promise.resolve(1); p.then = 5; p.then", "5" },
        .{ "const a = [1]; Object.setPrototypeOf(a, { z: 3 }); a.z + ',' + a.map", "3,undefined" },
        .{ "const s = Object.freeze(new Set()); s.x = 1; [s.x, Object.isFrozen(s), Object.isExtensible(s)].join()", ",true,false" },
        .{ "function F() {} F.prototype = [1]; const f = new F(); [Array.isArray(Object.getPrototypeOf(f)), f instanceof F, typeof f.map].join()", "true,true,function" },
        .{ "const a = []; Object.defineProperty(a, '1', { value: 5, configurable: true }); Object.defineProperty(a, 'length', { value: 1 }); a.length + ',' + a.hasOwnProperty('0')", "1,false" },
        .{ "const o = {}; o.__p = 1; Object.prototype.hasOwnProperty.call('ab', '1') + ',' + Object.prototype.isPrototypeOf(o) + ',' + Object.is(-0, 0) + ',' + Object.is(NaN, NaN)", "true,true,false,true" },
    });
}

test "objects convert to strings through their own methods" {
    try expectAll(&.{
        .{ "String({ toString() { return 'mine'; } }) + `${{ valueOf() { return 1; }, toString() { return 'x'; } }}`", "minex" },
        .{ "const o = {}; o[{ toString() { return 'k'; } }] = 1; Object.keys(o).join()", "k" },
        .{ helpers ++ "t(() => String(Object.create(null))) + t(() => String({ toString() { return {}; }, valueOf() { return {}; } }))", "TypeErrorTypeError" },
        .{ "const a = [1, 2]; a.toString = Array.prototype.toString; String(a)", "1,2" },
    });
}

test "operators convert objects through their own methods" {
    try expectAll(&.{
        .{ "-{ valueOf() { return 3; } } + 1", "-2" },
        .{ "~{ valueOf() { return 3; } }", "-4" },
        .{ "({ valueOf() { return 2; } }) << 3", "16" },
        .{ "({ valueOf() { return -1; } }) >>> 30", "3" },
        .{ "({ valueOf() { return 7; } }) % { toString() { return '4'; } }", "3" },
        .{ "({ [Symbol.toPrimitive](h) { return h; } }) + ''", "default" },
        .{ "({ valueOf() { return 2; } }) == 2", "true" },
        .{ "({ valueOf() { return 'b'; } }) > 'a'", "true" },
        .{ "var o = { valueOf() { return 5; } }; o++; o", "6" },
        // The old value is not worked out from the new one.
        .{ "var x = 0.1; [x++ === 0.1, x-- === 1.1, ++x === 1.1, --x === 1.1 - 1].join()", "true,true,true,true" },
        .{ "var o = { x: 0.1 }; [o.x++ === 0.1, o.x-- === 1.1, ++o.x === 1.1, --o.x === 1.1 - 1].join()", "true,true,true,true" },
        .{ "var o = [0.1], i = 0; [o[i]++ === 0.1, o[i]-- === 1.1, ++o[i] === 1.1, --o[i] === 1.1 - 1].join()", "true,true,true,true" },
        .{ "class A { #x = 0.1; f() { return [this.#x++ === 0.1, this.#x-- === 1.1, ++this.#x === 1.1, --this.#x === 1.1 - 1].join(); } } new A().f()", "true,true,true,true" },
        .{ "class A { get x() { return 0.1; } set x(v) { this.v = v; } } class B extends A { f() { return [super.x++ === 0.1, this.v === 1.1, --super.x === 0.1 - 1].join(); } } new B().f()", "true,true,true" },
        .{ "var x = 9007199254740993n, o = { x }, a = [x]; class A { #x = x; f() { return this.#x++ === x && ++this.#x === x + 2n; } } [x++ === o.x, o.x-- === a[0], a[0]++ === x - 1n, --a[0] === x - 1n, new A().f()].join()", "true,true,true,true,true" },
        .{ "[1] == 1", "true" },
        .{ helpers ++ "t(() => Symbol() + 1) + t(() => +Symbol()) + t(() => 1n >>> 0n) + t(() => 1n + 1)", "TypeErrorTypeErrorTypeErrorTypeError" },
        .{ "var log = ''; ({ valueOf() { log += 'a'; } }) - { valueOf() { log += 'b'; } }; log", "ab" },
        .{ "[1 % 0, -1 % 1 === 0, 1 / (-1 % 1), 5 % Infinity, 1 ** Infinity, 2 ** NaN].join()", "NaN,true,-Infinity,5,NaN,NaN" },
    });
}

test "Number, Boolean and String wrap primitives and format them" {
    try expectAll(&.{
        .{ "Number.MAX_VALUE", "1.7976931348623157e+308" },
        .{ "Number.MIN_VALUE", "5e-324" },
        .{ "Number.EPSILON === 2 ** -52 && Number.isSafeInteger(2 ** 53 - 1) && !Number.isSafeInteger(2 ** 53)", "true" },
        .{ "[1e21, 1.5e-7, 123456789012345680000, 0.000001, -1e-7, 0.1].join()", "1e+21,1.5e-7,123456789012345680000,0.000001,-1e-7,0.1" },
        .{ "[' 0x1F ', '0b101', '0o17', '', '1_0', 'inf', 'nan', 'Infinity', '-Infinity', '0x', '.5', '5.', '.'].map(Number).join()", "31,5,15,0,NaN,NaN,NaN,Infinity,-Infinity,NaN,0.5,5,NaN" },
        .{ "[(255).toString(16), (0.5).toString(2), (-7).toString(2), (2 ** 60).toString(16)].join()", "ff,0.1,-111,1000000000000000" },
        .{ "[(1.005).toFixed(2), (0).toFixed(1), (1e21).toFixed(2), (-1.5).toFixed(0), (0.000001).toFixed(7), (123.456).toFixed()].join()", "1.00,0.0,1e+21,-2,0.0000010,123" },
        .{ "[(123.456).toPrecision(4), (0.00001).toPrecision(2), (1e21).toPrecision(3), (0).toPrecision(3), (99.99).toPrecision(3)].join()", "123.5,0.000010,1.00e+21,0.00,100" },
        .{ "[(12345).toExponential(), (12345).toExponential(2), (0).toExponential(1), (-1.5e-9).toExponential()].join()", "1.2345e+4,1.23e+4,0.0e+0,-1.5e-9" },
        .{ helpers ++ "t(() => (1).toFixed(101)) + t(() => (1).toString(1)) + t(() => Number.prototype.valueOf.call('1'))", "RangeErrorRangeErrorTypeError" },
        .{ "[typeof new Number(1), typeof Number(1), typeof Object('a'), typeof new Boolean(false), typeof String(1)].join()", "object,number,object,object,string" },
        .{ "var s = new String('abc'); [s.length, s[1], Object.keys(s).join(''), s + 'd', s == 'abc'].join()", "3,b,012,abcd,true" },
        .{ "BigInt.asUintN(Object(8), Object('257')) + BigInt.asIntN(new Number(3), Object(true))", "2" },
        .{ "Object.prototype.toString.call(Object(true)) + JSON.stringify([new Number(3), new String('q'), Object(false)])", "[object Boolean][3,\"q\",false]" },
        .{ "[parseInt('0x10'), parseInt('12px', { valueOf() { return 8; } }), parseFloat('-Infinityx'), parseFloat('1.5e3z')].join()", "16,10,-Infinity,1500" },
        .{ "[Math.max(0, -0) === 0 && 1 / Math.max(0, -0), 1 / Math.min(0, -0), Math.round(-0.4) === 0 && 1 / Math.round(-0.4), Math.round(2.5), Math.round(0.49999999999999994)].join()", "Infinity,-Infinity,-Infinity,3,0" },
        .{ "[Math.hypot(3, 4), Math.imul(0xffffffff, 5), Math.clz32(1), Math.fround(5.5), Math.cbrt(27), Math.sign(-3)].join()", "5,-5,31,5.5,3,-1" },
        .{ "Math.max({ valueOf() { return 4; } }, 2)", "4" },
    });
}

test "arguments that shorten the array while being converted" {
    try expectAll(&.{
        .{ "var a = [1, 2, 3, 4]; a.slice(1, { valueOf() { a.length = 0; return 3; } }) + ':' + a.length", ",:0" },
        .{ "var a = [1, 2, 3, 4]; a.splice(1, { valueOf() { a.length = 1; return 3; } }, 9).length + ':' + a", "3:1,9" },
        .{ "var a = [1, 2, 3, 4]; a.at({ valueOf() { a.length = 0; return 3; } })", "undefined" },
        .{ "var a = [1, 2, 3, 4]; a.includes(4, { valueOf() { a.length = 1; return 3; } })", "false" },
        .{ "var a = [1, 2, 3, 4]; a.with({ valueOf() { a.length = 1; return 3; } }, 0).join()", "1,,,0" },
    });
}

test "arguments, var and function names have function scope" {
    try expectAll(&.{
        .{ "function f(a) { return arguments.length + ':' + arguments[1] + ':' + typeof arguments; } f(1, 2, 3)", "3:2:object" },
        .{ "function f() { return (() => arguments[0])(); } f(7)", "7" },
        .{ "function f() { return [...arguments].join('-') + Object.prototype.toString.call(arguments); } f(1, 2)", "1-2[object Arguments]" },
        .{ helpers ++ "function f() { 'use strict'; return t(() => arguments.callee); } f() + (function g() { return arguments.callee === g; })()", "TypeErrortrue" },
        .{ helpers ++ "t(() => arguments)", "ReferenceError" },
        .{ "function f() { if (false) { var x = 1; } return typeof x; } f()", "undefined" },
        .{ "function f() { for (var i = 0; i < 3; i++) { var last = i; } return i + last; } f()", "5" },
        .{ "function f(x) { var x; return x; } f(4)", "4" },
        .{ "try { throw 1; } catch (e) { var e = 2; } typeof e", "undefined" },
        .{ "(function f(n) { return n ? n * f(n - 1) : 1; })(4)", "24" },
        .{ "(function f() { f = 1; return typeof f; })()", "function" },
        .{ helpers ++ "(function f() { 'use strict'; return t(() => { f = 1; }) + t(() => { undeclared = 1; }); })()", "TypeErrorReferenceError" },
        .{ helpers ++ "'use strict'; 1", "1" },
        .{ "(function (a, b = 1, c) {}).length + ((...r) => 0).length", "1" },
        .{ "const fs = []; for (let i = 0; i < 3; i++) fs.push(() => i); fs.map(f => f()).join()", "0,1,2" },
        .{ "let f = () => {}, { g = function () {} } = {}; const o = { h: class {}, ['i' + 1]: () => {} }; [f.name, g.name, o.h.name, o.i1.name].join()", "f,g,h,i1" },
    });
}

test "object literals define accessors and methods" {
    try expectAll(&.{
        .{ "var o = { _v: 1, get v() { return this._v; }, set v(x) { this._v = x * 2; } }; o.v = 4; o.v", "8" },
        .{ "var o = { get: 1, set: 2, async: 3, static: 4, get get() { return 5; } }; [o.get, o.set, o.async, o.static].join()", "5,2,3,4" },
        .{ "Object.getOwnPropertyDescriptor({ get [\"a\" + 1]() {} }, 'a1').get.name", "get a1" },
        .{ "var base = { f() { return 'base'; } }; var o = { __proto__: base, f() { return super.f() + '+'; } }; o.f()", "base+" },
        .{ "({ '__proto__': null }) instanceof Object", "false" },
        .{ helpers ++ "var o = { m() {} }; t(() => new o.m()) + ('prototype' in o.m)", "TypeErrorfalse" },
        .{ "var o = { 1n: 'a', 0x10: 'b', 1.50: 'c' }; Object.keys(o).join()", "1,16,1.5" },
        .{ "var n = 0; var o = { set a(v) { n++; } }; ({ __proto__: o, a: 1 }).a + n", "1" },
    });
}

test "constructors" {
    try expectAll(&.{
        .{ helpers ++ "[() => {}, async function () {}, function* () {}, Math.max, [].map, Object.keys, parseInt].map(f => t(() => new f())).join()", "TypeError,TypeError,TypeError,TypeError,TypeError,TypeError,TypeError" },
        .{ helpers ++ "class A {} t(() => A()) + t(() => A.call({})) + t(() => Reflect.construct(A, [], () => {}))", "TypeErrorTypeErrorTypeError" },
        .{ "function F() { return new.target === F; } class A { constructor() { this.t = new.target; } } class B extends A {} [F(), new B().t === B, new A().t === A].join()", "false,true,true" },
        .{ helpers ++ "class A {} t(() => new (class extends A { constructor() { this.x = 1; } })) + t(() => new (class extends A { constructor() { super(); super(); } })) + t(() => new (class extends A { constructor() { } }))", "ReferenceErrorReferenceErrorReferenceError" },
        .{ "class A { constructor() { this.a = 1; } } class B extends A { constructor() { const init = () => super(); init(); this.b = this.a + 1; } } new B().b", "2" },
        .{ "class L extends Array { last() { return this[this.length - 1]; } } var l = new L(); l.push(3, 4); [l.last(), l.length, l instanceof L, Array.isArray(l)].join()", "4,2,true,true" },
        .{ "class M extends Map { twice(k) { return this.get(k) * 2; } } var m = new M([['a', 4]]); m.twice('a') + (m instanceof M)", "9" },
        .{ helpers ++ "t(() => { class A extends 5 {} }) + t(() => { class A extends (() => {}) {} })", "TypeErrorTypeError" },
        .{ "class A { static make() { return 's' + this.name; } } class B extends A { static make() { return super.make() + '!'; } } B.make()", "sB!" },
    });
}

test "class fields, private names and static blocks" {
    try expectAll(&.{
        .{ "class A { x = 1; ['y' + 1] = this.x + 1; static z = this.name; f = () => this.x; } var a = new A(); [a.x, a.y1, A.z, a.f(), Object.keys(a).join('')].join()", "1,2,A,1,xy1f" },
        .{ "class A { #p = 1; get p() { return this.#p; } inc() { this.#p++; this.#p += 2; return this; } } new A().inc().p + Object.keys(new A()).length + JSON.stringify(new A())", "4{}" },
        .{ "class A { #m() { return 5; } get #g() { return 6; } set #g(v) { this.v = v; } t() { this.#g = 7; return [this.#m(), this.#g, this.v, this.#m.name].join(); } } new A().t()", "5,6,7,#m" },
        .{ "class A { static #n = 0; static #bump() { return ++A.#n; } static next() { return A.#bump(); } } A.next(); A.next()", "2" },
        .{ helpers ++ "class A { #x = 1; static read(o) { return o.#x; } static has(o) { return #x in o; } static write(o) { o.#x = 1; } #m() {} static bad(o) { o.#m = 1; } } [t(() => A.read({})), t(() => A.write({})), t(() => A.bad(new A())), A.has(new A()), A.has({}), A.read(new A())].join()", "TypeError,TypeError,TypeError,true,false,1" },
        .{ helpers ++ "function make() { return class { #x = 1; static read(o) { return o.#x; } }; } var A = make(), B = make(); t(() => A.read(new B()))", "TypeError" },
        .{ "class A { static log = []; static { this.log.push(1); var x = 2; this.log.push(x); } static y = this.log.push(3); } A.log.join()", "1,2,3" },
        .{ "class A { a = this.b; } class B extends A { b = 1; c = this.b; } var b = new B(); [b.a, b.c, Object.keys(b).join('')].join()", ",1,abc" },
        .{ "class A { #x = 1; t() { return this?.#x + ({ a: this }).a.#x; } } new A().t()", "2" },
        .{ "var p = new Proxy({}, { get() { return 'trap'; } }); class A { #x = 1; static t(o) { try { return o.#x; } catch (e) { return e.name; } } } A.t(p)", "TypeError" },
        .{ "class A { 'constructor'() { this.q = 1; } static async *g() {} get; set; static; async\n x() { return 2; } } var a = new A(); a.q + a.x() + Object.keys(a).join()", "3get,set,static,async,q" },
    });
}

test "iterators are read one step at a time and closed" {
    const iter = "var log = ''; var it = { [Symbol.iterator]() { var n = 0; return { next() { log += 'n'; return { value: n++, done: n > 9 }; }, return() { log += 'r'; return {}; } }; } }; ";
    try expectAll(&.{
        .{ iter ++ "for (var x of it) { if (x == 2) break; } log + x", "nnnr2" },
        .{ iter ++ "function f() { for (var x of it) return x; } f() + log", "0nr" },
        .{ iter ++ "try { for (var x of it) throw 'e'; } catch (e) { log += e; } log", "nre" },
        .{ iter ++ "a: for (var i = 0; i < 2; i++) for (var x of it) continue a; log", "nrnr" },
        .{ iter ++ "var [a, , b] = it; log + a + b", "nnnr02" },
        .{ iter ++ "var [a, ...b] = it; log.length + ':' + b.length", "10:8" },
        .{ iter ++ "var [] = it; log", "r" },
        .{ iter ++ "var a, b; [a, b] = it; log + a + b", "nnr01" },
        .{ iter ++ helpers ++ "it = { [Symbol.iterator]() { return { next() { throw new RangeError(); }, return() { log += 'r'; } }; } }; t(() => { for (var x of it); }) + t(() => { var [a] = it; }) + log", "RangeErrorRangeError" },
        .{ "function* g() { let i = 0; while (true) yield i++; } var [a, b] = g(); let s = 0; for (const x of g()) { if (x > 4) break; s += x; } a + b + s", "11" },
        .{ "var log = ''; function* g() { try { yield 1; } catch (e) { log += 'c'; } finally { log += 'f'; } } var i = g(); i.next(); var r = i.return(5); log + r.value + r.done", "f5true" },
        .{ "function* g() { try { yield 1; } finally { yield 2; } } var i = g(); i.next(); [i.return(5).value, i.next().value, i.next().done].join()", "2,5,true" },
        .{ "var a = [1, 2]; var n = 0; for (var x of a) { if (n++ < 3) a.push(x); } a.length", "5" },
    });
}

test "tagged templates, labels and literals" {
    try expectAll(&.{
        .{ "function tag(s, ...v) { return s.raw.join('|') + s.length + v.join() + Object.isFrozen(s); } tag`a${1}\\n${2}c`", "a|\\n|c31,2true" },
        .{ "var seen = []; function tag(s) { seen.push(s); } for (var i = 0; i < 2; i++) tag`x`; seen[0] === seen[1]", "true" },
        .{ "((s) => s[0])`\\unicode`", "undefined" },
        .{ "var o = { p: 2, t(s) { return this.p + s[0]; } }; o.t`x`", "2x" },
        .{ "var n = 0; outer: for (var i = 0; i < 3; i++) { for (var j = 0; j < 3; j++) { if (j == 1) continue outer; if (i == 2) break outer; n++; } } n", "2" },
        .{ "var r = 1; a: { r = 2; break a; r = 3; } r", "2" },
        .{ "({ valueOf() { return 6; } }) / 2 + ({ a: 4 }.a / 2)", "5" },
        .{ "var x = 8, g = 2; x = { v: 4 } /g; { } /a/g.test('a')", "true" },
        .{ "1_000 + 0b1_1 + 0xf_f + 017", "1273" },
        .{ "'\\u{1F600}' === '\\uD83D\\uDE00'", "true" },
        .{ "var \\u0061b = 3; ab", "3" },
        .{ "var o = { x: 1.5 }; var old = o.x++; old + ':' + o.x", "1.5:2.5" },
        .{ "var n = 0; try { throw { a: 1, b: [2] }; } catch ({ a, b: [c] }) { n = a + c; } n", "3" },
        .{ "var o = {}; for (o.k in { q: 1 }); for (o['z'] of [5]); o.k + o.z", "q5" },
        .{ "var of = 1, let = 2, static = 3, async = 4; of + let + static + async", "10" },
        .{ "var { a, ...rest } = 'xyz'; Object.keys(rest).join('')", "012" },
        .{ "Object.keys({ ...'ab', ...[7], ...null }).join('')", "01" },
    });
}

test "array methods work on any object with a length" {
    try expectAll(&.{
        .{ "var o = { length: 3, 0: 'a', 2: 'c' }; var A = Array.prototype; [A.map.call(o, x => x + x), A.join.call(o, '-'), A.indexOf.call(o, 'c'), A.lastIndexOf.call(o, 'a'), A.slice.call(o, 1), A.includes.call(o, undefined)].join('|')", "aa,,cc|a--c|2|0|,c|true" },
        .{ "var o = { length: 3, 0: 'a', 2: 'c' }; var n = ''; Array.prototype.forEach.call(o, (x, i, t) => n += x + i + (t === o)); Array.prototype.reverse.call(o); n + o[0] + (1 in o) + o[2]", "a0truec2truecfalsea" },
        .{ "var o = {}; var A = Array.prototype; [A.push.call(o, 1, 2), A.unshift.call(o, 0), A.shift.call(o), A.pop.call(o), JSON.stringify(o)].join()", "2,3,0,2,{\"0\":1,\"length\":1}" },
        .{ "var o = { length: 4, 0: 3, 1: 1, 3: 2 }; Array.prototype.sort.call(o); JSON.stringify(o) + (3 in o)", "{\"0\":1,\"1\":2,\"2\":3,\"length\":4}false" },
        .{ "var o = { length: 4, 0: 1, 1: 2, 2: 3, 3: 4 }; var r = Array.prototype.splice.call(o, 1, 2, 9); r + ' ' + JSON.stringify(o)", "2,3 {\"0\":1,\"1\":9,\"2\":4,\"length\":3}" },
        .{ helpers ++ "t(() => Array.prototype.map.call(null, x => x)) + t(() => [].map()) + t(() => [].forEach({})) + t(() => [].reduce((a, b) => a)) + t(() => Array.prototype.push.call('ab', 1))", "TypeErrorTypeErrorTypeErrorTypeErrorTypeError" },
        .{ "[3, 1, 2].filter(function (x) { return x > this.min; }, { min: 1 }).join()", "3,2" },
        .{ "Array.prototype.concat.call([1], [2], { length: 1, 0: 3, [Symbol.isConcatSpreadable]: true }, { length: 1 }).length", "4" },
        .{ "[1, 2, 3, 4, 5].copyWithin(1, 0, 3).join() + ' ' + [1, 2, 3].fill(0, 1, -1).join() + ' ' + [1, 2, 3].toSpliced(1, 1, 8, 9).join()", "1,1,2,3,5 1,0,3 1,8,9,3" },
        .{ "[3, undefined, 10, 1].sort().join() + [3, undefined, 1].sort((a, b) => a - b).join()", "1,10,3,1,3," },
        .{ "class A extends Array {} var a = A.from([1, 2]); [a instanceof A, a.map(x => x) instanceof A, a.length, A.of(7).length, a.concat([3]) instanceof A].join()", "true,true,2,1,true" },
        .{ "class A extends Array { static get [Symbol.species]() { return Array; } } var b = new A(1, 2).filter(x => x > 1); (b instanceof A) + b.join()", "false2" },
    });
}

test "Array.from and the length of arrays" {
    try expectAll(&.{
        .{ "Array.from({ length: 2, 0: 5 }, (x, i) => x + i).length + ':' + Array.from('ab').join() + ':' + Array.from(5).length", "2:a,b:0" },
        .{ helpers ++ "t(() => Array.from()) + t(() => Array.from([1], 5)) + t(() => Array.from({ [Symbol.iterator]: 3 }))", "TypeErrorTypeErrorTypeError" },
        .{ helpers ++ "var log = ''; var it = { [Symbol.iterator]() { return { next() { return { value: 1, done: false }; }, return() { log += 'r'; return {}; } }; } }; t(() => Array.from(it, () => { throw new RangeError(); })) + log", "RangeErrorr" },
        .{ "var a = [1]; a.length = 3; a.length + ':' + a.join() + ':' + (a.length = 1, a.join())", "3:1,,:1" },
        .{ helpers ++ "t(() => { [].length = -1; }) + t(() => { [].length = 1.5; }) + t(() => new Array(2 ** 32))", "RangeErrorRangeErrorRangeError" },
    });
}

test "walking an array-like object is charged" {
    for ([_][]const u8{ "indexOf", "map", "reverse", "join", "sort", "fill" }) |name| {
        var vm = try Vm.init(std.testing.allocator, .{ .max_instructions = 5000 });
        defer vm.deinit();
        var buf: [128]u8 = undefined;
        const source = try std.fmt.bufPrint(&buf, "Array.prototype.{s}.call({{ length: 1e9 }}, () => 0)", .{name});
        try std.testing.expectError(error.InstructionLimitExceeded, vm.eval(source));
    }
}

test "every kind of typed array converts its elements" {
    try expectAll(&.{
        .{ "var kinds = [Int8Array, Uint8Array, Uint8ClampedArray, Int16Array, Uint16Array, Int32Array, Uint32Array, Float16Array, Float32Array, Float64Array, BigInt64Array, BigUint64Array]; kinds.map(K => K.BYTES_PER_ELEMENT + K.prototype.BYTES_PER_ELEMENT + new K(1).BYTES_PER_ELEMENT).join()", "3,3,3,6,6,12,12,6,12,24,24,24" },
        .{ "[Int8Array, Uint8Array, Uint8ClampedArray, Int16Array, Uint16Array, Int32Array, Uint32Array].map(K => new K([-1, 300, 65537.9, 4294967295, 2.5])).join(' ')", "-1,44,1,-1,2 255,44,1,255,2 0,255,255,255,2 -1,300,1,-1,2 65535,300,1,65535,2 -1,300,65537,-1,2 4294967295,300,65537,4294967295,2" },
        .{ "new Float16Array([0.1, 65504, 65520, 2 ** -24, NaN]).join()", "0.0999755859375,65504,Infinity,5.960464477539063e-8,NaN" },
        .{ "new BigInt64Array([2n ** 63n, -1n, true, '7']).join() + ' ' + new BigUint64Array([-1n, 2n ** 64n + 3n]).join()", "-9223372036854775808,-1,1,7 18446744073709551615,3" },
        .{ helpers ++ "t(() => new BigInt64Array([1])) + t(() => new Int8Array([1n])) + t(() => new Int8Array(new BigInt64Array(1))) + t(() => new BigInt64Array(1).set(new Int8Array(1)))", "TypeErrorTypeErrorTypeErrorTypeError" },
        .{ "var n = 0; var a = new Int8Array(2); a[0] = { valueOf() { n++; return 5; } }; a[9] = { valueOf() { n++; return 5; } }; a[0] + ':' + n + ':' + a[9] + ':' + a.length", "5:2:undefined:2" },
        .{ "var a = new Int8Array(2); a['-0'] = 1; a['1.5'] = 1; a['-1'] = 1; a['+1'] = 1; a.foo = 1; Object.keys(a).join() + ('-0' in a) + ('1' in a) + ('2' in a)", "0,1,+1,foofalsetruefalse" },
        .{ helpers ++ "var T = Object.getPrototypeOf(Int8Array); [T.name, T.length, typeof TypedArray, t(() => new T()), t(() => Int8Array(1)), Object.getPrototypeOf(Int8Array.prototype) === T.prototype, t(() => T.prototype.length), T.prototype[Symbol.toStringTag]].join()", "TypedArray,0,undefined,TypeError,TypeError,true,TypeError," },
        .{ "class A extends Uint8Array { get last() { return this[this.length - 1]; } } var a = A.from([1, 2]); var m = a.map(x => x * 2); m instanceof A && m.last === 4 && A.of(7).last === 7", "true" },
    });
}

test "typed array methods" {
    try expectAll(&.{
        .{ "var a = new Float64Array([3, NaN, -1, 0, -0, 10]); a.sort(); Array.from(a, x => Object.is(x, -0) ? '-0' : x).join() + ' ' + a.subarray(0, 5).toSorted((x, y) => y - x)[4]", "-1,-0,0,3,10,NaN -1" },
        .{ "var a = new Uint8Array(100); for (var i = 0; i < 100; i++) a[i] = i * 37 % 100; a.sort((x, y) => x % 10 - y % 10); a.slice(0, 11).join()", "0,70,40,10,80,50,20,90,60,30,11" },
        .{ "new BigInt64Array([3n, -2n, 1n]).sort().join() + ' ' + new BigUint64Array([3n, -2n, 1n]).sort().join()", "-2,1,3 1,3,18446744073709551614" },
        .{ "var a = new Int8Array([1, 2, 3, 4, 5]); a.copyWithin(1, 0, 3).join() + ' ' + a.fill(9, -1).join() + ' ' + a.with(0, 7).join() + ' ' + a.toReversed().join()", "1,1,2,3,5 1,1,2,3,9 7,1,2,3,9 9,3,2,1,1" },
        .{ "var a = new Int8Array([1, 2, 3, 2]); [a.indexOf(2), a.lastIndexOf(2), a.lastIndexOf(2, -2), a.includes(3), a.indexOf('2'), a.findLast(x => x < 3), a.reduceRight((s, x) => s + x, '')].join()", "1,3,1,true,-1,2,2321" },
        .{ "var a = new BigInt64Array([1n, -1n]); [a.indexOf(-1n), a.indexOf(18446744073709551615n), a.includes(1), a.find(x => x < 0n)].join()", "1,-1,false,-1" },
        .{ "var b = new ArrayBuffer(8); var a = new Uint8Array(b, 0, 4); a.set([1, 2, 3, 4]); new Uint8Array(b, 1, 4).set(a); var w = new Uint16Array(b, 0, 2); w.set(a.subarray(0, 2)); new Uint8Array(b).join()", "1,0,1,0,4,0,0,0" },
        .{ "var a = new Int8Array([5, 6]); [...a.entries()].join(';') + [...a.keys()].join() + [...a.values()].join() + (a[Symbol.iterator] === a.values)", "0,5;1,60,15,6true" },
        .{ "var it = [1][Symbol.iterator](); var p = Object.getPrototypeOf(it); p[Symbol.toStringTag] + (it.next === p.next) + it.next().value + it.next().done + (it[Symbol.iterator]() === it)", "Array Iteratortrue1truetrue" },
    });
}

test "DataView reads and writes every element kind" {
    try expectAll(&.{
        .{ "var v = new DataView(new ArrayBuffer(8)); v.setBigInt64(0, -2n); [v.getBigInt64(0), v.getBigUint64(0), v.getUint8(7), v.getBigInt64(0, true), v.getInt8(0)].join()", "-2,18446744073709551614,254,-72057594037927937,-1" },
        .{ "var v = new DataView(new ArrayBuffer(8)); v.setFloat16(0, 1.5); v.setFloat16(2, 1.5, true); v.setUint32(4, -1); [v.getUint16(0), v.getUint16(2), v.getFloat16(2, true), v.getInt32(4)].join()", "15872,62,1.5,-1" },
        .{ helpers ++ "var v = new DataView(new ArrayBuffer(2)); t(() => v.setBigInt64(0, 1)) + t(() => v.setBigInt64(0, 1n)) + t(() => v.getInt8(-1)) + t(() => v.getInt8(Infinity)) + t(() => DataView(new ArrayBuffer(1))) + v.getInt8()", "TypeErrorRangeErrorRangeErrorRangeErrorTypeError0" },
    });
}

test "ArrayBuffers can be resized and transferred" {
    try expectAll(&.{
        .{ "var b = new ArrayBuffer(4, { maxByteLength: 8 }); var a = new Uint8Array(b), f = new Uint8Array(b, 2, 2); a.fill(7); b.resize(3); var r = [a.length, f.length, f.byteOffset, f[0]]; b.resize(8); r.concat(a.join(), f.length).join(' ')", "3 0 0  7,7,7,0,0,0,0,0 2" },
        .{ helpers ++ "var b = new ArrayBuffer(4, { maxByteLength: 8 }); [b.resizable, b.maxByteLength, t(() => b.resize(9)), t(() => new ArrayBuffer(1).resize(1)), t(() => new ArrayBuffer(2, { maxByteLength: 1 }))].join()", "true,8,RangeError,TypeError,RangeError" },
        .{ helpers ++ "var b = new ArrayBuffer(2); var a = new Uint8Array(b); a[1] = 5; var c = b.transfer(4); [b.detached, b.byteLength, a.length, a[1], c.byteLength, new Uint8Array(c)[1], t(() => a.fill(0)), t(() => b.slice()), t(() => [...a])].join()", "true,0,0,,4,5,TypeError,TypeError,TypeError" },
        .{ "var b = new ArrayBuffer(2, { maxByteLength: 4 }); b = b.transfer(); var r = b.resizable; b = b.transferToFixedLength(); r + ':' + b.resizable", "true:false" },
        // The callback or conversion takes the elements away.
        .{ "var b = new ArrayBuffer(4, { maxByteLength: 4 }); var a = new Uint8Array(b).fill(1); a.map((x, i) => { b.resize(1); return i + (x === undefined ? 10 : 0); }).join()", "0,11,12,13" },
        .{ "var b = new ArrayBuffer(4, { maxByteLength: 4 }); var a = new Uint8Array(b); a.fill({ valueOf() { b.resize(2); return 3; } }); a.join()", "3,3" },
        .{ "var b = new ArrayBuffer(4, { maxByteLength: 4 }); var a = new Uint8Array(b); a.sort((x, y) => { b.resize(1); return 0; }); a.length", "1" },
        .{ "var b = new ArrayBuffer(4, { maxByteLength: 4 }); var a = new Uint8Array(b); a.copyWithin({ valueOf() { b.resize(3); return 0; } }, 1).length", "3" },
        .{ "var b = new ArrayBuffer(4, { maxByteLength: 4 }); var a = new Uint8Array(b); a.with(0, { valueOf() { b.resize(2); return 3; } }).join()", "3,0,0,0" },
        .{ helpers ++ "var b = new ArrayBuffer(8, { maxByteLength: 8 }); var v = new DataView(b); t(() => v.setInt32(4, { valueOf() { b.resize(4); return 1; } })) + v.byteLength", "RangeError4" },
        .{ helpers ++ "var b = new ArrayBuffer(4, { maxByteLength: 4 }); t(() => b.slice({ valueOf() { b.transfer(); return 0; } }))", "TypeError" },
        .{ "var b = new ArrayBuffer(4, { maxByteLength: 4 }); var a = new Uint8Array(b); var n = 0; for (var x of a) { n++; b.resize(2); } n", "2" },
    });
}

test "resizable buffers and sorting stay within the limits" {
    var limits = vm_mod.Limits{};
    limits.heap.max_single_array_buffer_bytes = 1024;
    limits.heap.max_array_buffer_bytes = 2048;
    var vm = try Vm.init(std.testing.allocator, limits);
    defer vm.deinit();
    try std.testing.expectError(error.ArrayBufferLimitExceeded, vm.eval("new ArrayBuffer(0, { maxByteLength: 1025 })"));
    _ = try vm.eval("var a = new ArrayBuffer(0, { maxByteLength: 1024 }), b = new ArrayBuffer(0, { maxByteLength: 1000 })");
    try std.testing.expectError(error.ArrayBufferLimitExceeded, vm.eval("new ArrayBuffer(100)"));

    var small = try Vm.init(std.testing.allocator, .{ .max_instructions = 50 });
    defer small.deinit();
    try std.testing.expectError(error.InstructionLimitExceeded, small.eval("new Int8Array(1000).sort()"));
}

test "arrays with missing elements and attributes" {
    try expectAll(&.{
        .{ "var a = [1, , 3, , ]; [a.length, 1 in a, a.hasOwnProperty(3), Object.keys(a).join(), a.indexOf(undefined), a.includes(undefined)].join('|')", "4|false|false|0,2|-1|true" },
        .{ "var a = new Array(3); a[1] = 7; var n = 0; a.forEach(() => n++); [n, Object.keys(a), a.map(x => x * 2).hasOwnProperty(0), a.join()].join('|')", "1|1|false|,7," },
        .{ "var a = [1, 2, 3]; delete a[1]; a.length = 5; [a.length, 1 in a, 4 in a, a[1]].join()", "5,false,false," },
        .{ "var a = [1, 2, 3]; delete a[1]; Array.prototype[1] = 'p'; var r = a[1] + a.slice()[1] + [...a].join(); delete Array.prototype[1]; r", "pp1,p,3" },
        .{ "var log = ''; Object.defineProperty(Object.prototype, '1', { set(v) { log += v; }, get() { return 'g'; }, configurable: true }); var a = [0]; a[1] = 5; [log, a.length, a[1], [1, , 2].join('')].join()", "5,1,g,1g2" },
        .{ "var a = [3, , 1]; a.sort(); var b = [1, , 3].reverse(); a.join() + (2 in a) + b.join() + (1 in b) + [1, , 2].concat([, 3]).hasOwnProperty(3)", "1,3,false3,,1falsefalse" },
        .{ "var a = [1, 2]; delete a[0]; a.length = 0; a.push(5); a.unshift(4); a.join() + a.hasOwnProperty(0)", "4,5true" },
        .{ "var log = ''; var a = [1]; Object.defineProperty(a, 0, { get() { return 9; }, set(v) { log += v; }, configurable: true }); a[0] = 4; [a[0], a.join(), [...a], a.map(x => x + 1), JSON.stringify(a), log, a.length].join('|')", "9|9|9|10|[9]|4|1" },
        .{ helpers ++ "var a = [1, 2, 3]; Object.defineProperty(a, 1, { value: 5, writable: false, configurable: false }); a[1] = 6; var r = t(() => { 'use strict'; a.length = 0; }); [r, a.join(), a.length, t(() => a.fill(0)), t(() => Object.defineProperty(a, 1, { value: 6 })), delete a[1]].join('|')", "TypeError|1,5|2|TypeError|TypeError|false" },
        .{ helpers ++ "var a = [1]; Object.defineProperty(a, 'length', { writable: false }); a[1] = 2; a[0] = 3; [t(() => a.push(1)), t(() => a.pop()), a.join(), a.length, t(() => Object.defineProperty(a, 'length', { value: 2 }))].join('|')", "TypeError|TypeError||1|TypeError" },
        .{ "var a = [1, 2]; Object.defineProperty(a, 0, { enumerable: false }); [Object.keys(a), Object.getOwnPropertyNames(a), JSON.stringify(Object.getOwnPropertyDescriptor(a, 0))].join('|')", "1|0,1,length|{\"value\":1,\"writable\":true,\"enumerable\":false,\"configurable\":true}" },
        .{ "var a = [1]; Object.preventExtensions(a); Object.defineProperty(a, 0, { writable: false, configurable: false }); var r = Object.isFrozen(a); Object.defineProperty(a, 'length', { writable: false }); [r, Object.isSealed(a), Object.isFrozen(a)].join()", "false,true,true" },
        .{ "var a = Object.seal([1, , 3]); a[1] = 2; a[0] = 4; a[3] = 5; [a.join(), a.length, delete a[0], Object.getOwnPropertyDescriptor(a, 0).configurable].join('|')", "4,,3|3|false|false" },
        .{ "var a = new Array(5).fill(1); a.length = 3; a.length = 4; a.pop(); a.splice(1, 1); a.join() + a.length", "1,12" },
    });
}

test "names, imports and patterns that are nearly invalid" {
    try expectAll(&.{
        .{ "var l\\u0065t = 1, \\u0061sync = 2; let + async", "3" },
        .{ "let\nx = 5; if (0) let\n{}; x", "5" },
        .{ "var x, y; ({ __proto__: x, __proto__: y } = { ['__proto__']: 5 }); x === y && x === 5", "true" },
        .{ "var a, b; [a, ...[b]] = [1, 2, 3]; a + b", "3" },
        .{ "var r = ''; function f() { return import('x').catch(e => { r += e.constructor.name; }); } f(); typeof f", "function" },
        .{ "x = 1; var y = 1; [delete x, typeof x, delete y, y, delete Math, typeof Math, delete NaN].join()", "true,undefined,false,1,true,undefined,false" },
        .{ "NaN = 1; var undefined = 2; NaN + String(undefined)", "NaNundefined" },
        .{ "class A { constructor(...a) { this.a = a; } } class B extends A {} Array.prototype[Symbol.iterator] = null; new B(1, 2).a.length", "2" },
        .{ "function F() {} F.prototype = null; F.prototype + ',' + (Object.getPrototypeOf(new F()) === Object.prototype)", "null,true" },
        .{ "var log = ''; var p = new Proxy({}, { setPrototypeOf(t, v) { log += v === null; return false; } }); Reflect.setPrototypeOf(p, null) + log", "falsetrue" },
        .{ "JSON.stringify([1], null, new Number(1)) + JSON.stringify([1], null, new String('-')) + JSON.stringify([1], null, 0.9) + JSON.stringify([1], null, 1.9)", "[\n 1\n][\n-1\n][1][\n 1\n]" },
        .{ "/\\uD83D\\uDE00/.test('\\u{1F600}') + ',' + /\\uD83D/.test('a')", "true,false" },
        .{ "var f = () => /[\\u0370-\\u0374]/.test('\\u0372'); f()", "true" },
    });
}

test "variables cannot be used before they are defined" {
    try expectAll(&.{
        .{ helpers ++ "[t(() => { x; let x; }), t(() => { typeof x; const x = 1; }), t(() => { x = 1; let x; }), t(() => { new C(); class C {} }), t(() => { let x = x; }), t(() => { f(); let x = 1; function f() { return x; } })].join()", "ReferenceError,ReferenceError,ReferenceError,ReferenceError,ReferenceError,ReferenceError" },
        .{ helpers ++ "let x = [1]; [t(() => { for (let x of x) ; }), t(() => { for (let x in x) ; }), t(() => { for (let x = x; ;) ; }), t(() => { switch (1) { case 0: let y; case 1: y; } }), t(() => { class A extends A {} }), t(() => ((a = b, b) => a)()), t(() => ((a = a) => a)())].join()", "ReferenceError,ReferenceError,ReferenceError,ReferenceError,ReferenceError,ReferenceError,ReferenceError" },
        .{ "let x = 1; var r = []; for (let i = 0; i < 2; i++) { let x; r.push(x); x = i; } const f = () => y; let y = 5; r.push(f(), x, ((a, b = a) => b)(3), (class A { static b = A.name; }).b); r.join()", ",,5,1,3,A" },
    });
}

test "generators bind their parameters when they are called" {
    try expectAll(&.{
        .{ helpers ++ "var log = ''; function* g(a = log += 'p', [b] = [1]) { log += 'b'; yield a + b; } var i = g(); log += '|'; var r = i.next().value; function* h([x]) {} async function* k({ y }) {} [log, r, t(() => h()), t(() => k()), i.next().done].join()", "p|b,p1,TypeError,TypeError,true" },
        .{ "var seen = 1; [0].forEach(() => { seen = this; }, {}); seen === globalThis", "true" },
        .{ "function* g() {} var i = g(); g.prototype.x = 1; [Object.getPrototypeOf(i) === g.prototype, i.x, i instanceof g, typeof i.next, (g.prototype = null, typeof g().next)].join()", "true,1,true,function,function" },
    });
}

test "functions print their source" {
    try expectAll(&.{
        .{ "/* a */ function /* b */ f(x, /* c */ y) { return `}`; } // d\nString(f)", "function /* b */ f(x, /* c */ y) { return `}`; }" },
        .{ "var g = async  function* () { }, h = async x => x , i = (a,\r b) => [a]\n, j = async (a) => { }; [g, h, i, j].join('|')", "async  function* () { }|async x => x|(a,\r b) => [a]|async (a) => { }" },
        .{ "var o = { get  a() { return 1; }, async *[ 'b' ]() {}, c() {} }; [Object.getOwnPropertyDescriptor(o, 'a').get, o.b, o.c].join('|')", "get  a() { return 1; }|async *[ 'b' ]() {}|c() {}" },
        .{ "class A { static  s() {} constructor() {} } var B = class extends A { }; [A, A.s, B].join('|')", "class A { static  s() {} constructor() {} }|s() {}|class extends A { }" },
    });
}

test "instanceof and the order of keys" {
    try expectAll(&.{
        .{ helpers ++ "function F() {} var B = F.bind(); class E { static [Symbol.hasInstance](v) { return v === 1; } } [new F() instanceof B, 1 instanceof E, new E() instanceof E, 1 instanceof { [Symbol.hasInstance]: () => 1 }, t(() => 1 instanceof {}), F[Symbol.hasInstance](new F())].join()", "true,true,false,true,TypeError,true" },
        .{ "var o = { b: 1, 2: 1, a: 1, 1: 1, '01': 1, 10: 1 }; [Object.keys(o), JSON.stringify(o), Object.keys({ ...o }), Object.getOwnPropertyNames(o)].join('|')", "1,2,10,b,a,01|{\"1\":1,\"2\":1,\"10\":1,\"b\":1,\"a\":1,\"01\":1}|1,2,10,b,a,01|1,2,10,b,a,01" },
    });
}

test "invalid source is rejected" {
    const invalid = [_][]const u8{
        "1__0n",                          "1_n",                                           "0x_1n",                                       "0_1",
        "01n",                            "1_.5",                                          "3in []",                                      "let x; let x;",
        "let x; var x;",                  "var x; { let y; var y; }",                      "const c;",                                    "function f(a) { let a; }",
        "a?.b = 1",                       "({ a: 1 } = {})",                               "[a, ...b, c] = []",                           "1++",
        "-1 ** 2",                        "a ?? b || c",                                   "for (let x, y of []);",                       "for (var i = 0 of []);",
        "break;",                         "a: a: ;",                                       "while (1) { continue b; }",                   "return 1",
        "super.x",                        "function f() { super(); }",                     "class A { constructor() { super(); } }",      "new.target",
        "class A { t() { this.#x; } }",   "class A { #x; #x; }",                           "class A { #constructor; }",                   "class A { constructor = 1; }",
        "class A { x = arguments; }",     "class A { constructor() {} constructor() {} }", "class A { get constructor() {} }",            "class A { #x; t() { delete this.#x; } }",
        "'use strict'; 017",              "'use strict'; '\\1'",                           "'use strict'; var static;",                   "'use strict'; delete x",
        "'use strict'; eval = 1",         "'use strict'; function f(a, a) {}",             "function f(a = 1) { 'use strict'; }",         "(a, a) => 1",
        "({ get a(x) {} })",              "({ set a() {} })",                              "({ __proto__: 1, __proto__: 2 })",            "`\\u`",
        "/(/",                            "/a/gg",                                         "if (1) let x",                                "while (1) function f() {}",
        "var a b",                        "function* g() { var yield; }",                  "async function f() { var await; }",           "switch (1) { default: default: }",
        "try {} catch (e) { let e; }",    "var v\\u0061r; v\\u0061r x",                    "'\\u{D800'",                                  "a\n=> 1",
        "({ g\\u0065t a() {} })",         "\\u0061sync function f() {}",                   "class A { st\\u0061tic { } x y }",            "function f() { new.t\\u0061rget; }",
        "({ \\u0064ebugger })",           "var \\u200Ca;",                                 "a\\u2E2F;",                                   "a\\u0020b;",
        "if (1) a: function f() {}",      "while (0) let\n[a] = 1",                        "[...a,] = []",                                "({ ...a, } = {})",
        "import()",                       "import('a', 'b', 'c')",                         "import(...a)",                                "new import('a')",
        "typeof import",                  "import.foo('a')",                               "class A extends B { #x; f() { super.#x; } }", "class A { static { (await) => 1; } }",
        "async () => (a = await 1) => a", "function* g() { (a = yield) => a; }",           "async () => { (a = await/r/g) => {} };",      "async(x = (await) => {}) => {}",
    };
    for (invalid) |source| {
        var vm = try Vm.init(std.testing.allocator, .{});
        defer vm.deinit();
        if (vm.eval(source)) |_| {
            std.debug.print("\naccepted: {s}\n", .{source});
            return error.TestUnexpectedResult;
        } else |err| if (err != error.InvalidSyntax and err != error.CompileError) {
            std.debug.print("\nran: {s} ({t})\n", .{ source, err });
            return error.TestUnexpectedResult;
        }
    }
}

test "arguments and list elements are read like properties" {
    try expectAll(&.{
        .{ "var a = [1]; Object.defineProperty(a, 0, { get() { return 42; } }); (function (x) { return x; }).apply(null, a)", "42" },
        .{ "Array.prototype[0] = 7; var a = [, 2]; (function (x, y) { return x + ':' + y; }).apply(null, a)", "7:2" },
        .{ "var a = [1, 2, 3]; Object.defineProperty(a, 0, { get() { a.length = 1; return 4; } }); Reflect.apply(function () { return arguments.length + ':' + arguments[2]; }, null, a)", "3:undefined" },
    });
}

test "@@iterator is read once" {
    const counted = "var n = 0; var it = { get [Symbol.iterator]() { n++; return function* () { yield 7; }; } };";
    try expectAll(&.{
        .{ counted ++ "Array.from(it).join() + ':' + n", "7:1" },
        .{ counted ++ "new Uint8Array(it).join() + ':' + n", "7:1" },
        .{ counted ++ "Uint8Array.from(it).join() + ':' + n", "7:1" },
    });
}

test "typed arrays read array-likes one element at a time" {
    try expectAll(&.{
        .{ "var o = { 0: 1, 1: 2, length: 2 }; Uint8Array.from(o, (x, i) => { if (i === 0) o[1] = 9; return x; }).join()", "1,9" },
        .{ "var o = { 0: { valueOf() { o[1] = 9; return 1; } }, 1: 2, length: 2 }; new Uint8Array(o).join()", "1,9" },
    });
}

test "splice leaves the rest alone when the length stays" {
    try expectAll(&.{
        .{ "var a = [1, 2]; Object.defineProperty(a, 1, { writable: false }); a.splice(0, 1, 9).join() + ':' + a.join()", "1:9,2" },
    });
}

test "typed array with() after its conversion resized the buffer" {
    const shrink = "var b = new ArrayBuffer(16, { maxByteLength: 16 });";
    try expectAll(&.{
        .{ shrink ++ "new Float64Array(b).with(0, { valueOf() { b.resize(8); return 1; } }).join()", "1,NaN" },
        .{ helpers ++ shrink ++ "t(() => new BigInt64Array(b).with(0, { valueOf() { b.resize(8); return 1n; } }))", "TypeError" },
        // Test262 TypedArray/prototype/with/index-validated-against-current-length.js in short.
        .{ "var b = new ArrayBuffer(2, { maxByteLength: 5 }); new Uint8Array(b).with(4, { valueOf() { b.resize(5); return 9; } }).join()", "0,0" },
    });
}

test "structuredClone keeps the class of wrapper objects" {
    try expectAll(&.{
        .{ "[1, 'ab', true, 5n].map((p) => { var c = structuredClone(Object(p)); return (Object.getPrototypeOf(c) === Object.getPrototypeOf(Object(p))) + typeof c + c.valueOf(); }).join()", "trueobject1,trueobjectab,trueobjecttrue,trueobject5" },
        .{ "var s = structuredClone(new String('ab')); s.length + s[1]", "2b" },
        .{ "var e; try { structuredClone(Object(Symbol())); } catch (x) { e = x.name; } e", "DataCloneError" },
        .{ "var w = new Number(1); var c = structuredClone({ a: w, b: w }); c.a === c.b && c.a !== w", "true" },
    });
}

test "flat and map keep the length they started with" {
    try expectAll(&.{
        .{ "var a = [1]; a.flat({ valueOf() { a.push(2); return 1; } }).join()", "1" },
        .{ "var a = new Array(3); a.constructor = { [Symbol.species]: function () { return []; } }; a.map((x) => x).length", "0" },
        .{ "new Array(3).map((x) => x).length + ':' + [1, , ].map((x) => x).length", "3:2" },
    });
}

test "attributes of the prototype of a function" {
    try expectAll(&.{
        .{ "function f() {} var p = f.prototype; Object.defineProperty(f, 'prototype', { writable: false }); f.prototype = {}; [f.prototype === p, Object.getOwnPropertyDescriptor(f, 'prototype').writable, new f() instanceof f].join()", "true,false,true" },
        .{ "function f() {} Object.defineProperty(f, 'prototype', { writable: false }); Object.getOwnPropertyNames(f).join()", "length,name,prototype" },
        .{ "function f() {} var p = {}; Object.defineProperty(f, 'prototype', { value: p, writable: false }); f.prototype = 1; Object.getPrototypeOf(new f()) === p", "true" },
        .{ "function f() {} var p = Object.freeze(f).prototype; f.prototype = {}; f.prototype === p", "true" },
        .{ "function* g() {} var p = {}; Object.defineProperty(g, 'prototype', { value: p, writable: false }); Object.getPrototypeOf(g()) === p", "true" },
        .{ "function f() {} f.prototype = 5; Object.getOwnPropertyDescriptor(f, 'prototype').value", "5" },
        .{ helpers ++ "class A {} [t(() => Object.defineProperty(A, 'prototype', { writable: true })), t(() => Object.defineProperty(A, 'prototype', { writable: false, value: A.prototype }))].join()", "TypeError,none" },
    });
}

test "an object rest target leaves out a __proto__ taken before" {
    try expectAll(&.{
        .{ "var x, rest; ({ __proto__: x, ...rest } = { ['__proto__']: 5, a: 1 }); x + Object.keys(rest).join()", "5a" },
    });
}
