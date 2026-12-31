//! Texts that are put together in one step are those that `+` makes one after the other, and script
//! that converts an object to one runs when it does there.

const std = @import("std");
const bytecode = @import("../bytecode.zig");
const numbers = @import("../numbers.zig");
const support = @import("support.zig");
const vm_mod = @import("../vm.zig");

const testing = std.testing;
const Vm = vm_mod.Vm;

/// `o(n)` notes when it is evaluated and what it is converted for.
const helper =
    \\var log = [];
    \\function v(n) { log.push('v' + n); return n; }
    \\function o(n) { log.push('o' + n); return { [Symbol.toPrimitive](hint) { log.push(hint + n); return n; } }; }
    \\function p(n) { log.push('p' + n); return { valueOf() { log.push('valueOf' + n); return n; }, toString() { log.push('toString' + n); return 's' + n; } }; }
    \\function t(f) { try { return f(); } catch (e) { return e.name || e; } }
    \\
;

test "every kind of value becomes the same text" {
    try support.expectScripts(&.{
        .{ "var x = 1; 'a' + x + true + null + undefined + 1.5 + -0 + NaN + 10n + 'b' + 1e21 + 1e-7 + -Infinity", "a1truenullundefined1.50NaN10b1e+211e-7-Infinity" },
        .{ "var x = 1; `${x}${true}${null}${undefined}${1.5}${-0}${10n}`", "1truenullundefined1.5010" },
        .{ "var a = [1, [2, 3]], f = { toString: () => 'f' }; 'x' + a + f + {} + `${a}${f}${{}}`", "x1,2,3f[object Object]1,2,3f[object Object]" },
        .{ "var x = 5; [typeof ('' + x), '' + x, x + '', `${x}`, `${''}` === '', '' + '' === '', `a${''}` + ''].join()", "string,5,5,5,true,true,a" },
        .{ "var a = 1, b = 2; [a + b + 'x', 'x' + a + b, a + (b + 'x'), a + b + 'x' + a + b, 'x' + (a + b)].join()", "3x,x12,12x,3x12,x3" },
        .{ "var a = 3; ['x' + a * 2, 'x' + a - 1, '1' + a - 1, 'x' + a == 'x3', 'a' + a < 'b' + a, 'x' + a && 'y', typeof a + a].join()", "x6,NaN,12,true,true,y,number3" },
        .{ "var s = 'x'; s += 1 + 'y'; s += `${s}`; s", "x1yx1y" },
        .{ "`a${`b${1}c${`d${2}`}`}e`", "ab1cd2e" },
        .{ "(function (a, b) { return a + ':' + b; })(1, 2) + ((a, b) => `${a}-${b}`)(3)", "1:23-undefined" },
    });
}

test "a conversion runs before the next operand is evaluated" {
    try support.expectScripts(&.{
        .{ helper ++ "[('x' + o(1) + o(2) + v(3)), ...log].join()", "x123,o1,default1,o2,default2,v3" },
        .{ helper ++ "[(o(1) + 'x' + o(2)), ...log].join()", "1x2,o1,default1,o2,default2" },
        // Both operands come before either is converted.
        .{ helper ++ "[(o(1) + o(2) + 'x' + o(3)), ...log].join()", "3x3,o1,o2,default1,default2,o3,default3" },
        .{ helper ++ "[(o(1) + `x${o(2)}`), ...log].join()", "1x2,o1,o2,string2,default1" },
        .{ helper ++ "[(o(1) + ('x' + o(2))), ...log].join()", "1x2,o1,o2,default2,default1" },
        .{ helper ++ "[`${o(1)}-${v(2)}${o(3)}`, ...log].join()", "1-23,o1,string1,v2,o3,string3" },
        .{ helper ++ "['x' + p(1) + p(2), `${p(3)}${p(4)}`, ...log].join()", "x12,s3s4,p1,valueOf1,p2,valueOf2,p3,toString3,p4,toString4" },
        // What was converted stays what it was.
        .{ "var n = 1, c = { toString: () => 'c' + n }; `${c}${n = 2}${c}` + ('' + c + (n = 3) + c)", "c12c2c23c3" },
        .{ "var a = [1]; `${a}${a.push(2)}${a}`", "121,2" },
        .{ "'x' + { valueOf: () => ({}), toString: () => 'ts' } + { valueOf: null, toString: () => 7 } + new Date(NaN)", "xts7Invalid Date" },
    });
}

test "a conversion that fails ends it there" {
    try support.expectScripts(&.{
        .{ helper ++ "[t(() => 'x' + Symbol() + v(1)), t(() => Symbol() + 'x' + v(2)), t(() => `${Symbol()}${v(3)}`), log.length].join()", "TypeError,TypeError,TypeError,0" },
        .{ helper ++ "[t(() => 'x' + v(1) + { [Symbol.toPrimitive]() { throw 'thrown'; } } + v(2)), ...log].join()", "thrown,v1" },
        .{ helper ++ "[t(() => 'x' + { [Symbol.toPrimitive]: () => ({}) } + v(1)), t(() => 'x' + { [Symbol.toPrimitive]: 1 }), t(() => `${Object.create(null)}`), t(() => 'x' + { [Symbol.toPrimitive]: () => Symbol() }), log.length].join()", "TypeError,TypeError,TypeError,TypeError,0" },
        .{ "var m; try { 'x' + Symbol('q'); } catch (e) { m = e.message; } try { `${Symbol('q')}`; } catch (e) { m === e.message && m; }", "Cannot convert a Symbol value to a string" },
        .{ "(function () { let s = 'a'; for (let i = 0; i < 3; i++) { try { s = s + 'b' + (i === 1 ? Symbol() : i) + 'c'; } catch (e) { s += '!'; } } return s; })()", "ab0c!b2c" },
        .{ "var it = (function* () { return 'a' + (yield 1) + 'b' + (yield 2) + `${yield 3}!`; })(); it.next(); it.next('x'); it.next({ toString: () => 'y' }); it.next(5).value", "axby5!" },
    });
}

test "halves of a pair that meet become one character" {
    try support.expectScripts(&.{
        .{ "var h = '\\ud83d', l = '\\ude00'; var s = 'a' + h + l + 'b', u = `${h}${l}`, w = '' + h + '' + l; [s === 'a\\u{1f600}b', s.length, u === '\\u{1f600}', u.length, w === u, (h + 'x' + l).length].join()", "true,4,true,2,true,3" },
        .{ "var h = '\\ud83d', l = '\\ude00'; (l + 'x' + h).length + (h + '' + h + l).charCodeAt(1).toString(16) + encodeURIComponent('é' + h + l)", "3d83d%C3%A9%F0%9F%98%80" },
        .{ "var k = '\\ud55c', n = 1; ('a' + k + n + k).length + (k + 'é' + n)", "4\u{d55c}é1" },
    });
}

test "long texts go on where they are, also with more than one piece" {
    var vm = try Vm.init(testing.allocator, .{ .max_instructions = 50_000_000 });
    defer vm.deinit();
    try testing.expectEqualStrings("0", try support.scriptText(&vm,
        \\(function () {
        \\  let s = '', parts = [], wrong = 0;
        \\  for (let i = 0; i < 3000; i++) { s = s + 'n' + i + ';' + (i % 7 ? '' : 'é'); parts.push('n', i, ';', i % 7 ? '' : 'é'); }
        \\  if (s !== parts.join('')) wrong++;
        \\  // Both go on from the same text, and neither changes the other.
        \\  const a = s + 'a' + 1, b = s + 'b' + 2, c = a + 'c' + 3;
        \\  if (a !== parts.join('') + 'a1' || b !== parts.join('') + 'b2' || c !== parts.join('') + 'a1c3') wrong++;
        \\  if (s + '|' + s !== [s, s].join('|')) wrong++;
        \\  return String(wrong);
        \\})()
    ));
    // Adding to a text takes no copies of all of it.
    const grown = vm.heap.string_bytes;
    _ = try vm.eval("(function () { let s = 'x'.repeat(2000); for (let i = 0; i < 1000; i++) s = s + 'y' + 1 + 'z'; return s.length; })()");
    try testing.expect(vm.heap.string_bytes - grown < 64 * 1024);
}

test "more pieces than one step takes" {
    var vm = try Vm.init(testing.allocator, .{ .max_instructions = 50_000_000 });
    defer vm.deinit();
    var source: std.ArrayListUnmanaged(u8) = .empty;
    defer source.deinit(testing.allocator);
    for ([_]usize{ 1, 2, 7, 8, 9, 15, 16, 17, 31, 32, 33, 300 }) |n| {
        source.clearRetainingCapacity();
        try source.appendSlice(testing.allocator, "(function (x) { const added = ''");
        for (0..n) |i| try source.print(testing.allocator, " + x + '{d},'", .{i});
        try source.appendSlice(testing.allocator, ", filled = `");
        for (0..n) |i| try source.print(testing.allocator, "${{x}}{d},", .{i});
        try source.print(testing.allocator, "`; let s = ''; for (let i = 0; i < {d}; i++) s = [s, x, i, ','].join(''); return s === added && s === filled; }})('v')", .{n});
        errdefer std.debug.print("{d} pieces\n", .{n});
        try testing.expect((try vm.eval(source.items)).bool_val);
    }
}

test "pieces are kept while everything else is freed" {
    var vm = try Vm.init(testing.allocator, .{ .max_instructions = 1 << 40, .heap = .{ .stress = true } });
    defer vm.deinit();
    try testing.expectEqualStrings("0", try support.scriptText(&vm,
        \\(function () {
        \\  function churn(v) { for (let i = 0; i < 5; i++) ({ i }); return ['some text ' + v].join(); }
        \\  let wrong = 0;
        \\  for (let i = 0; i < 200; i++) {
        \\    const s = churn(i) + '|' + churn(i + 1) + i + `${churn('t')}${churn('u')}`;
        \\    if (s !== ['some text ', i, '|some text ', i + 1, i, 'some text tsome text u'].join('')) wrong++;
        \\  }
        \\  return String(wrong);
        \\})()
    ));
    try testing.expect(vm.heap.collections > 10);
}

test "a piece that may begin with half of a pair does not make the others cost more" {
    // Converting `n` twice would take more instructions than there are.
    try support.expectScripts(&.{
        .{ "let n = 1n << 4000n; for (let i = 0; i < 25; i++) { '' + n + '\\uD55C' } 'done'", "done" },
        .{ "let n = 1n << 4000n; for (let i = 0; i < 25; i++) { `${n}${'\\uDC00'}` } 'done'", "done" },
        .{ "var e = '', h = '\\uD83D', l = '\\uDE00'; [e + 1n + l === '1' + l, `${h}${e}${l}` === '\\u{1F600}', (h + 2n + l).length, e + l + 3 === l + '3'].join()", "true,true,3,true" },
    });
}

test "a text over the limit is refused" {
    var vm = try Vm.init(testing.allocator, .{ .heap = .{ .max_string_bytes = 1 << 20 } });
    defer vm.deinit();
    try testing.expectError(error.StringLimitExceeded, vm.eval("var s = 'x'.repeat(400000); s + '-' + s + '-' + s"));
    try testing.expectEqual(0, vm.stack.items.len);
}

test "only sums that are known to be text take one instruction" {
    var vm = try Vm.init(testing.allocator, .{});
    defer vm.deinit();
    for ([_]struct { []const u8, [3]usize }{
        .{ "((a, b) => 'x' + a + 'y' + b)", .{ 1, 2, 0 } },
        .{ "((a, b) => a + ', ' + b)", .{ 1, 2, 0 } },
        .{ "((a, b) => a + b + 'x')", .{ 1, 1, 1 } },
        .{ "((a, b) => a + b + 1)", .{ 0, 0, 2 } },
        .{ "((a, b) => `<${a}>${b}`)", .{ 1, 2, 0 } },
        .{ "(a => a + `${a}`)", .{ 1, 1, 1 } },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        const code = vm.chunks.items[(try vm.eval(case[0])).function.chunk_index].code;
        var found: [3]usize = @splat(0);
        for (code) |inst| for ([_]bytecode.OpCode{ .concat, .to_piece, .add }, &found) |op, *n| {
            n.* += @intFromBool(inst.op == op or (op == .add and inst.op == .const_add));
        };
        // `const_add` leaves the `add` behind it.
        for (code) |inst| found[2] -= @intFromBool(inst.op == .const_add);
        try testing.expectEqual(case[1], found);
    }
}

test "the longest texts of numbers fit" {
    var buf: [numbers.max_len]u8 = undefined;
    for ([_]struct { f64, []const u8 }{
        .{ -1.2345678901234567e-6, "-0.0000012345678901234567" },
        .{ -1.2345678901234568e-300, "-1.2345678901234568e-300" },
        .{ -123456789012345683968, "-123456789012345680000" },
        .{ -999999999999999, "-999999999999999" },
        .{ -1.2345678901234567, "-1.2345678901234567" },
        .{ 5e-324, "5e-324" },
        .{ 1.7976931348623157e308, "1.7976931348623157e+308" },
        .{ 1e21, "1e+21" },
    }) |case| try testing.expectEqualStrings(case[1], numbers.format(&buf, case[0]));
}
