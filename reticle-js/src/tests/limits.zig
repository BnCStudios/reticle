const std = @import("std");
const js = @import("../root.zig");
const support = @import("support.zig");

const testing = std.testing;

const HostCounter = struct {
    calls: usize = 0,
};

fn hostAdd(_: *anyopaque, ctx: ?*anyopaque, _: js.Value, args: []const js.Value) anyerror!js.Value {
    const counter: *HostCounter = @ptrCast(@alignCast(ctx.?));
    counter.calls += 1;
    var sum: f64 = 0;
    for (args) |a| sum += a.toNumber();
    return .{ .number = sum };
}

test "host function and global binding round-trip" {
    var eng = try js.Engine.init(testing.allocator, .{});
    defer eng.deinit();

    var counter = HostCounter{};
    try eng.defineHostFn("hostAdd", &counter, hostAdd);
    try eng.setGlobal("BASE", .{ .number = 100 });

    const res = try eng.eval("hostAdd(BASE, 20, 3) + hostAdd(1, 2)");
    try testing.expect(res == .number);
    try testing.expectEqual(@as(f64, 126.0), res.number);
    try testing.expectEqual(@as(usize, 2), counter.calls);
}

test "negative and budget enforcement tests" {
    // Instruction limit
    {
        var eng = try js.Engine.init(testing.allocator, .{ .max_instructions = 500 });
        defer eng.deinit();
        try testing.expectError(error.InstructionLimitExceeded, eng.eval("while (true) {}"));
    }

    // Call depth limit
    {
        var eng = try js.Engine.init(testing.allocator, .{ .max_call_depth = 12 });
        defer eng.deinit();
        try testing.expectError(error.JsException, eng.eval("function f(n) { return f(n + 1); } f(0);"));
        try testing.expectEqualStrings("Maximum call stack size exceeded", eng.inner.thrown.?.err.message);
    }

    // Heap object limit
    {
        var eng = try js.Engine.init(testing.allocator, .{});
        defer eng.deinit();
        const heap = &eng.inner.heap;
        // What the built-ins take is no part of this.
        heap.limits.max_heap_objects = heap.object_count + 100;
        try testing.expectError(error.HeapLimitExceeded, eng.eval("const a = []; for (let i = 0; i < 1000; i++) a.push({ i });"));
    }

    // Syntax error
    {
        var eng = try js.Engine.init(testing.allocator, .{});
        defer eng.deinit();
        try testing.expectError(error.InvalidSyntax, eng.eval("function ( { ???"));
    }

    // Input length limit
    {
        var eng = try js.Engine.init(testing.allocator, .{
            .parser = .{ .lexer = .{ .max_input_bytes = 8 } },
        });
        defer eng.deinit();
        try testing.expectError(error.InputTooLarge, eng.eval("const x = 123456789;"));
    }
}

test "a script as large as the bundle of an application runs" {
    var source: std.ArrayListUnmanaged(u8) = .empty;
    defer source.deinit(testing.allocator);
    const modules = 10_000;
    try source.appendSlice(testing.allocator, "var modules = {}, sum = 0;");
    for (0..modules) |i| try source.print(testing.allocator,
        \\modules[{d}] = function(e, t, r) {{ var n = r({d}); if (!n || typeof n !== 'number') return e.x = {{ id: {d}, name: 'm' }}, null; for (var o = 0; o < 2; o++) n += o; return n > 1 ? t : n; }};
    , .{ i, i, i });
    try source.appendSlice(testing.allocator, "for (var k in modules) sum += modules[k]({}, 3, function(i) { return i; }) === 3; sum");
    try testing.expect(source.items.len > 3 << 19);
    var eng = try js.Engine.init(std.heap.smp_allocator, .{ .max_instructions = 50_000_000 });
    defer eng.deinit();
    try testing.expectEqual(modules - 1, (try eng.eval(source.items)).number);
}

test "deterministic PRNG fuzzing never panics or leaks" {
    var prng = std.Random.DefaultPrng.init(0x5EED_CAFE_2026);
    const rand = prng.random();
    const alphabet = "abcdefghijklmnopqrstuvwxyz0123456789 +-*/=<>!&|?:.,;()[]{}`\"'\\$_~^%\n";

    var buf: [64]u8 = undefined;
    for (0..120) |_| {
        const len = rand.uintLessThan(usize, buf.len) + 1;
        for (0..len) |i| {
            buf[i] = alphabet[rand.uintLessThan(usize, alphabet.len)];
        }
        var eng = try js.Engine.init(testing.allocator, .{
            .max_instructions = 2000,
            .max_call_depth = 16,
            .heap = .{ .max_heap_objects = 2000, .max_string_bytes = 64 * 1024 },
        });
        defer eng.deinit();
        _ = eng.eval(buf[0..len]) catch {};
    }
}

fn oomWorkload(allocator: std.mem.Allocator) anyerror!void {
    // A collection does without memory that it cannot get.
    var eng = try js.Engine.init(allocator, .{ .heap = .{ .stress = false } });
    defer eng.deinit();
    const res = try eng.eval(
        \\const xs = [1, 2, 3].map(x => x + 1);
        \\JSON.stringify({ xs, ok: true });
    );
    try testing.expect(res == .string);
}

test "FailingAllocator OOM sweep has zero leaks" {
    try testing.checkAllAllocationFailures(testing.allocator, oomWorkload, .{});
}

fn stdlibCollectionsOomWorkload(allocator: std.mem.Allocator) anyerror!void {
    // A collection does without memory that it cannot get.
    var eng = try js.Engine.init(allocator, .{ .heap = .{ .stress = false } });
    defer eng.deinit();
    const res = try eng.eval(
        \\const o = Object.freeze(Object.fromEntries([["k", [1, [2]].flat().flatMap(x => [x, x]).at(-1)]]));
        \\String(o.k).padStart(3, "0").replaceAll("0", "x");
    );
    try testing.expect(res == .string);
    try testing.expectEqualStrings("xx2", res.string.bytes);
}

test "Object/Array/String stdlib FailingAllocator OOM sweep has zero leaks" {
    try testing.checkAllAllocationFailures(testing.allocator, stdlibCollectionsOomWorkload, .{});
}

fn collectionsAndPromisesOomWorkload(allocator: std.mem.Allocator) anyerror!void {
    // A collection does without memory that it cannot get.
    var eng = try js.Engine.init(allocator, .{ .heap = .{ .stress = false } });
    defer eng.deinit();
    _ = try eng.eval(
        \\const m = new Map([["a", 1], ["b", 2]]);
        \\const s = new Set("aba");
        \\let out = "";
        \\Promise.allSettled([Promise.resolve(m.size), Promise.reject(s.size)])
        \\  .finally(() => {})
        \\  .then(r => { out = r.map(x => x.status).join(",") + ":" + [1, 2, 3].findLast(x => x > 1); });
    );
    try eng.drainMicrotasks();
    const res = try eng.eval("out");
    try testing.expect(res == .string);
    try testing.expectEqualStrings("fulfilled,rejected:3", res.string.bytes);
}

test "Map, Set, Promise, and findLast FailingAllocator OOM sweep has zero leaks" {
    try testing.checkAllAllocationFailures(testing.allocator, collectionsAndPromisesOomWorkload, .{});
}

fn trackAmOomWorkload(allocator: std.mem.Allocator) anyerror!void {
    // A collection does without memory that it cannot get.
    var eng = try js.Engine.init(allocator, .{ .heap = .{ .stress = false } });
    defer eng.deinit();
    _ = try eng.eval(
        \\class Base {
        \\  constructor(v) { this.v = v; }
        \\  get val() { return this.v; }
        \\  toJSON() { return { v: this.v }; }
        \\}
        \\class Sub extends Base {
        \\  constructor(...a) { super(...a); }
        \\  double() { return super.val * 2; }
        \\}
        \\const sub = new Sub(21);
        \\const json = JSON.stringify(sub, ["v"], 2);
        \\const parsed = JSON.parse(json, (k, v) => (k === "v" ? v + 1 : v));
        \\let chars = 0;
        \\for (const ch of "aé🚀") {
        \\  let shadow = ch;
        \\  chars += 1;
        \\  if (chars === 2) continue;
        \\}
        \\let out = "";
        \\Promise.any([Promise.reject("e1"), Promise.resolve(parsed.v + sub.double() + chars)])
        \\  .then(x => { out = String(x) + ":" + String(sub instanceof Base); });
    );
    try eng.drainMicrotasks();
    const res = try eng.eval("out");
    try testing.expect(res == .string);
    try testing.expectEqualStrings("67:true", res.string.bytes);
}

test "classes, Promise.any, JSON, and for..of FailingAllocator OOM sweep has zero leaks" {
    try testing.checkAllAllocationFailures(testing.allocator, trackAmOomWorkload, .{});
}

fn trackAoOomWorkload(allocator: std.mem.Allocator) anyerror!void {
    // A collection does without memory that it cannot get.
    var eng = try js.Engine.init(allocator, .{ .heap = .{ .stress = false } });
    defer eng.deinit();
    _ = try eng.eval(
        \\const sym = Symbol("k");
        \\const iterObj = {
        \\  [Symbol.toStringTag]: "Pack",
        \\  [sym]: 10,
        \\  [Symbol.iterator]() {
        \\    const xs = [1, 2, 3];
        \\    let i = 0;
        \\    return { next() { return i < xs.length ? { value: xs[i++], done: false } : { done: true }; } };
        \\  }
        \\};
        \\const [a, ...rest] = iterObj;
        \\const { x = 5, ...rem } = { x: undefined, y: 7 };
        \\const enc = new TextEncoder();
        \\const dec = new TextDecoder();
        \\const bytes = enc.encode("ok");
        \\const dv = new DataView(bytes.buffer);
        \\const u8 = new Uint8Array(bytes);
        \\let out = "";
        \\async function run() {
        \\  const v = await Promise.resolve(a + rest.length + x + rem.y + iterObj[sym] + dv.getUint8(0) + u8.length);
        \\  out = dec.decode(bytes) + ":" + v + ":" + Object.prototype.toString.call(iterObj);
        \\}
        \\run();
    );
    try eng.drainMicrotasks();
    const res = try eng.eval("out");
    try testing.expect(res == .string);
    try testing.expectEqualStrings("ok:138:[object Pack]", res.string.bytes);
}

test "FailingAllocator OOM sweep across async/await, destructuring, Symbols, TypedArrays, and TextEncoder/Decoder has zero leaks" {
    try testing.checkAllAllocationFailures(testing.allocator, trackAoOomWorkload, .{});
}

test "an AggregateError keeps no more errors than a collection" {
    var eng = try js.Engine.init(testing.allocator, .{ .max_collection_entries = 2 });
    defer eng.deinit();
    const res = try eng.eval(
        \\const name = (list) => { try { return new AggregateError(list).errors.length; } catch (e) { return e.name; } };
        \\[name([1, 2]), name([1, 2, 3]), name("ab"), name("abc")].join()
    );
    try testing.expectEqualStrings("2,RangeError,2,RangeError", res.string.bytes);
}

test "spreading and converting a list is not limited to the size of a collection" {
    var eng = try js.Engine.init(testing.allocator, .{ .max_collection_entries = 2 });
    defer eng.deinit();
    const res = try eng.eval(
        \\let count = 0;
        \\for (const c of "abcd") count++;
        \\[[...[1, 2, 3]].length, Math.max(...[1, 2, 3]), new Uint8Array([1, 2, 3]).length, count].join()
    );
    try testing.expectEqualStrings("3,3,3,4", res.string.bytes);
}

test "every list from an iterator ends at the limit for arrays" {
    const sources = [_][]const u8{
        "Array.prototype.values.call({ length: 3 })",
        "[1, 2, 3].values()",
        "({ [Symbol.iterator]: () => [1, 2, 3].values() })",
        "new Set([1, 2, 3]).values()",
        "(function* () { yield 1; yield 2; yield 3; })()",
        "({ [Symbol.iterator]: () => { let n = 0; return { next: () => ({ done: n++ > 2 }) }; } })",
    };
    const uses = [_][]const u8{ "new Uint8Array(made())", "[...made()]", "((...a) => a)(...made())", "{ const [...rest] = made(); }", "Array.from(made())", "Iterator.from(made()).toArray()" };
    for (sources) |source| for (uses) |use| {
        var vm = try js.vm.Vm.init(testing.allocator, .{});
        defer vm.deinit();
        const text = try std.fmt.allocPrint(testing.allocator, "const made = () => {s}; {s}", .{ source, use });
        defer testing.allocator.free(text);
        vm.limits.heap.max_heap_objects = 2;
        testing.expectError(error.HeapLimitExceeded, vm.eval(text)) catch |err| {
            std.debug.print("  for {s}\n", .{text});
            return err;
        };
        vm.limits.heap.max_heap_objects = 3;
        _ = try vm.eval(use);
    };
}

test "lists and collections are longer than a small count" {
    var vm = try js.vm.Vm.init(testing.allocator, .{ .max_instructions = 2_000_000 });
    defer vm.deinit();
    const text = try support.scriptText(&vm,
        \\const keys = () => Array(20000).keys(), pairs = function* () { for (const k of keys()) yield [k, -k]; };
        \\const [first, ...rest] = keys(), s = new Set(keys()), m = new Map(pairs());
        \\[[...keys()].length, [...pairs()].length, rest.length, new Uint8Array(keys()).length, Math.max(...keys()), Math.max.apply(null, { length: 20000, 19999: 5 }),
        \\ s.size, [...s][19999], m.size, m.get(19999), structuredClone(m).size].join()
    );
    try testing.expectEqualStrings("20000,20000,19999,20000,19999,NaN,20000,19999,20000,-19999,20000", text);
}

test "a list without an end is stopped by the engine" {
    const endless = [_][]const u8{
        "[...(function* () { for (;;) yield 1; })()]",
        "[...Array.prototype.values.call({ length: 2 ** 40 })]",
        "{ const [...rest] = (function* () { for (;;) yield 1; })(); }",
        "Math.max.apply(null, { length: 2 ** 22 })",
        "{ const s = new Set(); for (let i = 0;; i++) s.add(i); }",
        "{ const m = new Map(); for (let i = 0;; i++) m.set(i); }",
    };
    for (endless) |source| {
        var vm = try js.vm.Vm.init(testing.allocator, .{ .heap = .{ .stress = false } });
        defer vm.deinit();
        testing.expectError(error.InstructionLimitExceeded, vm.eval(source)) catch |err| {
            std.debug.print("  for {s}\n", .{source});
            return err;
        };
        // With time left it is the memory that ends it.
        vm.limits.max_instructions = 100_000_000;
        vm.collect();
        const room = vm.heap.cells.held_bytes + 1024 * 1024;
        vm.heap.limits.max_heap_bytes = room;
        testing.expectError(error.HeapLimitExceeded, vm.eval(source)) catch |err| {
            std.debug.print("  for {s}\n", .{source});
            return err;
        };
        try testing.expect(vm.heap.cells.held_bytes <= room + 64 * 1024);
        vm.heap.limits.max_heap_bytes = 1 << 30;
        try testing.expectEqual(3, (try vm.eval("[...new Set([1, 2, 3])].length")).number);
    }
}

test "a full collection throws a RangeError" {
    var vm = try js.vm.Vm.init(testing.allocator, .{ .max_collection_entries = 2 });
    defer vm.deinit();
    const text = try support.scriptText(&vm,
        \\const full = (made, method) => { const keys = [{}, {}, {}], add = (k) => made[method](k, 1); add(keys[0]); add(keys[1]); add(keys[0]);
        \\  try { add(keys[2]); } catch (e) { return e.name + ' ' + e.message + ' ' + [keys.map((k) => made.has(k))]; } };
        \\[full(new Map(), 'set'), full(new Set(), 'add'), full(new WeakMap(), 'set').slice(0, 10), full(new WeakSet(), 'add').slice(0, 10)].join()
    );
    try testing.expectEqualStrings("RangeError Map maximum size exceeded true,true,false,RangeError Set maximum size exceeded true,true,false,RangeError,RangeError", text);
}

test "a Set and a Map with 100,000 entries need a small part of what a page has" {
    var vm = try js.vm.Vm.init(testing.allocator, .{ .max_instructions = 1_500_000, .heap = .{ .stress = false } });
    defer vm.deinit();
    const uses = [_]struct { []const u8, []const u8 }{
        .{ "var s = new Set(Array(100000).keys()); [s.size, s.has(99999), s.has(100000), s.delete(5), [...s][99998]].join()", "100000,true,false,true,99999" },
        .{ "var m = new Map(Array(100000).entries()); [m.size, m.get(99999), m.has(70000), m.has(-1)].join()", "100000,,true,false" },
        .{ "[s.union(s).size, s.isSubsetOf(m), m.delete(0), s.isSubsetOf(m)].join()", "99999,true,true,false" },
        .{ "s.clear(); [s.size, s.has(7)].join()", "0,false" },
    };
    for (uses) |use| {
        vm.resetInstructionCount();
        try testing.expectEqualStrings(use[1], (try vm.eval(use[0])).string.bytes);
    }
}
