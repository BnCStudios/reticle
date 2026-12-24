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
