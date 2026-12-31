//! The global object and the variables that are its properties.

const std = @import("std");
const support = @import("support.zig");
const vm_mod = @import("../vm.zig");

const expectAll = support.expectScripts;
const testing = std.testing;
const textOf = support.scriptText;
const Vm = vm_mod.Vm;

const helpers = "function t(f) { try { f(); } catch (e) { return e.name; } return 'none'; }\n" ++
    "function d(k) { const p = Object.getOwnPropertyDescriptor(globalThis, k); return p ? [p.value, p.writable, p.enumerable, p.configurable].map(String).join(' ') : 'absent'; }\n";

test "variables of scripts are properties of the global object" {
    try expectAll(&.{
        .{ helpers ++ "var a = 1; function f() {} b = 2; let c = 3; const e = 4; class K {} [d('a'), d('b'), d('c'), d('e'), d('K'), globalThis.f === f].join()", "1 true true false,2 true true true,absent,absent,absent,true" },
        .{ "globalThis.x = 1; const a = x; x = 2; const b = globalThis.x; delete globalThis.x; [a, b, typeof x].join()", "1,2,undefined" },
        .{ "Object.defineProperty(globalThis, 'g', { get() { return this === globalThis ? 'got' : 'no'; }, set(v) { this.seen = v; } }); g = 5; [g, typeof g, seen].join()", "got,string,5" },
        .{ helpers ++ "[d('NaN'), d('undefined'), d('Infinity'), typeof globalThis.Math, 'eval' in globalThis].join()", "NaN false false false,undefined false false false,Infinity false false false,object,true" },
        .{ "const seen = []; for (const k in globalThis) seen.push(k); var v; w = 1; seen.join()", "v" },
        .{ "globalThis === globalThis.globalThis && Object.getPrototypeOf(globalThis) === Object.prototype", "true" },
        .{ "globalThis.hasOwnProperty('Math') + typeof toString + typeof nothing", "truefunctionundefined" },
        .{ "Object.prototype.inherited = 7; const a = inherited; inherited = 8; [a, inherited, Object.prototype.inherited, globalThis.hasOwnProperty('inherited')].join()", "7,8,7,true" },
        .{ "var x = 1; { let x = 2; globalThis.x = 3; } x", "3" },
        .{ "globalThis.s = 1; let s = 2; [s, globalThis.s, delete globalThis.s, s].join()", "2,1,true,2" },
    });
}

test "assigning and deleting global variables" {
    try expectAll(&.{
        .{ helpers ++ "t(() => { 'use strict'; nope = 1; }) + t(() => { 'use strict'; undefined = 1; }) + t(() => { undefined = 1; }) + t(() => { NaN++; })", "ReferenceErrorTypeErrornonenone" },
        .{ helpers ++ "var a = 1; b = 2; [delete a, delete b, typeof a, typeof b, delete Math, typeof Math, delete NaN, delete nothing].join()", "false,true,number,undefined,true,undefined,false,true" },
        .{ helpers ++ "Object.freeze(globalThis); t(() => { q = 1; }) + typeof q + t(() => { 'use strict'; Math = 1; })", "noneundefinedTypeError" },
        .{ helpers ++ "Object.defineProperty(globalThis, 'g', { get() { return 1; } }); t(() => { g = 2; }) + t(() => { 'use strict'; g = 2; }) + g", "noneTypeError1" },
        .{ "const n = 600; for (let i = 0; i < n; i++) globalThis['v' + i] = i; let sum = v0 + v1 + v599; for (let i = 0; i < n; i += 2) delete globalThis['v' + i]; [sum, v1, v599, typeof v0, typeof v598].join()", "600,1,599,undefined,undefined" },
        .{ "for (var i = 0; i < 3; i++) { globalThis.first = i; delete globalThis.first; globalThis.second = i; } [typeof first, second].join()", "undefined,2" },
    });
}

test "this outside strict code" {
    try expectAll(&.{
        .{ "[this === globalThis, (() => this)() === globalThis, (function () { return this; })() === globalThis, (0, eval)('this') === globalThis, eval('this') === globalThis, Function('return this')() === globalThis].join()", "true,true,true,true,true,true" },
        .{ "function f() { return typeof this; } [f.call(1), f.call('s'), f.call(true), f.call(null), f.call(Symbol()), f.call(1n)].join()", "object,object,object,object,object,object" },
        .{ "function f() { return this; } f.call(5) + 1 + f.call('s').length", "7" },
        .{ "function f() { 'use strict'; return this; } class A { static m() { return this; } } const m = A.m; [f(), f.call(1), m()].join()", ",1," },
        .{ "function f() { return eval('this') === globalThis && (() => this === globalThis)(); } f()", "true" },
        .{ "function F() { this.k = 1; } F(); k", "1" },
        .{ "function* g() { yield this === globalThis; } let r; (async function () { r = this === globalThis; })(); g().next().value && r", "true" },
        .{ "String.prototype.own = function () { return this === this.valueOf() ? 'raw' : typeof this; }; 'a'.own()", "object" },
        .{ "[1].map(function () { return this === globalThis; })[0]", "true" },
        .{ "function f() { return () => () => this; } [f()()() === globalThis, typeof f.call(1)()(), f.call(f)()() === f].join()", "true,object,true" },
    });
}

test "a script declares everything or nothing" {
    var vm = try Vm.init(testing.allocator, .{});
    defer vm.deinit();
    vm.realm.code_policy = .always;
    const steps = [_][2][]const u8{
        .{ "let a = 1; const b = 2; var v = 3; function f() { return 'f'; } class K {} 0", "0" },
        .{ "a + b + v + f() + typeof K", "6ffunction" },
        .{ "var fresh = 1; let a = 5;", "SyntaxError: A variable of this name has already been declared" },
        .{ "typeof fresh + a", "undefined1" },
        .{ "var a;", "SyntaxError: A variable of this name has already been declared" },
        .{ "function b() {}", "SyntaxError: A variable of this name has already been declared" },
        .{ "let v;", "SyntaxError: A variable of this name has already been declared" },
        .{ "let undefined;", "SyntaxError: A variable of this name has already been declared" },
        .{ "var v; v", "3" },
        .{ "var undefined; var NaN; typeof undefined", "undefined" },
        .{ "function NaN() {}", "TypeError: The global property cannot be replaced by a function" },
        .{ "early(); function early() { return 1; } function early() { v = 'second'; } v", "second" },
        .{ "free = 1; 0", "0" },
        .{ "let free = 2; free + globalThis.free", "3" },
        .{ "Object.preventExtensions(globalThis); 0", "0" },
        .{ "var more;", "TypeError: The global object cannot get this variable" },
        .{ "(0, eval)('var more')", "TypeError: The global object cannot get this variable" },
        .{ "let lexical = 1; lexical", "1" },
    };
    for (steps) |step| {
        errdefer std.debug.print("{s}\n", .{step[0]});
        try testing.expectEqualStrings(step[1], try textOf(&vm, step[0]));
    }
}

test "declarations of evaluated code on the global object" {
    try expectAll(&.{
        .{ helpers ++ "(0, eval)('var a = 1; function f() {}'); [d('a'), typeof globalThis.f, delete f, typeof f].join()", "1 true true true,function,true,undefined" },
        .{ helpers ++ "let a = 1; [t(() => (0, eval)('var a')), t(() => (0, eval)('function undefined() {}')), t(() => (0, eval)('var undefined'))].join()", "SyntaxError,TypeError,none" },
        .{ helpers ++ "Object.defineProperty(globalThis, 'k', { value: 1, configurable: true }); (0, eval)('function k() {}'); d('k').slice(-14)", "true true true" },
        .{ helpers ++ "var k = 1; (0, eval)('function k() { return 2; }'); k() + d('k').slice(-15)", "2true true false" },
    });
}

test "what the embedder adds is a property too" {
    var vm = try Vm.init(testing.allocator, .{});
    defer vm.deinit();
    try vm.setGlobal("host", .{ .number = 4 });
    try testing.expectEqualStrings("44false", try textOf(&vm, "'' + host + globalThis.host + Object.keys(globalThis).includes('host')"));
    _ = try vm.eval("var late = 5; let lexical = 6;");
    try testing.expectEqual(5, (try vm.getGlobal("late")).?.number);
    try testing.expectEqual(6, (try vm.getGlobal("lexical")).?.number);
    try vm.setGlobal("late", .{ .number = 7 });
    try testing.expectEqualStrings("7true", try textOf(&vm, "'' + late + Object.keys(globalThis).includes('late')"));
    try testing.expectEqual(null, try vm.getGlobal("missing"));
}

test "running out of memory while declaring leaves the globals usable" {
    var index: usize = 0;
    while (index < 400) : (index += 1) {
        var failing = testing.FailingAllocator.init(testing.allocator, .{});
        var vm = try Vm.init(failing.allocator(), .{});
        defer vm.deinit();
        failing.fail_index = failing.alloc_index + index;
        const source = "var a1 = 1, a2 = 2; function f1() { return a1 + a2; } let l1 = 3; n1 = f1() + l1; n1";
        const result = vm.eval(source) catch |err| {
            try testing.expectEqual(error.OutOfMemory, err);
            failing.fail_index = std.math.maxInt(usize);
            try testing.expectEqualStrings("5", try textOf(&vm, "globalThis.after = 5; after"));
            continue;
        };
        try testing.expectEqual(6, result.number);
        break;
    }
    try testing.expect(index > 0 and index < 400);
}

test "a script that ran out of memory while declaring can run again" {
    // So much that declaring takes memory many times.
    var source: std.ArrayListUnmanaged(u8) = .empty;
    defer source.deinit(testing.allocator);
    const long: [200]u8 = @splat('_');
    for (0..150) |i| try source.print(testing.allocator, "let l{d}; var v{d}{s}; function f{d}() {{ return {d}; }}\n", .{ i, i, &long, i, i });
    try source.appendSlice(testing.allocator, "7");

    var failed_declaring: usize = 0;
    var index: usize = 0;
    while (index < 4000) : (index += 1) {
        var failing = testing.FailingAllocator.init(testing.allocator, .{});
        var vm = try Vm.init(failing.allocator(), .{});
        defer vm.deinit();
        const before = vm.realm.global_object.props.items.len;
        failing.fail_index = failing.alloc_index + index;
        const result = vm.eval(source.items) catch |err| {
            try testing.expectEqual(error.OutOfMemory, err);
            failing.fail_index = std.math.maxInt(usize);
            errdefer std.debug.print("allocation {d}\n", .{index});
            try testing.expectEqual(before, vm.realm.global_object.props.items.len);
            try testing.expectEqual(null, vm.realm.global_env.findOwn("l0"));
            // The code was ready, as it is kept with the heap.
            if (vm.chunks.items.len > 0) failed_declaring += 1;
            try testing.expectEqual(7, (try vm.eval(source.items)).number);
            try testing.expectEqual(149, (try vm.eval("f149()")).number);
            continue;
        };
        try testing.expectEqual(7, result.number);
        break;
    }
    try testing.expect(failed_declaring > 3 and index < 4000);
}

test "declaring many functions does not search for each of them" {
    const count = 5000;
    var source: std.ArrayListUnmanaged(u8) = .empty;
    defer source.deinit(testing.allocator);
    for (0..count) |i| try source.print(testing.allocator, "function name{d}() {{ return {d}; }}\n", .{ i, i });
    var vm = try Vm.init(testing.allocator, .{});
    defer vm.deinit();
    const properties = vm.realm.global_object.props.items.len;
    const searched = vm.realm.global_hints.searched;
    _ = try vm.eval(source.items);
    // Each name is looked up among the properties from before: as a function and as a variable.
    errdefer std.debug.print("searched {d}, {d} instructions\n", .{ vm.realm.global_hints.searched - searched, vm.instruction_count });
    try testing.expect(vm.realm.global_hints.searched - searched <= 2 * count * properties);
    try testing.expect(vm.instruction_count <= 10 * count);
    // All are in their place, also with new ones between them.
    _ = try vm.eval("var fresh; function name7() { return 'again'; } function fresher() { return 'new'; }");
    try testing.expectEqualStrings("0,again,4999,new,name4999,fresh,fresher", try textOf(&vm, "[name0(), name7(), name4999(), fresher(), Object.keys(globalThis).slice(-3)].join()"));
}

test "a global variable costs the same however many there are" {
    var source: std.ArrayListUnmanaged(u8) = .empty;
    defer source.deinit(testing.allocator);
    for (0..4000) |i| try source.print(testing.allocator, "var v{d} = 1;", .{i});
    for ([_][]const u8{ "v3999", "v3999 = 2", "globalThis['x' + i]; v3999" }) |use| {
        var needed: [2]usize = undefined;
        for ([_][]const u8{ "var v3999 = 1;", source.items }, &needed) |before, *n| {
            var vm = try Vm.init(testing.allocator, .{ .max_instructions = 5_000_000 });
            defer vm.deinit();
            _ = try vm.eval(before);
            const start = vm.instruction_count;
            const loop = try std.fmt.allocPrint(testing.allocator, "for (let i = 0; i < 1000; i++) {{ {s}; }}", .{use});
            defer testing.allocator.free(loop);
            _ = try vm.eval(loop);
            n.* = vm.instruction_count - start;
        }
        errdefer std.debug.print("{s}: {any}\n", .{ use, needed });
        // Finding the place for the first time can take a few steps more.
        try testing.expect(needed[1] <= needed[0] + needed[0] / 20);
    }
}

test "a later script can declare what can be deleted" {
    for ([_]struct { []const []const u8, []const u8 }{
        // `var` does not make a property that exists its own.
        .{ &.{ "globalThis.x = 1", "var x", "let x = 2; [x, globalThis.x].join()" }, "2,1" },
        .{ &.{ "(0, eval)('var x = 1')", "let x = 2; [x, globalThis.x].join()" }, "2,1" },
        .{ &.{ "var x = 1", "let x = 2" }, "SyntaxError: A variable of this name has already been declared" },
        .{ &.{ "function x() {}", "const x = 2" }, "SyntaxError: A variable of this name has already been declared" },
        .{ &.{ "globalThis.x = 1", "function x() {}", "let x = 2" }, "SyntaxError: A variable of this name has already been declared" },
    }) |case| {
        const scripts, const expected = case;
        var vm = try Vm.init(testing.allocator, .{});
        defer vm.deinit();
        vm.realm.code_policy = .always;
        for (scripts[0 .. scripts.len - 1]) |script| _ = try vm.eval(script);
        errdefer std.debug.print("{s}\n", .{scripts[scripts.len - 1]});
        try testing.expectEqualStrings(expected, try textOf(&vm, scripts[scripts.len - 1]));
    }
}

test "new globals are in the order of the source, as in Chrome" {
    const last = " Object.keys(globalThis).join()";
    try expectAll(&.{
        .{ "function f() {} var a;" ++ last, "f,a" },
        .{ "var a; function f() {} var b; function g() {}" ++ last, "a,f,b,g" },
        .{ "function f() { return 1; } var a; function g() {} function f() { return 2; }" ++ last ++ " + f()", "f,a,g2" },
        .{ "if (0) { var a; } for (var b of []) ; function f() {} var c, f;" ++ last, "a,b,f,c" },
        .{ "(0, eval)('var a; function f() {} var b; function g() {}');" ++ last, "a,f,b,g" },
    });
}

test "the host sets the variable that scripts see" {
    for ([_][]const u8{ "let x = 1", "const x = 1", "var x = 1", "x = 1", "class x {}" }) |script| {
        errdefer std.debug.print("{s}\n", .{script});
        var vm = try Vm.init(testing.allocator, .{});
        defer vm.deinit();
        _ = try vm.eval(script);
        try vm.setGlobal("x", .{ .number = 2 });
        try testing.expectEqual(2, (try vm.getGlobal("x")).?.number);
        try testing.expectEqual(2, (try vm.eval("x")).number);
    }
}

test "escape and unescape are each other's opposite" {
    try expectAll(&.{
        .{ "escape('aZ09@*_+-./ \\xe4\\u20ac\\ud83d\\ude00%')", "aZ09@*_+-./%20%E4%u20AC%uD83D%uDE00%25" },
        .{ "unescape('%u20AC%e4%41%')", "\u{20ac}\u{e4}A%" },
        .{ "unescape('%uD83D%uDE00') === '\\ud83d\\ude00'", "true" },
        // What is no escape stays.
        .{ "unescape('%u12G4 %4 %zz %U0041 %u004')", "%u12G4 %4 %zz %U0041 %u004" },
        .{ "unescape('%25u0041')", "%u0041" },
        .{ "escape() + unescape() + escape(null) + unescape(1.5)", "undefinedundefinednull1.5" },
        .{ "let all = true; for (let i = 0; i < 65536; i += 7) { const c = String.fromCharCode(i); if (unescape(escape(c)) !== c) all = false; } all + '' + escape.length + unescape.length", "true11" },
    });
}
