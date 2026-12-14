const std = @import("std");
const regex = @import("regexp_ascii.zig");

const Specimen = struct { subject: []const u8, want: bool };

fn check(body: []const u8, flags: []const u8, specimens: []const Specimen) !void {
    const program = try regex.compile(body, flags);
    for (specimens) |specimen| {
        var work: usize = 8192;
        try std.testing.expectEqual(specimen.want, try program.hasMatch(specimen.subject, &work));
        try std.testing.expect(work < 8192);
    }
}

test "RegExpAscii ordinary platform alternatives ignore ASCII case" {
    try check("(Mac|iPhone|iPod|iPad)", "i", &.{
        .{ .subject = "MacIntel", .want = true },
        .{ .subject = "IPHONE", .want = true },
        .{ .subject = "Handheld iPod", .want = true },
        .{ .subject = "new IpaD", .want = true },
        .{ .subject = "Linux x86_64", .want = false },
        .{ .subject = "Win32", .want = false },
        .{ .subject = "", .want = false },
        .{ .subject = "phone", .want = false },
    });
}

test "RegExpAscii nested groups and alternatives share their correct suffix" {
    try check("(red|blu(e|ish)) day", "", &.{
        .{ .subject = "a bluish day off", .want = true },
        .{ .subject = "blue day", .want = true },
        .{ .subject = "red days", .want = true },
        .{ .subject = "blue day and red", .want = true },
        .{ .subject = "blu day", .want = false },
        .{ .subject = "red evening", .want = false },
        .{ .subject = "Bluish day", .want = false },
    });
}

test "RegExpAscii shorter alternative does not discard a surviving branch" {
    try check("a(b|bc)d", "", &.{
        .{ .subject = "abd", .want = true },
        .{ .subject = "abcd", .want = true },
        .{ .subject = "abdd", .want = true },
        .{ .subject = "abce", .want = false },
        .{ .subject = "abc", .want = false },
    });
}

test "RegExpAscii empty sequences and alternatives do not consume a byte" {
    try check("pre(fix|)post", "", &.{
        .{ .subject = "prefixpost", .want = true },
        .{ .subject = "prepost", .want = true },
        .{ .subject = "prefix  post", .want = false },
        .{ .subject = "", .want = false },
    });
    try check("(|end)", "", &.{
        .{ .subject = "other", .want = true },
        .{ .subject = "", .want = true },
    });
    try check("a()b", "", &.{
        .{ .subject = "ab", .want = true },
        .{ .subject = "a b", .want = false },
    });
}

test "RegExpAscii retries a start in parallel without advancing over overlaps" {
    try check("baba", "", &.{
        .{ .subject = "bbaba", .want = true },
        .{ .subject = "bababa", .want = true },
        .{ .subject = "baababa", .want = true },
        .{ .subject = "bbabba", .want = false },
    });
    try check("ready-set: now!", "", &.{
        .{ .subject = "message: ready-set: now!", .want = true },
        .{ .subject = "ready-set: Now!", .want = false },
        .{ .subject = "ready-set: now", .want = false },
    });
}
