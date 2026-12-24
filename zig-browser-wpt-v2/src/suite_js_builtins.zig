const std = @import("std");
const js = @import("js_v2");
const suite_js_language = @import("suite_js_language.zig");
const runner = @import("runner.zig");

const evalBool = suite_js_language.evalBool;
const expect = runner.expect;

pub fn testArrayStringMapSetJsonBuiltins(allocator: std.mem.Allocator) !void {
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

pub fn testJsonParseRfc8259EscapesNested(allocator: std.mem.Allocator) !void {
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

pub fn testJsonParseInvalidSyntaxErrors(allocator: std.mem.Allocator) !void {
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

pub fn testJsonParseReviver(allocator: std.mem.Allocator) !void {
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

pub fn testJsonStringifyReplacerSpaceToJson(allocator: std.mem.Allocator) !void {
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

pub fn testJsonCircularAndBudgets(allocator: std.mem.Allocator) !void {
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

pub fn testObjectHasOwnEntriesFromEntries(allocator: std.mem.Allocator) !void {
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

pub fn testObjectFreezeAndIsFrozen(allocator: std.mem.Allocator) !void {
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

pub fn testArrayFlatFlatMapAt(allocator: std.mem.Allocator) !void {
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

pub fn testArrayFindIndexReduceRight(allocator: std.mem.Allocator) !void {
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

pub fn testStringAtPadRepeatTrim(allocator: std.mem.Allocator) !void {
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

pub fn testStringSubstringAndReplaceAll(allocator: std.mem.Allocator) !void {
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
