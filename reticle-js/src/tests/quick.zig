//! What `vm/quick.zig` finds at once is what the long way finds. Each loop goes round often
//! enough that a place is known, and then changes something.

const std = @import("std");
const support = @import("support.zig");
const vm_mod = @import("../vm.zig");

const testing = std.testing;
const Vm = vm_mod.Vm;

test "properties are found where they are now" {
    try support.expectScripts(&.{
        .{ "[{ a: 1, b: 2 }, { b: 3, a: 4 }, { c: 5, d: 6, a: 7 }, { b: 8 }].map(o => [o.a, o.b]).join(';')", "1,2;4,3;7,;,8" },
        .{ "function P() {} P.prototype.v = 1; var p = new P(), s = ''; for (var i = 0; i < 6; i++) { s += p.v; if (i === 1) p.v = 2; if (i === 3) delete p.v; if (i === 4) P.prototype.v = 9; } s", "112219" },
        .{ "var o = { x: 1 }, s = ''; for (var i = 0; i < 4; i++) { s += o.x; if (i === 1) Object.defineProperty(o, 'x', { get() { return 'g'; } }); } s", "11gg" },
        .{ "var seen = '', o = { x: 1 }; for (var i = 0; i < 4; i++) { o.x = i; if (i === 1) Object.defineProperty(o, 'x', { set(v) { seen += v; } }); } seen", "23" },
        .{ "'use strict'; var o = { x: 1 }, s = ''; for (var i = 2; i < 6; i++) { try { o.x = i; } catch (e) { s += e.name; } if (i === 3) Object.freeze(o); } s + o.x", "TypeErrorTypeError3" },
        .{ "'use strict'; var o = { x: 1 }, s = ''; for (var i = 2; i < 6; i++) { try { o.x = i; } catch (e) { s += e.name; } if (i === 3) Object.defineProperty(o, 'x', { writable: false }); } s + o.x", "TypeErrorTypeError3" },
        .{ "var s = ''; for (var o of [{ x: 1 }, null]) { try { s += o.x; } catch (e) { s += e.message; } } s", "1Cannot read properties of null or undefined (reading 'x')" },
        .{ "var big = {}; for (var i = 0; i < 40; i++) big['k' + i] = i; var s = 0; for (var i = 0; i < 4; i++) { s += big.k33 + big.k1; if (i === 1) delete big.k2; } s", "136" },
        .{ "var o = { __proto__: { get v() { return this.w; } }, w: 5 }, s = 0; for (var i = 0; i < 3; i++) s += o.v; s", "15" },
        .{ "var target = { x: 1 }, s = ''; for (var o of [target, new Proxy(target, { get: () => 'p' }), target]) s += o.x; s", "1p1" },
        .{ "var s = ''; for (var v of [[1, 2], 'abc', { length: 9 }, function (a) {}, new Uint8Array(4)]) s += v.length; s", "23914" },
        .{ "var a = [1, 2], s = ''; for (var i = 0; i < 4; i++) { s += a.join('') + a.x + a[5] + ';'; if (i === 1) { a.join = () => 'own'; a.x = 1; } } s", "12undefinedundefined;12undefinedundefined;own1undefined;own1undefined;" },
        .{ "var a = [1, 2]; for (var i = 0; i < 3; i++) a.length = 2 - i; a.length", "0" },
        .{ "var t = 'a\\u00e9\\u{1F600}', s = ''; for (var i = 0; i < 6; i++) s += t[i] === undefined ? '-' : t[i].charCodeAt(0) + ','; s", "97,233,55357,56832,--" },
        .{ "function f() {} f.x = 1; f.name; var s = ''; for (var i = 0; i < 3; i++) s += f.x + typeof f.call + f.name; s", "1functionf1functionf1functionf" },
    });
}

test "variables are found where they are now" {
    try support.expectScripts(&.{
        .{ "var g = 1; function f() { return g; } var s = '' + f() + f(); delete globalThis.g; g = 2; s + f()", "112" },
        .{ "g = 1; function f() { return typeof g === 'undefined' ? 'none' : g; } var s = '' + f() + f(); delete globalThis.g; s + f()", "11none" },
        .{ "g = 1; function f() { return g; } f(); f(); delete globalThis.g; try { f(); } catch (e) { e.name; }", "ReferenceError" },
        .{ "g = 1; function f() { return g; } f(); f(); Object.defineProperty(globalThis, 'g', { get: () => 'got' }); f()", "got" },
        .{ "'use strict'; var g = 1; function f(v) { g = v; } f(2); f(3); Object.defineProperty(globalThis, 'g', { writable: false }); try { f(4); } catch (e) { e.name + g; }", "TypeError3" },
        .{ "function f(code) { var x = 'far'; return (function () { var s = ''; for (var i = 0; i < 4; i++) { s += (() => x)(); if (i === 1) eval(code); } return s; })(); } f('var x = \"near\"')", "farfarnearnear" },
        .{ "(function () { const c = 1; const f = v => { c = v; }; try { f(2); } catch (e) { return e.name + c; } })()", "TypeError1" },
        .{ "(function () { const f = () => late; try { f(); } catch (e) { var s = e.name; } let late = 1; return s + f(); })()", "ReferenceError1" },
        .{ "function f(undefined) { return () => undefined; } f(3)()", "3" },
    });
}

test "functions with a quick way return the same" {
    try support.expectScripts(&.{
        .{ "[Math.max(-0, 0), Math.max(0, -0), Math.min(0, -0), Math.min(-0, 0)].map(v => 1 / v).join()", "Infinity,Infinity,-Infinity,-Infinity" },
        .{ "[Math.max(1, 3), Math.max(NaN, 3), Math.max(3, NaN), Math.min(1, 3), Math.max(), Math.max('5', 3), Math.max(1, { valueOf: () => 7 }), Math.max(1, 2, 3)].join()", "3,NaN,NaN,1,-Infinity,5,7,3" },
        .{ "[Math.imul(0xffffffff, 5), Math.imul(2 ** 31, 2), Math.imul(1e20, 3), Math.imul(3), Math.floor(-1.5), Math.abs(-2), Math.sqrt(-1), Math.floor('2.5'), Math.floor()].join()", "-5,0,691011584,0,-2,2,NaN,2,NaN" },
        .{ "var s = ''; for (var i = 0; i < 4; i++) { s += Math.floor(1.5); if (i === 1) Math.floor = () => 'x'; } s", "11xx" },
        .{ "['ab'.charCodeAt(1), 'ab'.charCodeAt(2), 'ab'.charCodeAt(-1), 'ab'.charCodeAt(), 'ab'.charCodeAt(1.7), 'ab'.charCodeAt(NaN), '\\u00e9a'.charCodeAt(1), 'ab'.charAt(1), 'ab'.charAt(5)].join()", "98,NaN,NaN,97,98,97,97,b," },
        .{ "var s = ''; for (var c of [65, 233, 256, 65, -1, 65.9, 65536 + 66]) s += String.fromCharCode(c); s === 'A\\u00e9\\u0100A\\uffffAB'", "true" },
        .{ "var a = [], n = 0; for (var i = 0; i < 100; i++) n += a.push(i); [n, a.length, a[99], a.pop(), a.length, a.push(), a.push(1, 2), [].pop()].join()", "5050,100,99,99,99,99,101," },
        .{ "'use strict'; var a = [1, 2, 3], s = ''; a.pop(); a.push(4); Object.freeze(a); for (var f of ['push', 'pop']) { try { a[f](1); } catch (e) { s += e.name; } } s + a", "TypeErrorTypeError1,2,4" },
        .{ "var o = { length: 1, push: [].push, pop: [].pop }; [o.push(7), o[1], o.pop(), o.length].join()", "2,7,7,1" },
    });
}

test "a quick call costs less than any other and keeps to the budget" {
    // The second gives its function an argument that has to be converted.
    var needed: [2]usize = undefined;
    for ([_][]const u8{ "1.5", "'1.5'" }, &needed) |arg, *n| {
        var vm = try Vm.init(testing.allocator, .{});
        defer vm.deinit();
        const source = try std.fmt.allocPrint(testing.allocator, "(function () {{ for (let i = 0; i < 10000; i++) Math.floor({s}); }})()", .{arg});
        defer testing.allocator.free(source);
        _ = try vm.eval(source);
        n.* = vm.instruction_count;
        var short = try Vm.init(testing.allocator, .{ .max_instructions = n.* - 1, .min_instructions = 1 });
        defer short.deinit();
        try testing.expectError(error.InstructionLimitExceeded, short.eval(source));
    }
    try testing.expect(needed[0] < needed[1]);
}

test "hot method guards recheck the next receiver after a side exit" {
    // The same slot holds a different key after replacement. Its value is
    // also a quick binary function, so callability alone cannot guard it.
    try support.expectScripts(&.{
        .{ "var ops={step:Math.imul}; function run(){let x=1;for(let i=0;i<40;i++){x=ops.step(x,1)+1;if(i%20===10)ops={other:Math.min,step:Math.max};}return x;}run()", "41" },
        .{ "var ops={step:Math.imul}; function run(){let x=1;for(let i=0;i<40;i++){x=ops.step(x,1)+1;if(i%20===10)ops.step=(x,k)=>x+2;}return x;}run()", "99" },
        .{ "var ops={step:Math.imul}; function run(){let x=1;for(let i=0;i<40;i++){x=ops.step(x,1)+1;if(i%20===10)Object.defineProperty(ops,'step',{get(){throw 42}});}return x;}try{run()}catch(e){e}", "42" },
        .{ "var ops={step:Math.imul}; function run(){let x=1;for(let i=0;i<35;i++){x=ops.step(x,1)+1;if(i%30===10)x={valueOf(){return 100}};}return x;}run()", "124" },
    });
}

test "a method is looked up again whenever a numeric loop begins again" {
    // The property keeps its place, and what is in it is a quick function too.
    const source =
        \\var own = Math.imul, seen = [];
        \\function run() { let x = 1; for (let i = 0; i < 50; i++) { x = (Math.imul(x, 5) + 1) & 1023; } return x; }
        \\for (const other of [own, Math.max, own, Math.min, (a, b) => a + b, own]) { Math.imul = other; seen.push(run()); }
        \\seen.join();
    ;
    try support.expectScripts(&.{.{ source, "175,55,175,6,301,175" }});
}

test "register loops preserve signed zero and NaN" {
    try support.expectScripts(&.{
        .{ "function f(x){for(let i=0;i<50;i++)x=x*2;return x} [1/f(-0),1/f(0),f(NaN),f(Infinity)].join()", "-Infinity,Infinity,NaN,Infinity" },
        .{ "function f(x){for(let i=0;i<50;i++)x=x*0;return x} [1/f(-1),f(Infinity)].join()", "-Infinity,NaN" },
        .{ "function f(x){for(let i=0;i<50;i++)x=(x*3+1)&255;return x} f('4')===f(4) && f(NaN)===f(Infinity)", "true" },
    });
}
