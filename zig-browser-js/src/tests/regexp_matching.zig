//! Patterns against the matcher itself.

const std = @import("std");
const js = @import("../root.zig");

const regexp = js.regexp;
const testing = std.testing;

/// The match and its groups with `,` between them and `-` for those that are
/// not set; null when there is no match.
fn run(pattern: []const u8, flags: []const u8, input: []const u8) !?[]u8 {
    var compiled = try regexp.compile(testing.allocator, pattern, flags);
    defer compiled.deinit(testing.allocator);
    var steps: usize = 0;
    // The text as UTF-16 where it is not ASCII.
    const wide = try std.unicode.wtf8ToWtf16LeAlloc(testing.allocator, input);
    defer testing.allocator.free(wide);
    const units: js.value.string.Units = if (wide.len == input.len) .{ .ascii = input } else .{ .wide = wide };
    const m = try regexp.execCounted(testing.allocator, &compiled, units, 0, false, .{}, &steps) orelse return null;
    defer m.deinit(testing.allocator);
    var out: std.ArrayListUnmanaged(u8) = .empty;
    errdefer out.deinit(testing.allocator);
    for (m.captures, 0..) |span, i| {
        if (i > 0) try out.append(testing.allocator, ',');
        const text = try std.unicode.wtf16LeToWtf8Alloc(testing.allocator, if (span.isMatched()) wide[span.start..span.end] else &.{'-'});
        defer testing.allocator.free(text);
        try out.appendSlice(testing.allocator, text);
    }
    return try out.toOwnedSlice(testing.allocator);
}

const Case = struct { []const u8, []const u8, []const u8, ?[]const u8 };

fn expectAll(cases: []const Case) !void {
    for (cases) |case| {
        const got = try run(case[0], case[1], case[2]);
        defer if (got) |text| testing.allocator.free(text);
        errdefer std.debug.print("/{s}/{s} on \"{s}\": {?s}\n", .{ case[0], case[1], case[2], got });
        if (case[3]) |wanted| {
            try testing.expectEqualStrings(wanted, got orelse return error.NoMatch);
        } else try testing.expect(got == null);
    }
}

test "repetition" {
    try expectAll(&.{
        .{ "a*b", "", "aaab", "aaab" },
        .{ "a*?b", "", "aaab", "aaab" },
        .{ "<.+>", "", "<a><b>", "<a><b>" },
        .{ "<.+?>", "", "<a><b>", "<a>" },
        .{ "a{2}", "", "aaa", "aa" },
        .{ "a{2,}", "", "aaaa", "aaaa" },
        .{ "a{2,3}?a", "", "aaaa", "aaa" },
        .{ "a{0}b", "", "ab", "b" },
        .{ "(a){0}b\\1", "", "ab", "b,-" },
        .{ "(?:ab){2,3}", "", "abababab", "ababab" },
        .{ "(?:ab){2,3}?", "", "abababab", "abab" },
        .{ "(?:ab){3}", "", "abab", null },
        .{ "x{99999999999}", "", "xxx", null },
        .{ "(?:xy){99999999999,}", "", "xyxy", null },
        // What a group had in the repetition before is forgotten.
        .{ "(z)((a+)?(b+)?(c))*", "", "zaacbbbcac", "zaacbbbcac,z,ac,a,-,c" },
        // A repetition that matches nothing does not count.
        .{ "(a*)*", "", "b", ",-" },
        .{ "(a*)?", "", "b", ",-" },
        .{ "(?:a?)*?b", "", "ab", "ab" },
        .{ "(?=(a+))a*b\\1", "", "baaabac", "aba,a" },
        .{ "(?:a*?|b){2,}c", "", "abc", "abc" },
        .{ "(|a){3}b", "", "aab", "aab,a" },
        // Characters are given back whole.
        .{ ".*\u{e9}", "", "a\u{20ac}\u{e9}\u{1f600}\u{e9}\u{20ac}", "a\u{20ac}\u{e9}\u{1f600}\u{e9}" },
        .{ "\u{1f600}{2}", "u", "\u{1f600}\u{1f600}", "\u{1f600}\u{1f600}" },
    });
}

test "groups, alternatives and back references" {
    try expectAll(&.{
        .{ "((a)|(ab))((c)|(bc))", "", "abc", "abc,a,a,-,bc,-,bc" },
        .{ "a|ab", "", "abc", "a" },
        .{ "(?:|a)b", "", "ab", "ab" },
        .{ "(a)|b", "", "b", "b,-" },
        .{ "(\\w+) \\1", "", "one two two", "two two,two" },
        .{ "(a)\\1", "i", "aA", "aA,a" },
        .{ "\\1(a)", "", "aa", "a,a" },
        .{ "(a\\1)", "", "aa", "a,a" },
        .{ "(?<year>\\d+)-(?<month>\\d+)", "", "on 2024-12", "2024-12,2024,12" },
        .{ "\\k<a>(?<a>x)", "", "x", "x,x" },
        .{ "(?<a>.)\\k<a>", "", "abb", "bb,b" },
        .{ "(?<\\u0061>.)\\k<a>", "", "abb", "bb,b" },
        .{ "(?:(?<a>x)|(?<a>y))\\k<a>", "", "xyy", "yy,-,y" },
        .{ "(?:(?:(?<a>x)|(?<a>y))\\k<a>){2}", "", "xxyy", "xxyy,-,y" },
        .{ "(?<a>x)|(?:(?<a>y)|z)", "", "z", "z,-,-" },
    });
}

test "assertions" {
    try expectAll(&.{
        .{ "^b", "", "a\nb", null },
        .{ "^b", "m", "a\nb", "b" },
        .{ "a$", "m", "a\u{2028}b", "a" },
        .{ "\\bb", "", "ab b", "b" },
        .{ "a\\Bb", "", "ab", "ab" },
        .{ "a(?=b)", "", "acab", "a" },
        .{ "a(?!c)", "", "acab", "a" },
        .{ "(?=(a+))", "", "baa", ",aa" },
        .{ "(?=(a+))a\\1", "", "aa", null },
        .{ "(.*?)a(?!(a+)b\\2c)\\2(.*)", "", "baaabaac", "baaabaac,ba,-,abaac" },
        .{ "(?<=\\$)\\d+", "", "1 $23", "23" },
        .{ "(?<!\\$)\\b\\d+", "", "$1 23", "23" },
        // Looking behind matches from right to left.
        .{ "(?<=(\\d+)(\\d+))$", "", "1053", ",1,053" },
        .{ "(?<=\\1(\\w))d", "i", "abcCd", "d,C" },
        .{ "(?<=\\1(\\w))d", "", "abcCd", null },
        .{ "(?<=([abc]+)).\\1", "", "abcdbcabc", "abc,bc" },
        .{ "(?<=(?:ab){2})c", "", "abcababc", "c" },
        .{ "(?<=a(?=([^a]{2})d)\\w{3})\\w\\1", "", "abcdxbc", "xbc,bc" },
        .{ "(?<=\u{1f600}.)x", "", "\u{1f600}\u{e9}x", "x" },
        .{ "(?<!^.*)b", "", "ab", null },
        .{ "(?:(?=a)a)+?b", "", "aab", "aab" },
    });
}

test "characters and classes" {
    try expectAll(&.{
        .{ ".", "", "\n\r\u{2028}\u{2029}\u{e9}", "\u{e9}" },
        .{ ".", "s", "\n", "\n" },
        .{ "[^x]", "", "x\u{20ac}", "\u{20ac}" },
        .{ "[\u{e9}-\u{20ac}]+", "", "a\u{fa}\u{20ac}", "\u{fa}\u{20ac}" },
        .{ "[]", "", "a", null },
        .{ "[^]", "", "\n", "\n" },
        .{ "[a-c-e]+", "", "d-eab", "-eab" },
        .{ "[\\d-x]+", "", "1-x2y", "1-x2" },
        .{ "[-a]+[a-]", "", "a-a", "a-a" },
        .{ "\\s+", "", "a\u{a0}\u{feff}\u{3000}b", "\u{a0}\u{feff}\u{3000}" },
        .{ "[\\W]", "", "a_0\u{17f}", "\u{17f}" },
        .{ "[\\b]\\cA[\\c_]\\x41\\u0042\\0", "", "\x08\x01\x1fAB\x00", "\x08\x01\x1fAB\x00" },
        .{ "\\101\\8\\c\\x4\\u004\\k", "", "A8\\cx4u004k", "A8\\cx4u004k" },
        .{ "a{,2}{x}]", "", "a{,2}{x}]", "a{,2}{x}]" },
        .{ "a{,2}x]", "", "a{,2}x]", "a{,2}x]" },
        .{ "\\u{1F600}", "u", "\u{1f600}", "\u{1f600}" },
        .{ "\\ud83d\\ude00", "u", "\u{1f600}", "\u{1f600}" },
        .{ "\\u{2}", "", "uu", "uu" },
        .{ "(?=a){0}b", "", "b", "b" },
    });
}

test "case" {
    try expectAll(&.{
        .{ "\u{e9}\u{3c3}", "i", "\u{c9}\u{3c2}", "\u{c9}\u{3c2}" },
        .{ "[\u{e0}-\u{ea}]", "i", "\u{c9}", "\u{c9}" },
        .{ "[^x]", "i", "Xx", null },
        .{ "\u{212a}", "i", "k", null },
        .{ "\u{212a}", "iu", "k", "k" },
        .{ "[a-z]", "iu", "\u{17f}", "\u{17f}" },
        .{ "\\w", "iu", "\u{17f}", "\u{17f}" },
        .{ "\\W", "iu", "\u{17f}sS", null },
        .{ "\\w", "i", "\u{17f}", null },
        .{ "a\\b", "iu", "a\u{17f}", null },
        .{ "\u{df}", "i", "\u{1e9e}", null },
        .{ "\u{df}", "iu", "\u{1e9e}", "\u{1e9e}" },
        .{ "\u{10400}", "iu", "\u{10428}", "\u{10428}" },
        .{ "[_-a]", "i", "A", "A" },
        .{ "[^\\W]", "iu", "\u{212a}", "\u{212a}" },
    });
}

test "modifiers" {
    try expectAll(&.{
        .{ "a(?i:b)c", "", "aBc", "aBc" },
        .{ "a(?i:b)c", "", "aBC", null },
        .{ "a(?-i:b)c", "i", "AbC", "AbC" },
        .{ "a(?-i:b)c", "i", "ABC", null },
        .{ "(?s-i:.a(?i:b))c", "i", "\naBC", "\naBC" },
        .{ "(?m:^a$)", "", "b\na\nb", "a" },
        .{ "(?i:(a)|b)\\1", "", "Aa", null },
        .{ "(?i:x|(?-i:y))z", "", "Yz Xz", "Xz" },
        .{ "(?i-:a)", "", "A", "A" },
    });
}

test "a sticky pattern matches only where it starts" {
    var compiled = try regexp.compile(testing.allocator, "b", "y");
    defer compiled.deinit(testing.allocator);
    try testing.expect(try regexp.exec(testing.allocator, &compiled, "ab", 0, .{}) == null);
    try testing.expectEqual(regexp.Span{ .start = 1, .end = 2 }, (try regexp.exec(testing.allocator, &compiled, "ab", 1, .{})).?);
}

test "patterns that are not valid" {
    const always = [_][]const u8{
        "*",                 "a**",           "a{2,1}",   "{1}",       "a|{1,}",    "(",            ")",             "(?",                   "(?a)",
        "[",                 "[a",            "[b-a]",    "\\",        "[\\",       "(?<a",         "(?<>a)",        "(?<1a>.)",             "(?<a>.)(?<a>.)",
        "^*",                "\\b+",          "(?<=a)*",  "(?<!a){2}", "(?<a>\\k)", "(?<a>.)[\\k]", "(?<a>.)\\k<b>", "(?<a b>.)",            "(?<a>(?<a>.))",
        "(?ii:a)",           "(?-:a)",        "(?i-i:a)", "(?g:a)",    "(?i",       "(?i--m:a)",    "(?i)",          "(?:(?<a>.)|b)(?<a>.)", "a{99999999999999999999,1}",
        "(?<\\u{110000}>.)", "(?<\\ud800>.)", "(?I:a)",
    };
    for (always) |pattern| for ([_][]const u8{ "", "u" }) |flags| {
        errdefer std.debug.print("/{s}/{s}\n", .{ pattern, flags });
        try testing.expectError(error.InvalidPattern, regexp.compile(testing.allocator, pattern, flags));
    };
    const with_unicode = [_][]const u8{
        "{",     "}",      "]",        "a{",   "a{1",    "a{,1}", "\\a",   "\\-",         "\\c",     "\\c1",    "\\01",
        "\\1",   "(a)\\2", "\\8",      "\\x1", "\\u1",   "\\u{",  "\\u{}", "\\u{110000}", "[\\d-a]", "[a-\\d]", "[\\1]",
        "[\\B]", "(?=a)*", "(?!a){1}", "\\k",  "\\k<a>", "[\\c]", "\\p",   "\\_",
    };
    for (with_unicode) |pattern| {
        errdefer std.debug.print("/{s}/\n", .{pattern});
        try testing.expectError(error.InvalidPattern, regexp.compile(testing.allocator, pattern, "u"));
        var compiled = try regexp.compile(testing.allocator, pattern, "");
        compiled.deinit(testing.allocator);
    }
    for ([_][]const u8{ "gg", "x", "uiu", "G" }) |flags| {
        try testing.expectError(error.InvalidFlags, regexp.compile(testing.allocator, "a", flags));
    }
}

fn repeated(text: []const u8, count: usize) ![]u8 {
    const all = try testing.allocator.alloc(u8, text.len * count);
    for (0..count) |i| @memcpy(all[i * text.len ..][0..text.len], text);
    return all;
}

test "deep and long patterns take no native stack and little memory" {
    const depth = 10_000;
    const opened = try repeated("(", depth);
    defer testing.allocator.free(opened);
    const closed = try repeated(")*", depth);
    defer testing.allocator.free(closed);
    const deep = try std.mem.concat(testing.allocator, u8, &.{ opened, "a", closed });
    defer testing.allocator.free(deep);
    var compiled = try regexp.compile(testing.allocator, deep, "");
    defer compiled.deinit(testing.allocator);
    try testing.expectEqual(depth + 1, compiled.capture_count);

    const long = try repeated("a", regexp.MAX_PATTERN_BYTES + 1);
    defer testing.allocator.free(long);
    try testing.expectError(error.PatternTooLarge, regexp.compile(testing.allocator, long, ""));
}

test "repeated characters need no more places to go back to than one" {
    const text = try testing.allocator.alloc(u8, 50_000);
    defer testing.allocator.free(text);
    @memset(text, 'a');
    for ([_][]const u8{ "^a*$", "^.*?$", "^[^b]+a$", "^a*(?<=^a*)$" }) |pattern| {
        var compiled = try regexp.compile(testing.allocator, pattern, "");
        defer compiled.deinit(testing.allocator);
        const found = try regexp.exec(testing.allocator, &compiled, text, 0, .{ .max_backtrack_bytes = 2000 });
        try testing.expectEqual(text.len, found.?.end);
    }
}

test "a search that finds nothing is counted" {
    const text = try repeated("a", 4096);
    defer testing.allocator.free(text);
    for ([_][]const u8{ "b", "a*b", "(?:a|a)*b", "(?=a*)b", "(a*)\\1b" }) |pattern| {
        var compiled = try regexp.compile(testing.allocator, pattern, "");
        defer compiled.deinit(testing.allocator);
        try testing.expectError(error.RegExpBudgetExceeded, regexp.exec(testing.allocator, &compiled, text, 0, .{ .max_steps = 100 }));
    }
}

fn exhausted(allocator: std.mem.Allocator) !void {
    var compiled = try regexp.compile(allocator, "(?<a>x|[^\\d\u{e9}]+)*?(?<=(?!z)(y){2,3})\\k<a>|(?<a>b)", "iu");
    defer compiled.deinit(allocator);
    try testing.expect(try regexp.exec(allocator, &compiled, "xxyyB", 0, .{}) != null);
}

test "a failed allocation leaks nothing" {
    try testing.checkAllAllocationFailures(testing.allocator, exhausted, .{});
}
