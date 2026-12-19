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

test "RegExp constructor, literals, flags, properties, and division disambiguation" {
    var eng = try js.Engine.init(testing.allocator, .{});
    defer eng.deinit();

    const ok = try eng.eval(
        \\const r1 = new RegExp("^foo[0-9]+$");
        \\const r2 = /bar\/baz/mgi;
        \\const r3 = new RegExp(r2);
        \\const r4 = new RegExp("", "s");
        \\const divRes = 24 / 4 / 2;
        \\const afterExpr = (10 + 2) / 3;
        \\r1.test("foo42") &&
        \\!r1.test("foo") &&
        \\!r1.test("xfoo42") &&
        \\r1.source === "^foo[0-9]+$" &&
        \\r1.flags === "" &&
        \\r1.global === false &&
        \\r1 instanceof RegExp &&
        \\r2.flags === "gim" &&
        \\r2.global === true &&
        \\r2.ignoreCase === true &&
        \\r2.multiline === true &&
        \\r2.dotAll === false &&
        \\r2.test("BAR/baz") &&
        \\r2.lastIndex === 7 &&
        \\!r2.test("BAR/baz") &&
        \\r2.lastIndex === 0 &&
        \\r3.source === r2.source &&
        \\r3.flags === "gim" &&
        \\r4.source === "(?:)" &&
        \\r4.dotAll === true &&
        \\r4.toString() === "/(?:)/s" &&
        \\divRes === 3 &&
        \\afterExpr === 4
    );
    try testing.expect(ok == .bool_val and ok.bool_val);
}

test "RegExp exec captures, anchors, classes, quantifiers, and alternation" {
    var eng = try js.Engine.init(testing.allocator, .{});
    defer eng.deinit();

    const ok = try eng.eval(
        \\const kv = /(\w+)\s*=\s*(\d+)(?::([a-z]+))?/;
        \\const m1 = kv.exec("  port = 8080  ");
        \\const m2 = kv.exec("host=443:tls");
        \\
        \\// Global exec stepping
        \\const g = /\d+/g;
        \\const nums = [];
        \\let cur;
        \\while ((cur = g.exec("a10b200c3")) !== null) {
        \\  nums.push(cur[0] + "@" + cur.index);
        \\}
        \\
        \\// Multiline & dotAll
        \\const ml = /^line\d$/m;
        \\const dotNoS = /a.b/;
        \\const dotS = /a.b/s;
        \\
        \\// Greedy vs lazy & {m,n}
        \\const greedy = /<.+>/.exec("<a><b>")[0];
        \\const lazy = /<.+?>/.exec("<a><b>")[0];
        \\const exact = /^a{2,4}$/;
        \\const lazyRange = /a{2,4}?/.exec("aaaaa")[0];
        \\
        \\// Alternation, negated case-insensitive class, word boundaries, escapes
        \\const alt = /^(?:cat|dog|bird)$/;
        \\const negI = /^[^a]+$/i;
        \\const wb = /\bfoo\b/;
        \\const esc = /^\x41\t\n\D\W\S$/;
        \\
        \\// Zero-width loop safety
        \\const zw = /(a*)*/.exec("aaa")[0];
        \\
        \\m1[0] === "port = 8080" &&
        \\m1[1] === "port" &&
        \\m1[2] === "8080" &&
        \\m1[3] === undefined &&
        \\m1.index === 2 &&
        \\m1.input === "  port = 8080  " &&
        \\m2[1] === "host" &&
        \\m2[2] === "443" &&
        \\m2[3] === "tls" &&
        \\nums.join(",") === "10@1,200@4,3@8" &&
        \\g.lastIndex === 0 &&
        \\ml.test("first\nline2\nlast") &&
        \\!dotNoS.test("a\nb") &&
        \\dotS.test("a\nb") &&
        \\greedy === "<a><b>" &&
        \\lazy === "<a>" &&
        \\exact.test("aa") &&
        \\exact.test("aaaa") &&
        \\!exact.test("a") &&
        \\!exact.test("aaaaa") &&
        \\lazyRange === "aa" &&
        \\alt.test("dog") &&
        \\!alt.test("fish") &&
        \\negI.test("xyz") &&
        \\!negI.test("xAz") &&
        \\wb.test("say foo bar") &&
        \\!wb.test("foobar") &&
        \\esc.test("A\t\nZ!#") &&
        \\zw === "aaa"
    );
    try testing.expect(ok == .bool_val and ok.bool_val);
}

test "String.prototype match, replace, and split with RegExp" {
    var eng = try js.Engine.init(testing.allocator, .{});
    defer eng.deinit();

    const ok = try eng.eval(
        \\const mSingle = "id=42".match(/(\w+)=(\d+)/);
        \\const mGlobal = "a1 b22 c333".match(/\d+/g);
        \\const mNone = "abc".match(/\d+/g);
        \\
        \\const r1 = "foo-12 bar-34".replace(/(\w+)-(\d+)/, "$2:$1");
        \\const r2 = "foo-12 bar-34".replace(/(\w+)-(\d+)/g, "[$&=>$2/$1/$$]");
        \\const r3 = "a1b2c3".replace(/\d/g, (m, off) => String(Number(m) * 10 + off));
        \\
        \\const s1 = "one, two;  three ,four".split(/\s*[,;]\s*/);
        \\const s2 = "a1b2c".split(/(\d)/);
        \\const s3 = "a,b,c,d".split(/,/, 2);
        \\
        \\mSingle[0] === "id=42" &&
        \\mSingle[1] === "id" &&
        \\mSingle[2] === "42" &&
        \\mSingle.index === 0 &&
        \\mGlobal.join("|") === "1|22|333" &&
        \\mNone === null &&
        \\r1 === "12:foo bar-34" &&
        \\r2 === "[foo-12=>12/foo/$] [bar-34=>34/bar/$]" &&
        \\r3 === "a11b23c35" &&
        \\s1.join("|") === "one|two|three|four" &&
        \\s2.join("|") === "a|1|b|2|c" &&
        \\s3.join("|") === "a|b"
    );
    try testing.expect(ok == .bool_val and ok.bool_val);
}

test "RegExp invalid syntax and adversarial step budget enforcement" {
    // Invalid syntax and flags throw SyntaxError in JS.
    {
        var eng = try js.Engine.init(testing.allocator, .{});
        defer eng.deinit();
        const ok = try eng.eval(
            \\function catchesSyntax(fn) {
            \\  try { fn(); return false; } catch (e) { return e.name === "SyntaxError"; }
            \\}
            \\catchesSyntax(() => new RegExp("[unclosed")) &&
            \\catchesSyntax(() => new RegExp("(abc")) &&
            \\catchesSyntax(() => new RegExp("*bad")) &&
            \\catchesSyntax(() => new RegExp("a{5,2}")) &&
            \\catchesSyntax(() => new RegExp("abc", "z")) &&
            \\catchesSyntax(() => new RegExp("abc", "gg")) &&
            \\catchesSyntax(() => new RegExp("a{100000}"))
        );
        try testing.expect(ok == .bool_val and ok.bool_val);
    }

    // Direct engine budget enforcement on catastrophic backtracking pattern.
    {
        var compiled = try js.regexp.compile(testing.allocator, "(a+)+$", "");
        defer compiled.deinit(testing.allocator);
        try testing.expectError(
            error.RegExpBudgetExceeded,
            js.regexp.exec(testing.allocator, &compiled, "aaaaaaaaaaaaaaaaaaaaaaaaaaaa!", 0, .{
                .max_steps = 5_000,
                .max_backtrack_depth = 256,
            }),
        );
    }

    // JS VM budget enforcement is fail-closed and non-catchable.
    {
        var eng = try js.Engine.init(testing.allocator, .{
            .regexp = .{ .max_steps = 5_000, .max_backtrack_depth = 256 },
        });
        defer eng.deinit();
        try testing.expectError(
            error.RegExpBudgetExceeded,
            eng.eval(
                \\try {
                \\  /(a+)+$/.test("aaaaaaaaaaaaaaaaaaaaaaaaaaaa!");
                \\} catch (e) {
                \\  "should-not-catch";
                \\}
            ),
        );
    }
}

fn regexpOomWorkload(allocator: std.mem.Allocator) anyerror!void {
    var compiled = try js.regexp.compile(allocator, "^([a-z]+)-(\\d{1,3}|foo)$", "i");
    defer compiled.deinit(allocator);
    const m = try js.regexp.exec(allocator, &compiled, "Bar-42", 0, .{});
    try testing.expect(m != null);

    var eng = try js.Engine.init(allocator, .{});
    defer eng.deinit();
    const res = try eng.eval(
        \\const r = /(\w+)=(\d+)/g;
        \\"x=1 y=2".replace(r, "$2:$1").split(/\s+/).join(",");
    );
    try testing.expect(res == .string);
    try testing.expectEqualStrings("1:x,2:y", res.string.bytes);
}

test "RegExp FailingAllocator OOM sweep has zero leaks" {
    try testing.checkAllAllocationFailures(testing.allocator, regexpOomWorkload, .{});
}
