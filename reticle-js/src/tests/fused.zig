//! Instructions that `compiler/fuse.zig` marks give what they give one by one, with every kind of
//! operand, and names that properties share outlive what they came from.

const std = @import("std");
const bytecode = @import("../bytecode.zig");
const support = @import("support.zig");
const vm_mod = @import("../vm.zig");

const testing = std.testing;
const Vm = vm_mod.Vm;

const operands = "[1, -7, 2.5, -0, NaN, Infinity, 4294967297, 1e300, '6', 'x', '', true, null, undefined, { valueOf: () => 9 }, [3]]";

test "an operator with a constant does what it does with a variable" {
    var vm = try Vm.init(testing.allocator, .{ .max_instructions = 50_000_000 });
    defer vm.deinit();
    for ([_][]const u8{ "+", "-", "*", "/", "%", "&", "|", "^", "<<", ">>", ">>>", "<", "<=", ">", ">=", "===", "!==", "==", "!=" }) |op| for ([_][]const u8{ "0", "3", "33", "2.5", "4294967295" }) |n| {
        errdefer std.debug.print("{s} {s}\n", .{ op, n });
        const source = try std.fmt.allocPrint(testing.allocator,
            \\(function (all, y) {{ let wrong = ''; for (const x of all) {{
            \\  const z = x {0s} {1s}, w = x {0s} y; if (!Object.is(z, w)) wrong += 'value ' + String(x) + ';';
            \\  if ((x {0s} {1s} ? 1 : 2) !== (w ? 1 : 2)) wrong += 'branch ' + String(x) + ';';
            \\  let turns = 0; while (x {0s} {1s}) if (++turns === 2) break; if (turns !== (w ? 2 : 0)) wrong += 'loop ' + String(x) + ';';
            \\  turns = 0; do {{ if (++turns === 3) break; }} while (x {0s} {1s}); if (turns !== (w ? 3 : 1)) wrong += 'loop back ' + String(x) + ';';
            \\}} return wrong; }})({2s}, {1s})
        , .{ op, n, operands });
        defer testing.allocator.free(source);
        try testing.expectEqualStrings("", (try vm.eval(source)).string.bytes);
    };
}

test "a jump to the middle of instructions that are done in one step finds the rest of them" {
    try support.expectScripts(&.{
        .{ "(function (c, x, y) { return [(c ? x : y) + 1, (c || x) - 1, (c && y) * 2, (c ?? x) < 3, ((c ? x : y) === 5) + ''].join(); })(true, 5, 6)", "6,0,12,true,true" },
        .{ "(function (c, x, y) { return [(c ? x : y) + 1, (c || x) - 1, (c && y) * 2, (c ? x : y) === 5].join(); })(false, 5, 6)", "7,4,0,false" },
        .{ "(function (c, o, p) { return (c ? o : p).name + (c ? o : p).name.length; })(false, { name: 'one' }, { name: 'three' })", "three5" },
        .{ "(function (o) { let s = ''; for (let i = 0; i < 4; i++) { switch (i) { case 1: s += o.a; case 2: s += o.b; break; default: s += i; } } return s; })({ a: 'A', b: 'B' })", "0ABB3" },
    });
}

test "variables, names and calls in one step fail as they do alone" {
    try support.expectScripts(&.{
        .{ "(function () { try { early + 1; } catch (e) { return e.name; } let early = 1; })()", "ReferenceError" },
        .{ "(function (a) { try { return a + early; } catch (e) { return e.name; } let early = 1; })(1)", "ReferenceError" },
        .{ "(function (o) { try { return o.x; } catch (e) { return e.message; } })(null)", "Cannot read properties of null or undefined (reading 'x')" },
        .{ "(function (o) { try { o.missing(); } catch (e) { return e.name + ':' + (e.message.indexOf('missing') >= 0); } })({})", "TypeError:true" },
        .{ "(function () { let s = ''; for (const o of [{ v: 1 }, { get v() { return 'g'; } }, 'text', [1], Object.create({ v: 'p' }), new Proxy({}, { get: () => 'q' })]) s += o.v; return s; })()", "1gundefinedundefinedpq" },
        .{ "(function () { let s = ''; for (const v of [[1, 2], 'abc', { length: 9 }]) s += v.length; return s; })()", "239" },
    });
}

test "properties of literals are those that they have one by one" {
    try support.expectScripts(&.{
        .{ "JSON.stringify({ b: 1, a: 2, b: 3, 2: 'x', 1: 'y' })", "{\"1\":\"y\",\"2\":\"x\",\"b\":3,\"a\":2}" },
        .{ "var o = { get a() { return 1; }, a: 2, b: 3, get b() { return 4; } }; o.a + ',' + o.b + Object.getOwnPropertyDescriptor(o, 'b').set", "2,4undefined" },
        .{ "var o = { __proto__: { p: 1 }, ['__proto__']: 2, q: 3 }; o.p + Object.keys(o).join()", "1__proto__,q" },
        .{ "var o = { ...{ a: 1, b: 2 }, a: 3 }; Object.keys(o) + o.a", "a,b3" },
        .{ "var d = Object.getOwnPropertyDescriptor({ k: 1 }, 'k'); [d.writable, d.enumerable, d.configurable].join()", "true,true,true" },
        .{ "var s = '{'; for (var i = 0; i < 40; i++) s += 'k' + i + ':' + i + ','; var o = (0, eval)('(' + s + 'k3: 99 })'); o.k3 + ',' + o.k39 + ',' + Object.keys(o).length", "99,39,40" },
        .{ "[[1, , 3].length, [...'ab', 'c'].join(''), [[], [1]].length].join()", "3,abc,2" },
    });
}

test "a name that properties share is there for as long as one of them" {
    var vm = try Vm.init(testing.allocator, .{ .max_instructions = 1 << 40, .heap = .{ .stress = true } });
    defer vm.deinit();
    const result = try vm.eval(
        \\(function () {
        \\  const kept = [];
        \\  for (let i = 0; i < 300; i++) { const name = 'name' + i, o = {}; o[name] = i; kept.push(o, { [name]: i }, JSON.parse('{"' + name + '":' + i + '}')); }
        \\  let wrong = 0;
        \\  for (let i = 0; i < kept.length; i++) { const n = i / 3 | 0; if (Object.keys(kept[i])[0] !== 'name' + n || kept[i]['name' + n] !== n) wrong++; }
        \\  return wrong;
        \\})()
    );
    try testing.expectEqual(0, result.number);
    try testing.expect(vm.heap.collections > 10);
}

test "a name that nothing holds is forgotten when it is freed" {
    var vm = try Vm.init(testing.allocator, .{});
    defer vm.deinit();
    _ = try vm.heap.newName("nobody holds this");
    vm.collect();
    for (vm.heap.names) |name| try testing.expectEqual(null, name);
    try testing.expectEqualStrings("nobody holds this", (try vm.heap.newName("nobody holds this")).bytes);
}

test "names are made once" {
    var vm = try Vm.init(testing.allocator, .{ .heap = .{ .stress = false } });
    defer vm.deinit();
    const first = try vm.heap.newName("title");
    try testing.expectEqual(first, try vm.heap.newName("title"));
    try testing.expectEqual(first.bytes.ptr, (try vm.heap.keepName("title")).ptr);
    // Bytes that are not text have become other ones.
    try testing.expectEqualStrings("a\u{FFFD}", (try vm.heap.newName("a\xff")).bytes);
    try testing.expectEqualStrings("a\u{FFFD}", (try vm.heap.newName("a\xff")).bytes);
}

test "often used sequences are marked, and the instructions behind them stay" {
    var vm = try Vm.init(testing.allocator, .{});
    defer vm.deinit();
    const f = (try vm.eval("(function (a, o) { while (a < 9) a = (a * 2 + a) % 7; return o.name + o.find(a); })")).function;
    const code = vm.chunks.items[f.chunk_index].code;
    var marked: usize = 0;
    for (code, 0..) |inst, i| {
        if (inst.op == inst.op.first()) continue;
        marked += 1;
        const rest: []const bytecode.OpCode = switch (inst.op) {
            .local_const => &.{.push_const},
            .local_local => &.{.get_local},
            .local_named, .method_named => &.{ .push_const, .get_prop },
            .named => &.{.get_prop},
            else => &.{std.meta.stringToEnum(bytecode.OpCode, @tagName(inst.op)["const_".len..]).?},
        };
        for (rest, code[i + 1 ..][0..rest.len]) |want, next| try testing.expectEqual(want, next.op.first());
    }
    try testing.expect(marked >= 5);
}
