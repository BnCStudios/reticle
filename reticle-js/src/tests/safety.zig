//! Scripts written to crash the engine or to get around its limits.

const std = @import("std");
const elements_per_instruction = @import("../vm/budget.zig").elements_per_instruction;
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Vm = vm_mod.Vm;
const gpa = std.testing.allocator;

fn expectEval(source: []const u8, expected: []const u8) !void {
    return expectEvalWithin(500_000, source, expected);
}

fn expectEvalWithin(max_instructions: usize, source: []const u8, expected: []const u8) !void {
    var vm = try Vm.init(gpa, .{ .max_instructions = max_instructions });
    defer vm.deinit();
    const result = vm.eval(source) catch |err| {
        std.debug.print("{s}\n  failed with {t}\n", .{ source, err });
        return err;
    };
    const actual = (try vm.valueToString(result)).bytes;
    errdefer std.debug.print("{s}\n", .{source});
    try std.testing.expectEqualStrings(expected, actual);
}

fn expectLimit(limits: vm_mod.Limits, expected: anyerror, source: []const u8) !void {
    var vm = try Vm.init(gpa, limits);
    defer vm.deinit();
    errdefer std.debug.print("{s}\n", .{source});
    try std.testing.expectError(expected, vm.eval(source));
    // The engine works on afterwards.
    vm.resetInstructionCount();
    try std.testing.expectEqual(3, (try vm.eval("1 + 2")).number);
}

/// Defines `t(f)`, which names what `f` throws.
const helper = "function t(f) { try { f(); return 'none'; } catch (e) { return e.name; } } ";

test "overwritten built-in properties are not trusted" {
    for ([_][]const u8{ "2393736.541207228", "{}", "'x'", "null", "function () {}" }) |fake| {
        const source = try std.mem.concat(gpa, u8, &.{ "var b = new ArrayBuffer(8); ArrayBuffer.prototype.constructor = ", fake, "; b.constructor = undefined; b.slice(2).byteLength" });
        defer gpa.free(source);
        try expectEval(source, "6");
    }
    try expectEval("var b = new ArrayBuffer(8); Object.defineProperty(ArrayBuffer.prototype, 'constructor', { get() { return undefined; } }); b.slice(2).byteLength", "6");
    try expectEval("var b = new ArrayBuffer(8); delete ArrayBuffer.prototype.constructor; b.constructor = undefined; b.slice(2).byteLength", "6");
    try expectEval("var a = new Uint8Array(4); Uint8Array.prototype.constructor = 5; a.constructor = undefined; a.slice(1).length", "3");
    try expectEval("Array.prototype.constructor = 5; var r; try { [1].map((x) => x); } catch (e) { r = e.name; } r", "TypeError");
    try expectEval("Error = TypeError = Array = Object = 1; var r; try { null.x; } catch (e) { r = e.name; } r + [1].concat(2).length", "TypeError2");
}

test "making objects counts towards the call depth" {
    const sources = [_][]const u8{
        "function F() { new F(); } new F();",
        "function F() { try { new F(); } catch (e) {} } new F();",
        "class A { constructor() { new A(); } } new A();",
        "class A {} class B extends A { constructor() { super(); new B(); } } new B();",
        "class A { constructor() { new B(); } } class B extends A {} new B();",
        "class A { x = new A(); } new A();",
        "class A { static x = f(); } function f() { return new (class { static y = f(); })(); } f();",
        "var C = class {}; for (var i = 0; i < 20000; i++) C = class extends C {}; new C();",
        "function F() { new G(); } var G = F.bind(null, 1); new G();",
        "var B = function () {}; for (var i = 0; i < 20000; i++) B = Object.defineProperty(B.bind(null), 'name', { value: '' }); new B();",
        "function F() { Reflect.construct(F, []); } new F();",
        "var P = new Proxy(function () { new P(); }, {}); new P();",
        "var P = new Proxy(function () {}, { construct() { return new P(); } }); new P();",
        "function F() { this.o = { get x() { return new F(); } }; this.o.x; } new F();",
        "function F() { String({ toString() { new F(); return ''; } }); } new F();",
        "class A extends Array { static get [Symbol.species]() { return S; } } function S() { new A(1).map((x) => x); } new S();",
        "function F() { [1].map(() => new F()); } new F();",
        "function* g() { for (var x of { [Symbol.iterator]: () => new F() }); } function F() { [...g()]; } new F();",
    };
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    for (sources) |source| {
        try expectEvalWithin(20_000_000, try std.mem.concat(arena.allocator(), u8, &.{ helper, "t(() => { ", source, " })" }), if (std.mem.indexOf(u8, source, "try") == null) "RangeError" else "none");
    }
    try expectEval(helper ++ "var P = function () {}; for (var i = 0; i < 3000; i++) P = new Proxy(P, {}); t(() => new P())", "TypeError");
    try expectEval("var C = class { constructor() { this.n = 1; } }; for (var i = 0; i < 25; i++) C = class extends C {}; new C().n", "1");
    try expectEval("function F(n) { if (n) this.next = new F(n - 1); } var f = new F(50), n = 0; while (f) { n++; f = f.next; } n", "51");
}

/// Use a proxy twice and compare the names of what that throws.
fn expectOperation(name: []const u8, use: []const u8, trap: []const u8, expected: []const u8, comptime setup: []const u8) !void {
    var source: []const u8 = try gpa.dupe(u8, helper ++ "function f() {} function trap() { return ['prototype']; }\n" ++ setup ++ "\nt(() => { USE; }) + t(() => { USE; })");
    defer gpa.free(source);
    for ([_][2][]const u8{ .{ "NAME", name }, .{ "USE", use }, .{ "TRAP", trap } }) |pair| {
        const next = try std.mem.replaceOwned(u8, gpa, source, pair[0], pair[1]);
        gpa.free(source);
        source = next;
    }
    try expectEval(source, expected);
}

test "a proxy that is revoked while it is used" {
    const Operation = struct { trap: []const u8, use: []const u8, takes_key: bool = false, untrapped: []const u8 = "noneTypeError" };
    const operations = [_]Operation{
        .{ .trap = "get", .use = "p[k]", .takes_key = true },
        .{ .trap = "set", .use = "p[k] = 1", .takes_key = true, .untrapped = "TypeErrorTypeError" },
        .{ .trap = "has", .use = "k in p", .takes_key = true },
        .{ .trap = "deleteProperty", .use = "delete p[k]", .takes_key = true },
        .{ .trap = "ownKeys", .use = "Reflect.ownKeys(p)" },
        .{ .trap = "setPrototypeOf", .use = "Object.setPrototypeOf(p, null)" },
        .{ .trap = "apply", .use = "p()" },
        .{ .trap = "construct", .use = "new p()" },
    };
    for (operations) |op| {
        // Without a trap the target is used. A write then defines the property on
        // the proxy.
        for ([_][]const u8{ "trap", "undefined" }) |trap| {
            try expectOperation(op.trap, op.use, trap, if (trap.len == 4) "noneTypeError" else op.untrapped,
                \\var r = Proxy.revocable(f, { get NAME() { r.revoke(); return TRAP; } }), p = r.proxy, k = 'k';
            );
            // The key is converted before the operation looks at the handler.
            if (op.takes_key) try expectOperation(op.trap, op.use, trap, "TypeErrorTypeError",
                \\var r = Proxy.revocable(f, { NAME: TRAP }), p = r.proxy, k = { toString() { r.revoke(); return 'k'; } };
            );
        }
    }
    // A list of keys can have accessors, which run script as well.
    try expectEval("var keys = ['a']; Object.defineProperty(keys, 0, { get() { r.revoke(); return 'b'; }, enumerable: true }); var r = Proxy.revocable({ b: 1 }, { ownKeys: () => keys }); Object.getOwnPropertyNames(r.proxy).join()", "b");
}

test "nested for heads are parsed once" {
    var source: std.ArrayListUnmanaged(u8) = .empty;
    defer source.deinit(gpa);
    const depth = 18;
    for (0..depth) |_| try source.appendSlice(gpa, "for (let [a = () => { ");
    for (0..depth) |_| try source.appendSlice(gpa, "; }] = []; 0; );");
    var limited: std.heap.DebugAllocator(.{ .enable_memory_limit = true }) = .init;
    defer _ = limited.deinit();
    limited.requested_memory_limit = 32 * 1024 * 1024;
    var vm = try Vm.init(limited.allocator(), .{});
    defer vm.deinit();
    _ = try vm.eval(source.items);
    try expectEval("var r = ''; for (let [a = 'x' in {}, b] = [], i = 0; i < 2; i++) r += a + i; for (var j = 5, k; j < 6; j++) r += k; for (const { length } of ['ab']) r += length; r", "01undefined2");
}

test "native loops use up the instruction budget" {
    const sources = [_]struct { usize, []const u8 }{
        .{ 10_000, "var a = new Array(50).fill(1), f = isFinite.bind(null, 1); for (var i = 0; i < 3; i++) f = a.every.bind(a, f); f();" },
        .{ 10_000, "var a = new Uint8Array(50), f = isFinite.bind(null, 1); for (var i = 0; i < 3; i++) f = a.every.bind(a, f); f();" },
        .{ 2_000, "var a = []; for (var i = 0; i < 16; i++) a = [a, a]; a.flat(Infinity);" },
        .{ 30_000, "var a = new Array(49999).fill(0); for (var i = 0; i < 1000; i++) a.indexOf(1);" },
        .{ 20_000, "var a = new Array(49999).fill(0); for (var i = 0; i < 100; i++) a.fill(1);" },
        .{ 20_000, "var a = new Array(49999).fill(0); for (var i = 0; i < 100; i++) a.reverse();" },
        .{ 20_000, "var a = [], o = Object.prototype; for (var i = 0; i < 200; i++) o = Object.create(o); Object.setPrototypeOf(Array.prototype, o); a = new Array(4999); for (var i = 0; i < 20; i++) a.indexOf(1);" },
        .{ 50_000, "Array.prototype.fill.call({ length: 10000 }, 0);" },
        .{ 70_000, "Array.prototype.fill.call(new Proxy({ length: 10000 }, {}), 0);" },
        .{ 100_000, "var o = { length: 2000 }; for (var i = 0; i < 2000; i++) o['k' + i] = 1; for (var i = 0; i < 3; i++) Array.prototype.indexOf.call(o, 1);" },
        .{ 20_000, "var a = [1]; for (var i = 0; i < 300; i++) { a.length = 49999; a.length = 1; }" },
    };
    for (sources) |source| try expectLimit(.{ .max_instructions = source[0] }, error.InstructionLimitExceeded, source[1]);
    // Ordinary work on large arrays stays within a small budget.
    try expectEvalWithin(1_000_000, "var a = []; for (var i = 0; i < 15000; i++) a.push((i * 7919) % 20011); a.sort().length", "15000");
    try expectEval("var a = []; for (var i = 0; i < 5000; i++) a.push(i); var n = 0; for (var i = 0; i < 1000; i++) n += a.indexOf(4000 + i); while (a.length) a.shift(); n", "4499500");
    try expectEval("var a = new Uint8Array(1000000).fill(3); a.indexOf(4) + a.slice(5).reverse().length", "999994");
    // The length that an object claims is not work done.
    try expectEval("var r; try { Array.prototype.slice.call({ length: 4294967296 }); } catch (e) { r = e; } r instanceof RangeError", "true");
}

test "native work is charged in proportion to its size" {
    const object = "var o = {}; for (var i = 0; i < 9000; i++) o['k' + i] = i; ";
    const text = "var a = 'x'.repeat(1000000), b = 'x'.repeat(1000000); ";
    const long_keys = "var p = 'x'.repeat(8000), k = p + 'last', a = []; for (var i = 0; i < 300; i++) a.push(p + (1000 + i)); ";
    // What each needs at least, without the setup.
    const sources = [_]struct { usize, []const u8, []const u8 }{
        // Arrays in arrays are converted without a call or an instruction each.
        .{ 60_000, "var a = [1, 1]; for (var i = 0; i < 17; i++) a = [a, a];", "String(a).length" },
        .{ 60_000, "var a = [[]]; for (var i = 0; i < 17; i++) a = [a, a];", "a.join('').length" },
        .{ 30_000, "var a = [1, 1]; for (var i = 0; i < 12; i++) a = [a, a]; for (var i = 0; i < 200; i++) a = [a];", "for (var i = 0; i < 12; i++) String(a)" },
        .{ 1_000, "var a = new Float64Array(5000).fill(0.5);", "a.join('')" },
        // Collections look for their entries.
        .{ 7_000, "var a = []; for (var i = 0; i < 9000; i++) a.push(i);", "new Set(a)" },
        .{ 7_000, "var a = []; for (var i = 0; i < 9000; i++) a.push([i, i]);", "new Map(a)" },
        .{ 3_000, "var a = []; for (var i = 0; i < 9000; i++) a.push(i); a = new Set(a);", "structuredClone(a)" },
        // They pass what gaps there are.
        .{ 11_000, "var s = new Set(); for (var i = 0; i < 9000; i++) s.add(i); for (i = 1; i < 4000; i++) s.delete(i);", "for (var i = 0; i < 200; i++) for (var x of s) if (x) break;" },
        .{ 5_000, "for (var i = 0; i < 9000; i++) Symbol.for('k' + i);", "for (var i = 0; i < 200; i++) Symbol.for('k8999')" },
        .{ 6_000, text ++ "var m = new Map(); for (var i = 0; i < 9; i++) m.set(i, 1);", "for (var i = 0; i < 100; i++) m.get(b)" },
        .{ 7_000, long_keys, "for (var i = 0; i < 100; i++) a.includes(k)" },
        // Strings are compared and converted byte by byte.
        .{ 6_000, text, "for (var i = 0; i < 100; i++) a === b" },
        .{ 6_000, text, "for (var i = 0; i < 100; i++) a == b" },
        .{ 6_000, text, "for (var i = 0; i < 100; i++) switch (a) { case b: }" },
        .{ 40_000, text, "for (var i = 0; i < 100; i++) a < b" },
        .{ 18_000, "var a = '1'.repeat(1000000);", "for (var i = 0; i < 10; i++) +a" },
        .{ 18_000, "var a = '1'.repeat(1000000);", "for (var i = 0; i < 10; i++) a == 1" },
        .{ 18_000, "var a = '1'.repeat(1000000);", "for (var i = 0; i < 10; i++) parseInt(a)" },
        .{ 18_000, "var a = '1'.repeat(1000000);", "for (var i = 0; i < 10; i++) parseFloat(a)" },
        .{ 18_000, "var a = ' '.repeat(1000000);", "for (var i = 0; i < 10; i++) a.trim()" },
        .{ 6_000, text, "for (var i = 0; i < 100; i++) a.indexOf('y')" },
        .{ 18_000, text, "for (var i = 0; i < 10; i++) a.includes('xy')" },
        .{ 10_000, "var a = 'x'.repeat(400000);", "for (var i = 0; i < 15; i++) a.split('xy')" },
        .{ 10_000, "var a = 'x'.repeat(400000);", "for (var i = 0; i < 15; i++) a.replaceAll('xy', '')" },
        .{ 6_000, text, "for (var i = 0; i < 100; i++) a.startsWith(b)" },
        .{ 100_000, text ++ "b = 'x'.repeat(500) + 'y' + 'x'.repeat(500);", "a.indexOf(b)" },
        .{ 10_000, "var a = 'a'.repeat(12), r = /(a+)+b/;", "for (var i = 0; i < 30; i++) r.test(a)" },
        .{ 1_000, "var p = '[' + 'a'.repeat(200000);", "for (var i = 0; i < 10; i++) try { new RegExp(p) } catch (e) {}" },
        .{ 1_000, "var p = 'a'.repeat(16000);", "for (var i = 0; i < 10; i++) try { new URL(p) } catch (e) {}" },
        .{ 7_000, "var a = 'x'.repeat(1000000), e = new TextEncoder(), b = new Uint8Array(1000000);", "e.encodeInto(a, b)" },
        .{ 6_000, text ++ "a = [a];", "for (var i = 0; i < 100; i++) a.includes(b)" },
        .{ 6_000, text ++ "a = [a];", "for (var i = 0; i < 100; i++) a.indexOf(b)" },
        .{ 5_000, "var a = [1n << 4000n], b = 1n << 4000n;", "for (var i = 0; i < 200; i++) a.includes(b)" },
        .{ 6_000, "var a = 'x'.repeat(1000000) + 'y', b = 'y'.repeat(33);", "for (var i = 0; i < 100; i++) a.indexOf(b)" },
        .{ 6_000, text ++ "var o = {}; Object.defineProperty(o, 'p', { value: a });", "for (var i = 0; i < 100; i++) Object.defineProperty(o, 'p', { value: b })" },
        .{ 18_000, "var a = ' '.repeat(1000000);", "for (var i = 0; i < 10; i++) try { new TextDecoder(a) } catch (e) {}" },
        // Objects look through their keys.
        .{ 12_000, "var p = 'x'.repeat(100000), k = p + 'z', o = {}; for (var i = 0; i < 10; i++) o[p + i] = 1;", "for (var i = 0; i < 500; i++) o[k]" },
        .{ 5_000, object, "for (var i = 0; i < 200; i++) Object.freeze(o)" },
        .{ 1_000, object, "({ ...o })" },
        .{ 1_000, object, "var { k1, ...rest } = o" },
        .{ 1_000, object ++ "var t = { ...o };", "Object.assign(t, o)" },
        .{ 1_000, object, "Object.keys(o)" },
        .{ 1_000, object, "Object.values(o)" },
        .{ 1_000, "var a = []; for (var i = 0; i < 9000; i++) a.push(['k' + i, i]);", "Object.fromEntries(a)" },
        .{ 1_500, object ++ "var p = Object.create(o);", "for (var k in p);" },
        .{ 1_000, object ++ "var s = JSON.stringify(o);", "JSON.parse(s)" },
        .{ 5_000, "var o = {}, k = Symbol(); for (var i = 0; i < 9000; i++) o[Symbol()] = i;", "for (var i = 0; i < 200; i++) o[k]" },
        .{ 6_000, "var a = [1, 1]; for (var i = 0; i < 14; i++) a = [a, a];", "JSON.stringify(a).length" },
        .{ 10_000, "var o = {}, q = {}; for (var i = 0; i < 15000; i++) o = Object.create(o);", "for (var i = 0; i < 100; i++) q.isPrototypeOf(o)" },
    };
    // Scopes look through their names.
    var names: std.ArrayList(u8) = .empty;
    defer names.deinit(gpa);
    for (0..4000) |i| try names.print(gpa, "{s}v{d} = 1", .{ if (i > 0) ", " else "", i });
    const scopes = [_]struct { usize, []const u8, []const u8 }{
        .{ 400_000, "(() => { let ", "; (() => { for (var i = 0; i < 20000; i++) v3999; })(); })()" },
        // Each round of the loop has variables of its own.
        .{ 170_000, "for (let i = 0, ", "; i < 10000; i++) 1" },
    };
    const long_name: [8000]u8 = @splat('v');
    const few_names = comptime blk: {
        var list: []const u8 = "";
        for (0..10) |i| list = list ++ long_name ++ .{'a' + i} ++ ",";
        break :blk list ++ long_name;
    };
    try expectLimit(.{ .max_instructions = 80_000 }, error.InstructionLimitExceeded, "var i = 0, " ++ few_names ++ "; for (; i < 20000; i++) " ++ long_name);
    for (scopes) |scope| {
        const source = try std.mem.concat(gpa, u8, &.{ scope[1], names.items, scope[2] });
        defer gpa.free(source);
        errdefer std.debug.print("{s}...{s}\n", .{ scope[1], scope[2] });
        var vm = try Vm.init(gpa, .{ .max_instructions = scope[0] });
        defer vm.deinit();
        try std.testing.expectError(error.InstructionLimitExceeded, vm.eval(source));
    }
    for (sources) |source| {
        const least, const setup, const work = source;
        errdefer std.debug.print("{s}\n", .{work});
        var vm = try Vm.init(gpa, .{ .max_instructions = 10_000_000 });
        defer vm.deinit();
        _ = try vm.eval(setup);
        vm.resetInstructionCount();
        vm.limits.max_instructions = least;
        try std.testing.expectError(error.InstructionLimitExceeded, vm.eval(work));
    }
    // Searches of a few short things are part of the instruction.
    var vm = try Vm.init(gpa, .{ .max_instructions = 45_000 });
    defer vm.deinit();
    _ = try vm.eval("var o = { a: 1, b: 2 }, s = new Set([1, 2]), t = 'some text'; for (var i = 0; i < 1000; i++) { o.b; o.c; s.has(2); t === 'some thing'; t.indexOf('x'); }");
}

/// A change to an object, and what it leaves behind. `make` returns the object,
/// `view` what must stay the same or change as a whole.
const Change = struct {
    make: []const u8,
    change: []const u8,
    view: []const u8 = "o => o.length + ':' + [].map.call(o, x => x).join()",
};

const list_view = "o => { var r = [o.length]; for (var i = 0; i < o.length; i++) r.push(Object.hasOwn(o, i) ? o[i] : '-'); return r.join(); }";
/// The elements in any order, for what can stop between two exchanges.
const bag_view = "o => { var r = []; for (var i = 0; i < o.length; i++) r.push(Object.hasOwn(o, i) ? o[i] : '-'); return o.length + ':' + r.sort().join(); }";
/// Arrays look for missing elements in all of these.
const long_proto = "Array.prototype[900] = 0; for (var i = 0; i < 2000; i++) Array.prototype['q' + i] = i; ";
const with_holes = long_proto ++ "() => { var a = []; for (var i = 0; i < 24; i++) if (i % 3) a[(i * 7) % 24] = i; a.length = 24; return a; }";
const array_like = "() => { var o = {}; for (var i = 0; i < 400; i++) o['q' + i] = i; for (i = 0; i < 24; i++) if (i % 3) o[(i * 7) % 24] = i; o.length = 24; return o; }";
const inherits_length = "() => { var o = Object.create({ length: 24 }); for (var i = 0; i < 1500; i++) o['q' + i] = i; o[23] = 5; return o; }";
const params = "() => { var p = new URLSearchParams(); for (var i = 0; i < 20; i++) p.append('k'.repeat(5000) + (90 - i % 18), i); return p; }";
const params_view = "p => { var r = []; p.forEach((v, k) => r.push(k.slice(-2) + v)); return r.length + ':' + r.join(); }";
const keyed = "() => { var o = { p: 1 }; for (var i = 0; i < 400; i++) o['q' + i] = i; o.last = 2; return o; }";
const keyed_view = "o => Object.keys(o).length + ' ' + o.p + ' ' + o.last + ' ' + Object.isFrozen(o) + Object.isSealed(o) + Object.isExtensible(o)";

const changes = [_]Change{
    .{ .make = params, .change = "p => p.sort()", .view = params_view },
    .{ .make = params, .change = "p => p.set('k'.repeat(5000) + 90, 'new')", .view = params_view },
    .{ .make = params, .change = "p => p.set('new'.repeat(5000), 'new')", .view = params_view },
    .{ .make = params, .change = "p => p.delete('k'.repeat(5000) + 90)", .view = params_view },
    .{ .make = "() => new URL('http://a/b?k=1&l=2')", .change = "u => { u.search = 'm=3&n=4' + '&o'.repeat(200); }", .view = "u => u.search + [...u.searchParams.keys()].length" },
    // Arrays that are moved in one go.
    .{ .make = "() => Array.from({ length: 700 }, (_, i) => (i * 9) % 700)", .change = "a => a.sort((x, y) => x - y)" },
    .{ .make = "() => Array.from({ length: 60 }, (_, i) => 'k'.repeat(500) + (900 - i))", .change = "a => a.sort()" },
    .{ .make = "() => Array.from({ length: 700 }, (_, i) => i)", .change = "a => a.reverse()" },
    .{ .make = "() => Array.from({ length: 700 }, (_, i) => i)", .change = "a => a.shift()" },
    .{ .make = "() => Array.from({ length: 700 }, (_, i) => i)", .change = "a => a.unshift(1, 2, 3)" },
    .{ .make = "() => Array.from({ length: 700 }, (_, i) => i)", .change = "a => a.splice(10, 300, 1, 2, 3)" },
    .{ .make = "() => Array.from({ length: 700 }, (_, i) => i)", .change = "a => a.copyWithin(0, 100)" },
    .{ .make = "() => Array.from({ length: 700 }, (_, i) => i)", .change = "a => { a.length = 10; }" },
    .{ .make = "() => Float64Array.from({ length: 700 }, (_, i) => (i * 9) % 700)", .change = "a => a.sort()" },
    .{ .make = "() => Float64Array.from({ length: 700 }, (_, i) => (i * 9) % 700)", .change = "a => a.sort((x, y) => x - y)" },
    .{ .make = "() => Float64Array.from({ length: 700 }, (_, i) => i)", .change = "a => a.reverse()" },
    .{ .make = "() => Float64Array.from({ length: 700 }, (_, i) => i)", .change = "a => a.copyWithin(0, 100)" },
    // Arrays and other objects that are changed step by step.
    .{ .make = with_holes, .change = "a => a.shift()", .view = list_view },
    .{ .make = with_holes, .change = "a => a.unshift(1, 2, 3)", .view = list_view },
    .{ .make = with_holes, .change = "a => a.splice(2, 9, 1, 2)", .view = list_view },
    .{ .make = with_holes, .change = "a => a.splice(2, 2, 1, 2, 3, 4, 5)", .view = list_view },
    .{ .make = with_holes, .change = "a => a.copyWithin(0, 5, 20)", .view = list_view },
    .{ .make = with_holes, .change = "a => a.copyWithin(5, 0, 20)", .view = list_view },
    .{ .make = with_holes, .change = "a => a.pop()", .view = list_view },
    .{ .make = with_holes, .change = "a => a.sort()", .view = list_view },
    .{ .make = with_holes, .change = "a => a.reverse()", .view = bag_view },
    .{ .make = inherits_length, .change = "o => [].pop.call(o)", .view = list_view },
    .{ .make = array_like, .change = "o => [].sort.call(o)", .view = list_view },
    .{ .make = array_like, .change = "o => [].reverse.call(o)", .view = bag_view },
    .{ .make = array_like, .change = "o => [].shift.call(o)", .view = list_view },
    .{ .make = array_like, .change = "o => [].unshift.call(o, 1, 2, 3)", .view = list_view },
    .{ .make = array_like, .change = "o => [].splice.call(o, 2, 9, 1, 2)", .view = list_view },
    .{ .make = array_like, .change = "o => [].splice.call(o, 2, 2, 1, 2, 3, 4, 5)", .view = list_view },
    .{ .make = array_like, .change = "o => [].copyWithin.call(o, 0, 5, 20)", .view = list_view },
    .{ .make = array_like, .change = "o => [].copyWithin.call(o, 5, 0, 20)", .view = list_view },
    .{ .make = "() => new Proxy((" ++ array_like ++ ")(), {})", .change = "o => [].shift.call(o)", .view = list_view },
    .{ .make = "() => Object.setPrototypeOf((" ++ with_holes[long_proto.len..] ++ ")(), [,,,,,,,,1])", .change = "a => a.unshift(1, 2, 3)", .view = list_view },
    // Collections and properties.
    .{ .make = "() => new Map(Array.from({ length: 200 }, (_, i) => [i, i]))", .change = "m => m.set(200, 1)", .view = "m => m.size + ':' + [...m.keys()].join()" },
    .{ .make = "() => new Map(Array.from({ length: 200 }, (_, i) => [i, i]))", .change = "m => m.delete(90)", .view = "m => m.size + ':' + [...m.keys()].join()" },
    .{ .make = "() => new Set(Array.from({ length: 200 }, (_, i) => i))", .change = "s => s.add(200)", .view = "s => s.size + ':' + [...s].join()" },
    .{ .make = "() => new Set(Array.from({ length: 200 }, (_, i) => i))", .change = "s => s.delete(90)", .view = "s => s.size + ':' + [...s].join()" },
    .{ .make = keyed, .change = "o => { o.last = 3; }", .view = keyed_view },
    .{ .make = keyed, .change = "o => { o.fresh = 3; }", .view = keyed_view },
    .{ .make = keyed, .change = "o => { delete o.p; }", .view = keyed_view },
    .{ .make = keyed, .change = "o => { Object.defineProperty(o, 'last', { get() { return 'got'; }, enumerable: true }); }", .view = keyed_view },
    .{ .make = keyed, .change = "o => { Object.seal(o); }", .view = keyed_view },
    .{ .make = keyed, .change = "o => { Object.freeze(o); }", .view = keyed_view },
};

test "a change that runs out of budget does not stop halfway" {
    var failed: usize = 0;
    var stops: usize = 0;
    for (changes) |c| {
        // The object is made anew for each budget.
        var vm = try Vm.init(gpa, .{ .max_instructions = 100_000_000, .heap = .{ .max_heap_objects = 10_000_000, .max_string_bytes = 1 << 30 } });
        defer vm.deinit();
        errdefer std.debug.print("{s}\n", .{c.change});
        const make = try vm.eval(c.make);
        try vm.setGlobal("make", make);
        const change = try vm.eval(c.change);
        try vm.setGlobal("change", change);
        const view = try vm.eval(c.view);

        const untouched = try vm.callValue(make, .undefined, &.{});
        const before = try vm.callValue(view, .undefined, &.{untouched});
        vm.resetInstructionCount();
        _ = try vm.callValue(change, .undefined, &.{untouched});
        const needed = vm.instruction_count;
        const after = try vm.callValue(view, .undefined, &.{untouched});

        // Every budget, or for work that takes long as many as there is time for.
        const step = @max(1, needed / 50);
        var budget: usize = 0;
        while (budget <= needed) : (budget += step) {
            const obj = try vm.callValue(make, .undefined, &.{});
            vm.resetInstructionCount();
            vm.limits.max_instructions = budget;
            const res = vm.callValue(change, .undefined, &.{obj});
            vm.limits.max_instructions = 100_000_000;
            vm.resetInstructionCount();
            if (res) |_| {} else |err| {
                try std.testing.expectEqual(error.InstructionLimitExceeded, err);
                stops += 1;
            }
            const now = try vm.callValue(view, .undefined, &.{obj});
            if (now.strictEquals(before) or now.strictEquals(after)) continue;
            std.debug.print("{s} with a budget of {d} of {d}:\n  {s}\n", .{ c.change, budget, needed, now.string.bytes[0..@min(300, now.string.bytes.len)] });
            failed += 1;
            break;
        }
    }
    try std.testing.expect(stops > changes.len);
    try std.testing.expectEqual(0, failed);
}

test "the embedder ends no change that has begun" {
    const always = struct {
        fn isDue(_: *anyopaque) bool {
            return true;
        }
    };
    var nothing: u8 = 0;
    var vm = try Vm.init(gpa, .{ .stop = .{ .ctx = &nothing, .is_due = always.isDue } });
    defer vm.deinit();
    try vm.begin(10);
    try vm.chargeElements(1);
    vm.finish();
    vm.next_look = 0;
    try std.testing.expectError(error.InstructionLimitExceeded, vm.chargeElements(1));
}

test "a change that has begun can go on for what it costs" {
    var vm = try Vm.init(gpa, .{ .max_instructions = 100 });
    defer vm.deinit();
    const small = try vm.eval("() => 1");
    vm.resetInstructionCount();
    try vm.begin(10);
    // Script gets nothing of it, and leaves it to the change.
    _ = try vm.callValue(small, .undefined, &.{});
    try std.testing.expectEqual(110, vm.limits.max_instructions);
    vm.instruction_count = 100;
    try std.testing.expectError(error.InstructionLimitExceeded, vm.callValue(small, .undefined, &.{}));
    try std.testing.expectEqual(110, vm.limits.max_instructions);
    try vm.chargeElements(elements_per_instruction * 10);
    try std.testing.expectError(error.InstructionLimitExceeded, vm.chargeElements(elements_per_instruction));
    vm.finish();
    try std.testing.expectEqual(100, vm.limits.max_instructions);
    // None begins once the budget is used up.
    try std.testing.expectError(error.InstructionLimitExceeded, vm.begin(10));
    try std.testing.expectEqual(100, vm.limits.max_instructions);
}

test "script that a change calls gets no more than the budget" {
    // What is called while elements are moved ends in `spin`, which counts as fast as
    // the script can. `use` takes part of the budget before that.
    const count = "var n = 0, spins = 0; function spin() { spins++; for (;;) n++; } function use(k) { for (var i = 0; i < k; i++) n++; } ";
    const setter = count ++ "var a = [2, 1]; Object.defineProperty(a, 0, { get() { return 5; }, set(v) { spin(); }, configurable: true }); ";
    const trap = count ++ "var a = new Proxy([3, 2, 1], { set() { spin(); } }); ";
    const like = count ++ "var a = { length: 3, 1: 2, 2: 1, get 0() { return 3; }, set 0(v) { spin(); } }; ";
    const holes = count ++ "for (var i = 0; i < 2000; i++) Array.prototype['q' + i] = i; Array.prototype[900] = 0; " ++
        "var a = []; a.length = 40; Object.defineProperty(a, 1, { get() { return 5; }, set(v) { spin(); }, configurable: true }); a[0] = 7; a[2] = 1; a[3] = 4; a[38] = 3; ";
    const cases = [_]struct { []const u8, []const u8 }{
        .{ setter, "a.sort((x, y) => { use(2000); return x - y; })" },
        .{ setter, "a.reverse()" },
        .{ trap, "a.sort((x, y) => { use(300); return x - y; })" },
        .{ trap, "a.reverse()" },
        .{ trap, "a.shift()" },
        .{ trap, "a.unshift(1)" },
        .{ trap, "a.splice(0, 1)" },
        .{ trap, "a.copyWithin(0, 1)" },
        .{ trap, "a.pop()" },
        .{ like, "[].sort.call(a, (x, y) => { use(300); return x - y; })" },
        .{ like, "[].reverse.call(a)" },
        .{ holes, "a.shift()" },
        .{ holes, "a.unshift(1)" },
        .{ holes, "a.splice(0, 1)" },
        .{ holes, "a.copyWithin(0, 2)" },
        .{ holes, "a.sort((x, y) => { use(100); return x - y; })" },
        .{ holes, "a.reverse()" },
        // The getter runs before the change begins, and takes most of the budget.
        .{ count ++ "var a = [1, 2]; Object.defineProperty(a, 0, { get() { use(2000); return 1; }, set(v) { spin(); } }); ", "a.reverse()" },
        // Getters while elements are moved.
        .{ count ++ "for (var i = 0; i < 2000; i++) Array.prototype['q' + i] = i; Array.prototype[900] = 0; " ++
            "var a = []; a.length = 40; Object.defineProperty(a, 2, { get() { spin(); } }); ", "a.shift()" },
        // `length` is set last.
        .{ count ++ "var a = { get length() { return 1; }, set length(v) { spin(); }, 0: 1 }; ", "[].pop.call(a)" },
        // A change within a change.
        .{ setter ++ "var b = [1, 2]; Object.defineProperty(b, 0, { get() { return 1; }, set(v) { a.sort((x, y) => { use(300); return x - y; }); } }); ", "b.reverse()" },
        // A setter that is native itself.
        .{ setter ++ "var b = [1, 2]; Object.defineProperty(b, 0, { get() { return 1; }, set: a.reverse.bind(a) }); ", "b.reverse()" },
    };
    const budget = 40_000;
    var most: f64 = 0;
    var failed: usize = 0;
    for ([_]struct { []const u8, []const u8 }{.{ count, "spin()" }} ++ cases) |c| {
        errdefer std.debug.print("{s}\n", .{c[1]});
        var vm = try Vm.init(gpa, .{ .max_instructions = 10_000_000 });
        defer vm.deinit();
        _ = try vm.eval(c[0]);
        vm.resetInstructionCount();
        vm.limits.max_instructions = budget;
        try std.testing.expectError(error.InstructionLimitExceeded, vm.eval(c[1]));
        try std.testing.expectEqual(budget, vm.limits.max_instructions);
        vm.resetInstructionCount();
        const n = (try vm.eval("n")).number;
        try std.testing.expectEqual(1, (try vm.eval("spins")).number);
        if (most == 0) most = n;
        if (n <= most) continue;
        std.debug.print("{s} counted to {d}, not {d}\n", .{ c[1], n, most });
        failed += 1;
    }
    try std.testing.expectEqual(0, failed);
}

test "NaN is found among other values" {
    try expectEval("var a = ['a', 1n, , NaN]; [a.includes(NaN), a.indexOf(NaN), a.includes(undefined), [1, 'x'.repeat(100)].includes('x'.repeat(100)), ['1'].includes(1)].join()", "true,-1,true,true,false");
}

test "a long text is found at the end and not past it" {
    try expectEval("var n = 'ab'.repeat(20), t = 'ab'.repeat(5) + 'c' + n; [t.indexOf(n), t.indexOf(n, 11), t.indexOf(n, 12), n.indexOf(t), t.slice(0, -1).indexOf(n)].join()", "11,11,-1,-1,-1");
}

test "a search that starts past the end takes no steps" {
    const regexp = @import("../regexp.zig");
    var compiled = try regexp.compile(gpa, "a", "");
    defer compiled.deinit(gpa);
    var steps: usize = 0;
    (try regexp.execCounted(gpa, &compiled, .{ .ascii = "bbba" }, 0, false, .{}, &steps)).?.deinit(gpa);
    try std.testing.expect(steps > 0);
    try std.testing.expect(try regexp.execCounted(gpa, &compiled, .{ .ascii = "bbba" }, 5, false, .{}, &steps) == null);
    try std.testing.expectEqual(0, steps);
}

test "work that is not finished is not paid for" {
    // Far longer than any pattern, URL or line that is accepted.
    try expectEval("var p = 'a'.repeat(1000000), u = 'http://example.org/?' + 'aaaaaaaaaaaaaaaa'.repeat(2 ** 17), n = 0; for (var i = 0; i < 20; i++) { try { new RegExp(p); } catch (e) { n++; } try { new URL(u); } catch (e) { n++; } } n", "40");
    try expectEval("console.log('x'.repeat(1000000), 'y'); console.log('z'); 1", "1");
    // The result cannot outgrow the largest string.
    try expectLimit(.{}, error.StringLimitExceeded, "var a = 'x'.repeat(40000); (a + 'y').replace(/y/, '$`'.repeat(1000))");
}

test "indices cost no objects" {
    try expectEval("var v = []; for (var i = 0; i < 3000; i++) v.push(i, i + 1, i + 2); var t; for (var f = 0; f < 6; f++) t = new Float32Array(v); t.length + t[8999]", "12001");
    try expectEval("var t = new Uint8Array(4), v = [1, 2, 3, 4]; for (var i = 0; i < 6000; i++) { t.set(v); Uint8Array.from(v); } t.join()", "1,2,3,4");
    try expectEval("var a = [1, 2], o = { 10: 0 }; for (var i = 0; i < 14000; i++) { o[10] = o[10] + a[1]; o[11] = o[10]; } o[11] + a.length", "28002");
    // The text of an index is not kept anywhere.
    try expectEval("var a = [1]; Object.defineProperty(a, 1, { get: function () { return 7; }, enumerable: true, configurable: true }); var o = {}; o[12] = 1; a[1] + Object.keys(o)[0] + Object.keys(a).join()", "7120,1");
    try expectEval("var got = []; var p = new Proxy([5], { get: function (t, k) { got.push(typeof k + k); return t[k]; } }); p[0]; got.join()", "string0");
}

test "input in order is sorted with one comparison per element" {
    try expectEval("var a = [], n = 0; for (var i = 0; i < 5000; i++) a.push(i); a.sort(function (x, y) { n++; return x - y; }); (n < 5000) + a.slice(0, 3).join()", "true0,1,2");
    try expectEval("var a = [], s = 1; for (var i = 0; i < 3000; i++) { s = s * 48271 % 2147483647; a.push(s); } a.sort(function (x, y) { return x - y; }); var ok = true; for (var i = 1; i < 3000; i++) if (a[i - 1] > a[i]) ok = false; ok", "true");
    try expectEval("[[2, 'a'], [1, 'b'], [2, 'c'], [1, 'd'], [0, 'e'], [2, 'f']].sort((x, y) => x[0] - y[0]).map(x => x[1]).join('')", "ebdacf");
}

test "calls use the variables of finished calls again" {
    try expectEval("function f(a, b) { var c = a; return c + b; } var n = 0; for (var i = 0; i < 15000; i++) n = f(n, 1); n", "15000");
    try expectEval("function f(n) { var keep = n; if (n > 0) f(n - 1); return keep; } f(20) + '' + f(5)", "205");
    try expectEval("function f(n) { return function () { return n; }; } var a = f(1), b = f(2); a() + '' + b()", "12");
    try expectEval("function f(n) { try { if (n > 3) throw n; return f(n + 1) + n; } catch (e) { return e; } } f(0)", "10");
    try expectEval("function* g(n) { yield n; yield n + 1; } var a = g(1), b = g(5); a.next(); b.next(); a.next().value + '' + b.next().value", "26");
    // A missing argument is not looked up on the prototype of arrays.
    try expectEval("Object.defineProperty(Array.prototype, 1, { get: function () { return this; }, configurable: true }); (function (a, b) { return b; })(1)", "undefined");
}

test "plain copies and fills are charged by the byte" {
    const frame = "var a = new Uint8Array(1280 * 720 * 4), b = new Uint8Array(a.length), c = new Uint32Array(1280 * 720); ";
    try expectEvalWithin(20_000_000, frame ++ "for (var f = 0; f < 300; f++) { a.fill(f); b.set(a); c.fill(f); b.copyWithin(1, 0); } b[9] + b.length + c[c.length - 1]", "3686742");
    for ([_][]const u8{ "a.fill(1)", "b.set(a)", "c.fill(1)", "c.set(a.subarray(0, 900000))", "a.copyWithin(1, 0)", "a.reverse()", "a.indexOf(1)", "a.lastIndexOf(1)", "c.includes(9)", "g.includes(NaN)" }) |call| {
        const source = try std.fmt.allocPrint(gpa, frame ++ "var g = new Float32Array(c.buffer); for (var i = 0; i < 100; i++) {s};", .{call});
        defer gpa.free(source);
        try expectLimit(.{ .max_instructions = 10_000 }, error.InstructionLimitExceeded, source);
    }
}

test "bound functions pay for the arguments they pass on" {
    try expectLimit(.{ .max_instructions = 60_000 }, error.InstructionLimitExceeded, "var f = Math.max, x = [{}]; for (var i = 0; i < 1000; i++) x.push(1); for (var i = 0; i < 30; i++) f = f.bind.apply(f, x); for (var i = 0; i < 100; i++) f();");
}

test "string objects do not use objects for their characters" {
    try expectEval("new String('x'.repeat(100000)).length", "100000");
    try expectEval("var s = 'abcdefghij', n = 0; for (var i = 0; i < 5000; i++) n += new String(s).length; n + new String(s)[3] + Object.keys(new String('ab')).join()", "50000d0,1");
}

test "array storage counts towards the heap" {
    const limits = vm_mod.Limits{ .heap = .{ .max_heap_bytes = 32 * 1024 * 1024 } };
    try expectLimit(limits, error.HeapLimitExceeded, "var a = new Array(49999).fill(0), all = []; for (var i = 0; i < 1000; i++) all.push(a.slice());");
    try expectLimit(limits, error.HeapLimitExceeded, "var all = []; for (var i = 0; i < 1000; i++) all.push(new Array(49999));");
    try expectLimit(limits, error.HeapLimitExceeded, "var a = new Array(49999).fill(0); function f() { return arguments; } for (var i = 0, all = []; i < 1000; i++) all.push(f.apply(null, a));");
}

test "missing elements cost no objects to read" {
    try expectEval("var s; for (var i = 0; i < 60; i++) s = new Array(1001).join('ab'); s.length", "2000");
    try expectEval("var n = 0; for (var i = 0; i < 30; i++) { n += [...new Array(1001)].length; for (var x of new Array(1001)) n++; } n", "60060");
    try expectEval("Array.prototype[1] = 'p'; var r = [0, , 2].join() + [...new Array(2)].join(); delete Array.prototype[1]; r", "0,p,2,p");
}

test "a finally block cannot multiply the code of a script" {
    var source: std.ArrayListUnmanaged(u8) = .empty;
    defer source.deinit(gpa);
    try source.appendSlice(gpa, "if (0) {");
    for (0..14) |_| try source.appendSlice(gpa, "try {} finally {");
    try source.appendSlice(gpa, "(function () {");
    for (0..400) |_| try source.appendSlice(gpa, "f();");
    try source.appendSlice(gpa, "});");
    for (0..15) |_| try source.appendSlice(gpa, "}");
    try expectLimit(.{}, error.TooManyInstructions, source.items);
}

test "private names are looked up by name" {
    try expectEval("class A { #a = 1; #b = 2; get #c() { return this.#v; } set #c(x) { this.#v = x; } #v = 0; static #s = 5; m() { this.#c = this.#a + this.#b; return this.#c + A.#s; } } new A().m()", "8");
    try expectEval("class A { #x = 1; m() { return new (class { #y = 2; n(o) { return o.#x + this.#y; } })().n(this); } } new A().m()", "3");
    // Four times the names take about four times as long, not sixteen.
    var times: [2]i96 = undefined;
    for (&times, [_]usize{ 4_000, 16_000 }) |*time, count| {
        var source: std.ArrayListUnmanaged(u8) = .empty;
        defer source.deinit(gpa);
        try source.appendSlice(gpa, "if (0) { class A { ");
        for (0..count) |i| try source.print(gpa, "#p{d}; ", .{i});
        try source.appendSlice(gpa, "} }");
        time.* = std.math.maxInt(i96);
        for (0..3) |_| {
            var vm = try Vm.init(std.heap.smp_allocator, .{});
            defer vm.deinit();
            const start = std.Io.Clock.awake.now(std.testing.io);
            _ = try vm.eval(source.items);
            time.* = @min(time.*, start.untilNow(std.testing.io, .awake).toNanoseconds());
        }
    }
    errdefer std.debug.print("{d} ns, then {d} ns\n", .{ times[0], times[1] });
    try std.testing.expect(times[1] < times[0] * 9);
}

test "arrays that hold themselves can be formatted" {
    var vm = try Vm.init(gpa, .{});
    defer vm.deinit();
    const cyclic = try (try vm.eval("var a = [1]; a[1] = a; a")).formatAlloc(gpa);
    defer gpa.free(cyclic);
    try std.testing.expect(std.mem.startsWith(u8, cyclic, "1,1,1,") and cyclic.len < 200);
    const nested = try (try vm.eval("var a = [1]; for (var i = 0; i < 60; i++) a = [a, a]; a")).formatAlloc(gpa);
    defer gpa.free(nested);
    try std.testing.expect(nested.len < 1_000_000);
    const plain = try (try vm.eval("[1, [2, null, [3]], 'x']")).formatAlloc(gpa);
    defer gpa.free(plain);
    try std.testing.expectEqualStrings("1,2,,3,x", plain);
}

test "sealed arrays keep their elements" {
    try expectEval(helper ++ "var a = Object.seal([1, 2, 3]); var r = t(() => Object.defineProperty(a, 'length', { value: 0 })); r + a.length + a[2]", "TypeError33");
    try expectEval("var a = [1, 2]; a.length = 5; Object.seal(a); a.length = 0; a.join() + a.length", "1,22");
    try expectEval("var a = Object.freeze([1, 2]); a.length = 0; a.join() + a.length", "1,22");
}

test "structuredClone copies missing elements and accessors" {
    try expectEval("var c = structuredClone([, 1, , ]); (0 in c) + ',' + (1 in c) + ',' + (2 in c) + c.length", "false,true,false3");
    try expectEval("var a = [1, 2]; Object.defineProperty(a, 0, { get() { a.length = 1; return 7; }, enumerable: true }); var c = structuredClone(a); c[0] + ',' + (1 in c) + c.length", "7,false2");
}

fn failingHost(_: *anyopaque, _: ?*anyopaque, _: value.Value, _: []const value.Value) anyerror!value.Value {
    return error.HostIsBroken;
}

test "an unknown error of the host is a new exception" {
    var vm = try Vm.init(gpa, .{});
    defer vm.deinit();
    try vm.setGlobal("host", .{ .native_fn = try vm.heap.newBuiltin("host", failingHost, null, 0) });
    const text = try vm.eval("try { throw 'old'; } catch (e) {} var r; try { host(); } catch (e) { r = String(e); } r");
    try std.testing.expectEqualStrings("Error: HostIsBroken", text.string.bytes);
}

test "an object that has shrunk costs what a small one does" {
    var spent: [2]usize = undefined;
    for ([_][]const u8{ "19", "8193" }, &spent) |size, *count| {
        var vm = try Vm.init(gpa, .{ .max_instructions = 10_000_000 });
        defer vm.deinit();
        const source = try std.mem.concat(gpa, u8, &.{ "var o = {}; for (let i = 0; i < ", size, "; i++) o['k' + i] = i; for (let i = 19; i < ", size, "; i++) delete o['k' + i]; o.k3;" });
        defer gpa.free(source);
        _ = try vm.eval(source);
        // Without collections, which depend on what else is alive.
        vm.heap.due_at = .{ .memory = 1 << 60, .objects = 1 << 60, .text = 1 << 60, .buffers = 1 << 60 };
        const before = vm.instruction_count;
        _ = try vm.eval("for (let i = 0; i < 20000; i++) { o['a' + i] = i; delete o['a' + i]; }");
        count.* = vm.instruction_count - before;
    }
    try std.testing.expect(spent[1] < spent[0] + 100);
}

test "a long key pays for its own search but not more for earlier changes" {
    var spent: [2]usize = undefined;
    for ([_][]const u8{ "", "o.k1;" }, &spent) |first, *count| {
        var vm = try Vm.init(gpa, .{});
        defer vm.deinit();
        _ = try vm.eval("var long = 'x'.repeat(1 << 20), o = Object.create(null); for (let i = 0; i < 65; i++) o['k' + i] = i;");
        const before = vm.instruction_count;
        const source = try std.mem.concat(gpa, u8, &.{ first, "o[long];" });
        defer gpa.free(source);
        _ = try vm.eval(source);
        count.* = vm.instruction_count - before;
    }
    // That is 1 << 14 pieces of 64 bytes, at most a few times.
    try std.testing.expect(spent[0] >= 512 and spent[0] < 512 * 8);
    try std.testing.expect(@max(spent[0], spent[1]) - @min(spent[0], spent[1]) < 10);
}
