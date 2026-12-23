//! Scripts written to crash the engine or to get around its limits.

const std = @import("std");
const value = @import("value.zig");
const vm_mod = @import("vm.zig");

const Vm = vm_mod.Vm;
const gpa = std.testing.allocator;

fn expectEval(source: []const u8, expected: []const u8) !void {
    var vm = try Vm.init(gpa, .{});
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
        "var C = class {}; for (var i = 0; i < 3000; i++) C = class extends C {}; new C();",
        "function F() { new G(); } var G = F.bind(null, 1); new G();",
        "var B = function () {}; for (var i = 0; i < 300; i++) B = B.bind(null); new B();",
        "function F() { Reflect.construct(F, []); } new F();",
        "var P = new Proxy(function () { new P(); }, {}); new P();",
        "var P = new Proxy(function () {}, { construct() { return new P(); } }); new P();",
        "function F() { this.o = { get x() { return new F(); } }; this.o.x; } new F();",
        "function F() { String({ toString() { new F(); return ''; } }); } new F();",
        "class A extends Array { static get [Symbol.species]() { return S; } } function S() { new A(1).map((x) => x); } new S();",
        "function F() { [1].map(() => new F()); } new F();",
        "function* g() { for (var x of { [Symbol.iterator]: () => new F() }); } function F() { [...g()]; } new F();",
    };
    for (sources) |source| try expectLimit(.{}, error.CallDepthExceeded, source);
    try expectEval(helper ++ "var P = function () {}; for (var i = 0; i < 3000; i++) P = new Proxy(P, {}); t(() => new P())", "TypeError");
    try expectEval("var C = class { constructor() { this.n = 1; } }; for (var i = 0; i < 25; i++) C = class extends C {}; new C().n", "1");
    try expectEval("function F(n) { if (n) this.next = new F(n - 1); } var f = new F(50), n = 0; while (f) { n++; f = f.next; } n", "51");
}

/// Use a proxy twice and compare the names of what that throws.
fn expectOperation(name: []const u8, use: []const u8, trap: []const u8, expected: []const u8, comptime setup: []const u8) !void {
    var source: []const u8 = try gpa.dupe(u8, helper ++ "function f() {} function trap() { return ['a']; }\n" ++ setup ++ "\nt(() => { USE; }) + t(() => { USE; })");
    defer gpa.free(source);
    for ([_][2][]const u8{ .{ "NAME", name }, .{ "USE", use }, .{ "TRAP", trap } }) |pair| {
        const next = try std.mem.replaceOwned(u8, gpa, source, pair[0], pair[1]);
        gpa.free(source);
        source = next;
    }
    try expectEval(source, expected);
}

test "a proxy that is revoked while it is used" {
    const Operation = struct { trap: []const u8, use: []const u8, takes_key: bool = false };
    const operations = [_]Operation{
        .{ .trap = "get", .use = "p[k]", .takes_key = true },
        .{ .trap = "set", .use = "p[k] = 1", .takes_key = true },
        .{ .trap = "has", .use = "k in p", .takes_key = true },
        .{ .trap = "deleteProperty", .use = "delete p[k]", .takes_key = true },
        .{ .trap = "ownKeys", .use = "Object.keys(p)" },
        .{ .trap = "setPrototypeOf", .use = "Object.setPrototypeOf(p, null)" },
        .{ .trap = "apply", .use = "p()" },
        .{ .trap = "construct", .use = "new p()" },
    };
    for (operations) |op| {
        // Without a trap the target is used.
        for ([_][]const u8{ "trap", "undefined" }) |trap| {
            try expectOperation(op.trap, op.use, trap, "noneTypeError",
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
        .{ 158_000, "var o = {}; for (var i = 0; i < 8000; i++) o['k' + i] = 1;" },
        .{ 100_000, "var o = { length: 2000 }; for (var i = 0; i < 2000; i++) o['k' + i] = 1; for (var i = 0; i < 3; i++) Array.prototype.indexOf.call(o, 1);" },
        .{ 20_000, "var a = [1]; for (var i = 0; i < 300; i++) { a.length = 49999; a.length = 1; }" },
    };
    for (sources) |source| try expectLimit(.{ .max_instructions = source[0] }, error.InstructionLimitExceeded, source[1]);
    // Ordinary work on large arrays stays within the default budget.
    try expectEval("var a = []; for (var i = 0; i < 15000; i++) a.push((i * 7919) % 20011); a.sort().length", "15000");
    try expectEval("var a = []; for (var i = 0; i < 5000; i++) a.push(i); var n = 0; for (var i = 0; i < 1000; i++) n += a.indexOf(4000 + i); while (a.length) a.shift(); n", "4499500");
    try expectEval("var a = new Uint8Array(1000000).fill(3); a.indexOf(4) + a.slice(5).reverse().length", "999994");
    // The length that an object claims is not work done.
    try expectEval("var r; try { Array.prototype.slice.call({ length: 4294967296 }); } catch (e) { r = e; } r instanceof RangeError", "true");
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
    try expectEval(frame ++ "for (var f = 0; f < 300; f++) { a.fill(f); b.set(a); c.fill(f); b.copyWithin(1, 0); } b[9] + b.length + c[c.length - 1]", "3686742");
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
    try expectLimit(limits, error.HeapLimitExceeded, "var a = new Array(49999).fill(0); for (var i = 0; i < 1000; i++) a.slice();");
    try expectLimit(limits, error.HeapLimitExceeded, "for (var i = 0; i < 1000; i++) new Array(49999);");
    try expectLimit(limits, error.HeapLimitExceeded, "var a = new Array(49999).fill(0); function f() {} for (var i = 0; i < 1000; i++) f.apply(null, a);");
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
    for (0..12) |_| try source.appendSlice(gpa, "try {} finally {");
    try source.appendSlice(gpa, "(function () {");
    for (0..400) |_| try source.appendSlice(gpa, "f();");
    try source.appendSlice(gpa, "});");
    for (0..13) |_| try source.appendSlice(gpa, "}");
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
