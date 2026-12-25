//! `Function.prototype` and its methods, and the properties of errors.

const std = @import("std");
const evalStr = @import("support.zig").evalStr;
const gpa = std.testing.allocator;

test "Function.prototype is a function" {
    try evalStr(gpa,
        \\const p = Function.prototype;
        \\[typeof p, p(1), Object.getPrototypeOf(p) === Object.prototype, Object.getPrototypeOf(p.call) === p,
        \\  Object.getPrototypeOf(() => 1) === p, Object.getOwnPropertyNames(p).slice(0, 2), p.name === "", p.length,
        \\  Reflect.ownKeys(p).includes("caller")].join()
    , "function,,true,true,true,length,name,true,0,true");
}

test "bind passes on new.target and the prototype" {
    try evalStr(gpa,
        \\class A { constructor(a, b) { this.got = [a, b, new.target === A || new.target.name].join("/"); } }
        \\class B extends A {}
        \\const bound = A.bind(null, 1);
        \\const twice = bound.bind(null);
        \\[new bound(2).got, new twice(3).got, Reflect.construct(bound, [4], B).got, new bound() instanceof bound,
        \\  Object.getPrototypeOf(B.bind()) === A].join()
    , "1/2/true,1/3/true,1/4/B,true,true");
}

test "bind makes length and name from those of the function" {
    try evalStr(gpa,
        \\function f(a, b, c) {}
        \\const of = (length) => { Object.defineProperty(f, "length", { value: length }); return f.bind(null, 1).length; };
        \\const got = [f.bind(null, 1).length, f.bind(null, 1, 2, 3, 4).length, of(2 ** 31), of(Infinity), of(-Infinity), of("5"), of(2.9)];
        \\delete f.length;
        \\Object.setPrototypeOf(f, { __proto__: Function.prototype, length: 9 });
        \\const bound = Function.prototype.bind.call(f);
        \\got.push(bound.length, bound.name, Function.prototype.bind.call(Object.defineProperty(() => 1, "name", { value: 7 })).name + "|");
        \\got.join()
    , "2,0,2147483647,Infinity,0,0,1,0,bound f,bound |");
}

test "the text of built-in functions is that of a native function" {
    try evalStr(gpa,
        \\const get = Object.getOwnPropertyDescriptor(Error.prototype, "stack").get;
        \\[function f() {}.bind(), [].map, get, new Proxy(() => 1, {})].map((f) => Function.prototype.toString.call(f)).join("\n")
    ,
        \\function () { [native code] }
        \\function map() { [native code] }
        \\function get stack() { [native code] }
        \\function () { [native code] }
    );
}

test "instanceof asks a proxy for its prototype" {
    try evalStr(gpa,
        \\class A {}
        \\const p = new Proxy({}, { getPrototypeOf: () => A.prototype });
        \\let deep = new A();
        \\for (let i = 0; i < 100; i++) deep = Object.create(deep);
        \\[p instanceof A, Object.create(p) instanceof A, deep instanceof A, ({}) instanceof A].join()
    , "true,true,true,false");
}

test "caller and arguments of a function" {
    try evalStr(gpa,
        \\function sloppy() {}
        \\function strict() { "use strict"; }
        \\const name = (f) => { try { return String(f()); } catch (e) { return e.name; } };
        \\[() => sloppy.caller, () => sloppy.arguments, () => strict.caller, () => sloppy.bind().caller, () => (class {}).arguments,
        \\  ...[() => 1, { m() {} }.m, function* () {}, async function () {}].map((f) => () => f.caller)].map(name).join()
    , "undefined,undefined,TypeError,TypeError,TypeError,TypeError,TypeError,TypeError,TypeError");
}

test "the stack of an error is a string that can be replaced" {
    try evalStr(gpa,
        \\const e = new RangeError("far");
        \\const got = [e.stack, Object.hasOwn(e, "stack"), Error.prototype.stack, { __proto__: e }.stack];
        \\e.stack = "mine";
        \\got.push(e.stack, Object.keys(e), delete e.stack, e.stack);
        \\try { Error.prototype.stack = "x"; } catch (x) { got.push(x.name); }
        \\got.join()
    , "RangeError: far,false,,,mine,stack,true,RangeError: far,TypeError");
}

test "Error.isError and an empty message" {
    try evalStr(gpa,
        \\class Mine extends TypeError {}
        \\[new Mine(), Error(), {}, Object.create(Error.prototype), new Proxy(new Error(), {}), 1].map(Error.isError).join()
        \\  + " " + [new Error(""), new Error(), new Error(undefined)].map((e) => Object.hasOwn(e, "message")).join()
    , "true,true,false,false,false,false true,false,false");
}

test "the accessor of caller and arguments always throws" {
    try evalStr(gpa,
        \\const { get, set } = Object.getOwnPropertyDescriptor(Function.prototype, "caller");
        \\const sloppy = function f() {};
        \\const name = (f) => { try { return String(f()); } catch (e) { return e.name; } };
        \\sloppy.caller = 1;
        \\[() => get.call(sloppy), () => set.call(sloppy, 1), () => Reflect.apply(get, sloppy, []), () => sloppy.caller].map(name).join()
    , "TypeError,TypeError,TypeError,undefined");
}
