//! The strings that code has as constants: one for each place, for as long as the code is there.

const std = @import("std");
const js = @import("../root.zig");

const testing = std.testing;
const gpa = testing.allocator;
const JsString = js.value.JsString;
const Vm = js.vm.Vm;

fn start(heap: js.value.HeapLimits) !Vm {
    var vm = try Vm.init(gpa, .{ .max_instructions = 5_000_000, .heap = heap });
    errdefer vm.deinit();
    vm.realm.code_policy = .always;
    return vm;
}

fn stringOf(vm: *Vm, source: []const u8) !*JsString {
    return (try vm.eval(source)).string;
}

fn expectText(vm: *Vm, source: []const u8, expected: []const u8) !void {
    try testing.expectEqualStrings(expected, (try stringOf(vm, source)).bytes);
}

test "a constant has one string, and no two of them share one" {
    var vm = try start(.{ .stress = true });
    defer vm.deinit();
    _ = try vm.eval("function f() { return 'some text'; } function g() { return 'some text'; }" ++
        "const viaEval = eval('() => \"some text\"'), viaFunction = Function('return \"some text\"');");
    var seen: [4]*JsString = undefined;
    for ([_][]const u8{ "f()", "g()", "viaEval()", "viaFunction()" }, &seen, 0..) |call, *own, i| {
        own.* = try stringOf(&vm, call);
        try testing.expectEqual(own.*, try stringOf(&vm, call));
        try testing.expectEqualStrings("some text", own.*.bytes);
        for (seen[0..i]) |other| try testing.expect(own.* != other);
    }
}

test "a string goes with the code that has it, unless script holds it" {
    var vm = try start(.{ .stress = false });
    defer vm.deinit();
    _ = try vm.eval("var stays = () => 'of code that stays', held; stays();");
    const source = "(() => { 'first'.length; held = 'held by the page'; const o = { ['a key']: `a ${'part'} of it` }; return o['a key'].length; })()";
    _ = try vm.eval(source);
    vm.last_result = .undefined;
    vm.collect();
    const objects = vm.heap.object_count;
    const bytes = vm.heap.cells.used_bytes;
    const units = vm.units.list.items.len;
    for (0..20) |_| _ = try vm.eval(source);
    try testing.expect(vm.heap.object_count > objects);
    vm.last_result = .undefined;
    vm.collect();
    try testing.expectEqual(objects, vm.heap.object_count);
    try testing.expectEqual(bytes, vm.heap.cells.used_bytes);
    try testing.expectEqual(units, vm.units.list.items.len);
    try expectText(&vm, "for (let i = 0; i < 50; i++) eval(`'other ${i}'`); held + stays()", "held by the pageof code that stays");
}

test "the strings of running, waiting and nested code stay" {
    var vm = try start(.{ .stress = true });
    defer vm.deinit();
    for ([_][2][]const u8{
        .{ "const mk = v => { for (let i = 0; i < 3; i++) ({ i }); return v; }; let r = ''; for (let i = 0; i < 4; i++) { r += mk('a part') + mk('; '); } r", "a part; a part; a part; a part; " },
        .{ "function* g() { for (let i = 0; i < 2; i++) { yield 'from g' + mk(i); } } const it = g(); let all = ''; for (const v of it) { mk(0); all += v; } all", "from g0from g1" },
        .{ "const held = []; for (let i = 0; i < 9; i++) { held.push(eval(`mk('piece ${i}')`)); Function('mk(0); return \"other text\"')(); } held.join()", "piece 0,piece 1,piece 2,piece 3,piece 4,piece 5,piece 6,piece 7,piece 8" },
        .{ "const m = new Map(); for (let i = 0; i < 3; i++) { m.set('the key', i); mk(0); } m.size + ' ' + m.get('the ' + 'key')", "1 2" },
        .{ "const o = {}; for (const k of ['one', 'two', 'one']) { o['p ' + k] = 'value'; mk(0); } Object.keys(o).join() + o['p one']", "p one,p twovalue" },
        .{ "let later = ''; (async () => { for (let i = 0; i < 3; i++) { await mk(null); later += 'after '; } })(); 'begun'", "begun" },
    }) |case| {
        try expectText(&vm, case[0], case[1]);
        try vm.drainMicrotasks();
    }
    try expectText(&vm, "later", "after after after ");
}

test "script finds the text of a constant as it was, however often it is used" {
    var vm = try start(.{ .stress = true });
    defer vm.deinit();
    try expectText(&vm,
        \\let seen = '';
        \\for (let i = 0; i < 3; i++) {
        \\  const high = 'x\ud83d', low = '\ude00y', both = high + low, wide = 'é€\u{1f600}';
        \\  let grown = 'grown'; grown += i;
        \\  seen += [high.length, high.charCodeAt(1).toString(16), low.isWellFormed(), both === 'x\u{1f600}y', wide.charCodeAt(3).toString(16), wide.length, grown].join() + ';';
        \\}
        \\seen
    , "2,d83d,false,true,de00,4,grown0;2,d83d,false,true,de00,4,grown1;2,d83d,false,true,de00,4,grown2;");
    try expectText(&vm,
        \\const tag = (s) => s, places = [];
        \\for (let i = 0; i < 2; i++) places.push(tag`same`, tag`same`);
        \\[places[0] === places[2], places[0] === places[1], 1n + 2n, 0.5, -0 === 0, typeof 'same'].join()
    , "true,false,3,0.5,true,string");
}

test "very many constants end at the limits, and what they took comes back" {
    var source: std.Io.Writer.Allocating = .init(gpa);
    defer source.deinit();
    try source.writer.writeAll("(() => { let n = 0;");
    for (0..5000) |i| try source.writer.print("n += 'constant {d}'.length;", .{i});
    try source.writer.writeAll("return String(n); })()");
    var vm = try start(.{ .stress = false, .max_heap_objects = 15_000 });
    defer vm.deinit();
    try expectText(&vm, source.written(), "63890");
    // Two constants a line, so there is no room for those of two rounds.
    for (0..4) |_| try expectText(&vm, source.written(), "63890");

    var small = try start(.{ .stress = false, .max_heap_objects = 4000 });
    defer small.deinit();
    for (0..2) |_| try testing.expectError(error.HeapLimitExceeded, small.eval(source.written()));
    try expectText(&small, "let last = ''; for (let i = 0; i < 9000; i++) last = 'room ' + i; last", "room 8999");
}
