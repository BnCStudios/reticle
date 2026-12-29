//! Where `/` divides and where it begins a regular expression.

const std = @import("std");
const js = @import("../root.zig");
const support = @import("support.zig");

const testing = std.testing;

const helpers = "var a = 8, g = 2, i = 1, o = { if: 8, of: 8, function: 8, default: 8, return: 8, typeof: 8, with: (x) => x, x: 8 }, out = 'none';\n";

/// Code in which `/2/g` divides: it puts 2 into `out`, once for each time.
const divides = [_][]const u8{
    "out = a /2/g;",
    "out = 8 /2/g;",
    "out = '8' /2/g;",
    "out = `8` /2/g;",
    "out = `${8}` /2/g;",
    "out = (a) /2/g;",
    "out = [8] /2/g;",
    "out = Number(8) /2/g;",
    "out = { valueOf: () => 8 } /2/g;",
    "out = function () {} /2/g; out = out !== out ? 2 : 0;",
    "out = (1, function () {} /2/g); out = out !== out ? 2 : 0;",
    "out = 1 + function f() {} /2/g; out = out !== out ? 2 : 0;",
    "out = { a: function () {} /2/g }.a; out = out !== out ? 2 : 0;",
    "out = typeof function () {} /2/g; out = out !== out ? 2 : 0;",
    "out = (class {} /2/g); out = out !== out ? 2 : 0;",
    "out = o.if /2/g;",
    "out = o.of /2/g;",
    "out = o?.function /2/g;",
    "out = o.default /2/g;",
    "out = o.return /2/g;",
    "out = o.typeof /2/g;",
    "out = o\n.typeof\n/2/g;",
    "out = o.with(8) /2/g;",
    "out = o.x /2/g;",
    "out = o['x'] /2/g;",
    "out = a++ /2/g;",
    "out = a-- /2/g;",
    "out = a\n/2/g;",
    "out = a /* */ /2/g;",
    "out = (function () { return this /2/g; }).call(8);",
    "out = true /2/g * 8;",
    "out = null /2/g + 2;",
    "out = 8n /2n/BigInt(g); out = Number(out);",
    "class A { #p = 8; m() { return this.#p /2/g; } } out = new A().m();",
    "var of = 8; out = of /2/g;",
    "var of = 8; for (out = of /2/g; false;) ;",
    "var of = 8; for (var x = of /2/g; false;) ; out = x;",
    "var of = 8; if (of /2/g) out = 2;",
    "var async = 8, get = 8, let_ = 8; out = async /2/g; out = get /2/g; out = let_ /2/g;",
    "var await = 8, yield = 8; out = await /2/g; out = yield /2/g;",
    "a /=2/g; out = a / 4;",
    "out = `${a /2/g}` * 1;",
    "out = `${{ a: 8 }.a /2/g}` * 1;",
};

/// Code in which `/a/` is a regular expression that puts true into `out`.
const begins = [_][]const u8{
    "/a/.exec('a') && (out = true);",
    "out = /a/.test('a');",
    "out = (/a/.test('a'));",
    "out = [/a/][0].test('a');",
    "out = 1, /a/.test('a') && (out = true);",
    "out = !/b/.test('a');",
    "out = { a: /a/ }.a.test('a');",
    "out = i ? /a/.test('a') : /a/.test('b');",
    "out = i && /a/.test('a');",
    "out = i + /a/.test('a') === 2;",
    "out = (() => /a/)().test('a');",
    "out = (() => { return /a/; })().test('a');",
    "out = typeof /a/ === 'object';",
    "out = 'source' in /a/;",
    "out = o instanceof Object, /a/.test('a');",
    "switch (1) { case /a/.lastIndex + 1: out = true; }",
    "switch (1) { case 1: /a/.test('a') && (out = true); }",
    "switch (1) { default: /a/.test('a') && (out = true); }",
    "switch (1) { case 1: { } /a/.test('a') && (out = true); }",
    "try { throw /a/; } catch (e) { out = e.test('a'); }",
    "out = `${/a/.test('a')}` === 'true';",
    "a\n; /a/.test('a') && (out = true);",
    "if (i) /a/.test('a') && (out = true);",
    "if (0) ; else /a/.test('a') && (out = true);",
    "while (i) /a/.test('a') && (out = true, i = 0);",
    "do /a/.test('a') && (out = true); while (0);",
    "for (; i; i = 0) /a/.test('a') && (out = true);",
    "for (var x of [1]) /a/.test('a') && (out = true);",
    "with (o) /a/.test('a') && (out = true);",
    "label: /a/.test('a') && (out = true);",
    "{ } /a/.test('a') && (out = true);",
    "if (i) { } /a/.test('a') && (out = true);",
    "function f() { } /a/.test('a') && (out = true);",
    "try { } finally { } /a/.test('a') && (out = true);",
    "for (var x of /a/.exec('a')) out = x === 'a';",
    "for (var [x] of /a/.exec('a')) out = x === 'a';",
    "for (var { x } of /a/.exec('a')) out = true;",
    "for (o.default of /a/.exec('a')) out = o.default === 'a';",
    "for (o.x of /a/.exec('a')) out = o.x === 'a';",
    "for (o['x'] of /a/.exec('a')) out = o.x === 'a';",
    "for ((o.x) of /a/.exec('a')) out = o.x === 'a';",
    "var of; for (of of /a/.exec('a')) out = of === 'a';",
    "if (o.function) if (true) /a/.test('a') && (out = true);",
    "if (o?.function) while (i) /a/.test('a') && (out = true, i = 0);",
    "class C { function = 1\n } if (true) /a/.test('a') && (out = true);",
    "class C { static function\n } if (true) /a/.test('a') && (out = true);",
    "class C { function } if (true) /a/.test('a') && (out = true);",
    "if (o.return) { } /a/.test('a') && (out = true);",
    "(function () { return\nfunction f() { } /a/.test('a'); })(); out = true;",
    "(function () { return\n{ } /a/.test('a'); })(); out = true;",
    "for (;;) { break\n{ } /a/.test('a'); } out = true;",
    "for (; i; i = 0) { continue\n{ } /a/.test('a'); } out = true;",
    "(function () { return function f() { } /g /1; })(); (async () => { for await (var x of /a/.exec('a')) ; for await (x of []) /a/.test('a'); })(); out = true;",
    "out = /[/]a/.test('/a');",
    "out = /=a/.test('=a');",
};

test "a slash divides after an operand and begins a regular expression elsewhere" {
    var failed = false;
    for ([_]struct { []const []const u8, []const u8 }{ .{ &divides, "2" }, .{ &begins, "true" } }) |list| {
        for (list[0]) |source| {
            var vm = try js.vm.Vm.init(testing.allocator, .{});
            defer vm.deinit();
            _ = try vm.eval(helpers);
            const thrown = try support.scriptText(&vm, source);
            vm.thrown = null;
            const got = try support.scriptText(&vm, "String(out)");
            if (std.mem.eql(u8, list[1], got)) continue;
            std.debug.print("{s}\n  expected {s}\n  got      {s} {s}\n", .{ source, list[1], got, thrown });
            failed = true;
        }
    }
    try testing.expect(!failed);
}
