//! Test262-style ES2020+ JavaScript Engine conformance suite.

const std = @import("std");
const js = @import("js_v2");
const runner = @import("runner.zig");

const TestCase = runner.TestCase;
const expect = runner.expect;
const expectEq = runner.expectEq;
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

fn testJsonParseRfc8259EscapesNested(allocator: std.mem.Allocator) !void {
    const ok = try evalBool(allocator,
        \\const parsed = JSON.parse('{"a":1,"b":-2.5e2,"c":[true,false,null,{"k":0}],"s":"hi\\n\\t\\"\\\\\\u0041\\uD83D\\uDE00"}');
        \\parsed.a === 1 &&
        \\parsed.b === -250 &&
        \\parsed.c.length === 4 &&
        \\parsed.c[0] === true &&
        \\parsed.c[1] === false &&
        \\parsed.c[2] === null &&
        \\parsed.c[3].k === 0 &&
        \\parsed.s === "hi\n\t\"\\A\u{1F600}"
    );
    try expect(ok);
}

fn testJsonParseInvalidSyntaxErrors(allocator: std.mem.Allocator) !void {
    const ok = try evalBool(allocator,
        \\function throwsSyntax(fn) {
        \\  try { fn(); return false; } catch (e) { return e.name === "SyntaxError"; }
        \\}
        \\throwsSyntax(() => JSON.parse("01")) &&
        \\throwsSyntax(() => JSON.parse("-01")) &&
        \\throwsSyntax(() => JSON.parse("1.")) &&
        \\throwsSyntax(() => JSON.parse(".5")) &&
        \\throwsSyntax(() => JSON.parse("+1")) &&
        \\throwsSyntax(() => JSON.parse('{"a":1,}')) &&
        \\throwsSyntax(() => JSON.parse("[1,2] extra")) &&
        \\throwsSyntax(() => JSON.parse('"line1\nline2"')) &&
        \\throwsSyntax(() => JSON.parse('"\\x41"'))
    );
    try expect(ok);
}

fn testJsonParseReviver(allocator: std.mem.Allocator) !void {
    const ok = try evalBool(allocator,
        \\const revived = JSON.parse('{"keep":2,"drop":3,"nested":{"v":4}}', (k, v) => {
        \\  if (k === "drop") return undefined;
        \\  if (typeof v === "number") return v * 10;
        \\  return v;
        \\});
        \\revived.keep === 20 &&
        \\!Object.hasOwn(revived, "drop") &&
        \\revived.nested.v === 40
    );
    try expect(ok);
}

fn testJsonStringifyReplacerSpaceToJson(allocator: std.mem.Allocator) !void {
    const ok = try evalBool(allocator,
        \\const custom = { toJSON() { return { ok: true, n: 7 }; } };
        \\const sBasic = JSON.stringify({ a: 1, b: undefined, c: [1, undefined, NaN, Infinity], d: custom });
        \\const sReplacerFn = JSON.stringify({ a: 1, b: 2, secret: 9 }, (k, v) => k === "secret" ? undefined : v);
        \\const sReplacerArr = JSON.stringify({ a: 1, b: 2, c: 3 }, ["c", "a"]);
        \\const sPretty = JSON.stringify({ x: [1, 2], empty: {} }, null, 2);
        \\sBasic === '{"a":1,"c":[1,null,null,null],"d":{"ok":true,"n":7}}' &&
        \\sReplacerFn === '{"a":1,"b":2}' &&
        \\sReplacerArr === '{"c":3,"a":1}' &&
        \\sPretty === '{\n  "x": [\n    1,\n    2\n  ],\n  "empty": {}\n}'
    );
    try expect(ok);
}

fn testJsonCircularAndBudgets(allocator: std.mem.Allocator) !void {
    var eng = try js.Engine.init(allocator, .{
        .max_json_depth = 8,
        .max_json_bytes = 256,
    });
    defer eng.deinit();

    const val = try eng.eval(
        \\function catches(name, fn) {
        \\  try { fn(); return false; } catch (e) { return e.name === name; }
        \\}
        \\const cycObj = { name: "loop" };
        \\cycObj.self = cycObj;
        \\const cycArr = [1];
        \\cycArr.push(cycArr);
        \\const deepJson = "[[[[[[[[[1]]]]]]]]]";
        \\const deepObj = { a: { a: { a: { a: { a: { a: { a: { a: { a: 1 } } } } } } } } };
        \\const bigStr = "x".repeat(300);
        \\catches("TypeError", () => JSON.stringify(cycObj)) &&
        \\catches("TypeError", () => JSON.stringify(cycArr)) &&
        \\catches("RangeError", () => JSON.parse(deepJson)) &&
        \\catches("RangeError", () => JSON.parse('"' + bigStr + '"')) &&
        \\catches("RangeError", () => JSON.stringify(deepObj)) &&
        \\catches("RangeError", () => JSON.stringify(bigStr))
    );
    if (val != .bool_val) return error.ExpectedBool;
    try expect(val.bool_val);
}

fn testObjectHasOwnEntriesFromEntries(allocator: std.mem.Allocator) !void {
    const ok = try evalBool(allocator,
        \\const base = { inherited: 1 };
        \\const child = Object.create(base);
        \\child.own = 2;
        \\const fromArr = Object.fromEntries([["x", 10], ["y", 20]]);
        \\const fromParams = Object.fromEntries(new URLSearchParams("a=1&b=two"));
        \\const entriesStr = Object.entries(fromArr).map(p => p[0] + ":" + p[1]).join(",");
        \\const assigned = Object.assign({ k: 0 }, fromArr, { y: 99 });
        \\Object.hasOwn(child, "own") === true &&
        \\Object.hasOwn(child, "inherited") === false &&
        \\Object.hasOwn(child, "missing") === false &&
        \\Object.hasOwn([10, 20], "1") === true &&
        \\Object.hasOwn([10, 20], "5") === false &&
        \\fromArr.x === 10 && fromArr.y === 20 &&
        \\fromParams.a === "1" && fromParams.b === "two" &&
        \\entriesStr === "x:10,y:20" &&
        \\assigned.k === 0 && assigned.x === 10 && assigned.y === 99
    );
    try expect(ok);
}

fn testObjectFreezeAndIsFrozen(allocator: std.mem.Allocator) !void {
    const ok = try evalBool(allocator,
        \\function catches(name, fn) {
        \\  try { fn(); return false; } catch (e) { return e.name === name; }
        \\}
        \\const obj = { a: 1 };
        \\const beforeFreeze = Object.isFrozen(obj);
        \\const returned = Object.freeze(obj);
        \\obj.a = 2;
        \\obj.b = 3;
        \\delete obj.a;
        \\const arr = Object.freeze([1, 2, 3]);
        \\arr[0] = 99;
        \\beforeFreeze === false &&
        \\returned === obj &&
        \\Object.isFrozen(obj) === true &&
        \\obj.a === 1 &&
        \\!Object.hasOwn(obj, "b") &&
        \\Object.isFrozen(arr) === true &&
        \\arr[0] === 1 &&
        \\catches("TypeError", () => arr.push(4)) &&
        \\catches("TypeError", () => arr.pop()) &&
        \\catches("TypeError", () => arr.shift()) &&
        \\catches("TypeError", () => arr.unshift(0)) &&
        \\catches("TypeError", () => arr.splice(0, 1)) &&
        \\catches("TypeError", () => arr.sort()) &&
        \\Object.isFrozen(42) === true &&
        \\Object.isFrozen("hi") === true
    );
    try expect(ok);
}

fn testArrayFlatFlatMapAt(allocator: std.mem.Allocator) !void {
    const ok = try evalBool(allocator,
        \\const f1 = [1, [2, 3], [4, [5]]].flat();
        \\const f2 = [1, [2, [3, [4]]]].flat(2);
        \\const fInf = [1, [2, [3, [4]]]].flat(Infinity);
        \\const f0 = [1, [2]].flat(0);
        \\const fm = [1, 2, 3].flatMap(x => [x, x * 10]);
        \\const atArr = [10, 20, 30];
        \\JSON.stringify(f1) === "[1,2,3,4,[5]]" &&
        \\JSON.stringify(f2) === "[1,2,3,[4]]" &&
        \\JSON.stringify(fInf) === "[1,2,3,4]" &&
        \\JSON.stringify(f0) === "[1,[2]]" &&
        \\JSON.stringify(fm) === "[1,10,2,20,3,30]" &&
        \\atArr.at(0) === 10 &&
        \\atArr.at(-1) === 30 &&
        \\atArr.at(-3) === 10 &&
        \\atArr.at(5) === undefined &&
        \\atArr.at(-4) === undefined
    );
    try expect(ok);
}

fn testArrayFindIndexReduceRight(allocator: std.mem.Allocator) !void {
    const ok = try evalBool(allocator,
        \\function catches(name, fn) {
        \\  try { fn(); return false; } catch (e) { return e.name === name; }
        \\}
        \\const fi1 = [10, 20, 30, 20].findIndex(x => x === 20);
        \\const fi2 = [10, 20].findIndex(x => x > 100);
        \\const rr1 = ["a", "b", "c"].reduceRight((acc, v) => acc + v);
        \\const rr2 = [1, 2, 3].reduceRight((acc, v) => acc + ":" + v, "S");
        \\fi1 === 1 &&
        \\fi2 === -1 &&
        \\rr1 === "cba" &&
        \\rr2 === "S:3:2:1" &&
        \\catches("TypeError", () => [].reduceRight((a, b) => a + b))
    );
    try expect(ok);
}

fn testStringAtPadRepeatTrim(allocator: std.mem.Allocator) !void {
    const ok = try evalBool(allocator,
        \\function catches(name, fn) {
        \\  try { fn(); return false; } catch (e) { return e.name === name; }
        \\}
        \\const s = "hello";
        \\s.at(0) === "h" &&
        \\s.at(-1) === "o" &&
        \\s.at(10) === undefined &&
        \\s.at(-10) === undefined &&
        \\"5".padStart(3, "0") === "005" &&
        \\"abc".padStart(6, "12") === "121abc" &&
        \\"abc".padStart(2, "0") === "abc" &&
        \\"5".padEnd(3, "0") === "500" &&
        \\"abc".padEnd(6, "12") === "abc121" &&
        \\"ab".repeat(3) === "ababab" &&
        \\"ab".repeat(0) === "" &&
        \\catches("RangeError", () => "ab".repeat(-1)) &&
        \\"  \t\nhi  \n".trimStart() === "hi  \n" &&
        \\"  \t\nhi  \n".trimEnd() === "  \t\nhi"
    );
    try expect(ok);
}

fn testStringSubstringAndReplaceAll(allocator: std.mem.Allocator) !void {
    const ok = try evalBool(allocator,
        \\function catches(name, fn) {
        \\  try { fn(); return false; } catch (e) { return e.name === name; }
        \\}
        \\"abcdef".substring(1, 4) === "bcd" &&
        \\"abcdef".substring(4, 1) === "bcd" &&
        \\"abcdef".substring(-2, 3) === "abc" &&
        \\"a-b-c-b".replaceAll("b", "X") === "a-X-c-X" &&
        \\"ab".replaceAll("", "-") === "-a-b-" &&
        \\"a1b2c3".replaceAll(/\d/g, "#") === "a#b#c#" &&
        \\catches("TypeError", () => "a1b2".replaceAll(/\d/, "#"))
    );
    try expect(ok);
}

fn testUrlParseNormalizeAndRelative(allocator: std.mem.Allocator) !void {
    const ok = try evalBool(allocator,
        \\function catches(name, fn) {
        \\  try { fn(); return false; } catch (e) { return e.name === name; }
        \\}
        \\const u = new URL("https://Example.COM:443/a/b/../c?x=1&y=hello+world#sec");
        \\const rel = new URL("../api/v2?q=test#top", "http://localhost:8080/app/page.html");
        \\(u instanceof URL) &&
        \\u.protocol === "https:" &&
        \\u.hostname === "example.com" &&
        \\u.port === "" &&
        \\u.host === "example.com" &&
        \\u.origin === "https://example.com" &&
        \\u.pathname === "/a/c" &&
        \\u.search === "?x=1&y=hello+world" &&
        \\u.hash === "#sec" &&
        \\u.href === "https://example.com/a/c?x=1&y=hello+world#sec" &&
        \\u.toString() === u.href &&
        \\JSON.stringify(u) === '"' + u.href + '"' &&
        \\rel.origin === "http://localhost:8080" &&
        \\rel.host === "localhost:8080" &&
        \\rel.port === "8080" &&
        \\rel.pathname === "/api/v2" &&
        \\rel.search === "?q=test" &&
        \\rel.hash === "#top" &&
        \\catches("TypeError", () => new URL("not a valid url")) &&
        \\catches("TypeError", () => new URL("/rel", "also-invalid"))
    );
    try expect(ok);
}

fn testUrlSearchParamsLiveSync(allocator: std.mem.Allocator) !void {
    const ok = try evalBool(allocator,
        \\const u = new URL("https://example.com/a/c?x=1&y=hello+world#sec");
        \\const sp = u.searchParams;
        \\const beforeOk = (sp instanceof URLSearchParams) && sp.get("y") === "hello world" && sp.size === 2;
        \\sp.append("x", "2");
        \\sp.set("z", "a b");
        \\const mutOk =
        \\  sp.getAll("x").join(",") === "1,2" &&
        \\  u.search === "?x=1&y=hello+world&x=2&z=a+b" &&
        \\  u.href === "https://example.com/a/c?x=1&y=hello+world&x=2&z=a+b#sec";
        \\u.search = "?fresh=yes";
        \\u.hash = "newfrag";
        \\u.pathname = "docs/index.html";
        \\const setOk =
        \\  sp.get("fresh") === "yes" &&
        \\  sp.size === 1 &&
        \\  u.hash === "#newfrag" &&
        \\  u.pathname === "/docs/index.html";
        \\beforeOk && mutOk && setOk
    );
    try expect(ok);
}

fn testUrlSearchParamsConstructorsAndIteration(allocator: std.mem.Allocator) !void {
    const ok = try evalBool(allocator,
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
        \\pairs.join("&") === "a=1&b=2&b=3" &&
        \\visited.join(",") === "a:1,b:2,b:3" &&
        \\p1.has("b", "3") === true &&
        \\p1.has("b", "2") === false &&
        \\p1.toString() === "a=1&b=3" &&
        \\pObj.toString() === "k1=v1&k2=v+2" &&
        \\pObj.keys().join(",") === "k1,k2" &&
        \\pObj.values().join(",") === "v1,v 2" &&
        \\pObj.entries().length === 2
    );
    try expect(ok);
}

fn testDateNowDeterministicClock(allocator: std.mem.Allocator) !void {
    var eng = try js.Engine.init(allocator, .{
        .initial_now_ms = 1_700_000_000_000,
    });
    defer eng.deinit();

    try expectEq(i64, 1_700_000_000_000, eng.nowMs());
    const t0 = try eng.eval("Date.now()");
    if (t0 != .number) return error.ExpectedNumber;
    try expectApproxF64(1_700_000_000_000.0, t0.number, 0.0);

    eng.advanceNowMs(5_500);
    try expectEq(i64, 1_700_000_005_500, eng.nowMs());
    const t1 = try eng.eval("Date.now()");
    if (t1 != .number) return error.ExpectedNumber;
    try expectApproxF64(1_700_000_005_500.0, t1.number, 0.0);

    eng.setNowMs(42);
    try expectEq(i64, 42, eng.nowMs());
    const t2 = try eng.eval("Date.now()");
    if (t2 != .number) return error.ExpectedNumber;
    try expectApproxF64(42.0, t2.number, 0.0);
}

fn testAsyncAwaitTryCatchFinally(allocator: std.mem.Allocator) !void {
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

fn testDestructuringNestedObjectRest(allocator: std.mem.Allocator) !void {
    const ok = try evalBool(allocator,
        \\const { a: { b, c = 9 }, ...rest } = { a: { b: 4 }, x: 1, y: 2 };
        \\b === 4 && c === 9 && rest.x === 1 && rest.y === 2 && !Object.hasOwn(rest, "a")
    );
    try expect(ok);
}

fn testSymbolIteratorProtocolForOf(allocator: std.mem.Allocator) !void {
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

fn testTypedArrayArrayBufferDataView(allocator: std.mem.Allocator) !void {
    const ok = try evalBool(allocator,
        \\const buf = new ArrayBuffer(8);
        \\const view = new DataView(buf);
        \\view.setUint32(0, 0x12345678, false);
        \\view.setUint32(4, 0x9abcdef0, true);
        \\const bytes = new Uint8Array(buf);
        \\bytes[0] === 0x12 &&
        \\bytes[3] === 0x78 &&
        \\view.getUint32(0, false) === 0x12345678 &&
        \\view.getUint32(4, true) === 0x9abcdef0
    );
    try expect(ok);
}

fn testTextEncoderDecoderUtf8(allocator: std.mem.Allocator) !void {
    const ok = try evalBool(allocator,
        \\const enc = new TextEncoder();
        \\const dec = new TextDecoder();
        \\const bytes = enc.encode("zig-web");
        \\bytes.length === 7 && bytes[0] === 122 && dec.decode(bytes) === "zig-web"
    );
    try expect(ok);
}

fn testPromiseAnyAndAggregateError(allocator: std.mem.Allocator) !void {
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

pub const cases = [_]TestCase{
    .{
        .subsystem = .js_engine,
        .id = "js/lexical-scoping-closures",
        .name = "Lexical block scoping, shadowing, and arrow closures",
        .upstream_path = "test262/language/block-scope/shadowing/let-declaration-shadowing-catch-parameter.js",
        .source_suite = .test262,
        .run_fn = testLexicalScopingAndClosures,
    },
    .{
        .subsystem = .js_engine,
        .id = "js/prototypes-object-statics",
        .name = "Object.create prototype chain, hasOwnProperty, keys/values/assign",
        .upstream_path = "test262/built-ins/Object/create/15.2.3.5-4-1.js",
        .source_suite = .test262,
        .run_fn = testPrototypesAndObjectStatics,
    },
    .{
        .subsystem = .js_engine,
        .id = "js/classes-extends-super",
        .name = "ES6 class declarations, extends inheritance, and super()",
        .upstream_path = "test262/language/statements/class/subclass/builtin-objects/Object/regular-subclassing.js",
        .source_suite = .test262,
        .run_fn = testClassesAndInheritance,
    },
    .{
        .subsystem = .js_engine,
        .id = "js/destructuring-spread-rest",
        .name = "Array/object destructuring, default values, spread, and rest params",
        .upstream_path = "test262/language/expressions/assignment/dstr/array-elem-init-simple-no-strict.js",
        .source_suite = .test262,
        .run_fn = testDestructuringSpreadRestAndArrows,
    },
    .{
        .subsystem = .js_engine,
        .id = "js/builtins-array-string-map-set-json",
        .name = "Array/String/Map/Set/JSON standard library methods",
        .upstream_path = "test262/built-ins/Map/prototype/set/returns-this.js",
        .source_suite = .test262,
        .run_fn = testArrayStringMapSetJsonBuiltins,
    },
    .{
        .subsystem = .js_engine,
        .id = "js/promise-microtasks-try-catch-finally",
        .name = "Promise microtask ordering and try/catch/finally exception unwinding",
        .upstream_path = "test262/built-ins/Promise/prototype/then/invoke-resolve-fn-after-current-job.js",
        .source_suite = .test262,
        .run_fn = testPromiseMicrotasksAndTryCatchFinally,
    },
    .{
        .subsystem = .js_engine,
        .id = "js/instruction-fuel-limit",
        .name = "Bounded instruction fuel terminates infinite loops cleanly",
        .upstream_path = "test262/language/statements/while/S12.6.2_A1.js",
        .source_suite = .test262,
        .run_fn = testInstructionFuelBound,
    },
    .{
        .subsystem = .js_engine,
        .id = "js/regexp-constructor-test",
        .name = "RegExp constructor and RegExp.prototype.test",
        .upstream_path = "test262/built-ins/RegExp/prototype/test/S15.10.6.3_A1_T1.js",
        .source_suite = .test262,
        .run_fn = testRegExpLiteralAndExec,
    },
    .{
        .subsystem = .js_engine,
        .id = "js/regexp-literals-and-division",
        .name = "RegExp literals vs division disambiguation, flags, and constructor cloning",
        .upstream_path = "test262/language/literals/regexp/S7.8.5_A1.1_T1.js",
        .source_suite = .test262,
        .run_fn = testRegExpLiteralsAndDivisionDisambiguation,
    },
    .{
        .subsystem = .js_engine,
        .id = "js/regexp-exec-captures-and-global-lastindex",
        .name = "RegExp.prototype.exec captures, optional groups, and global lastIndex",
        .upstream_path = "test262/built-ins/RegExp/prototype/exec/S15.10.6.2_A1_T1.js",
        .source_suite = .test262,
        .run_fn = testRegExpExecCapturesAndGlobalLastIndex,
    },
    .{
        .subsystem = .js_engine,
        .id = "js/regexp-string-match-replace-split",
        .name = "String.prototype.match, replace ($1/$&/callback), and split with RegExp",
        .upstream_path = "test262/built-ins/String/prototype/replace/S15.5.4.11_A1_T1.js",
        .source_suite = .test262,
        .run_fn = testRegExpStringMatchReplaceSplit,
    },
    .{
        .subsystem = .js_engine,
        .id = "js/regexp-flags-anchors-lazy-boundaries",
        .name = "RegExp multiline /m, dotAll /s, word boundaries, and lazy quantifiers",
        .upstream_path = "test262/built-ins/RegExp/dotall/basic.js",
        .source_suite = .test262,
        .run_fn = testRegExpFlagsAnchorsLazyBoundaries,
    },
    .{
        .subsystem = .js_engine,
        .id = "js/regexp-invalid-syntax-errors",
        .name = "Invalid RegExp patterns and duplicate/unknown flags throw SyntaxError",
        .upstream_path = "test262/built-ins/RegExp/S15.10.4.1_A9_T1.js",
        .source_suite = .test262,
        .run_fn = testRegExpInvalidSyntaxErrors,
    },
    .{
        .subsystem = .js_engine,
        .id = "js/regexp-redos-step-budget",
        .name = "Adversarial ReDoS pattern fails closed under bounded step budget",
        .upstream_path = "test262/built-ins/RegExp/prototype/exec/quantifier-greedy-backtrack.js",
        .source_suite = .test262,
        .run_fn = testRegExpRedosStepBudget,
    },
    .{
        .subsystem = .js_engine,
        .id = "js/json-parse-rfc8259-escapes-nested",
        .name = "RFC 8259 JSON.parse nested structures, numbers, escapes, and surrogate pairs",
        .upstream_path = "test262/built-ins/JSON/parse/15.12.2-2-1.js",
        .source_suite = .test262,
        .run_fn = testJsonParseRfc8259EscapesNested,
    },
    .{
        .subsystem = .js_engine,
        .id = "js/json-parse-invalid-syntax-errors",
        .name = "Strict RFC 8259 malformed JSON rejections throw SyntaxError",
        .upstream_path = "test262/built-ins/JSON/parse/text-invalid-syntax.js",
        .source_suite = .test262,
        .run_fn = testJsonParseInvalidSyntaxErrors,
    },
    .{
        .subsystem = .js_engine,
        .id = "js/json-parse-reviver",
        .name = "JSON.parse reviver transforms values and deletes undefined keys",
        .upstream_path = "test262/built-ins/JSON/parse/reviver-object-delete-err.js",
        .source_suite = .test262,
        .run_fn = testJsonParseReviver,
    },
    .{
        .subsystem = .js_engine,
        .id = "js/json-stringify-replacer-space-tojson",
        .name = "JSON.stringify toJSON, replacer fn/array, and pretty space indentation",
        .upstream_path = "test262/built-ins/JSON/stringify/value-tojson-result.js",
        .source_suite = .test262,
        .run_fn = testJsonStringifyReplacerSpaceToJson,
    },
    .{
        .subsystem = .js_engine,
        .id = "js/json-circular-and-budgets",
        .name = "JSON circular reference TypeError and bounded depth/bytes RangeError",
        .upstream_path = "test262/built-ins/JSON/stringify/value-object-circular.js",
        .source_suite = .test262,
        .run_fn = testJsonCircularAndBudgets,
    },
    .{
        .subsystem = .js_engine,
        .id = "js/object-hasown-entries-fromentries",
        .name = "Object.hasOwn, Object.entries, Object.fromEntries, and Object.assign",
        .upstream_path = "test262/built-ins/Object/hasOwn/hasown.js",
        .source_suite = .test262,
        .run_fn = testObjectHasOwnEntriesFromEntries,
    },
    .{
        .subsystem = .js_engine,
        .id = "js/object-freeze-and-isfrozen",
        .name = "Object.freeze and Object.isFrozen immutability on objects, arrays, and primitives",
        .upstream_path = "test262/built-ins/Object/freeze/15.2.3.9-2-1.js",
        .source_suite = .test262,
        .run_fn = testObjectFreezeAndIsFrozen,
    },
    .{
        .subsystem = .js_engine,
        .id = "js/array-flat-flatmap-at",
        .name = "Array.prototype.flat (0/1/2/Infinity), flatMap, and at() negative indexing",
        .upstream_path = "test262/built-ins/Array/prototype/flat/depth-integer-clamp.js",
        .source_suite = .test262,
        .run_fn = testArrayFlatFlatMapAt,
    },
    .{
        .subsystem = .js_engine,
        .id = "js/array-findindex-reduceright",
        .name = "Array.prototype.findIndex and reduceRight (incl. empty-array TypeError)",
        .upstream_path = "test262/built-ins/Array/prototype/reduceRight/15.4.4.22-8-c-1.js",
        .source_suite = .test262,
        .run_fn = testArrayFindIndexReduceRight,
    },
    .{
        .subsystem = .js_engine,
        .id = "js/string-at-pad-repeat-trim",
        .name = "String.prototype.at, padStart/padEnd, repeat, trimStart, and trimEnd",
        .upstream_path = "test262/built-ins/String/prototype/padStart/normal-operation.js",
        .source_suite = .test262,
        .run_fn = testStringAtPadRepeatTrim,
    },
    .{
        .subsystem = .js_engine,
        .id = "js/string-substring-and-replaceall",
        .name = "String.prototype.substring clamping/swapping and replaceAll (string + /g RegExp)",
        .upstream_path = "test262/built-ins/String/prototype/replaceAll/searchValue-replacer-RegExp-call.js",
        .source_suite = .test262,
        .run_fn = testStringSubstringAndReplaceAll,
    },
    .{
        .subsystem = .js_engine,
        .id = "js/url-parse-normalize-and-relative",
        .name = "WHATWG URL parsing, host normalization, relative resolution, and invalid TypeError",
        .upstream_path = "wpt/url/url-constructor.any.js",
        .source_suite = .wpt,
        .run_fn = testUrlParseNormalizeAndRelative,
    },
    .{
        .subsystem = .js_engine,
        .id = "js/url-searchparams-live-sync",
        .name = "Live bidirectional URL.searchParams synchronization and URL setters",
        .upstream_path = "wpt/url/url-searchparams.any.js",
        .source_suite = .wpt,
        .run_fn = testUrlSearchParamsLiveSync,
    },
    .{
        .subsystem = .js_engine,
        .id = "js/urlsearchparams-constructors-and-iteration",
        .name = "Standalone URLSearchParams constructors, sort, delete/has value filter, and iteration",
        .upstream_path = "wpt/url/urlsearchparams-constructor.any.js",
        .source_suite = .wpt,
        .run_fn = testUrlSearchParamsConstructorsAndIteration,
    },
    .{
        .subsystem = .js_engine,
        .id = "js/date-now-deterministic-clock",
        .name = "Date.now() deterministic virtual clock initialization, advance, and set",
        .upstream_path = "test262/built-ins/Date/now/15.9.4.4-0-1.js",
        .source_suite = .test262,
        .run_fn = testDateNowDeterministicClock,
    },
    .{
        .subsystem = .js_engine,
        .id = "js/async-await-try-catch-finally",
        .name = "ES2017 async/await promise resolution, rejection catch, and finally",
        .upstream_path = "test262/language/statements/async-function/try-catch-await-reject.js",
        .source_suite = .test262,
        .run_fn = testAsyncAwaitTryCatchFinally,
    },
    .{
        .subsystem = .js_engine,
        .id = "js/destructuring-nested-object-rest",
        .name = "ES2018 nested object destructuring with default values and object rest",
        .upstream_path = "test262/language/expressions/assignment/dstr/obj-rest-nested-obj.js",
        .source_suite = .test262,
        .run_fn = testDestructuringNestedObjectRest,
    },
    .{
        .subsystem = .js_engine,
        .id = "js/symbol-iterator-protocol-for-of",
        .name = "ES6 Symbol, Symbol.for/keyFor, and custom [Symbol.iterator] for..of protocol",
        .upstream_path = "test262/built-ins/Symbol/iterator/prop-desc.js",
        .source_suite = .test262,
        .run_fn = testSymbolIteratorProtocolForOf,
    },
    .{
        .subsystem = .js_engine,
        .id = "js/typedarray-arraybuffer-dataview",
        .name = "ArrayBuffer, DataView big/little-endian accessors, and Uint8Array views",
        .upstream_path = "test262/built-ins/DataView/prototype/getUint32/return-values.js",
        .source_suite = .test262,
        .run_fn = testTypedArrayArrayBufferDataView,
    },
    .{
        .subsystem = .js_engine,
        .id = "js/text-encoder-decoder-utf8",
        .name = "WHATWG Encoding TextEncoder and TextDecoder UTF-8 round-trip",
        .upstream_path = "wpt/encoding/textencoder-constructor-non-utf.any.js",
        .source_suite = .wpt,
        .run_fn = testTextEncoderDecoderUtf8,
    },
    .{
        .subsystem = .js_engine,
        .id = "js/promise-any-aggregate-error",
        .name = "ES2021 Promise.any fulfillment race and AggregateError rejection",
        .upstream_path = "test262/built-ins/Promise/any/reject-all-mixed.js",
        .source_suite = .test262,
        .run_fn = testPromiseAnyAndAggregateError,
    },
};
