//! The invariants that every trap of a proxy has to keep.

const std = @import("std");
const js = @import("../root.zig");
const evalStr = @import("support.zig").evalStr;
const gpa = std.testing.allocator;

/// `fixed` has the properties `x` (read-only), `g` (a getter that is missing) and
/// `s` (a setter that is missing), none of which can be deleted. `closed` cannot
/// be extended.
const targets =
    \\const fixed = Object.defineProperties({ open: 1 }, { x: { value: 1 }, w: { value: 1, writable: true }, g: { set() {} }, s: { get() {} } });
    \\const closed = Object.preventExtensions({ a: 1 });
    \\const trap = (target, handler, use) => { try { return String(use(new Proxy(target, handler))); } catch (e) { return e.name; } };
    \\
;

test "get and set tell the truth about fixed properties" {
    try evalStr(gpa, targets ++
        \\[trap(fixed, { get: () => 2 }, (p) => p.x), trap(fixed, { get: () => 1 }, (p) => p.x), trap(fixed, { get: () => 2 }, (p) => p.w),
        \\  trap(fixed, { get: () => 2 }, (p) => p.g), trap(fixed, { get: () => 2 }, (p) => p.open),
        \\  trap(fixed, { set: () => true }, (p) => p.x = 2), trap(fixed, { set: () => true }, (p) => p.x = 1), trap(fixed, { set: () => true }, (p) => p.s = 1)].join()
    , "TypeError,1,2,TypeError,2,TypeError,1,TypeError");
}

test "has and deleteProperty cannot hide what stays" {
    try evalStr(gpa, targets ++
        \\const no = { has: () => false }, gone = { deleteProperty: () => true };
        \\[trap(fixed, no, (p) => "x" in p), trap(fixed, no, (p) => "open" in p), trap(closed, no, (p) => "a" in p), trap(closed, no, (p) => "b" in p),
        \\  trap(fixed, gone, (p) => delete p.x), trap(fixed, gone, (p) => delete p.open), trap(closed, gone, (p) => delete p.a)].join()
    , "TypeError,false,TypeError,false,TypeError,true,TypeError");
}

test "getOwnPropertyDescriptor fits the target" {
    try evalStr(gpa, targets ++
        \\const own = (target, key, result) => trap(target, { getOwnPropertyDescriptor: () => result }, (p) => {
        \\  const d = Object.getOwnPropertyDescriptor(p, key);
        \\  return d && [d.value, d.writable, d.enumerable, d.configurable].join("/");
        \\});
        \\[own(fixed, "x", undefined), own(closed, "a", undefined), own(fixed, "open", undefined), own(fixed, "open", 1),
        \\  own(fixed, "open", { value: 2, configurable: true }), own(fixed, "open", { value: 2 }), own(fixed, "none", { configurable: false }),
        \\  own(closed, "b", { configurable: true }), own(fixed, "w", { value: 1, writable: false }), own(fixed, "x", { value: 1 })].join()
    , "TypeError,TypeError,undefined,TypeError,2/false/false/true,TypeError,TypeError,TypeError,TypeError,1/false/false/false");
}

test "defineProperty fits the target" {
    try evalStr(gpa, targets ++
        \\let seen;
        \\const define = (target, key, desc) => trap(target, { defineProperty: (t, k, d) => { seen = Object.keys(d).join("/"); return true; } },
        \\  (p) => Reflect.defineProperty(p, key, desc));
        \\[define(closed, "b", {}), define(fixed, "n", { configurable: false }), define(fixed, "n", { value: 1 }), seen, define(fixed, "open", { configurable: false }),
        \\  define(fixed, "x", { value: 2 }), define(fixed, "w", { writable: false }), define(fixed, "x", { value: 1, configurable: false })].join()
    , "TypeError,TypeError,true,value,TypeError,TypeError,TypeError,true");
}

test "ownKeys lists what stays, and each key once" {
    try evalStr(gpa, targets ++
        \\const keys = (target, list) => trap(target, { ownKeys: () => list }, (p) => Reflect.ownKeys(p).join("/"));
        \\[keys(fixed, []), keys(fixed, ["x", "w", "g", "s"]), keys(fixed, ["x", "w", "g", "s", "new"]), keys(closed, ["a", "b"]), keys(closed, []), keys(closed, ["a"]),
        \\  keys({}, ["a", "a"]), keys({}, [1]), keys({}, "ab"), keys({}, { length: 1, 0: "k" })].join()
    , "TypeError,x/w/g/s,x/w/g/s/new,TypeError,TypeError,a,TypeError,TypeError,TypeError,k");
}

test "the traps for prototypes and extensibility" {
    try evalStr(gpa, targets ++
        \\const proto = {};
        \\[trap({}, { getPrototypeOf: () => proto }, (p) => Object.getPrototypeOf(p) === proto), trap(closed, { getPrototypeOf: () => proto }, Object.getPrototypeOf),
        \\  trap({}, { getPrototypeOf: () => 1 }, Object.getPrototypeOf), trap(closed, { setPrototypeOf: () => true }, (p) => Reflect.setPrototypeOf(p, proto)),
        \\  trap({}, { isExtensible: () => false }, Object.isExtensible), trap({}, { preventExtensions: () => true }, Object.preventExtensions),
        \\  trap(closed, { preventExtensions: () => true }, (p) => Reflect.preventExtensions(p))].join()
    , "true,TypeError,TypeError,TypeError,TypeError,TypeError,true");
}

test "keys reach a trap as strings or symbols" {
    try evalStr(gpa,
        \\const log = [], s = Symbol("s");
        \\const note = (r) => (t, k) => { log.push(typeof k === "symbol" ? "sym" : typeof k + k); return r; };
        \\const p = new Proxy({}, { get: note(1), has: note(false), deleteProperty: note(true), getOwnPropertyDescriptor: note(undefined) });
        \\p[1]; p[s]; 2 in p; delete p[3]; Object.hasOwn(p, { toString: () => "four" }); p[null];
        \\log.join()
    , "string1,sym,string2,string3,stringfour,stringnull");
}

test "objects inherit from proxies" {
    try evalStr(gpa,
        \\const log = [];
        \\const o = Object.create(new Proxy({}, {
        \\  get: (t, k, r) => { log.push("get " + k + (r === o)); return 5; },
        \\  set: (t, k, v, r) => { log.push("set " + k + (r === o)); return true; },
        \\  has: (t, k) => { log.push("has " + k); return true; },
        \\}));
        \\const got = [o.a, "b" in o]; o.c = 1;
        \\got.concat(Object.keys(o).length, log).join()
    , "5,true,0,get atrue,has b,set ctrue");
}

test "a write through a proxy defines the property on the receiver" {
    try evalStr(gpa,
        \\const log = [];
        \\const target = { a: 1 };
        \\const p = new Proxy(target, {
        \\  getOwnPropertyDescriptor: (t, k) => { log.push("own " + k); return Reflect.getOwnPropertyDescriptor(t, k); },
        \\  defineProperty: (t, k, d) => { log.push("define " + k + Object.keys(d)); return Reflect.defineProperty(t, k, d); },
        \\});
        \\p.a = 2; p.b = 3;
        \\const re = /x/g, outer = new Proxy(new Proxy(re, {}), {});
        \\outer.lastIndex = 4;
        \\log.concat(target.a, target.b, re.lastIndex).join()
    , "own a,define avalue,own b,define bvalue,writable,enumerable,configurable,2,3,4");
}

test "a chain of proxies is bounded" {
    for ([_][]const u8{ "p.x", "p.x = 1", "'x' in p", "delete p.x", "Object.keys(p)", "Object.getPrototypeOf(p)", "Object.isExtensible(p)", "Object.freeze(p)" }) |use| {
        var eng = try js.Engine.init(gpa, .{});
        defer eng.deinit();
        const source = try std.mem.concat(gpa, u8, &.{ "let p = {}; for (let i = 0; i < 20000; i++) p = new Proxy(p, {}); ", use });
        defer gpa.free(source);
        try std.testing.expectError(error.JsException, eng.eval(source));
        try std.testing.expectEqualStrings("RangeError", eng.inner.thrown.?.err.name);
    }
}

test "ownKeys looks at each key of the target once" {
    try evalStr(gpa,
        \\let n = 0;
        \\const inner = new Proxy(Object.preventExtensions({ a: 1 }), { getOwnPropertyDescriptor(t, k) { n++; return Reflect.getOwnPropertyDescriptor(t, k); } });
        \\[Reflect.ownKeys(new Proxy(inner, { ownKeys: () => ["a"] })).join(), n].join()
    , "a,1");
}

test "ownKeys stops at the first entry that is not a key" {
    try evalStr(gpa,
        \\let read = false;
        \\const p = new Proxy({}, { ownKeys: () => ({ length: 2, 0: 1, get 1() { read = true; throw 42; } }) });
        \\try { Reflect.ownKeys(p); } catch (e) { [e instanceof TypeError, read].join(); }
    , "true,false");
}
