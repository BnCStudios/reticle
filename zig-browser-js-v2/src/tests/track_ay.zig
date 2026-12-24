//! Track AY test suite: bounded BigInt, AsyncGenerators & `for await ... of`,
//! ES2020-2024 ergonomics (optional chaining short-circuit, logical assignment,
//! Array toReversed/toSorted/with, Error.cause, cycle-safe structuredClone),
//! hostile/budget tests, and FailingAllocator OOM sweeps.

const std = @import("std");
const js = @import("../root.zig");

fn evalExpectBool(source: []const u8, expected: bool) !void {
    var eng = try js.Engine.init(std.testing.allocator, .{});
    defer eng.deinit();
    const res = try eng.eval(source);
    try eng.drainMicrotasks();
    try std.testing.expectEqual(expected, res.isTruthy());
}

fn evalAsyncExpectTrue(source: []const u8) !void {
    var eng = try js.Engine.init(std.testing.allocator, .{});
    defer eng.deinit();
    _ = try eng.eval(source);
    try eng.drainMicrotasks();
    const ok = eng.getGlobal("ok") orelse return error.MissingResult;
    try std.testing.expect(ok == .bool_val and ok.bool_val);
}

test "BigInt literals, conversions, arithmetic, bitwise, comparisons, and toString" {
    try evalExpectBool(
        \\function catches(name, fn) {
        \\  try { fn(); return false; } catch (e) { return e && e.name === name; }
        \\}
        \\
        \\// Literals & typeof & toStringTag
        \\const a = 123_456_789_012_345_678_901_234_567_890n;
        \\const b = 987_654_321_098_765_432_109_876_543_210n;
        \\const hex = 0xff_ffn;
        \\const oct = 0o777n;
        \\const bin = 0b1010_0101n;
        \\const litOk =
        \\  typeof a === "bigint" &&
        \\  Object.prototype.toString.call(a) === "[object BigInt]" &&
        \\  hex === 65535n &&
        \\  oct === 511n &&
        \\  bin === 165n &&
        \\  Boolean(0n) === false &&
        \\  Boolean(1n) === true &&
        \\  Boolean(-1n) === true &&
        \\  Number(42n) === 42 &&
        \\  Number(-42n) === -42;
        \\
        \\// Multi-limb arithmetic
        \\const sum = a + b;
        \\const diff = b - a;
        \\const prod = (1n << 100n) * (1n << 100n);
        \\const bigDiv = (10n ** 40n + 7n) / (10n ** 20n);
        \\const bigMod = (10n ** 40n + 7n) % (10n ** 20n);
        \\let incVar = 10n;
        \\const postInc = incVar++;
        \\const preInc = ++incVar;
        \\const postDec = incVar--;
        \\const obj = { n: 5n };
        \\const objPost = obj.n++;
        \\const arithOk =
        \\  sum.toString() === "1111111110111111111011111111100" &&
        \\  diff.toString() === "864197532086419753208641975320" &&
        \\  prod === (1n << 200n) &&
        \\  bigDiv === (10n ** 20n) &&
        \\  bigMod === 7n &&
        \\  (-7n / 2n) === -3n &&
        \\  (-7n % 2n) === -1n &&
        \\  (7n / -2n) === -3n &&
        \\  (7n % -2n) === 1n &&
        \\  (2n ** 128n).toString(16) === "100000000000000000000000000000000" &&
        \\  ((-2n) ** 3n) === -8n &&
        \\  ((-2n) ** 4n) === 16n &&
        \\  postInc === 10n && preInc === 12n && postDec === 12n && incVar === 11n &&
        \\  objPost === 5n && obj.n === 6n &&
        \\  ("v=" + 99n) === "v=99";
        \\
        \\// Two's complement bitwise & shifts
        \\const bitOk =
        \\  ((-5n) & 3n) === 3n &&
        \\  ((-5n) | 2n) === -5n &&
        \\  ((-5n) ^ 3n) === -8n &&
        \\  ((-5n) & (-3n)) === -7n &&
        \\  (~5n) === -6n &&
        \\  (~(-6n)) === 5n &&
        \\  ((-5n) >> 1n) === -3n &&
        \\  ((-1n) >> 100n) === -1n &&
        \\  (1n << 200n >> 100n) === (1n << 100n) &&
        \\  (16n << -2n) === 4n &&
        \\  (4n >> -2n) === 16n;
        \\
        \\// Conversions & radices & asIntN / asUintN
        \\const convOk =
        \\  BigInt("  -42  ") === -42n &&
        \\  BigInt("") === 0n &&
        \\  BigInt("0x10") === 16n &&
        \\  BigInt("0o10") === 8n &&
        \\  BigInt("0b101") === 5n &&
        \\  BigInt(true) === 1n &&
        \\  BigInt(false) === 0n &&
        \\  BigInt(1e20) === 10n ** 20n &&
        \\  (-255n).toString(16) === "-ff" &&
        \\  (35n).toString(36) === "z" &&
        \\  (123n).valueOf() === 123n &&
        \\  BigInt.asUintN(8, -1n) === 255n &&
        \\  BigInt.asIntN(8, 255n) === -1n &&
        \\  BigInt.asIntN(8, 128n) === -128n &&
        \\  BigInt.asIntN(8, 127n) === 127n;
        \\
        \\// Cross-type comparisons
        \\const cmpOk =
        \\  (1n == 1) && !(1n === 1) &&
        \\  (1n == "1") && (1n == true) && (0n == false) &&
        \\  (1n != 1.5) &&
        \\  (1n < 1.5) && (1n > 0.5) && (-1n > -1.5) && (-1n < -0.5) &&
        \\  (1n < Infinity) && (1n > -Infinity) &&
        \\  !(1n < NaN) && !(1n > NaN) && !(1n <= NaN) && !(1n >= NaN) &&
        \\  (10n ** 30n > 1000000);
        \\
        \\// Spec error cases
        \\const errOk =
        \\  catches("TypeError", () => new BigInt(1)) &&
        \\  catches("TypeError", () => 1n + 1) &&
        \\  catches("TypeError", () => 1n - 1) &&
        \\  catches("TypeError", () => 1n * 2) &&
        \\  catches("TypeError", () => 1n & 1) &&
        \\  catches("TypeError", () => +1n) &&
        \\  catches("TypeError", () => 1n >>> 1n) &&
        \\  catches("TypeError", () => JSON.stringify(1n)) &&
        \\  catches("RangeError", () => 1n / 0n) &&
        \\  catches("RangeError", () => 1n % 0n) &&
        \\  catches("RangeError", () => 2n ** -1n) &&
        \\  catches("RangeError", () => BigInt(1.5)) &&
        \\  catches("RangeError", () => BigInt(NaN)) &&
        \\  catches("RangeError", () => BigInt(Infinity)) &&
        \\  catches("RangeError", () => (10n).toString(1)) &&
        \\  catches("RangeError", () => (10n).toString(37)) &&
        \\  catches("SyntaxError", () => BigInt("not_a_number"));
        \\
        \\litOk && arithOk && bitOk && convOk && cmpOk && errOk;
    , true);
}

test "BigInt Value size invariant and hostile limb budget enforcement" {
    comptime {
        std.debug.assert(@sizeOf(js.Value) <= 16);
    }

    try evalExpectBool(
        \\function catches(name, fn) {
        \\  try { fn(); return false; } catch (e) { return e && e.name === name; }
        \\}
        \\catches("RangeError", () => 2n ** 1000000n) &&
        \\catches("RangeError", () => 1n << 1000000n) &&
        \\BigInt.asUintN(1000000, 1n) === 1n &&
        \\catches("RangeError", () => BigInt.asUintN(1000000, -1n));
    , true);

    // Custom tight limb budget (2 limbs = 128 bits)
    var eng = try js.Engine.init(std.testing.allocator, .{
        .heap = .{ .max_bigint_limbs = 2 },
    });
    defer eng.deinit();
    const res = try eng.eval(
        \\let ok = (1n << 127n) > 0n;
        \\let threw = false;
        \\try { const boom = 1n << 128n; } catch (e) { threw = e.name === "RangeError"; }
        \\ok && threw;
    );
    try std.testing.expect(res == .bool_val and res.bool_val);
}

test "AsyncGenerator queued next, for-await-of, and sync fallback" {
    try evalAsyncExpectTrue(
        \\var ok = false;
        \\
        \\async function* counter(limit) {
        \\  for (let i = 1; i <= limit; i++) {
        \\    const v = await Promise.resolve(i * 10);
        \\    yield v;
        \\  }
        \\  return "done-val";
        \\}
        \\
        \\async function run() {
        \\  const g = counter(3);
        \\  const tagOk = Object.prototype.toString.call(g) === "[object AsyncGenerator]";
        \\
        \\  // Queued concurrent .next() calls
        \\  const steps = await Promise.all([g.next(), g.next(), g.next(), g.next()]);
        \\  const seqOk =
        \\    steps[0].value === 10 && steps[0].done === false &&
        \\    steps[1].value === 20 && steps[1].done === false &&
        \\    steps[2].value === 30 && steps[2].done === false &&
        \\    steps[3].value === "done-val" && steps[3].done === true;
        \\
        \\  // for await over async generator with break
        \\  const collected = [];
        \\  for await (const v of counter(5)) {
        \\    collected.push(v);
        \\    if (v === 30) break;
        \\  }
        \\  const breakOk = collected.join(",") === "10,20,30";
        \\
        \\  // for await over sync array of promises
        \\  const syncRes = [];
        \\  for await (const x of [Promise.resolve(1), 2, Promise.resolve(3)]) {
        \\    syncRes.push(x);
        \\  }
        \\  const syncFallbackOk = syncRes.join(",") === "1,2,3";
        \\
        \\  ok = tagOk && seqOk && breakOk && syncFallbackOk;
        \\}
        \\run();
    );
}

test "AsyncGenerator yield*, return/throw, object/class methods, and expression" {
    try evalAsyncExpectTrue(
        \\var ok = false;
        \\
        \\async function* counter(limit) {
        \\  for (let i = 1; i <= limit; i++) {
        \\    const v = await Promise.resolve(i * 10);
        \\    yield v;
        \\  }
        \\  return "done-val";
        \\}
        \\
        \\async function* innerAsync() {
        \\  yield Promise.resolve("a");
        \\  yield "b";
        \\  return 99;
        \\}
        \\
        \\async function* delegating() {
        \\  const ret = yield* innerAsync();
        \\  yield* [ret, "z"];
        \\}
        \\
        \\async function* catchable() {
        \\  try {
        \\    const x = yield 1;
        \\    yield x + 10;
        \\  } catch (e) {
        \\    yield "caught:" + e;
        \\  }
        \\}
        \\
        \\const asyncIterableObj = {
        \\  async *[Symbol.asyncIterator]() {
        \\    yield 100;
        \\    yield await Promise.resolve(200);
        \\  }
        \\};
        \\
        \\class Streamer {
        \\  async *stream() {
        \\    yield "s1";
        \\    yield "s2";
        \\  }
        \\}
        \\
        \\async function run() {
        \\  // yield* delegation across async + sync iterables
        \\  const delRes = [];
        \\  for await (const x of delegating()) {
        \\    delRes.push(x);
        \\  }
        \\  const delOk = delRes.join(",") === "a,b,99,z";
        \\
        \\  // .return() and .throw()
        \\  const gRet = counter(5);
        \\  const r1 = await gRet.next();
        \\  const r2 = await gRet.return("early");
        \\  const r3 = await gRet.next();
        \\  const retOk = r1.value === 10 && r2.value === "early" && r2.done === true && r3.done === true;
        \\
        \\  const gThrow = catchable();
        \\  const t1 = await gThrow.next();
        \\  const t2 = await gThrow.throw("boom");
        \\  const t3 = await gThrow.next();
        \\  const throwOk = t1.value === 1 && t2.value === "caught:boom" && t2.done === false && t3.done === true;
        \\
        \\  // Object & class async *method()
        \\  const objRes = [];
        \\  for await (const x of asyncIterableObj) objRes.push(x);
        \\  const clsRes = [];
        \\  for await (const x of new Streamer().stream()) clsRes.push(x);
        \\  const methodOk = objRes.join(",") === "100,200" && clsRes.join(",") === "s1,s2";
        \\
        \\  // async function* expression
        \\  const exprGen = async function*() { yield 7; };
        \\  const e1 = await exprGen().next();
        \\  const exprOk = e1.value === 7 && e1.done === false;
        \\
        \\  ok = delOk && retOk && throwOk && methodOk && exprOk;
        \\}
        \\run();
    );
}

test "Optional chaining deep short-circuit, member logical assignment, ES2023 Array methods, and Error.cause" {
    try evalExpectBool(
        \\function catches(name, fn) {
        \\  try { fn(); return false; } catch (e) { return e && e.name === name; }
        \\}
        \\
        \\// 1. Optional chaining deep short-circuit & `this` preservation
        \\let sideEffects = 0;
        \\const bump = () => { sideEffects++; return "k"; };
        \\const nil = null;
        \\const obj = {
        \\  val: 42,
        \\  getVal(mult) { return this.val * mult; },
        \\  nested: { arr: [10, 20] },
        \\};
        \\const optOk =
        \\  nil?.a.b.c === undefined &&
        \\  nil?.a.b(bump()) === undefined &&
        \\  nil?.[bump()].x === undefined &&
        \\  sideEffects === 0 &&
        \\  obj?.getVal(2) === 84 &&
        \\  obj.getVal?.(3) === 126 &&
        \\  obj.missing?.(bump()) === undefined &&
        \\  sideEffects === 0 &&
        \\  obj?.nested?.arr?.[1] === 20;
        \\
        \\// 2. Member logical assignment (??=, &&=, ||=) with single LHS eval & short-circuit
        \\let lhsEval = 0;
        \\let rhsEval = 0;
        \\let setCount = 0;
        \\const target = { a: 0, b: null, c: 5 };
        \\const tracked = {};
        \\Object.defineProperty(tracked, "x", {
        \\  get() { return 10; },
        \\  set() { setCount++; },
        \\  enumerable: true,
        \\  configurable: true,
        \\});
        \\function getTarget() { lhsEval++; return target; }
        \\function getRhs(v) { rhsEval++; return v; }
        \\
        \\const r1 = (getTarget().a ??= getRhs(99)); // 0 is not nullish -> short-circuit!
        \\const r2 = (getTarget().b ??= getRhs(77)); // null -> assigns 77
        \\const r3 = (getTarget().a ||= getRhs(55)); // 0 is falsy -> assigns 55
        \\const r4 = (getTarget().c ||= getRhs(88)); // 5 is truthy -> short-circuit!
        \\const r5 = (getTarget().c &&= getRhs(66)); // 5 is truthy -> assigns 66
        \\tracked.x ??= getRhs(123); // must NOT invoke setter or rhs!
        \\const logAssignOk =
        \\  r1 === 0 && r2 === 77 && r3 === 55 && r4 === 5 && r5 === 66 &&
        \\  target.a === 55 && target.b === 77 && target.c === 66 &&
        \\  lhsEval === 5 && rhsEval === 3 && setCount === 0;
        \\
        \\// 3. ES2023 Array.prototype.toReversed, toSorted, with
        \\const orig = [3, 1, 2];
        \\const rev = orig.toReversed();
        \\const srt = orig.toSorted((x, y) => x - y);
        \\const srtDef = [10, 2, 1].toSorted();
        \\const rep = orig.with(1, 99);
        \\const repNeg = orig.with(-1, 88);
        \\const arrOk =
        \\  orig.join(",") === "3,1,2" &&
        \\  rev.join(",") === "2,1,3" &&
        \\  srt.join(",") === "1,2,3" &&
        \\  srtDef.join(",") === "1,10,2" &&
        \\  rep.join(",") === "3,99,2" &&
        \\  repNeg.join(",") === "3,1,88" &&
        \\  catches("RangeError", () => orig.with(3, 0)) &&
        \\  catches("RangeError", () => orig.with(-4, 0)) &&
        \\  catches("TypeError", () => orig.toSorted(123));
        \\
        \\// 4. Error.cause & AggregateError cause
        \\const rootErr = new TypeError("bad input");
        \\const wrapped = new Error("top failure", { cause: rootErr });
        \\const noCause = new Error("plain");
        \\const undefCause = new RangeError("undef cause", { cause: undefined });
        \\const agg = new AggregateError([rootErr], "multi", { cause: "batch-1" });
        \\const causeOk =
        \\  wrapped.cause === rootErr &&
        \\  ("cause" in wrapped) === true &&
        \\  ("cause" in noCause) === false &&
        \\  noCause.cause === undefined &&
        \\  ("cause" in undefCause) === true &&
        \\  undefCause.cause === undefined &&
        \\  agg.cause === "batch-1" &&
        \\  agg.errors.length === 1;
        \\
        \\optOk && logAssignOk && arrOk && causeOk;
    , true);
}

test "structuredClone deep copy, cycles, shared references, binary views, Error.cause, and bounds" {
    try evalExpectBool(
        \\function catches(name, fn) {
        \\  try { fn(); return false; } catch (e) { return e && e.name === name; }
        \\}
        \\
        \\// Primitives including BigInt
        \\const primOk =
        \\  structuredClone(undefined) === undefined &&
        \\  structuredClone(null) === null &&
        \\  structuredClone(true) === true &&
        \\  structuredClone(42) === 42 &&
        \\  structuredClone("hi") === "hi" &&
        \\  structuredClone(12345678901234567890n) === 12345678901234567890n;
        \\
        \\// Cycles & shared diamond references
        \\const shared = { tag: "shared" };
        \\const root = { a: shared, b: shared, nums: [1, 2, 3] };
        \\root.self = root;
        \\const cloned = structuredClone(root);
        \\cloned.a.tag = "mutated";
        \\cloned.nums.push(4);
        \\const cycleOk =
        \\  cloned !== root &&
        \\  cloned.self === cloned &&
        \\  cloned.a === cloned.b &&
        \\  cloned.a !== shared &&
        \\  shared.tag === "shared" &&
        \\  cloned.b.tag === "mutated" &&
        \\  root.nums.length === 3 &&
        \\  cloned.nums.length === 4;
        \\
        \\// Map, Set, RegExp (lastIndex reset), Error + cause
        \\const m = new Map([["k", { v: 1 }]]);
        \\const s = new Set([10n, "x"]);
        \\const re = /abc/g;
        \\re.exec("abc abc");
        \\const err = new Error("outer", { cause: new TypeError("inner") });
        \\const bundle = structuredClone({ m, s, re, err });
        \\const richOk =
        \\  bundle.m !== m &&
        \\  bundle.m.get("k").v === 1 &&
        \\  bundle.m.get("k") !== m.get("k") &&
        \\  bundle.s !== s &&
        \\  bundle.s.has(10n) && bundle.s.has("x") &&
        \\  bundle.re !== re && bundle.re.source === "abc" && bundle.re.flags === "g" && bundle.re.lastIndex === 0 &&
        \\  bundle.err !== err && bundle.err.message === "outer" && bundle.err.cause.name === "TypeError" && bundle.err.cause.message === "inner";
        \\
        \\// Shared ArrayBuffer across two TypedArray views
        \\const ab = new ArrayBuffer(8);
        \\const u8a = new Uint8Array(ab, 0, 4);
        \\const u8b = new Uint8Array(ab, 2, 4);
        \\u8a[2] = 77;
        \\const views = structuredClone([u8a, u8b]);
        \\views[0][2] = 99;
        \\const binOk =
        \\  u8a[2] === 77 &&
        \\  views[0][2] === 99 &&
        \\  views[1][0] === 99 &&
        \\  views[0].buffer === views[1].buffer &&
        \\  views[0].buffer !== ab;
        \\
        \\// Non-cloneable throws DataCloneError
        \\const rejectOk =
        \\  catches("DataCloneError", () => structuredClone(() => {})) &&
        \\  catches("DataCloneError", () => structuredClone(Symbol("s"))) &&
        \\  catches("DataCloneError", () => structuredClone(Promise.resolve(1))) &&
        \\  catches("DataCloneError", () => structuredClone(new WeakMap())) &&
        \\  catches("DataCloneError", () => structuredClone(new Proxy({}, {})));
        \\
        \\// Depth limit throws RangeError
        \\let deep = {};
        \\let cur = deep;
        \\for (let i = 0; i < 80; i++) { cur.next = {}; cur = cur.next; }
        \\const depthOk = catches("RangeError", () => structuredClone(deep));
        \\
        \\primOk && cycleOk && richOk && binOk && rejectOk && depthOk;
    , true);
}

test "Hostile infinite AsyncGenerator deterministically hits budget with zero leaks" {
    var eng = try js.Engine.init(std.testing.allocator, .{
        .max_instructions = 5_000,
        .max_microtasks = 128,
    });
    defer eng.deinit();
    _ = try eng.eval(
        \\async function* inf() {
        \\  let i = 0;
        \\  while (true) { yield i++; }
        \\}
        \\async function drain() {
        \\  for await (const x of inf()) {}
        \\}
        \\drain();
    );
    const err = eng.drainMicrotasks();
    try std.testing.expect(err == error.InstructionLimitExceeded or err == error.MicrotaskLimitExceeded);
}

test "Track AY BigInt, AsyncGenerator, structuredClone, and ES2023 Array FailingAllocator OOM sweep" {
    const scripts = [_][]const u8{
        \\const x = (12345678901234567890n * 9876543210987654321n) / 1000000000n;
        \\const y = (x ^ -5n) >> 3n;
        \\BigInt.asUintN(64, y).toString(16);
        ,
        \\var out = "";
        \\async function* gen() { yield await Promise.resolve(1); yield 2; }
        \\async function go() {
        \\  const arr = [];
        \\  for await (const v of gen()) arr.push(v);
        \\  out = arr.toReversed().with(0, 9).toSorted((a, b) => a - b).join(",");
        \\}
        \\go();
        ,
        \\const e = new Error("m", { cause: { id: 1n } });
        \\const o = { e, arr: [1, 2], m: new Map([["a", 1]]) };
        \\o.self = o;
        \\const c = structuredClone(o);
        \\c.self === c && c.e.cause.id === 1n;
    };

    for (scripts) |script| {
        try std.testing.checkAllAllocationFailures(
            std.testing.allocator,
            struct {
                fn run(alloc: std.mem.Allocator, src: []const u8) !void {
                    var eng = try js.Engine.init(alloc, .{});
                    defer eng.deinit();
                    _ = try eng.eval(src);
                    try eng.drainMicrotasks();
                }
            }.run,
            .{script},
        );
    }
}
