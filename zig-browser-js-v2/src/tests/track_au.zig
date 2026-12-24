//! Track AU tests: bounded RegExp unicode & backrefs, ES6 generators,
//! Proxy/Reflect traps, WeakMap/WeakSet, Object property descriptors, and
//! FailingAllocator OOM sweep.

const std = @import("std");
const js = @import("../root.zig");
const testing = std.testing;

test "RegExp unicode flag, backreferences, String.prototype.search, and matchAll" {
    var eng = try js.Engine.init(testing.allocator, .{});
    defer eng.deinit();

    const ok = try eng.eval(
        \\function catches(name, fn) {
        \\  try { fn(); return false; } catch (e) { return e.name === name; }
        \\}
        \\
        \\// u flag & Unicode codepoints
        \\const ru = /\u{1F680}/u;
        \\const rdot = /./u;
        \\const ralpha = /\u03B1/u;
        \\const uOk =
        \\  ru.unicode === true &&
        \\  ru.flags === "u" &&
        \\  ru.test("launch \u{1F680} now") &&
        \\  rdot.exec("\u{1F680}")[0] === "\u{1F680}" &&
        \\  ralpha.test("\u03B1");
        \\
        \\// Backreferences (case-sensitive, case-insensitive, nested, unmatched optional)
        \\const brOk =
        \\  /(\w+)-\1/.test("foo-foo") === true &&
        \\  /(\w+)-\1/.test("foo-bar") === false &&
        \\  /(\w+)\s+\1/i.test("Hello hello") === true &&
        \\  /(a)(b)\2\1/.test("abba") === true &&
        \\  /(a)(b)\2\1/.test("abab") === false &&
        \\  /(a)?\1/.test("") === true &&
        \\  /(\w+)-\1/.exec("xx-yy zz-zz")[1] === "zz";
        \\
        \\// String.prototype.search (does not mutate global lastIndex)
        \\const rg = /\d+/g;
        \\rg.lastIndex = 5;
        \\const searchOk =
        \\  "abc123def".search(/\d+/) === 3 &&
        \\  "abcdef".search(/\d+/) === -1 &&
        \\  "hello world".search("world") === 6 &&
        \\  "abc123".search(rg) === 3 &&
        \\  rg.lastIndex === 5;
        \\
        \\// String.prototype.matchAll (iterable, clones lastIndex, throws on non-global)
        \\const maRe = /([a-z])(\d+)/g;
        \\maRe.lastIndex = 0;
        \\const matches = [..."a1b22c333".matchAll(maRe)];
        \\const manual = "x9y8".matchAll(/([a-z])(\d)/g);
        \\const m0 = manual.next();
        \\const m1 = manual.next();
        \\const m2 = manual.next();
        \\const zeroMatches = [..."ab".matchAll(/a*/g)];
        \\const matchAllOk =
        \\  matches.length === 3 &&
        \\  matches[0][0] === "a1" && matches[0][1] === "a" && matches[0][2] === "1" && matches[0].index === 0 &&
        \\  matches[1][0] === "b22" && matches[1][1] === "b" && matches[1][2] === "22" && matches[1].index === 2 &&
        \\  matches[2][0] === "c333" && matches[2][1] === "c" && matches[2][2] === "333" && matches[2].index === 5 &&
        \\  maRe.lastIndex === 0 &&
        \\  !m0.done && m0.value[0] === "x9" &&
        \\  !m1.done && m1.value[0] === "y8" &&
        \\  m2.done === true &&
        \\  zeroMatches.length === 3 &&
        \\  catches("TypeError", () => "abc".matchAll(/a/));
        \\
        \\uOk && brOk && searchOk && matchAllOk;
    );
    try testing.expect(ok == .bool_val and ok.bool_val);
}

test "RegExp backref ReDoS step budget enforcement" {
    var eng = try js.Engine.init(testing.allocator, .{
        .regexp = .{
            .max_steps = 4000,
            .max_backtrack_depth = 256,
        },
    });
    defer eng.deinit();

    try testing.expectError(
        error.RegExpBudgetExceeded,
        eng.eval("/^((a+)+\\1)+b$/.test('aaaaaaaaaaaaaaaaaaaaaaaaac')"),
    );

    // Infinite generator bounded by VM instruction budget
    var eng_gen = try js.Engine.init(testing.allocator, .{ .max_instructions = 5_000 });
    defer eng_gen.deinit();
    const gres = eng_gen.eval(
        \\function* inf() { let i = 0; while (true) yield i++; }
        \\const all = [...inf()];
    );
    try testing.expect(gres == error.InstructionLimitExceeded or gres == error.HeapLimitExceeded);
}

test "ES6 Generators: function*, yield, yield*, next/return/throw, and iterable protocol" {
    var eng = try js.Engine.init(testing.allocator, .{});
    defer eng.deinit();

    const ok = try eng.eval(
        \\function catches(name, fn) {
        \\  try { fn(); return false; } catch (e) { return e.name === name; }
        \\}
        \\
        \\// 1. Lazy start + two-way next(val) + return value
        \\let started = false;
        \\function* echo(seed) {
        \\  started = true;
        \\  const a = yield seed;
        \\  const b = yield a * 2;
        \\  return b + 100;
        \\}
        \\const g1 = echo(5);
        \\const lazyOk = !started;
        \\const r1 = g1.next(999); // first arg ignored
        \\const r2 = g1.next(10);
        \\const r3 = g1.next(7);
        \\const r4 = g1.next(1);
        \\const basicOk =
        \\  lazyOk && started &&
        \\  r1.value === 5 && r1.done === false &&
        \\  r2.value === 20 && r2.done === false &&
        \\  r3.value === 107 && r3.done === true &&
        \\  r4.value === undefined && r4.done === true;
        \\
        \\// 2. .return() on suspended_start and suspended_yield
        \\function* nums() { yield 1; yield 2; yield 3; }
        \\const g2 = nums();
        \\const retStart = g2.return(42);
        \\const g3 = nums();
        \\const g3a = g3.next();
        \\const retMid = g3.return("done");
        \\const g3after = g3.next();
        \\const returnOk =
        \\  retStart.value === 42 && retStart.done === true &&
        \\  g3a.value === 1 && !g3a.done &&
        \\  retMid.value === "done" && retMid.done === true &&
        \\  g3after.value === undefined && g3after.done === true;
        \\
        \\// 3. .throw() caught inside generator and uncaught propagating out
        \\function* catcher() {
        \\  try {
        \\    yield "first";
        \\  } catch (e) {
        \\    yield "caught:" + e;
        \\  }
        \\  return "recovered";
        \\}
        \\const g4 = catcher();
        \\const c1 = g4.next();
        \\const c2 = g4.throw("boom");
        \\const c3 = g4.next();
        \\const g5 = nums();
        \\g5.next();
        \\let uncaughtVal = "";
        \\try { g5.throw("fatal"); } catch (e) { uncaughtVal = e; }
        \\const throwOk =
        \\  c1.value === "first" && !c1.done &&
        \\  c2.value === "caught:boom" && !c2.done &&
        \\  c3.value === "recovered" && c3.done === true &&
        \\  uncaughtVal === "fatal" &&
        \\  g5.next().done === true;
        \\
        \\// 4. yield* delegation (arrays, generators, return value, throw/return forwarding)
        \\function* inner() {
        \\  const x = yield "i1";
        \\  yield "i2:" + x;
        \\  return "innerRet";
        \\}
        \\function* outer() {
        \\  yield "start";
        \\  const res = yield* inner();
        \\  yield* [10, 20];
        \\  yield "got:" + res;
        \\}
        \\const g6 = outer();
        \\const o1 = g6.next();
        \\const o2 = g6.next();
        \\const o3 = g6.next("PING");
        \\const o4 = g6.next();
        \\const o5 = g6.next();
        \\const o6 = g6.next();
        \\const o7 = g6.next();
        \\
        \\// yield* forwarding .throw() into inner generator
        \\function* innerCatch() {
        \\  try { yield "in"; } catch (e) { yield "innerCaught:" + e; }
        \\}
        \\function* outerCatch() {
        \\  yield* innerCatch();
        \\}
        \\const g7 = outerCatch();
        \\const tc1 = g7.next();
        \\const tc2 = g7.throw("err1");
        \\
        \\const delegateOk =
        \\  o1.value === "start" &&
        \\  o2.value === "i1" &&
        \\  o3.value === "i2:PING" &&
        \\  o4.value === 10 &&
        \\  o5.value === 20 &&
        \\  o6.value === "got:innerRet" &&
        \\  o7.done === true &&
        \\  tc1.value === "in" &&
        \\  tc2.value === "innerCaught:err1";
        \\
        \\// 5. Iterable protocol: for..of, spread, destructuring, object/class *methods, re-entrancy
        \\const obj = { *seq() { yield 1; yield; yield 3; } };
        \\class Range {
        \\  constructor(n) { this.n = n; }
        \\  *items() { for (let i = 0; i < this.n; i++) yield i; }
        \\}
        \\const spreadVals = [...new Range(4).items()];
        \\const forOfVals = [];
        \\for (const v of obj.seq()) forOfVals.push(v);
        \\const [d0, d1, d2] = nums();
        \\const fnExpr = function*(k) { yield k; yield k + 1; };
        \\const exprVals = [...fnExpr(7)];
        \\let selfGen = null;
        \\function* reentrant() { selfGen.next(); yield 1; }
        \\selfGen = reentrant();
        \\const reentrantThrows = catches("TypeError", () => selfGen.next());
        \\const protoOk =
        \\  spreadVals.join(",") === "0,1,2,3" &&
        \\  forOfVals.length === 3 && forOfVals[0] === 1 && forOfVals[1] === undefined && forOfVals[2] === 3 &&
        \\  d0 === 1 && d1 === 2 && d2 === 3 &&
        \\  exprVals.join(",") === "7,8" &&
        \\  reentrantThrows;
        \\
        \\basicOk && returnOk && throwOk && delegateOk && protoOk;
    );
    try testing.expect(ok == .bool_val and ok.bool_val);
}

test "Proxy and Reflect traps plus Proxy.revocable and depth bounds" {
    var eng = try js.Engine.init(testing.allocator, .{});
    defer eng.deinit();

    const ok = try eng.eval(
        \\function catches(name, fn) {
        \\  try { fn(); return false; } catch (e) { return e.name === name; }
        \\}
        \\
        \\const log = [];
        \\const target = { a: 1, _secret: 99, b: 2 };
        \\const p = new Proxy(target, {
        \\  get(t, prop, recv) {
        \\    log.push("get:" + String(prop));
        \\    return prop in t ? Reflect.get(t, prop, recv) * 10 : -1;
        \\  },
        \\  set(t, prop, val, recv) {
        \\    log.push("set:" + String(prop));
        \\    return Reflect.set(t, prop, val + 1, recv);
        \\  },
        \\  has(t, prop) {
        \\    if (String(prop).startsWith("_")) return false;
        \\    return Reflect.has(t, prop);
        \\  },
        \\  deleteProperty(t, prop) {
        \\    if (prop === "a") return false;
        \\    return Reflect.deleteProperty(t, prop);
        \\  },
        \\  ownKeys(t) {
        \\    return Reflect.ownKeys(t).filter(k => !String(k).startsWith("_"));
        \\  }
        \\});
        \\
        \\p.c = 5;
        \\const delA = delete p.a;
        \\const delB = delete p.b;
        \\const objTrapsOk =
        \\  p.a === 10 &&
        \\  p.missing === -1 &&
        \\  target.c === 6 &&
        \\  ("a" in p) === true &&
        \\  ("_secret" in p) === false &&
        \\  delA === false && target.a === 1 &&
        \\  delB === true && !("b" in target) &&
        \\  Object.keys(p).join(",") === "a,c" &&
        \\  Reflect.ownKeys(p).join(",") === "a,c";
        \\
        \\// apply & construct traps
        \\function Base(x) { this.x = x; }
        \\const fnProxy = new Proxy(Base, {
        \\  apply(t, thisArg, args) {
        \\    return args[0] + args[1] + 100;
        \\  },
        \\  construct(t, args, newTarget) {
        \\    const inst = Reflect.construct(t, [args[0] * 3], newTarget);
        \\    inst.tagged = true;
        \\    return inst;
        \\  }
        \\});
        \\const constructed = new fnProxy(7);
        \\const fnTrapsOk =
        \\  typeof fnProxy === "function" &&
        \\  fnProxy(2, 3) === 105 &&
        \\  Reflect.apply(fnProxy, null, [4, 5]) === 109 &&
        \\  constructed.x === 21 &&
        \\  constructed.tagged === true;
        \\
        \\// Proxy.revocable
        \\const rev = Proxy.revocable({ k: 42 }, {});
        \\const beforeRevoke = rev.proxy.k === 42;
        \\rev.revoke();
        \\rev.revoke(); // idempotent
        \\const afterRevoke =
        \\  catches("TypeError", () => rev.proxy.k) &&
        \\  catches("TypeError", () => { rev.proxy.k = 1; }) &&
        \\  catches("TypeError", () => ("k" in rev.proxy)) &&
        \\  catches("TypeError", () => delete rev.proxy.k) &&
        \\  catches("TypeError", () => Reflect.ownKeys(rev.proxy));
        \\
        \\// Reflect prototype/extensibility/descriptor helpers
        \\const rObj = {};
        \\const defOk = Reflect.defineProperty(rObj, "x", { value: 7, writable: false, enumerable: true, configurable: false });
        \\const redefFail = Reflect.defineProperty(rObj, "x", { value: 8 });
        \\const desc = Reflect.getOwnPropertyDescriptor(rObj, "x");
        \\const reflectOk =
        \\  defOk === true &&
        \\  redefFail === false &&
        \\  desc.value === 7 && desc.writable === false && desc.enumerable === true && desc.configurable === false &&
        \\  Reflect.isExtensible(rObj) === true &&
        \\  Reflect.preventExtensions(rObj) === true &&
        \\  Reflect.isExtensible(rObj) === false &&
        \\  Reflect.set(rObj, "y", 1) === false;
        \\
        \\objTrapsOk && fnTrapsOk && beforeRevoke && afterRevoke && reflectOk;
    );
    try testing.expect(ok == .bool_val and ok.bool_val);

    // Self-referential proxy get trap hits CallDepthExceeded cleanly
    var eng2 = try js.Engine.init(testing.allocator, .{ .max_call_depth = 24 });
    defer eng2.deinit();
    const res = eng2.eval(
        \\const loop = new Proxy({}, { get(t, k, r) { return r[k]; } });
        \\loop.x;
    );
    try testing.expectError(error.CallDepthExceeded, res);
}

test "WeakMap, WeakSet, and Object property descriptors, seal, freeze, create" {
    var eng = try js.Engine.init(testing.allocator, .{});
    defer eng.deinit();

    const ok = try eng.eval(
        \\function catches(name, fn) {
        \\  try { fn(); return false; } catch (e) { return e.name === name; }
        \\}
        \\
        \\// WeakMap
        \\const k1 = { id: 1 };
        \\const k2 = [2];
        \\const k3 = () => {};
        \\const wm = new WeakMap([[k1, "one"]]);
        \\wm.set(k2, "two").set(k3, "three");
        \\const wmOk =
        \\  wm instanceof WeakMap &&
        \\  wm.get(k1) === "one" &&
        \\  wm.get(k2) === "two" &&
        \\  wm.has(k3) === true &&
        \\  wm.delete(k2) === true &&
        \\  wm.has(k2) === false &&
        \\  wm.get("primitive") === undefined &&
        \\  wm.has(42) === false &&
        \\  wm.delete(null) === false &&
        \\  catches("TypeError", () => wm.set("bad", 1)) &&
        \\  catches("TypeError", () => wm.set(123, 1)) &&
        \\  catches("TypeError", () => wm.set(null, 1));
        \\
        \\// WeakSet
        \\const ws = new WeakSet([k1]);
        \\ws.add(k2);
        \\const wsOk =
        \\  ws instanceof WeakSet &&
        \\  ws.has(k1) === true &&
        \\  ws.has(k2) === true &&
        \\  ws.has(k3) === false &&
        \\  ws.delete(k1) === true &&
        \\  ws.has(k1) === false &&
        \\  ws.has("prim") === false &&
        \\  ws.delete(0) === false &&
        \\  catches("TypeError", () => ws.add("bad")) &&
        \\  catches("TypeError", () => ws.add(undefined));
        \\
        \\// Object.defineProperty / defineProperties / getOwnPropertyDescriptor(s)
        \\const o = { visible: 1 };
        \\Object.defineProperty(o, "hidden", { value: 42 }); // defaults: writable/enum/config = false
        \\let backing = 10;
        \\Object.defineProperties(o, {
        \\  computed: {
        \\    get() { return backing * 2; },
        \\    set(v) { backing = v; },
        \\    enumerable: true,
        \\    configurable: true
        \\  }
        \\});
        \\o.hidden = 999; // ignored (non-writable)
        \\const delHidden = delete o.hidden; // false (non-configurable)
        \\o.computed = 15;
        \\const dHidden = Object.getOwnPropertyDescriptor(o, "hidden");
        \\const dAll = Object.getOwnPropertyDescriptors(o);
        \\const forInKeys = [];
        \\for (const k in o) forInKeys.push(k);
        \\const descOk =
        \\  o.hidden === 42 &&
        \\  delHidden === false &&
        \\  o.computed === 30 &&
        \\  Object.keys(o).join(",") === "visible,computed" &&
        \\  forInKeys.join(",") === "visible,computed" &&
        \\  Object.getOwnPropertyNames(o).length === 3 &&
        \\  dHidden.value === 42 && !dHidden.writable && !dHidden.enumerable && !dHidden.configurable &&
        \\  dAll.visible.value === 1 && dAll.visible.writable === true &&
        \\  typeof dAll.computed.get === "function" &&
        \\  catches("TypeError", () => Object.defineProperty(o, "hidden", { value: 100 })) &&
        \\  catches("TypeError", () => Object.defineProperty(o, "bad", { value: 1, get() {} }));
        \\
        \\// Object.seal / isSealed / freeze / isFrozen / create(proto, props)
        \\const sObj = { a: 1 };
        \\Object.seal(sObj);
        \\sObj.a = 2; // allowed on sealed object!
        \\sObj.b = 3; // blocked
        \\const delSealed = delete sObj.a; // blocked
        \\const sealOk =
        \\  Object.isSealed(sObj) === true &&
        \\  Object.isFrozen(sObj) === false &&
        \\  sObj.a === 2 &&
        \\  !("b" in sObj) &&
        \\  delSealed === false;
        \\
        \\const fObj = Object.freeze({ x: 10 });
        \\fObj.x = 20;
        \\const freezeOk =
        \\  Object.isFrozen(fObj) === true &&
        \\  Object.isSealed(fObj) === true &&
        \\  fObj.x === 10;
        \\
        \\const proto = { greet() { return "hi " + this.name; } };
        \\const created = Object.create(proto, {
        \\  name: { value: "Ada", enumerable: true, writable: false, configurable: false }
        \\});
        \\const dict = Object.create(null, { k: { value: 7, enumerable: true } });
        \\const createOk =
        \\  created.greet() === "hi Ada" &&
        \\  Object.getPrototypeOf(created) === proto &&
        \\  Object.getPrototypeOf(dict) === null &&
        \\  dict.k === 7;
        \\
        \\wmOk && wsOk && descOk && sealOk && freezeOk && createOk;
    );
    try testing.expect(ok == .bool_val and ok.bool_val);
}

fn trackAuOomWorkload(allocator: std.mem.Allocator) anyerror!void {
    var eng = try js.Engine.init(allocator, .{});
    defer eng.deinit();
    const res = try eng.eval(
        \\const ms = [..."a1b2".matchAll(/([a-z])(\d)/gu)];
        \\const sIdx = "xx-xx".search(/(\w+)-\1/);
        \\function* g1() { yield 1; yield 2; return 3; }
        \\function* g2() { const r = yield* g1(); yield r; }
        \\const genVals = [...g2()];
        \\const rev = Proxy.revocable({ v: 10 }, {
        \\  get(t, k, r) { return Reflect.get(t, k, r) + 1; }
        \\});
        \\const pv = rev.proxy.v;
        \\rev.revoke();
        \\const keyObj = {};
        \\const wm = new WeakMap([[keyObj, 5]]);
        \\const ws = new WeakSet([keyObj]);
        \\const descObj = Object.create(null, {
        \\  n: { value: 4, enumerable: true, writable: false, configurable: false }
        \\});
        \\Object.seal(descObj);
        \\ms.length + sIdx + genVals.length + pv + wm.get(keyObj) + (ws.has(keyObj) ? 1 : 0) + descObj.n;
    );
    try testing.expect(res == .number);
    try testing.expectApproxEqAbs(@as(f64, 26.0), res.number, 1e-9);
}

test "Track AU: FailingAllocator OOM sweep across RegExp, Generators, Proxy/Reflect, WeakMap/WeakSet, and Object descriptors has zero leaks" {
    try testing.checkAllAllocationFailures(testing.allocator, trackAuOomWorkload, .{});
}
