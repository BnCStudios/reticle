//! Objects made from a literal in one step are those that they are property by property.

const std = @import("std");
const bytecode = @import("../bytecode.zig");
const support = @import("support.zig");
const vm_mod = @import("../vm.zig");

const testing = std.testing;
const Vm = vm_mod.Vm;

test "literals keep the order of their properties and what those are" {
    try support.expectScripts(&.{
        .{ "JSON.stringify({ b: 1, a: 'x', 'c d': null, e: [2], f: { g: true } })", "{\"b\":1,\"a\":\"x\",\"c d\":null,\"e\":[2],\"f\":{\"g\":true}}" },
        .{ "var d = Object.getOwnPropertyDescriptors({ k: 1, l: 2 }); Object.keys(d).map(n => [n, d[n].value, d[n].writable, d[n].enumerable, d[n].configurable, d[n].get].join()).join(';')", "k,1,true,true,true,;l,2,true,true,true," },
        .{ "var o = { a: 1, b: 2 }; [Object.getPrototypeOf(o) === Object.prototype, Object.isExtensible(o), 'toString' in o, o.hasOwnProperty('toString')].join()", "true,true,true,false" },
        .{ "var o = { a: 1, b: 2 }; o.a = 5; delete o.b; o.c = 3; o.b = 4; JSON.stringify(o)", "{\"a\":5,\"c\":3,\"b\":4}" },
        .{ "function make(v) { return { v, w: v + 1 }; } var a = make(1), b = make(5); a.x = 1; [a.v, a.w, b.v, b.w, 'x' in b, a === b].join()", "1,2,5,6,false,false" },
        // Setters and read-only properties further out have no say.
        .{ "Object.defineProperty(Object.prototype, 'q', { set() { throw 1; }, configurable: true }); Object.defineProperty(Object.prototype, 'r', { value: 1, configurable: true }); var o = { q: 2, r: 3 }; o.q + o.r", "5" },
        // A key of many characters, an empty one, and those that arrays use.
        .{ "var o = { a: 1, '': 2, b: 3, 1: 'one', 0: 'zero', c: 4 }; Object.keys(o).join()", "0,1,a,,b,c" },
        .{ "var o = { a: 1, " ++ @as([65]u8, @splat('k')) ++ ": 2, b: 3 }; Object.keys(o).map(k => k.length + ':' + o[k]).join()", "1:1,65:2,1:3" },
        .{ "var o = { '\\ud800': 1, '\\u00e9': 2 }; o['\\ud800'] + o['é'] + Object.keys(o)[0].length", "4" },
    });
}

test "the last of several values under one name counts, at the place of the first" {
    try support.expectScripts(&.{
        .{ "JSON.stringify({ a: 1, b: 2, a: 3 })", "{\"a\":3,\"b\":2}" },
        .{ "var log = ''; var o = { a: log += 1, b: log += 2, a: log += 3, c: log += 4 }; JSON.stringify(o)", "{\"a\":\"123\",\"b\":\"12\",\"c\":\"1234\"}" },
        .{ "var o = { a: 1, get a() { return 2; }, b: 3 }; o.a + ',' + Object.keys(o)", "2,a,b" },
        .{ "var o = { a: 1, ['a']: 2, ...{ a: 4, z: 5 }, b: 3 }; JSON.stringify(o)", "{\"a\":4,\"z\":5,\"b\":3}" },
    });
}

test "names that are written differently can be one key" {
    // Half a pair as an escape and the other half as it is, which the parser leaves apart.
    try support.expectScripts(&.{
        .{ "let o = eval(\"({'\\\\uD800\\uDC00':1,'\\\\u{10000}':2})\"); [o['\\u{10000}'], Object.keys(o).length].join()", "2,1" },
        .{ "let o = eval(\"({a:0,'\\\\u{10000}':1,'\\\\uD800\\uDC00':2,b:3})\"); [o['\\u{10000}'], Object.keys(o).length, o.a, o.b].join()", "2,3,0,3" },
    });
}

test "`__proto__` sets the prototype only with a colon and a plain name" {
    try support.expectScripts(&.{
        .{ "var o = { a: 1, __proto__: { p: 2 }, b: 3 }; o.p + Object.keys(o).join()", "2a,b" },
        .{ "var o = { a: 1, '__proto__': null }; Object.getPrototypeOf(o)", "null" },
        .{ "var o = { a: 1, __proto__: 5 }; Object.getPrototypeOf(o) === Object.prototype", "true" },
        .{ "var __proto__ = 7, o = { a: 1, __proto__ }; Object.keys(o).join() + o.__proto__ + (Object.getPrototypeOf(o) === Object.prototype)", "a,__proto__7true" },
        .{ "var o = { a: 1, ['__proto__']: 8 }; Object.keys(o).join() + o.__proto__", "a,__proto__8" },
        .{ "var o = { a: 1, __proto__() {} }; typeof o.__proto__ + Object.keys(o).join()", "functiona,__proto__" },
        .{ "try { (0, eval)('({ __proto__: 1, a: 2, __proto__: 3 })'); } catch (e) { e.name; }", "SyntaxError" },
    });
}

test "values are evaluated in their order, and functions take the name of the property" {
    try support.expectScripts(&.{
        .{ "var log = ''; function v(n) { log += n; return n; } var o = { a: v(1), b: { c: v(2), d: v(3) }, [v('k')]: v(4), e: v(5) }; log + JSON.stringify(o)", "123k45{\"a\":1,\"b\":{\"c\":2,\"d\":3},\"k\":4,\"e\":5}" },
        .{ "var log = ''; try { ({ a: log += 1, b: (() => { throw 'x'; })(), c: log += 3 }); } catch (e) { log += e; } log", "1x" },
        .{ "var o = { f: () => 1, g: function () {}, h: class {}, i: function own() {}, j: class { static name = 'k'; } }; [o.f.name, o.g.name, o.h.name, o.i.name, o.j.name].join()", "f,g,h,own,k" },
        .{ "var o = { a: 1, m() { return super.toString === Object.prototype.toString && this.a; }, get g() { return this.a + 1; } }; o.m() + o.g", "3" },
        .{ "var it = (function* () { return { a: yield 1, b: yield 2, c: 3 }; })(); it.next(); it.next('x'); JSON.stringify(it.next('y').value)", "{\"a\":\"x\",\"b\":\"y\",\"c\":3}" },
        .{ "var a, b; ({ a, b = 5 } = { a: 1 }); a + b", "6" },
        .{ "try { (0, eval)('({ a: 1, b = 2 })'); } catch (e) { e.name; }", "SyntaxError" },
    });
}

test "literals of any length" {
    var vm = try Vm.init(testing.allocator, .{});
    defer vm.deinit();
    var source: std.ArrayListUnmanaged(u8) = .empty;
    defer source.deinit(testing.allocator);
    for ([_]usize{ 1, 15, 16, 17, 18, 40, 1100 }) |n| {
        source.clearRetainingCapacity();
        try source.appendSlice(testing.allocator, "(function () { const o = {");
        for (0..n) |i| try source.print(testing.allocator, "k{d}: {d},", .{ i, i });
        try source.print(testing.allocator, "}}, keys = Object.keys(o); let wrong = keys.length - {d}; for (let i = 0; i < {d}; i++) if (o['k' + i] !== i || keys[i] !== 'k' + i) wrong++; return wrong; }})()", .{ n, n });
        try testing.expectEqual(0, (try vm.eval(source.items)).number);
    }
}

test "values that wait on the stack and names are kept while everything else is freed" {
    var vm = try Vm.init(testing.allocator, .{ .max_instructions = 1 << 40, .heap = .{ .stress = true } });
    defer vm.deinit();
    const result = try vm.eval(
        \\(function () {
        \\  function churn(v) { for (let i = 0; i < 5; i++) ({ i }); return { v }; }
        \\  let wrong = 0, last;
        \\  for (let i = 0; i < 200; i++) {
        \\    const o = { first: churn(i), second: churn(i + 1), third: churn('t' + i) };
        \\    if (o.first.v !== i || o.second.v !== i + 1 || o.third.v !== 't' + i || Object.keys(o).join() !== 'first,second,third') wrong++;
        \\    last = o;
        \\  }
        \\  return wrong + Object.keys(last).join();
        \\})()
    );
    try testing.expectEqualStrings("0first,second,third", result.string.bytes);
    try testing.expect(vm.heap.collections > 10);
}

test "an object outlives the code of its literal" {
    var vm = try Vm.init(testing.allocator, .{ .heap = .{ .stress = true } });
    defer vm.deinit();
    vm.realm.code_policy = .always;
    try testing.expectEqualStrings("longerName,other:12", try support.scriptText(&vm,
        \\var o = (0, eval)('({ longerName: 1, other: 2 })');
        \\for (let i = 0; i < 50; i++) (0, eval)('({ name' + i + ': 1 })');
        \\Object.keys(o).join() + ':' + o.longerName + o.other
    ));
}

test "plain properties at the start of a literal take one instruction" {
    var vm = try Vm.init(testing.allocator, .{});
    defer vm.deinit();
    for ([_]struct { []const u8, [3]usize }{
        .{ "(a => ({ a, b: 1, 'c': a }))", .{ 1, 0, 0 } },
        .{ "(a => ({ a, b: 1, m() {}, c: 2 }))", .{ 1, 0, 2 } },
        .{ "(a => ({ a, b: 1, a: 2 }))", .{ 1, 0, 1 } },
        .{ "(a => ({ [a]: 1, b: 2 }))", .{ 0, 1, 2 } },
        .{ "(a => ({}))", .{ 0, 1, 0 } },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        const code = vm.chunks.items[(try vm.eval(case[0])).function.chunk_index].code;
        var found: [3]usize = @splat(0);
        for (code) |inst| for ([_]bytecode.OpCode{ .new_record, .make_object, .object_set }, &found) |op, *n| {
            n.* += @intFromBool(inst.op == op);
        };
        try testing.expectEqual(case[1], found);
    }
}
