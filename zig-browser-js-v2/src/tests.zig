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

test "JSON.parse and JSON.stringify RFC 8259 compliance, reviver/replacer/space, circular refs, and budgets" {
    var eng = try js.Engine.init(testing.allocator, .{
        .max_json_depth = 8,
        .max_json_bytes = 256,
    });
    defer eng.deinit();

    const ok = try eng.eval(
        \\function catches(name, fn) {
        \\  try { fn(); return false; } catch (e) { return e.name === name; }
        \\}
        \\
        \\// Valid RFC 8259 parsing + surrogate pair + escapes
        \\const parsed = JSON.parse('{"a":1,"b":-2.5e2,"c":[true,false,null],"s":"hi\\n\\t\\"\\\\\\u0041\\uD83D\\uDE00"}');
        \\const parseOk =
        \\  parsed.a === 1 &&
        \\  parsed.b === -250 &&
        \\  parsed.c.length === 3 &&
        \\  parsed.c[0] === true &&
        \\  parsed.c[1] === false &&
        \\  parsed.c[2] === null &&
        \\  parsed.s === "hi\n\t\"\\A\u{1F600}";
        \\
        \\// Strict RFC 8259 rejections
        \\const strictRejectOk =
        \\  catches("SyntaxError", () => JSON.parse("01")) &&
        \\  catches("SyntaxError", () => JSON.parse("-01")) &&
        \\  catches("SyntaxError", () => JSON.parse("1.")) &&
        \\  catches("SyntaxError", () => JSON.parse(".5")) &&
        \\  catches("SyntaxError", () => JSON.parse("+1")) &&
        \\  catches("SyntaxError", () => JSON.parse('{"a":1,}')) &&
        \\  catches("SyntaxError", () => JSON.parse("[1,2] extra")) &&
        \\  catches("SyntaxError", () => JSON.parse('"line1\nline2"')) &&
        \\  catches("SyntaxError", () => JSON.parse('"\\x41"'));
        \\
        \\// Reviver
        \\const revived = JSON.parse('{"keep":2,"drop":3,"nested":{"v":4}}', (k, v) => {
        \\  if (k === "drop") return undefined;
        \\  if (typeof v === "number") return v * 10;
        \\  return v;
        \\});
        \\const reviverOk =
        \\  revived.keep === 20 &&
        \\  !Object.hasOwn(revived, "drop") &&
        \\  revived.nested.v === 40;
        \\
        \\// Stringify basics, toJSON, replacer fn, replacer array, space indent
        \\const custom = { toJSON() { return { ok: true, n: 7 }; } };
        \\const sBasic = JSON.stringify({ a: 1, b: undefined, c: [1, undefined, NaN, Infinity], d: custom });
        \\const sReplacerFn = JSON.stringify({ a: 1, b: 2, secret: 9 }, (k, v) => k === "secret" ? undefined : v);
        \\const sReplacerArr = JSON.stringify({ a: 1, b: 2, c: 3 }, ["c", "a"]);
        \\const sPretty = JSON.stringify({ x: [1, 2], empty: {} }, null, 2);
        \\const stringifyOk =
        \\  sBasic === '{"a":1,"c":[1,null,null,null],"d":{"ok":true,"n":7}}' &&
        \\  sReplacerFn === '{"a":1,"b":2}' &&
        \\  sReplacerArr === '{"c":3,"a":1}' &&
        \\  sPretty === '{\n  "x": [\n    1,\n    2\n  ],\n  "empty": {}\n}';
        \\
        \\// Circular reference fail-closed TypeError
        \\const cycObj = { name: "loop" };
        \\cycObj.self = cycObj;
        \\const cycArr = [1];
        \\cycArr.push(cycArr);
        \\const circularOk =
        \\  catches("TypeError", () => JSON.stringify(cycObj)) &&
        \\  catches("TypeError", () => JSON.stringify(cycArr));
        \\
        \\// Depth & output size budgets
        \\const deepJson = "[[[[[[[[[1]]]]]]]]]";
        \\const deepObj = { a: { a: { a: { a: { a: { a: { a: { a: { a: 1 } } } } } } } } };
        \\const bigStr = "x".repeat(300);
        \\const budgetOk =
        \\  catches("RangeError", () => JSON.parse(deepJson)) &&
        \\  catches("RangeError", () => JSON.parse('"' + bigStr + '"')) &&
        \\  catches("RangeError", () => JSON.stringify(deepObj)) &&
        \\  catches("RangeError", () => JSON.stringify(bigStr));
        \\
        \\parseOk && strictRejectOk && reviverOk && stringifyOk && circularOk && budgetOk;
    );
    try testing.expect(ok == .bool_val and ok.bool_val);
}

test "Object statics: entries, fromEntries, assign, hasOwn, freeze, isFrozen" {
    var eng = try js.Engine.init(testing.allocator, .{});
    defer eng.deinit();

    const ok = try eng.eval(
        \\function catches(name, fn) {
        \\  try { fn(); return false; } catch (e) { return e.name === name; }
        \\}
        \\
        \\const base = { inherited: 1 };
        \\const child = Object.create(base);
        \\child.own = 2;
        \\const hasOwnOk =
        \\  Object.hasOwn(child, "own") === true &&
        \\  Object.hasOwn(child, "inherited") === false &&
        \\  Object.hasOwn(child, "missing") === false &&
        \\  Object.hasOwn([10, 20], "1") === true &&
        \\  Object.hasOwn([10, 20], "5") === false;
        \\
        \\const fromArr = Object.fromEntries([["x", 10], ["y", 20]]);
        \\const fromParams = Object.fromEntries(new URLSearchParams("a=1&b=two"));
        \\const entriesRoundtrip = Object.entries(fromArr).map(p => p[0] + ":" + p[1]).join(",");
        \\const assigned = Object.assign({ k: 0 }, fromArr, { y: 99 });
        \\const entriesOk =
        \\  fromArr.x === 10 && fromArr.y === 20 &&
        \\  fromParams.a === "1" && fromParams.b === "two" &&
        \\  entriesRoundtrip === "x:10,y:20" &&
        \\  assigned.k === 0 && assigned.x === 10 && assigned.y === 99;
        \\
        \\const obj = { a: 1 };
        \\const beforeFreeze = Object.isFrozen(obj);
        \\const returned = Object.freeze(obj);
        \\obj.a = 2;
        \\obj.b = 3;
        \\delete obj.a;
        \\const arr = Object.freeze([1, 2, 3]);
        \\arr[0] = 99;
        \\const freezeOk =
        \\  beforeFreeze === false &&
        \\  returned === obj &&
        \\  Object.isFrozen(obj) === true &&
        \\  obj.a === 1 &&
        \\  !Object.hasOwn(obj, "b") &&
        \\  Object.isFrozen(arr) === true &&
        \\  arr[0] === 1 &&
        \\  catches("TypeError", () => arr.push(4)) &&
        \\  catches("TypeError", () => arr.pop()) &&
        \\  catches("TypeError", () => arr.shift()) &&
        \\  catches("TypeError", () => arr.unshift(0)) &&
        \\  catches("TypeError", () => arr.splice(0, 1)) &&
        \\  catches("TypeError", () => arr.sort()) &&
        \\  Object.isFrozen(42) === true &&
        \\  Object.isFrozen("hi") === true;
        \\
        \\hasOwnOk && entriesOk && freezeOk;
    );
    try testing.expect(ok == .bool_val and ok.bool_val);
}

test "Array.prototype and String.prototype real-web methods" {
    var eng = try js.Engine.init(testing.allocator, .{});
    defer eng.deinit();

    const ok = try eng.eval(
        \\function catches(name, fn) {
        \\  try { fn(); return false; } catch (e) { return e.name === name; }
        \\}
        \\
        \\// Array.prototype
        \\const f1 = [1, [2, 3], [4, [5]]].flat();
        \\const f2 = [1, [2, [3, [4]]]].flat(2);
        \\const fInf = [1, [2, [3, [4]]]].flat(Infinity);
        \\const f0 = [1, [2]].flat(0);
        \\const fm = [1, 2, 3].flatMap(x => [x, x * 10]);
        \\const fi1 = [10, 20, 30, 20].findIndex(x => x === 20);
        \\const fi2 = [10, 20].findIndex(x => x > 100);
        \\const rr1 = ["a", "b", "c"].reduceRight((acc, v) => acc + v);
        \\const rr2 = [1, 2, 3].reduceRight((acc, v) => acc + ":" + v, "S");
        \\const atArr = [10, 20, 30];
        \\const arrayOk =
        \\  JSON.stringify(f1) === "[1,2,3,4,[5]]" &&
        \\  JSON.stringify(f2) === "[1,2,3,[4]]" &&
        \\  JSON.stringify(fInf) === "[1,2,3,4]" &&
        \\  JSON.stringify(f0) === "[1,[2]]" &&
        \\  JSON.stringify(fm) === "[1,10,2,20,3,30]" &&
        \\  fi1 === 1 && fi2 === -1 &&
        \\  rr1 === "cba" && rr2 === "S:3:2:1" &&
        \\  catches("TypeError", () => [].reduceRight((a, b) => a + b)) &&
        \\  atArr.at(0) === 10 && atArr.at(-1) === 30 && atArr.at(-3) === 10 && atArr.at(5) === undefined && atArr.at(-4) === undefined;
        \\
        \\// String.prototype
        \\const s = "hello";
        \\const strOk =
        \\  s.at(0) === "h" && s.at(-1) === "o" && s.at(10) === undefined && s.at(-10) === undefined &&
        \\  "5".padStart(3, "0") === "005" &&
        \\  "abc".padStart(6, "12") === "121abc" &&
        \\  "abc".padStart(2, "0") === "abc" &&
        \\  "5".padEnd(3, "0") === "500" &&
        \\  "abc".padEnd(6, "12") === "abc121" &&
        \\  "ab".repeat(3) === "ababab" &&
        \\  "ab".repeat(0) === "" &&
        \\  catches("RangeError", () => "ab".repeat(-1)) &&
        \\  "abcdef".substring(1, 4) === "bcd" &&
        \\  "abcdef".substring(4, 1) === "bcd" &&
        \\  "abcdef".substring(-2, 3) === "abc" &&
        \\  "a-b-c-b".replaceAll("b", "X") === "a-X-c-X" &&
        \\  "ab".replaceAll("", "-") === "-a-b-" &&
        \\  "a1b2c3".replaceAll(/\d/g, "#") === "a#b#c#" &&
        \\  catches("TypeError", () => "a1b2".replaceAll(/\d/, "#")) &&
        \\  "  \t\nhi  \n".trimStart() === "hi  \n" &&
        \\  "  \t\nhi  \n".trimEnd() === "  \t\nhi";
        \\
        \\arrayOk && strOk;
    );
    try testing.expect(ok == .bool_val and ok.bool_val);
}

test "URL and URLSearchParams parsing, relative resolution, live sync, and iteration" {
    var eng = try js.Engine.init(testing.allocator, .{});
    defer eng.deinit();

    const ok = try eng.eval(
        \\function catches(name, fn) {
        \\  try { fn(); return false; } catch (e) { return e.name === name; }
        \\}
        \\
        \\const u = new URL("https://Example.COM:443/a/b/../c?x=1&y=hello+world#sec");
        \\const basicOk =
        \\  (u instanceof URL) &&
        \\  u.protocol === "https:" &&
        \\  u.hostname === "example.com" &&
        \\  u.port === "" &&
        \\  u.host === "example.com" &&
        \\  u.origin === "https://example.com" &&
        \\  u.pathname === "/a/c" &&
        \\  u.search === "?x=1&y=hello+world" &&
        \\  u.hash === "#sec" &&
        \\  u.href === "https://example.com/a/c?x=1&y=hello+world#sec" &&
        \\  u.toString() === u.href &&
        \\  JSON.stringify(u) === '"' + u.href + '"';
        \\
        \\// Relative resolution & non-default port
        \\const rel = new URL("../api/v2?q=test#top", "http://localhost:8080/app/page.html");
        \\const relOk =
        \\  rel.origin === "http://localhost:8080" &&
        \\  rel.host === "localhost:8080" &&
        \\  rel.port === "8080" &&
        \\  rel.pathname === "/api/v2" &&
        \\  rel.search === "?q=test" &&
        \\  rel.hash === "#top";
        \\
        \\// Live searchParams <-> URL synchronization
        \\const sp = u.searchParams;
        \\const liveBefore = (sp instanceof URLSearchParams) && sp.get("y") === "hello world" && sp.size === 2;
        \\sp.append("x", "2");
        \\sp.set("z", "a b");
        \\const liveAfterMut =
        \\  sp.getAll("x").join(",") === "1,2" &&
        \\  u.search === "?x=1&y=hello+world&x=2&z=a+b" &&
        \\  u.href === "https://example.com/a/c?x=1&y=hello+world&x=2&z=a+b#sec";
        \\u.search = "?fresh=yes";
        \\u.hash = "newfrag";
        \\u.pathname = "docs/index.html";
        \\const liveAfterSet =
        \\  sp.get("fresh") === "yes" &&
        \\  sp.size === 1 &&
        \\  u.hash === "#newfrag" &&
        \\  u.pathname === "/docs/index.html";
        \\
        \\// Standalone URLSearchParams constructors & methods
        \\const p1 = new URLSearchParams([["b", "2"], ["a", "1"], ["b", "3"]]);
        \\p1.sort();
        \\const pairs = [];
        \\for (const kv of p1) {
        \\  pairs.push(kv[0] + "=" + kv[1]);
        \\}
        \\const visited = [];
        \\p1.forEach((v, k) => visited.push(k + ":" + v));
        \\p1.delete("b", "2");
        \\const pObj = new URLSearchParams({ k1: "v1", k2: "v 2" });
        \\const paramsOk =
        \\  pairs.join("&") === "a=1&b=2&b=3" &&
        \\  visited.join(",") === "a:1,b:2,b:3" &&
        \\  p1.has("b", "3") === true &&
        \\  p1.has("b", "2") === false &&
        \\  p1.toString() === "a=1&b=3" &&
        \\  pObj.toString() === "k1=v1&k2=v+2" &&
        \\  pObj.keys().join(",") === "k1,k2" &&
        \\  pObj.values().join(",") === "v1,v 2" &&
        \\  pObj.entries().length === 2;
        \\
        \\const invalidOk =
        \\  catches("TypeError", () => new URL("not a valid url")) &&
        \\  catches("TypeError", () => new URL("/rel", "also-invalid"));
        \\
        \\basicOk && relOk && liveBefore && liveAfterMut && liveAfterSet && paramsOk && invalidOk;
    );
    try testing.expect(ok == .bool_val and ok.bool_val);
}

test "Date.now deterministic virtual clock hook" {
    var eng = try js.Engine.init(testing.allocator, .{
        .initial_now_ms = 1_700_000_000_000,
    });
    defer eng.deinit();

    try testing.expectEqual(@as(i64, 1_700_000_000_000), eng.nowMs());
    const t0 = try eng.eval("Date.now()");
    try testing.expect(t0 == .number and t0.number == 1_700_000_000_000.0);

    eng.advanceNowMs(5_500);
    try testing.expectEqual(@as(i64, 1_700_000_005_500), eng.nowMs());
    const t1 = try eng.eval("Date.now()");
    try testing.expect(t1 == .number and t1.number == 1_700_000_005_500.0);

    eng.setNowMs(42);
    try testing.expectEqual(@as(i64, 42), eng.nowMs());
    const t2 = try eng.eval("Date.now()");
    try testing.expect(t2 == .number and t2.number == 42.0);
}

fn stdlibJsonOomWorkload(allocator: std.mem.Allocator) anyerror!void {
    var eng = try js.Engine.init(allocator, .{});
    defer eng.deinit();
    const res = try eng.eval(
        \\const obj = JSON.parse('{"a":[1,2],"s":"ok\\u0021"}');
        \\JSON.stringify(obj, ["a", "s"], 2);
    );
    try testing.expect(res == .string);
}

test "JSON FailingAllocator OOM sweep has zero leaks" {
    try testing.checkAllAllocationFailures(testing.allocator, stdlibJsonOomWorkload, .{});
}

fn stdlibUrlOomWorkload(allocator: std.mem.Allocator) anyerror!void {
    var eng = try js.Engine.init(allocator, .{});
    defer eng.deinit();
    const res = try eng.eval(
        \\const u = new URL("../x?a=1&b=hi+there#h", "https://example.com/dir/page");
        \\u.searchParams.append("c", "3");
        \\u.searchParams.sort();
        \\u.href;
    );
    try testing.expect(res == .string);
    try testing.expectEqualStrings("https://example.com/x?a=1&b=hi+there&c=3#h", res.string.bytes);
}

test "URL and URLSearchParams FailingAllocator OOM sweep has zero leaks" {
    try testing.checkAllAllocationFailures(testing.allocator, stdlibUrlOomWorkload, .{});
}

fn stdlibCollectionsOomWorkload(allocator: std.mem.Allocator) anyerror!void {
    var eng = try js.Engine.init(allocator, .{});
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

test "Map and Set SameValueZero, iterables, keys/values/entries, and bounded capacity" {
    var eng = try js.Engine.init(testing.allocator, .{});
    defer eng.deinit();

    const ok = try eng.eval(
        \\function catches(name, fn) {
        \\  try { fn(); return false; } catch (e) { return e.name === name; }
        \\}
        \\
        \\// Map SameValueZero: NaN equals NaN, -0 equals +0, object identity distinct
        \\const objA = { id: 1 };
        \\const objB = { id: 1 };
        \\const m = new Map([[NaN, "nan1"], [-0, "zero1"], [objA, "a"]]);
        \\m.set(NaN, "nan2").set(0, "zero2").set(objB, "b");
        \\const svzOk =
        \\  m.size === 4 &&
        \\  m.get(NaN) === "nan2" &&
        \\  m.has(NaN) === true &&
        \\  m.get(0) === "zero2" &&
        \\  m.get(-0) === "zero2" &&
        \\  m.get(objA) === "a" &&
        \\  m.get(objB) === "b";
        \\
        \\// Insertion order preserved on update, moved to end on delete + re-insert
        \\const order = new Map([["a", 1], ["b", 2], ["c", 3]]);
        \\order.set("b", 20);
        \\order.delete("a");
        \\order.set("a", 10);
        \\const spreadPairs = [...order].map(p => p[0] + ":" + p[1]).join(",");
        \\const feAcc = [];
        \\const ctx = { tag: "M" };
        \\order.forEach(function(v, k) { feAcc.push(this.tag + ":" + k + "=" + v); }, ctx);
        \\const cloneMap = new Map(order);
        \\const fromUsp = new Map(new URLSearchParams("x=1&y=2"));
        \\const emptyNull = new Map(null);
        \\const orderOk =
        \\  spreadPairs === "b:20,c:3,a:10" &&
        \\  order.keys().join(",") === "b,c,a" &&
        \\  order.values().join(",") === "20,3,10" &&
        \\  order.entries().map(e => e[0]).join(",") === "b,c,a" &&
        \\  feAcc.join("|") === "M:b=20|M:c=3|M:a=10" &&
        \\  cloneMap.size === 3 &&
        \\  cloneMap.get("b") === 20 &&
        \\  fromUsp.get("y") === "2" &&
        \\  emptyNull.size === 0;
        \\
        \\// Set SameValueZero, keys/values/entries, string & Set iterables
        \\const s = new Set([NaN, NaN, -0, +0, "x", "x"]);
        \\const fromStr = new Set("abca");
        \\const cloneSet = new Set(fromStr);
        \\const setFe = [];
        \\fromStr.forEach(function(v, k) { setFe.push(this.p + v + k); }, { p: "!" });
        \\const setOk =
        \\  s.size === 3 &&
        \\  s.has(NaN) === true &&
        \\  s.has(0) === true &&
        \\  fromStr.size === 3 &&
        \\  fromStr.keys().join("") === "abc" &&
        \\  fromStr.values().join("") === "abc" &&
        \\  fromStr.entries().map(e => e[0] + ":" + e[1]).join(",") === "a:a,b:b,c:c" &&
        \\  [...cloneSet].join("") === "abc" &&
        \\  setFe.join(",") === "!aa,!bb,!cc";
        \\
        \\// Invalid constructor arguments throw TypeError
        \\const errOk =
        \\  catches("TypeError", () => new Map(123)) &&
        \\  catches("TypeError", () => new Map([42])) &&
        \\  catches("TypeError", () => new Set(123));
        \\
        \\svzOk && orderOk && setOk && errOk;
    );
    try testing.expect(ok == .bool_val and ok.bool_val);

    // Bounded max_collection_entries enforcement for Map and Set
    var bounded = try js.Engine.init(testing.allocator, .{ .max_collection_entries = 3 });
    defer bounded.deinit();

    const cap_ok = try bounded.eval(
        \\function catches(name, fn) {
        \\  try { fn(); return false; } catch (e) { return e.name === name; }
        \\}
        \\const m = new Map([["a", 1], ["b", 2], ["c", 3]]);
        \\// Updating existing key stays within cap
        \\m.set("b", 22);
        \\const mapCap = m.size === 3 && m.get("b") === 22 && catches("RangeError", () => m.set("d", 4));
        \\const mapCtorCap = catches("RangeError", () => new Map([["1", 1], ["2", 2], ["3", 3], ["4", 4]]));
        \\
        \\const s = new Set([1, 2, 3]);
        \\s.add(2); // duplicate stays within cap
        \\const setCap = s.size === 3 && catches("RangeError", () => s.add(4));
        \\const setCtorCap = catches("RangeError", () => new Set([1, 2, 3, 4]));
        \\mapCap && mapCtorCap && setCap && setCtorCap;
    );
    try testing.expect(cap_ok == .bool_val and cap_ok.bool_val);
}

test "Promise adoption, finally pass-through, all/allSettled/race, and unhandled rejections" {
    var eng = try js.Engine.init(testing.allocator, .{});
    defer eng.deinit();

    _ = try eng.eval(
        \\let log = [];
        \\
        \\// 1. Executor adoption + idempotency
        \\let resolveInner;
        \\const inner = new Promise((res) => { resolveInner = res; });
        \\const outer = new Promise((res, rej) => {
        \\  res(inner);
        \\  rej("ignored-after-resolve");
        \\});
        \\outer.then(v => log.push("adopt:" + v));
        \\resolveInner("ok42");
        \\
        \\// 2. .finally() receives 0 args, preserves fulfillment & rejection, and overrides on throw
        \\let finFulArgs = -1;
        \\Promise.resolve("orig-val")
        \\  .finally(function() { finFulArgs = 0; return "ignored"; })
        \\  .then(v => log.push("fin-ful:" + v + ":" + finFulArgs));
        \\
        \\Promise.reject("orig-err")
        \\  .finally(() => "ignored-on-reject")
        \\  .catch(e => log.push("fin-rej:" + e));
        \\
        \\Promise.resolve("ok")
        \\  .finally(() => { throw new Error("fin-boom"); })
        \\  .catch(e => log.push("fin-throw:" + e.message));
        \\
        \\// 3. Promise.all with pending promises settling out of order preserves index order
        \\let r1, r2;
        \\const p1 = new Promise(r => { r1 = r; });
        \\const p2 = new Promise(r => { r2 = r; });
        \\Promise.all([p1, "imm", p2]).then(arr => log.push("all:" + arr.join(",")));
        \\r2("second");
        \\r1("first");
        \\
        \\Promise.all([]).then(arr => log.push("all-empty:" + arr.length));
        \\Promise.all(123).catch(e => log.push("all-bad:" + e.name));
        \\
        \\// 4. Promise.allSettled
        \\let sFul, sRej;
        \\const ps1 = new Promise(r => { sFul = r; });
        \\const ps2 = new Promise((_, j) => { sRej = j; });
        \\Promise.allSettled([ps1, ps2, 99]).then(res => {
        \\  log.push("settled:" + res.map(x => x.status + "=" + (x.status === "fulfilled" ? x.value : x.reason)).join("|"));
        \\});
        \\sRej("nope");
        \\sFul("yep");
        \\
        \\// 5. Promise.race (fulfill wins, reject wins, empty stays pending)
        \\let raceA, raceB;
        \\const ra = new Promise(r => { raceA = r; });
        \\const rb = new Promise(r => { raceB = r; });
        \\Promise.race([ra, rb]).then(v => log.push("race-ok:" + v));
        \\raceB("fast");
        \\raceA("slow");
        \\
        \\let rRej;
        \\const rr = new Promise((_, j) => { rRej = j; });
        \\const never = new Promise(() => {});
        \\Promise.race([never, rr]).catch(e => log.push("race-rej:" + e));
        \\rRej("err-first");
        \\
        \\let emptyRaceSettled = false;
        \\Promise.race([]).then(() => { emptyRaceSettled = true; }, () => { emptyRaceSettled = true; });
        \\
        \\// 6. Handled vs unhandled rejections
        \\const handledP = Promise.reject("was-handled");
        \\handledP.catch(() => {});
        \\Promise.reject("unhandled-reason");
    );

    try eng.drainMicrotasks();

    const summary = try eng.eval(
        \\const map = {};
        \\for (const item of log) map[item] = true;
        \\const ok =
        \\  map["adopt:ok42"] === true &&
        \\  map["fin-ful:orig-val:0"] === true &&
        \\  map["fin-rej:orig-err"] === true &&
        \\  map["fin-throw:fin-boom"] === true &&
        \\  map["all:first,imm,second"] === true &&
        \\  map["all-empty:0"] === true &&
        \\  map["all-bad:TypeError"] === true &&
        \\  map["settled:fulfilled=yep|rejected=nope|fulfilled=99"] === true &&
        \\  map["race-ok:fast"] === true &&
        \\  map["race-rej:err-first"] === true &&
        \\  emptyRaceSettled === false;
        \\ok;
    );
    try testing.expect(summary == .bool_val and summary.bool_val);

    // Exactly 1 unhandled rejection ("unhandled-reason")
    const unhandled = eng.unhandledRejections();
    try testing.expectEqual(@as(usize, 1), unhandled.len);
    try testing.expect(unhandled[0] == .string);
    try testing.expectEqualStrings("unhandled-reason", unhandled[0].string.bytes);
    eng.clearUnhandledRejections();
    try testing.expectEqual(@as(usize, 0), eng.unhandledRejections().len);
}

test "Promise hostile microtask depth, cycle detection, and unhandled rejection cap" {
    // 1. Hostile infinite microtask chain fails closed via max_microtask_depth
    {
        var eng = try js.Engine.init(testing.allocator, .{
            .max_microtasks = 512,
            .max_microtask_depth = 8,
        });
        defer eng.deinit();

        _ = try eng.eval(
            \\function spin() {
            \\  return Promise.resolve().then(spin);
            \\}
            \\spin();
        );
        try testing.expectError(error.MicrotaskLimitExceeded, eng.drainMicrotasks());
        // Queue was cleanly reset so subsequent drains succeed.
        try eng.drainMicrotasks();
    }

    // 2. Self-resolution cycle rejects with TypeError
    {
        var eng = try js.Engine.init(testing.allocator, .{});
        defer eng.deinit();

        _ = try eng.eval(
            \\let cycleErr = "";
            \\let p;
            \\p = Promise.resolve().then(() => p);
            \\p.catch(e => { cycleErr = e.name; });
        );
        try eng.drainMicrotasks();
        const res = try eng.eval("cycleErr");
        try testing.expect(res == .string);
        try testing.expectEqualStrings("TypeError", res.string.bytes);
    }

    // 3. Unhandled rejections list is strictly capped by max_unhandled_rejections
    {
        var eng = try js.Engine.init(testing.allocator, .{ .max_unhandled_rejections = 3 });
        defer eng.deinit();

        _ = try eng.eval(
            \\for (let i = 0; i < 10; i++) Promise.reject("r" + i);
        );
        try eng.drainMicrotasks();
        try testing.expectEqual(@as(usize, 3), eng.unhandledRejections().len);
    }
}

test "ES6+ Array.prototype.findLast/findLastIndex and Object.entries on arrays" {
    var eng = try js.Engine.init(testing.allocator, .{});
    defer eng.deinit();

    const ok = try eng.eval(
        \\function catches(name, fn) {
        \\  try { fn(); return false; } catch (e) { return e.name === name; }
        \\}
        \\const nums = [5, 12, 50, 130, 44];
        \\const ctx = { min: 45 };
        \\const lastVal = nums.findLast(function(x) { return x > this.min; }, ctx);
        \\const lastIdx = nums.findLastIndex(function(x) { return x > this.min; }, ctx);
        \\const noneVal = nums.findLast(x => x > 999);
        \\const noneIdx = nums.findLastIndex(x => x > 999);
        \\
        \\const arrEntries = Object.entries(["a", "b"]).map(p => p[0] + ":" + p[1]).join(",");
        \\const objMerged = Object.assign({ a: 1 }, null, undefined, { b: 2 }, { a: 3, c: 4 });
        \\const fromMap = Object.fromEntries(new Map([["k1", 10], ["k2", 20]]));
        \\
        \\lastVal === 130 &&
        \\  lastIdx === 3 &&
        \\  noneVal === undefined &&
        \\  noneIdx === -1 &&
        \\  catches("TypeError", () => nums.findLast(123)) &&
        \\  catches("TypeError", () => nums.findLastIndex(null)) &&
        \\  arrEntries === "0:a,1:b" &&
        \\  objMerged.a === 3 && objMerged.b === 2 && objMerged.c === 4 &&
        \\  fromMap.k1 === 10 && fromMap.k2 === 20;
    );
    try testing.expect(ok == .bool_val and ok.bool_val);
}

fn collectionsAndPromisesOomWorkload(allocator: std.mem.Allocator) anyerror!void {
    var eng = try js.Engine.init(allocator, .{});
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

test "ES6+ class declarations, expressions, extends, super, accessors, and instanceof" {
    var eng = try js.Engine.init(testing.allocator, .{});
    defer eng.deinit();

    const ok = try eng.eval(
        \\function catches(name, fn) {
        \\  try { fn(); return false; } catch (e) { return e.name === name; }
        \\}
        \\
        \\class Animal {
        \\  constructor(name, legs) {
        \\    this._name = name;
        \\    this.legs = legs || 4;
        \\  }
        \\  get name() { return this._name; }
        \\  set name(v) { this._name = v + "!"; }
        \\  speak() { return this._name + ":sound"; }
        \\  tag() { return "animal"; }
        \\  get(k) { return "method:" + k; }
        \\  static kind() { return "Animal"; }
        \\  static get version() { return this._ver || 1; }
        \\  static set version(v) { this._ver = v; }
        \\}
        \\
        \\class Dog extends Animal {
        \\  constructor(...args) {
        \\    super(...args);
        \\    this.breed = "hound";
        \\  }
        \\  speak() {
        \\    const m = "speak";
        \\    return super.speak() + "|bark|" + super[m]();
        \\  }
        \\  parentName() { return super.name; }
        \\  static kind() { return super.kind() + ">Dog"; }
        \\}
        \\
        \\// Default derived constructor forwards arguments via super(...args)
        \\class Puppy extends Dog {}
        \\
        \\// Class expressions (named and anonymous)
        \\const Anon = class extends Animal {
        \\  speak() { return "anon:" + super.speak(); }
        \\};
        \\const NamedExpr = class Inner extends Animal {
        \\  who() { return typeof Inner === "function"; }
        \\};
        \\
        \\// Extending built-in Error
        \\class CustomError extends Error {
        \\  constructor(msg, code) {
        \\    super(msg);
        \\    this.code = code;
        \\  }
        \\}
        \\
        \\const d = new Dog("Rex", 4);
        \\const p = new Puppy("Tiny", 4);
        \\const a = new Anon("Ghost", 0);
        \\const n = new NamedExpr("Named", 2);
        \\const ce = new CustomError("boom", 42);
        \\
        \\const beforeRename = d.name;
        \\d.name = "Max";
        \\const afterRename = d.name;
        \\
        \\const v0 = Animal.version;
        \\Animal.version = 7;
        \\const v1 = Animal.version;
        \\
        \\beforeRename === "Rex" &&
        \\  afterRename === "Max!" &&
        \\  d.speak() === "Max!:sound|bark|Max!:sound" &&
        \\  d.parentName() === "Max!" &&
        \\  d.get("x") === "method:x" &&
        \\  Dog.kind() === "Animal>Dog" &&
        \\  Puppy.kind() === "Animal>Dog" &&
        \\  v0 === 1 && v1 === 7 &&
        \\  p.name === "Tiny" && p.legs === 4 && p.breed === "hound" &&
        \\  a.speak() === "anon:Ghost:sound" &&
        \\  n.who() === true &&
        \\  (d instanceof Dog) &&
        \\  (d instanceof Animal) &&
        \\  (d instanceof Object) &&
        \\  !(d instanceof Puppy) &&
        \\  (p instanceof Puppy) &&
        \\  (p instanceof Dog) &&
        \\  (p instanceof Animal) &&
        \\  (ce instanceof CustomError) &&
        \\  (ce instanceof Error) &&
        \\  !(ce instanceof TypeError) &&
        \\  ce.code === 42 &&
        \\  ([] instanceof Array) &&
        \\  (new Map() instanceof Map) &&
        \\  (new Set() instanceof Set) &&
        \\  (new TypeError("t") instanceof TypeError) &&
        \\  (new TypeError("t") instanceof Error) &&
        \\  !(42 instanceof Animal) &&
        \\  !(null instanceof Object) &&
        \\  catches("TypeError", () => (d instanceof 123)) &&
        \\  typeof Inner === "undefined" &&
        \\  catches("TypeError", () => (d instanceof {}));
    );
    try testing.expect(ok == .bool_val and ok.bool_val);
}

test "Promise.any and AggregateError semantics and bounds" {
    var eng = try js.Engine.init(testing.allocator, .{});
    defer eng.deinit();

    _ = try eng.eval(
        \\let firstWin = null;
        \\let allRejOk = false;
        \\let emptyRejOk = false;
        \\let nonIterOk = false;
        \\let directAggOk = false;
        \\
        \\// Direct AggregateError constructor
        \\const ae = new AggregateError(["e1", "e2"], "failed all");
        \\directAggOk = (ae instanceof AggregateError) &&
        \\  (ae instanceof Error) &&
        \\  ae.name === "AggregateError" &&
        \\  ae.message === "failed all" &&
        \\  Array.isArray(ae.errors) &&
        \\  ae.errors.length === 2 &&
        \\  ae.errors[0] === "e1" &&
        \\  ae.errors[1] === "e2";
        \\
        \\// First fulfillment wins even when earlier promises reject
        \\Promise.any([
        \\  Promise.reject("nope1"),
        \\  Promise.resolve("winner"),
        \\  Promise.resolve("later"),
        \\]).then(v => { firstWin = v; });
        \\
        \\// All rejected -> AggregateError preserving input order
        \\Promise.any([
        \\  Promise.reject("r0"),
        \\  Promise.reject("r1"),
        \\  Promise.reject("r2"),
        \\]).catch(e => {
        \\  allRejOk = (e instanceof AggregateError) &&
        \\    (e instanceof Error) &&
        \\    e.name === "AggregateError" &&
        \\    e.errors.length === 3 &&
        \\    e.errors[0] === "r0" &&
        \\    e.errors[1] === "r1" &&
        \\    e.errors[2] === "r2";
        \\});
        \\
        \\// Empty iterable -> AggregateError with empty errors
        \\Promise.any([]).catch(e => {
        \\  emptyRejOk = (e instanceof AggregateError) &&
        \\    Array.isArray(e.errors) &&
        \\    e.errors.length === 0;
        \\});
        \\
        \\// Non-iterable -> TypeError
        \\Promise.any(123).catch(e => {
        \\  nonIterOk = (e instanceof TypeError) && e.name === "TypeError";
        \\});
    );
    try eng.drainMicrotasks();

    const ok = try eng.eval(
        \\firstWin === "winner" && allRejOk && emptyRejOk && nonIterOk && directAggOk;
    );
    try testing.expect(ok == .bool_val and ok.bool_val);
}

test "JSON.stringify replacer, space, toJSON, getters, circular, limits, and JSON.parse reviver" {
    var eng = try js.Engine.init(testing.allocator, .{});
    defer eng.deinit();

    const ok = try eng.eval(
        \\function catches(name, fn) {
        \\  try { fn(); return false; } catch (e) { return e.name === name; }
        \\}
        \\
        \\// 1. Function replacer + numeric space (capped at 10)
        \\const obj = { a: 1, b: 2, secret: "hide" };
        \\const sFn = JSON.stringify(obj, (k, v) => (k === "secret" ? undefined : (typeof v === "number" ? v * 10 : v)), 2);
        \\const sFnOk = sFn === '{\n  "a": 10,\n  "b": 20\n}';
        \\
        \\// 2. Deduplicated array replacer + string space truncated to 10
        \\const sArr = JSON.stringify({ b: 2, a: 1, c: 3 }, ["a", "a", "c"], "123456789012345");
        \\const sArrOk = sArr === '{\n1234567890"a": 1,\n1234567890"c": 3\n}';
        \\
        \\// 3. toJSON hook on class instance and array
        \\class Point {
        \\  constructor(x, y) { this.x = x; this.y = y; }
        \\  toJSON() { return { pt: [this.x, this.y] }; }
        \\}
        \\const sToJson = JSON.stringify(new Point(3, 4));
        \\const sToJsonOk = sToJson === '{"pt":[3,4]}';
        \\
        \\const arrWithToJson = [1, 2];
        \\arrWithToJson.toJSON = () => "custom-arr";
        \\const sArrToJsonOk = JSON.stringify(arrWithToJson) === '"custom-arr"';
        \\
        \\// 4. Getters invoked safely even when mutating object during stringify
        \\class Box {
        \\  constructor() { this.a = 1; }
        \\  get computed() {
        \\    this.extra = 99;
        \\    return this.a + 1;
        \\  }
        \\}
        \\const box = new Box();
        \\// Own getter on plain object
        \\const gObj = { x: 5 };
        \\class WithGetter {
        \\  get y() { this.added = 1; return 42; }
        \\}
        \\const wg = new WithGetter();
        \\wg.x = 1;
        \\const sGetterOk = JSON.stringify(wg) === '{"x":1}';
        \\
        \\// 5. Circular reference throws TypeError
        \\const cyc = {};
        \\cyc.self = cyc;
        \\const cycOk = catches("TypeError", () => JSON.stringify(cyc));
        \\
        \\// 6. JSON.parse with reviver transforming and deleting properties
        \\const parsed = JSON.parse('{"a":1,"b":2,"nested":{"c":3,"drop":4}}', (k, v) => {
        \\  if (k === "drop") return undefined;
        \\  if (typeof v === "number") return v * 2;
        \\  return v;
        \\});
        \\const parseOk = parsed.a === 2 && parsed.b === 4 && parsed.nested.c === 6 && !("drop" in parsed.nested);
        \\
        \\sFnOk && sArrOk && sToJsonOk && sArrToJsonOk && sGetterOk && cycOk && parseOk;
    );
    try testing.expect(ok == .bool_val and ok.bool_val);

    // 7. Bounded max_json_depth and max_json_bytes enforcement
    {
        var bounded = try js.Engine.init(testing.allocator, .{
            .max_json_depth = 3,
            .max_json_bytes = 32,
        });
        defer bounded.deinit();

        const depth_ok = try bounded.eval(
            \\let depthErr = "";
            \\try { JSON.stringify({ a: { b: { c: { d: 1 } } } }); } catch (e) { depthErr = e.name; }
            \\let sizeErr = "";
            \\try { JSON.stringify("0123456789012345678901234567890123456789"); } catch (e) { sizeErr = e.name; }
            \\depthErr === "RangeError" && sizeErr === "RangeError";
        );
        try testing.expect(depth_ok == .bool_val and depth_ok.bool_val);
    }
}

test "for..of over Array, Map, Set, UTF-8 String, URLSearchParams with break/continue/return" {
    var eng = try js.Engine.init(testing.allocator, .{});
    defer eng.deinit();

    const ok = try eng.eval(
        \\// 1. Array
        \\let arrSum = 0;
        \\for (const x of [10, 20, 30]) arrSum += x;
        \\
        \\// 2. Map ([k, v])
        \\const m = new Map([["a", 1], ["b", 2], ["c", 3]]);
        \\let mapOut = "";
        \\for (const [k, v] of m) mapOut += k + ":" + v + ";";
        \\
        \\// 3. Set
        \\const s = new Set(["x", "y", "z"]);
        \\let setOut = "";
        \\for (const v of s) setOut += v;
        \\
        \\// 4. UTF-8 String (codepoints, not bytes)
        \\const chars = [];
        \\for (const ch of "aé🚀b") chars.push(ch);
        \\const strOk = chars.length === 4 && chars[0] === "a" && chars[1] === "é" && chars[2] === "🚀" && chars[3] === "b";
        \\
        \\// 5. URLSearchParams ([k, v])
        \\const usp = new URLSearchParams("foo=1&bar=2&foo=3");
        \\let uspOut = "";
        \\for (const [k, v] of usp) uspOut += k + "=" + v + ",";
        \\
        \\// 6. break, continue, and return inside nested lexical scopes
        \\let outer = "preserved";
        \\let acc = [];
        \\for (const x of [1, 2, 3, 4, 5]) {
        \\  let outer = "inner-" + x;
        \\  if (x === 2) {
        \\    let deeper = outer;
        \\    continue;
        \\  }
        \\  if (x === 4) {
        \\    let deeper = outer;
        \\    break;
        \\  }
        \\  acc.push(x);
        \\}
        \\function findFirstEven(list) {
        \\  for (const n of list) {
        \\    let tmp = n * 2;
        \\    if (n % 2 === 0) return tmp;
        \\  }
        \\  return -1;
        \\}
        \\
        \\arrSum === 60 &&
        \\  mapOut === "a:1;b:2;c:3;" &&
        \\  setOut === "xyz" &&
        \\  strOk &&
        \\  uspOut === "foo=1,bar=2,foo=3," &&
        \\  outer === "preserved" &&
        \\  acc.join(",") === "1,3" &&
        \\  findFirstEven([1, 3, 6, 8]) === 12;
    );
    try testing.expect(ok == .bool_val and ok.bool_val);

    // 7. Instruction budget enforced inside for..of
    {
        var tight = try js.Engine.init(testing.allocator, .{ .max_instructions = 250 });
        defer tight.deinit();
        const res = tight.eval(
            \\const big = [];
            \\for (let i = 0; i < 100; i++) big.push(i);
            \\let s = 0;
            \\for (const x of big) s += x;
        );
        try testing.expectError(error.InstructionLimitExceeded, res);
    }
}

fn trackAmOomWorkload(allocator: std.mem.Allocator) anyerror!void {
    var eng = try js.Engine.init(allocator, .{});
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

test "Track AM classes, Promise.any, JSON, and for..of FailingAllocator OOM sweep has zero leaks" {
    try testing.checkAllAllocationFailures(testing.allocator, trackAmOomWorkload, .{});
}

test "Track AO: async/await functions, arrows, methods, try/catch/finally, and unhandled rejections" {
    var eng = try js.Engine.init(testing.allocator, .{});
    defer eng.deinit();

    _ = try eng.eval(
        \\const log = [];
        \\
        \\// 1. async function declaration, expression, arrow, and class/object methods
        \\async function addAsync(a, b) {
        \\  const x = await a;
        \\  const y = await Promise.resolve(b);
        \\  return x + y;
        \\}
        \\const mulAsync = async (a, b) => (await a) * (await b);
        \\const incAsync = async x => (await x) + 1;
        \\class Calc {
        \\  constructor(base) { this.base = base; }
        \\  async compute(v) {
        \\    const a = await Promise.resolve(v);
        \\    return this.base + a;
        \\  }
        \\}
        \\const obj = {
        \\  factor: 3,
        \\  async scale(v) {
        \\    return (await v) * this.factor;
        \\  }
        \\};
        \\
        \\// 2. Suspension & resumption across pending promises + Promise.all
        \\let resolveDelayed;
        \\const delayed = new Promise(r => { resolveDelayed = r; });
        \\async function pipeline() {
        \\  log.push("start");
        \\  const d = await delayed;
        \\  log.push("after:" + d);
        \\  const [s, m, i, c, sc] = await Promise.all([
        \\    addAsync(10, 5),
        \\    mulAsync(3, 4),
        \\    incAsync(9),
        \\    new Calc(100).compute(23),
        \\    obj.scale(7),
        \\  ]);
        \\  return [d, s, m, i, c, sc].join(",");
        \\}
        \\let pipeResult = "";
        \\pipeline().then(r => { pipeResult = r; });
        \\log.push("sync-after-call");
        \\resolveDelayed(42);
        \\
        \\// 3. try/catch/finally across await (catch + finally + return inside try)
        \\const tcfLog = [];
        \\async function catchAcrossAwait() {
        \\  try {
        \\    tcfLog.push("try1");
        \\    await Promise.reject(new Error("boom"));
        \\    tcfLog.push("unreachable");
        \\  } catch (e) {
        \\    tcfLog.push("catch:" + e.message);
        \\    const recovered = await Promise.resolve("ok");
        \\    tcfLog.push("rec:" + recovered);
        \\  } finally {
        \\    tcfLog.push("fin1");
        \\  }
        \\}
        \\async function returnInTryWithFinally() {
        \\  try {
        \\    const v = await Promise.resolve(77);
        \\    return v;
        \\  } finally {
        \\    tcfLog.push("fin-ret");
        \\  }
        \\}
        \\let retVal = 0;
        \\catchAcrossAwait();
        \\returnInTryWithFinally().then(v => { retVal = v; });
    );
    try eng.drainMicrotasks();

    const ok = try eng.eval(
        \\log.join("|") === "start|sync-after-call|after:42" &&
        \\  pipeResult === "42,15,12,10,123,21" &&
        \\  tcfLog.join("|") === "try1|catch:boom|fin-ret|rec:ok|fin1" &&
        \\  retVal === 77;
    );
    try testing.expect(ok == .bool_val and ok.bool_val);

    // 4. Unhandled async rejection tracking
    eng.clearUnhandledRejections();
    _ = try eng.eval(
        \\async function willFail() {
        \\  await Promise.resolve(1);
        \\  throw new Error("unhandled-async");
        \\}
        \\willFail();
    );
    try eng.drainMicrotasks();
    try testing.expectEqual(@as(usize, 1), eng.unhandledRejections().len);
    const rej = eng.unhandledRejections()[0];
    try testing.expect(rej == .err);
    try testing.expectEqualStrings("unhandled-async", rej.err.message);
}

test "Track AO: destructuring declarations, assignments, nested, computed keys, rest, params, and for..of" {
    var eng = try js.Engine.init(testing.allocator, .{});
    defer eng.deinit();

    const ok = try eng.eval(
        \\// 1. Array destructuring with holes, undefined-only defaults, and rest
        \\const [a1, , b1 = 10, c1 = 20, ...restArr] = [1, 2, undefined, null, 5, 6];
        \\const arrDeclOk =
        \\  a1 === 1 &&
        \\  b1 === 10 &&
        \\  c1 === null &&
        \\  restArr.join(",") === "5,6";
        \\
        \\// 2. Object destructuring with renaming, defaults, computed keys, and rest excluding extracted keys
        \\const dynKey = "secret";
        \\const src = { x: 1, y: undefined, z: null, secret: 99, keep1: "a", keep2: "b" };
        \\const { x: rx, y = 42, z = 43, [dynKey]: sec, ...objRest } = src;
        \\const restKeys = Object.keys(objRest).sort().join(",");
        \\const objDeclOk =
        \\  rx === 1 &&
        \\  y === 42 &&
        \\  z === null &&
        \\  sec === 99 &&
        \\  restKeys === "keep1,keep2" &&
        \\  objRest.keep1 === "a" &&
        \\  objRest.keep2 === "b" &&
        \\  objRest.x === undefined &&
        \\  objRest.secret === undefined;
        \\
        \\// 3. Destructuring assignment (swap, member targets, object assignment with defaults & rest)
        \\let s1 = 10, s2 = 20;
        \\[s1, s2] = [s2, s1];
        \\const target = {};
        \\[target.a, target.b = 7, ...target.r] = [3, undefined, 8, 9];
        \\let ox = 0, oy = 0, orest = null;
        \\({ x: ox, y: oy = 55, ...orest } = { x: 4, extra: 12 });
        \\const assignOk =
        \\  s1 === 20 &&
        \\  s2 === 10 &&
        \\  target.a === 3 &&
        \\  target.b === 7 &&
        \\  target.r.join(",") === "8,9" &&
        \\  ox === 4 &&
        \\  oy === 55 &&
        \\  Object.keys(orest).join(",") === "extra" &&
        \\  orest.extra === 12;
        \\
        \\// 4. Nested patterns + function parameters (regular + arrow)
        \\function extract({ user: { name, scores: [first, second = 100] } }, [tag = "def", ...more] = []) {
        \\  return name + ":" + (first + second) + ":" + tag + ":" + more.join("-");
        \\}
        \\const arrowParam = ({ a, b = 5, ...r }) => a + b + Object.keys(r).length;
        \\const nestedParamOk =
        \\  extract({ user: { name: "Ada", scores: [50] } }, ["go", 1, 2]) === "Ada:150:go:1-2" &&
        \\  extract({ user: { name: "Bob", scores: [10, 20] } }) === "Bob:30:def:" &&
        \\  arrowParam({ a: 2, c: 9, d: 10 }) === 9;
        \\
        \\// 5. for..of destructuring (declaration & assignment forms)
        \\const pairs = [["k1", 1], ["k2"]];
        \\let declLoop = "";
        \\for (const [k, v = 9] of pairs) {
        \\  declLoop += k + "=" + v + ";";
        \\}
        \\let assignLoop = "";
        \\let lk = "", lv = 0;
        \\for ([lk, lv = 8] of pairs) {
        \\  assignLoop += lk + ":" + lv + ";";
        \\}
        \\let objLoop = "";
        \\for (const { id, label = "none" } of [{ id: 1, label: "ok" }, { id: 2 }]) {
        \\  objLoop += id + "/" + label + ";";
        \\}
        \\const loopOk =
        \\  declLoop === "k1=1;k2=9;" &&
        \\  assignLoop === "k1:1;k2:8;" &&
        \\  objLoop === "1/ok;2/none;";
        \\
        \\arrDeclOk && objDeclOk && assignOk && nestedParamOk && loopOk;
    );
    try testing.expect(ok == .bool_val and ok.bool_val);
}

test "Track AO: Symbols, Symbol.for/keyFor, Symbol.toStringTag, and custom [Symbol.iterator]" {
    var eng = try js.Engine.init(testing.allocator, .{});
    defer eng.deinit();

    const ok = try eng.eval(
        \\function catches(name, fn) {
        \\  try { fn(); return false; } catch (e) { return e.name === name; }
        \\}
        \\
        \\// 1. Symbol uniqueness, typeof, description, toString, String(sym), and errors
        \\const a = Symbol("foo");
        \\const b = Symbol("foo");
        \\const empty = Symbol();
        \\const basicOk =
        \\  a !== b &&
        \\  typeof a === "symbol" &&
        \\  a.description === "foo" &&
        \\  empty.description === undefined &&
        \\  a.toString() === "Symbol(foo)" &&
        \\  String(a) === "Symbol(foo)" &&
        \\  String(empty) === "Symbol()" &&
        \\  catches("TypeError", () => new Symbol("x")) &&
        \\  catches("TypeError", () => a + "");
        \\
        \\// 2. Symbol.for & Symbol.keyFor
        \\const g1 = Symbol.for("app.token");
        \\const g2 = Symbol.for("app.token");
        \\const regOk =
        \\  g1 === g2 &&
        \\  Symbol.keyFor(g1) === "app.token" &&
        \\  Symbol.keyFor(a) === undefined &&
        \\  catches("TypeError", () => Symbol.keyFor("not-a-symbol"));
        \\
        \\// 3. Symbol property keys isolated from string keys, Object.keys, for..in, JSON.stringify
        \\const sKey = Symbol("hidden");
        \\const o = { visible: 1, [sKey]: 42 };
        \\const forInKeys = [];
        \\for (const k in o) forInKeys.push(k);
        \\const syms = Object.getOwnPropertySymbols(o);
        \\const spreadCopy = { ...o };
        \\const assignCopy = Object.assign({}, o);
        \\const propOk =
        \\  o[sKey] === 42 &&
        \\  (sKey in o) === true &&
        \\  Object.keys(o).join(",") === "visible" &&
        \\  forInKeys.join(",") === "visible" &&
        \\  JSON.stringify(o) === '{"visible":1}' &&
        \\  syms.length === 1 &&
        \\  syms[0] === sKey &&
        \\  spreadCopy[sKey] === 42 &&
        \\  assignCopy[sKey] === 42 &&
        \\  delete o[sKey] &&
        \\  (sKey in o) === false &&
        \\  Object.getOwnPropertySymbols(o).length === 0;
        \\
        \\// 4. Symbol.toStringTag honored by Object.prototype.toString
        \\const tagged = { [Symbol.toStringTag]: "Widget" };
        \\class CustomBox {
        \\  get [Symbol.toStringTag]() { return "CustomBox"; }
        \\}
        \\const tagOk =
        \\  Object.prototype.toString.call(tagged) === "[object Widget]" &&
        \\  Object.prototype.toString.call(new CustomBox()) === "[object CustomBox]" &&
        \\  Object.prototype.toString.call([1, 2]) === "[object Array]" &&
        \\  Object.prototype.toString.call(null) === "[object Null]" &&
        \\  Object.prototype.toString.call(undefined) === "[object Undefined]";
        \\
        \\// 5. Custom [Symbol.iterator]() wired across for..of, spread, destructuring, Array.from, Set, Map, Promise.all
        \\class Range {
        \\  constructor(start, end) {
        \\    this.start = start;
        \\    this.end = end;
        \\  }
        \\  [Symbol.iterator]() {
        \\    let cur = this.start;
        \\    const end = this.end;
        \\    return {
        \\      next() {
        \\        if (cur <= end) return { value: cur++, done: false };
        \\        return { value: undefined, done: true };
        \\      }
        \\    };
        \\  }
        \\}
        \\const r = new Range(1, 4);
        \\let sum = 0;
        \\for (const n of r) sum += n;
        \\const spreadArr = [...r];
        \\const fnSpread = ((x, y, z, w) => x * 1000 + y * 100 + z * 10 + w)(...r);
        \\const [d1, d2, ...dRest] = r;
        \\const fromArr = Array.from(r, x => x * 2);
        \\const setFromR = new Set(r);
        \\const pairIterable = {
        \\  [Symbol.iterator]() {
        \\    const items = [["a", 1], ["b", 2]];
        \\    let idx = 0;
        \\    return {
        \\      next() {
        \\        if (idx < items.length) return { value: items[idx++], done: false };
        \\        return { value: undefined, done: true };
        \\      }
        \\    };
        \\  }
        \\};
        \\const mapFromIter = new Map(pairIterable);
        \\const objFromIter = Object.fromEntries(pairIterable);
        \\// Built-in [Symbol.iterator] direct call
        \\const arrIt = [10, 20][Symbol.iterator]();
        \\const step1 = arrIt.next();
        \\const step2 = arrIt.next();
        \\const step3 = arrIt.next();
        \\const iterOk =
        \\  sum === 10 &&
        \\  spreadArr.join(",") === "1,2,3,4" &&
        \\  fnSpread === 1234 &&
        \\  d1 === 1 && d2 === 2 && dRest.join(",") === "3,4" &&
        \\  fromArr.join(",") === "2,4,6,8" &&
        \\  setFromR.size === 4 && setFromR.has(3) &&
        \\  mapFromIter.get("a") === 1 && mapFromIter.get("b") === 2 &&
        \\  objFromIter.a === 1 && objFromIter.b === 2 &&
        \\  step1.value === 10 && step1.done === false &&
        \\  step2.value === 20 && step2.done === false &&
        \\  step3.done === true;
        \\
        \\basicOk && regOk && propOk && tagOk && iterOk;
    );
    try testing.expect(ok == .bool_val and ok.bool_val);

    // 6. Promise.all with custom iterable
    _ = try eng.eval(
        \\let pallRes = "";
        \\Promise.all({
        \\  [Symbol.iterator]() {
        \\    const vals = [Promise.resolve(10), 20, Promise.resolve(30)];
        \\    let i = 0;
        \\    return { next() { return i < vals.length ? { value: vals[i++], done: false } : { done: true }; } };
        \\  }
        \\}).then(xs => { pallRes = xs.join("+"); });
    );
    try eng.drainMicrotasks();
    const pall = try eng.eval("pallRes");
    try testing.expect(pall == .string);
    try testing.expectEqualStrings("10+20+30", pall.string.bytes);
}

test "Track AO: ArrayBuffer, DataView, TypedArrays, TextEncoder, and TextDecoder" {
    var eng = try js.Engine.init(testing.allocator, .{});
    defer eng.deinit();

    const ok = try eng.eval(
        \\function catches(name, fn) {
        \\  try { fn(); return false; } catch (e) { return e.name === name; }
        \\}
        \\
        \\// 1. ArrayBuffer + slice + isView + instanceof + toStringTag
        \\const buf = new ArrayBuffer(16);
        \\const abOk =
        \\  buf.byteLength === 16 &&
        \\  buf instanceof ArrayBuffer &&
        \\  Object.prototype.toString.call(buf) === "[object ArrayBuffer]" &&
        \\  ArrayBuffer.isView(buf) === false &&
        \\  buf.slice(4, 12).byteLength === 8 &&
        \\  buf.slice(-4).byteLength === 4;
        \\
        \\// 2. DataView big-endian & little-endian read/write + bounds RangeError
        \\const dv = new DataView(buf, 0, 16);
        \\dv.setInt8(0, -12);
        \\dv.setUint8(1, 250);
        \\dv.setInt16(2, -1234, false); // BE
        \\dv.setUint16(4, 0x1234, true); // LE
        \\dv.setInt32(6, -100000, true);
        \\dv.setFloat32(10, 3.5, true);
        \\const dv64Buf = new ArrayBuffer(8);
        \\const dv64 = new DataView(dv64Buf);
        \\dv64.setFloat64(0, 123456.789, false);
        \\const dvOk =
        \\  dv instanceof DataView &&
        \\  ArrayBuffer.isView(dv) === true &&
        \\  dv.buffer === buf &&
        \\  dv.byteOffset === 0 &&
        \\  dv.byteLength === 16 &&
        \\  dv.getInt8(0) === -12 &&
        \\  dv.getUint8(1) === 250 &&
        \\  dv.getInt16(2, false) === -1234 &&
        \\  dv.getUint16(4, true) === 0x1234 &&
        \\  dv.getUint8(4) === 0x34 &&
        \\  dv.getUint8(5) === 0x12 &&
        \\  dv.getInt32(6, true) === -100000 &&
        \\  dv.getFloat32(10, true) === 3.5 &&
        \\  dv64.getFloat64(0, false) === 123456.789 &&
        \\  catches("RangeError", () => dv.getUint32(14));
        \\
        \\// 3. Uint8Array, Uint8ClampedArray, Int32Array, Float32Array, Float64Array
        \\const u8 = new Uint8Array([10, 20, 30, 40]);
        \\const clamped = new Uint8ClampedArray([-5, 0.5, 1.5, 2.5, 3.5, 300, NaN]);
        \\const i32 = new Int32Array(2);
        \\i32[0] = -42;
        \\i32[1] = 1000000;
        \\const f32 = Float32Array.of(1.5, -2.25);
        \\const f64 = Float64Array.from([1.25, 2.5, 3.75], x => x * 2);
        \\
        \\// Shared buffer aliasing + subarray vs slice + overlapping set
        \\const shared = new ArrayBuffer(8);
        \\const viewA = new Uint8Array(shared);
        \\viewA.set([1, 2, 3, 4, 5, 6, 7, 8]);
        \\const sub = viewA.subarray(2, 6); // [3, 4, 5, 6]
        \\sub[0] = 99;
        \\const copied = viewA.slice(2, 6);
        \\copied[0] = 77;
        \\// Overlapping same-buffer copy: shift right by 1
        \\const overlap = new Uint8Array([1, 2, 3, 4, 5]);
        \\overlap.set(overlap.subarray(0, 4), 1);
        \\
        \\const taOk =
        \\  Uint8Array.BYTES_PER_ELEMENT === 1 &&
        \\  Int32Array.BYTES_PER_ELEMENT === 4 &&
        \\  Float32Array.BYTES_PER_ELEMENT === 4 &&
        \\  Float64Array.BYTES_PER_ELEMENT === 8 &&
        \\  u8 instanceof Uint8Array &&
        \\  ArrayBuffer.isView(u8) === true &&
        \\  Object.prototype.toString.call(u8) === "[object Uint8Array]" &&
        \\  clamped.join(",") === "0,0,2,2,4,255,0" &&
        \\  i32[0] === -42 && i32[1] === 1000000 &&
        \\  f32[0] === 1.5 && f32[1] === -2.25 &&
        \\  f64.join(",") === "2.5,5,7.5" &&
        \\  viewA[2] === 99 && copied[0] === 77 &&
        \\  overlap.join(",") === "1,1,2,3,4" &&
        \\  u8.map(x => x + 1).join(",") === "11,21,31,41" &&
        \\  u8.filter(x => x >= 20).join(",") === "20,30,40" &&
        \\  u8.reduce((acc, x) => acc + x, 0) === 100 &&
        \\  u8.includes(30) === true &&
        \\  u8.indexOf(20) === 1 &&
        \\  u8.at(-1) === 40 &&
        \\  [...u8].join(",") === "10,20,30,40";
        \\
        \\// 4. TextEncoder & TextDecoder (UTF-8, emoji, encodeInto truncation, BOM, fatal, U+FFFD)
        \\const enc = new TextEncoder();
        \\const dec = new TextDecoder();
        \\const decKeepBom = new TextDecoder("utf-8", { ignoreBOM: true });
        \\const decFatal = new TextDecoder("utf-8", { fatal: true });
        \\const text = "Hi é 🚀!";
        \\const bytes = enc.encode(text);
        \\const roundTrip = dec.decode(bytes);
        \\
        \\// encodeInto with small buffer must not split 4-byte emoji
        \\const small = new Uint8Array(4);
        \\const intoRes = enc.encodeInto("a🚀", small);
        \\
        \\// BOM handling
        \\const withBom = new Uint8Array([0xEF, 0xBB, 0xBF, 0x41, 0x42]);
        \\const bomStripped = dec.decode(withBom);
        \\const bomKept = decKeepBom.decode(withBom);
        \\
        \\// Invalid UTF-8
        \\const badUtf8 = new Uint8Array([0x41, 0xFF, 0x42]);
        \\const replaced = dec.decode(badUtf8);
        \\
        \\const textOk =
        \\  enc.encoding === "utf-8" &&
        \\  dec.encoding === "utf-8" &&
        \\  dec.fatal === false &&
        \\  dec.ignoreBOM === false &&
        \\  decFatal.fatal === true &&
        \\  decKeepBom.ignoreBOM === true &&
        \\  bytes instanceof Uint8Array &&
        \\  roundTrip === text &&
        \\  intoRes.read === 1 &&
        \\  intoRes.written === 1 &&
        \\  small[0] === 97 &&
        \\  bomStripped === "AB" &&
        \\  bomKept === "\uFEFF" + "AB" &&
        \\  replaced === "A\uFFFD" + "B" &&
        \\  catches("TypeError", () => decFatal.decode(badUtf8)) &&
        \\  catches("RangeError", () => new TextDecoder("ebcdic"));
        \\
        \\abOk && dvOk && taOk && textOk;
    );
    try testing.expect(ok == .bool_val and ok.bool_val);
}

test "Track AO: hostile budgets (ArrayBuffer byte caps, infinite custom iterator, infinite await loop)" {
    // 1. Single ArrayBuffer cap
    {
        var eng = try js.Engine.init(testing.allocator, .{
            .heap = .{
                .max_single_array_buffer_bytes = 64,
                .max_array_buffer_bytes = 128,
            },
        });
        defer eng.deinit();
        try testing.expectError(error.ArrayBufferLimitExceeded, eng.eval("new ArrayBuffer(65);"));
        try testing.expectError(error.ArrayBufferLimitExceeded, eng.eval("new Uint8Array(65);"));
        // Two 64-byte buffers fit (128 total), third exceeds total cap
        _ = try eng.eval("const a = new ArrayBuffer(64); const b = new ArrayBuffer(64);");
        try testing.expectError(error.ArrayBufferLimitExceeded, eng.eval("new ArrayBuffer(1);"));
    }

    // 2. Infinite custom [Symbol.iterator]() terminates cleanly under budget
    {
        var eng = try js.Engine.init(testing.allocator, .{
            .max_instructions = 2_000,
            .max_collection_entries = 64,
        });
        defer eng.deinit();
        const res = eng.eval(
            \\const inf = {
            \\  [Symbol.iterator]() {
            \\    return { next() { return { value: 1, done: false }; } };
            \\  }
            \\};
            \\const arr = [...inf];
        );
        try testing.expect(res == error.HeapLimitExceeded or res == error.InstructionLimitExceeded);
    }

    // 3. Infinite await microtask loop hits MicrotaskLimitExceeded or InstructionLimitExceeded
    {
        var eng = try js.Engine.init(testing.allocator, .{
            .max_microtasks = 32,
            .max_instructions = 50_000,
        });
        defer eng.deinit();
        _ = try eng.eval(
            \\async function spin() {
            \\  while (true) {
            \\    await Promise.resolve(1);
            \\  }
            \\}
            \\spin();
        );
        const res = eng.drainMicrotasks();
        try testing.expect(res == error.MicrotaskLimitExceeded or res == error.InstructionLimitExceeded);
    }
}

fn trackAoOomWorkload(allocator: std.mem.Allocator) anyerror!void {
    var eng = try js.Engine.init(allocator, .{});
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

test "Track AO: FailingAllocator OOM sweep across async/await, destructuring, Symbols, TypedArrays, and TextEncoder/Decoder has zero leaks" {
    try testing.checkAllAllocationFailures(testing.allocator, trackAoOomWorkload, .{});
}
