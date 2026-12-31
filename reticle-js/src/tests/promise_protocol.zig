//! How promises treat constructors, thenables and script that gets in between.

const std = @import("std");
const js = @import("../root.zig");
const gpa = std.testing.allocator;

/// Runs `source`, which logs to `out`, with all its microtasks.
pub fn expectLog(source: []const u8, expected: []const u8) !void {
    try expectLogWith(.{}, source, expected);
}

pub fn expectLogWith(limits: js.Limits, source: []const u8, expected: []const u8) !void {
    var eng = try js.Engine.init(gpa, limits);
    defer eng.deinit();
    _ = try eng.eval("const out = [], log = (x) => { out.push(String(x)); }, name = (f) => { try { f(); return 'none'; } catch (e) { return e.name; } };");
    _ = try eng.eval(source);
    try eng.drainMicrotasks();
    const got = try eng.eval("out.join()");
    try std.testing.expectEqualStrings(expected, got.string.bytes);
    try std.testing.expectEqual(0, eng.unhandledRejections().len);
}

test "any object with a then is a promise to wait for" {
    try expectLog(
        \\const thenable = { then(ok, no) { log(this === thenable); ok(1); ok(2); no(3); throw 4; } };
        \\Promise.resolve(thenable).then(log);
        \\new Promise((ok) => ok({ then(ok) { ok({ then(ok) { ok("deep"); } }); } })).then(log);
        \\Promise.resolve().then(() => ({ then(_, no) { no("no"); } })).catch(log);
        \\Promise.resolve({ get then() { throw "getter"; } }).catch(log);
        \\(async () => { log(await { then(ok) { ok("awaited"); } }); return { then(ok) { ok("returned"); } }; })().then(log);
        \\log("first");
    , "first,true,getter,1,awaited,deep,no,returned");
}

test "a promise keeps its first outcome" {
    try expectLog(
        \\let ok, no;
        \\const p = new Promise((a, b) => { ok = a; no = b; });
        \\ok(new Promise(() => {})); no(1); ok(2);
        \\p.then(log, log);
        \\new Promise((ok) => { ok("kept"); throw "lost"; }).then(log, log);
        \\new Promise((_, no) => { no("kept no"); throw "lost"; }).then(log, log);
        \\const self = new Promise((a) => { ok = a; }); ok(self);
        \\self.catch((e) => log(e.name));
    , "kept,kept no,TypeError");
}

test "a promise that waits for another cannot be resolved again by the host" {
    var eng = try js.Engine.init(gpa, .{});
    defer eng.deinit();
    const vm = &eng.inner;
    const p = try vm.heap.newPromise();
    try vm.setGlobal("p", .{ .promise = p });
    try vm.resolvePromise(p, try eng.eval("var got; p.then((x) => { got = x; }); ({ then(ok) { ok(1); } })"));
    try vm.resolvePromise(p, .{ .number = 2 });
    try eng.drainMicrotasks();
    try std.testing.expectEqual(1, (try eng.eval("got")).number);
}

test "jobs run in the order of the standard" {
    try expectLog(
        \\const p = Promise.resolve(0), ticks = async () => { for (let i = 1; i < 7; i++) { await 0; log(i); } };
        \\ticks();
        \\p.then(() => p).then(() => log("then"));
        \\(async () => p)().then(() => log("async"));
        \\(async () => { await p; log("await"); })();
        \\p.finally(() => {}).then(() => log("finally"));
    , "1,await,2,3,async,4,then,finally,5,6");
}

test "promises of subclasses" {
    try expectLog(
        \\class P extends Promise { constructor(f) { super(f); P.made = (P.made || 0) + 1; } }
        \\const p = P.resolve(1);
        \\const all = [p, p.then(), p.catch(), p.finally(), P.reject(1), P.all([]), P.race([]), P.allSettled([]), P.any([]), P.try(() => 1), P.withResolvers().promise];
        \\all[4].catch(() => {}); all[8].catch(() => {});
        \\log(all.every((x) => x instanceof P && x.constructor === P)); log(P.resolve(p) === p); log(Promise.resolve(p) === p); log(P.try(() => p) === p);
        \\class Q extends Promise { static get [Symbol.species]() { return Promise; } }
        \\log(new Q(() => {}).then() instanceof Q); log(P.made > 10);
        \\log(name(() => Promise(() => {}))); log(name(() => new Promise())); log(name(() => Promise.resolve.call(1, 1))); log(name(() => Promise.resolve.call(() => {}, 1)));
        \\log(name(() => Promise.resolve.call(function (f) { f(1, 2); f(1, 2); }, 1))); log(name(() => Promise.resolve.call(function (f) { f(() => {}); }, 1)));
    , "true,true,false,true,false,true,TypeError,TypeError,TypeError,TypeError,TypeError,TypeError");
}

test "methods go through resolve and then" {
    try expectLog(
        \\const kept = Promise.resolve;
        \\Promise.resolve = function (x) { log("resolve" + x); return kept.call(this, x); };
        \\Promise.all([1, 2]).then((x) => log(x.length));
        \\Promise.resolve = kept;
        \\Promise.prototype.catch.call({ then(a, b) { log([a, b, arguments.length].join("/")); } }, "x");
        \\Promise.prototype.finally.call({ then(a, b) { log([a, b].join("/")); } }, "y");
        \\Promise.resolve = 1; Promise.any([]).catch((e) => log(e.name));
    , "resolve1,resolve2,/x/2,y/y,TypeError,2");
}

test "an iterator is closed when script in between throws" {
    try expectLog(
        \\const from = (extra) => ({ [Symbol.iterator]: () => ({ next: () => ({ value: 1, done: false }), return() { log("closed"); return {}; }, ...extra }) });
        \\const bad = { then() {} }; class P extends Promise { static resolve() { throw "resolve"; } }
        \\P.all(from()).catch(log);
        \\Promise.all(from({ next() { throw "next"; } })).catch(log);
        \\Promise.race(from({ next: () => ({ get done() { throw "done"; } }) })).catch(log);
        \\Promise.all(1).catch((e) => log(e.name)); Promise.all().catch((e) => log(e.name));
    , "closed,resolve,next,done,TypeError,TypeError");
}

test "results of all, allSettled, any and race" {
    try expectLog(
        \\const later = (x) => Promise.resolve().then(() => x), fails = (x) => Promise.reject(x), json = (x) => log(JSON.stringify(x));
        \\Promise.all([later(1), 2, later(3)]).then(json);
        \\Promise.all([1, fails(2), fails(3)]).catch(json);
        \\Promise.allSettled([1, fails(2)]).then(json);
        \\Promise.any([fails(1), later(2), 3]).then(json);
        \\Promise.any([fails(1), fails(2)]).catch((e) => json([e.name, e.errors]));
        \\Promise.race([later(1), 2]).then(json);
        \\Promise.allKeyed({ a: later(1), b: 2, [Symbol.iterator]: 3 }).then((x) => { json(x); log(Object.getPrototypeOf(x)); log(x[Symbol.iterator]); });
        \\Promise.allSettledKeyed({ a: fails(1) }).then(json);
        \\Promise.allKeyed(1).catch((e) => log(e.name));
    ,
        \\TypeError,2,[{"status":"fulfilled","value":1},{"status":"rejected","reason":2}],3,["AggregateError",[1,2]],2,{"a":{"status":"rejected","reason":1}},[1,2,3],{"a":1,"b":2},null,3
    );
}

test "finally waits and does not change the outcome" {
    try expectLog(
        \\Promise.resolve(1).finally((...a) => { log(a.length); return 2; }).then(log);
        \\Promise.reject(3).finally(() => ({ then(ok) { log("waits"); ok(4); } })).catch(log);
        \\Promise.resolve(5).finally(() => { throw 6; }).catch(log);
        \\Promise.resolve(7).finally().then(log);
    , "0,waits,6,7,1,3");
}

test "what await does when a promise has another constructor" {
    try expectLog(
        \\const p = Promise.resolve(1); Object.defineProperty(p, "constructor", { get() { throw "ctor"; } });
        \\(async () => { try { await p; } catch (e) { log(e); } })();
        \\(async () => { const o = Promise.resolve(2); o.constructor = undefined; log(await o); })();
        \\(async () => { const o = Promise.resolve(3); o.constructor = Object; o.then = (f) => f("mine"); log(await o); })();
        \\(async function* () { try { yield p; } catch (e) { log("gen " + e); } })().next();
    , "ctor,gen ctor,mine,2");
}

test "what await throws at once is caught before the function waits" {
    try expectLog(
        \\const p = Promise.resolve(1); Object.defineProperty(p, "constructor", { get() { throw "ctor"; } });
        \\(async () => { try { await p; } catch { log("caught"); } try { await p; } finally { log("finally"); } })().catch(() => log("rejected")); log("after");
        \\(async function* () { try { await p; } catch { log("await"); } try { yield p; } catch { log("yield"); } })().next().then((r) => log("done " + r.done)); log("after generator");
        \\async function* g() { try { yield 1; } catch (e) { log("return " + e); } }
        \\(async () => { const it = g(); await it.next(); it.return(p).then((r) => log("ended " + r.done)); log("after return"); g().return(p).catch((e) => log("unstarted " + e)); log("after unstarted"); })();
    , "caught,finally,after,await,yield,after generator,rejected,done true,return ctor,after return,after unstarted,ended true,unstarted ctor");
}

test "only jobs that wait count toward their limit" {
    var eng = try js.Engine.init(gpa, .{ .max_microtasks = 1 });
    defer eng.deinit();
    _ = try eng.eval("var n = 0; (async () => { for (let i = 0; i < 100; i++) { await 0; n++; } })();");
    try eng.drainMicrotasks();
    try std.testing.expectEqual(100, (try eng.eval("n")).number);
    try std.testing.expectError(error.MicrotaskLimitExceeded, eng.eval("Promise.resolve().then(() => {}); Promise.resolve().then(() => {});"));
}

test "yield* of an async generator does not await what another iterator gives" {
    try expectLog(
        \\const inner = Promise.resolve(1), from = { [Symbol.asyncIterator]: () => ({ next: () => ({ value: inner, done: false }) }) };
        \\(async function* () { yield* from; })().next().then((r) => log(r.value === inner));
    , "true");
}
