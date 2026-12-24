const std = @import("std");
const js = @import("js_v2");
const runner = @import("runner.zig");

const expectApproxF64 = runner.expectApproxF64;
const expect = runner.expect;
const expectStr = runner.expectStr;

fn evalNumber(allocator: std.mem.Allocator, src: []const u8) !f64 {
    var eng = try js.Engine.init(allocator, .{});
    defer eng.deinit();
    const val = try eng.eval(src);
    if (val != .number) return error.ExpectedNumber;
    return val.number;
}

pub fn evalBool(allocator: std.mem.Allocator, src: []const u8) !bool {
    var eng = try js.Engine.init(allocator, .{});
    defer eng.deinit();
    const val = try eng.eval(src);
    if (val != .bool_val) return error.ExpectedBool;
    return val.bool_val;
}

pub fn testLexicalScopingAndClosures(allocator: std.mem.Allocator) !void {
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

pub fn testPrototypesAndObjectStatics(allocator: std.mem.Allocator) !void {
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

pub fn testClassesAndInheritance(allocator: std.mem.Allocator) !void {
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

pub fn testDestructuringSpreadRestAndArrows(allocator: std.mem.Allocator) !void {
    const res = try evalNumber(allocator,
        \\const [head, ...tail] = [10, 20, 30, 40];
        \\const { x, y = 5 } = { x: 7 };
        \\const sum = (...nums) => nums.reduce((a, b) => a + b, 0);
        \\const combined = [head, ...tail, x, y];
        \\sum(...combined)
    );
    try expectApproxF64(112.0, res, 1e-9);
}

pub fn testPromiseMicrotasksAndTryCatchFinally(allocator: std.mem.Allocator) !void {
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

pub fn testInstructionFuelBound(allocator: std.mem.Allocator) !void {
    var eng = try js.Engine.init(allocator, .{ .max_instructions = 1000 });
    defer eng.deinit();

    const res = eng.eval("while (true) {}");
    try expect(res == error.InstructionLimitExceeded);
}

pub fn testAsyncAwaitTryCatchFinally(allocator: std.mem.Allocator) !void {
    var eng = try js.Engine.init(allocator, .{});
    defer eng.deinit();

    _ = try eng.eval(
        \\let out = "";
        \\async function run() {
        \\  try {
        \\    const a = await Promise.resolve(10);
        \\    const b = await Promise.reject("err");
        \\    out += a + b;
        \\  } catch (e) {
        \\    out += "caught:" + e;
        \\  } finally {
        \\    out += "|done";
        \\  }
        \\}
        \\run();
    );
    try eng.drainMicrotasks();
    const res = try eng.eval("out");
    if (res != .string) return error.ExpectedString;
    try expectStr("caught:err|done", res.string.bytes);
}

pub fn testDestructuringNestedObjectRest(allocator: std.mem.Allocator) !void {
    const ok = try evalBool(allocator,
        \\const { a: { b, c = 9 }, ...rest } = { a: { b: 4 }, x: 1, y: 2 };
        \\b === 4 && c === 9 && rest.x === 1 && rest.y === 2 && !Object.hasOwn(rest, "a")
    );
    try expect(ok);
}

pub fn testSymbolIteratorProtocolForOf(allocator: std.mem.Allocator) !void {
    const ok = try evalBool(allocator,
        \\const s1 = Symbol("tok");
        \\const s2 = Symbol("tok");
        \\const g1 = Symbol.for("shared.key");
        \\const g2 = Symbol.for("shared.key");
        \\const range = {
        \\  [Symbol.iterator]() {
        \\    let i = 1;
        \\    return { next() { return i <= 3 ? { value: i++, done: false } : { value: undefined, done: true }; } };
        \\  }
        \\};
        \\const vals = [];
        \\for (const v of range) vals.push(v);
        \\s1 !== s2 && g1 === g2 && Symbol.keyFor(g1) === "shared.key" && vals.join(",") === "1,2,3"
    );
    try expect(ok);
}

pub fn testPromiseAnyAndAggregateError(allocator: std.mem.Allocator) !void {
    var eng = try js.Engine.init(allocator, .{});
    defer eng.deinit();

    _ = try eng.eval(
        \\let winner = null;
        \\let aggName = "";
        \\Promise.any([Promise.reject("a"), Promise.resolve(99), Promise.resolve(100)])
        \\  .then(v => { winner = v; });
        \\Promise.any([Promise.reject("e1"), Promise.reject("e2")])
        \\  .catch(e => { aggName = e.name + ":" + e.errors.length; });
    );
    try eng.drainMicrotasks();
    const ok = try eng.eval("winner === 99 && aggName === 'AggregateError:2'");
    if (ok != .bool_val) return error.ExpectedBool;
    try expect(ok.bool_val);
}
