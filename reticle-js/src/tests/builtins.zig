const std = @import("std");
const js = @import("../root.zig");
const numbers = @import("../numbers.zig");
const support = @import("support.zig");

const testing = std.testing;

test "Array and Object builtins" {
    try support.evalStr(testing.allocator,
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

    try support.evalStr(testing.allocator,
        \\const a = { x: 1 };
        \\const b = Object.assign({}, a, { y: 2 });
        \\const proto = { greet() { return "hi"; } };
        \\const child = Object.create(proto);
        \\`${Object.keys(b).join(",")}|${Object.values(b).join(",")}|${Object.entries(b).length}|${child.greet()}`
    , "x,y|1,2|2|hi");
}

test "String, Number, Math, JSON, Map, Set builtins" {
    try support.evalStr(testing.allocator,
        \\const s = "  Hello World  ".trim();
        \\const r = s.replace("World", "Zig").toLowerCase();
        \\const parts = r.split(" ");
        \\`${parts[0]}|${parts[1]}|${s.startsWith("Hello")}|${s.endsWith("World")}|${s.includes("lo")}|${s.indexOf("W")}|${s.slice(0, 5).toUpperCase()}|${s.charAt(1)}`
    , "hello|zig|true|true|true|6|HELLO|e");

    try support.evalStr(testing.allocator,
        \\const parsed = JSON.parse('{"a":1,"b":[true,null,"hi"]}');
        \\parsed.c = Math.max(3, Math.floor(7.9));
        \\JSON.stringify(parsed)
    , "{\"a\":1,\"b\":[true,null,\"hi\"],\"c\":7}");

    try support.evalStr(testing.allocator,
        \\const m = new Map([["a", 1], ["b", 2]]);
        \\m.set("c", 3);
        \\m.delete("a");
        \\const s = new Set([1, 2, 2, 3]);
        \\s.add(4);
        \\s.delete(1);
        \\`${m.size}|${m.get("b")}|${m.has("a")}|${s.size}|${s.has(4)}`
    , "2|2|false|3|true");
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

fn roundedToPowerOfTen(allocator: std.mem.Allocator) !void {
    const digits, const exp = try numbers.significantDigits(allocator, 9.999999999999999e22, 16);
    defer allocator.free(digits);
    try testing.expectEqualStrings("9999999999999999", digits);
    try testing.expectEqual(22, exp);
    const rounded, _ = try numbers.significantDigits(allocator, 9.999999999999999e22, 3);
    allocator.free(rounded);
}

test "significant digits survive running out of memory" {
    try testing.checkAllAllocationFailures(testing.allocator, roundedToPowerOfTen, .{});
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
        \\  [...order.keys()].join(",") === "b,c,a" &&
        \\  [...order.values()].join(",") === "20,3,10" &&
        \\  [...order.entries()].map(e => e[0]).join(",") === "b,c,a" &&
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
        \\  [...fromStr.keys()].join("") === "abc" &&
        \\  [...fromStr.values()].join("") === "abc" &&
        \\  [...fromStr.entries()].map(e => e[0] + ":" + e[1]).join(",") === "a:a,b:b,c:c" &&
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

test "Symbols, Symbol.for/keyFor, Symbol.toStringTag, and custom [Symbol.iterator]" {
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

test "ArrayBuffer, DataView, TypedArrays, TextEncoder, and TextDecoder" {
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

comptime {
    _ = @import("intl.zig");
}
