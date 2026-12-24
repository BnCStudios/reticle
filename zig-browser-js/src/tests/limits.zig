const std = @import("std");
const js = @import("../root.zig");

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
        try testing.expectError(error.CallDepthExceeded, eng.eval("function f(n) { return f(n + 1); } f(0);"));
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
