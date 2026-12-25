const std = @import("std");
const js = @import("../root.zig");
const support = @import("support.zig");

const testing = std.testing;

test "arithmetic, bitwise, exponentiation, and number literals" {
    try testing.expectEqual(@as(f64, 42.0), try support.evalNum(testing.allocator, "6 * 7"));
    try testing.expectEqual(@as(f64, 1024.0), try support.evalNum(testing.allocator, "2 ** 10"));
    try testing.expectEqual(@as(f64, 512.0), try support.evalNum(testing.allocator, "2 ** 3 ** 2"));
    try testing.expectEqual(@as(f64, 255.0), try support.evalNum(testing.allocator, "0xff"));
    try testing.expectEqual(@as(f64, 63.0), try support.evalNum(testing.allocator, "0o77"));
    try testing.expectEqual(@as(f64, 10.0), try support.evalNum(testing.allocator, "0b1010"));
    try testing.expectEqual(@as(f64, 1500.0), try support.evalNum(testing.allocator, "1.5e3"));
    try testing.expectEqual(@as(f64, 12.0), try support.evalNum(testing.allocator, "(0b1100 & 0b1111) | (1 << 2)"));
    try testing.expectEqual(@as(f64, 4.0), try support.evalNum(testing.allocator, "16 >> 2"));
}

test "template literals, strings, and escapes" {
    try support.evalStr(testing.allocator,
        \\const name = "Zig";
        \\const n = 2 + 3;
        \\`Hello ${name} #${n}!`
    , "Hello Zig #5!");
    try support.evalStr(testing.allocator, "'a\\nb\\tc'", "a\nb\tc");
}

test "closures, arrows, default params, and rest params" {
    try testing.expectEqual(@as(f64, 13.0), try support.evalNum(testing.allocator,
        \\function makeAdder(x) {
        \\  return (y = 10) => x + y;
        \\}
        \\const add3 = makeAdder(3);
        \\add3()
    ));

    try testing.expectEqual(@as(f64, 15.0), try support.evalNum(testing.allocator,
        \\const sum = (...nums) => nums.reduce((a, b) => a + b, 0);
        \\sum(1, 2, 3, 4, 5)
    ));
}

test "classes, extends, constructor, methods, super, instanceof" {
    try support.evalStr(testing.allocator,
        \\class Animal {
        \\  constructor(name) {
        \\    this.name = name;
        \\  }
        \\  speak() {
        \\    return this.name + " makes a noise";
        \\  }
        \\}
        \\class Dog extends Animal {
        \\  constructor(name, breed) {
        \\    super(name);
        \\    this.breed = breed;
        \\  }
        \\  speak() {
        \\    return this.name + " (" + this.breed + ") barks";
        \\  }
        \\}
        \\const d = new Dog("Rex", "Husky");
        \\const ok = (d instanceof Dog) && (d instanceof Animal);
        \\ok ? d.speak() : "fail"
    , "Rex (Husky) barks");
}

test "destructuring, spread, computed properties, optional chaining, nullish coalescing" {
    try testing.expectEqual(@as(f64, 60.0), try support.evalNum(testing.allocator,
        \\const [a, , b, ...rest] = [10, 99, 20, 15, 15];
        \\const key = "val";
        \\const obj = { [key]: 5, extra: 7 };
        \\const { val, missing = 10 } = obj;
        \\a + b + rest[0] + rest[1] + val - 5 + missing - 10
    ));

    try support.evalStr(testing.allocator,
        \\const base = { a: 1, b: 2 };
        \\const merged = { ...base, b: 20, c: 3 };
        \\const arr = [1, ...[2, 3], 4];
        \\const empty = null;
        \\const fallback = empty?.nested?.prop ?? "safe";
        \\`${merged.a}-${merged.b}-${merged.c}-${arr.length}-${fallback}`
    , "1-20-3-4-safe");
}

test "control flow: if, while, do-while, for, for-of, for-in, switch, break, continue" {
    try testing.expectEqual(@as(f64, 25.0), try support.evalNum(testing.allocator,
        \\let total = 0;
        \\for (let i = 0; i < 10; i++) {
        \\  if (i % 2 === 0) continue;
        \\  total += i;
        \\}
        \\total
    ));

    try testing.expectEqual(@as(f64, 6.0), try support.evalNum(testing.allocator,
        \\let s = 0;
        \\for (const x of [1, 2, 3, 4]) {
        \\  if (x === 4) break;
        \\  s += x;
        \\}
        \\s
    ));

    try support.evalStr(testing.allocator,
        \\const obj = { x: 1, y: 2 };
        \\let keys = [];
        \\for (const k in obj) keys.push(k);
        \\keys.join(":")
    , "x:y");

    try support.evalStr(testing.allocator,
        \\function classify(n) {
        \\  switch (n) {
        \\    case 1: return "one";
        \\    case 2:
        \\    case 3: return "two-or-three";
        \\    default: return "other";
        \\  }
        \\}
        \\`${classify(1)},${classify(2)},${classify(3)},${classify(9)}`
    , "one,two-or-three,two-or-three,other");
}

test "try, catch, finally, throw, Error types" {
    try support.evalStr(testing.allocator,
        \\let trace = [];
        \\try {
        \\  trace.push("try");
        \\  throw new TypeError("bad input");
        \\} catch (e) {
        \\  trace.push(e.name + ":" + e.message);
        \\} finally {
        \\  trace.push("finally");
        \\}
        \\trace.join("|")
    , "try|TypeError:bad input|finally");
}

test "ES6+ class declarations, expressions, extends, super, accessors, and instanceof" {
    var eng = try js.Engine.init(testing.allocator, .{});
    defer eng.deinit();

    const ok = try eng.eval(
        \\function catches(name, fn) {
        \\  try { fn(); return false; } catch (e) { return e.name === name; }
        \\}
        \\
        \\class Animal {
        \\  constructor(name, legs) {
        \\    this._name = name;
        \\    this.legs = legs || 4;
        \\  }
        \\  get name() { return this._name; }
        \\  set name(v) { this._name = v + "!"; }
        \\  speak() { return this._name + ":sound"; }
        \\  tag() { return "animal"; }
        \\  get(k) { return "method:" + k; }
        \\  static kind() { return "Animal"; }
        \\  static get version() { return this._ver || 1; }
        \\  static set version(v) { this._ver = v; }
        \\}
        \\
        \\class Dog extends Animal {
        \\  constructor(...args) {
        \\    super(...args);
        \\    this.breed = "hound";
        \\  }
        \\  speak() {
        \\    const m = "speak";
        \\    return super.speak() + "|bark|" + super[m]();
        \\  }
        \\  parentName() { return super.name; }
        \\  static kind() { return super.kind() + ">Dog"; }
        \\}
        \\
        \\// Default derived constructor forwards arguments via super(...args)
        \\class Puppy extends Dog {}
        \\
        \\// Class expressions (named and anonymous)
        \\const Anon = class extends Animal {
        \\  speak() { return "anon:" + super.speak(); }
        \\};
        \\const NamedExpr = class Inner extends Animal {
        \\  who() { return typeof Inner === "function"; }
        \\};
        \\
        \\// Extending built-in Error
        \\class CustomError extends Error {
        \\  constructor(msg, code) {
        \\    super(msg);
        \\    this.code = code;
        \\  }
        \\}
        \\
        \\const d = new Dog("Rex", 4);
        \\const p = new Puppy("Tiny", 4);
        \\const a = new Anon("Ghost", 0);
        \\const n = new NamedExpr("Named", 2);
        \\const ce = new CustomError("boom", 42);
        \\
        \\const beforeRename = d.name;
        \\d.name = "Max";
        \\const afterRename = d.name;
        \\
        \\const v0 = Animal.version;
        \\Animal.version = 7;
        \\const v1 = Animal.version;
        \\
        \\beforeRename === "Rex" &&
        \\  afterRename === "Max!" &&
        \\  d.speak() === "Max!:sound|bark|Max!:sound" &&
        \\  d.parentName() === "Max!" &&
        \\  d.get("x") === "method:x" &&
        \\  Dog.kind() === "Animal>Dog" &&
        \\  Puppy.kind() === "Animal>Dog" &&
        \\  v0 === 1 && v1 === 7 &&
        \\  p.name === "Tiny" && p.legs === 4 && p.breed === "hound" &&
        \\  a.speak() === "anon:Ghost:sound" &&
        \\  n.who() === true &&
        \\  (d instanceof Dog) &&
        \\  (d instanceof Animal) &&
        \\  (d instanceof Object) &&
        \\  !(d instanceof Puppy) &&
        \\  (p instanceof Puppy) &&
        \\  (p instanceof Dog) &&
        \\  (p instanceof Animal) &&
        \\  (ce instanceof CustomError) &&
        \\  (ce instanceof Error) &&
        \\  !(ce instanceof TypeError) &&
        \\  ce.code === 42 &&
        \\  ([] instanceof Array) &&
        \\  (new Map() instanceof Map) &&
        \\  (new Set() instanceof Set) &&
        \\  (new TypeError("t") instanceof TypeError) &&
        \\  (new TypeError("t") instanceof Error) &&
        \\  !(42 instanceof Animal) &&
        \\  !(null instanceof Object) &&
        \\  catches("TypeError", () => (d instanceof 123)) &&
        \\  typeof Inner === "undefined" &&
        \\  catches("TypeError", () => (d instanceof {}));
    );
    try testing.expect(ok == .bool_val and ok.bool_val);
}

test "for..of over Array, Map, Set, UTF-8 String, URLSearchParams with break/continue/return" {
    var eng = try js.Engine.init(testing.allocator, .{});
    defer eng.deinit();

    const ok = try eng.eval(
        \\// 1. Array
        \\let arrSum = 0;
        \\for (const x of [10, 20, 30]) arrSum += x;
        \\
        \\// 2. Map ([k, v])
        \\const m = new Map([["a", 1], ["b", 2], ["c", 3]]);
        \\let mapOut = "";
        \\for (const [k, v] of m) mapOut += k + ":" + v + ";";
        \\
        \\// 3. Set
        \\const s = new Set(["x", "y", "z"]);
        \\let setOut = "";
        \\for (const v of s) setOut += v;
        \\
        \\// 4. UTF-8 String (codepoints, not bytes)
        \\const chars = [];
        \\for (const ch of "aé🚀b") chars.push(ch);
        \\const strOk = chars.length === 4 && chars[0] === "a" && chars[1] === "é" && chars[2] === "🚀" && chars[3] === "b";
        \\
        \\// 5. URLSearchParams ([k, v])
        \\const usp = new URLSearchParams("foo=1&bar=2&foo=3");
        \\let uspOut = "";
        \\for (const [k, v] of usp) uspOut += k + "=" + v + ",";
        \\
        \\// 6. break, continue, and return inside nested lexical scopes
        \\let outer = "preserved";
        \\let acc = [];
        \\for (const x of [1, 2, 3, 4, 5]) {
        \\  let outer = "inner-" + x;
        \\  if (x === 2) {
        \\    let deeper = outer;
        \\    continue;
        \\  }
        \\  if (x === 4) {
        \\    let deeper = outer;
        \\    break;
        \\  }
        \\  acc.push(x);
        \\}
        \\function findFirstEven(list) {
        \\  for (const n of list) {
        \\    let tmp = n * 2;
        \\    if (n % 2 === 0) return tmp;
        \\  }
        \\  return -1;
        \\}
        \\
        \\arrSum === 60 &&
        \\  mapOut === "a:1;b:2;c:3;" &&
        \\  setOut === "xyz" &&
        \\  strOk &&
        \\  uspOut === "foo=1,bar=2,foo=3," &&
        \\  outer === "preserved" &&
        \\  acc.join(",") === "1,3" &&
        \\  findFirstEven([1, 3, 6, 8]) === 12;
    );
    try testing.expect(ok == .bool_val and ok.bool_val);

    // 7. Instruction budget enforced inside for..of
    {
        var tight = try js.Engine.init(testing.allocator, .{ .max_instructions = 250 });
        defer tight.deinit();
        const res = tight.eval(
            \\const big = [];
            \\for (let i = 0; i < 100; i++) big.push(i);
            \\let s = 0;
            \\for (const x of big) s += x;
        );
        try testing.expectError(error.InstructionLimitExceeded, res);
    }
}

test "destructuring declarations, assignments, nested, computed keys, rest, params, and for..of" {
    var eng = try js.Engine.init(testing.allocator, .{});
    defer eng.deinit();

    const ok = try eng.eval(
        \\// 1. Array destructuring with holes, undefined-only defaults, and rest
        \\const [a1, , b1 = 10, c1 = 20, ...restArr] = [1, 2, undefined, null, 5, 6];
        \\const arrDeclOk =
        \\  a1 === 1 &&
        \\  b1 === 10 &&
        \\  c1 === null &&
        \\  restArr.join(",") === "5,6";
        \\
        \\// 2. Object destructuring with renaming, defaults, computed keys, and rest excluding extracted keys
        \\const dynKey = "secret";
        \\const src = { x: 1, y: undefined, z: null, secret: 99, keep1: "a", keep2: "b" };
        \\const { x: rx, y = 42, z = 43, [dynKey]: sec, ...objRest } = src;
        \\const restKeys = Object.keys(objRest).sort().join(",");
        \\const objDeclOk =
        \\  rx === 1 &&
        \\  y === 42 &&
        \\  z === null &&
        \\  sec === 99 &&
        \\  restKeys === "keep1,keep2" &&
        \\  objRest.keep1 === "a" &&
        \\  objRest.keep2 === "b" &&
        \\  objRest.x === undefined &&
        \\  objRest.secret === undefined;
        \\
        \\// 3. Destructuring assignment (swap, member targets, object assignment with defaults & rest)
        \\let s1 = 10, s2 = 20;
        \\[s1, s2] = [s2, s1];
        \\const target = {};
        \\[target.a, target.b = 7, ...target.r] = [3, undefined, 8, 9];
        \\let ox = 0, oy = 0, orest = null;
        \\({ x: ox, y: oy = 55, ...orest } = { x: 4, extra: 12 });
        \\const assignOk =
        \\  s1 === 20 &&
        \\  s2 === 10 &&
        \\  target.a === 3 &&
        \\  target.b === 7 &&
        \\  target.r.join(",") === "8,9" &&
        \\  ox === 4 &&
        \\  oy === 55 &&
        \\  Object.keys(orest).join(",") === "extra" &&
        \\  orest.extra === 12;
        \\
        \\// 4. Nested patterns + function parameters (regular + arrow)
        \\function extract({ user: { name, scores: [first, second = 100] } }, [tag = "def", ...more] = []) {
        \\  return name + ":" + (first + second) + ":" + tag + ":" + more.join("-");
        \\}
        \\const arrowParam = ({ a, b = 5, ...r }) => a + b + Object.keys(r).length;
        \\const nestedParamOk =
        \\  extract({ user: { name: "Ada", scores: [50] } }, ["go", 1, 2]) === "Ada:150:go:1-2" &&
        \\  extract({ user: { name: "Bob", scores: [10, 20] } }) === "Bob:30:def:" &&
        \\  arrowParam({ a: 2, c: 9, d: 10 }) === 9;
        \\
        \\// 5. for..of destructuring (declaration & assignment forms)
        \\const pairs = [["k1", 1], ["k2"]];
        \\let declLoop = "";
        \\for (const [k, v = 9] of pairs) {
        \\  declLoop += k + "=" + v + ";";
        \\}
        \\let assignLoop = "";
        \\let lk = "", lv = 0;
        \\for ([lk, lv = 8] of pairs) {
        \\  assignLoop += lk + ":" + lv + ";";
        \\}
        \\let objLoop = "";
        \\for (const { id, label = "none" } of [{ id: 1, label: "ok" }, { id: 2 }]) {
        \\  objLoop += id + "/" + label + ";";
        \\}
        \\const loopOk =
        \\  declLoop === "k1=1;k2=9;" &&
        \\  assignLoop === "k1:1;k2:8;" &&
        \\  objLoop === "1/ok;2/none;";
        \\
        \\arrDeclOk && objDeclOk && assignOk && nestedParamOk && loopOk;
    );
    try testing.expect(ok == .bool_val and ok.bool_val);
}

test "null and undefined equal only each other" {
    try support.expectScripts(&.{
        .{ "[null == false, false == null, undefined == 0, null == 0, null == '', undefined == false, null == undefined, null != undefined, null != false].join()", "false,false,false,false,false,false,true,false,true" },
    });
}

test "functions repeated in a block" {
    const helper = "const t = (code) => { try { return typeof Function(code); } catch (e) { return e.name; } }; ";
    try support.expectScripts(&.{
        .{ helper ++ "t('{ function f() {} function f() {} }')", "function" },
        .{ helper ++ "[t('{ async function f() {} function f() {} }'), t('{ function f() {} function* f() {} }'), t('switch (0) { case 1: function f() {} default: async function* f() {} }'), t('\"use strict\"; { function f() {} function f() {} }')].join()", "SyntaxError,SyntaxError,SyntaxError,SyntaxError" },
        .{ helper ++ "t('function* f() {} async function f() {} function f() {}')", "function" },
    });
}

test "await as a name around static blocks" {
    const helper = "const t = (code) => { try { return typeof Function(code); } catch (e) { return e.name; } }; ";
    try support.expectScripts(&.{
        .{ helper ++ "['(() => { var await; })', '(() => { function await() {} })', '(() => ({ await }))', '(function await(await) {})'].map(c => t('class C { static { ' + c + '; } }')).join()", "function,function,function,function" },
        .{ helper ++ "['var await', '((await) => 1)', '((x = await) => 1)', '(() => { class D { static { await; } } })'].map(c => t('class C { static { ' + c + '; } }')).join()", "SyntaxError,SyntaxError,SyntaxError,SyntaxError" },
    });
}

test "closures in the head of a loop" {
    try support.expectScripts(&.{
        .{ "let a, b, c, d, run = true; for (let x = 'out', _ = a = () => x; run && (x = 'in', b = () => x); c = () => x) { d = () => x; run = false; } [a(), b(), c(), d()].join()", "out,in,in,in" },
        .{ "const fs = []; for (let i = 0; i < 3; i++) fs.push(() => i); fs.map(f => f()).join()", "0,1,2" },
    });
}

test "a slash after a function expression and after the name of" {
    try support.expectScripts(&.{
        .{ "[function () { return 1; } / function () {}, function f(a, b = (1)) {} / {}, {} / {}].join()", "NaN,NaN,NaN" },
        .{ "var of = 6, g = 2, n = 60; let r = ''; for (const m of /b/[Symbol.match]('abc')) r += m; for (const [x] of /c/.exec('abc')) r += x; n/of/g + r", "5bc" },
        .{ "function f() {} /a/.test('a') + String({ function: 1 }.function) + (() => { if (true) /re/.test('x'); return 2; })()", "true12" },
    });
}

test "what cannot be iterated" {
    try support.expectScripts(&.{
        .{ "const t = (f) => { try { f(); } catch (e) { return e.name; } return 'none'; }; const a = [1]; a[Symbol.iterator] = undefined; [t(() => { const [x] = a; }), t(() => [...a]), t(() => { for (const x of a) ; }), t(() => Math.max(...a)), t(() => { const [x] = 5; }), t(() => { const [x] = {}; })].join()", "TypeError,TypeError,TypeError,TypeError,TypeError,TypeError" },
        .{ "[[...'ab'], [...new Set([1])], [...new Map([[2, 3]])], [...new Uint8Array(2)], (function () { return [...arguments]; })(4), [...[5].values()]].join()", "a,b,1,2,3,0,0,4,5" },
    });
}

test "a derived constructor cannot catch its own wrong result" {
    try support.expectScripts(&.{
        .{ "const t = (f) => { try { f(); } catch (e) { return e.name; } return 'none'; }; class A {} class B extends A { constructor(r) { super(); try { return r; } catch (e) { return {}; } } } class C extends A { constructor() { try { return; } catch (e) { return {}; } } } [t(() => new B(0)), t(() => new B()), t(() => new C())].join()", "TypeError,none,ReferenceError" },
    });
}

test "a loop over keys leaves out those deleted meanwhile" {
    try support.expectScripts(&.{
        .{ "const o = { a: 1, b: 2, c: 3, 1: 0 }; const got = []; for (const k in o) { got.push(k); delete o.b; o.d = 4; } got.join()", "1,a,c" },
        .{ "const p = { x: 1, y: 2 }, o = { __proto__: p, a: 1, x: 5 }; const got = []; for (const k in o) { got.push(k); delete o.x; delete p.y; } got.join()", "a,x" },
        .{ "const a = [1, 2, 3, 4]; const got = []; for (const i in a) { got.push(i); a.length = 2; } for (const i in 'ab') got.push(i); for (const i in null) got.push(i); got.join()", "0,1,0,1" },
        .{ "const log = []; const p = new Proxy({ a: 1, b: 2 }, { ownKeys: (t) => (log.push('keys'), Reflect.ownKeys(t)), getOwnPropertyDescriptor: (t, k) => (log.push(k), Reflect.getOwnPropertyDescriptor(t, k)), has: () => log.push('has') }); for (const k in p) log.push('in ' + k); log.join()", "keys,a,b,in a,in b" },
    });
}

test "super calls the prototype of the class" {
    try support.expectScripts(&.{
        .{ "class A { constructor() { this.v = 'a'; } } class B { constructor() { this.v = 'b'; } } class C extends A { constructor() { super(); } } class D extends A {} const got = [new C().v]; Object.setPrototypeOf(C, B); Object.setPrototypeOf(D, B); got.push(new C().v, new D().v); Object.setPrototypeOf(C, null); try { new C(); } catch (e) { got.push(e.name); } got.join()", "a,b,b,TypeError" },
        .{ "class N extends null { constructor() { super(); } } try { new N(); } catch (e) { e.name; }", "TypeError" },
    });
}

test "spaces outside of ASCII end the flags of a regular expression" {
    try support.expectScripts(&.{
        .{ "eval('/a/g\\u00a0.flags') + eval('/a/\\u2028.source') + eval('/a/i\\ufeff.flags')", "gai" },
        .{ "const t = (s) => { try { return String(eval(s)); } catch (e) { return e.name; } }; [t('var a\\u2e2f'), t('var a\\u180eb'), t('var \\\\u0061\\u180e'), t('var \\\\u180e'), t('var \\\\u0061\\u00a0= 1; a'), t('var \\u00e9 = 2; \\u00e9')].join()", "SyntaxError,SyntaxError,SyntaxError,SyntaxError,1,2" },
    });
}

test "errors name what is missing, after the arguments ran" {
    const cases = [_]struct { []const u8, []const u8 }{
        .{ "nothing", "ReferenceError: nothing is not defined" },
        .{ "'use strict'; later = 1", "ReferenceError: later is not defined" },
        .{ "'x'.repeatedly(1)", "TypeError: repeatedly is not a function" },
        .{ "({ a: { b: 1 } }).a.b()", "TypeError: b is not a function" },
        // Each call names its own, also after an inner one failed.
        .{ "const o = {}; function inner() { try { o.second(); } catch (e) { return e.message; } } o.first(inner())", "TypeError: Value is not a function" },
        .{ "const o = {}; o.first(() => 1)", "TypeError: first is not a function" },
        .{ "const o = {}; let n = 0; try { o.first(n = 1); } catch (e) {} n", "1" },
        .{ "const o = {}; o[Symbol('s')]()", "TypeError: Value is not a function" },
        .{ "var u; u.size", "TypeError: Cannot read properties of null or undefined (reading 'size')" },
        .{ "null.size = 1", "TypeError: Cannot set properties of null or undefined (setting 'size')" },
        .{ "null[Symbol('s')]", "TypeError: Cannot read properties of null or undefined" },
        .{ "globalThis['x'.repeat(1e5)]()", "TypeError: Value is not a function" },
        .{ "try { null['a' + 'é'.repeat(100)] } catch (e) { e.message.length + e.message.slice(-4) }", "120éé')" },
    };
    for (cases) |case| {
        var eng = try js.Engine.init(testing.allocator, .{});
        defer eng.deinit();
        try testing.expectEqualStrings(case[1], try support.scriptText(&eng.inner, case[0]));
    }
}
