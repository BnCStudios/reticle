//! Properties of characters, the flag `v`, names of groups, and what patterns cost.

const std = @import("std");
const js = @import("../root.zig");

const testing = std.testing;

/// Every line is a pattern, its flags, a text and all matches in it, or `!` when the
/// pattern is not valid.
fn expectMatches(cases: []const [4][]const u8) !void {
    var eng = try js.Engine.init(testing.allocator, .{ .max_instructions = 5_000_000 });
    defer eng.deinit();
    for (cases) |case| {
        const source = try std.fmt.allocPrint(testing.allocator,
            \\(() => {{ let r; try {{ r = new RegExp(String.raw`{s}`, "{s}g"); }} catch (e) {{ return e.name === "SyntaxError" ? "!" : e.name; }}
            \\return ("{s}".match(r) || ["none"]).join("|"); }})()
        , .{ case[0], case[1], case[2] });
        defer testing.allocator.free(source);
        const res = eng.eval(source) catch |err| {
            std.debug.print("{s}: {t}\n", .{ source, err });
            return err;
        };
        testing.expectEqualStrings(case[3], res.string.bytes) catch |err| {
            std.debug.print("in: /{s}/{s}\n", .{ case[0], case[1] });
            return err;
        };
    }
}

test "properties of characters" {
    try expectMatches(&.{
        .{ "\\p{Lu}+", "u", "abCD\u{c9}e1", "CD\u{c9}" },
        .{ "\\P{L}+", "u", "ab1 \u{e9}!", "1 |!" },
        .{ "\\p{General_Category=Decimal_Number}+", "u", "a12\u{0665}b", "12\u{0665}" },
        .{ "\\p{gc=punct}|\\p{digit}", "u", "a!1", "!|1" },
        .{ "\\p{Script=Greek}+", "u", "ab\u{3b1}\u{3b2}c", "\u{3b1}\u{3b2}" },
        // A sign for reading Arabic aloud is Inherited, and used with two scripts.
        .{ "\\p{sc=Arab}", "u", "\u{64b}", "none" },
        .{ "\\p{scx=Arab}", "u", "\u{64b}", "\u{64b}" },
        .{ "\\p{scx=Zinh}", "u", "\u{64b}\u{334}", "\u{334}" },
        .{ "\\p{sc=Qaai}", "u", "\u{64b}", "\u{64b}" },
        .{ "\\p{sc=Unknown}|\\p{scx=Zzzz}", "u", "a\u{e000}", "\u{e000}" },
        .{ "\\p{ID_Start}\\p{IDC}*", "u", "1ab2 \u{e9}_", "ab2|\u{e9}_" },
        .{ "\\p{ASCII}|\\P{Any}", "u", "\u{e9}a", "a" },
        .{ "\\p{Assigned}", "u", "\u{378}a", "a" },
        .{ "[\\p{Lu}\\d]+|[^\\P{Ll}]", "u", "A1b", "A1|b" },
        .{ "\\p{Lu}", "iu", "aB1", "a|B" },
        .{ "\\P{Lu}", "iu", "aB1", "a|B|1" },
        .{ "[^\\P{Lu}]", "iu", "aB1", "none" },
        .{ "\\p{Emoji_Presentation}", "u", "1\u{1F600}", "\u{1F600}" },
        .{ "\\p{Lu}", "", "p{Lu}", "p{Lu}" },
    });
    const bad = [_][]const u8{
        "\\p{lu}",    "\\p{Lu ",       "\\p",         "\\pL",          "\\p{}",          "\\p{Greek}",         "\\p{sc}",
        "\\p{sc=}",   "\\p{sc=greek}", "\\p{=Lu}",    "\\p{gc=Greek}", "\\p{ASCII=Y}",   "\\p{InGreek}",       "\\p{Block=Greek}",
        "[a-\\p{L}]", "[\\p{L}-z]",    "\\p{Hyphen}", "\\p{^Lu}",      "\\p{RGI_Emoji}", "[\\p{Basic_Emoji}]", "\\p{Line_Break}",
    };
    for (bad) |pattern| try expectMatches(&.{.{ pattern, "u", "", "!" }});
}

test "classes with the flag v" {
    try expectMatches(&.{
        .{ "[[a-z]--[aeiou]]+", "v", "hello", "h|ll" },
        .{ "[\\w&&\\p{L}&&[^x]]+", "v", "ab1xc", "ab|c" },
        .{ "[[a-c][x-z]_]+", "v", "abm_z", "ab|_z" },
        .{ "[\\p{L}--\\p{ASCII}--[\u{e9}]]", "v", "a\u{e9}\u{e8}", "\u{e8}" },
        .{ "[^[a-c]b]", "v", "abcd", "d" },
        .{ "[]", "v", "a", "none" },
        .{ "[^]", "v", "a", "a" },
        .{ "[\\&\\-\\^\\]]", "v", "a&-^]", "&|-|^|]" },
        .{ "[a&b-]", "v", "", "!" },
        .{ "[a&b]", "v", "a&", "a|&" },
        .{ "[\\b]", "v", "a\\bc", "\u{8}" },
        // Strings come before characters, and long ones before short ones.
        .{ "[a\\q{abc|ab|}]", "v", "abcabaab", "abc|ab|a|ab|" },
        .{ "[a\\q{ab}]b", "v", "abb ab", "abb|ab" },
        .{ "^[\\q{a|ab|abc}]$", "v", "abc", "abc" },
        .{ "(?<=[\\q{abc|c}])d", "v", "abcd", "d" },
        .{ "(?<=^[\\q{bc|c|abc}])d", "v", "abcd", "d" },
        .{ "[\\q{ab|c|d}--\\q{ab|c}]", "v", "abcd", "d" },
        .{ "[\\q{ab|c|d}&&[\\q{ab}d]]", "v", "abcd", "ab|d" },
        .{ "[^\\q{a}]", "v", "ab", "b" },
        .{ "[^\\q{ab}&&a]", "v", "ab", "a|b" },
        .{ "[\\q{ab}]+", "v", "ababa", "abab" },
        .{ "(?:[\\q{}])*a", "v", "aa", "a|a" },
        .{ "^\\p{RGI_Emoji}$", "v", "\u{1F468}\u{1F3FD}\u{200D}\u{1F4BB}", "\u{1F468}\u{1F3FD}\u{200D}\u{1F4BB}" },
        .{ "\\p{RGI_Emoji}", "v", "1\u{1F1E9}\u{1F1EA}\u{2764}\u{FE0F}\u{1F600}", "\u{1F1E9}\u{1F1EA}|\u{2764}\u{FE0F}|\u{1F600}" },
        .{ "[\\p{Emoji_Keycap_Sequence}--\\q{1\u{FE0F}\u{20E3}}]", "v", "1\u{FE0F}\u{20E3}2\u{FE0F}\u{20E3}", "2\u{FE0F}\u{20E3}" },
        // Without regard to case.
        .{ "[[a-z]--b]+", "iv", "ABC", "A|C" },
        .{ "[^a]", "iv", "AB", "B" },
        .{ "[[^a]&&[^b]]", "iv", "ABC", "C" },
        .{ "\\P{Lu}", "iv", "aB1", "1" },
        .{ "[^\\P{Lu}]", "iv", "aB1", "a|B" },
        .{ "[\\q{Ab|K}]", "iv", "aB\u{212A}", "aB|\u{212A}" },
        .{ "[\\W--\\s]", "iv", "\u{17F} a!", "!" },
    });
    const bad = [_][]const u8{
        "[a&&]",   "[&&a]",  "[a--]",  "[--a]",      "[a&&b--c]",         "[ab&&c]",        "[a&&bc]",          "[a-c&&b]",     "[a&&&b]",             "[a--b-c]",
        "[a!!b]",  "[(]",    "[a|b]",  "[a-]",       "[-a]",              "[{]",            "[/]",              "[z-a]",        "[[a]",                "[a]]",
        "[\\q{a]", "[\\qa]", "\\q{a}", "[^\\q{ab}]", "[^\\p{RGI_Emoji}]", "\\P{RGI_Emoji}", "[\\P{RGI_Emoji}]", "[^[\\q{ab}]]", "[^\\q{ab}--\\q{ab}]", "[\\d-a]",
    };
    for (bad) |pattern| try expectMatches(&.{.{ pattern, "v", "", "!" }});
    try expectMatches(&.{.{ "a", "uv", "", "!" }});
}

test "the flag v as script sees it" {
    var eng = try js.Engine.init(testing.allocator, .{});
    defer eng.deinit();
    const res = try eng.eval(
        \\const r = /[\p{L}--[a-z]]/gv;
        \\[r.flags, r.unicodeSets, r.unicode, "aB\u{1F600}C".replace(r, "-"), "\u{1F600}".match(/(?:)/gv).length, "\u{1F600}b".split(/(?:)/v).length].join()
    );
    try testing.expectEqualStrings("gv,true,false,a-\u{1F600}-,2,2", res.string.bytes);
}

test "names of groups are identifiers" {
    try expectMatches(&.{
        .{ "(?<\u{e9}\u{300}1>a)\\k<\u{e9}\u{300}1>", "", "aa", "aa" },
        .{ "(?<\u{20BB7}>a)", "", "a", "a" },
        .{ "(?<$\u{200D}>a)", "", "a", "a" },
        .{ "(?<\u{1F600}>a)", "", "a", "!" },
        .{ "(?<a\u{2022}>a)", "", "a", "!" },
        .{ "(?<\u{300}>a)", "u", "a", "!" },
    });
}

test "a pattern that never ends takes the instructions that are left" {
    for ([_][]const u8{
        "/(a+)+$/.test('a'.repeat(40) + '!')",
        "/^((a+)+\\1)+b$/.exec('a'.repeat(40) + 'c')",
        "/(?:[\\q{a|aa}])+$/v.test('a'.repeat(60) + '!')",
        "'a'.repeat(40).concat('!').replace(/(a|a)*$/, '')",
    }) |source| {
        var eng = try js.Engine.init(testing.allocator, .{ .max_instructions = 20_000 });
        defer eng.deinit();
        const text = try std.fmt.allocPrint(testing.allocator, "var n = 1; try {{ {s}; n = 2; }} catch (e) {{ n = 3; }}", .{source});
        defer testing.allocator.free(text);
        testing.expectError(error.InstructionLimitExceeded, eng.eval(text)) catch |err| {
            std.debug.print("in: {s}\n", .{source});
            return err;
        };
        // No more than the budget was spent, and the engine goes on with a new one.
        try testing.expect(eng.inner.instruction_count <= 20_000 + 2);
        eng.inner.instruction_count = 0;
        const after = try eng.eval("n + ':' + /(a+)+$/.exec('baa')[0]");
        try testing.expectEqualStrings("1:aa", after.string.bytes);
    }
}

test "a long match takes more steps than one instruction's worth" {
    var eng = try js.Engine.init(testing.allocator, .{});
    defer eng.deinit();
    // This was stopped after 200,000 steps, whatever the budget.
    const res = try eng.eval("String(/x*y/.test('x'.repeat(2000)))");
    try testing.expectEqualStrings("false", res.string.bytes);
}

test "a literal is compiled once and makes a new object each time" {
    var eng = try js.Engine.init(testing.allocator, .{ .max_instructions = 60_000 });
    defer eng.deinit();
    const res = try eng.eval(
        \\const f = () => /\p{L}[\p{Lu}\p{Nd}]/gu;
        \\const a = f(), b = f();
        \\a.lastIndex = 5; a.extra = 1; a.compile("z");
        \\let n = 0;
        \\for (let i = 0; i < 1000; i++) if (f().test("aB")) n++;
        \\[a !== b, b.lastIndex, b.extra, String(b) === String(f()), String(a), n].join()
    );
    try testing.expectEqualStrings("true,0,,true,/z/,1000", res.string.bytes);
}

test "a pattern cannot ask for boundless tables" {
    var eng = try js.Engine.init(testing.allocator, .{ .max_instructions = 5_000_000 });
    defer eng.deinit();
    const res = try eng.eval(
        \\const make = (part, n, flags) => { try { new RegExp(part(n), flags); return "made"; } catch (e) { return e.name; } };
        \\[make(n => "\\p{L}".repeat(n), 10000, "u"), make(n => "[" + "\\p{L}".repeat(n) + "]", 10000, "u"),
        \\ make(n => "[".repeat(n) + "a" + "]".repeat(n), 30000, "v"), make(n => "[\\p{L}" + "--[a]".repeat(n) + "]", 10000, "v"),
        \\ make(n => "\\p{RGI_Emoji}".repeat(n), 4000, "v"), make(n => "[" + "ab".repeat(n) + "]", 30000, "iv")].join()
    );
    try testing.expectEqualStrings("made,SyntaxError,made,SyntaxError,SyntaxError,made", res.string.bytes);
}

fn workload(allocator: std.mem.Allocator) anyerror!void {
    for ([_][2][]const u8{ .{ "[[\\q{ab|abc|}\\p{Emoji_Keycap_Sequence}]--\\q{ab}]\\p{Lu}", "v" }, .{ "(?<=[\\q{ab|b}])\\P{scx=Grek}", "iv" } }) |case| {
        var compiled = try js.regexp.compile(allocator, case[0], case[1]);
        defer compiled.deinit(allocator);
        const found = try js.regexp.exec(allocator, &compiled, "abcX", 0, .{});
        try testing.expect(found != null);
    }
}

test "a failed allocation in a class leaks nothing" {
    try testing.checkAllAllocationFailures(testing.allocator, workload, .{});
}
