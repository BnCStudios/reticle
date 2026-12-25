//! What built-in constructors make when `new.target` is another function.

const std = @import("std");
const evalStr = @import("support.zig").evalStr;

test "an instance inherits from the prototype of new.target" {
    try evalStr(std.testing.allocator,
        \\function Target() {}
        \\const got = [Object, Array, Error, TypeError, AggregateError].map((ctor) => {
        \\  const made = Reflect.construct(ctor, [[]], Target);
        \\  return Object.getPrototypeOf(made) === Target.prototype && Array.isArray(made) === (ctor === Array);
        \\});
        \\got.join()
    , "true,true,true,true,true");
}

test "a new.target without a prototype object gives the usual prototype" {
    try evalStr(std.testing.allocator,
        \\function Target() {}
        \\Target.prototype = 1;
        \\[Object, Array, RangeError, AggregateError].map((ctor) =>
        \\  Object.getPrototypeOf(Reflect.construct(ctor, [[]], Target)) === ctor.prototype).join()
    , "true,true,true,true");
}

test "the prototype is read once, before the arguments are converted" {
    try evalStr(std.testing.allocator,
        \\const log = [];
        \\const target = new Proxy(function () {}, {
        \\  get(t, key) { log.push(key); return key === "prototype" ? Array.prototype : t[key]; },
        \\});
        \\const message = { toString() { log.push("message"); return "m"; } };
        \\const made = Reflect.construct(Error, [message], target);
        \\Reflect.construct(Array, [3], target);
        \\Reflect.construct(Object, [{}], target);
        \\log.join() + " " + (Object.getPrototypeOf(made) === Array.prototype)
    , "prototype,message,prototype,prototype true");
}

test "Object.prototype can be the prototype of any instance" {
    try evalStr(std.testing.allocator,
        \\function Target() {}
        \\Target.prototype = Object.prototype;
        \\const list = Object.setPrototypeOf([], Object.prototype);
        \\const fn = Object.setPrototypeOf(() => 1, Object.prototype);
        \\[Reflect.construct(Array, [], Target), list, fn].map((o) => Object.getPrototypeOf(o) === Object.prototype).join()
    , "true,true,true");
}

test "a wrapper object inherits from new.target, read after the argument is converted" {
    try evalStr(std.testing.allocator,
        \\const log = [];
        \\const target = new Proxy(function () {}, { get(t, key) { log.push(key); return Array.prototype; } });
        \\const text = { toString() { log.push("text"); return "ab"; } };
        \\const number = { valueOf() { log.push("number"); return 7; } };
        \\const made = [Reflect.construct(String, [text], target), Reflect.construct(Number, [number], target), Reflect.construct(Boolean, [1], target)];
        \\class Name extends String {}
        \\const name = new Name("xy");
        \\log.join() + " " + made.every((o) => Object.getPrototypeOf(o) === Array.prototype) + " " +
        \\  [String.prototype.valueOf.call(made[0]), Number.prototype.valueOf.call(made[1]), Boolean.prototype.valueOf.call(made[2])] + " " +
        \\  [name instanceof Name, name.length, name + "z"]
    , "text,prototype,number,prototype,prototype true ab,7,true true,2,xyz");
}

test "Symbol and BigInt throw after new, but can be extended" {
    try evalStr(std.testing.allocator,
        \\class S extends Symbol {}
        \\class B extends BigInt {}
        \\let read = 0;
        \\const arg = { toString() { read++; return "1"; } };
        \\[Symbol, BigInt, S, B].map((c) => { try { new c(arg); return "made"; } catch (e) { return e.name; } }).join() + " " + read
    , "TypeError,TypeError,TypeError,TypeError 0");
}

test "a call that a constructor makes sees no new.target" {
    try evalStr(std.testing.allocator,
        \\class Mine extends Array {}
        \\let inner;
        \\const message = { toString() { inner = Array(2); return "m"; } };
        \\class Failure extends Error {}
        \\const made = new Failure(message);
        \\const own = new Mine(3);
        \\[inner.constructor === Array, made instanceof Failure, own instanceof Mine, own.length].join()
    , "true,true,true,3");
}
