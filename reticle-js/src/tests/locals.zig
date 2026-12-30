//! Variables in slots of the operand stack, and the loop that runs plain instructions.

const std = @import("std");
const bytecode = @import("../bytecode.zig");
const support = @import("support.zig");
const vm_mod = @import("../vm.zig");

const gpa = testing.allocator;
const testing = std.testing;
const Vm = vm_mod.Vm;

const cases = [_]support.Case{
    // Before the definition, and constants.
    .{ "(function () { try { x; } catch (e) { return e.name; } let x = 1; })()", "ReferenceError" },
    .{ "(function () { try { x = 2; } catch (e) { return e.name; } let x = 1; })()", "ReferenceError" },
    .{ "(function () { try { typeof x; } catch (e) { return e.name; } let x = 1; })()", "ReferenceError" },
    .{ "(function () { try { x = 2; } catch (e) { return e.name; } const x = 1; })()", "ReferenceError" },
    .{ "(function () { const x = 1; try { x = 2; } catch (e) { return e.name + x; } })()", "TypeError1" },
    .{ "(function () { const x = 1; try { x++; } catch (e) { return e.name + x; } })()", "TypeError1" },
    .{ "(function () { var s = ''; for (let i = 0; i < 3; i++) { try { s += y; } catch (e) { s += e.name[0]; } let y = i; s += y; } return s; })()", "R0R1R2" },
    .{ "(function () { let x; return String(x); })()", "undefined" },
    .{ "(function (a = b, b) { return a; }).name === '' && t(function () { (function (a = b, b) {})(); })", "ReferenceError" },
    // Names that mean different variables at different places.
    .{ "(function () { let x = 1; { let x = 2; { let x = 3; x++; } x++; } return x; })()", "1" },
    .{ "(function (x) { var x; return x; })(5)", "5" },
    .{ "(function (x) { { let x = 1; } { const y = 2; x += y; } return x; })(5)", "7" },
    .{ "var g = 'out'; (function () { var s = g; { let g = 'in'; s += g; } return s + g; })()", "outinout" },
    .{ "(function () { return x; var x = 1; })() === undefined", "true" },
    .{ "(function () { try { throw 1; } catch (e) { var e = 2; } return String(e); })()", "undefined" },
    .{ "(function () { let a = 1; switch (a) { case 0: let b = 1; case 1: try { b; } catch (e) { return e.name; } } })()", "ReferenceError" },
    .{ "(function f() { f = 1; return typeof f; })()", "function" },
    .{ "(function () { var x = 1; return delete x; })() + typeof x", "falseundefined" },
    .{ "(function (undefined) { return undefined; })(3)", "3" },
    // Closures see the variables they are made for.
    .{ "(function () { var fs = []; for (let i = 0; i < 3; i++) fs.push(() => i); return fs.map(f => f()).join(); })()", "0,1,2" },
    .{ "(function () { let n = 0; const inc = () => ++n; inc(); inc(); let own = n; own++; return n + ',' + own; })()", "2,3" },
    .{ "(function (a, b) { arguments[0] = 9; return [a, b, arguments.length].join(); })(1, 2, 3)", "1,2,3" },
    .{ "(function (a, ...rest) { rest.push(a); return rest.join(); })(1, 2, 3)", "2,3,1" },
    .{ "(function (...rest) { return rest.length; })()", "0" },
    .{ "(function (a, { b, c: [d] }, e = a + b) { return [a, b, d, e].join(); })(1, { b: 2, c: [3] })", "1,2,3,3" },
    .{ "(function () { return (() => { let own = 1; return this.v + own; })(); }).call({ v: 1 })", "2" },
    .{ "class A { constructor(a) { let twice = a * 2; this.a = twice; } } class B extends A {} new B(2).a", "4" },
    .{ "class C { x = 1; y = (() => { let z = this.x; return z + 1; })(); } new C().y", "2" },
    .{ "(function () { let a = [1, 2, 3], s = 0; for (const v of a) { let w = v; s += w; } for (const k in a) { let w = +k; s += w; } return s; })()", "9" },
    // Suspended functions keep theirs.
    .{ "[...(function* (n) { for (let i = 0; i < n; i++) { let sent = i * 2; yield sent; } })(3)].join()", "0,2,4" },
    .{ "var it = (function* () { let a = yield 1; const b = yield a; try { c; } catch (e) { yield e.name; } let c = 1; return a + b; })(); [it.next().value, it.next(2).value, it.next(3).value, it.next().value].join()", "1,2,ReferenceError,5" },
    .{ "(function () { let r = 0; try { let x = 1; try { throw x; } finally { r += x; } } catch (e) { let y = e; r += y; } return r; })()", "2" },
    // What the plain instructions make of other operands.
    .{ "(function (a, b) { return [a + b, a - b, a * b, a % b, a < b, a == b, a & b, a << b, -a, ~a, !a].join(); })('7', 2)", "72,5,14,1,false,false,2,28,-7,-8,false" },
    .{ "(function (a) { return [a | 0, a >>> 0, a >> 1, a % 1000].join(); })(1e20)", "1661992960,1661992960,830996480,0" },
    .{ "(function (a, b) { return [1 / (a % b), 1 / (-a % b), 5.5 % 2, -7 % 4, 7 % 0, 7 % Infinity].join(); })(4, 2)", "Infinity,-Infinity,1.5,-3,NaN,7" },
    .{ "(function (n, u, z) { return [n == u, n === u, n == z, NaN == NaN, NaN != NaN, u == u].join(); })(null, undefined, 0)", "true,false,false,false,true,true" },
    .{ "(function () { let s = Symbol.iterator; let t = s; return t === Symbol.iterator && typeof t; })()", "symbol" },
    .{ "(function (n) { return n++ + n; })(1n)", "3" },
    .{ "(function (a, b, c, d) { a++; --b; c++; d--; return [a, b, typeof a, c, d].join(); })(1n, '5', {}, null)", "2,4,bigint,NaN,-1" },
    .{ "(function () { try { x++; } catch (e) { return e.name; } let x = 1; })()", "ReferenceError" },
    .{ "(function () { let s = 0; for (let i = 5; i--;) s += i; for (let i = 0; i < 3; ++i) s++; return s; })()", "13" },
    .{ "(function () { let a = [1, , 3]; a[1] = a[1] === undefined ? 5 : 6; return a.join() + (1 in a); })()", "1,5,3true" },
    .{ "(function () { 'use strict'; let a = Object.freeze([1]); try { a[0] = 2; } catch (e) { return e.name + a[0]; } })()", "TypeError1" },
    .{ "(function () { let a = new Uint8Array(2); a[0] = 300; a[5] = 1; a[1] += 2.7; return [a[0], a[1], a[5], a.length].join(); })()", "44,2,,2" },
    .{ "(function () { let a = [1]; a[3] = 4; return a.length + ',' + a[2]; })()", "4,undefined" },
};

test "a variable means the same in a slot as in an environment" {
    try support.expectAll(&cases);
}

test "variables and arguments on the stack are kept while everything else is freed" {
    var vm = try Vm.init(gpa, .{ .max_instructions = 5_000_000, .heap = .{ .stress = true } });
    defer vm.deinit();
    for ([_][2][]const u8{
        .{ "function make(i) { let o = { i }; for (let k = 0; k < 3; k++) ({ k }); return o; } (function () { let a = make(1), b = make(2); for (let i = 0; i < 9; i++) make(i); return a.i + b.i; })()", "3" },
        .{ "(function (a, b, ...c) { for (let i = 0; i < 9; i++) ({ i }); return a.x + b.x + c[0].x; })({ x: 1 }, { x: 2 }, { x: 3 })", "6" },
        .{ "(function (a, b = (() => { for (let i = 0; i < 9; i++) ({ i }); return 1; })(), c) { return a.x + b + c.x; })({ x: 1 }, undefined, { x: 3 })", "5" },
        .{ "(function (a, b = (() => { for (let i = 0; i < 9; i++) ({ i }); return 1; })(), ...c) { return c[17].x; })(...[...Array(20).keys()].map(x => x === 1 ? undefined : { x }))", "19" },
        .{ "[{ x: 1 }, { x: 2 }].map(function (v) { let w = v; for (let i = 0; i < 9; i++) ({ i }); return w.x; }).join()", "1,2" },
        .{ "[...(function* (a) { let b = { x: 2 }; yield a.x; for (let i = 0; i < 9; i++) ({ i }); yield b.x; })({ x: 1 })].join()", "1,2" },
    }) |case| try testing.expectEqualStrings(case[1], try support.scriptText(&vm, case[0]));
}

test "a function does not lose its arguments when the array they came from changes" {
    var vm = try Vm.init(gpa, .{});
    defer vm.deinit();
    _ = try vm.eval("var from = [undefined, undefined, 'kept']; function f(a = (from.length = 0, 1), b = from.push(...Array(200).fill('lost')), c) { return c; }");
    const from = (try vm.getGlobal("from")).?.array;
    const got = try vm.callValue((try vm.getGlobal("f")).?, .undefined, from.items.items);
    try testing.expectEqualStrings("kept", got.string.bytes);
}

test "arguments too many for the stack are kept while everything else is freed" {
    var vm = try Vm.init(gpa, .{ .heap = .{ .stress = true } });
    defer vm.deinit();
    const source =
        \\function free() { for (let i = 0; i < 9; i++) ({ i }); return 5; }
        \\(function (a = free(), b) { return a + b.x; })(undefined, { x: 2 }, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18)
    ;
    try testing.expectEqual(7, (try vm.eval(source)).number);
}

/// The code of the function that `source` evaluates to.
fn codeOf(vm: *Vm, source: []const u8) !bytecode.Chunk {
    return vm.chunks.items[(try vm.eval(source)).function.chunk_index];
}

fn count(chunk: bytecode.Chunk, op: bytecode.OpCode) usize {
    var n: usize = 0;
    for (chunk.code) |inst| n += @intFromBool(inst.op.first() == op);
    return n;
}

test "only variables that nothing else can see get slots" {
    var vm = try Vm.init(gpa, .{});
    defer vm.deinit();
    const plain = try codeOf(&vm, "(function (a, b) { let c = a + b; for (let i = 0; i < 3; i++) { const d = i; c += d; } return c; })");
    try testing.expectEqual(0, count(plain, .get_var) + count(plain, .push_env) + count(plain, .clone_env));
    try testing.expectEqual(bytecode.Needs{ .args = false, .this = false, .env = false }, plain.needs);
    const captured = try codeOf(&vm, "(function (a) { let b = a; return () => b; })");
    try testing.expectEqual(1, count(captured, .get_local));
    try testing.expect(captured.needs.env and !captured.needs.args);
    // Evaluated code can name every variable.
    const open = try codeOf(&vm, "(function (a) { return eval('a'); })");
    try testing.expectEqual(0, count(open, .reserve_locals));
    // More than there is room for stay where they were.
    var source: std.ArrayListUnmanaged(u8) = .empty;
    defer source.deinit(gpa);
    try source.appendSlice(gpa, "(function () { let s = 0;");
    for (0..100) |i| try source.print(gpa, "let v{d} = {d}; s += v{d};", .{ i, i, i });
    try source.appendSlice(gpa, "return s; })");
    try testing.expect(count(try codeOf(&vm, source.items), .get_var) > 0);
    const f = try vm.eval(source.items);
    try testing.expectEqual(4950, (try vm.callValue(f, .undefined, &.{})).number);
}

test "a budget ends at the same instruction whichever loop runs it" {
    const source = "(function () { let s = 0; for (let i = 0; i < 20000; i++) { s = (s * 3 + i) | 0; if (i % 7 === 0) s += [i].length; } return s; })()";
    var vm = try Vm.init(gpa, .{});
    defer vm.deinit();
    const expected = (try vm.eval(source)).number;
    // What is over at the end does not make up an instruction.
    const needed = vm.instruction_count + 1;
    for ([_]usize{ 0, 1, 2, 3, 50, 501 }) |less| {
        var short = try Vm.init(gpa, .{ .max_instructions = needed - less, .min_instructions = 1 });
        defer short.deinit();
        errdefer std.debug.print("{d} less than {d}: {d}\n", .{ less, needed, short.instruction_count });
        if (less == 0) {
            try testing.expectEqual(expected, (try short.eval(source)).number);
        } else {
            try testing.expectError(error.InstructionLimitExceeded, short.eval(source));
            try testing.expectEqual(needed - less, short.instruction_count);
        }
    }
}

test "deep calls with many variables and arguments end with an error and leave the stack as it was" {
    var vm = try Vm.init(gpa, .{});
    defer vm.deinit();
    var source: std.ArrayListUnmanaged(u8) = .empty;
    defer source.deinit(gpa);
    try source.appendSlice(gpa, "function deep(a, b, c, d, e, f, g, h) { let s = 0;");
    for (0..60) |i| try source.print(gpa, "let v{d} = s; s += v{d};", .{ i, i });
    try source.appendSlice(gpa, "return a ? [1].map(() => deep(a - 1, b, c, d, e, f, g, h))[0] : 'end'; } deep(18, 1, 2, 3, 4, 5, 6, 7)");
    try testing.expectEqualStrings("end", (try vm.eval(source.items)).string.bytes);
    try testing.expectError(error.JsException, vm.eval("deep(20000, 1, 2, 3, 4, 5, 6, 7)"));
    try testing.expectEqual(0, vm.stack.items.len);
    vm.thrown = null;
    vm.resetInstructionCount();
    vm.stack.capacity = 4096;
    defer vm.stack.capacity = vm.limits.max_stack_size;
    source.clearRetainingCapacity();
    try source.appendSlice(gpa, "deep(0");
    for (0..5000) |_| try source.appendSlice(gpa, ", 0");
    try source.append(gpa, ')');
    try testing.expectError(error.JsException, vm.eval(source.items));
    try testing.expectEqualStrings("RangeError", vm.thrown.?.err.name);
    try testing.expectEqual(0, vm.stack.items.len);
    try testing.expectEqualStrings("end", (try vm.eval("deep(3)")).string.bytes);
}

test "long expression spines compile iteratively or throw RangeError" {
    var vm = try Vm.init(gpa, .{ .max_instructions = 50_000_000 });
    defer vm.deinit();
    vm.realm.code_policy = .always;
    for ([_][]const u8{
        "eval('0' + '+0'.repeat(400000))",
        "eval('1' + '**1'.repeat(20000))",
        "eval('x' + '.a'.repeat(90000) + '=1')",
        "eval('x' + '``'.repeat(30000))",
    }) |source| {
        try testing.expectError(error.JsException, vm.eval(source));
        try testing.expectEqualStrings("RangeError", vm.thrown.?.err.name);
        vm.thrown = null;
    }
    try testing.expectEqual(12001, (try vm.eval("eval('1' + '+1'.repeat(12000))")).number);
    try testing.expectEqual(1, (try vm.eval("eval('1' + '||0'.repeat(12000))")).number);
    try testing.expectEqual(true, (try vm.eval("eval('null?' + '.a'.repeat(12000)) === undefined")).bool_val);
    try testing.expectEqual(7, (try vm.eval("function f(){return f} f.x = 7; eval('f' + '()'.repeat(12000) + '.x')")).number);
    try testing.expectEqual(0, vm.stack.items.len);
}

test "capture analysis can start after straight functions are finished" {
    try support.expectScripts(&.{
        .{ "function leaf(a){let b=a+1;return b*2} function outer(a){return ()=>a} leaf(3)+outer(5)()", "13" },
        .{ "function f(a){let x=a+1;const y=x+1;return x*y} f(2)", "12" },
        .{ "function f(){let x=y;let y=2;return x} try{f()}catch(e){e.name}", "ReferenceError" },
    });
}

test "suspension and resumption agree with forced generic dispatch" {
    const mode = @import("../vm/budget.zig").Testing;
    defer mode.generic = false;
    const evaluate = @import("../jit/evaluate.zig");
    evaluate.Testing.segments = 0;
    const cases_sync = [_]support.Case{
        .{ "var seen=0;function* g(){let x=0;for(let i=0;i<30;i++)x+=i;x+=yield x;return x}var it=g();seen=it.next().value+it.next(7).value", "877" },
        .{ "var seen=0;async function f(){let x=0;for(let i=0;i<30;i++)x+=i;seen=x+await 7}f()", "442" },
        .{ "var seen=0;async function* g(){let x=0;for(let i=0;i<30;i++)x+=i;x+=yield await x;return x}var it=g();it.next().then(r=>{seen=r.value;return it.next(7)}).then(r=>seen+=r.value)", "877" },
        .{ "var seen=0;async function* g(){try{yield 2}catch(x){yield x+1}}var it=g();it.next().then(()=>it.throw(11)).then(r=>seen=r.value)", "12" },
    };
    for (cases_sync) |case| {
        for ([_]bool{ true, false }) |generic| {
            mode.generic = generic;
            var vm = try Vm.init(gpa, .{});
            defer vm.deinit();
            _ = try vm.eval(case[0]);
            try vm.drainMicrotasks();
            try testing.expectEqualStrings(case[1], try support.scriptText(&vm, "seen"));
            try testing.expectEqual(0, vm.stack.items.len);
            try testing.expect(vm.thrown == null and vm.frames == null);
        }
    }
    // Such loops stay where they can be left at every instruction.
    try testing.expectEqual(0, evaluate.Testing.segments);
}
