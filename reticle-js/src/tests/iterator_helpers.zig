//! Iterator, its helpers, and how they close what is under them.

const std = @import("std");
const js = @import("../root.zig");
const support = @import("support.zig");

const helpers =
    \\const log = [];
    \\function source(name, n = Infinity, extra = {}) {
    \\  let i = 0;
    \\  return { __proto__: Iterator.prototype, next() { log.push(name + '.next'); return i < n ? { value: ++i, done: false } : { value: undefined, done: true }; },
    \\    return() { log.push(name + '.return'); return {}; }, ...extra };
    \\}
    \\
;

test "Iterator itself" {
    try support.expectAll(&.{
        .{ "[t(() => new Iterator()), t(() => Iterator()), t(() => Reflect.construct(Iterator, [], Iterator)), Iterator.length, Iterator.name].join()", "TypeError,TypeError,TypeError,0,Iterator" },
        .{ "class I extends Iterator {} const i = new I(); [i instanceof I, i instanceof Iterator, i[Symbol.iterator]() === i].join()", "true,true,true" },
        .{ "Iterator.prototype === Object.getPrototypeOf(Object.getPrototypeOf([].values())) && (function* () {})() instanceof Iterator", "true" },
        .{ "const d = Object.getOwnPropertyDescriptor(Iterator.prototype, 'constructor'); [typeof d.get, typeof d.set, d.enumerable, d.configurable, d.get.call() === Iterator].join()", "function,function,false,true,true" },
        .{ "const o = { __proto__: Iterator.prototype }; o[Symbol.toStringTag] = 'mine'; o.constructor = 5; [String(o), o.constructor, Object.keys(o).join(), String(Iterator.prototype), t(() => { 'use strict'; Iterator.prototype.constructor = 1; })].join()", "[object mine],5,constructor,[object Iterator],TypeError" },
        .{ "(function* () {})().toString() + Object.prototype.toString.call((async function* () {})())", "[object Generator][object AsyncGenerator]" },
    });
}

test "Iterator.from" {
    try support.expectAll(&.{
        .{ "const g = [1].values(); [Iterator.from(g) === g, Iterator.from([7, 8]).toArray().join(), Iterator.from('ab').toArray().join('-')].join()", "true,7,8,a-b" },
        .{ helpers ++ "const w = Iterator.from({ next: function () { return this.r; }, r: { done: true } }); [w instanceof Iterator, w.next().done, w.return().done, 'next' in w].join()", "true,true,true,true" },
        .{ "[t(() => Iterator.from(5)), t(() => Iterator.from({ [Symbol.iterator]: 5 })), t(() => Iterator.from({ [Symbol.iterator]: () => 5 })), t(() => Iterator.from({}).next())].join()", "TypeError,TypeError,TypeError,TypeError" },
    });
}

test "helpers produce values one at a time" {
    try support.expectAll(&.{
        .{ "[1, 2, 3, 4].values().map((x, i) => x * 10 + i).toArray().join()", "10,21,32,43" },
        .{ "[1, 2, 3, 4].values().filter((x, i) => i % 2).toArray().join()", "2,4" },
        .{ "[1, 2].values().flatMap((x, i) => [x, i, [x]]).toArray().length + ',' + t(() => [1].values().flatMap(() => 'ab').next())", "6,TypeError" },
        .{ "[[1, 2, 3].values().take(2), [1, 2, 3].values().drop(2), [1, 2].values().take(Infinity), [1].values().drop(5)].map((i) => i.toArray().join()).join('|')", "1,2|3|1,2|" },
        .{ helpers ++ "source('a').map((x) => x).filter((x) => x > 1).drop(1).take(2).toArray().join() + '|' + log.join()", "3,4|a.next,a.next,a.next,a.next,a.return" },
        .{ helpers ++ "const h = source('a', 1).map((x) => x); [h.next().value, h.next().done, h.next().done, h.return().done, log.join()].join()", "1,true,true,true,a.next,a.next" },
        .{ "const i = [1].values(); i.next(); const h = i.map((x) => x); String(h) + Object.keys(h).length + (h instanceof Iterator)", "[object Iterator Helper]0true" },
        .{ "let h; h = [1].values().map(() => h.next()); t(() => h.next())", "TypeError" },
        .{ "let h, r; h = { __proto__: Iterator.prototype, next: () => ({ value: 1 }), return() { r = t(() => h2.next()); return {}; } }; const h2 = h.map((x) => x); h2.next(); h2.return(); r", "TypeError" },
        .{ "const n = [1].values().map((x) => x).next; [t(() => n.call({})), t(() => n.call([].values()))].join()", "TypeError,TypeError" },
    });
}

test "methods that use up an iterator" {
    try support.expectAll(&.{
        .{ "[[1, 2, 3].values().reduce((a, b) => a + b), [1, 2].values().reduce((a, b, i) => a + b * i, 10), t(() => [].values().reduce(() => 1))].join()", "6,12,TypeError" },
        .{ helpers ++ "[source('a').some((x) => x === 2), source('b').every((x) => x < 2), source('c').find((x) => x > 1), log.join()].join()", "true,false,2,a.next,a.next,a.return,b.next,b.next,b.return,c.next,c.next,c.return" },
        .{ "[[1].values().some(() => 0), [1].values().every(() => 1), [1].values().find(() => 0), [1].values().forEach(() => 1)].join()", "false,true,," },
        .{ "[[1, null, 'a', undefined, [2, 3]].values().join('-'), [1, 2].values().join(), [].values().join('x')].join('|')", "1--a--2,3|1,2|" },
        .{ helpers ++ "[t(() => source('a').join({ toString() { throw 's'; } })), t(() => source('b').map(() => Symbol()).join()), log.join()].join()", "s,TypeError,a.return,b.next,b.return" },
        .{ "[[1, NaN].values().includes(NaN), [-0].values().includes(0), [1, 2].values().includes(1, 1), [1].values().includes(1, Infinity), [].values().includes(undefined)].join()", "true,true,false,false,false" },
        .{ helpers ++ "[source('a').includes(2), t(() => source('b').includes(1, '1')), t(() => source('c').includes(1, 0.5)), t(() => source('d').includes(1, -1)), t(() => source('e').includes(1, 2 ** 53)), log.join()].join()", "true,TypeError,TypeError,RangeError,RangeError,a.next,a.next,a.return,b.return,c.return,d.return,e.return" },
        .{ "[2 ** 53 - 1, Infinity, 2 ** 53].map((n) => t(() => [].values().take(n))).join()", "none,none,RangeError" },
        .{ helpers ++ "[t(() => source('a').forEach(() => { throw 'mine'; })), log.join()].join()", "mine,a.next,a.return" },
    });
}

test "a bad argument closes the iterator before its next is read" {
    try support.expectAll(&.{
        .{ helpers ++ "const s = (n) => ({ __proto__: source(n), get next() { log.push(n + '.get'); } }); [t(() => s('a').map(1)), t(() => s('b').take(NaN)), t(() => s('c').drop(-1)), t(() => s('d').take({ valueOf() { throw 'v'; } })), t(() => s('e').reduce()), log.join()].join()", "TypeError,RangeError,RangeError,v,TypeError,a.return,b.return,c.return,d.return,e.return" },
        // The first error wins over that of `return`.
        .{ helpers ++ "t(() => source('a', 1, { return() { throw 'late'; } }).map((x) => { throw 'first'; }).next())", "first" },
        .{ helpers ++ "t(() => source('a', 1, { return() { throw 'late'; } }).take(0).next())", "late" },
        .{ "t(() => Iterator.prototype.map.call(1, () => 1)) + t(() => Iterator.prototype.toArray.call(null))", "TypeErrorTypeError" },
    });
}

test "return closes everything that is open" {
    try support.expectAll(&.{
        .{ helpers ++ "const h = source('a').flatMap(() => source('b')); h.next(); h.return(); log.join()", "a.next,b.next,b.return,a.return" },
        .{ helpers ++ "const h = source('a').flatMap(() => source('b', 1, { return() { throw 'b'; } })); h.next(); [t(() => h.return()), h.next().done, log.join()].join()", "b,true,a.next,b.next,a.return" },
        .{ helpers ++ "source('a').map((x) => x).return(); log.join()", "a.return" },
        .{ helpers ++ "const h = Iterator.concat(source('a', 1), source('b')); h.next(); h.next(); h.return(); log.join()", "a.next,a.next,b.next,b.return" },
        .{ helpers ++ "Iterator.concat(source('a')).return(); log.length", "0" },
        .{ helpers ++ "const h = Iterator.zip([source('a'), source('b'), source('c')]); h.return(); log.join()", "c.return,b.return,a.return" },
    });
}

test "Iterator.concat" {
    try support.expectAll(&.{
        .{ "Iterator.concat([1, 2], new Set([3]), [], (function* () { yield 4; })()).toArray().join()", "1,2,3,4" },
        .{ "[Iterator.concat().next().done, t(() => Iterator.concat([1], 5)), t(() => Iterator.concat('ab')), t(() => Iterator.concat({})), Iterator.concat.length].join()", "true,TypeError,TypeError,TypeError,0" },
        .{ "let opened = 0; const it = { [Symbol.iterator]() { opened++; return [1].values(); } }; const h = Iterator.concat(it, it); const before = opened; h.next(); [before, opened, h.next().value, opened].join()", "0,1,1,2" },
    });
}

test "Iterator.zip" {
    try support.expectAll(&.{
        .{ "Iterator.zip([[1, 2, 3], ['a', 'b']]).toArray().map((r) => r.join('')).join()", "1a,2b" },
        .{ "Iterator.zip([[1, 2, 3], ['a', 'b'], []], { mode: 'longest', padding: ['x', 'y'] }).toArray().map((r) => r.join('')).join()", "1a,2b,3y" },
        .{ "const z = Iterator.zip([[1], [2, 3]], { mode: 'strict' }); [z.next().value.join(), t(() => z.next()), z.next().done].join()", "1,2,TypeError,true" },
        .{ helpers ++ "const z = Iterator.zip([source('a', 1), source('b', 1), source('c', 3)], { mode: 'strict' }); z.next(); log.length = 0; [t(() => z.next()), log.join()].join()", "TypeError,a.next,b.next,c.next,c.return" },
        .{ helpers ++ "const z = Iterator.zip([source('a', 3), source('b', 1), source('c', 3)], { mode: 'strict' }); z.next(); log.length = 0; [t(() => z.next()), log.join()].join()", "TypeError,a.next,b.next,c.return,a.return" },
        .{ helpers ++ "const z = Iterator.zip([source('a'), source('b', 0), source('c')]); [z.next().done, log.join()].join()", "true,a.next,b.next,c.return,a.return" },
        .{ helpers ++ "const z = Iterator.zip([source('a'), source('b', 1, { next() { throw 'b'; } }), source('c')]); [t(() => z.next()), log.join()].join()", "b,a.next,c.return,a.return" },
        .{ helpers ++ "[t(() => Iterator.zip([source('a'), source('b'), 5])), log.join()].join()", "TypeError,b.return,a.return" },
        .{ "[t(() => Iterator.zip(1)), t(() => Iterator.zip([], 1)), t(() => Iterator.zip([], { mode: 'odd' })), t(() => Iterator.zip([], { mode: 'longest', padding: 1 })), Iterator.zip([]).next().done, t(() => Iterator.zip([], { mode: 'strict', padding: 1 }))].join()", "TypeError,TypeError,TypeError,TypeError,true,none" },
        .{ "Iterator.zip([[], []], { mode: 'longest' }).next().done", "true" },
    });
}

test "Iterator.zipKeyed" {
    try support.expectAll(&.{
        .{ "const r = Iterator.zipKeyed({ a: [1, 2], b: 'x' && ['p', 'q'], c: undefined }).toArray(); r.map((o) => Object.keys(o).join('') + o.a + o.b).join() + Object.getPrototypeOf(r[0])", "ab1p,ab2qnull" },
        .{ "const s = Symbol(); const o = { [s]: [1] }; Object.defineProperty(o, 'hidden', { value: [2] }); const r = Iterator.zipKeyed(o).next().value; r[s] + Object.keys(r).length", "1" },
        .{ "Iterator.zipKeyed({ a: [1], b: [] }, { mode: 'longest', padding: { b: 'pad' } }).next().value.b", "pad" },
        .{ helpers ++ "[t(() => Iterator.zipKeyed({ a: source('a'), get b() { throw 'b'; } })), log.join()].join()", "b,a.return" },
        // The answer of a trap must be a descriptor, and one that fits the target.
        .{ helpers ++ "const wrap = (d) => new Proxy({ a: source('a'), b: [1] }, { getOwnPropertyDescriptor: (o, k) => k === 'a' ? Reflect.getOwnPropertyDescriptor(o, k) : d }); [t(() => Iterator.zipKeyed(wrap({ enumerable: true, configurable: true, get: 1 }))), t(() => Iterator.zipKeyed(wrap({ enumerable: true, configurable: false, value: 1 }))), t(() => Iterator.zipKeyed(wrap(1))), log.join()].join()", "TypeError,TypeError,TypeError,a.return,a.return,a.return" },
        .{ "t(() => Iterator.zipKeyed(new Proxy({ a: [1] }, { getOwnPropertyDescriptor() { return { enumerable: true, configurable: true, get: 1 }; } })))", "TypeError" },
        .{ "Iterator.zipKeyed(new Proxy({ a: [1], b: [2] }, { getOwnPropertyDescriptor: (o, k) => k === 'b' ? Reflect.getOwnPropertyDescriptor(o, k) : undefined })).next().value.b", "2" },
    });
}

test "long iterations end with the budget and the engine goes on" {
    // All of them end by themselves, so that a loop that is not charged fails the
    // test instead of hanging it.
    const long = "Array.prototype.values.call({ length: 2 ** 18 })";
    const sources = [_][]const u8{
        "let n = 0; ({ __proto__: Iterator.prototype, next: () => ({ done: ++n > 2 ** 18 }) }).toArray()",
        "({ __proto__: Iterator.prototype, next: Object.prototype.valueOf }).drop(2 ** 18).next()",
        long ++ ".drop(2 ** 18).next()",
        long ++ ".includes(1)",
        "[..." ++ long ++ "]",
        "const s = new Set([1]); for (const x of s) { s.delete(x); if (x < 2 ** 18) s.add(x + 1); }",
    };
    for (sources) |source| {
        var eng = try js.Engine.init(std.testing.allocator, .{ .max_instructions = 20_000, .heap = .{ .max_heap_objects = 1_000_000 } });
        defer eng.deinit();
        std.testing.expectError(error.InstructionLimitExceeded, eng.eval(source)) catch |err| {
            std.debug.print("{s}\n", .{source});
            return err;
        };
        eng.resetInstructionCount();
        try std.testing.expectEqual(3, (try eng.eval("[1, 2].values().reduce((a, b) => a + b)")).number);
    }
}

test "running out of memory leaves helpers usable" {
    const source =
        \\Iterator.zipKeyed({ a: Iterator.concat([1], new Set([2])).map((x) => x), b: [3, 4].values().flatMap((x) => [x]) }, { mode: 'longest' }).toArray().length
        \\+ new Set([1, 2]).union(new Map([[5, 6]])).size
    ;
    // Every allocation of the script fails once; that of the engine's start is not
    // repeated here.
    var failures: usize = 0;
    while (true) : (failures += 1) {
        var failing: std.testing.FailingAllocator = .init(std.testing.allocator, .{});
        var eng = try js.Engine.init(failing.allocator(), .{ .heap = .{ .stress = false } });
        defer eng.deinit();
        failing.fail_index = failing.alloc_index + failures;
        const result = eng.eval(source);
        if (!failing.has_induced_failure) {
            try std.testing.expectEqual(5, (try result).number);
            break;
        }
        try std.testing.expectError(error.OutOfMemory, result);
        failing.fail_index = std.math.maxInt(usize);
        try std.testing.expectEqual(5, (try eng.eval(source)).number);
    }
    try std.testing.expect(failures > 10);
}
