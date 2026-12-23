const std = @import("std");
const re = @import("regexp_ascii.zig");

fn span(start: usize, end: usize) re.Span {
    return .{ .start = start, .end = end };
}

fn expect(body: []const u8, flags: []const u8, subject: []const u8, wanted: ?re.Span, captures: []const ?re.Span) !void {
    const p = try re.compile(body, flags);
    var membership_work: usize = 16384;
    var span_work: usize = 16384;
    try std.testing.expectEqual(wanted != null, try p.hasMatch(subject, &membership_work));
    if (wanted) |pair| {
        const got = (try p.findMatch(subject, &span_work)) orelse return error.TestExpectedEqual;
        try std.testing.expectEqual(pair, got.overall);
        try std.testing.expectEqual(captures.len, got.capture_count);
        for (captures, 0..) |capture, i| try std.testing.expectEqual(capture, got.captures[i]);
    } else try std.testing.expect(try p.findMatch(subject, &span_work) == null);
}

test "RegExpRepeat zero consumption is real and first, never a skipped later start" {
    try expect("d*", "", "abcddd", span(0, 0), &.{});
    try expect("d*", "", "", span(0, 0), &.{});
    try expect("d+", "", "", null, &.{});
    try expect("a*?", "", "aaaa", span(0, 0), &.{});
}

test "RegExpRepeat required minimum, lower-bound spelling and lazy order" {
    try expect("b+", "", "aabbbcd", span(2, 5), &.{});
    try expect("b+?", "", "aabbbcd", span(2, 3), &.{});
    try expect("b{2,}c", "", "aabbbcd", span(2, 6), &.{});
    try expect("b{4,}c", "", "aabbbcd", null, &.{});
    try expect("b{2,}?b", "", "aabbbbbd", span(2, 5), &.{});
}

test "RegExpRepeat greedy and lazy consult the complete continuation" {
    try expect("(a*)a", "", "aaaa", span(0, 4), &.{span(0, 3)});
    try expect("(a*?)a", "", "aaaa", span(0, 1), &.{span(0, 0)});
    try expect("(x{1,2})(x{1,})", "", "xxxxxxx", span(0, 7), &.{ span(0, 2), span(2, 7) });
    try expect("b*b+", "", "abbbbbbbc", span(1, 8), &.{});
    try expect("a*a*b", "", "aaaa", null, &.{});
}

test "RegExpRepeat a capture outside the loop records the selected branch once" {
    try expect("(a*|b+)c", "", "qbbbc", span(1, 5), &.{span(1, 4)});
    try expect("((?:a|x)b*)c", "", "qxbbc", span(1, 5), &.{span(1, 4)});
    try expect("((a*)z)|(.+)", "", "aaQ", span(0, 3), &.{ null, null, span(0, 3) });
}

test "RegExpRepeat class and dot loops obey the independent ASCII matcher" {
    try expect("[a-z]+\\d+", "", "x 2 ff 55 x2 as1", span(10, 12), &.{});
    try expect("\\s+java\\s+", "", "language  java\n", span(8, 15), &.{});
    try expect("[^a]+", "i", "AaX4a", span(2, 4), &.{});
    try expect(".+", "", "line 1\nline 2", span(0, 6), &.{});
}

test "RegExpRepeat carries exact greedy capture through several bounded windows" {
    var subject: [1024]u8 = @splat('a');
    subject[0] = '-';
    subject[1023] = 'z';
    try expect("(a+)z", "", &subject, span(1, 1024), &.{span(1, 1023)});
}

test "RegExpRepeat long direct-kernel subject uses the guarded uncached suffix path" {
    var subject: [1347]u8 = @splat('a');
    subject[1346] = 'b';
    const p = try re.compile("(a{2,})b", "");
    var work: usize = 32768;
    const got = (try p.findMatch(&subject, &work)) orelse return error.TestExpectedEqual;
    try std.testing.expectEqual(span(0, 1347), got.overall);
    try std.testing.expectEqual(@as(?re.Span, span(0, 1346)), got.captures[0]);
}

test "RegExpRepeat preserves the caller work limit instead of searching exponentially" {
    const p = try re.compile("a*a*a*a*b", "");
    var budget: usize = 128;
    const subject: [100]u8 = @splat('a');
    try std.testing.expectError(error.WorkLimit, p.findMatch(&subject, &budget));
}
