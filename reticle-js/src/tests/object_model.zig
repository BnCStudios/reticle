//! Properties, prototypes and integrity levels of every kind of object.

const std = @import("std");
const js = @import("../root.zig");
const evalStr = @import("support.zig").evalStr;
const gpa = std.testing.allocator;

/// One object of each kind.
const kinds =
    \\const kinds = () => [{}, [], function () {}, [].map.bind(), /x/, new Error("e"), new Map(), new Set(), Promise.resolve(), new Uint8Array(1), new ArrayBuffer(1),
    \\  new DataView(new ArrayBuffer(1)), new WeakMap(), new Proxy({}, {}), (function* () {})(), Object(1), Object("ab")];
    \\const all = (check) => kinds().map((o, i) => check(o) ? "" : i).filter(String).join() || "all";
    \\
;

test "small record enumeration skips hidden properties and observes getters" {
    try evalStr(gpa,
        \\const a = {abcd:1, abce:2, abcde:3, bbcde:4, [Symbol()]:5};
        \\Object.defineProperty(a, 'abce', {enumerable:false});
        \\const b = {get a(){delete this.b; this.c=3; return 1}, b:2}, c={z:0, 10:1, 2:2};
        \\[Object.keys(a), Object.values(a), Object.entries(a).flat(), Object.values(b), Object.keys(c)].join('|')
    , "abcd,abcde,bbcde|1,3,4|abcd,1,abcde,3,bbcde,4|1|2,10,z");
}

test "a property turns from a value into an accessor and back" {
    try evalStr(gpa,
        \\const o = { a: 1, x: 2, b: 3 }, log = [], get = () => 7, set = (v) => log.push(v);
        \\const show = () => { const d = Object.getOwnPropertyDescriptor(o, "x"); return Object.keys(d).map((k) => k[0] + (d[k] === get ? "G" : d[k] === set ? "S" : d[k])).join() + ":" + Object.keys(o).join(""); };
        \\const define = (d) => { Object.defineProperty(o, "x", d); log.push(show()); };
        \\define({ get }); define({ set }); define({ enumerable: false }); o.x = 5; log.push(o.x);
        \\define({ get: undefined }); log.push(o.x); define({ set: undefined }); define({ value: 4 }); define({ writable: true, enumerable: true }); o.x = 6; log.push(o.x);
        \\define({ get, configurable: false });
        \\for (const d of [{ value: 1 }, { get: set }, { set }, { enumerable: false }, { configurable: true }, { get, set: undefined }]) log.push(Reflect.defineProperty(o, "x", d));
        \\log.push(show(), delete o.x, Reflect.ownKeys(o).join("")); log.join("|")
    , "gG,sundefined,etrue,ctrue:axb|gG,sS,etrue,ctrue:axb|gG,sS,efalse,ctrue:ab|5|7|gundefined,sS,efalse,ctrue:ab||gundefined,sundefined,efalse,ctrue:ab|v4,wfalse,efalse,ctrue:ab|v4,wtrue,etrue,ctrue:axb|6|gG,sundefined,etrue,cfalse:axb|false|false|false|false|false|true|gG,sundefined,etrue,cfalse:axb|false|axb");
}

test "copies, spreads and integrity levels of accessors" {
    try evalStr(gpa,
        \\let n = 0; const o = { get g() { return ++n; }, set s(v) { n = v; }, d: 1 };
        \\const c = { ...o }, a = Object.assign({}, o), f = Object.freeze(Object.create(null, Object.getOwnPropertyDescriptors(o))), kind = (x, k) => "get" in Object.getOwnPropertyDescriptor(x, k);
        \\f.s = 40; const e = Object.seal({ get q() { return 1; }, r: 2 }); e.r = 3;
        \\[c.g, a.g, "s" in c, c.s, kind(c, "g"), kind(f, "g"), f.g, Object.isFrozen(f), Object.isFrozen(e), e.q + e.r, JSON.stringify(o), Object.entries(o).join(";"), Object.values(f).length].join()
    , "1,2,true,,false,true,41,true,false,4,{\"g\":42,\"d\":1},g,43;s,;d,1,3");
}

test "every kind of object takes properties and prototypes" {
    try evalStr(gpa, kinds ++
        \\const s = Symbol(), proto = { inherited: 7 };
        \\[all((o) => { o.p = 1; o[s] = 2; return o.p === 1 && o[s] === 2 && Object.keys(o).at(-1) === "p" && Object.getOwnPropertySymbols(o).includes(s); }),
        \\  all((o) => Object.setPrototypeOf(o, proto) === o && Object.getPrototypeOf(o) === proto && o.inherited === 7),
        \\  all((o) => Object.setPrototypeOf(o, null) === o && Object.getPrototypeOf(o) === null && Reflect.get(o, "toString") === undefined),
        \\  all((o) => { Object.defineProperty(o, "g", { get() { return this === o; }, configurable: true }); return o.g && delete o.g && !("g" in o); })].join(" ")
    , "all all all all");
}

test "integrity levels of every kind of object" {
    try evalStr(gpa, kinds ++
        \\"use strict";
        \\const fails = (f) => { try { f(); return false; } catch (e) { return e instanceof TypeError; } };
        \\const usual = (o) => !ArrayBuffer.isView(o) || o instanceof DataView;
        \\[all((o) => { o.p = 1; if (usual(o)) Object.freeze(o); return !usual(o) || Object.isFrozen(o) && !Reflect.set(o, "p", 2) && !Reflect.deleteProperty(o, "p") && !Reflect.set(o, "q", 1) && o.p === 1; }),
        \\  all((o) => { o.p = 1; if (usual(o)) Object.seal(o); return !usual(o) || Object.isSealed(o) && Reflect.set(o, "p", 2) && !Reflect.deleteProperty(o, "p") && o.p === 2; }),
        \\  all((o) => { Object.preventExtensions(o); return !Object.isExtensible(o) && !Reflect.setPrototypeOf(o, {}) && !Reflect.defineProperty(o, "z", { value: 1 }); }),
        \\  fails(() => Object.freeze(new Uint8Array(1))), fails(() => Object.seal(new Uint8Array(1))), Object.isFrozen(1), Object.freeze(1)].join(" ")
    , "all all all true true true 1");
}

test "any object can be a prototype" {
    try evalStr(gpa,
        \\const list = Object.create([1, 2, 3]);
        \\const view = Object.create(new Uint8Array([4, 5]));
        \\const fn = Object.create(function named(a, b) {});
        \\list[1] = 9; view[1] = 6;
        \\[list.length, list[0], list[1], "2" in list, "3" in list, Object.keys(list), view[1], Object.hasOwn(view, 1), 5 in view, fn.name, fn.length, "prototype" in fn].join()
    , "3,1,9,true,false,1,6,true,false,named,2,true");
}

test "a write follows the standard along the prototypes" {
    try evalStr(gpa,
        \\const log = [];
        \\const base = Object.defineProperties({}, { ro: { value: 1 }, get: { get: () => 1 }, set: { set(v) { log.push(this === o, v); } } });
        \\const o = Object.create(base);
        \\const frozen = Object.create(Object.freeze([1]));
        \\[Reflect.set(o, "ro", 2), Reflect.set(o, "get", 2), Reflect.set(o, "set", 2), Reflect.set(frozen, 0, 2), Object.keys(o).length, log].join()
    , "false,false,true,false,0,true,2");
}

test "Reflect.set writes to the receiver" {
    try evalStr(gpa,
        \\const target = { a: 1 }, receiver = Object.defineProperty({ b: 1 }, "ro", { value: 1, configurable: true });
        \\const got = [Reflect.set(target, "a", 2, receiver), target.a, receiver.a, Reflect.set(target, "ro", 2, receiver), Reflect.set(target, "a", 2, 1)];
        \\const list = [];
        \\got.push(Reflect.set({}, 2, "x", list), list.length, Reflect.set([1], "length", 5, list), list.length);
        \\got.push(Reflect.get({ get me() { return this; } }, "me", receiver) === receiver);
        \\got.join()
    , "true,1,2,false,false,true,3,true,5,true");
}

test "own keys are in the order of the standard" {
    try evalStr(gpa,
        \\const s = Symbol("s"), o = { b: 1, 2: 1, a: 1, [s]: 1, 1: 1, "-1": 1, "01": 1 };
        \\const list = Object.assign([5, 6], { z: 1 });
        \\class C { static m() {} static 3() {} }
        \\[Reflect.ownKeys(o).map(String), Reflect.ownKeys(list), Reflect.ownKeys(C), Reflect.ownKeys(Object("hi"))].join(" ")
    , "1,2,b,a,-1,01,Symbol(s) 0,1,length,z 3,length,name,prototype,m 0,1,length");
}

test "keys are converted once" {
    try evalStr(gpa,
        \\let count = 0;
        \\const key = { toString() { count++; return "k"; } };
        \\const o = {};
        \\o[key] = 1; o[key]; key in o; Object.hasOwn(o, key); Object.getOwnPropertyDescriptor(o, key); Object.defineProperty(o, key, { value: 2 }); delete o[key];
        \\String(count)
    , "7");
}

test "__proto__ and the methods that came before defineProperty" {
    try evalStr(gpa,
        \\const o = {}, proto = { get x() { return 1; }, set x(v) {} };
        \\o.__proto__ = proto;
        \\const got = [Object.getPrototypeOf(o) === proto, Object.keys(o).length, o.__lookupGetter__("x") === Object.getOwnPropertyDescriptor(proto, "x").get, typeof o.__lookupSetter__("x"), o.__lookupGetter__("y")];
        \\o.__defineGetter__("y", () => 8); o.__defineSetter__("y", () => 1);
        \\got.push(o.y, typeof o.__lookupSetter__("y"), Object.keys(o));
        \\o.__proto__ = 5; got.push(Object.getPrototypeOf(o) === proto);
        \\try { proto.__proto__ = o; } catch (e) { got.push(e.name); }
        \\try { o.__defineGetter__("z", 1); } catch (e) { got.push(e.name); }
        \\const bare = Object.create(null); bare.__proto__ = 1; got.push(Object.keys(bare));
        \\got.join()
    , "true,0,true,function,,8,function,y,true,TypeError,TypeError,__proto__");
}

test "Object.groupBy" {
    try evalStr(gpa,
        \\const s = Symbol();
        \\const got = Object.groupBy([1, 2, 3, 4], (n, i) => i === 3 ? s : n % 2 ? "odd" : "even");
        \\let closed = false;
        \\const endless = { [Symbol.iterator]: () => ({ next: () => ({ done: false }), return() { closed = true; return {}; } }) };
        \\try { Object.groupBy(endless, () => { throw 1; }); } catch {}
        \\[Object.getPrototypeOf(got), got.odd, got.even, got[s], Object.keys(got), closed].join(" ")
    , " 1,3 2 4 odd,even true");
}

test "descriptors are read before anything is defined" {
    try evalStr(gpa,
        \\const o = {}, log = [];
        \\const desc = new Proxy({ value: 1, get: undefined }, { has: (t, k) => { log.push(k); return k in t; } });
        \\try { Object.defineProperties(o, { a: { value: 1 }, b: desc }); } catch (e) { log.push(e.name); }
        \\log.concat("a" in o).join()
    , "enumerable,configurable,value,writable,get,set,TypeError,false");
}

test "assign and fromEntries use the usual steps" {
    try evalStr(gpa,
        \\const log = [];
        \\const source = new Proxy({ a: 1 }, { ownKeys: (t) => { log.push("keys"); return Reflect.ownKeys(t); }, getOwnPropertyDescriptor: (t, k) => { log.push("own"); return Reflect.getOwnPropertyDescriptor(t, k); }, get: (t, k) => { log.push("get"); return t[k]; } });
        \\const o = Object.assign({ set a(v) { log.push("set" + v); } }, null, source, "xy");
        \\const made = Object.fromEntries(new Map([["p", 1], ["__proto__", 2]]));
        \\log.concat(Object.keys(o), Object.keys(made)).join()
    , "keys,own,get,set1,0,1,a,p,__proto__");
}

test "array methods on objects with a huge length" {
    try evalStr(gpa,
        \\const o = { length: 2 ** 53 + 2 };
        \\[].splice.call(o);
        \\const got = [o.length === 2 ** 53 - 1];
        \\const stops = { get "9007199254740986"() { throw new RangeError("stop"); }, "9007199254740987": "last", length: 2 ** 53 - 2 };
        \\try { [].unshift.call(stops, null); } catch (e) { got.push(e.message, stops["9007199254740988"]); }
        \\got.join()
    , "true,stop,last");
}

test "deleting properties of primitives" {
    try evalStr(gpa, "[delete (1).a, delete true.x, delete 'ab'.foo, delete 1n.a, delete Symbol().a, delete 'ab'.length, delete 'ab'[0], delete 'ab'[2]].join()", "true,true,true,true,true,false,false,true");
}

test "a new array length is converted twice and must be the same" {
    try evalStr(gpa,
        \\const got = [];
        \\const set = (...values) => {
        \\  const a = [1, 2, 3]; let n = 0;
        \\  try { a.length = { valueOf: () => values[n++] }; } catch (e) { got.push(e.name); }
        \\  got.push(n, a.length);
        \\};
        \\set(1, 2); set(2, 2); set(-1, 5); set(1.5, 1);
        \\got.join()
    , "RangeError,2,3,2,2,RangeError,2,3,2,1");
}

test "moving elements of a huge object stops where script throws" {
    evalStr(gpa,
        \\const length = 2 ** 40, got = [];
        \\const run = (o, name = "shift", ...args) => { try { Array.prototype[name].call(o, ...args); } catch (e) { got.push(e === 42 ? 42 : e.name); } };
        \\run(Object.assign(Object.create({ get 1() { throw 42; } }), { length }));
        \\run(new Proxy({ length }, { has() { throw 42; } }));
        \\run(Object.assign(Object.create(new Proxy({}, { has() { throw 42; } })), { length }));
        \\run(Object.defineProperty({ length }, "0", { value: 1 }));
        \\run(Object.preventExtensions({ length, 1: 1 }));
        \\run(Object.assign(Object.create({ get [length - 1]() { throw 42; } }), { length }), "unshift", 1);
        \\got.join()
    , "42,42,42,TypeError,TypeError,42") catch |err| {
        try std.testing.expect(err != error.InstructionLimitExceeded);
        return err;
    };
}

test "an object with many properties keeps them in order and finds each" {
    try evalStr(gpa,
        \\const o = {}, model = new Map(), order = () => Object.keys(o).join() === [...model.keys()].join();
        \\let right = true, seed = 1;
        \\const random = (n) => (seed = seed * 16807 % 2147483647) % n;
        \\for (let i = 0; i < 1500; i++) {
        \\  const k = "k" + random(90);
        \\  if (random(3) === 0) { right &&= delete o[k]; model.delete(k); } else if (random(2)) { o[k] = i; model.set(k, i); }
        \\  else { Object.defineProperty(o, k, { value: i, writable: true, enumerable: true, configurable: true }); model.set(k, i); }
        \\  right &&= o[k] === model.get(k) && k in o === model.has(k);
        \\}
        \\right &&= order() && [...model].every(([k, v]) => o[k] === v);
        \\function f() {} for (let i = 0; i < 40; i++) f["p" + i] = i;
        \\Object.defineProperty(f, "prototype", { writable: false });
        \\String(right && f.name === "f" && f.p39 === 39 && f.p0 === 0 && Object.getOwnPropertyDescriptor(f, "prototype").writable === false && Reflect.ownKeys(f).length === 43);
    , "true");
}

test "a search of an object with many properties looks at few of them" {
    var eng = try js.Engine.init(gpa, .{});
    defer eng.deinit();
    const o = (try eng.eval("var o = {}; for (let i = 0; i < 2000; i++) o['k' + i] = i; for (let i = 0; i < 2000; i += 3) delete o['k' + i]; o")).object;
    var compared: usize = 0;
    for (0..2100) |i| {
        var buf: [8]u8 = undefined;
        const found = o.searchOwn(try std.fmt.bufPrint(&buf, "k{d}", .{i}), &compared);
        try std.testing.expectEqual(i < 2000 and i % 3 != 0, found != null);
    }
    try std.testing.expect(compared < 3 * 2100);
}
