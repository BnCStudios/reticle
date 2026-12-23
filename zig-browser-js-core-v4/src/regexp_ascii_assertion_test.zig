const std = @import("std");
const regex = @import("regexp_ascii.zig");

fn span(start: usize, end: usize) regex.Span {
    return .{ .start = start, .end = end };
}

fn expect(pattern: []const u8, flags: []const u8, subject: []const u8, wanted: ?regex.Span, captures: []const ?regex.Span) !void {
    const program = try regex.compile(pattern, flags);
    var fast_work: usize = 200_000;
    var ordered_work: usize = fast_work;
    try std.testing.expectEqual(wanted != null, try program.hasMatch(subject, &fast_work));
    const found = try program.findMatch(subject, &ordered_work);
    if (wanted) |pair| {
        const result = found orelse return error.ExpectedMatch;
        try std.testing.expectEqual(pair, result.overall);
        try std.testing.expectEqualSlices(?regex.Span, captures, result.captures[0..result.capture_count]);
    } else try std.testing.expect(found == null);
}

test "RegExpAssertions absolute endpoints are not multiline or artificial window boundaries" {
    try expect("$", "", "abc", span(3, 3), &.{});
    try expect("^$", "", "", span(0, 0), &.{});
    try expect("a$", "", "a\n", null, &.{});
    try expect("^a", "", "\na", null, &.{});
    try expect("a$", "", "ax", null, &.{});
    try expect("(a|ab)$", "", "ab", span(0, 2), &.{span(0, 2)});
}

test "RegExpAssertions multiline observes LF CR and both CRLF boundaries" {
    try expect("^m", "m", "x\nm", span(2, 3), &.{});
    try expect("^m", "m", "x\rm", span(2, 3), &.{});
    try expect("^$", "m", "a\r\nb", span(2, 2), &.{});
    try expect("\\r$", "m", "a\r\nb", span(1, 2), &.{});
    try expect("^\\n", "m", "a\r\nb", span(2, 3), &.{});
    try expect("^a$", "mi", "!\nA\n!", span(2, 3), &.{});
}

test "RegExpAssertions word membership treats underscores digits and absent neighbors correctly" {
    try expect("\\b", "", "!_!", span(1, 1), &.{});
    try expect("\\b", "", "!", null, &.{});
    try expect("\\B", "", "", span(0, 0), &.{});
    try expect("\\B[0-9]", "", "x0", span(1, 2), &.{});
    try expect("\\b[a-z]\\b", "i", "a_9 a", span(4, 5), &.{});
}

test "RegExpAssertions character classes still own backspace and escaped anchors are literal" {
    try expect("[\\b]", "", "x\x08b", span(1, 2), &.{});
    try expect("\\^\\$", "", "!^$!", span(1, 3), &.{});
    try expect("[^a]$", "", "az", span(1, 2), &.{});
}

test "RegExpAssertions repeat alternatives retain ordered spans and captures on real boundaries" {
    try expect("^([a-z]+)(:|$)", "m", "!\nabc:\n", span(2, 6), &.{ span(2, 5), span(5, 6) });
    try expect("^([a-z]+?)\\b", "", "abc!", span(0, 3), &.{span(0, 3)});
    try expect("^.*(:|$)", "", "hello: world", span(0, 12), &.{span(12, 12)});
    try expect("^.*?(:|$)", "", "hello: world", span(0, 6), &.{span(5, 6)});
}

test "RegExpAssertions loop checkpoints do not insert false word or input edges" {
    var subject: [1024]u8 = @splat('!');
    subject[254] = 'a';
    @memset(subject[255..773], 'x');
    subject[773] = ':';
    subject[774] = 'q';
    try expect("\\b([a-z]+):", "", &subject, span(254, 774), &.{span(254, 773)});
    try expect("\\b([a-z]+):$", "", &subject, null, &.{});
}
