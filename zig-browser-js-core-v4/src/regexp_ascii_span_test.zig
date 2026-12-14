//! Authored ordinary ASCII observations. No JS runtime or archived inputs.
const std = @import("std");
const re = @import("regexp_ascii.zig");

fn span(start: usize, end: usize) re.Span {
    return .{ .start = start, .end = end };
}

fn verify(pattern: []const u8, flags: []const u8, input: []const u8, overall: re.Span, captures: []const ?re.Span) !void {
    const program = try re.compile(pattern, flags);
    var work: usize = 8192;
    const found = (try program.findMatch(input, &work)) orelse return error.TestExpectedEqual;
    try std.testing.expect(work < 8192);
    try std.testing.expectEqual(overall, found.overall);
    try std.testing.expectEqual(captures.len, found.capture_count);
    try std.testing.expectEqualSlices(?re.Span, captures, found.captures[0..found.capture_count]);
    var boolean_work: usize = 8192;
    try std.testing.expect(try program.hasMatch(input, &boolean_work));
}

test "RegExpSpan keeps source alternative priority without choosing longest text" {
    try verify("a|ab", "", "zab", span(1, 2), &.{});
    try verify("ab|a", "", "zab", span(1, 3), &.{});
    try verify("a||ab", "", "ab", span(0, 1), &.{});
    try verify("|ab", "", "ab", span(0, 0), &.{});
}

test "RegExpSpan earlier starts outrank a later higher-priority branch" {
    try verify("(bbb)|(a)", "", "zabbb", span(1, 2), &.{ null, span(1, 2) });
    try verify("baba", "", "bbaba", span(1, 5), &.{});
}

test "RegExpSpan continuation viability selects nested captures in opening order" {
    try verify("((1)|(12))((3)|(23))", "", "123", span(0, 3), &.{
        span(0, 1), span(0, 1), null, span(1, 3), null, span(1, 3),
    });
    try verify("(a|ab)(c)", "", "zabc", span(1, 4), &.{ span(1, 3), span(3, 4) });
}

test "RegExpSpan empty participating captures stay distinct from absent captures" {
    try verify("((a)|)(b|)", "", "z", span(0, 0), &.{ span(0, 0), null, span(0, 0) });
    try verify("a()b", "", "zab", span(1, 3), &.{span(2, 2)});
}

test "RegExpSpan preserves original input ranges under ASCII ignoreCase" {
    try verify("(Mac|iPhone|iPod|iPad)", "i", "Device IPHONE 14", span(7, 13), &.{span(7, 13)});
    try verify("(ab|aB)c", "i", "xABc", span(1, 4), &.{span(1, 3)});
}

test "RegExpSpan one immutable program keeps separate results and ordinary nonmatches" {
    const program = try re.compile("(red)|(blue)", "");
    var work: usize = 8192;
    const first = (try program.findMatch("red", &work)).?;
    try std.testing.expectEqualSlices(?re.Span, &.{ span(0, 3), null }, first.captures[0..first.capture_count]);
    const second = (try program.findMatch("a blue daylight", &work)).?;
    try std.testing.expectEqual(span(2, 6), second.overall);
    try std.testing.expectEqualSlices(?re.Span, &.{ null, span(2, 6) }, second.captures[0..second.capture_count]);
    try std.testing.expect((try program.findMatch("green", &work)) == null);
    try std.testing.expect(!try program.hasMatch("green", &work));
}

test "RegExpSpan reaches the ordinary fixed capture and group bounds without allocation" {
    const captures: [re.max_captures]?re.Span = @splat(span(0, 0));
    const nested: [re.max_group_depth]?re.Span = @splat(span(0, 2));
    const flat_pattern = comptime blk: {
        var bytes: [2 * re.max_captures]u8 = undefined;
        for (0..re.max_captures) |i| {
            bytes[2 * i] = '(';
            bytes[2 * i + 1] = ')';
        }
        break :blk bytes;
    };
    const deep_pattern = comptime blk: {
        const depth = re.max_group_depth;
        var bytes: [2 * depth + 2]u8 = undefined;
        @memset(bytes[0..depth], '(');
        bytes[depth] = 'o';
        bytes[depth + 1] = 'k';
        @memset(bytes[depth + 2 ..], ')');
        break :blk bytes;
    };
    try verify(flat_pattern[0..], "", "", span(0, 0), &captures);
    try verify(deep_pattern[0..], "", "ok", span(0, 2), &nested);
}
