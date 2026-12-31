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

/// Every line must give `true`.
fn expectAll(lines: []const []const u8) !void {
    for (lines) |line| {
        var eng = try js.Engine.init(testing.allocator, .{});
        defer eng.deinit();
        const res = eng.eval(line) catch |err| {
            std.debug.print("{s}\nfailed: {s}\n", .{ line, @errorName(err) });
            return err;
        };
        testing.expect(res == .bool_val and res.bool_val) catch |err| {
            std.debug.print("{s}\ngave false\n", .{line});
            return err;
        };
    }
}

test "a reviver sees the source of primitives that nobody replaced" {
    try expectAll(&.{
        "var log = []; JSON.parse('{\"a\": 1.0, \"b\": [-0, \"x\\\\n\"], \"a\": 2e1}', (k, v, c) => { log.push(k + ':' + c.source); return v; }); log.join('|') === 'a:2e1|0:-0|1:\"x\\\\n\"|b:undefined|:undefined'",
        "var log = []; JSON.parse('[1, [2], 3]', function (k, v, c) { if (k === '0' && log.length === 0) { this[1] = 2; this[2] = 3; } log.push(c.source); return v; }); log.join() === '1,,3,'",
        "JSON.parse('[1, 2, 3]', (k, v) => k === '1' ? undefined : v).hasOwnProperty(1) === false",
        "var log = []; JSON.parse('[1, [2, 3]]', function (k, v) { if (v === 1) this[1] = new Proxy([2, 3], { set() { throw 1; }, defineProperty(t, k, d) { log.push(k + d.value + d.enumerable + d.writable + d.configurable); return false; } }); return v; }); log.join() === '02truetruetrue,13truetruetrue'",
        "var o = JSON.parse('{\"a\": 1, \"b\": 2}', function (k, v) { if (k === 'a') Object.defineProperty(this, 'b', { value: 5, configurable: false }); return k === 'b' ? 9 : v; }); o.b === 5",
        "var r; try { JSON.parse('[1]', () => { throw new RangeError('x'); }); } catch (e) { r = e.message; } r === 'x' && JSON.parse('1', {}) === 1",
    });
}

test "JSON record prefixes, escaped keys and live values" {
    try expectAll(&.{
        \\const rows = JSON.parse('[{"a":1,"b":2},{"a":-0,"a":3,"\\u0062":"\\ud800"},{"a":-0,"b":"\\ud83d\\ude00","10":0,"2":1}]');
        \\Object.is(rows[2].a, -0) && JSON.stringify(rows) === '[{"a":1,"b":2},{"a":3,"b":"\\ud800"},{"2":1,"10":0,"a":0,"b":"\u{1f600}"}]'
        ,
        \\const obj = { first: { toJSON() {
        \\  delete obj.second; obj.extra = 9;
        \\  Object.defineProperty(obj, 'third', {get(){return 7}, enumerable:false});
        \\  return 1;
        \\}}, second: 2, third: 3 };
        \\JSON.stringify(obj) === '{"first":1,"third":7}'
        ,
        \\const data = [{x:[1]}, {x:{toJSON(){Array.prototype.toJSON = () => 9; return 2}}}, {x:[3]}];
        \\JSON.stringify(data) === '[{"x":[1]},{"x":2},{"x":9}]'
        ,
        \\const ns = [-0, 1e-7, 1e-6, -0.0000012345678901234567, 1.25, 1.0000000000000002, 1e20, 1e21];
        \\JSON.stringify(ns) === '[' + ns.map(String).join(',') + ']'
        ,
        \\const rows = JSON.parse('[{"x":1,"y":2},{"x":-0,"y":3.00}]', (k,v,c) => k==='y' ? c.source : v);
        \\Object.is(rows[1].x, -0) && rows[1].y === '3.00'
        ,
    });
}

test "large JSON arrays retain short strings after collection" {
    var eng = try js.Engine.init(testing.allocator, .{ .max_instructions = 5_000_000 });
    defer eng.deinit();
    _ = try eng.eval(
        \\const input = Array.from({length: 32000}, (_,i) => "label-" + (i % 3000));
        \\const parsed = JSON.parse(JSON.stringify(input));
    );
    eng.inner.collect();
    try testing.expect((try eng.eval("parsed.length === input.length && parsed.every((s,i) => s === input[i])")).bool_val);
}

test "raw JSON" {
    try expectAll(&.{
        "JSON.stringify({ n: JSON.rawJSON('12345678901234567890'), s: JSON.rawJSON('\"a\"') }) === '{\"n\":12345678901234567890,\"s\":\"a\"}'",
        "var raw = JSON.rawJSON('1'); JSON.isRawJSON(raw) && !JSON.isRawJSON({ rawJSON: '1' }) && Object.isFrozen(raw) && Object.getPrototypeOf(raw) === null && raw.rawJSON === '1'",
        "['', ' 1', '1\\n', '{}', '[]', '1 2', 'x'].every((t) => { try { JSON.rawJSON(t); } catch (e) { return e.name === 'SyntaxError'; } })",
    });
}

test "stringify reads what the standard reads" {
    try expectAll(&.{
        "JSON.stringify(new Proxy([1, new Proxy({ a: 1 }, {})], {})) === '[1,{\"a\":1}]' && JSON.stringify({ s: Symbol(), f() {}, x: [Symbol()] }) === '{\"x\":[null]}'",
        "JSON.stringify({ b: 1, a: 2, 1: 3 }, [new String('a'), new Number(1), 'a', {}, null]) === '{\"a\":2,\"1\":3}'",
        "JSON.stringify(Object.create({ a: 1 }), ['a']) === '{\"a\":1}' && JSON.stringify({ a: 1, b: 2 }, new Proxy(['b'], {})) === '{\"b\":2}'",
        "Number.prototype.toJSON = function () { return 'n'; }; JSON.stringify([1]) === '[1]' && JSON.stringify(new Number(1)) === '\"n\"'",
        "Function.prototype.toJSON = () => 'f'; JSON.stringify({ f() {} }) === '{\"f\":\"f\"}' && JSON.stringify(new Map([[1, 2]])) === '{}'",
        "var o = { a: 1, get b() { delete this.c; return 2; }, c: 3 }; JSON.stringify(o) === '{\"a\":1,\"b\":2}' && JSON.stringify(undefined) === undefined",
        "JSON[Symbol.toStringTag] === 'JSON' && JSON.stringify(new URL('https://a.example/x')) === '\"https://a.example/x\"'",
    });
}

test "numbers of any length are the nearest ones" {
    try expectAll(&.{
        "JSON.parse('[0.1, 123456.789012345, 999999999999999, 0.000000000000001, 100.25]').every((n, i) => n === [0.1, 123456.789012345, 999999999999999, 1e-15, 100.25][i])",
        "JSON.parse('[1234567890123456789, 0.12345678901234567, 5e-324, 1E400, -2.5e+3]').every((n, i) => n === [1234567890123456789, 0.12345678901234567, 5e-324, 1 / 0, -2500][i])",
        "Object.is(JSON.parse('-0'), -0) && Object.is(JSON.parse('-0.00'), -0) && JSON.parse(' 0 ') === 0",
        "['-', '00', '1.e1', '1e', '1e+', '0x1', '1 1', '-a'].every((t) => { try { JSON.parse(t); } catch (e) { return e.name === 'SyntaxError'; } })",
    });
}

test "an object keeps the last of equal keys, however many it has" {
    try expectAll(&.{
        "var o = JSON.parse('{\"a\": 1, \"b\": 2, \"\\\\u0061\": 3}'); Object.keys(o).join() === 'a,b' && o.a === 3",
        "var t = []; for (var i = 0; i < 100; i++) t.push('\"k' + i % 60 + '\":' + i); var o = JSON.parse('{' + t + '}'); Object.keys(o).length === 60 && o.k0 === 60 && o.k39 === 99 && o.k40 === 40 && Object.keys(o)[59] === 'k59'",
        "var a = JSON.parse('[{\"x\": 1, \"y\": 1}, {\"x\": 2, \"y\": 2}]'); a[0].x = 5; delete a[0].y; a[1].x === 2 && a[1].y === 2 && a[0].y === undefined",
        "var o = JSON.parse('{\"__proto__\": [1], \"3\": 0, \"1\": 0}'); Object.keys(o).join() === '1,3,__proto__' && Object.getPrototypeOf(o) === Object.prototype",
    });
}

test "strings are cut at every special character" {
    try expectAll(&.{
        "var ok = true; for (var i = 0; i < 40; i++) for (var c of ['\"', '\\\\', '\\n', '\\x01', '\\ud7a3', '\\ud800', '\\u{1F600}', '\\x7f']) { var s = 'x'.repeat(i) + c + 'y'.repeat(20) + c; ok = ok && JSON.parse(JSON.stringify(s)) === s && JSON.parse(JSON.stringify([s]))[0] === s; } ok",
        "JSON.stringify('x'.repeat(20) + '\\ud800' + 'y'.repeat(20)) === '\"' + 'x'.repeat(20) + '\\\\ud800' + 'y'.repeat(20) + '\"'",
        "JSON.stringify('\\x07\\ud7a3\\ud800\\u2028/') === '\"\\\\u0007\\ud7a3\\\\ud800\\u2028/\"' && JSON.parse('\"\\ud7a3\\ud800\"') === '\\ud7a3\\ud800'",
        "['\"', '\"a', '\"\\\\', '\"\\\\u12', '\"\\\\u12g4\"', '\"\\\\a\"', '\"\\t\"', '[', '[1', '[1,', '{', '{\"a', '{\"a\"', '{\"a\":', '{\"a\":1', '{\"a\":1,', '{a:1}', '', 'nul', '[1,]'].every((t) => { try { JSON.parse(t); } catch (e) { return e.name === 'SyntaxError'; } })",
    });
}

test "a toJSON that appears while stringify runs is seen" {
    try expectAll(&.{
        "var p = {}; var o = [Object.create(p), { toJSON() { p.toJSON = () => 'late'; return 1; } }, Object.create(p)]; JSON.stringify(o) === '[{},1,\"late\"]'",
        "var p = {}; var o = { a: Object.create(p), get b() { p.toJSON = () => 'late'; return 1; }, c: Object.create(p) }; JSON.stringify(o) === '{\"a\":{},\"b\":1,\"c\":\"late\"}'",
        "Array.prototype.toJSON = function (k) { return typeof k + k; }; var r = JSON.stringify({ x: [1], y: { toJSON: (k) => k } }) + JSON.stringify([[1]]); delete Array.prototype.toJSON; r === '{\"x\":\"stringx\",\"y\":\"y\"}\"string\"'",
        "var a = [1]; a.toJSON = () => 2; JSON.stringify([a, [3]]) === '[2,[3]]' && JSON.stringify(Object.create(new Proxy({}, { get: (t, k) => k === 'toJSON' ? () => 7 : undefined }))) === '7'",
        "BigInt.prototype.toJSON = function () { return this + 'n'; }; JSON.stringify([1n]) === '[\"1n\"]'",
        "var o = Object.defineProperty({ a: 1, b: 2, c: 3 }, 'b', { enumerable: false }); JSON.stringify(o) === '{\"a\":1,\"c\":3}' && JSON.stringify([-0, 1e21, 123456789012, -5, 0.5]) === '[0,1e+21,123456789012,-5,0.5]'",
        "JSON.parse('{\"a\": 0, \"b\": [0]}', (k, v) => v === 0 ? -0 : v).b[0] === 0 && Object.is(JSON.parse('[0]', (k, v) => v === 0 ? -0 : v)[0], -0)",
    });
}

test "numbers are written as String writes them" {
    var eng = try js.Engine.init(testing.allocator, .{ .max_instructions = 50_000_000 });
    defer eng.deinit();
    const wrong = try eng.eval(
        \\const wrong = [], check = (n) => { for (const v of [n, -n]) if (JSON.stringify(v) !== String(v) || JSON.stringify({ v }) !== '{"v":' + v + '}') wrong.push(v); };
        \\[0, 1, 9, 10, 0.1, 0.5, 0.25, 0.001, 0.0011, 0.00099, 0.0001, 1e-6, 1e-7, 1.1, 0.1 + 0.2, 1 / 3, 4.35, 1.005, 1.0005, 1.00005, 99999.9999, 99999999999.9999, 1e11 + 0.5, 1e11 - 0.0001,
        \\  2 ** 31, 2 ** 53, 2 ** 53 - 1, 1e15 - 1, 1e15, 999999999999999.5, 1e20, 1e21, 1.5e300, 5e-324].forEach(check);
        \\let x = 7;
        \\for (let i = 0; i < 4000; i++) {
        \\  x = (Math.imul(x, 1103515245) + 12345) & 0x7fffffff;
        \\  for (const by of [1, 10, 100, 1000, 10000, 100000, 3, 1024]) check(x / by);
        \\}
        \\wrong.slice(0, 5).join()
    );
    try testing.expectEqualStrings("", wrong.string.bytes);
}

test "records whose keys or values change on the way" {
    var eng = try js.Engine.init(testing.allocator, .{ .max_instructions = 5_000_000 });
    defer eng.deinit();
    const text = try eng.eval(
        \\const late = { a: { toJSON() { late.b = 5; delete late.c; Object.defineProperty(late, 'd', { get: () => 'got' }); return 1; } }, b: 2, c: 3, d: 4 };
        \\const own = { x: 1, toJSON: () => 'own' }, plain = { x: 1 };
        \\const long = 'k'.repeat(33), many = Object.fromEntries(Array.from({ length: 20 }, (_, i) => ['p' + i, i]));
        \\many.toJSON = () => 'many';
        \\const like = JSON.parse('[{"1":1,"a":2},{"1":3,"a":4},{"1":5,"b":6,"0":7}]');
        \\[JSON.stringify(late), JSON.stringify([plain, own, many]), JSON.stringify({ [long]: 1, 'a"b': 2, '\ud800': 3, u: undefined, z: 4 }),
        \\  JSON.stringify(like), Object.keys(like[2]).join(), like[1][1], [].concat(like.map((o) => o['1'])).join()].join('|').replace(long, 'K')
    );
    try testing.expectEqualStrings("{\"a\":1,\"b\":5,\"d\":\"got\"}|[{\"x\":1},\"own\",\"many\"]|{\"K\":1,\"a\\\"b\":2,\"\\ud800\":3,\"z\":4}|[{\"1\":1,\"a\":2},{\"1\":3,\"a\":4},{\"0\":7,\"1\":5,\"b\":6}]|0,1,b|3|1,3,5", text.string.bytes);
}
