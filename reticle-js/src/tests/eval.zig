//! Code from strings: `eval`, `Function`, their scopes, and the embedder's say in it.

const std = @import("std");
const support = @import("support.zig");
const vm_mod = @import("../vm.zig");

const expectAll = support.expectScripts;
const testing = std.testing;
const textOf = support.scriptText;
const Vm = vm_mod.Vm;

/// Declares `t(f)`, which names what `f` throws.
const helpers = "function t(f) { try { f(); } catch (e) { return e.name; } return 'none'; }\n";

test "evaluated code and with statements meet built-ins that were not made" {
    try expectAll(&.{
        .{ "(0, eval)('function Date() { return 1; }'); Date()", "1" },
        .{ "(0, eval)('var Date = 2'); Date", "2" },
        .{ "(0, eval)('var Date'); typeof Date", "function" },
        .{ "eval('typeof Date + Date.name')", "functionDate" },
        .{ "with ({}) { typeof Date + Date.name }", "functionDate" },
        .{ "with ({ Date: 3 }) { Date }", "3" },
        .{ "with ({}) { Date = 4; } Date", "4" },
        .{ "with (Temporal) { Instant === Temporal.Instant }", "true" },
        .{ "Function('return typeof Temporal.PlainDate')()", "function" },
    });
}

test "direct eval sees and changes the variables around it" {
    try expectAll(&.{
        .{ "function f(a) { let b = 2; { const c = 3; return eval('a + b + c'); } } f(1)", "6" },
        .{ "function f() { let x = 1; eval('x = 5'); return x; } f()", "5" },
        .{ "let x = 'global'; function f() { let x = 'local'; return [eval('x'), (0, eval)('x'), (eval)('x'), eval?.('x')].join(); } f()", "local,global,local,global" },
        .{ "function f() { return eval('arguments.length + this.k'); } f.call({ k: 3 }, 1, 2)", "5" },
        .{ "function f() { return (() => eval('arguments[0] + this.k'))(); } f.call({ k: 'K' }, 'a')", "aK" },
        .{ "function f() { return eval('() => new.target')(); } [new f() === f, f() === undefined, typeof new (function () { this.t = eval('new.target'); })().t].join()", "true,true,function" },
        .{ "function f(x) { return eval('(function () { return x++; })'); } const g = f(4); g(); g()", "5" },
        .{ "[eval(5), eval(), eval('') === undefined, eval({ a: 1 }).a].join()", "5,,true,1" },
        .{ "function f(...a) { let x = 1; return eval(...a); } f('x + 1', 'unused')", "2" },
        .{ "const e = eval; var y = 'g'; function f() { var y = 'l'; return e('y'); } f()", "g" },
        .{ "function f(eval) { let x = 1; return eval('x'); } f(s => s + '!')", "x!" },
        .{ "function* g(x) { yield eval('x + 1'); yield eval('x = 7'); yield x; } [...g(1)].join()", "2,7,7" },
        .{ "const fs = []; for (let i = 0; i < 3; i++) fs.push(eval('() => i')); fs.map(f => f()).join()", "0,1,2" },
    });
}

test "variables that eval declares" {
    try expectAll(&.{
        .{ "function f() { eval('var x = 1; function g() { return x + 1; }'); return x + g(); } f() + typeof x", "3undefined" },
        .{ "function f() { eval('let a = 1; const b = 2; class C {}'); return [typeof a, typeof b, typeof C].join(); } f()", "undefined,undefined,undefined" },
        .{ "function f() { 'use strict'; eval('var x = 1; function g() {}'); return typeof x + typeof g; } f()", "undefinedundefined" },
        .{ "function f() { eval('\"use strict\"; var x = 1;'); return typeof x; } f()", "undefined" },
        .{ "eval('var v = 1; function h() { return 2; }'); (0, eval)('var w = 3; let hidden = 4'); [v, h(), w, typeof hidden].join()", "1,2,3,undefined" },
        .{ "function f() { { let q = 1; eval('var z = q'); } return z; } f()", "1" },
        .{ "function f() { eval('var x = 1'); const a = delete x; const b = typeof x; var y = 1; return [a, b, delete y, y].join(); } f()", "true,undefined,false,1" },
        .{ "var x = 'g'; function f() { eval('var x = 1'); delete x; return x; } f()", "g" },
        .{ "function f(a) { eval('var a; var b = a'); return b; } f(9)", "9" },
        .{ "function f() { var g = 1; eval('function g() {}'); return typeof g; } f()", "function" },
        .{ "function f() { try { throw 1; } catch (e) { eval('var e = 2'); var in_catch = e; } return in_catch + typeof e; } f()", "2undefined" },
        // A block of its own ends with the code.
        .{ "var a = 1; eval('{ let a = 2; } a')", "1" },
    });
}

test "variables that eval cannot declare" {
    try expectAll(&.{
        .{ helpers ++ "t(function () { let x; eval('var x'); }) + t(function () { let x; { eval('var x'); } }) + t(function () { let x; eval('function x() {}'); })", "SyntaxErrorSyntaxErrorSyntaxError" },
        .{ helpers ++ "t(function () { { function g() {} eval('var g'); } }) + t(function () { try { throw []; } catch ([e]) { eval('var e'); } })", "SyntaxErrorSyntaxError" },
        .{ helpers ++ "let x; let r = t(() => eval('var x')) + t(() => (0, eval)('var x')) + t(function () { eval('var x'); }); let y; r += t(() => eval('var y')); try { eval('var y'); } catch (e) { r += e.name; } r", "noneSyntaxErrornonenoneSyntaxError" },
        // Nothing is declared when one name cannot be.
        .{ helpers ++ "let x; t(() => (0, eval)('var before; var x')) + typeof before", "SyntaxErrorundefined" },
        .{ helpers ++ "t(() => (0, eval)('function NaN() {}')) + t(() => (0, eval)('var NaN')) + t(() => (0, eval)('var undefined = 1'))", "TypeErrornonenone" },
        .{ helpers ++ "t(() => eval('let a; let a')) + t(() => eval('let a; var a'))", "SyntaxErrorSyntaxError" },
    });
}

test "eval among parameters" {
    try expectAll(&.{
        .{ "function f(a = eval('var y = 1; 2'), b = y) { return a + b; } f()", "3" },
        .{ "var x = 'out'; function f(p = eval('var x = \"in\"'), g = () => x) { var x = 'body'; return g() + x; } f()", "inbody" },
        .{ "var x = 'out'; function f(p = eval('var x = \"in\"'), g = () => x) { var x; return g() + x; } f()", "inundefined" },
        .{ helpers ++ "t(function (a = eval('var a = 1')) {}) + t(function (a = eval('var b'), b) {}) + t(function (a = eval('var arguments')) {})", "SyntaxErrorSyntaxErrorSyntaxError" },
        .{ "const f = (p = eval('var arguments = \"param\"'), q = () => arguments) => q(); f()", "param" },
        .{ helpers ++ "t((p = eval('var arguments = 1'), arguments) => {})", "SyntaxError" },
        .{ "function* g(a = eval('var y = 1; 2'), h = () => a) { var a; yield a; a = 5; yield a + h() + y; } [...g()].join()", "2,8" },
        .{ "function f(a = eval('1')) { arguments[1] = 4; return arguments.length + arguments[1]; } f(1, 2)", "6" },
    });
}

test "functions among parameters do not see the variables of the body" {
    try expectAll(&.{
        .{ "function f(x, g = () => x) { var x; x = 2; return g() + ',' + x; } f(1)", "1,2" },
        .{ "function f(x, g = () => x) { var x; return x; } f(1)", "1" },
        .{ "function f(x, g = () => { x = 3; }) { g(); return x; } f(1)", "3" },
        .{ "var y = 'out'; function f(g = () => y) { var y = 'in'; return g(); } f()", "out" },
        .{ "function f(g = () => typeof h) { function h() {} return g() + typeof h; } f()", "undefinedfunction" },
    });
}

test "eval in classes" {
    try expectAll(&.{
        .{ "class A { #p = 4; get() { return eval('this.#p'); } has(o) { return eval('#p in o'); } } const a = new A(); [a.get(), a.has(a), a.has({})].join()", "4,true,false" },
        .{ helpers ++ "class A { #p; m() { return eval('this.#q'); } } t(() => new A().m()) + t(() => eval('({}).#p'))", "SyntaxErrorSyntaxError" },
        .{ "class A { v() { return 'A'; } } class B extends A { v() { return eval('super.v()') + eval('() => super.v()')(); } } new B().v()", "AA" },
        .{ "class A { constructor(x) { this.x = x; } } class B extends A { constructor() { eval('super(5)'); this.y = eval('this.x'); } } const b = new B(); b.x + b.y", "10" },
        .{ helpers ++ "class A {} class B extends A { constructor() { eval('this'); } } t(() => new B())", "ReferenceError" },
        .{ helpers ++ "t(() => eval('super.x')) + t(() => ({ m() { eval('super()'); } }).m()) + t(function () { eval('super.x'); }) + t(() => eval('new.target'))", "SyntaxErrorSyntaxErrorSyntaxErrorSyntaxError" },
        .{ "class A { x = eval('this.k = 3; new.target'); } const a = new A(); a.k + typeof a.x", "3undefined" },
        .{ helpers ++ "class A { x = eval('arguments'); } class B { x = eval('() => arguments'); } class C { x = eval('(function () { return arguments.length; })')(1, 2); } t(() => new A()) + t(() => new B()) + new C().x", "SyntaxErrorSyntaxError2" },
        .{ "class A { static n = eval('this.name'); static { eval('var hidden = 1'); this.t = typeof hidden; } } A.n + A.t", "Aundefined" },
    });
}

test "the value of a script" {
    try expectAll(&.{
        .{ "eval('1; if (true) { 2; }')", "2" },
        .{ "String(eval('1; if (false) { 2; }')) + eval('3; var x = 4;') + eval('5; {}') + eval('6; function f() {}')", "undefined356" },
        .{ "eval('var i = 0; do { i; } while (++i < 3)') + eval('for (var j = 0; j < 4; j++) j * 2') + String(eval('1; while (false);'))", "8undefined" },
        .{ "eval('do { 1; continue; } while (false)') + eval('do { 2; break; } while (false)') + String(eval('do { 3; if (true) { break; } } while (false)'))", "3undefined" },
        .{ "eval('1; try { 2; } finally { 3; }') + eval('1; try { 2; throw 0; } catch (e) { 5; }') + String(eval('1; try { 2; throw 0; } catch (e) { }'))", "7undefined" },
        .{ "eval('do { 1; try { 39; } finally { 42; break; } } while (false)') + String(eval('do { 1; try { 39; } finally { break; } } while (false)'))", "42undefined" },
        .{ "eval('do { try { 4; break; } finally { 5; } } while (false)') + eval('switch (1) { case 1: 6; default: }') + String(eval('1; switch (1) { }'))", "10undefined" },
        .{ "eval('1; for (const k of [7, 8]) k;') + eval('for (const k in { a: 1 }) k') + String(eval('1; for (const k of []) k;'))", "8aundefined" },
        // Each has a value of its own.
        .{ "eval('1; var inner = eval(\"2;\"); ') + ',' + inner", "1,2" },
        .{ "9; for (const k of [1]) { k + 1; }", "2" },
    });
}

test "functions made from text" {
    try expectAll(&.{
        .{ "Function('a', 'b', 'return a + b')(1, 2) + new Function('a, b = 3', 'return a * b')(2) + Function()", "9function anonymous(\n) {\n\n}" },
        .{ "let x = 'global'; function f() { let x = 'local'; return Function('return typeof x + x')(); } f()", "stringglobal" },
        .{ "const f = Function('a', 'b', 'c'); [f.name, f.length, f.hasOwnProperty('prototype'), f instanceof Function, f.toString()].join()", "anonymous,2,true,true,function anonymous(a,b\n) {\nc\n}" },
        .{ helpers ++ "t(() => Function('/*', '*/){')) + t(() => Function(') {', '')) + t(() => Function('}, function () {')) + t(() => Function('a', 'let a'))", "SyntaxErrorSyntaxErrorSyntaxErrorSyntaxError" },
        // Each part has to be complete, also where both together are a function.
        .{ helpers ++ "t(() => Function('a) { (function (b', '})'))", "SyntaxError" },
        .{ helpers ++ "t(() => Function('super.x')) + t(() => Function('a = 1', '\"use strict\"')) + Function('// c', 'return 1 // d')()", "SyntaxErrorSyntaxError1" },
        .{ "typeof Function('return typeof anonymous')() + Function('return typeof anonymous')()", "stringundefined" },
        .{ "const G = Object.getPrototypeOf(function* () {}).constructor; const g = G('n', 'yield n; yield n + 1'); [...g(4)].join() + g.toString()", "4,5function* anonymous(n\n) {\nyield n; yield n + 1\n}" },
        .{ "const A = Object.getPrototypeOf(async () => {}).constructor; const a = new A('await 1'); [A.name, A.length, a() instanceof Promise, Object.getPrototypeOf(A) === Function, Object.prototype.toString.call(a)].join()", "AsyncFunction,1,true,true,[object AsyncFunction]" },
        .{ "const G = Object.getPrototypeOf(async function* () {}).constructor; [G.name, G.prototype.constructor === G, Object.getPrototypeOf(G.prototype) === Function.prototype, Object.prototype.toString.call(G('')())].join()", "AsyncGeneratorFunction,true,true,[object AsyncGenerator]" },
        .{ "class F extends Function {} const f = new F('return 7'); [f(), f instanceof F].join()", "7,true" },
        .{ "const G = Object.getPrototypeOf(function* () {}).constructor; class F extends G {} const f = new F('yield 1'); const p = {}; function N() {} N.prototype = p; [f instanceof F, [...f()], Object.getPrototypeOf(Reflect.construct(Function, [], N)) === p, Object.getPrototypeOf(Reflect.construct(G, [], Object)) === Object.prototype].join()", "true,1,true,true" },
        .{ helpers ++ "t(() => Object.getPrototypeOf(function* () {}).constructor('a = yield', '')) + t(() => Object.getPrototypeOf(async () => {}).constructor('await', ''))", "SyntaxErrorSyntaxError" },
    });
}

/// Records what it is asked and allows what does not contain "no".
const Recorder = struct {
    count: usize = 0,
    kind: vm_mod.CodePolicy.Kind = .eval,
    buf: [128]u8 = undefined,
    len: usize = 0,

    fn allows(ctx: ?*anyopaque, kind: vm_mod.CodePolicy.Kind, source: []const u8) anyerror!bool {
        const self: *Recorder = @ptrCast(@alignCast(ctx.?));
        self.count += 1;
        self.kind = kind;
        self.len = source.len;
        @memcpy(self.buf[0..source.len], source);
        return std.mem.indexOf(u8, source, "no") == null;
    }
};

test "the embedder decides about code from strings" {
    var vm = try Vm.init(testing.allocator, .{});
    defer vm.deinit();
    try testing.expectEqualStrings("EvalError", try textOf(&vm, helpers ++ "t(() => eval('1'))"));

    var asked = Recorder{};
    vm.realm.code_policy = .{ .ctx = &asked, .allows = Recorder.allows };
    try testing.expectEqualStrings("3", try textOf(&vm, "eval('1 + 2')"));
    try testing.expectEqualStrings("1 + 2", asked.buf[0..asked.len]);
    try testing.expectEqual(.eval, asked.kind);
    // It is asked before the text is parsed, and not about other values.
    try testing.expectEqualStrings("EvalError", try textOf(&vm, "t(() => (0, eval)('no )('))"));
    try testing.expectEqualStrings("7", try textOf(&vm, "eval(7)"));
    try testing.expectEqual(2, asked.count);
    try testing.expectEqualStrings("EvalError", try textOf(&vm, "t(() => Function('a', 'no'))"));
    try testing.expectEqual(.function, asked.kind);
    try testing.expect(std.mem.indexOf(u8, asked.buf[0..asked.len], "(a\n) {\nno\n}") != null);
}

test "code from strings is charged and does not pile up" {
    var vm = try Vm.init(testing.allocator, .{ .max_instructions = 200_000 });
    defer vm.deinit();
    vm.realm.code_policy = .always;
    _ = try vm.eval("let s = ' '.repeat(100000), n = 0; function f() { eval('var kept = 1; let own = [kept]; { const c = own; n += c[0]; }'); return kept; }");
    vm.resetInstructionCount();
    try testing.expectError(error.InstructionLimitExceeded, vm.eval("for (let i = 0; i < 5; i++) eval(s)"));

    vm.collect();
    const units = vm.units.list.items.len;
    vm.resetInstructionCount();
    try testing.expectEqual(100, (try vm.eval("for (let i = 0; i < 100; i++) f(); n")).number);
    vm.collect();
    // What the code declared is still there, but not the code.
    try testing.expectEqual(units, vm.units.list.items.len);
    try testing.expectEqual(1, (try vm.eval("(0, eval)('var later = 1'); later")).number);
    // Code with functions stays while they do.
    try testing.expectEqual(3, (try vm.eval("var g = eval('(function () { return 3; })'); eval('1'); g()")).number);
    vm.collect();
    try testing.expectEqual(units + 1, vm.units.list.items.len);
    try testing.expectEqual(3, (try vm.eval("g()")).number);
}

test "nested and oversized code from strings" {
    var vm = try Vm.init(testing.allocator, .{});
    defer vm.deinit();
    vm.realm.code_policy = .always;
    try testing.expectEqualStrings("6", try textOf(&vm, "eval('eval(\"eval(\\'let q = 5; q + 1\\')\")')"));
    try testing.expectEqualStrings("RangeError", try textOf(&vm, helpers ++ "t(() => eval('('.repeat(5000)))"));
    vm.resetInstructionCount();
    try testing.expectError(error.JsException, vm.eval("function r(d) { return eval('('.repeat(50) + 'r(d + 1)' + ')'.repeat(50)); } r(0)"));
    try testing.expectEqualStrings("RangeError", vm.thrown.?.err.name);
    vm.thrown = null;
    // An exception leaves the value and the stack of the code around it alone.
    vm.resetInstructionCount();
    try testing.expectEqualStrings("4", try textOf(&vm, "4; try { eval('5; throw 6'); } catch (e) { 4; }"));
    try testing.expectEqual(0, vm.stack.items.len);
}

test "a long chain of else if is no nesting" {
    var vm = try Vm.init(testing.allocator, .{});
    defer vm.deinit();
    vm.realm.code_policy = .always;
    const chain =
        \\function chain(n, last) { return 'if (x === 0) r = 0; ' + Array.from({ length: n }, (_, i) => `else if (x === ${i + 1}) { r = ${i + 1} } `).join('') + last; }
        \\const pick = Function('x', 'var r = "none"; ' + chain(5000, 'else r = "other"') + '; return r');
        \\
    ;
    try testing.expectEqualStrings("0,1,2500,5000,other", try textOf(&vm, chain ++ "[0, 1, 2500, 5000, 5001].map(x => pick(x)).join()"));
    vm.resetInstructionCount();
    // Without an `else` at the end, inside of an `else if`, and as the value of a script.
    try testing.expectEqualStrings("none,1,,b", try textOf(&vm,
        \\[Function('x', 'var r = "none"; ' + chain(300, '') + '; return r')(301),
        \\ Function('x', 'var r; if (x) if (x > 5) r = 0; else if (x > 1) r = 1; else r = 2; return r')(3),
        \\ Function('x', 'var r; if (x) { if (x > 5) r = 0; else if (x > 4) r = 1; } else r = 2; return r')(3),
        \\ eval('"a"; if (0) "c"; else if (1) "b"; else "d"')].join()
    ));
    try testing.expectEqualStrings("SyntaxError", try textOf(&vm, helpers ++ "t(() => eval('if (0) ; else if (1) let [a] = 1;'))"));
}

test "code nests as deep as minified code does, and no deeper than the native stack" {
    var vm = try Vm.init(testing.allocator, .{});
    defer vm.deinit();
    vm.realm.code_policy = .always;
    const nested =
        \\function nested(n, before, inside, after) { try { return eval(before.repeat(n) + inside + after.repeat(n)); } catch (e) { return e.name; } }
        \\
    ;
    // Without optimization a level takes many times as much of the stack.
    const levels = if (@import("builtin").mode == .debug) "20" else "60";
    for ([_][]const u8{
        "'{', '1', '}'",                            "'if (1) ', '1', ''",              "'(', '1', ')'",
        "'1 ** ', '1', ''",                         "'for (;;) { ', '1', '; break }'", "'1 ? ', '1', ' : 0'",
        "'- - ', '1', ''",                          "'(() => ', '1', ')()'",           "'(function () { return ', '1', ' })()'",
        "'if (1) { if (0) 2; else { ', '1', '} }'",
    }) |code| {
        const source = try std.mem.concat(testing.allocator, u8, &.{ nested, "[nested(", levels, ", ", code, "), nested(20000, ", code, ")].join()" });
        defer testing.allocator.free(source);
        vm.resetInstructionCount();
        testing.expectEqualStrings("1,RangeError", try textOf(&vm, source)) catch |err| {
            std.debug.print("nested: {s}\n", .{code});
            return err;
        };
    }
    vm.resetInstructionCount();
    try testing.expectEqualStrings("1", try textOf(&vm, nested ++ "nested(60, '(', '1', ')')"));
    // Patterns and literals.
    try testing.expectEqualStrings("RangeError,RangeError,RangeError", try textOf(&vm, nested ++
        \\[nested(20000, '[', 'x', ']'), nested(1, 'var ' + '['.repeat(20000) + 'x' + ']'.repeat(20000), '', ' = 1'),
        \\ nested(1, 'var ' + '{a:'.repeat(20000) + 'x' + '}'.repeat(20000), '', ' = 1')].join()
    ));
}

test "running out of memory in code from strings" {
    const source =
        \\function f(a = eval('var y = 1; y')) { eval('var z = () => a; let own = `t${a}`;'); return z() + Function('b', 'return b')(2); }
        \\f() + eval('[1, 2].map(x => x * 2).join()')
    ;
    var index: usize = 0;
    while (true) : (index += 1) {
        var failing = testing.FailingAllocator.init(testing.allocator, .{});
        var vm = try Vm.init(failing.allocator(), .{});
        defer vm.deinit();
        vm.realm.code_policy = .always;
        failing.fail_index = failing.alloc_index + index;
        const result = vm.eval(source) catch |err| {
            try testing.expectEqual(error.OutOfMemory, err);
            failing.fail_index = std.math.maxInt(usize);
            try testing.expectEqual(2, (try vm.eval("eval('1 + 1')")).number);
            continue;
        };
        try testing.expectEqualStrings("32,4", (try vm.valueToString(result)).bytes);
        break;
    }
    try testing.expect(index > 10);
}

test "variables of evaluated code are apart from parameters with expressions" {
    try expectAll(&.{
        .{ "function f(x = 1) { eval('var x = 2'); return [delete x, x].join(); } f()", "true,1" },
        .{ "function f({ ['a']: x }) { eval('var x = 2'); return [delete x, x].join(); } f({ a: 1 })", "true,1" },
        .{ "const f = ([x = 1]) => { eval('var x = 2'); return [delete x, x].join(); }; f([])", "true,1" },
        .{ "function f(x = 1) { var x; eval('var x = 2'); return [delete x, x].join(); } f()", "false,2" },
        .{ "function f(x = 1) { eval('var x = 2'); return (() => x)() + x; } f()", "4" },
        .{ "function f(a = 1) { eval('var arguments = 2'); return [delete arguments, typeof arguments].join(); } f()", "true,object" },
        // Without an expression there is one environment.
        .{ "function f([x], ...y) { eval('var x = 2; var y = 3'); return [delete x, delete y, x, y].join(); } f([1])", "false,false,2,3" },
        .{ "function f(x) { eval('var x = 2'); return [delete x, x].join(); } f(1)", "false,2" },
    });
}
