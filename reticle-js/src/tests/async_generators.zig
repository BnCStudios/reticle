//! Async generators, `yield*` in them and sync iterators where async ones are needed.

const std = @import("std");
const js = @import("../root.zig");
const expectLog = @import("promise_protocol.zig").expectLog;
const vmFromOpaque = @import("../builtins/common.zig").vmFromOpaque;
const gpa = std.testing.allocator;

test "return at a yield runs the finally blocks and waits for its value" {
    try expectLog(
        \\const show = (n) => (r) => log(n + JSON.stringify(r)), oops = (n) => (e) => log(n + "!" + (e.name || e));
        \\async function* a() { try { yield 1; yield 2; } finally { log("cleanup"); await 0; yield "last"; log("after"); } }
        \\const g = a();
        \\g.next().then(show("a")); g.return("r").then(show("b")); g.next().then(show("c")); g.next().then(show("d"));
        \\g.return(Promise.reject("late")).then(show("e"), oops("e"));
    ,
        \\a{"value":1,"done":false},cleanup,after,b{"value":"last","done":false},c{"value":"r","done":true},d{"done":true},e!late
    );
}

test "throw and return at each state of an async generator" {
    try expectLog(
        \\const show = (n) => (r) => log(n + JSON.stringify(r)), oops = (n) => (e) => log(n + "!" + (e.name || e));
        \\async function* a() { try { yield 1; } catch (e) { log("caught " + e); return Promise.resolve("ret"); } }
        \\const g = a(); g.next(); g.throw("t").then(show("a")); g.throw("u").catch(oops("b")); g.next().then(show("c"));
        \\const h = a(); h.next(); h.return(Promise.reject("bad")).then(show("d"), oops("d"));
        \\const k = a(); k.throw("early").catch(oops("e")); k.next().then(show("f"));
        \\const m = a(); m.return(Promise.resolve("never ran")).then(show("g"));
    ,
        \\caught t,e!early,f{"done":true},caught bad,g{"value":"never ran","done":true},a{"value":"ret","done":true},b!u,c{"done":true},d{"value":"ret","done":true}
    );
}

test "yield* hands on what it receives" {
    try expectLog(
        \\const show = (n) => (r) => log(n + JSON.stringify(r)), oops = (n) => (e) => log(n + "!" + (e.name || e));
        \\const inner = { [Symbol.asyncIterator]() { return this; },
        \\  get next() { log("get next"); return (...v) => { log("next " + v.length + v[0]); return { value: "n", done: v[0] === "stop" }; }; },
        \\  return(v) { log("return " + v); return { value: "R" + v, done: true }; } };
        \\async function* a() { try { log("got " + (yield* inner)); yield* inner; } finally { log("finally"); } }
        \\const g = a();
        \\g.next("lost").then(show("a")); g.next("x").then(show("b")); g.next("stop").then(show("c")); g.return("z").then(show("d")); g.next().then(show("e"));
        \\const h = a(); h.next(); h.throw("t").then(show("f"), oops("f"));
    ,
        \\get next,next 1undefined,get next,next 1undefined,next 1x,return undefined,a{"value":"n","done":false},next 1stop,finally,b{"value":"n","done":false},got n,get next,next 1undefined,f!TypeError,c{"value":"n","done":false},return z,finally,d{"value":"Rz","done":true},e{"done":true}
    );
}

test "a sync iterator where an async one is needed" {
    try expectLog(
        \\const oops = (n) => (e) => log(n + "!" + (e.name || e));
        \\const it = (values) => ({ [Symbol.iterator]() { let i = 0; return { next() { return i < values.length ? { value: values[i++], done: false } : { value: "end", done: true }; }, return() { log("closed"); return {}; } }; } });
        \\(async () => {
        \\  for await (const x of [Promise.resolve(1), 2]) log(x);
        \\  try { for await (const x of it([1, Promise.reject("no")])) log(x); } catch (e) { log("caught " + e); }
        \\  const g = (async function* () { return yield* it([Promise.resolve("p")]); })();
        \\  log(JSON.stringify([await g.next(), await g.next(), await g.next()]));
        \\  const h = (async function* () { yield* it([1, 2]); })();
        \\  await h.next(); await h.throw("x").catch(oops("throw")); 
        \\  const k = (async function* () { yield* it([1, 2]); })();
        \\  await k.next(); log(JSON.stringify(await k.return("v")));
        \\})();
    ,
        \\1,2,1,closed,caught no,[{"value":"p","done":false},{"value":"end","done":true},{"done":true}],closed,throw!TypeError,closed,{"done":false}
    );
}

test "requests from inside and on other objects" {
    try expectLog(
        \\const proto = Object.getPrototypeOf(async function* () {}).prototype;
        \\for (const m of ["next", "return", "throw"]) { const p = proto[m].call({}); p.catch((e) => log(m + e.name)); }
        \\const g = (async function* () { const again = g.next(); log("inside"); yield 1; yield await again.then ? 2 : 3; })();
        \\g.next().then((r) => log(r.value)); g.next().then((r) => log(r.value));
        \\async function* thrower() { throw "body"; }
        \\const t = thrower(); t.next().catch(log); t.next().then((r) => log(r.done));
    ,
        \\inside,nextTypeError,returnTypeError,throwTypeError,body,true,1,undefined
    );
}

test "async generators take as many jobs as the standard says" {
    try expectLog(
        \\const order = async (n, k) => { for (let i = 0; i < k; i++) { await 0; log(n + i); } };
        \\async function* a() { yield 1; yield* (async function* () { yield 2; })(); return 3; }
        \\(async () => { for await (const x of a()) log("x" + x); log("done"); })();
        \\order("t", 16);
    ,
        \\t0,x1,t1,t2,t3,x2,t4,t5,t6,done,t7,t8,t9,t10,t11,t12,t13,t14,t15
    );
}

test "for await closes its iterator and waits for that" {
    try expectLog(
        \\const from = (n, extra = {}) => ({ i: 0, [Symbol.asyncIterator]() { return this; }, async next() { return { value: ++this.i, done: this.i > n }; }, return() { log("close"); return Promise.resolve({}); }, ...extra });
        \\const tries = async (n, f) => { try { log(n + " " + await f()); } catch (e) { log(n + "!" + (e.name || e)); } };
        \\(async () => {
        \\  await tries("end", async () => { let s = 0; for await (const x of from(3)) s += x; return s; });
        \\  await tries("break", async () => { for await (const x of from(3)) if (x === 2) break; return "out"; });
        \\  await tries("return", async () => { for await (const x of from(3)) for await (const y of from(1)) return x + y; });
        \\  await tries("continue", async () => { let s = 0; outer: for (const k of [1, 2]) for await (const x of from(3)) { s += x; if (x === 2) continue outer; } return s; });
        \\  await tries("throw", async () => { for await (const x of from(3)) throw "body"; });
        \\  await tries("throw both", async () => { for await (const x of from(3, { return() { throw "closing"; } })) throw "body"; });
        \\  await tries("break fails", async () => { for await (const x of from(3, { return: async () => { throw "closing"; } })) break; });
        \\  await tries("no object", async () => { for await (const x of from(3, { return: async () => 1 })) break; });
        \\  await tries("no object, throws", async () => { for await (const x of from(3, { return: async () => 1 })) throw "body"; });
        \\  await tries("no return", async () => { for await (const x of from(3, { return: undefined })) break; return "ok"; });
        \\  await tries("next fails", async () => { for await (const x of from(3, { next() { throw "next"; } })) log(x); });
        \\  await tries("done fails", async () => { for await (const x of from(3, { async next() { return { get done() { throw "done"; } }; } })) log(x); });
        \\  const g = (async function* () { try { for await (const x of from(3)) yield x; } finally { log("finally"); } })();
        \\  await tries("generator", async () => { await g.next(); return JSON.stringify(await g.return("v")); });
        \\  const h = (async function* () { for await (const x of from(3, { return() { throw "closing"; } })) yield x; })();
        \\  await tries("generator fails", async () => { await h.next(); return JSON.stringify(await h.return("v")); });
        \\  await tries("pattern", async () => { for await (const { a: { b } } of from(3)) log(b); });
        \\  await tries("caught", async () => { try { for await (const x of from(3)) { try { throw 1; } catch { break; } finally { log("inner"); } } } finally { log("outer"); } return "ok"; });
        \\})();
    ,
        \\end 6,close,break out,close,close,return 2,close,close,continue 6,close,throw!body,throw both!body,break fails!closing,no object!TypeError,no object, throws!body,no return ok,next fails!next,done fails!done,close,finally,generator {"value":"v","done":true},generator fails!closing,close,pattern!TypeError,inner,close,outer,caught ok
    );
}

test "thousands of awaits in a row" {
    var eng = try js.Engine.init(gpa, .{});
    defer eng.deinit();
    _ = try eng.eval(
        \\var sum = 0, chained = 0, all;
        \\(async () => { for (let i = 0; i < 5000; i++) sum += await 1; })();
        \\let p = Promise.resolve(); for (let i = 0; i < 3000; i++) p = p.then(() => chained++);
        \\Promise.all(Array.from({ length: 5000 }, (_, i) => Promise.resolve(i))).then((x) => all = x.length);
    );
    try eng.drainMicrotasks();
    try std.testing.expectEqualStrings("5000 3000 5000", (try eng.eval("[sum, chained, all].join(' ')")).string.bytes);
}

test "jobs that queue each other end with the instructions" {
    for ([_][]const u8{
        "(async () => { while (true) await 0; })();",
        "function again() { Promise.resolve().then(again); } again();",
        "const never = { then(ok) { ok(never); } }; Promise.resolve(never);",
        "(async function* () { while (true) yield; })().next(); (async () => { for await (const x of (async function* () { while (true) yield 1; })()); })();",
    }) |source| {
        var eng = try js.Engine.init(gpa, .{ .max_instructions = 100_000 });
        defer eng.deinit();
        _ = try eng.eval(source);
        try std.testing.expectError(error.InstructionLimitExceeded, eng.drainMicrotasks());
        eng.inner.resetInstructionCount();
        _ = try eng.eval("var later = 0; Promise.resolve(1).then((x) => { later = x; });");
        try eng.drainMicrotasks();
        try std.testing.expectEqual(1, (try eng.eval("later")).number);
        // What waited does not pile up.
        try std.testing.expect(eng.inner.microtasks.capacity < 64);
    }
}

test "jobs without script cost instructions" {
    var eng = try js.Engine.init(gpa, .{});
    defer eng.deinit();
    _ = try eng.eval("let p = Promise.resolve(); for (let i = 0; i < 1000; i++) p = p.then();");
    const before = eng.inner.instruction_count;
    try eng.drainMicrotasks();
    try std.testing.expect(eng.inner.instruction_count - before >= 999 * 4);
}

fn drainAgain(ctx: *anyopaque, _: ?*anyopaque, _: js.Value, _: []const js.Value) anyerror!js.Value {
    try vmFromOpaque(ctx).drainMicrotasks();
    return .undefined;
}

test "a host that drains in a job leaves the others for later" {
    var eng = try js.Engine.init(gpa, .{});
    defer eng.deinit();
    const vm = &eng.inner;
    try vm.setGlobal("drain", .{ .native_fn = try vm.heap.newBuiltin("drain", drainAgain, null, 0) });
    _ = try eng.eval(
        \\var order = '';
        \\Promise.resolve().then(() => { order += 'a'; drain(); order += 'b'; });
        \\Promise.resolve().then(() => { order += 'c'; });
    );
    try eng.drainMicrotasks();
    try std.testing.expectEqualStrings("abc", (try eng.eval("order")).string.bytes);
}
