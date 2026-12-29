//! What the constructors of collections and buffers do besides making an instance.

const support = @import("support.zig");

test "collections and buffers need new and honour new.target" {
    try support.expectAll(&.{
        .{ "[Map, Set, WeakMap, WeakSet, ArrayBuffer, Uint8Array, DataView].map((c) => t(() => c(new ArrayBuffer(1)))).join()", "TypeError,TypeError,TypeError,TypeError,TypeError,TypeError,TypeError" },
        .{ "function T() {} [Map, Set, WeakMap, WeakSet, ArrayBuffer, Uint8Array, DataView].map((c) => Object.getPrototypeOf(Reflect.construct(c, c === DataView ? [new ArrayBuffer(1)] : [], T)) === T.prototype).join()", "true,true,true,true,true,true,true" },
        .{ "function T() {} T.prototype = 5; [Map, Uint8Array, DataView, Iterator].map((c) => Object.getPrototypeOf(Reflect.construct(c, [new ArrayBuffer(1)].slice(c === Map), T)) === c.prototype).join()", "true,true,true,true" },
        .{ "class B extends Uint8Array {} const b = new B([1, 2]); [b instanceof B, b.length, b.map((x) => x) instanceof B].join()", "true,2,true" },
    });
}

test "script that runs while the prototype is read cannot leave a view out of bounds" {
    const target = "const b = new ArrayBuffer(8, { maxByteLength: 8 }); const make = (c, args, change) => Reflect.construct(c, args, new Proxy(c, { get(f, key) { if (key === 'prototype') change(); return f[key]; } })); ";
    try support.expectAll(&.{
        .{ target ++ "t(() => make(DataView, [b, 4, 4], () => b.resize(6)))", "RangeError" },
        .{ target ++ "t(() => make(DataView, [b, 4], () => b.resize(2)))", "RangeError" },
        .{ target ++ "t(() => make(DataView, [b, 4], () => b.transfer()))", "TypeError" },
        .{ target ++ "t(() => make(Uint8Array, [b, 4], () => b.resize(2)))", "RangeError" },
        .{ target ++ "make(DataView, [b, 4], () => b.resize(6)).byteLength", "2" },
    });
}

test "collections fill themselves with their own method" {
    try support.expectAll(&.{
        .{ "class M extends Map { set(k, v) { return super.set(k, v * 2); } } new M([[1, 2], [3, 4]]).get(3)", "8" },
        .{ "Set.prototype.add = 5; t(() => new Set([])) + t(() => new Set())", "TypeErrornone" },
        .{ "let closed = 0; const it = (v) => ({ [Symbol.iterator]: () => ({ next: () => ({ value: v }), return() { closed++; return {}; } }) }); [t(() => new Map(it(1))), t(() => new WeakSet(it(1))), t(() => new WeakMap(it([1, 1]))), closed].join()", "TypeError,TypeError,TypeError,3" },
        .{ "let closed = 0; const it = { [Symbol.iterator]: () => ({ next() { throw 'n'; }, return() { closed++; } }) }; t(() => new Set(it)) + closed", "n0" },
        .{ "[t(() => new Set(5)), t(() => new Map([1])), t(() => new Map({})), new Map([{ 0: 'a', 1: 'b' }]).get('a')].join()", "TypeError,TypeError,TypeError,b" },
    });
}
