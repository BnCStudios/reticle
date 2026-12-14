const std = @import("std");
const re = @import("regexp_ascii.zig");

fn span(start: usize, end: usize) re.Span {
    return .{ .start = start, .end = end };
}

fn expect(body: []const u8, flags: []const u8, raw: []const u8, overall: ?re.Span, captures: []const ?re.Span) !void {
    const p = try re.compile(body, flags);
    var member_work: usize = 8192;
    var span_work: usize = 8192;
    try std.testing.expectEqual(overall != null, try p.hasMatch(raw, &member_work));
    const match = try p.findMatch(raw, &span_work);
    if (overall) |wanted| {
        const found = match orelse return error.TestExpectedEqual;
        try std.testing.expectEqual(wanted, found.overall);
        try std.testing.expectEqual(captures.len, found.capture_count);
        for (captures, 0..) |group, i| try std.testing.expectEqual(group, found.captures[i]);
    } else try std.testing.expect(match == null);
}

test "RegExpAtom ranges treat bracket metacharacters and hyphens as owned class characters" {
    try expect("t[a-b|q-s]", "", "xxtr", span(2, 4), &.{});
    try expect("t[a-b|q-s]", "", "tx t|", span(3, 5), &.{});
    try expect("[-a]", "", "xx-b", span(2, 3), &.{});
    try expect("[a-]", "", "xx-b", span(2, 3), &.{});
    try expect("[()|]", "", "a(", span(1, 2), &.{});
    try expect("[\\]a]", "", "z]", span(1, 2), &.{});
}

test "RegExpAtom negation folds the positive ASCII set before complement" {
    try expect("[a-c]", "i", "zzB", span(2, 3), &.{});
    try expect("[^a]", "i", "AaZ", span(2, 3), &.{});
    try expect("[^A-C]", "i", "Acb", null, &.{});
    try expect("[^]", "", "\n", span(0, 1), &.{});
    try expect("[]", "", "anything", null, &.{});
}

test "RegExpAtom escapes consume exactly one ASCII code unit" {
    try expect("\\.(\\d{2})", "", "v.14!", span(1, 4), &.{span(2, 4)});
    try expect("\\x41\\u0042", "i", "zAb", span(1, 3), &.{});
    try expect("\\/\\t", "", "a/\tb", span(1, 3), &.{});
    try expect("[\\b]", "", "\x08z", span(0, 1), &.{});
    try expect("\\0", "", "z\x00", span(1, 2), &.{});
}

test "RegExpAtom ASCII dot and class escapes distinguish whitespace and line endings" {
    try expect("a.b", "", "a\nb a\rb a b", span(8, 11), &.{});
    try expect("[\\d\\w\\s]", "", "#\t", span(1, 2), &.{});
    try expect("\\D\\W\\S", "", "x!z", span(0, 3), &.{});
    try expect("\\s", "", "a\x0bb", span(1, 2), &.{});
    try expect("\\s", "", "a_b", null, &.{});
}

test "RegExpAtom finite atom repeats respect greedy and lazy continuation viability" {
    try expect("a[a-z]{2,4}", "", "abcdefghi", span(0, 5), &.{});
    try expect("a[a-z]{2,4}?", "", "abcdefghi", span(0, 3), &.{});
    try expect("a[a-z]{2,4}xf", "", "aabcxf", span(0, 6), &.{});
    try expect("a[a-z]{2,4}?xf", "", "aabcxf", span(0, 6), &.{});
    try expect("a??b", "", "aab", span(1, 3), &.{});
    try expect("e{1}", "", "undefined", span(3, 4), &.{});
    try expect("a{0}", "", "bc", span(0, 0), &.{});
}

test "RegExpAtom noncapturing groups preserve outer capture numbering and ordered alternatives" {
    try expect("(?:ab|cd)(\\d?)", "", "xxcd2", span(2, 5), &.{span(4, 5)});
    try expect("((?:x|y)[0-9]?)", "", "yy2", span(0, 1), &.{span(0, 1)});
    try expect("((?:x|y)[0-9]?)z", "", "yy2z", span(1, 4), &.{span(1, 3)});
}

test "RegExpAtom expansion alone consumes synthetic-node work within the existing graph" {
    var baseline_work: usize = 0;
    _ = try re.compileOwned("ab", "", &baseline_work);
    try std.testing.expectEqual(@as(usize, 0), baseline_work);
    var extra_work: usize = 11;
    const bounded = try re.compileOwned("a{16}", "", &extra_work);
    try std.testing.expectEqual(@as(usize, 0), extra_work);
    var match_work: usize = 8192;
    const actual = (try bounded.findMatch("aaaaaaaaaaaaaaaa", &match_work)).?;
    try std.testing.expectEqual(span(0, 16), actual.overall);
}
