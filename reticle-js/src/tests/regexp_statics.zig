//! `RegExp.$1` and the other properties that the last match sets.

const std = @import("std");
const js = @import("../root.zig");

const testing = std.testing;

fn expectText(source: []const u8, expected: []const u8) !void {
    var eng = try js.Engine.init(testing.allocator, .{});
    defer eng.deinit();
    const res = try eng.eval(source);
    testing.expectEqualStrings(expected, res.string.bytes) catch |err| {
        std.debug.print("in: {s}\n", .{source});
        return err;
    };
}

const show =
    \\const show = () => [RegExp.$1, RegExp.$2, RegExp.$9, RegExp.lastMatch, RegExp.lastParen, RegExp.leftContext,
    \\ RegExp.rightContext, RegExp.input].join("|");
    \\
;

test "every match that is found is remembered" {
    for ([_][2][]const u8{
        .{ "show()", "|||||||" },
        .{ "/(b)(c)?/.exec('abd'); show()", "b|||b||a|d|abd" },
        .{ "/(b)(c)/.test('abcd'); /x(y)/.test('abc'); show()", "b|c||bc|c|a|d|abcd" },
        .{ "/(b)(c)/.test('abcd'); /./.test('zyxw'); show()", "|||z|||yxw|zyxw" },
        .{ "/(.)(.)(.)(.)(.)(.)(.)(.)(.)(.)(.)/.test('abcdefghijkl'); show()", "a|b|i|abcdefghijk|k||l|abcdefghijkl" },
        .{ "'a1b2c'.replace(/([a-z])(\\d)/g, '-'); show()", "b|2||b2|2|a1|c|a1b2c" },
        .{ "'a1b2c'.match(/\\d/g); show()", "|||2||a1b|c|a1b2c" },
        .{ "'a,b;c'.split(/([,;])/); show()", ";|||;|;|a,b|c|a,b;c" },
        .{ "'xaby'.search(/(a)(b)/); show()", "a|b||ab|b|x|y|xaby" },
        .{ "[...'k1k2'.matchAll(/k(.)/g)]; show()", "2|||k2|2|k1||k1k2" },
        .{ "/\u{e9}(.)/.exec('\u{65e5}\u{e9}\u{672c}!'); show()", "\u{672c}|||\u{e9}\u{672c}|\u{672c}|\u{65e5}|!|\u{65e5}\u{e9}\u{672c}!" },
        // Strings are no patterns here.
        .{ "/(b)/.test('abc'); 'xyz'.replace('y', ''); 'x,y'.split(','); show()", "b|||b|b|a|c|abc" },
        .{ "'abc'.replace(/(b)/, () => RegExp.$1 + RegExp['$`'] + RegExp[\"$'\"] + RegExp['$&'] + RegExp['$+'] + RegExp.$_)", "abacbbabcc" },
    }) |case| {
        const source = try std.mem.concat(testing.allocator, u8, &.{ show, case[0] });
        defer testing.allocator.free(source);
        try expectText(source, case[1]);
    }
}

test "a split remembers the matches that it splits at" {
    for ([_][2][]const u8{
        .{ "'abc'.split(R(/$/))", "x|x" },
        .{ "'abc'.split(R(/(q)/))", "x|x" },
        .{ "'abc'.split(R(/(b)/), 0)", "x|x" },
        .{ "''.split(R(/$/))", "|" },
        .{ "''.split(R(/(a)/))", "x|x" },
        .{ "'abc'.split(R(/(b)|$/))", "b|abc" },
        .{ "'abcd'.split(R(/([bc])/), 1)", "b|abcd" },
        .{ "'abc'.split(R(/(?=(c))|$/))", "c|abc" },
        .{ "'abc'.split(R(/(?:)/))", "|abc" },
        .{ "'a\\nb'.split(R(/($)/m))[0]", "|a\nb" },
    }) |case| {
        // Without and with a property that makes it go the long way.
        inline for (.{ "re", "Object.assign(re, { own: 1 })" }) |made| {
            const source = try std.mem.concat(testing.allocator, u8, &.{ "const R = re => ", made, "; /(x)/.test('x'); ", case[0], "; RegExp.$1 + '|' + RegExp.input" });
            defer testing.allocator.free(source);
            errdefer std.debug.print("{s}\n", .{source});
            try expectText(source, case[1]);
        }
    }
}

test "only the input can be set" {
    try expectText(
        \\/(b)/.test("abc");
        \\RegExp.$1 = "q"; RegExp.lastMatch = "q"; RegExp.input = 123456;
        \\const first = [RegExp.$1, RegExp.lastMatch, RegExp.$_, typeof RegExp.$_, RegExp.leftContext];
        \\/c/.test("cc");
        \\class Mine extends RegExp {}
        \\let thrown;
        \\try { RegExp.input = { toString() { throw 7; } }; } catch (e) { thrown = e; }
        \\[...first, RegExp.input, Mine.lastMatch, thrown].join()
    , "b,b,123456,string,a,cc,c,7");
}

test "they are properties as in Chrome" {
    try expectText(
        \\const names = Object.getOwnPropertyNames(RegExp).filter(n => !["length", "name", "prototype"].includes(n));
        \\const d = Object.getOwnPropertyDescriptor(RegExp, "$&"), i = Object.getOwnPropertyDescriptor(RegExp, "$_");
        \\[names.join(" "), d.get.name, d.set.name, d.set.length, i.get.length, d.enumerable, d.configurable, d.set.call(1)].join()
    , "input $_ lastMatch $& lastParen $+ leftContext $` rightContext $' $1 $2 $3 $4 $5 $6 $7 $8 $9 escape,get $&,set $&,1,0,false,true,");
}

test "a collection leaves what the last match was made in" {
    var eng = try js.Engine.init(testing.allocator, .{ .heap = .{ .stress = true } });
    defer eng.deinit();
    const res = try eng.eval(
        \\const mk = n => { const a = []; for (let i = 0; i < 5; i++) a.push({ n, i, s: "s" + n + i }); return a; };
        \\const churn = () => { for (let i = 0; i < 20; i++) mk(i); };
        \\(() => { /(b.)(c.*)/.exec("a" + "b1" + "c" + mk(1).length); })();
        \\churn();
        \\const first = [RegExp.$1, RegExp.$2, RegExp.leftContext, RegExp.input];
        \\(() => { RegExp.input = "x" + mk(2).length; })();
        \\churn();
        \\const second = "k1l2".replace(/[a-z](\d)/g, (m, d) => { churn(); return d + RegExp["$&"]; });
        \\(() => { RegExp.input = "y" + mk(3).length; })();
        \\churn();
        \\[...first, second, RegExp.$_, RegExp["$`"]].join()
    );
    try testing.expectEqualStrings("b1,c5,a,ab1c5,1l22l2,y5,k1", res.string.bytes);
}
