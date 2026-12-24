//! Script that runs in the middle of a built-in or leaves a statement early must
//! never make the engine read an element that is gone or a value of another type.

const std = @import("std");
const vm_mod = @import("../vm.zig");

const Vm = vm_mod.Vm;

fn expectEval(source: []const u8, expected: []const u8) !void {
    var vm = try Vm.init(std.testing.allocator, .{});
    defer vm.deinit();
    const result = vm.eval(source) catch |err| {
        const text = if (vm.thrown) |thrown| (try vm.valueToString(thrown)).bytes else "";
        std.debug.print("{t} {s} in: {s}\n", .{ err, text, source });
        return err;
    };
    const text = try vm.valueToString(result);
    std.testing.expectEqualStrings(expected, text.bytes) catch |err| {
        std.debug.print("in: {s}\n", .{source});
        return err;
    };
}

test "callbacks that shorten the array" {
    const cases = [_][2][]const u8{
        .{ "a.map(function (x) { a.length = 1; n++; return x; }).length + ':' + n", "4:1" },
        .{ "a.filter(function (x) { a.length = 1; n++; return true; }) + ':' + n", "1:1" },
        .{ "a.forEach(function (x) { a.pop(); n += x; }); n", "3" },
        .{ "a.some(function (x) { a.length = 1; n++; return false; }) + ':' + n", "false:1" },
        .{ "a.every(function (x) { a.length = 1; n++; return true; }) + ':' + n", "true:1" },
        .{ "a.reduce(function (p, x) { a.length = 0; n++; return p + x; }) + ':' + n", "3:1" },
        .{ "a.reduceRight(function (p, x) { a.length = 1; n++; return p + x; }) + ':' + n", "8:2" },
        .{ "a.flatMap(function (x) { a.length = 1; n++; return [x, x]; }) + ':' + n", "1,1:1" },
        .{ "a.find(function (x) { a.length = 1; n++; return x === undefined; }) + ':' + n", "undefined:2" },
        .{ "a.findIndex(function (x) { a.length = 1; n++; return x === undefined; }) + ':' + n", "1:2" },
        .{ "a.findLast(function (x) { a.length = 1; n++; return x === undefined; }) + ':' + n", "undefined:2" },
        .{ "a.findLastIndex(function (x) { a.length = 1; n++; return x === undefined; }) + ':' + n", "2:2" },
        .{ "a.sort(function (x, y) { a.length = 0; return y - x; }).join()", "4,3,2,1" },
        .{ "a.toSorted(function (x, y) { a.length = 0; return y - x; }) + ':' + a.length", "4,3,2,1:0" },
        .{ "Array.from(a, function (x) { a.length = 0; return x * 2; }).join()", "2" },
    };
    for (cases) |case| {
        const source = try std.mem.concat(std.testing.allocator, u8, &.{ "let n = 0; const a = [1, 2, 3, 4]; ", case[0] });
        defer std.testing.allocator.free(source);
        try expectEval(source, case[1]);
    }
}

test "buffers that shrink while they are copied" {
    try expectEval("const b = new ArrayBuffer(8); [b.slice(5, 2).byteLength, b.slice(2, -7).byteLength, b.slice(9).byteLength].join()", "0,0,0");
    try expectEval("const b = new Uint8Array([1, 2, 3, 4]).buffer; [b.slice(1, 3), b.slice(-1)].map((x) => new Uint8Array(x).join()).join('|')", "2,3|4");
    try expectEval("const b = new ArrayBuffer(16, { maxByteLength: 16 }); const a = new Uint8Array(b); a.constructor = { [Symbol.species]: function (n) { b.resize(2); return new Uint8Array(n); } }; a.slice(8, 12).join() + ':' + a.length", "0,0,0,0:2");
}

test "callbacks see replaced elements and never visit appended ones" {
    try expectEval("const a = [1, 2, 3]; a.map((x, i) => { a[i + 1] = 9; a.push(7); return x; }).join()", "1,9,9");
    try expectEval("const a = [1, 2, 3]; let s = 0; a.forEach((x) => { a.length = 0; a.push(5, 6, 7); s += x; }); s", "14");
    try expectEval("const a = [1, 2]; let n = 0; a.forEach(() => { a.push(0); n++; }); a.every(() => a.push(0)) + ',' + n + ',' + a.length", "true,2,8");
    try expectEval("const a = [1, 2, 3]; a.find((x, i) => { a[2] = 8; return x === 8; })", "8");
    try expectEval("const a = [1, 2, 3]; a.reduceRight((p, x, i) => { a[0] = 10; return p + x; })", "15");
    try expectEval("const a = [3, 1, 2]; a.sort((x, y) => { for (let i = 0; i < 40; i++) a.push(i); return x - y; }); a.slice(0, 3).join()", "1,2,3");
    try expectEval("const a = [2, 1]; let e = 0; try { a.sort((x, y) => { a.length = 0; Object.freeze(a); return x - y; }); } catch (_) { e = 1; } e + ':' + a.length", "1:0");
}

test "Map, Set and URLSearchParams callbacks" {
    try expectEval("const m = new Map([[1, 1], [2, 2]]); let n = 0; m.forEach(() => { m.clear(); n++; }); n", "1");
    try expectEval("const s = new Set([1, 2, 3]); let n = 0; s.forEach(() => { s.clear(); n++; }); n", "1");
    try expectEval("const p = new URLSearchParams('a=1&b=2&c=3'); let k = ''; p.forEach((v, key) => { k += key; p.delete('c'); p.delete('b'); }); k", "a");
}

test "getters that remove later properties" {
    const define = "const getter = (o, k, get) => Object.defineProperty(o, k, { get: get, enumerable: true, configurable: true }); ";
    const object = define ++ "const o = getter({}, 'a', () => { delete o.b; delete o.c; return 1; }); o.b = 2; o.c = 3; ";
    const cases = [_][2][]const u8{
        .{ "Object.keys({ ...o }).join()", "a" },
        .{ "const { z, ...rest } = o; Object.keys(rest).join()", "a" },
        .{ "Object.values(o).join()", "1" },
        .{ "Object.entries(o).join()", "a,1" },
        .{ "Object.keys(Object.assign({}, o)).join()", "a" },
        .{ "Object.keys(structuredClone(o)).join()", "a" },
    };
    for (cases) |case| {
        const source = try std.mem.concat(std.testing.allocator, u8, &.{ object, case[0] });
        defer std.testing.allocator.free(source);
        try expectEval(source, case[1]);
    }
    try expectEval(
        define ++ "const d = getter({}, 'a', () => { delete d.b; return { value: 1 }; }); d.b = { value: 2 }; const t = {}; Object.defineProperties(t, d); t.a + ':' + t.b",
        "1:undefined",
    );
    try expectEval(define ++ "const a = [getter({}, 'x', () => { a.length = 1; return 1; }), 2, 3]; structuredClone(a).length", "3");
    try expectEval(define ++ "const o = getter({}, 'x', () => { s.clear(); return 1; }); const s = new Set([o, 2, 3]); structuredClone(s).size", "3");
}

test "conversions that change the array being read" {
    const key = "const k = [{ toString() { a.length = 0; return 'k'; } }]; ";
    try expectEval(key ++ "const a = [[k, 1], ['z', 2]]; Object.keys(Object.fromEntries(a)).join()", "k");
    try expectEval(key ++ "const a = [[k, 'v'], ['z', 'y']]; new URLSearchParams(a).toString()", "k=v");
    try expectEval(key ++ "const a = [k, 'v']; new URLSearchParams([a]).toString()", "k=v");
}

test "JSON callbacks that shorten the array" {
    try expectEval("const a = [{ toJSON() { a.length = 1; return 0; } }, 2, 3]; JSON.stringify(a)", "[0,null,null]");
    try expectEval("JSON.stringify(JSON.parse('[1,2,3]', function (k, v) { if (k === '0') this.length = 1; return v; }))", "[1]");
    try expectEval("JSON.parse('[1,2,3]', function (k, v) { if (k === '2') this.length = 0; return v; }).length", "3");
}

test "apply does not lend the array to the callee" {
    try expectEval("const a = [0, 3, 7, 8]; a.splice.apply(a, a); a.join()", "7,8,8");
    try expectEval("const a = [1, 2]; a.push.apply(a, a); a.join()", "1,2,1,2");
}

test "leaving a try statement inside a loop" {
    // Test262 language/statements/try/S12.14_A12_T2..T4 in short.
    try expectEval("let c = 0, f = 0; for (const x in { a: 1, b: 2, c: 3 }) { try { c++; continue; } catch (e) {} finally { f++; } } c + ':' + f", "3:3");
    try expectEval("let f = 0; for (const x of [1, 2, 3]) { try { if (x === 2) break; } finally { f++; } } f", "2");
    try expectEval("let f = 0; for (const x of [1, 2, 3]) { try { throw 1; } catch (e) { continue; } finally { f++; } } f", "3");
    try expectEval("let n = 0; for (const x of [1, 2, 3]) { try { throw x; } finally { n++; continue; } } n", "3");
    try expectEval("let n = 0; for (const x of [1, 2, 3]) { try { throw x; } finally { n++; break; } } n", "1");
    try expectEval("function g() { let n = 0; for (const x of [1, 2, 3]) { try { return 'no'; } finally { n++; continue; } } return n; } g()", "3");
    try expectEval("function g() { for (const x of [1]) { try { return 'yes'; } finally { for (const y of [1, 2]) { if (y) continue; } } } } g()", "yes");
}

test "a handler left by break or continue is closed" {
    // A leftover handler caught the later exception with a stale stack height.
    const later = "let r = ''; for (const x of [1, 2]) { try { LEAVE } catch (e) { r += 'inner'; } } try { null.x; } catch (e) { r += 'outer'; } r";
    for ([_][]const u8{ "break;", "continue;", "for (const y of [1]) { break; } continue;", "switch (x) { case 1: continue; default: break; }" }) |leave| {
        const source = try std.mem.replaceOwned(u8, std.testing.allocator, later, "LEAVE", leave);
        defer std.testing.allocator.free(source);
        try expectEval(source, "outer");
    }
    try expectEval("function g() { for (const x of [1, 2]) { try { break; } catch (e) { return 'caught'; } } null.x; } let r; try { g(); } catch (e) { r = 'thrown'; } r", "thrown");
}

test "finally blocks run innermost first and see their own scope" {
    try expectEval("let r = ''; for (const x of [1]) { try { try { break; } finally { r += 'a'; } } finally { r += 'b'; } } r", "ab");
    try expectEval("let r = ''; const v = 'out'; for (const x of [1]) { try { const v = 'in'; break; } finally { r += v; } } r", "out");
    try expectEval("let r = ''; while (true) { try { while (true) { break; } r += 'x'; break; } finally { r += 'f'; } } r", "xf");
    try expectEval("let r = 0; for (let i = 0; i < 3; i++) { try { for (const y of [1, 2]) { try { continue; } finally { r++; } } } finally { r += 10; } } r", "36");
}

test "continue inside switch drops the switch value" {
    try expectEval("let r = ''; for (const x of [1, 2, 3]) { switch (x) { case 2: continue; } r += x; } r", "13");
    try expectEval("let r = ''; for (const x of [1, 2]) { switch (x) { default: switch (x) { case 1: continue; } } r += x; } r", "2");
}

test "optional calls with spread leave the stack balanced" {
    try expectEval("const o = {}; let r = ''; for (const x of [1, 2, 3]) { o.m?.()(...[1]); r += x; } r", "123");
    try expectEval("const o = null; let r = ''; for (const x of [1, 2, 3]) { o?.m()(...[1]); o?.m?.(...[1]); r += x; } r", "123");
    try expectEval("const o = { m() { return (...a) => a.length; } }; o.m?.()(...[1, 2])", "2");
    try expectEval("const o = { a: { f(...x) { return this.n + x.length; }, n: 1 } }; o?.a.f?.(...[1, 2]) + ':' + o?.b?.c.d", "3:undefined");
}

test "script cannot reach internal variables" {
    try expectEval("let r; ({ [(__rk_0 = 5, __rest_keys = 5, 'a')]: r, ...rest } = { a: 1, b: 2 }); rest.b", "2");
    try expectEval("const { [(__rk_0 = 5, 'a')]: x, ...y } = { a: 1, b: 2 }; y.b", "2");
    try expectEval("function f(__args, b) { return __args + b; } f(1, 2)", "3");
    try expectEval("function f() { const __this = 1; return (() => this.v)(); } f.call({ v: 7 })", "7");
}

test "an overwritten matchAll iterator is rejected" {
    try expectEval("const it = 'aa'.matchAll(/a/g); it.__str = 5; let r; try { it.next(); } catch (e) { r = e.name; } r", "TypeError");
    try expectEval("const it = 'aa'.matchAll(/a/g); it.__re = 5; let r; try { it.next(); } catch (e) { r = e.name; } r", "TypeError");
}

test "indexes beyond the integer range" {
    try expectEval("'abc'.charAt(1e300) + '|' + 'a,b'.split(',', 1e300).length + '|' + [1].at(-1e300)", "|0|undefined");
    try expectEval("const a = [1, 2]; try { a.length = 1e300; } catch (e) {} const r = /a/g; r.lastIndex = 1e300; a.length + ':' + r.test('a')", "2:false");
    try expectEval("const t = new Uint8Array(2); t.at(Infinity) + ':' + t.slice(-1e300).length + ':' + t.slice(1e300).length", "undefined:2:0");
    try expectEval("let r; try { [1].with(1e300, 0); } catch (e) { r = e.name; } r", "RangeError");
    for ([_][]const u8{ "'a'.padEnd(1e300)", "'a'.repeat(1e300)" }) |source| {
        var vm = try Vm.init(std.testing.allocator, .{});
        defer vm.deinit();
        try std.testing.expectError(error.StringLimitExceeded, vm.eval(source));
    }
}
