//! Recent additions to the library: `Array.fromAsync`, groups and defaults of maps, chunks of
//! iterators, bytes as text and exact sums.

const std = @import("std");
const js = @import("../root.zig");
const expectAll = @import("date.zig").expectAll;
const expectLog = @import("promise_protocol.zig").expectLog;

test "Array.fromAsync" {
    try expectLog(
        \\async function* g() { yield 1; yield Promise.resolve(2); }
        \\Array.fromAsync(g(), async (x, i) => x * 10 + i).then((a) => log(a.join("|")));
        \\Array.fromAsync([Promise.resolve("a"), "b"]).then((a) => log(a.join("|")));
        \\Array.fromAsync({ length: 2, 0: Promise.resolve("x"), 1: "y" }).then((a) => log(a.join("|")));
        \\Array.fromAsync(null).catch((e) => log(e.name));
        \\Array.fromAsync([], 1).catch((e) => log(e.name));
        \\Array.fromAsync({ length: 2 ** 32 }).catch((e) => log(e.name));
    , "TypeError,TypeError,RangeError,x|y,a|b,10|21");
}

test "Array.fromAsync closes the iterator after an error of the function" {
    try expectLog(
        \\const source = (n) => ({ [Symbol.asyncIterator]() { return { async next() { return { value: 1, done: false }; }, async return() { log("closed " + n); throw "hidden"; } }; } });
        \\(async () => {
        \\  await Array.fromAsync(source("sync"), () => { throw "sync"; }).catch(log);
        \\  await Array.fromAsync(source("async"), async () => { throw "async"; }).catch(log);
        \\  await Array.fromAsync({ [Symbol.asyncIterator]() { return { next() { throw "next"; }, return() { log("not closed"); } }; } }).catch(log);
        \\})();
    , "closed sync,sync,closed async,async,next");
}

test "Map and WeakMap: groups and defaults" {
    try expectAll(.{}, &.{
        .{ "[...Map.groupBy([1, 2, 3, -0], (x, i) => i === 3 ? -0 : x % 2)].map(([k, v]) => Object.is(k, -0) + ':' + k + ':' + v)", "false:1:1,3,false:0:2,0" },
        .{ "Map.groupBy([1])", "TypeError" },
        .{ "Map.groupBy(null, () => {})", "TypeError" },
        .{ "(() => { const m = new Map([[1, 'a']]); return [m.getOrInsert(1, 'b'), m.getOrInsert(2, 'c'), m.get(2)] })()", "a,c,c" },
        .{ "(() => { const m = new Map(); const v = m.getOrInsertComputed(-0, (k) => { m.set(0, 'lost'); return Object.is(k, 0) }); return [v, m.get(0), m.size] })()", "true,true,1" },
        .{ "new Map().getOrInsertComputed(1)", "TypeError" },
        .{ "(() => { const k = {}, m = new WeakMap(); return [m.getOrInsert(k, 1), m.getOrInsertComputed(k, () => 2)] })()", "1,1" },
        .{ "new WeakMap().getOrInsert(1, 1)", "TypeError" },
        .{ "Map.prototype.getOrInsert.call(new WeakMap(), {}, 1)", "TypeError" },
    });
}

test "Iterator: chunks and windows" {
    try expectAll(.{}, &.{
        .{ "JSON.stringify([...[1, 2, 3, 4, 5].values().chunks(2)])", "[[1,2],[3,4],[5]]" },
        .{ "JSON.stringify([...[].values().chunks(2)])", "[]" },
        .{ "JSON.stringify([...[1, 2, 3].values().windows(2)])", "[[1,2],[2,3]]" },
        .{ "JSON.stringify([...[1].values().windows(2)])", "[]" },
        .{ "JSON.stringify([...[1].values().windows(2, 'allow-partial')])", "[[1]]" },
        .{ "[].values().chunks(0)", "RangeError" },
        .{ "[].values().chunks('1')", "TypeError" },
        .{ "[].values().windows(1, 'x')", "TypeError" },
    });
    // An iterator that is used up is neither stepped again nor closed.
    try expectLog(
        \\let left = 1;
        \\const it = { __proto__: Iterator.prototype, next() { log("next"); return { done: left-- === 0, value: 0 }; }, return() { log("return"); return {}; } };
        \\const c = it.chunks(2); c.next(); c.return();
        \\left = 5; const w = it.windows(1); w.next(); w.return();
    , "next,next,next,return");
}

test "Uint8Array as base64 and hexadecimal text" {
    try expectAll(.{}, &.{
        .{ "Uint8Array.fromBase64('SGk/ IQ==')", "72,105,63,33" },
        .{ "Uint8Array.fromBase64('x-_y', { alphabet: 'base64url' })", "199,239,242" },
        .{ "Uint8Array.fromBase64('x+/y', { alphabet: 'base64url' })", "SyntaxError" },
        .{ "Uint8Array.fromBase64('SGl', { lastChunkHandling: 'strict' })", "SyntaxError" },
        .{ "Uint8Array.fromBase64('SGk=SGk=')", "SyntaxError" },
        .{ "Uint8Array.fromBase64('AAAASG', { lastChunkHandling: 'stop-before-partial' })", "0,0,0" },
        .{ "Uint8Array.fromBase64('', { alphabet: 'x' })", "TypeError" },
        .{ "Uint8Array.fromBase64(1)", "TypeError" },
        .{ "new Uint8Array([255, 239]).toBase64()", "/+8=" },
        .{ "new Uint8Array([255, 239]).toBase64({ alphabet: 'base64url', omitPadding: true })", "_-8" },
        .{ "Uint8Array.fromHex('00fFa1')", "0,255,161" },
        .{ "Uint8Array.fromHex('0')", "SyntaxError" },
        .{ "new Uint8Array([0, 255, 161]).toHex()", "00ffa1" },
        .{ "(() => { const u = new Uint8Array(4), r = u.setFromBase64('SGkhSGkh'); return [r.read, r.written, u] })()", "4,3,72,105,33,0" },
        // What came before an error stays.
        .{ "(() => { const u = new Uint8Array(3); try { u.setFromHex('01020x') } catch {} return u })()", "1,2,0" },
        .{ "Uint8Array.prototype.toHex.call(new Int8Array(1))", "TypeError" },
        .{ "typeof Int8Array.fromHex", "undefined" },
    });
}

test "Math.sumPrecise and f16round" {
    try expectAll(.{}, &.{
        .{ "Math.sumPrecise([1e20, 0.1, -1e20])", "0.1" },
        .{ "Math.sumPrecise([1e308, 1e308, -1e308])", "1e+308" },
        .{ "Object.is(Math.sumPrecise([]), -0)", "true" },
        .{ "Object.is(Math.sumPrecise([-0, 0]), 0)", "true" },
        .{ "Math.sumPrecise([Infinity, -Infinity])", "NaN" },
        .{ "Math.sumPrecise([1, -Infinity])", "-Infinity" },
        .{ "Math.sumPrecise(['1'])", "TypeError" },
        .{ "Math.sumPrecise(1)", "TypeError" },
        .{ "Math.f16round(1.0005) + Math.f16round(65520)", "Infinity" },
        .{ "Math.f16round(0.1)", "0.0999755859375" },
    });
}

test "a function that waits keeps what it needs through collections" {
    var vm = try js.vm.Vm.init(std.testing.allocator, .{ .max_instructions = 5_000_000, .heap = .{ .stress = true } });
    defer vm.deinit();
    _ = try vm.eval(
        \\var got;
        \\async function* g() { for (let i = 0; i < 5; i++) { await [{}]; yield { i }; } }
        \\Array.fromAsync(g(), async (x) => { await [{}]; return { n: x.i }; }).then((a) => { got = a.map((x) => x.n).join(); });
    );
    try vm.drainMicrotasks();
    try std.testing.expectEqualStrings("0,1,2,3,4", (try vm.eval("got")).string.bytes);
}
