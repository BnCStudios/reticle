//! Test262-style ES2020+ JavaScript Engine conformance suite.

const std = @import("std");
const js = @import("js_v2");
const runner = @import("runner.zig");

const TestCase = runner.TestCase;
const expect = runner.expect;
const expectApproxF64 = runner.expectApproxF64;
const expectStr = runner.expectStr;

fn evalNumber(allocator: std.mem.Allocator, src: []const u8) !f64 {
    var eng = try js.Engine.init(allocator, .{});
    defer eng.deinit();
    const val = try eng.eval(src);
    if (val != .number) return error.ExpectedNumber;
    return val.number;
}

fn evalBool(allocator: std.mem.Allocator, src: []const u8) !bool {
    var eng = try js.Engine.init(allocator, .{});
    defer eng.deinit();
    const val = try eng.eval(src);
    if (val != .bool_val) return error.ExpectedBool;
    return val.bool_val;
}

fn testLexicalScopingAndClosures(allocator: std.mem.Allocator) !void {
    const res = try evalNumber(allocator,
        \\function makeAdder(base) {
        \\  let acc = base;
        \\  return (x) => {
        \\    acc += x;
        \\    return acc;
        \\  };
        \\}
        \\let a = makeAdder(10);
        \\let outer = 1;
        \\{
        \\  let outer = 99;
        \\  a(outer - 94); // +5 -> 15
        \\}
        \\a(outer + 4); // +5 -> 20
    );
    try expectApproxF64(20.0, res, 1e-9);
}

fn testPrototypesAndObjectStatics(allocator: std.mem.Allocator) !void {
    const ok = try evalBool(allocator,
        \\const proto = { greet() { return "hi"; } };
        \\const obj = Object.create(proto);
        \\obj.a = 1;
        \\obj.b = 2;
        \\const merged = Object.assign({}, obj, { c: 3 });
        \\obj.hasOwnProperty("a") &&
        \\!obj.hasOwnProperty("greet") &&
        \\obj.greet() === "hi" &&
        \\Object.keys(merged).length === 3 &&
        \\Object.values(merged).reduce((s, v) => s + v, 0) === 6
    );
    try expect(ok);
}

fn testClassesAndInheritance(allocator: std.mem.Allocator) !void {
    const res = try evalNumber(allocator,
        \\class Shape {
        \\  constructor(scale) { this.scale = scale; }
        \\  area() { return this.scale; }
        \\}
        \\class Square extends Shape {
        \\  constructor(side) { super(side * side); this.side = side; }
        \\  perimeter() { return this.side * 4; }
        \\}
        \\const sq = new Square(5);
        \\sq.area() + sq.perimeter()
    );
    try expectApproxF64(45.0, res, 1e-9);
}

fn testDestructuringSpreadRestAndArrows(allocator: std.mem.Allocator) !void {
    const res = try evalNumber(allocator,
        \\const [head, ...tail] = [10, 20, 30, 40];
        \\const { x, y = 5 } = { x: 7 };
        \\const sum = (...nums) => nums.reduce((a, b) => a + b, 0);
        \\const combined = [head, ...tail, x, y];
        \\sum(...combined)
    );
    try expectApproxF64(112.0, res, 1e-9);
}

fn testArrayStringMapSetJsonBuiltins(allocator: std.mem.Allocator) !void {
    const ok = try evalBool(allocator,
        \\const arr = [5, 2, 8, 1, 9].filter(n => n >= 2).map(n => n * 2).sort((a, b) => a - b);
        \\const m = new Map([["k1", 10], ["k2", 20]]);
        \\m.set("k3", 30);
        \\const s = new Set([1, 2, 2, 3]);
        \\const parsed = JSON.parse(JSON.stringify({ arr, tag: "  Hello World  ".trim().toLowerCase() }));
        \\parsed.arr.join(",") === "4,10,16,18" &&
        \\parsed.tag === "hello world" &&
        \\m.get("k2") === 20 &&
        \\m.size === 3 &&
        \\s.has(3) &&
        \\s.size === 3
    );
    try expect(ok);
}

fn testPromiseMicrotasksAndTryCatchFinally(allocator: std.mem.Allocator) !void {
    var eng = try js.Engine.init(allocator, .{});
    defer eng.deinit();

    _ = try eng.eval(
        \\let trace = [];
        \\try {
        \\  trace.push("try");
        \\  throw new TypeError("boom");
        \\} catch (e) {
        \\  trace.push("catch:" + e.name);
        \\} finally {
        \\  trace.push("finally");
        \\}
        \\Promise.resolve(21)
        \\  .then(v => v * 2)
        \\  .then(v => { trace.push("p:" + v); });
        \\trace.push("sync");
    );
    try eng.drainMicrotasks();
    const out = try eng.eval("trace.join('|')");
    if (out != .string) return error.ExpectedString;
    try expectStr("try|catch:TypeError|finally|sync|p:42", out.string.bytes);
}

fn testInstructionFuelBound(allocator: std.mem.Allocator) !void {
    var eng = try js.Engine.init(allocator, .{ .max_instructions = 1000 });
    defer eng.deinit();

    const res = eng.eval("while (true) {}");
    try expect(res == error.InstructionLimitExceeded);
}

fn testRegExpLiteralAndExec(allocator: std.mem.Allocator) !void {
    const ok = try evalBool(allocator,
        \\const re = new RegExp("^foo[0-9]+$");
        \\re.test("foo42")
    );
    try expect(ok);
}

pub const cases = [_]TestCase{
    .{
        .subsystem = .js_engine,
        .id = "js/lexical-scoping-closures",
        .name = "Lexical block scoping, shadowing, and arrow closures",
        .run_fn = testLexicalScopingAndClosures,
    },
    .{
        .subsystem = .js_engine,
        .id = "js/prototypes-object-statics",
        .name = "Object.create prototype chain, hasOwnProperty, keys/values/assign",
        .run_fn = testPrototypesAndObjectStatics,
    },
    .{
        .subsystem = .js_engine,
        .id = "js/classes-extends-super",
        .name = "ES6 class declarations, extends inheritance, and super()",
        .run_fn = testClassesAndInheritance,
    },
    .{
        .subsystem = .js_engine,
        .id = "js/destructuring-spread-rest",
        .name = "Array/object destructuring, default values, spread, and rest params",
        .run_fn = testDestructuringSpreadRestAndArrows,
    },
    .{
        .subsystem = .js_engine,
        .id = "js/builtins-array-string-map-set-json",
        .name = "Array/String/Map/Set/JSON standard library methods",
        .run_fn = testArrayStringMapSetJsonBuiltins,
    },
    .{
        .subsystem = .js_engine,
        .id = "js/promise-microtasks-try-catch-finally",
        .name = "Promise microtask ordering and try/catch/finally exception unwinding",
        .run_fn = testPromiseMicrotasksAndTryCatchFinally,
    },
    .{
        .subsystem = .js_engine,
        .id = "js/instruction-fuel-limit",
        .name = "Bounded instruction fuel terminates infinite loops cleanly",
        .run_fn = testInstructionFuelBound,
    },
    .{
        .subsystem = .js_engine,
        .id = "js/regexp-constructor-test",
        .name = "RegExp constructor and RegExp.prototype.test",
        .expected_xfail = true,
        .xfail_reason = "zig-browser-js-v2 does not yet include a RegExp engine (repro: new RegExp('^foo[0-9]+$').test('foo42'))",
        .run_fn = testRegExpLiteralAndExec,
    },
};
