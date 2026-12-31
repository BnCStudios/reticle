//! `using`, `await using`, and the stacks of resources.

const std = @import("std");
const js = @import("../root.zig");
const expectAll = @import("date.zig").expectAll;
const expectLog = @import("promise_protocol.zig").expectLog;
const gpa = std.testing.allocator;

test "using disposes of its values in reverse however the block ends" {
    try expectLog(
        \\const r = (n) => ({ [Symbol.dispose]() { log("-" + n); } });
        \\{ using a = r("a"), b = r("b"), none = null; log("in"); }
        \\const f = () => { using x = r("x"); { using y = r("y"); return log("return"); } };
        \\f();
        \\for (const i of [1, 2, 3]) { using x = r(i); if (i === 1) continue; break; }
        \\out: { using x = r("label"); break out; }
        \\try { using x = r("thrown"); throw "t"; } catch (e) { log(e); }
        \\for (using x of [r("of1"), r("of2")]) log("round");
        \\for (using x = r("head"), i = null; ; ) { log("body"); break; }
        \\function* g() { using x = r("gen"); yield 1; yield 2; }
        \\for (const v of g()) { log(v); break; }
        \\switch (1) { case 1: { using x = r("case"); } }
    , "in,-b,-a,return,-y,-x,-1,-2,-label,-thrown,t,round,-of1,round,-of2,body,-head,1,-gen,-case");
}

test "errors while disposing are kept together" {
    try expectLog(
        \\const bad = (n) => ({ [Symbol.dispose]() { throw n; } });
        \\try { using a = bad("a"), b = bad("b"); throw "body"; } catch (e) {
        \\  log(e instanceof SuppressedError); log(e.error); log(e.suppressed.error); log(e.suppressed.suppressed); log(e.message === "");
        \\}
        \\try { using a = bad("only"); } catch (e) { log(e); }
        \\log(name(() => { using a = 1; }));
        \\log(name(() => { using a = {}; }));
        \\log(name(() => { using a = { [Symbol.dispose]: 1 }; }));
        \\log(name(() => { using a = null; a = 2; }));
        \\const e = new SuppressedError(1, 2, "m"); log([e.error, e.suppressed, e.message, Object.keys(e).length, SuppressedError.length].join("|"));
    , "true,a,b,body,true,only,TypeError,TypeError,TypeError,TypeError,1|2|m|0|3");
}

test "await using waits for each value" {
    try expectLog(
        \\const r = (n) => ({ async [Symbol.asyncDispose]() { log("<" + n); await 0; log(n + ">"); } });
        \\const s = { [Symbol.dispose]() { log("sync"); } };
        \\(async () => {
        \\  { await using a = r("a"), b = r("b"), c = s; log("in"); }
        \\  log("after");
        \\  try { await using a = { [Symbol.asyncDispose]() { return Promise.reject("no"); } }; throw "body"; } catch (e) { log(e.error + e.suppressed); }
        \\  try { await using a = { [Symbol.dispose]() { throw "sync no"; } }; } catch (e) { log(e); }
        \\  for (await using x of [r("of")]) log("round");
        \\  await (async () => { await using x = r("ret"); return log("return"); })();
        \\  { await using x = null; }
        \\  log("end");
        \\})();
        \\log("first");
    , "in,sync,first,<b,b>,<a,a>,after,nobody,sync no,round,<of,of>,return,<ret,ret>,end");
}

test "using is a declaration only before a name on the same line" {
    const Syntax = struct { source: []const u8, is_valid: bool };
    for ([_]Syntax{
        .{ .source = "var using = [1]; using[0]; using\nx: 1; for (using of [2]) ; for (using in {}) ;", .is_valid = true },
        .{ .source = "{ using\n = 1; } var using;", .is_valid = true },
        .{ .source = "async () => { var using, y; await using; await\nusing; for await (using y of []) ; }", .is_valid = true },
        .{ .source = "for (using of = null; false; ) ;", .is_valid = true },
        .{ .source = "() => { using x = null; }", .is_valid = true },
        .{ .source = "using x = null;", .is_valid = false },
        .{ .source = "{ using x; }", .is_valid = false },
        .{ .source = "{ using [x] = null; }", .is_valid = true },
        .{ .source = "{ using x = null, {y} = null; }", .is_valid = false },
        .{ .source = "{ using let = null; }", .is_valid = false },
        .{ .source = "{ using x = null; let x; }", .is_valid = false },
        .{ .source = "if (1) using x = null;", .is_valid = false },
        .{ .source = "{ a: using x = null; }", .is_valid = false },
        .{ .source = "switch (1) { case 1: using x = null; }", .is_valid = false },
        .{ .source = "for (using x in {}) ;", .is_valid = false },
        .{ .source = "() => { await using x = null; }", .is_valid = false },
    }) |case| {
        errdefer std.debug.print("in {s}\n", .{case.source});
        if (js.parser.parse(gpa, case.source, .{})) |program| {
            var parsed = program;
            defer parsed.deinit();
            try std.testing.expect(case.is_valid);
        } else |err| {
            try std.testing.expectEqual(error.InvalidSyntax, err);
            try std.testing.expect(!case.is_valid);
        }
    }
}

test "DisposableStack" {
    try expectLog(
        \\const s = new DisposableStack();
        \\const v = { [Symbol.dispose]() { log("use " + (this === v)); } };
        \\log(s.use(v) === v); log(s.use(null)); log(s.adopt(5, (x) => log("adopt " + x))); log(s.defer(() => log("defer")));
        \\const moved = s.move();
        \\log(s.disposed); log(moved.disposed); s.dispose(); log(name(() => s.use(null))); log(name(() => s.move()));
        \\moved[Symbol.dispose](); moved.dispose(); log(moved.disposed);
        \\log(name(() => DisposableStack())); log(name(() => moved.disposed.x.y)); log(name(() => DisposableStack.prototype.disposed));
        \\log(name(() => new DisposableStack().adopt(1))); log(Object.prototype.toString.call(moved));
        \\class Own extends DisposableStack {} log(new Own().move() instanceof Own);
        \\{ using t = new DisposableStack(); t.defer(() => log("using")); }
    , "true,null,5,undefined,true,false,ReferenceError,ReferenceError,defer,adopt 5,use true,true,TypeError,TypeError,TypeError,TypeError,[object DisposableStack],false,using");
}

test "AsyncDisposableStack" {
    try expectLog(
        \\const s = new AsyncDisposableStack();
        \\s.defer(async () => { log("first in"); throw "e1"; });
        \\s.adopt(1, async (x) => { await 0; log("adopt " + x); throw "e2"; });
        \\s.use({ [Symbol.dispose]() { log("sync"); return Promise.reject("ignored").catch(() => {}); } });
        \\s.disposeAsync().catch((e) => log(e.error + e.suppressed));
        \\log(s.disposed);
        \\s[Symbol.asyncDispose]().then((x) => log("again " + x));
        \\AsyncDisposableStack.prototype.disposeAsync.call({}).catch((e) => log(e.name));
    , "sync,true,again undefined,TypeError,adopt 1,first in,e1e2");
}

test "iterators dispose of themselves by returning" {
    try expectLog(
        \\{ using it = { __proto__: Iterator.prototype, next() {}, return() { log("sync return"); } }; }
        \\{ using none = { __proto__: Iterator.prototype }; }
        \\async function* g() { try { yield 1; } finally { log("async return"); } }
        \\(async () => { await using it = g(); log((await it.next()).value); })();
    , "sync return,1,async return");
}

test "the symbols are the same in every realm and cannot be replaced" {
    try expectAll(.{}, &.{
        .{ "Symbol.dispose.description + Symbol.asyncDispose.description", "Symbol.disposeSymbol.asyncDispose" },
        .{ "Object.getOwnPropertyDescriptor(Symbol, 'dispose').writable", "false" },
        .{ "Symbol.keyFor(Symbol.dispose)", "undefined" },
    });
}

test "resources survive collections until they are disposed of" {
    var vm = try js.vm.Vm.init(gpa, .{ .max_instructions = 5_000_000, .heap = .{ .stress = true } });
    defer vm.deinit();
    _ = try vm.eval(
        \\var out = "";
        \\const r = (n) => ({ n: { n }, [Symbol.dispose]() { [{}]; out += this.n.n; }, async [Symbol.asyncDispose]() { await [{}]; out += this.n.n; } });
        \\function f() { using a = r("a"), b = r("b"); for (let i = 0; i < 20; i++) [{}]; }
        \\f();
        \\(async () => { await using c = r("c"), d = r("d"); for (let i = 0; i < 20; i++) await [{}]; })();
        \\{ const s = new AsyncDisposableStack(); s.use(r("e")); s.adopt({ x: "f" }, async (v) => { await [{}]; out += v.x; }); s.disposeAsync(); }
    );
    try vm.drainMicrotasks();
    const out = try vm.eval("[...out].sort().join('')");
    try std.testing.expectEqualStrings("abcdef", out.string.bytes);
}

test "a loop with using that fails while it waits leaves nothing old on the stack" {
    for ([_][]const u8{
        "(async () => { for (await using x of [r]) { await wait(); } })().catch(note);",
        "(async () => { for await (await using x of [r]) { await wait(); } })().catch(note);",
        "(async function* () { for (await using x of [r]) { await wait(); } })().next().catch(note);",
        "(async function* () { for await (await using x of [r]) { await wait(); } })().next().catch(note);",
        "(async () => { for (using x of [r]) { await wait(); } })().catch(note);",
        "(async () => { for (await using x of [r]) { try { await wait(); } finally { await [{}]; } } })().catch(note);",
    }) |loop| {
        errdefer std.debug.print("in {s}\n", .{loop});
        var vm = try js.vm.Vm.init(gpa, .{ .heap = .{ .stress = true } });
        defer vm.deinit();
        _ = try vm.eval(
            \\var out = "", reject;
            \\const note = (e) => { out += e; }, wait = () => new Promise((_, no) => { reject = no; });
            \\const r = { [Symbol.dispose]() { [{}]; out += "disposed,"; }, async [Symbol.asyncDispose]() { for (let i = 0; i < 5; i++) await [{}]; out += "disposed,"; } };
        );
        _ = try vm.eval(loop);
        try vm.drainMicrotasks();
        // Others use the stack in the meantime, and what they put there is freed.
        _ = try vm.eval("[[[[[[[[[[[[{}]]]]]]]]]]]];");
        _ = try vm.eval("for (let i = 0; i < 50; i++) { [{}]; }");
        _ = try vm.eval("reject('t');");
        try vm.drainMicrotasks();
        const out = try vm.eval("out");
        try std.testing.expectEqualStrings("disposed,t", out.string.bytes);
    }
}
