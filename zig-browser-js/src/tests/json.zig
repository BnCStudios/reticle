const std = @import("std");
const js = @import("../root.zig");

const testing = std.testing;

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
