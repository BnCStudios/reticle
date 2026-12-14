const std = @import("std");
const regex = @import("regexp_ascii.zig");
const flags = @import("regexp_ascii_flags.zig");

fn span(start: usize, end: usize) regex.Span {
    return .{ .start = start, .end = end };
}

fn expect(body: []const u8, mode: []const u8, subject: []const u8, search: regex.Search, want: ?regex.Span) !void {
    const program = try regex.compile(body, mode);
    var budget: usize = 200_000;
    const actual = try program.findMatchFrom(subject, search, &budget);
    const found: ?regex.Span = if (actual) |m| m.overall else null;
    try std.testing.expectEqual(want, found);
}

test "RegExpCursor finite matching starts where requested and never skips for sticky" {
    try expect("a", "g", "abba", .{ .start = 1 }, span(3, 4));
    try expect("a", "y", "abba", .{ .start = 1, .anchored = true }, null);
    try expect("a", "gy", "abba", .{ .start = 3, .anchored = true }, span(3, 4));
    try expect("a", "g", "abba", .{ .start = 4 }, null);
    try expect("a", "g", "abba", .{ .start = 5 }, null);
}

test "RegExpCursor absolute input and word edges use the complete subject" {
    try expect("^b", "gy", "ab", .{ .start = 1, .anchored = true }, null);
    try expect("\\bb", "gy", "ab", .{ .start = 1, .anchored = true }, null);
    try expect("\\Bb", "gy", "ab", .{ .start = 1, .anchored = true }, span(1, 2));
    try expect("^b", "my", "a\nb", .{ .start = 2, .anchored = true }, span(2, 3));
    try expect("b$", "gy", "ab", .{ .start = 1, .anchored = true }, span(1, 2));
    try expect("$", "y", "ab", .{ .start = 1, .anchored = true }, null);
    try expect("$", "g", "ab", .{ .start = 1 }, span(2, 2));
}

test "RegExpCursor nullable paths retain endpoint and branch priority without advancing" {
    try expect("(|x)", "gy", "abc", .{ .start = 3, .anchored = true }, span(3, 3));
    try expect("(b|)", "y", "ab", .{ .start = 1, .anchored = true }, span(1, 2));
    try expect("a*", "g", "abc", .{ .start = 3 }, span(3, 3));
    try expect("a*", "y", "abc", .{ .start = 2, .anchored = true }, span(2, 2));
}

test "RegExpCursor consuming loops reconstruct absolute captures across fixed windows" {
    var subject: [1024]u8 = @splat('!');
    @memset(subject[274..890], 'a');
    subject[890] = ':';
    const program = try regex.compile("(a+):", "gy");
    var budget: usize = 200_000;
    const found = (try program.findMatchFrom(&subject, .{ .start = 502, .anchored = true }, &budget)) orelse
        return error.ExpectedMatch;
    try std.testing.expectEqual(span(502, 891), found.overall);
    try std.testing.expectEqual(@as(?regex.Span, span(502, 890)), found.captures[0]);
    try expect("(a+):", "gy", &subject, .{ .start = 273, .anchored = true }, null);
    try expect("(a+):", "g", &subject, .{ .start = 273 }, span(274, 891));
}

test "RegExpCursor offset does not exempt rejected prefixes or the normal work budget" {
    const program = try regex.compile("a", "gy");
    var budget: usize = 200;
    try std.testing.expectError(error.UnsupportedSubject, program.findMatchFrom("\xc3\xa9a", .{ .start = 2, .anchored = true }, &budget));
    try std.testing.expectError(error.UnsupportedSubject, program.findMatchFrom("\xc3\xa9a", .{ .start = 8 }, &budget));
    budget = 1;
    try std.testing.expectError(error.WorkLimit, program.findMatchFrom("abc", .{ .start = 2 }, &budget));
}

test "RegExpCursor one flag decoder separates invalid from unsupported behaviors" {
    const info = try flags.decode("ymgi");
    try std.testing.expect(info.global and info.ignore_case and info.multiline and info.sticky);
    try std.testing.expectError(error.InvalidFlags, flags.validate("yy"));
    try std.testing.expectError(error.InvalidFlags, flags.validate("uv"));
    try std.testing.expectError(error.InvalidFlags, flags.validate("s?"));
    try std.testing.expectError(error.UnsupportedFlags, flags.validate("sy"));
    try std.testing.expectError(error.UnsupportedFlags, flags.validate("du"));
}
