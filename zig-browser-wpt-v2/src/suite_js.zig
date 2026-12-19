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
        \\re.test("foo42") && !re.test("bar42")
    );
    try expect(ok);
}

fn testRegExpLiteralsAndDivisionDisambiguation(allocator: std.mem.Allocator) !void {
    const ok = try evalBool(allocator,
        \\const a = 20;
        \\const b = 4;
        \\const q = a / b / 2;
        \\const r = /foo[0-9]+/gi;
        \\const r2 = new RegExp(r);
        \\const slashInClass = /[/]ok/.test("/ok");
        \\q === 2.5 &&
        \\r instanceof RegExp &&
        \\r.source === "foo[0-9]+" &&
        \\r.flags === "gi" &&
        \\r.global === true &&
        \\r.ignoreCase === true &&
        \\r.multiline === false &&
        \\r.toString() === "/foo[0-9]+/gi" &&
        \\r2.source === r.source &&
        \\r2.flags === r.flags &&
        \\r.test("FOO7") &&
        \\slashInClass
    );
    try expect(ok);
}

fn testRegExpExecCapturesAndGlobalLastIndex(allocator: std.mem.Allocator) !void {
    const ok = try evalBool(allocator,
        \\const m = /(\w+)=(\d+)(?::(\w+))?/.exec("pre key=42 post");
        \\const singleOk = m !== null &&
        \\  m[0] === "key=42" &&
        \\  m[1] === "key" &&
        \\  m[2] === "42" &&
        \\  m[3] === undefined &&
        \\  m.index === 4 &&
        \\  m.input === "pre key=42 post";
        \\const g = /\d+/g;
        \\const first = g.exec("a10 b200 c3");
        \\const idx1 = g.lastIndex;
        \\const second = g.exec("a10 b200 c3");
        \\const idx2 = g.lastIndex;
        \\const third = g.exec("a10 b200 c3");
        \\const fourth = g.exec("a10 b200 c3");
        \\singleOk &&
        \\first[0] === "10" && idx1 === 3 &&
        \\second[0] === "200" && idx2 === 8 &&
        \\third[0] === "3" &&
        \\fourth === null &&
        \\g.lastIndex === 0
    );
    try expect(ok);
}

fn testRegExpStringMatchReplaceSplit(allocator: std.mem.Allocator) !void {
    const ok = try evalBool(allocator,
        \\const matched = "x1 y22 z333".match(/\d+/g);
        \\const matchSingle = "id=99".match(/id=(\d+)/);
        \\const replaced = "John Smith".replace(/(\w+)\s+(\w+)/, "$2, $1 ($& $$)");
        \\const replacedFn = "a1 b2 c3".replace(/\d+/g, (m) => String(Number(m) * 10));
        \\const parts = "one, two;  three".split(/[,;]\s*/);
        \\const partsLimit = "a-b-c-d".split(/-/, 2);
        \\const partsCap = "a1b2c".split(/(\d)/);
        \\matched.join(",") === "1,22,333" &&
        \\matchSingle[1] === "99" &&
        \\replaced === "Smith, John (John Smith $)" &&
        \\replacedFn === "a10 b20 c30" &&
        \\parts.join("|") === "one|two|three" &&
        \\partsLimit.join("|") === "a|b" &&
        \\partsCap.join("|") === "a|1|b|2|c"
    );
    try expect(ok);
}

fn testRegExpFlagsAnchorsLazyBoundaries(allocator: std.mem.Allocator) !void {
    const ok = try evalBool(allocator,
        \\const ml = /^bar$/m.test("foo\nbar\nbaz") && !/^bar$/.test("foo\nbar\nbaz");
        \\const ds = /^a.b$/s.test("a\nb") && !/^a.b$/.test("a\nb");
        \\const wb = /\bcat\b/.test("the cat sat") && !/\bcat\b/.test("scatter");
        \\const lazy = /<.+?>/.exec("<a><b>")[0] === "<a>";
        \\const greedy = /<.+>/.exec("<a><b>")[0] === "<a><b>";
        \\const boundedLazy = /a{2,4}?/.exec("aaaaa")[0] === "aa";
        \\const altClass = /(?:red|blue)-[^0-9]+/i.test("BLUE-sky");
        \\ml && ds && wb && lazy && greedy && boundedLazy && altClass
    );
    try expect(ok);
}

fn testRegExpInvalidSyntaxErrors(allocator: std.mem.Allocator) !void {
    const ok = try evalBool(allocator,
        \\function throwsSyntax(fn) {
        \\  try { fn(); return false; } catch (e) { return e.name === "SyntaxError"; }
        \\}
        \\throwsSyntax(() => new RegExp("[unclosed")) &&
        \\throwsSyntax(() => new RegExp("(abc")) &&
        \\throwsSyntax(() => new RegExp("*bad")) &&
        \\throwsSyntax(() => new RegExp("a{5,2}")) &&
        \\throwsSyntax(() => new RegExp("a{100000}")) &&
        \\throwsSyntax(() => new RegExp("abc", "z")) &&
        \\throwsSyntax(() => new RegExp("abc", "gg"))
    );
    try expect(ok);
}

fn testRegExpRedosStepBudget(allocator: std.mem.Allocator) !void {
    // 1. Direct RegExp VM budget check
    var compiled = try js.regexp.compile(allocator, "(a+)+$", "");
    defer compiled.deinit(allocator);
    const direct_res = js.regexp.exec(
        allocator,
        &compiled,
        "aaaaaaaaaaaaaaaaaaaaaaaaaaaa!",
        0,
        .{ .max_steps = 5_000, .max_backtrack_depth = 256 },
    );
    try expect(direct_res == error.RegExpBudgetExceeded);

    // 2. Engine-level fail-closed check (non-catchable resource exhaustion)
    var eng = try js.Engine.init(allocator, .{
        .regexp = .{ .max_steps = 5_000, .max_backtrack_depth = 256 },
    });
    defer eng.deinit();
    const vm_res = eng.eval(
        \\try {
        \\  /(a+)+$/.test("aaaaaaaaaaaaaaaaaaaaaaaaaaaa!");
        \\} catch (e) {
        \\  "caught"
        \\}
    );
    try expect(vm_res == error.RegExpBudgetExceeded);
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
        .run_fn = testRegExpLiteralAndExec,
    },
    .{
        .subsystem = .js_engine,
        .id = "js/regexp-literals-and-division",
        .name = "RegExp literals vs division disambiguation, flags, and constructor cloning",
        .run_fn = testRegExpLiteralsAndDivisionDisambiguation,
    },
    .{
        .subsystem = .js_engine,
        .id = "js/regexp-exec-captures-and-global-lastindex",
        .name = "RegExp.prototype.exec captures, optional groups, and global lastIndex",
        .run_fn = testRegExpExecCapturesAndGlobalLastIndex,
    },
    .{
        .subsystem = .js_engine,
        .id = "js/regexp-string-match-replace-split",
        .name = "String.prototype.match, replace ($1/$&/callback), and split with RegExp",
        .run_fn = testRegExpStringMatchReplaceSplit,
    },
    .{
        .subsystem = .js_engine,
        .id = "js/regexp-flags-anchors-lazy-boundaries",
        .name = "RegExp multiline /m, dotAll /s, word boundaries, and lazy quantifiers",
        .run_fn = testRegExpFlagsAnchorsLazyBoundaries,
    },
    .{
        .subsystem = .js_engine,
        .id = "js/regexp-invalid-syntax-errors",
        .name = "Invalid RegExp patterns and duplicate/unknown flags throw SyntaxError",
        .run_fn = testRegExpInvalidSyntaxErrors,
    },
    .{
        .subsystem = .js_engine,
        .id = "js/regexp-redos-step-budget",
        .name = "Adversarial ReDoS pattern fails closed under bounded step budget",
        .run_fn = testRegExpRedosStepBudget,
    },
};
