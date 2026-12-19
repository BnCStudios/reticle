//! Comprehensive test suite for zig-browser-js-v2:
//! language semantics, ES2020+ builtins, host interop, budget enforcement,
//! deterministic fuzzing, and FailingAllocator OOM sweep.

const std = @import("std");
const js = @import("root.zig");
const testing = std.testing;

fn evalNum(alloc: std.mem.Allocator, src: []const u8) !f64 {
    var eng = try js.Engine.init(alloc, .{});
    defer eng.deinit();
    const res = try eng.eval(src);
    try testing.expect(res == .number);
    return res.number;
}

fn evalStr(alloc: std.mem.Allocator, src: []const u8, expected: []const u8) !void {
    var eng = try js.Engine.init(alloc, .{});
    defer eng.deinit();
    const res = try eng.eval(src);
    try testing.expect(res == .string);
    try testing.expectEqualStrings(expected, res.string.bytes);
}

test "arithmetic, bitwise, exponentiation, and number literals" {
    try testing.expectEqual(@as(f64, 42.0), try evalNum(testing.allocator, "6 * 7"));
    try testing.expectEqual(@as(f64, 1024.0), try evalNum(testing.allocator, "2 ** 10"));
    try testing.expectEqual(@as(f64, 512.0), try evalNum(testing.allocator, "2 ** 3 ** 2"));
    try testing.expectEqual(@as(f64, 255.0), try evalNum(testing.allocator, "0xff"));
    try testing.expectEqual(@as(f64, 63.0), try evalNum(testing.allocator, "0o77"));
    try testing.expectEqual(@as(f64, 10.0), try evalNum(testing.allocator, "0b1010"));
    try testing.expectEqual(@as(f64, 1500.0), try evalNum(testing.allocator, "1.5e3"));
    try testing.expectEqual(@as(f64, 12.0), try evalNum(testing.allocator, "(0b1100 & 0b1111) | (1 << 2)"));
    try testing.expectEqual(@as(f64, 4.0), try evalNum(testing.allocator, "16 >> 2"));
}

test "template literals, strings, and escapes" {
    try evalStr(testing.allocator,
        \\const name = "Zig";
        \\const n = 2 + 3;
        \\`Hello ${name} #${n}!`
    , "Hello Zig #5!");
    try evalStr(testing.allocator, "'a\\nb\\tc'", "a\nb\tc");
}

test "closures, arrows, default params, and rest params" {
    try testing.expectEqual(@as(f64, 13.0), try evalNum(testing.allocator,
        \\function makeAdder(x) {
        \\  return (y = 10) => x + y;
        \\}
        \\const add3 = makeAdder(3);
        \\add3()
    ));

    try testing.expectEqual(@as(f64, 15.0), try evalNum(testing.allocator,
        \\const sum = (...nums) => nums.reduce((a, b) => a + b, 0);
        \\sum(1, 2, 3, 4, 5)
    ));
}

test "classes, extends, constructor, methods, super, instanceof" {
    try evalStr(testing.allocator,
        \\class Animal {
        \\  constructor(name) {
        \\    this.name = name;
        \\  }
        \\  speak() {
        \\    return this.name + " makes a noise";
        \\  }
        \\}
        \\class Dog extends Animal {
        \\  constructor(name, breed) {
        \\    super(name);
        \\    this.breed = breed;
        \\  }
        \\  speak() {
        \\    return this.name + " (" + this.breed + ") barks";
        \\  }
        \\}
        \\const d = new Dog("Rex", "Husky");
        \\const ok = (d instanceof Dog) && (d instanceof Animal);
        \\ok ? d.speak() : "fail"
    , "Rex (Husky) barks");
}

test "destructuring, spread, computed properties, optional chaining, nullish coalescing" {
    try testing.expectEqual(@as(f64, 60.0), try evalNum(testing.allocator,
        \\const [a, , b, ...rest] = [10, 99, 20, 15, 15];
        \\const key = "val";
        \\const obj = { [key]: 5, extra: 7 };
        \\const { val, missing = 10 } = obj;
        \\a + b + rest[0] + rest[1] + val - 5 + missing - 10
    ));

    try evalStr(testing.allocator,
        \\const base = { a: 1, b: 2 };
        \\const merged = { ...base, b: 20, c: 3 };
        \\const arr = [1, ...[2, 3], 4];
        \\const empty = null;
        \\const fallback = empty?.nested?.prop ?? "safe";
        \\`${merged.a}-${merged.b}-${merged.c}-${arr.length}-${fallback}`
    , "1-20-3-4-safe");
}

test "control flow: if, while, do-while, for, for-of, for-in, switch, break, continue" {
    try testing.expectEqual(@as(f64, 25.0), try evalNum(testing.allocator,
        \\let total = 0;
        \\for (let i = 0; i < 10; i++) {
        \\  if (i % 2 === 0) continue;
        \\  total += i;
        \\}
        \\total
    ));

    try testing.expectEqual(@as(f64, 6.0), try evalNum(testing.allocator,
        \\let s = 0;
        \\for (const x of [1, 2, 3, 4]) {
        \\  if (x === 4) break;
        \\  s += x;
        \\}
        \\s
    ));

    try evalStr(testing.allocator,
        \\const obj = { x: 1, y: 2 };
        \\let keys = [];
        \\for (const k in obj) keys.push(k);
        \\keys.join(":")
    , "x:y");

    try evalStr(testing.allocator,
        \\function classify(n) {
        \\  switch (n) {
        \\    case 1: return "one";
        \\    case 2:
        \\    case 3: return "two-or-three";
        \\    default: return "other";
        \\  }
        \\}
        \\`${classify(1)},${classify(2)},${classify(3)},${classify(9)}`
    , "one,two-or-three,two-or-three,other");
}

test "try, catch, finally, throw, Error types" {
    try evalStr(testing.allocator,
        \\let trace = [];
        \\try {
        \\  trace.push("try");
        \\  throw new TypeError("bad input");
        \\} catch (e) {
        \\  trace.push(e.name + ":" + e.message);
        \\} finally {
        \\  trace.push("finally");
        \\}
        \\trace.join("|")
    , "try|TypeError:bad input|finally");
}

test "Array and Object builtins" {
    try evalStr(testing.allocator,
        \\const nums = [3, 1, 4, 1, 5];
        \\const doubled = nums.map(x => x * 2).filter(x => x > 4);
        \\const sum = doubled.reduce((a, b) => a + b, 0);
        \\const found = nums.find(x => x > 3);
        \\const any5 = nums.some(x => x === 5);
        \\const allPos = nums.every(x => x > 0);
        \\const copy = nums.slice(1, 4);
        \\copy.splice(1, 1, 9);
        \\copy.push(8);
        \\const popped = copy.pop();
        \\copy.unshift(0);
        \\const shifted = copy.shift();
        \\const sorted = [10, 2, 30, 4].sort((a, b) => a - b);
        \\const joined = sorted.concat([99]).join("-");
        \\`${sum}|${found}|${any5}|${allPos}|${popped}|${shifted}|${copy.includes(9)}|${copy.indexOf(9)}|${joined}`
    , "24|4|true|true|8|0|true|1|2-4-10-30-99");

    try evalStr(testing.allocator,
        \\const a = { x: 1 };
        \\const b = Object.assign({}, a, { y: 2 });
        \\const proto = { greet() { return "hi"; } };
        \\const child = Object.create(proto);
        \\`${Object.keys(b).join(",")}|${Object.values(b).join(",")}|${Object.entries(b).length}|${child.greet()}`
    , "x,y|1,2|2|hi");
}

test "String, Number, Math, JSON, Map, Set builtins" {
    try evalStr(testing.allocator,
        \\const s = "  Hello World  ".trim();
        \\const r = s.replace("World", "Zig").toLowerCase();
        \\const parts = r.split(" ");
        \\`${parts[0]}|${parts[1]}|${s.startsWith("Hello")}|${s.endsWith("World")}|${s.includes("lo")}|${s.indexOf("W")}|${s.slice(0, 5).toUpperCase()}|${s.charAt(1)}`
    , "hello|zig|true|true|true|6|HELLO|e");

    try evalStr(testing.allocator,
        \\const parsed = JSON.parse('{"a":1,"b":[true,null,"hi"]}');
        \\parsed.c = Math.max(3, Math.floor(7.9));
        \\JSON.stringify(parsed)
    , "{\"a\":1,\"b\":[true,null,\"hi\"],\"c\":7}");

    try evalStr(testing.allocator,
        \\const m = new Map([["a", 1], ["b", 2]]);
        \\m.set("c", 3);
        \\m.delete("a");
        \\const s = new Set([1, 2, 2, 3]);
        \\s.add(4);
        \\s.delete(1);
        \\`${m.size}|${m.get("b")}|${m.has("a")}|${s.size}|${s.has(4)}`
    , "2|2|false|3|true");
}

test "Promise and microtask queue ordering with console.log" {
    var eng = try js.Engine.init(testing.allocator, .{});
    defer eng.deinit();

    _ = try eng.eval(
        \\console.log("sync-1");
        \\Promise.resolve(10)
        \\  .then(v => v * 2)
        \\  .then(v => { console.log("then-" + v); return v + 1; });
        \\Promise.reject("boom")
        \\  .catch(err => { console.log("caught-" + err); });
        \\console.log("sync-2");
    );
    try testing.expectEqualStrings("sync-1\nsync-2", eng.consoleOutput());

    try eng.drainMicrotasks();
    try testing.expectEqualStrings("sync-1\nsync-2\ncaught-boom\nthen-20", eng.consoleOutput());
}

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
        var eng = try js.Engine.init(testing.allocator, .{
            .heap = .{ .max_heap_objects = 600 },
        });
        defer eng.deinit();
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
    var eng = try js.Engine.init(allocator, .{});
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
