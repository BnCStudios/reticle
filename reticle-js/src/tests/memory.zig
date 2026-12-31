//! What a collection frees and what it keeps.

const std = @import("std");
const internal = @import("../value/internal.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const testing = std.testing;
const gpa = testing.allocator;
const Value = value.Value;
const Vm = vm_mod.Vm;

fn expectText(vm: *Vm, source: []const u8, expected: []const u8) !void {
    const res = vm.eval(source) catch |err| {
        if (vm.thrown) |thrown| {
            const text = try thrown.formatAlloc(gpa);
            defer gpa.free(text);
            std.debug.print("{s}\n  threw {s}\n", .{ source, text });
        }
        return err;
    };
    const record = vm.hold(&res);
    vm.holds = &record;
    defer vm.holds = record.outer;
    try vm.drainMicrotasks();
    const text = try res.formatAlloc(gpa);
    defer gpa.free(text);
    testing.expectEqualStrings(expected, text) catch |err| {
        std.debug.print("  for {s}\n", .{source});
        return err;
    };
}

/// Run scripts one after the other, collecting wherever that is possible.
fn expectUnderStress(cases: []const [2][]const u8) !void {
    var vm = try Vm.init(gpa, .{ .max_instructions = 5_000_000, .heap = .{ .stress = true } });
    defer vm.deinit();
    vm.realm.code_policy = .always;
    for (cases) |case| {
        const before = vm.heap.collections;
        try expectText(&vm, case[0], case[1]);
        try testing.expect(vm.heap.collections > before);
    }
}

test "garbage does not count towards the limits" {
    const limits = vm_mod.Limits{ .max_instructions = 5_000_000, .heap = .{
        .max_heap_objects = 4000,
        .max_heap_bytes = 4 * 1024 * 1024,
        .max_string_bytes = 128 * 1024,
        .max_array_buffer_bytes = 64 * 1024,
        .max_single_array_buffer_bytes = 32 * 1024,
        .stress = false,
    } };
    for ([_][]const u8{
        "for (let i = 0; i < 20000; i++) ({ i });",
        "for (let i = 0; i < 20000; i++) [i, [i]];",
        "for (let i = 0; i < 20000; i++) (() => i)();",
        "for (let i = 0; i < 20000; i++) 'text ' + i;",
        "for (let i = 0; i < 3000; i++) 'x'.repeat(1000 + i % 7);",
        "for (let i = 0; i < 300; i++) new Array(2000).fill(i);",
        "for (let i = 0; i < 300; i++) new Uint8Array(20000 + i);",
        "for (let i = 0; i < 3000; i++) 2n ** 900n + BigInt(i);",
        "for (let i = 0; i < 3000; i++) { const a = {}, b = { a }; a.b = b; }",
        "for (let i = 0; i < 3000; i++) new Map([[{}, { i }]]).set(i, [i]);",
        "for (let i = 0; i < 3000; i++) new RegExp('a' + i, 'g').test('a');",
        "function f(n) { return n && { n: f(n - 1) }; } for (let i = 0; i < 1000; i++) f(20);",
        "function* g() { let i = 0; while (true) yield { i: i++ }; } let n = 0; for (const x of g()) if (n++ > 9000) break;",
        "Array.from({ length: 200 }).forEach(() => { for (let i = 0; i < 100; i++) ({ i }); });",
        "'abc'.replace(/./g, () => { for (let i = 0; i < 5000; i++) ({ i }); return 1; });",
        "'abc'.replaceAll('b', () => { for (let i = 0; i < 9000; i++) ({ i }); return 1; });",
        "[3, 1, 2].sort((a, b) => { for (let i = 0; i < 5000; i++) ({ i }); return a - b; });",
        "new Promise(() => { for (let i = 0; i < 9000; i++) ({ i }); });",
        "(async () => { for (let i = 0; i < 40; i++) { await i; for (let j = 0; j < 300; j++) ({ j }); } })();",
    }) |source| {
        var vm = try Vm.init(gpa, limits);
        defer vm.deinit();
        errdefer std.debug.print("{s}\n", .{source});
        _ = try vm.eval(source);
        try vm.drainMicrotasks();
        try testing.expect(vm.heap.collections > 0);
    }
}

test "what is alive counts towards the limits" {
    const limits = vm_mod.Limits{ .max_instructions = 5_000_000, .heap = .{
        .max_heap_objects = 4000,
        .max_heap_bytes = 4 * 1024 * 1024,
        .max_string_bytes = 128 * 1024,
        .max_array_buffer_bytes = 64 * 1024,
        .max_single_array_buffer_bytes = 32 * 1024,
        .stress = false,
    } };
    for ([_]struct { []const u8, anyerror }{
        .{ "while (true) all.push({});", error.HeapLimitExceeded },
        .{ "while (true) all.push(new Array(2000).fill(1));", error.HeapLimitExceeded },
        .{ "var i = 0; while (true) all.push('x'.repeat(1000) + i++);", error.StringLimitExceeded },
        .{ "while (true) all.push(new Uint8Array(20000));", error.ArrayBufferLimitExceeded },
    }) |case| {
        var vm = try Vm.init(gpa, limits);
        defer vm.deinit();
        errdefer std.debug.print("{s}\n", .{case[0]});
        _ = try vm.eval("var all = []");
        try testing.expectError(case[1], vm.eval(case[0]));
        // Once they are let go, there is room again.
        try testing.expectError(case[1], vm.eval(case[0]));
        try vm.setGlobal("all", .undefined);
        try expectText(&vm, "for (let i = 0; i < 9000; i++) ({ i }); 'room' + 1", "room1");
    }
}

test "a collection keeps what running code uses" {
    try expectUnderStress(&.{
        .{ "let o = { a: { b: [1, 2, { c: 'deep' }] } }; for (let i = 0; i < 9; i++) ({ i }); o.a.b[2].c", "deep" },
        .{ "function f(n) { const own = { n }; const inner = n > 0 ? f(n - 1) : ''; return own.n + inner; } f(9)", "9876543210" },
        .{ "function f(a, b) { for (let i = 0; i < 3; i++) ({}); return a.x + b.x; } f({ x: 1 }, { x: 2 }) + f({ x: 3 }, { x: 4 })", "10" },
        .{ "[{ v: 'a' }, { v: 'b' }].concat([(() => ({ v: 'c' }))()]).map(x => x.v).join('')", "abc" },
        .{ "function make() { let n = { v: 0 }; return () => { n = { v: n.v + 1 }; return n.v; }; } const c = make(); c(); c(); c()", "3" },
        .{ "let r = ''; for (const [k, v] of new Map([['a', { v: 1 }], ['b', { v: 2 }]])) { for (let i = 0; i < 3; i++) ({}); r += k + v.v; } r", "a1b2" },
        .{ "let r2 = ''; for (const k in { x: 1, y: 2 }) { (() => ({}))(); r2 += k; } r2", "xy" },
        .{ "let t = ''; try { (() => { throw { m: 'thrown' }; })(); } catch (e) { (() => ({}))(); t = e.m; } finally { (() => ({}))(); } t", "thrown" },
        .{ "class A { #p = { v: 'p' }; static s = { v: 's' }; get p() { return this.#p.v; } } class B extends A { q = { v: 'q' }; constructor() { super(); (() => ({}))(); } } const b = new B(); b.p + A.s.v + b.q.v", "psq" },
        .{ "`${(() => 'a' + 1)()}-${(() => 'b' + 2)()}-${(() => 'c' + 3)()}`", "a1-b2-c3" },
        .{ "const tag = s => s; const same = () => tag`x${1}y`; const first = same(); for (let i = 0; i < 9; i++) ({ i }); first === same() && first.raw.join()", "x,y" },
        .{ "const [d1, { d2, ...rest }, ...more] = [(() => 'd' + 1)(), { d2: (() => 'd' + 2)(), z: 'z' + 0 }, 'e' + 1, 'e' + 2]; d1 + d2 + rest.z + more.join('')", "d1d2z0e1e2" },
        .{ "Symbol.for('kept' + 1); for (let i = 0; i < 9; i++) ({}); Symbol.for('kept1') === Symbol.for('kept1') && Symbol.keyFor(Symbol.for('kept1'))", "kept1" },
        .{ "const big = 2n ** 100n; for (let i = 0; i < 9; i++) ({}); (big + 1n).toString()", "1267650600228229401496703205377" },
        .{ "const o3 = { get g() { for (let i = 0; i < 3; i++) ({}); return { v: 'g' }; }, toString() { return 'S' + (() => 1)(); } }; o3.g.v + o3", "gS1" },
        .{ "const pr = new Proxy(function () {}, { apply: (t, self, args) => ({ n: args.length }), construct: () => ({ made: 'yes' }), get: (t, k) => 'p' + String(k) }); pr(1, 2).n + new pr().made + pr.x", "2yespx" },
        .{ "const plain = new Proxy((a, b) => { for (let i = 0; i < 3; i++) ({}); return a.v + b.v; }, {}); plain({ v: 'l' }, { v: 'r' })", "lr" },
        .{ "const wide = '\u{1F600}b' + 1; let units = ''; for (let i = 0; i < 4; i++) { units += wide.charCodeAt(i).toString(16); for (let j = 0; j < 3; j++) ({ j }); } units + 'x\u{1F600}y\u{1F600}'.replaceAll('\u{1F600}', (m, at) => { for (let j = 0; j < 3; j++) ({ j }); return at; })", "d83dde006231x1y4" },
        // Each key is found only through the entry after its own.
        .{ "const wm = new WeakMap(), start = {}; (() => { const mid = {}, end = {}; wm.set(end, { v: 'deep' + 1 }); wm.set(mid, end); wm.set(start, mid); })(); for (let i = 0; i < 9; i++) ({ i }); wm.get(wm.get(wm.get(start))).v", "deep1" },
        .{ "const ws = new WeakSet(), wk = { alive: 1 }; ws.add(wk); for (let i = 0; i < 9; i++) ws.add({}); ws.has(wk)", "true" },
    });
}

test "a collection keeps the new.target and the instance of a native constructor" {
    const churn = "function churn() { for (let i = 0; i < 5; i++) ({ i }); } ";
    try expectUnderStress(&.{
        // Only `new` holds the target; its prototype is made anew on each read. The Map asks it for `set`.
        .{ churn ++ "const fresh = () => new Proxy(function () {}, { get(t, k) { churn(); return k === 'prototype' ? { tag: 'p' + 1, set: Map.prototype.set } : t[k]; } });" ++
            "const text = { toString() { churn(); return 'm' + 1; } };" ++
            "const e = Reflect.construct(Error, [text], fresh()); churn(); e.tag + e.message", "p1m1" },
        .{ "const ae = Reflect.construct(AggregateError, [{ *[Symbol.iterator]() { churn(); yield { v: 'x' + 1 }; churn(); } }, text], fresh()); churn(); ae.tag + ae.errors[0].v + ae.message", "p1x1m1" },
        .{ "const list = Reflect.construct(Array, [2], fresh()); churn(); list.tag + list.length", "p12" },
        // These read the prototype after they return.
        .{ "const pr = Reflect.construct(Promise, [() => churn()], fresh()); churn(); pr.tag", "p1" },
        .{ "const m = Reflect.construct(Map, [(function* () { churn(); yield [{}, { v: 'v' + 1 }]; churn(); })()], fresh()); churn(); const tag = m.tag; Object.setPrototypeOf(m, Map.prototype); tag + [...m][0][1].v", "p1v1" },
        .{ "class Mine extends Promise { constructor(f) { super(f); churn(); this.own = { v: 'o' + 1 }; } } const mine = new Mine(() => { churn(); new Error(text); }); churn(); mine.own.v + (mine instanceof Mine)", "o1true" },
    });
}

test "a collection keeps what generators and promises use" {
    try expectUnderStress(&.{
        .{ "function* g(a) { const own = { v: 'o' }; for (let i = 0; i < 3; i++) { const got = yield { v: a.v + own.v + i }; own.v += got || ''; } return { v: 'end' }; } const it = g({ v: 'a' }); let s = it.next().value.v; s += it.next('x').value.v; s += it.next('y').value.v; s + it.next().value.v", "ao0aox1aoxy2end" },
        .{ "function* inner() { const x = yield { v: 1 }; return { v: x.v + 1 }; } function* outer() { const r = yield* inner(); (() => ({}))(); yield { v: 'r' + r.v }; } const it2 = outer(); it2.next(); it2.next({ v: 5 }).value.v", "r6" },
        .{ "function* fin() { try { yield { v: 1 }; } finally { (() => ({}))(); log.push('closed' + 1); } } var log = []; for (const x of fin()) { (() => ({}))(); break; } log.join()", "closed1" },
        .{ "[...(function* () { for (let i = 0; i < 4; i++) yield { i }; })()].map(x => x.i).join('')", "0123" },
        .{ "var out = ''; (async (a) => { const own = { v: 'w' }; const got = await Promise.resolve({ v: 'g' }); for (let i = 0; i < 3; i++) ({}); try { await Promise.reject({ v: 'rej' }); } catch (e) { (() => ({}))(); out = a.v + own.v + got.v + e.v; } })({ v: 'a' }); 0", "0" },
        .{ "out", "awgrej" },
        .{ "out = ''; (async () => { async function* ag() { const own = { v: 'k' }; for (let i = 0; i < 3; i++) { await null; yield { v: own.v + i }; } } for await (const x of ag()) { (() => ({}))(); out += x.v; } })(); 0", "0" },
        .{ "out", "k0k1k2" },
        .{ "out = ''; Promise.all([1, Promise.resolve({ v: 2 }), new Promise(r => { for (let i = 0; i < 3; i++) ({}); r({ v: 3 }); })]).then(r => { for (let i = 0; i < 3; i++) ({}); return { v: r[0] + r[1].v + r[2].v }; }).finally(() => ({})).then(r => { out = 'sum' + r.v; }); 0", "0" },
        .{ "out", "sum6" },
        .{ "out = ''; Promise.any([Promise.reject({ v: 1 }), Promise.reject({ v: 2 })]).catch(e => { (() => ({}))(); out = e.errors.map(x => x.v).join('+'); }); Promise.allSettled([Promise.resolve({ v: 7 })]).then(r => { out += ':' + r[0].value.v; }); 0", "0" },
        .{ "out", "1+2:7" },
    });
}

test "a collection keeps what native functions use" {
    try expectUnderStress(&.{
        .{ "const mk = v => { for (let i = 0; i < 2; i++) ({}); return { v }; }; [1, 2, 3].map(mk).filter(x => mk(x.v).v !== 2).map(x => x.v).join()", "1,3" },
        .{ "Array.from([1, 2, 3], mk).map(x => x.v).join() + Array.from({ length: 2, 0: 'a', 1: 'b' }, mk).map(x => x.v).join()", "1,2,3a,b" },
        .{ "[1, 2].flatMap(x => [mk(x), mk(x * 10)]).map(x => x.v).join()", "1,10,2,20" },
        .{ "[1, 2, 3, 4].reduce((a, x) => mk(a.v + x), mk(0)).v + [1, 2].reduceRight((a, x) => mk(a.v + '' + x), mk('')).v", "1021" },
        .{ "['x' + 1, 'x' + 2, 'x' + 3].find((x, i) => { mk(0); return i === 1; }) + ['y' + 1, 'y' + 2].findLast(() => mk(0))", "x2y2" },
        .{ "[5, 3, 8, 1, 9, 2, 7].map(mk).sort((a, b) => { mk(0); return a.v - b.v; }).map(x => x.v).join('')", "1235789" },
        .{ "[5, 3, 8, 1, 9, 2, 7].map(mk).toSorted((a, b) => mk(b.v - a.v).v).map(x => x.v).join('')", "9875321" },
        .{ "Array.prototype.map.call('ab' + 'c', c => mk(c).v + '!').join('')", "a!b!c!" },
        .{ "Array.prototype.sort.call({ length: 3, 0: mk(3), 1: mk(1), 2: mk(2) }, (a, b) => mk(a.v - b.v).v)[0].v", "1" },
        .{ "({ toString() { return 'a' + '-b-' + 'c'; } }).toString().replace(/\\w/g, m => mk(m + m).v)", "aa-bb-cc" },
        .{ "String.prototype.replace.call({ toString: () => 'a1' + 'b2' }, /[a-z](\\d)/g, (m, d) => { mk(0); return d + m; }) + String.prototype.replaceAll.call({ toString: () => 'x.' + 'y.' }, { toString: () => '.' + '' }, () => mk('!').v)", "1a12b2x!y!" },
        .{ "let seen = ''; new Map([[mk(1), mk(2)], [mk(3), mk(4)]]).forEach((v, k) => { mk(0); seen += k.v + '' + v.v; }); new Set([mk(5), mk(6)]).forEach(v => { mk(0); seen += v.v; }); seen", "123456" },
        .{ "let q = ''; new URLSearchParams('a=1&b=2').forEach((v, k) => { mk(0); q += k + v; }); q", "a1b2" },
        .{ "function whole(...a) { mk(0); return this.t + a.map(x => x.v).join(''); } whole.call({ t: 'c' }, mk(1), mk(2)) + whole.apply({ t: 'a' }, [mk(3), mk(4)]) + whole.bind({ t: 'b' }, mk(5))(mk(6)) + Reflect.apply(whole, { t: 'r' }, [mk(7)])", "c12a34b56r7" },
        .{ "class P { constructor(a) { mk(0); this.a = a; } } Reflect.construct(P, [mk('rc')]).a.v + new (P.bind(null, mk('bc')))().a.v", "rcbc" },
        .{ "Uint8Array.from([1, 2, 3], x => mk(x * 2).v).map(x => mk(x + 1).v).filter(x => mk(x > 3).v).join() + new Float64Array([3, 1, 2]).sort((a, b) => mk(a - b).v).join() + new Uint8Array([1, 2]).toSorted((a, b) => mk(b - a).v).join() + new Uint8Array([4, 5]).reduce((a, x) => mk(a.v + x), mk(0)).v", "5,71,2,32,19" },
        .{ "JSON.stringify({ a: { toJSON: () => mk('j').v }, b: mk(1) }, (k, v) => { mk(0); return v; }) + JSON.parse('{\"x\":{\"y\":[1,2]}}', (k, v) => { mk(0); return v; }).x.y.length", "{\"a\":\"j\",\"b\":{\"v\":1}}2" },
        .{ "const rv = Proxy.revocable({ x: 'rv' }, {}); for (let i = 0; i < 3; i++) mk(0); const before = rv.proxy.x; rv.revoke(); let gone; try { rv.proxy.x; } catch (e) { gone = e.name; } before + gone", "rvTypeError" },
        .{ "const ms = [...'a1b2'.matchAll(/[a-z](\\d)/g)]; mk(0); ms.map(m => m[1]).join('') + 'q,w'.split(',').map(x => mk(x).v).join('')", "12qw" },
        .{ "const dates = [[0, 'd' + 1], new Error('m' + 1), new URL('http://h/p?q=1'), /r(e)/g]; mk(0); mk(1); dates[0][1] + dates[1].message + dates[2].searchParams.get('q') + dates[3].source", "d1m11r(e)" },
    });
}

test "cycles go, and so do functions with their code" {
    var vm = try Vm.init(gpa, .{ .heap = .{ .stress = false } });
    defer vm.deinit();
    const source = "(() => { const a = { f() { return a; } }; a.self = a; a.g = function () { return a.f; }; return 1; })()";
    // What is made once and kept, such as strings of one character.
    _ = try vm.eval(source);
    vm.collect();
    const objects = vm.heap.object_count;
    const memory = vm.heap.cells.used_bytes;
    const chunks = vm.chunks.items.len;
    try testing.expectEqual(0, chunks);
    for (0..50) |_| {
        _ = try vm.eval(source);
    }
    try testing.expect(vm.chunks.items.len >= 200);
    vm.last_result = .undefined;
    vm.collect();
    try testing.expectEqual(objects, vm.heap.object_count);
    try testing.expectEqual(memory, vm.heap.cells.used_bytes);
    try testing.expectEqual(0, vm.chunks.items.len);
    try testing.expectEqual(0, vm.units.list.items.len);

    // Code stays as long as one function of it does, wherever that is.
    _ = try vm.eval("var kept = (() => { const t = 'text'; return [{ deep: () => t + `!` }]; })()");
    for (0..5) |i| {
        _ = try vm.eval("for (let i = 0; i < 3; i++) (() => i)()");
        vm.collect();
        try testing.expect(vm.units.list.items.len <= 2);
        errdefer std.debug.print("round {d}\n", .{i});
        try expectText(&vm, "kept[0].deep()", "text!");
    }
    try expectText(&vm, "kept[0].deep.toString()", "() => t + `!`");
}

test "a long chain of objects takes no native stack" {
    var vm = try Vm.init(gpa, .{ .max_instructions = 50_000_000, .heap = .{ .stress = false } });
    defer vm.deinit();
    _ = try vm.eval("var chain = null; for (let i = 0; i < 100000; i++) chain = { next: chain }; var nest = []; for (let i = 0; i < 100000; i++) nest = [nest]; var fs = () => 0; for (let i = 0; i < 20000; i++) { const prev = fs; fs = () => prev; }");
    vm.collect();
    try expectText(&vm, "let n = 0; for (let c = chain; c; c = c.next) n++; n", "100000");
    const before = vm.heap.object_count;
    _ = try vm.eval("chain = nest = fs = null");
    vm.collect();
    try testing.expect(vm.heap.object_count + 200_000 < before);
}

test "a long chain through weak maps takes no native stack" {
    for ([_][]const u8{ "", "maps.reverse();" }) |order| {
        var vm = try Vm.init(gpa, .{ .max_instructions = 100_000_000, .max_collection_entries = 100_000, .heap = .{ .stress = false } });
        defer vm.deinit();
        // Each map leads from its key to the key of the map before.
        _ = try vm.eval("var maps = [], first = { end: 'end' + 1 }; for (let i = 0; i < 100000; i++) { const key = {}, m = new WeakMap(); m.set(key, first); maps.push(m); first = key; }");
        _ = try vm.eval(order);
        const small = try std.Thread.spawn(.{ .stack_size = 512 * 1024 }, Vm.collect, .{&vm});
        small.join();
        _ = try vm.eval("if (!maps[0].has(first)) maps.reverse();");
        try expectText(&vm, "let k = first; for (const m of maps) k = m.get(k); k.end", "end1");
    }
}

test "weak collections let go of keys that nothing else holds" {
    var vm = try Vm.init(gpa, .{ .max_instructions = 100_000_000, .heap = .{ .stress = false } });
    defer vm.deinit();
    _ = try vm.eval(
        \\var held = {}, wm = new WeakMap(), ws = new WeakSet();
        \\wm.set(held, { v: 'value' }); ws.add(held);
        \\for (let i = 0; i < 100; i++) { wm.set({}, { i }); ws.add([]); }
        \\// Each key is the value of the one before.
        \\var links = new WeakMap(), first = {};
        \\for (let i = 0, k = first; i < 100; i++) { const n = { i }; links.set(k, n); k = n; }
        \\// Only its own value leads to this key.
        \\{ const lonely = {}; wm.set(lonely, { lonely }); }
    );
    const wm = (try vm.getGlobal("wm")).?.weak_map;
    const ws = (try vm.getGlobal("ws")).?.weak_set;
    const links = (try vm.getGlobal("links")).?.weak_map;
    try testing.expectEqual(102, wm.entries.count());
    vm.collect();
    try testing.expectEqual(1, wm.entries.count());
    try testing.expectEqual(1, ws.items.count());
    try testing.expectEqual(100, links.entries.count());
    try expectText(&vm, "let n = 0; for (let k = first; links.has(k); k = links.get(k)) n++; wm.get(held).v + ws.has(held) + n", "valuetrue100");
    _ = try vm.eval("first = null");
    vm.collect();
    try testing.expectEqual(0, links.entries.count());

    // A map that is only full of such keys has room for new ones.
    _ = try vm.eval("for (let i = 0; i < 40000; i++) wm.set({}, i); 0");
}

test "a collection keeps what code from strings uses" {
    try expectUnderStress(&.{
        .{ "const mk = v => { for (let i = 0; i < 3; i++) ({ i }); return { v }; }; function f(a) { const own = mk('o' + 1); return eval('let c = mk(\"c\" + 2); mk(0); a.v + own.v + c.v'); } f(mk('a'))", "ao1c2" },
        .{ "function g() { eval('var kept = mk(\"k\" + 1); function inner() { mk(0); return kept; }'); mk(0); return inner().v + kept.v; } g()", "k1k1" },
        .{ "(0, eval)('var glob = mk(\"g\" + 1); function made() { return mk(glob.v); }'); mk(0); made().v + glob.v", "g1g1" },
        // The value of the outer code waits while the inner one runs.
        .{ "eval('mk(\"outer\" + 1); var inner = eval(\"mk(1); 5\");').v + inner", "outer15" },
        .{ "eval('mk(\"outer\" + 1); if (eval(\"mk(1); 5\") === 5) { mk(2); mk(\"last\" + 2); }').v", "last2" },
        .{ "eval('({ v: \"early\" + 1 }); for (let i = 0; i < 3; i++) { eval(\"mk(\" + i + \"); undefined\"); }') === undefined", "true" },
        .{ "const made1 = Function('a', { toString() { mk(0); return 'mk(0); return a.v + \"f\" + 1;'; } }); mk(0); for (let i = 0; i < 4; i++) eval('mk(' + i + ')'); made1(mk('x')) + made1.toString().length", "xf155" },
        .{ "const G = Object.getPrototypeOf(function* () {}).constructor; [...G('n', 'for (let i = 0; i < n; i++) { mk(0); yield mk(i); }')(3)].map(x => x.v).join('')", "012" },
        .{ "function n() { return eval('(class { #p = mk(\"p\" + 1); get p() { return eval(\"mk(0); this.#p.v\"); } })'); } const N = n(); mk(0); new N().p", "p1" },
        // Code that takes the place of other code has templates of its own.
        .{ "const seen = new Set(); for (let i = 0; i < 20; i++) { seen.add(eval('(s => s)`x`')); mk(0); } seen.size", "20" },
        // Many pieces of code that come and go around some that stay.
        .{ "const stay = []; for (let i = 0; i < 40; i++) { eval('mk(' + i + ')'); if (i % 8 === 0) stay.push(eval('() => mk(\"s\" + ' + i + ').v')); } stay.map(s => s()).join()", "s0,s8,s16,s24,s32" },
        .{ "Function('with ({ get w() { mk(0); return mk(\"w\" + 1); }, [Symbol.unscopables]: mk(0) }) { mk(0); var viaWith = w.v; mk(1); return (() => { mk(0); return w.v + viaWith; })(); }')()", "w1w1" },
        .{ "Function('const o = { x: mk(1) }; with (o) { x = mk(\"set\" + 1); mk(0); } return o.x.v')()", "set1" },
    });
}

test "a collection keeps what regular expressions, strings and dates use" {
    try expectUnderStress(&.{
        .{ "const mk = v => { for (let i = 0; i < 3; i++) ({ i }); return { v }; }; 'a1b2c3'.replace(/([a-z])(?<d>\\d)/g, (...a) => { mk(0); return mk(a[2] + a[1] + a.at(-1).d).v; })", "1a12b23c3" },
        .{ "const it = 'x1y2'.matchAll(/(?<l>[a-z])(\\d)/g); mk(0); let all = ''; for (const m of it) { mk(0); all += m.groups.l + m[2] + m.index; } all", "x10y22" },
        // Script in the place of `exec`, whose results nothing else holds.
        .{ "class R extends RegExp { exec(s) { mk(0); const r = super.exec(s); mk(1); if (r) r.extra = mk(2); return r; } } 'k1l2'.replace(new R('[a-z](\\\\d)', 'g'), (m, d) => mk(d + m).v) + 'a,b,c'.split(new R(',')).map(x => mk(x).v).join('') + 'p1q2'.match(new R('\\\\d', 'g')).join('')", "1k12l2abc12" },
        .{ "const fake = { flags: 'g', lastIndex: 0, n: 0, exec() { mk(0); return this.n++ < 2 ? { get 0() { return mk('b' + '').v; }, length: 1, get index() { mk(0); return 1; }, get groups() { return mk('g' + 1); } } : null; } }; RegExp.prototype[Symbol.replace].call(fake, 'abc' + '', { toString: () => mk('[$&$<v>]').v })", "a[bg1]c" },
        .{ "const again = /a/; again.compile('b' + '+', 'g'); mk(0); 'abba'.replace(again, () => mk('-').v) + again.source", "a-ab+" },
        .{ "const lits = []; for (let i = 0; i < 3; i++) { const r = /(?:(?<=x)[a-c]|\\u{1F600})+/gu; r.own = mk('r' + i); lits.push(r); } mk(0); lits.map(r => r.own.v + r.test('xab')).join()", "r0true,r1true,r2true" },
        .{ "const face = '\u{1F600}z' + 1; const parts = face.split(''); mk(0); parts.length + face.codePointAt(0).toString(16) + [...face].map(x => mk(x).v).length + face.at(-1) + face.isWellFormed()", "41f60031true" },
        // The code keeps what a literal makes copies of, and a copy keeps what it shares.
        .{ "const copies = []; function lit() { return /(k)(?<n>\\p{L})[^x]/gu; } for (let i = 0; i < 3; i++) { mk(i); copies.push(lit()); mk(i); } lit = null; mk(0); copies.map(r => 'kab'.replace(r, '$<n>$1')).join() + new RegExp(copies[1]).source", "ak,ak,ak(k)(?<n>\\p{L})[^x]" },
        .{ "const thrown = eval('(() => { let r; for (let i = 0; i < 3; i++) { mk(i); r = /t+(?=u)/; } return r; })')(); for (let i = 0; i < 4; i++) eval('/other' + i + '/; mk(0)'); thrown.exec('attu')[0] + thrown.source", "ttt+(?=u)" },
        // Properties lead to the array or function that they belong to.
        .{ "const child = Object.create((() => { const a = [mk('el' + 1)]; a.p = mk('pr' + 1); return a; })()); mk(0); child[0].v + child.p.v + child.length", "el1pr11" },
        .{ "const viaFn = Object.create((function () { function own() {} own.tag = mk('fn' + 1); return own; })()); mk(0); Object.getPrototypeOf(viaFn).name + viaFn.tag.v", "ownfn1" },
        .{ "const acc = Object.defineProperty({}, 'x', { get: undefined, set: undefined }); mk(0); String(acc.x) + Object.keys(Object.getOwnPropertyDescriptor(acc, 'x')).length", "undefined4" },
        // The functions of an accessor, which only its property leads to.
        .{ "let kept = ''; const own = { get x() { return mk('got' + 1).v; }, set x(v) { kept += v; } }; mk(0); mk(1); own.x = 'set'; mk(0); own.x + kept", "got1set" },
        .{ "const turned = { y: mk('data' + 1) }; Object.defineProperty(turned, 'y', { get: () => mk('later' + 1).v }); mk(0); mk(1); const got = turned.y; Object.defineProperty(turned, 'y', { set(v) { this.z = v; } }); mk(0); turned.y = 3; got + turned.y + turned.z", "later1later13" },
        .{ "class Halves { static get h() { return mk('s' + 1).v; } static set h(v) { mk(0); this.got = v; } get [mk('c').v]() { return mk('i' + 1).v; } } mk(0); Halves.h = 4; mk(0); Halves.h + Halves.got + new Halves().c", "s14i1" },
        .{ "const viaProxy = new Proxy({ q: mk('q' + 1) }, { get(t, k, r) { mk(0); return Reflect.get(t, k, r); }, getPrototypeOf() { mk(0); return Array.prototype; } }); mk(0); viaProxy.q.v + (viaProxy instanceof Array)", "q1true" },
        .{ "const day = new Date(Date.UTC(2020, 1, 29)); day.own = mk('d' + 1); mk(0); day.toISOString() + day.own.v + new Date({ valueOf: () => mk(5).v }).getTime()", "2020-02-29T00:00:00.000Zd15" },
        .{ "class D extends Date { constructor(...a) { mk(0); super(...a); mk(0); this.own = mk('sub' + 1); } } const sub = new D(7); mk(0); sub.getTime() + sub.own.v", "7sub1" },
        .{ "const span = Temporal.Duration.from({ get hours() { mk(0); return 1; }, get minutes() { mk(0); return 30; } }); mk(0); span.add({ get hours() { mk(0); return 2; } }).toString()", "PT3H30M" },
    });
}

test "a built-in can hold values weakly" {
    const Watch = struct {
        weak: internal.Weak,
        told: usize = 0,
        note: Value = .undefined,

        const Self = @This();
        const Slot = internal.Slot(Self, "Watch");

        pub fn collected(self: *Self, vm: *Vm) void {
            if (self.weak.target != null or self.told > 0) return;
            self.told += 1;
            const text = vm.heap.newString("gone") catch return;
            self.note = .{ .string = text };
        }
    };
    var vm = try Vm.init(gpa, .{ .heap = .{ .stress = false } });
    defer vm.deinit();
    const target = try vm.eval("var target = { v: 1 }; target");
    const watch = try Watch.Slot.create(&vm, vm.realm.object_proto, .{ .weak = .{ .target = target } });
    try vm.setGlobal("watch", watch);
    const state = Watch.Slot.of(watch).?;
    vm.last_result = .undefined;
    vm.collect();
    try testing.expect(state.weak.target.?.strictEquals(target));
    try testing.expectEqual(0, state.told);

    // Script that got at it can use it until its job is done.
    try vm.keepDuringJob(target);
    _ = try vm.eval("target = null");
    vm.collect();
    try testing.expect(state.weak.target != null);
    try vm.drainMicrotasks();
    vm.collect();
    try testing.expectEqual(null, state.weak.target);
    try testing.expectEqual(1, state.told);
    vm.collect();
    try testing.expectEqualStrings("gone", state.note.string.bytes);
}

const Outside = struct {
    kept: Value,
    follower: Value,
    was_dropped: bool = false,

    fn roots(ctx: *anyopaque, tracer: *internal.Visitor) void {
        const self: *Outside = @ptrCast(@alignCast(ctx));
        tracer.visit(self.kept);
    }

    /// The follower lives as long as the global object `leader` does.
    fn extend(ctx: *anyopaque, tracer: *internal.Visitor) bool {
        const self: *Outside = @ptrCast(@alignCast(ctx));
        if (self.was_dropped or tracer.isLive(self.follower)) return false;
        if (!tracer.isLive(self.kept.object.get("leader").?)) return false;
        tracer.visit(self.follower);
        return true;
    }

    fn forget(ctx: *anyopaque, tracer: *const internal.Visitor) void {
        const self: *Outside = @ptrCast(@alignCast(ctx));
        if (!self.was_dropped and !tracer.isLive(self.follower)) self.was_dropped = true;
    }
};

test "an embedder says what it holds" {
    var vm = try Vm.init(gpa, .{ .heap = .{ .stress = true } });
    defer vm.deinit();
    var outside: Outside = .{ .kept = undefined, .follower = undefined };
    outside.kept = .{ .object = try vm.heap.newObject(null) };
    outside.follower = .{ .object = try vm.heap.newObject(null) };
    try outside.kept.object.set(vm.heap.alloc(), "leader", .{ .string = try vm.heap.newString("leader") });
    try outside.follower.object.set(vm.heap.alloc(), "text", .{ .string = try vm.heap.newString("follows") });
    vm.host = .{ .ctx = &outside, .roots = Outside.roots, .extend = Outside.extend, .forget = Outside.forget };
    _ = try vm.eval("for (let i = 0; i < 9; i++) ({ i })");
    try testing.expectEqualStrings("follows", outside.follower.object.get("text").?.string.bytes);
    try testing.expect(!outside.was_dropped);
    vm.host.?.extend = null;
    vm.collect();
    try testing.expect(outside.was_dropped);
    try testing.expectEqualStrings("leader", outside.kept.object.get("leader").?.string.bytes);
}

fn stressedWorkload(allocator: std.mem.Allocator) anyerror!void {
    var vm = try Vm.init(allocator, .{ .heap = .{ .stress = true } });
    defer vm.deinit();
    _ = try vm.eval(
        \\var out = '', keep = new WeakMap();
        \\for (let i = 0; i < 4; i++) { const k = { i }; keep.set(k, { k }); out += [i, i + 1].map(x => ({ x })).length; }
        \\Promise.resolve({ v: 'p' }).then(r => { out += r.v; });
    );
    try vm.drainMicrotasks();
    const res = try vm.eval("out");
    try testing.expectEqualStrings("2222p", res.string.bytes);
}

test "running out of memory while collecting loses nothing" {
    // A collection without memory is put off, so the script need not fail.
    var fail_index: usize = 0;
    while (true) : (fail_index += 1) {
        var failing = testing.FailingAllocator.init(gpa, .{ .fail_index = fail_index });
        errdefer std.debug.print("allocation {d}\n", .{fail_index});
        stressedWorkload(failing.allocator()) catch |err| if (err != error.OutOfMemory) return err;
        if (!failing.has_induced_failure) break;
    }
    try testing.expect(fail_index > 20);

    var vm = try Vm.init(gpa, .{ .heap = .{ .stress = false } });
    defer vm.deinit();
    _ = try vm.eval("var o = { list: [1, 2, 3].map(v => ({ v })) }; for (let i = 0; i < 50; i++) ({ i });");
    const objects = vm.heap.object_count;
    const memory = vm.heap.cells.child;
    vm.heap.cells.child = testing.failing_allocator;
    vm.collect();
    vm.heap.cells.child = memory;
    try testing.expectEqual(objects, vm.heap.object_count);
    try testing.expectEqual(0, vm.heap.collections);
    try expectText(&vm, "o.list.map(x => x.v).join()", "1,2,3");
    vm.collect();
    try testing.expect(vm.heap.object_count < objects);
    try expectText(&vm, "o.list.map(x => x.v).join()", "1,2,3");
}

/// Counts what is taken from another allocator.
const Counted = struct {
    now: usize = 0,
    most: usize = 0,

    fn allocator(self: *Counted) std.mem.Allocator {
        return .{ .ptr = self, .vtable = &.{ .alloc = alloc, .resize = std.mem.Allocator.noResize, .remap = std.mem.Allocator.noRemap, .free = free } };
    }

    fn alloc(ctx: *anyopaque, len: usize, alignment: std.mem.Alignment, ret_addr: usize) ?[*]u8 {
        const self: *Counted = @ptrCast(@alignCast(ctx));
        const memory = std.heap.page_allocator.rawAlloc(len, alignment, ret_addr) orelse return null;
        self.now += len;
        self.most = @max(self.most, self.now);
        return memory;
    }

    fn free(ctx: *anyopaque, memory: []u8, alignment: std.mem.Alignment, ret_addr: usize) void {
        const self: *Counted = @ptrCast(@alignCast(ctx));
        self.now -= memory.len;
        std.heap.page_allocator.rawFree(memory, alignment, ret_addr);
    }
};

test "no function takes more memory than the heap may have" {
    const max = 16 * 1024 * 1024;
    for ([_][]const u8{
        "Object.entries(text)",
        "Object.values(text)",
        "Object.keys(text)",
        "Object.assign({}, text)",
        "Object.getOwnPropertyDescriptors(text)",
        "Object.getOwnPropertyNames(text)",
        "new String(text)",
        "({ ...text })",
        "(({ ...rest }) => rest)(text)",
        "for (const k in text);",
        "[...text]",
        "Math.max(...text)",
        "Array.from(text)",
        "Array.from({ length: 4e6 })",
        "text.split('')",
        "text.split('x')",
        "text.split(/x/)",
        "text.match(/x/g)",
        "[...text.matchAll(/x/g)]",
        "text.replace(/x/g, () => 'y')",
        "text.replace(/(x)/g, (all, one) => one)",
        "Object.fromEntries([...Array(1e5).keys()].map((k) => [k, k]))",
        "Object.groupBy(text, () => 'a')",
        "text[Symbol.iterator]().toArray()",
        "Reflect.ownKeys(bytes)",
        "Object.entries(bytes)",
        "({ ...bytes })",
        "[...bytes]",
        "structuredClone(list)",
        "list.concat(list, list, list)",
        "Array(100).fill(list).flat()",
        "list.toSorted((a, b) => b - a)",
        "[list].flatMap((l) => [...l, ...l, ...l])",
        "JSON.parse('[' + '[],'.repeat(6e5) + '0]')",
        "(function f(...all) { f(...all); })(...list)",
        "(function f() { [2, 1, ...Array(5e4).fill(0)].sort(f); })()",
        "for (let i = 0; ; i++) Symbol.for('k' + i)",
        "const all = []; for (;;) all.push(list.slice())",
    }) |source| {
        var counted: Counted = .{};
        var vm = try Vm.init(counted.allocator(), .{ .max_instructions = 1 << 40, .heap = .{ .max_heap_bytes = max, .max_string_bytes = max, .stress = false } });
        defer vm.deinit();
        errdefer std.debug.print("{s}\n", .{source});
        _ = try vm.eval("var text = 'x'.repeat(4e6), bytes = new Uint8Array(4e6), list = Array(3e5).fill(0)");
        vm.resetInstructionCount();
        counted.most = counted.now;
        try testing.expectError(error.HeapLimitExceeded, vm.eval(source));
        // The room for calls is reserved apart from the heap, whatever runs.
        const reserved = vm.limits.max_stack_size * @sizeOf(value.Value);
        try testing.expect(counted.most <= max + reserved + 1024 * 1024);
        // There is room again once that is over.
        vm.resetInstructionCount();
        try expectText(&vm, "text = bytes = list = null; 1", "1");
        vm.collect();
        try expectText(&vm, "Array(3e5).fill(0).slice().length", "300000");
    }
}

test "script that builds something up is looked at less often" {
    var vm = try Vm.init(gpa, .{ .heap = .{ .stress = false } });
    defer vm.deinit();
    const heap = &vm.heap;
    const mb = 1024 * 1024;
    for ([_]struct { made: usize, alive: usize, room: [2]usize, is_hurried: bool = false }{
        // More than half of the objects were garbage.
        .{ .made = 3 * mb, .alive = 499, .room = .{ 8 * mb, 8 * mb } },
        .{ .made = 3 * mb, .alive = 500, .room = .{ 24 * mb, 26 * mb } },
        // The objects are alive, but most of the memory was garbage.
        .{ .made = 1 * mb, .alive = 1000, .room = .{ 8 * mb, 8 * mb } },
        // Nobody knows how much there was.
        .{ .made = 0, .alive = 1000, .room = .{ 8 * mb, 8 * mb }, .is_hurried = true },
        // Never more than twice as much once there is a lot.
        .{ .made = 40 * mb, .alive = 1000, .room = .{ 47 * mb, 50 * mb } },
        .{ .made = 0, .alive = 10, .room = .{ 47 * mb, 50 * mb } },
    }) |case| {
        for (0..case.made / mb) |_| _ = try heap.alloc().alloc(u8, mb);
        heap.object_count = 1000;
        if (case.is_hurried) heap.hurry();
        heap.noteCollected(case.alive, 0, 0);
        const room = heap.due_at.memory - heap.cells.used_bytes;
        try testing.expect(room >= case.room[0] and room <= case.room[1]);
    }
}
