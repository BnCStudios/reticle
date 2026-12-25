//! Iterators over Map and Set while script changes the collection.

const std = @import("std");
const js = @import("../root.zig");
const support = @import("support.zig");

test "iterators of Map and Set are objects of their own kind" {
    try support.expectAll(&.{
        .{ "const i = new Set([1]).values(); [typeof i.next, i[Symbol.iterator]() === i, String(i), i instanceof Iterator].join()", "function,true,[object Set Iterator],true" },
        .{ "const i = new Map([[1, 2]]).keys(); const a = i.next(), b = i.next(); [a.value, a.done, b.value, b.done, i.next().done].join()", "1,false,,true,true" },
        .{ "[Set.prototype.keys === Set.prototype.values, Set.prototype[Symbol.iterator] === Set.prototype.values, Map.prototype[Symbol.iterator] === Map.prototype.entries].join()", "true,true,true" },
        .{ "const m = new Map([[1, 2], [3, 4]]); [[...m.keys()], [...m.values()], [...m.entries()], [...m], [...new Set([5]).entries()]].join('|')", "1,3|2,4|1,2,3,4|1,2,3,4|5,5" },
        .{ "const next = new Set().values().next; [t(() => next.call(new Map().keys())), t(() => next.call({})), t(() => Set.prototype.values.call(new Map()))].join()", "TypeError,TypeError,TypeError" },
        .{ "const d = Object.getOwnPropertyDescriptor(Set.prototype, 'size'); [d.get.name, d.set, d.get.call(new Set([1, 2])), t(() => Set.prototype.size)].join()", "get size,,2,TypeError" },
        .{ "class S extends Set { get size() { return 9; } } new S([1]).size", "9" },
        .{ "Object.prototype.toString.call(Map.prototype) + Object.prototype.toString.call(new Set())", "[object Map][object Set]" },
    });
}

test "an iterator keeps its place when elements go and come" {
    try support.expectAll(&.{
        .{ "const s = new Set([1, 2, 3, 4]), seen = []; for (const x of s) { seen.push(x); if (x === 2) { s.delete(1); s.delete(3); s.add(1); } } seen.join()", "1,2,4,1" },
        .{ "const m = new Map([[1, 'a'], [2, 'b']]), seen = []; for (const [k, v] of m) { seen.push(k + v); if (k < 4) m.set(k + 2, 'c'); m.delete(k); } seen.join() + m.size", "1a,2b,3c,4c,5c0" },
        .{ "const s = new Set([1, 2]), seen = []; s.forEach((x) => { seen.push(x); if (x === 1) { s.clear(); s.add(7); s.add(1); } if (seen.length > 4) s.clear(); }); seen.join()", "1,7,1,7,1" },
        .{ "const m = new Map([[1, 1], [2, 2], [3, 3]]), seen = []; m.forEach((v, k) => { seen.push(k); m.delete(k); }); seen.join() + m.size", "1,2,30" },
        .{ "const s = new Set([1, 2, 3]), a = s.values(), b = s.values(); a.next(); a.next(); b.next(); s.delete(1); s.delete(2); [a.next().value, b.next().value, a.next().done, s.add(4) && a.next().done, b.next().value].join()", "3,3,true,true,4" },
        // A loop that ends early leaves an iterator that it did not make as it is.
        .{ "const i = new Set([1, 2, 3]).values(); for (const x of i) break; for (const x of i) break; i.next().value", "3" },
        .{ "const s = new Set([1, 2, 3]), i = s.values(); for (const x of i) break; s.delete(1); i.next().value", "2" },
        .{ "const s = new Set([1, 2, 3]); const [a] = s; for (const x of s) { s.delete(a); break; } [...s].join()", "2,3" },
    });
}

test "changed iterator methods are used" {
    try support.expectAll(&.{
        .{ "const P = Object.getPrototypeOf(new Set().values()); const next = P.next; P.next = function () { const r = next.call(this); if (!r.done) r.value *= 2; return r; }; let sum = 0; for (const x of new Set([1, 2])) sum += x; sum + [...new Set([5])][0]", "16" },
        .{ "const i = [1, 2, 3].values(); let closed = 0; i.return = () => { closed++; return {}; }; for (const x of i) break; closed + ',' + i.next().value", "1,2" },
        .{ "Set.prototype[Symbol.iterator] = function* () { yield 'mine'; }; [...new Set([1])].join()", "mine" },
    });
}

test "script that gets hold of the iterator of a loop" {
    const setup =
        \\const P = Object.getPrototypeOf(new Set().values()), M = Object.getPrototypeOf(new Map().values()), I = Object.getPrototypeOf(P);
        \\let saved; const seen = () => String(saved.next().value);
        \\
    ;
    try support.expectAll(&.{
        .{ setup ++ "P.return = () => { throw 42; }; t(() => { for (const x of new Set([1])) break; })", "42" },
        .{ setup ++ "M.return = () => { throw 42; }; [t(() => { for (const x of new Map([[1, 1]])) break; }), t(() => { const [a] = new Map([[1, 1], [2, 2]]); }), t(() => { for (const x of new Map([[1, 1]]).keys()) break; })].join()", "42,42,42" },
        .{ setup ++ "P.return = () => { throw 42; }; [t(() => { const [a] = new Set([1, 2]); }), t(() => { (([a]) => a)(new Set([1, 2])); }), t(() => { (() => { for (const x of new Set([1])) return; })(); }), t(() => { l: for (const y of [1]) for (const x of new Set([1])) continue l; }), t(() => { for (const x of new Set([1])) throw 'first'; }), t(() => { for (const x of new Set([1])); })].join()", "42,42,42,42,first,none" },
        .{ setup ++ "let closed = 0; I.return = () => { closed++; return 5; }; [t(() => { for (const x of new Set([1])) break; }), closed].join()", "TypeError,1" },
        .{ setup ++ "const { next } = P; Object.defineProperty(P, 'next', { get() { saved = this; return next; } }); for (const x of new Set([1, 2])) break; seen()", "2" },
        .{ setup ++ "P.return = function () { saved = this; return {}; }; const [a] = new Set([1, 2]); seen()", "2" },
        .{ setup ++ "Object.defineProperty(I, 'return', { get() { saved = this; } }); for (const x of new Map([[1, 1], [2, 'b']]).values()) break; seen()", "b" },
        .{ setup ++ "Object.setPrototypeOf(I, new Proxy({}, { get(t, k, r) { if (k === 'return') saved = r; } })); for (const x of new Set([1, 2])) break; seen()", "2" },
        // A method that is native code, but not that of the collection.
        .{ setup ++ "const s = new Set([1, 2]); s[Symbol.iterator] = (() => saved = s.values()).bind(); for (const x of s) break; seen()", "2" },
    });
}

test "removals are only remembered while an iterator needs them" {
    var vm = try js.vm.Vm.init(std.testing.allocator, .{ .heap = .{ .stress = false } });
    defer vm.deinit();
    const removals = &(try vm.eval("const s = new Set([1, 2, 3, 4, 5]); for (const x of s) break; [...s]; s.delete(1); s")).set.removals;
    try std.testing.expectEqual(0, removals.iterators);
    try std.testing.expectEqual(0, removals.places.items.len);
    _ = try vm.eval("const i = s.values(); i.next(); s.delete(2);");
    try std.testing.expectEqual(1, removals.places.items.len);
    _ = try vm.eval("[...i]");
    try std.testing.expectEqual(0, removals.places.items.len);
    // Iterators that script drops count until memory is collected.
    _ = try vm.eval("for (let n = 6; n < 100; n++) { s.add(n); s.delete(s.values().next().value); }");
    try std.testing.expectEqual(94, removals.places.items.len);
    vm.collect();
    _ = try vm.eval("s.delete(99)");
    try std.testing.expectEqual(0, removals.places.items.len);
}

test "iterators keep their place over collections" {
    var vm = try js.vm.Vm.init(std.testing.allocator, .{ .heap = .{ .stress = false } });
    defer vm.deinit();
    _ = try vm.eval("const m = new Map([[1], [2], [3], [4], [5], [6]]), a = m.keys(), b = m.keys(); a.next(); a.next(); b.next(); m.delete(1);");
    vm.collect();
    try std.testing.expectEqual(3, (try vm.eval("m.delete(2); a.next().value")).number);
    // A native cursor is behind when this collects.
    _ = try vm.eval("const seen = [];");
    const each = "m.forEach((_, k) => { seen.push(k); if (k === 3) { m.delete(3); m.delete(5); gc(); m.delete(6); m.set(7); } });";
    const gc = try vm.heap.newBuiltin("gc", struct {
        fn call(ptr: *anyopaque, _: ?*anyopaque, _: js.Value, _: []const js.Value) anyerror!js.Value {
            const self: *js.vm.Vm = @ptrCast(@alignCast(ptr));
            // What this function has itself is of no use to it any more.
            self.blind -= 1;
            defer self.blind += 1;
            self.collect();
            return .undefined;
        }
    }.call, null, 0);
    try vm.setGlobal("gc", .{ .native_fn = gc });
    _ = try vm.eval(each);
    const text = (try vm.valueToString(try vm.eval("[seen, a.next().value, b.next().value, a.next().value, a.next().done].join('|')"))).bytes;
    try std.testing.expectEqualStrings("3,4,7|4|4|7|true", text);
}

test "a collection keeps what iterators use" {
    const churn = "const churn = () => { for (let i = 0; i < 3; i++) ({ i }); };";
    var vm = try js.vm.Vm.init(std.testing.allocator, .{ .max_instructions = 5_000_000, .heap = .{ .stress = true } });
    defer vm.deinit();
    _ = try vm.eval(churn);
    for ([_][2][]const u8{
        .{ "{ const i = new Map([[{ v: 'k' }, { v: 'v' }], [{ v: 'l' }, { v: 'w' }]]).entries(); churn(); let r = ''; for (const [k, v] of i) { churn(); r += k.v + v.v; } r }", "kvlw" },
        .{ "{ const h = [{ v: 1 }, { v: 2 }, { v: 3 }].values().filter((x) => { churn(); return x.v > 1; }).map((x) => { churn(); return { v: x.v * 2 }; }); churn(); let r = ''; for (const x of h) { churn(); r += x.v; } r }", "46" },
        .{ "{ const h = [1, 2].values().flatMap((n) => { churn(); return { *[Symbol.iterator]() { churn(); yield 'a' + n; churn(); yield 'b' + n; } }; }); churn(); h.toArray().join('') }", "a1b1a2b2" },
        .{ "{ const h = Iterator.concat((() => [{ v: 'c' }])(), new Set([{ v: 'd' }])); churn(); let r = ''; for (const x of h) { churn(); r += x.v; } r }", "cd" },
        .{ "{ const h = Iterator.zipKeyed({ ['x' + 1]: [{ v: 1 }], ['y' + 1]: (function* () { churn(); yield { v: 2 }; churn(); yield { v: 3 }; })() }, { mode: 'longest', padding: { x1: { v: 'pad' } } }); churn(); let r = ''; for (const o of h) { churn(); r += o.x1.v + ',' + o.y1.v + ';'; } r }", "1,2;pad,3;" },
        .{ "{ const h = Iterator.from({ next() { churn(); return { value: { v: 'n' }, done: false }; } }).take(2); churn(); let r = ''; for (const x of h) { churn(); r += x.v; } r }", "nn" },
        .{ "[{ v: 1 }, { v: 2 }, { v: 3 }].values().reduce((a, b) => { churn(); return { v: a.v + b.v }; }, { v: 10 }).v", "16" },
        // Only the helper has these values while the callback runs.
        .{ "(function* () { yield { v: 'f' + 1 }; })().filter((x) => { x = 0; churn(); return true; }).next().value.v", "f1" },
        .{ "(function* () { yield { v: 'g' + 1 }; })().find((x) => { x = 0; churn(); return true; }).v", "g1" },
        .{ "[{ v: 1 }, { v: 2 }].values().find((x) => { churn(); return x.v === 2; }).v", "2" },
        .{ "{ const s = new Set(['a' + 1, 'b' + 1]); const o = { size: 5, has(x) { churn(); return x === 'a1'; }, *keys() { churn(); yield 'c' + 1; churn(); yield 'a' + 1; } }; [s.union(o), s.intersection(o), s.difference(o), s.symmetricDifference(o)].map((x) => { churn(); return [...x].join(); }).join('|') }", "a1,b1,c1|a1|b1|b1,c1" },
        .{ "{ class M extends Map { set(k, v) { churn(); return super.set(k, v); } } const m = new M([[{ v: 'k' }, { v: 'v' }]]); churn(); let r = ''; m.forEach((v, k) => { churn(); r += k.v + v.v; }); r }", "kv" },
    }) |case| {
        const before = vm.heap.collections;
        const text = support.scriptText(&vm, case[0]) catch |err| {
            std.debug.print("{s}\n", .{case[0]});
            return err;
        };
        std.testing.expectEqualStrings(case[1], text) catch |err| {
            std.debug.print("  for {s}\n", .{case[0]});
            return err;
        };
        try std.testing.expect(vm.heap.collections > before);
    }
}
