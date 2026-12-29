const std = @import("std");
const js = @import("../root.zig");

const testing = std.testing;

test "Promise and microtask queue ordering with console.log" {
    var eng = try js.Engine.init(testing.allocator, .{});
    defer eng.deinit();

    _ = try eng.eval(
        \\console.log("sync-1");
        \\Promise.resolve(10)
        \\  .then(v => v * 2)
        \\  .then(v => { console.log("then-" + v); return v + 1; });
        \\Promise.reject("boom")
        \\  .catch(err => { console.log("caught-" + err); });
        \\console.log("sync-2");
    );
    try testing.expectEqualStrings("sync-1\nsync-2", eng.consoleOutput());

    try eng.drainMicrotasks();
    try testing.expectEqualStrings("sync-1\nsync-2\ncaught-boom\nthen-20", eng.consoleOutput());
}

test "Promise adoption, finally pass-through, all/allSettled/race, and unhandled rejections" {
    var eng = try js.Engine.init(testing.allocator, .{});
    defer eng.deinit();

    _ = try eng.eval(
        \\let log = [];
        \\
        \\// 1. Executor adoption + idempotency
        \\let resolveInner;
        \\const inner = new Promise((res) => { resolveInner = res; });
        \\const outer = new Promise((res, rej) => {
        \\  res(inner);
        \\  rej("ignored-after-resolve");
        \\});
        \\outer.then(v => log.push("adopt:" + v));
        \\resolveInner("ok42");
        \\
        \\// 2. .finally() receives 0 args, preserves fulfillment & rejection, and overrides on throw
        \\let finFulArgs = -1;
        \\Promise.resolve("orig-val")
        \\  .finally(function() { finFulArgs = 0; return "ignored"; })
        \\  .then(v => log.push("fin-ful:" + v + ":" + finFulArgs));
        \\
        \\Promise.reject("orig-err")
        \\  .finally(() => "ignored-on-reject")
        \\  .catch(e => log.push("fin-rej:" + e));
        \\
        \\Promise.resolve("ok")
        \\  .finally(() => { throw new Error("fin-boom"); })
        \\  .catch(e => log.push("fin-throw:" + e.message));
        \\
        \\// 3. Promise.all with pending promises settling out of order preserves index order
        \\let r1, r2;
        \\const p1 = new Promise(r => { r1 = r; });
        \\const p2 = new Promise(r => { r2 = r; });
        \\Promise.all([p1, "imm", p2]).then(arr => log.push("all:" + arr.join(",")));
        \\r2("second");
        \\r1("first");
        \\
        \\Promise.all([]).then(arr => log.push("all-empty:" + arr.length));
        \\Promise.all(123).catch(e => log.push("all-bad:" + e.name));
        \\
        \\// 4. Promise.allSettled
        \\let sFul, sRej;
        \\const ps1 = new Promise(r => { sFul = r; });
        \\const ps2 = new Promise((_, j) => { sRej = j; });
        \\Promise.allSettled([ps1, ps2, 99]).then(res => {
        \\  log.push("settled:" + res.map(x => x.status + "=" + (x.status === "fulfilled" ? x.value : x.reason)).join("|"));
        \\});
        \\sRej("nope");
        \\sFul("yep");
        \\
        \\// 5. Promise.race (fulfill wins, reject wins, empty stays pending)
        \\let raceA, raceB;
        \\const ra = new Promise(r => { raceA = r; });
        \\const rb = new Promise(r => { raceB = r; });
        \\Promise.race([ra, rb]).then(v => log.push("race-ok:" + v));
        \\raceB("fast");
        \\raceA("slow");
        \\
        \\let rRej;
        \\const rr = new Promise((_, j) => { rRej = j; });
        \\const never = new Promise(() => {});
        \\Promise.race([never, rr]).catch(e => log.push("race-rej:" + e));
        \\rRej("err-first");
        \\
        \\let emptyRaceSettled = false;
        \\Promise.race([]).then(() => { emptyRaceSettled = true; }, () => { emptyRaceSettled = true; });
        \\
        \\// 6. Handled vs unhandled rejections
        \\const handledP = Promise.reject("was-handled");
        \\handledP.catch(() => {});
        \\Promise.reject("unhandled-reason");
    );

    try eng.drainMicrotasks();

    const summary = try eng.eval(
        \\const map = {};
        \\for (const item of log) map[item] = true;
        \\const ok =
        \\  map["adopt:ok42"] === true &&
        \\  map["fin-ful:orig-val:0"] === true &&
        \\  map["fin-rej:orig-err"] === true &&
        \\  map["fin-throw:fin-boom"] === true &&
        \\  map["all:first,imm,second"] === true &&
        \\  map["all-empty:0"] === true &&
        \\  map["all-bad:TypeError"] === true &&
        \\  map["settled:fulfilled=yep|rejected=nope|fulfilled=99"] === true &&
        \\  map["race-ok:fast"] === true &&
        \\  map["race-rej:err-first"] === true &&
        \\  emptyRaceSettled === false;
        \\ok;
    );
    try testing.expect(summary == .bool_val and summary.bool_val);

    // Exactly 1 unhandled rejection ("unhandled-reason")
    const unhandled = eng.unhandledRejections();
    try testing.expectEqual(@as(usize, 1), unhandled.len);
    try testing.expect(unhandled[0] == .string);
    try testing.expectEqualStrings("unhandled-reason", unhandled[0].string.bytes);
    eng.clearUnhandledRejections();
    try testing.expectEqual(@as(usize, 0), eng.unhandledRejections().len);
}

test "Promise hostile microtask chain, cycle detection, and unhandled rejection cap" {
    // 1. Hostile infinite microtask chain ends with the instructions
    {
        var eng = try js.Engine.init(testing.allocator, .{
            .max_microtasks = 512,
        });
        defer eng.deinit();

        _ = try eng.eval(
            \\function spin() {
            \\  return Promise.resolve().then(spin);
            \\}
            \\spin();
        );
        try testing.expectError(error.InstructionLimitExceeded, eng.drainMicrotasks());
        // Queue was cleanly reset so subsequent drains succeed.
        try eng.drainMicrotasks();
    }

    // 2. Self-resolution cycle rejects with TypeError
    {
        var eng = try js.Engine.init(testing.allocator, .{});
        defer eng.deinit();

        _ = try eng.eval(
            \\let cycleErr = "";
            \\let p;
            \\p = Promise.resolve().then(() => p);
            \\p.catch(e => { cycleErr = e.name; });
        );
        try eng.drainMicrotasks();
        const res = try eng.eval("cycleErr");
        try testing.expect(res == .string);
        try testing.expectEqualStrings("TypeError", res.string.bytes);
    }

    // 3. Unhandled rejections list is strictly capped by max_unhandled_rejections
    {
        var eng = try js.Engine.init(testing.allocator, .{ .max_unhandled_rejections = 3 });
        defer eng.deinit();

        _ = try eng.eval(
            \\for (let i = 0; i < 10; i++) Promise.reject("r" + i);
        );
        try eng.drainMicrotasks();
        try testing.expectEqual(@as(usize, 3), eng.unhandledRejections().len);
    }
}

test "Promise.any and AggregateError semantics and bounds" {
    var eng = try js.Engine.init(testing.allocator, .{});
    defer eng.deinit();

    _ = try eng.eval(
        \\let firstWin = null;
        \\let allRejOk = false;
        \\let emptyRejOk = false;
        \\let nonIterOk = false;
        \\let directAggOk = false;
        \\
        \\// Direct AggregateError constructor
        \\const ae = new AggregateError(["e1", "e2"], "failed all");
        \\directAggOk = (ae instanceof AggregateError) &&
        \\  (ae instanceof Error) &&
        \\  ae.name === "AggregateError" &&
        \\  ae.message === "failed all" &&
        \\  Array.isArray(ae.errors) &&
        \\  ae.errors.length === 2 &&
        \\  ae.errors[0] === "e1" &&
        \\  ae.errors[1] === "e2";
        \\
        \\// First fulfillment wins even when earlier promises reject
        \\Promise.any([
        \\  Promise.reject("nope1"),
        \\  Promise.resolve("winner"),
        \\  Promise.resolve("later"),
        \\]).then(v => { firstWin = v; });
        \\
        \\// All rejected -> AggregateError preserving input order
        \\Promise.any([
        \\  Promise.reject("r0"),
        \\  Promise.reject("r1"),
        \\  Promise.reject("r2"),
        \\]).catch(e => {
        \\  allRejOk = (e instanceof AggregateError) &&
        \\    (e instanceof Error) &&
        \\    e.name === "AggregateError" &&
        \\    e.errors.length === 3 &&
        \\    e.errors[0] === "r0" &&
        \\    e.errors[1] === "r1" &&
        \\    e.errors[2] === "r2";
        \\});
        \\
        \\// Empty iterable -> AggregateError with empty errors
        \\Promise.any([]).catch(e => {
        \\  emptyRejOk = (e instanceof AggregateError) &&
        \\    Array.isArray(e.errors) &&
        \\    e.errors.length === 0;
        \\});
        \\
        \\// Non-iterable -> TypeError
        \\Promise.any(123).catch(e => {
        \\  nonIterOk = (e instanceof TypeError) && e.name === "TypeError";
        \\});
    );
    try eng.drainMicrotasks();

    const ok = try eng.eval(
        \\firstWin === "winner" && allRejOk && emptyRejOk && nonIterOk && directAggOk;
    );
    try testing.expect(ok == .bool_val and ok.bool_val);
}

test "async/await functions, arrows, methods, try/catch/finally, and unhandled rejections" {
    var eng = try js.Engine.init(testing.allocator, .{});
    defer eng.deinit();

    _ = try eng.eval(
        \\const log = [];
        \\
        \\// 1. async function declaration, expression, arrow, and class/object methods
        \\async function addAsync(a, b) {
        \\  const x = await a;
        \\  const y = await Promise.resolve(b);
        \\  return x + y;
        \\}
        \\const mulAsync = async (a, b) => (await a) * (await b);
        \\const incAsync = async x => (await x) + 1;
        \\class Calc {
        \\  constructor(base) { this.base = base; }
        \\  async compute(v) {
        \\    const a = await Promise.resolve(v);
        \\    return this.base + a;
        \\  }
        \\}
        \\const obj = {
        \\  factor: 3,
        \\  async scale(v) {
        \\    return (await v) * this.factor;
        \\  }
        \\};
        \\
        \\// 2. Suspension & resumption across pending promises + Promise.all
        \\let resolveDelayed;
        \\const delayed = new Promise(r => { resolveDelayed = r; });
        \\async function pipeline() {
        \\  log.push("start");
        \\  const d = await delayed;
        \\  log.push("after:" + d);
        \\  const [s, m, i, c, sc] = await Promise.all([
        \\    addAsync(10, 5),
        \\    mulAsync(3, 4),
        \\    incAsync(9),
        \\    new Calc(100).compute(23),
        \\    obj.scale(7),
        \\  ]);
        \\  return [d, s, m, i, c, sc].join(",");
        \\}
        \\let pipeResult = "";
        \\pipeline().then(r => { pipeResult = r; });
        \\log.push("sync-after-call");
        \\resolveDelayed(42);
        \\
        \\// 3. try/catch/finally across await (catch + finally + return inside try)
        \\const tcfLog = [];
        \\async function catchAcrossAwait() {
        \\  try {
        \\    tcfLog.push("try1");
        \\    await Promise.reject(new Error("boom"));
        \\    tcfLog.push("unreachable");
        \\  } catch (e) {
        \\    tcfLog.push("catch:" + e.message);
        \\    const recovered = await Promise.resolve("ok");
        \\    tcfLog.push("rec:" + recovered);
        \\  } finally {
        \\    tcfLog.push("fin1");
        \\  }
        \\}
        \\async function returnInTryWithFinally() {
        \\  try {
        \\    const v = await Promise.resolve(77);
        \\    return v;
        \\  } finally {
        \\    tcfLog.push("fin-ret");
        \\  }
        \\}
        \\let retVal = 0;
        \\catchAcrossAwait();
        \\returnInTryWithFinally().then(v => { retVal = v; });
    );
    try eng.drainMicrotasks();

    const ok = try eng.eval(
        \\log.join("|") === "start|sync-after-call|after:42" &&
        \\  pipeResult === "42,15,12,10,123,21" &&
        \\  tcfLog.join("|") === "try1|catch:boom|fin-ret|rec:ok|fin1" &&
        \\  retVal === 77;
    );
    try testing.expect(ok == .bool_val and ok.bool_val);

    // 4. Unhandled async rejection tracking
    eng.clearUnhandledRejections();
    _ = try eng.eval(
        \\async function willFail() {
        \\  await Promise.resolve(1);
        \\  throw new Error("unhandled-async");
        \\}
        \\willFail();
    );
    try eng.drainMicrotasks();
    try testing.expectEqual(@as(usize, 1), eng.unhandledRejections().len);
    const rej = eng.unhandledRejections()[0];
    try testing.expect(rej == .err);
    try testing.expectEqualStrings("unhandled-async", rej.err.message);
}

test "hostile budgets (ArrayBuffer byte caps, infinite custom iterator, infinite await loop)" {
    // 1. Single ArrayBuffer cap
    {
        var eng = try js.Engine.init(testing.allocator, .{
            .heap = .{
                .max_single_array_buffer_bytes = 64,
                .max_array_buffer_bytes = 128,
            },
        });
        defer eng.deinit();
        try testing.expectError(error.ArrayBufferLimitExceeded, eng.eval("new ArrayBuffer(65);"));
        try testing.expectError(error.ArrayBufferLimitExceeded, eng.eval("new Uint8Array(65);"));
        // Two 64-byte buffers fit (128 total), third exceeds total cap
        _ = try eng.eval("const a = new ArrayBuffer(64); const b = new ArrayBuffer(64);");
        try testing.expectError(error.ArrayBufferLimitExceeded, eng.eval("new ArrayBuffer(1);"));
    }

    // 2. Infinite custom [Symbol.iterator]() terminates cleanly under budget
    {
        var eng = try js.Engine.init(testing.allocator, .{
            .max_instructions = 2_000,
            .max_collection_entries = 64,
        });
        defer eng.deinit();
        const res = eng.eval(
            \\const inf = {
            \\  [Symbol.iterator]() {
            \\    return { next() { return { value: 1, done: false }; } };
            \\  }
            \\};
            \\const arr = [...inf];
        );
        try testing.expect(res == error.HeapLimitExceeded or res == error.InstructionLimitExceeded);
    }

    // 3. Infinite await microtask loop ends with the instructions
    {
        var eng = try js.Engine.init(testing.allocator, .{
            .max_microtasks = 32,
            .max_instructions = 50_000,
        });
        defer eng.deinit();
        _ = try eng.eval(
            \\async function spin() {
            \\  while (true) {
            \\    await Promise.resolve(1);
            \\  }
            \\}
            \\spin();
        );
        const res = eng.drainMicrotasks();
        try testing.expectError(error.InstructionLimitExceeded, res);
    }
}

test "handled promises take no room from those that nothing handles" {
    var eng = try js.Engine.init(testing.allocator, .{ .max_unhandled_rejections = 3 });
    defer eng.deinit();
    _ = try eng.eval("for (let i = 0; i < 10; i++) Promise.reject(i).catch(() => {}); Promise.reject('open');");
    try eng.drainMicrotasks();
    try testing.expectEqual(1, eng.unhandledRejections().len);
    try testing.expectEqualStrings("open", eng.unhandledRejections()[0].string.bytes);
}

test "rejections are heard also when the jobs run out of instructions" {
    var eng = try js.Engine.init(testing.allocator, .{});
    defer eng.deinit();
    _ = try eng.eval("Promise.reject('open'); (function spin() { return Promise.resolve().then(spin); })();");
    try testing.expectError(error.InstructionLimitExceeded, eng.drainMicrotasks());
    try testing.expectEqual(1, eng.unhandledRejections().len);
}
