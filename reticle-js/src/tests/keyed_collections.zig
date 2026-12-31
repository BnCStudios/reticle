//! Map, Set, WeakMap and WeakSet with so many entries that they have a table.

const std = @import("std");
const js = @import("../root.zig");
const support = @import("support.zig");

const testing = std.testing;

fn expectText(vm: *js.vm.Vm, expected: []const u8, source: []const u8) !void {
    const text = support.scriptText(vm, source) catch |err| {
        std.debug.print("{s}\n", .{source});
        return err;
    };
    testing.expectEqualStrings(expected, text) catch |err| {
        std.debug.print("{s}\n", .{source});
        return err;
    };
}

test "short string keys and SameValueZero across table growth" {
    var vm = try js.vm.Vm.init(testing.allocator, .{});
    defer vm.deinit();
    try expectText(&vm, "66,66,zero,true,true,true,true,63",
        \\const m = new Map(), s = new Set();
        \\for (const k of [-0, NaN]) { m.set(k, 1); s.add(k) }
        \\for (let i=0; i<64; i++) { const k='key'+i; m.set(k,i); s.add(k); }
        \\m.set(0,'zero'); s.add(0); s.add(0/0);
        \\[m.size,s.size,m.get(-0),Object.is(m.keys().next().value,0),s.has(-0),m.has(-NaN),s.has(NaN),m.get('!key63'.slice(1))]
    );
}

test "keys are found by what SameValueZero says" {
    var vm = try js.vm.Vm.init(testing.allocator, .{});
    defer vm.deinit();
    _ = try vm.eval("const m = new Map(Array(50).entries()), o = {}, f = () => {}, y = Symbol('a'), z = Symbol('a'), a = 'long text '.repeat(20);");
    try expectText(&vm, "0,50", "m.set(-0, 'zero'); [Object.is([...m.keys()][0], 0) ? 0 : 1, m.size]");
    try expectText(&vm, "zero,zero", "[m.get(0), m.get(-0)]");
    try expectText(&vm, "n,true,false", "m.set(NaN, 'n'); [m.get(0 / 0), m.delete(-NaN), m.has(NaN)]");
    try expectText(&vm, "1,2,3,4,5,6", "m.set(a + 'x', 1).set('7', 2).set(7n, 3).set(-7n, 4).set(2n ** 200n, 5).set('', 6); [m.get('long text '.repeat(20) + 'x'), m.get(String(3 + 4)), m.get(BigInt('7')), m.get(0n - 7n), m.get(1n << 200n), m.get(a.slice(0, 0))]");
    try expectText(&vm, "false,false,false", "[m.has(2n ** 200n + 1n), m.has(a + 'y'), m.has('8')]");
    try expectText(&vm, "o,f,y,z,,false,false", "m.set(o, 'o').set(f, 'f').set(y, 'y').set(z, 'z').set(null, 'null'); [m.get(o), m.get(f), m.get(y), m.get(z), m.get(undefined), m.has({}), m.has(Symbol('a'))]");
    try expectText(&vm, "null,u,t,false", "m.set(undefined, 'u').set(true, 't'); [m.get(null), m.get(undefined), m.get(true), m.has(false)]");
}

test "entries stay in the order in which they came" {
    var vm = try js.vm.Vm.init(testing.allocator, .{ .max_instructions = 5_000_000 });
    defer vm.deinit();
    // An entry that is changed stays, one that comes back is the last.
    try expectText(&vm, "0,2,3,4,5,6,7,8,9,10,11,1", "{ const s = new Set(Array(12).keys()); s.delete(1); s.add(5); s.add(1); [...s] }");
    // Of a hundred only every tenth is left, and an iterator in the middle goes on.
    try expectText(&vm, "50|60,70,80,90,x|0,10,20,30,40,50,60,70,80,90,x|11", "{ const m = new Map(Array(100).entries()), i = m.keys(); for (let n = 0; n < 50; n++) i.next(); const at = i.next().value; for (let n = 0; n < 100; n++) if (n % 10) m.delete(n); m.set('x'); [at, [...i], [...m.keys()], m.size].join('|') }");
    // What the loop adds and removes before it gets there.
    try expectText(&vm, "0,20,40,60,80,100", "{ const s = new Set(Array(100).keys()), seen = []; for (const x of s) { seen.push(x); for (let i = 1; i < 20; i++) s.delete(x + i); if (x === 80) s.add(100); } seen }");
    try expectText(&vm, "0,1,2,a,b", "{ const s = new Set(Array(30).keys()), seen = []; s.forEach((x) => { seen.push(x); if (x === 2) { s.clear(); s.add('a'); s.add('b'); } }); seen }");
    // Empty, and filled again.
    try expectText(&vm, "0,0,40,39", "{ const s = new Set(Array(40).keys()); for (const x of s) s.delete(x); const r = [s.size, [...s].length]; for (let i = 0; i < 40; i++) s.add(i); [...r, s.size, [...s][39]] }");
}

test "a queue does not grow and does not slow down" {
    var vm = try js.vm.Vm.init(testing.allocator, .{ .max_instructions = 2_000_000 });
    defer vm.deinit();
    try expectText(&vm, "1000,20000", "{ const s = new Set(Array(1000).keys()); for (let i = 1000; i < 21000; i++) { s.delete(s.values().next().value); s.add(i); } [s.size, s.values().next().value] }");
}

test "copies and set methods work on the table of another collection" {
    var vm = try js.vm.Vm.init(testing.allocator, .{ .max_instructions = 5_000_000 });
    defer vm.deinit();
    _ = try vm.eval("const s = new Set(Array(60).keys()); for (let i = 0; i < 20; i++) s.delete(i); const t = new Set(Array(30).keys());");
    try expectText(&vm, "60,10,30,50|0", "[[s.union(t).size, s.intersection(t).size, s.difference(t).size, s.symmetricDifference(t).size], [...s.symmetricDifference(t)].filter((x) => s.has(x) === t.has(x)).length].join('|')");
    try expectText(&vm, "20,40,true,false,41,false", "{ const c = structuredClone(s); c.add('new'); [[...c][0], s.size, c.has(59), c.has(19), c.size, s.has('new')] }");
}

test "weak collections find their keys over collections" {
    var vm = try js.vm.Vm.init(testing.allocator, .{ .max_instructions = 5_000_000, .heap = .{ .stress = false } });
    defer vm.deinit();
    _ = try vm.eval("const kept = [], wm = new WeakMap(), ws = new WeakSet(); for (let i = 0; i < 300; i++) { const k = { i }; if (i % 3 === 0) kept.push(k); wm.set(k, i); ws.add(k); }");
    vm.collect();
    try testing.expectEqual(100, (try vm.getGlobal("wm")).?.weak_map.entries.count());
    try testing.expectEqual(100, (try vm.getGlobal("ws")).?.weak_set.items.count());
    // Nothing is left of the dead ones.
    try testing.expectEqual(100, (try vm.getGlobal("wm")).?.weak_map.entries.items.items.len);
    try testing.expectEqual(100, (try vm.getGlobal("ws")).?.weak_set.items.items.items.len);
    const check = "kept.every((k) => wm.get(k) === k.i && ws.has(k)) && !wm.has({}) && wm.get(1) === undefined";
    try expectText(&vm, "true", check);
    _ = try vm.eval("for (let i = 0; i < 50; i++) { wm.delete(kept[0]); ws.delete(kept.shift()); } for (let i = 0; i < 300; i++) { const k = { i }; if (i % 3 === 0) kept.push(k); wm.set(k, i); ws.add(k); }");
    vm.collect();
    try testing.expectEqual(150, (try vm.getGlobal("wm")).?.weak_map.entries.count());
    try expectText(&vm, "true", check);
}

test "a collection of memory at every safe point disturbs no table" {
    var vm = try js.vm.Vm.init(testing.allocator, .{ .max_instructions = 5_000_000, .heap = .{ .stress = true } });
    defer vm.deinit();
    try expectText(&vm, "20,20,true", "const kept = [], wm = new WeakMap(), ws = new WeakSet(); for (let i = 0; i < 40; i++) { const k = {}; wm.set(k, { i }); ws.add(k); if (i % 2) kept.push(k); } [kept.filter((k, n) => wm.get(k).i === n * 2 + 1).length, kept.filter((k) => ws.has(k)).length, wm.delete(kept[3]) && !wm.has(kept[3]) && wm.has(kept[4])]");
    // The keys and values are alive only in the collection, and an iterator is halfway.
    try expectText(&vm, "15,o29,20", "const m = new Map(Array.from(Array(30), (_, i) => [{ i }, { t: 'o' + i }])), it = m.entries(); for (let i = 0; i < 10; i++) it.next(); { let n = 0; for (const k of m.keys()) if (n++ < 20 && n % 2) m.delete(k); } { const rest = [...it]; [rest.length, rest.at(-1)[1].t, m.size] }");
    try testing.expectEqual(19, (try vm.getGlobal("wm")).?.weak_map.entries.count());
}

test "a quick call and any other leave the same entries" {
    var vm = try js.vm.Vm.init(testing.allocator, .{ .max_instructions = 50_000_000 });
    defer vm.deinit();
    // `Reflect.apply` never takes the quick way.
    try expectText(&vm, "",
        \\const keys = [0, -0, NaN, 1, -1, 1.5, Infinity, '', '0', 'NaN', null, undefined, true, false, {}, [], () => {}, Symbol('a'), Symbol('a'), 1n, 2n ** 70n];
        \\for (let i = 1; i < 70; i++) keys.push('x'.repeat(i), 'x'.repeat(i - 1) + 'y', 'y' + 'x'.repeat(i - 1), '\u00e9'.repeat(i));
        \\const same = (a, b) => a.length === b.length && a.every((x, i) => Object.is(x, b[i]));
        \\let x = 7, wrong = '';
        \\for (const few of [5, 12, keys.length]) {
        \\  const m = new Map(), n = new Map(), s = new Set(), t = new Set();
        \\  for (let i = 0; i < 3000; i++) {
        \\    x = (Math.imul(x, 1103515245) + 12345) & 0x7fffffff;
        \\    // Another string of the same text for some.
        \\    let k = keys[(x >> 8) % few]; if (typeof k === 'string' && x & 128) k = (k + '!').slice(0, -1);
        \\    const what = (x >> 4) % 8;
        \\    if (what < 4) {
        \\      if (m.set(k, i) !== m || s.add(k) !== s) wrong += 'this ';
        \\      Reflect.apply(n.set, n, [k, i]); Reflect.apply(t.add, t, [k]);
        \\    } else if (what === 4) {
        \\      if (m.delete(k) !== n.delete(k) || s.delete(k) !== t.delete(k)) wrong += 'delete ';
        \\    }
        \\    if (m.get(k) !== Reflect.apply(n.get, n, [k])) wrong += 'get ';
        \\    if (m.has(k) !== Reflect.apply(n.has, n, [k]) || s.has(k) !== Reflect.apply(t.has, t, [k])) wrong += 'has ';
        \\  }
        \\  if (!same([...m.keys()], [...n.keys()]) || !same([...m.values()], [...n.values()]) || !same([...s], [...t])) wrong += 'order ';
        \\  if ([...m.keys(), ...s].some((k) => Object.is(k, -0))) wrong += 'zero ';
        \\}
        \\wrong
    );
}

test "quick calls keep what they are given, the order and the first key" {
    var vm = try js.vm.Vm.init(testing.allocator, .{ .max_instructions = 5_000_000 });
    defer vm.deinit();
    // Below and above the size from which on there is a table.
    for ([_][]const u8{ "4", "40" }) |count| {
        const source = try std.fmt.allocPrint(testing.allocator,
            \\{{ const m = new Map(), s = new Set(), n = {s};
            \\for (let i = 0; i < n; i++) {{ m.set('k' + i, i); s.add('k' + i); }}
            \\for (const z of [-0, 0, NaN, -NaN]) {{ m.set(z, 'z' + m.size); s.add(z); }}
            \\for (const k of ['k1', 'k2']) {{ m.delete(k); s.delete(k); }}
            \\m.set('k0', 'same place').set('k1', 'last'); s.add('k0').add('k1');
            \\const all = [...m.keys()], end = [...s];
            \\[m.size === n + 1, all[0], all.at(-1), end.at(-1), Object.is(all.at(-3), 0), Object.is(end.at(-3), 0), Object.is(all.at(-2), NaN), m.get(-0) === 'z' + (n + 1), m.get(NaN) === 'z' + (n + 2), m.has('k2'), s.has('k2'), m.get('k2'), m.get(), m.has(), s.has(undefined)].join() }}
        , .{count});
        defer testing.allocator.free(source);
        try expectText(&vm, "true,k0,k1,k1,true,true,true,true,true,false,false,,,false,false", source);
    }
    try expectText(&vm, "TypeError,TypeError,TypeError,TypeError,TypeError", "{ const m = new Map(), s = new Set(), r = []; for (const f of [() => m.get.call(s, 1), () => m.set.call({}, 1, 2), () => m.has.call(s, 1), () => s.add.call(m, 1), () => s.has.call(m, 1)]) { try { f(); r.push('none'); } catch (e) { r.push(e.name); } } r }");
}

test "quick calls keep to the budget and to the most entries" {
    const max = 200_000;
    for ([_][]const u8{
        "{ const m = new Map([[1, 2]]); for (;;) m.get(1); }",
        "{ const m = new Map(Array(100).entries()); for (;;) { m.set(7, 1); m.has('none'); } }",
        "{ const s = new Set(); for (let i = 0;; i++) { s.add(i); if (i % 500 === 0) s.clear(); } }",
    }) |source| {
        var vm = try js.vm.Vm.init(testing.allocator, .{ .max_instructions = max, .min_instructions = 1 });
        defer vm.deinit();
        try testing.expectError(error.InstructionLimitExceeded, vm.eval(source));
        try testing.expect(vm.instruction_count <= max + max / 100);
    }
    var vm = try js.vm.Vm.init(testing.allocator, .{ .max_collection_entries = 100 });
    defer vm.deinit();
    try expectText(&vm, "RangeError,100,RangeError,100", "{ const m = new Map(), s = new Set(), r = []; for (const [c, add] of [[m, (i) => m.set(i, i)], [s, (i) => s.add(i)]]) { try { for (let i = 0; i < 200; i++) add(i); } catch (e) { r.push(e.name, c.size); } } r }");
}

test "quick entries live through a collection at every safe point" {
    var vm = try js.vm.Vm.init(testing.allocator, .{ .max_instructions = 50_000_000, .heap = .{ .stress = true } });
    defer vm.deinit();
    try expectText(&vm, "60,1770,true,60", "{ const m = new Map(), s = new Set(); for (let i = 0; i < 60; i++) { m.set('k' + i, { v: [i] }); s.add({ i }); } let n = 0; for (let i = 0; i < 60; i++) n += m.get('k' + i).v[0]; [m.size, n, [...s].every((o, i) => o.i === i), JSON.parse(JSON.stringify([...m.values()])).filter((o, i) => o.v[0] === i).length] }");
}
