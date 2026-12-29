//! A small part of Unicode's own tests of the bidirectional algorithm:
//! BidiCharacterTest.txt and BidiTest.txt, version 17.0.0, Copyright 2025
//! Unicode, Inc. (see LICENSE.unicode beside this package's sources). An "x"
//! stands for a character whose level does not matter.

const std = @import("std");
const bidi = @import("bidi.zig");
const testing = std.testing;

const Case = struct { direction: ?bidi.Direction, text: []const u8, levels: []const u8 };

const cases = [_]Case{
    .{ .direction = .left_to_right, .text = "05D0 05D1 0028 05D2 05D3 005B 0026 0065 0066 005D 002E 0029 0067 0068", .levels = "1 1 0 1 1 0 0 0 0 0 0 0 0 0" },
    .{ .direction = .right_to_left, .text = "05D0 05D1 0028 05D2 05D3 005B 0026 0065 0066 005D 002E 0029 0067 0068", .levels = "1 1 1 1 1 1 1 2 2 1 1 1 2 2" },
    .{ .direction = .left_to_right, .text = "0061 0062 0063 0020 0028 0064 0065 0066 0020 0627 0628 062C 0029 0020 05D0 05D1 05D2", .levels = "0 0 0 0 0 0 0 0 0 1 1 1 0 0 1 1 1" },
    .{ .direction = .right_to_left, .text = "0061 0062 0063 0020 0028 0064 0065 0066 0020 0627 0628 062C 0029 0020 05D0 05D1 05D2", .levels = "2 2 2 1 1 2 2 2 1 1 1 1 1 1 1 1 1" },
    .{ .direction = .left_to_right, .text = "05D0 05D1 05D2 0020 0028 0064 0065 0066 0020 0627 0628 062C 0029 0020 0061 0062 0063", .levels = "1 1 1 0 0 0 0 0 0 1 1 1 0 0 0 0 0" },
    .{ .direction = .right_to_left, .text = "05D0 05D1 05D2 0020 0028 0064 0065 0066 0020 0627 0628 062C 0029 0020 0061 0062 0063", .levels = "1 1 1 1 1 2 2 2 1 1 1 1 1 1 2 2 2" },
    .{ .direction = .left_to_right, .text = "0061 0062 0063 0020 0028 0627 0628 062C 0020 0064 0065 0066 0029 0020 05D0 05D1 05D2", .levels = "0 0 0 0 0 1 1 1 0 0 0 0 0 0 1 1 1" },
    .{ .direction = .right_to_left, .text = "0061 0062 0063 0020 0028 0627 0628 062C 0020 0064 0065 0066 0029 0020 05D0 05D1 05D2", .levels = "2 2 2 1 1 1 1 1 1 2 2 2 1 1 1 1 1" },
    .{ .direction = .left_to_right, .text = "05D0 05D1 05D2 0020 0028 0627 0628 062C 0020 0064 0065 0066 0029 0020 0061 0062 0063", .levels = "1 1 1 0 0 1 1 1 0 0 0 0 0 0 0 0 0" },
    .{ .direction = .right_to_left, .text = "05D0 05D1 05D2 0020 0028 0627 0628 062C 0020 0064 0065 0066 0029 0020 0061 0062 0063", .levels = "1 1 1 1 1 1 1 1 1 2 2 2 1 1 2 2 2" },
    .{ .direction = .left_to_right, .text = "0627 0628 062C 0020 0062 006F 006F 006B 0028 0073 0029", .levels = "1 1 1 0 0 0 0 0 0 0 0" },
    .{ .direction = .right_to_left, .text = "0627 0628 062C 0020 0062 006F 006F 006B 0028 0073 0029", .levels = "1 1 1 1 2 2 2 2 2 2 2" },
    .{ .direction = null, .text = "202E 0061 202A 0062 202C 2066 0063 2069 202A 0064 202C 0065 202C", .levels = "x 1 x 2 x 1 2 1 x 2 x 1 x" },
    .{ .direction = .right_to_left, .text = "202E 0061 202A 0062 202C 2066 0063 2069 202A 0064 202C 0065 202C", .levels = "x 3 x 4 x 3 4 3 x 4 x 3 x" },
    .{ .direction = null, .text = "202D 05D0 202B 05D1 202C 2068 05D2 2069 202B 05D3 202C 05D4 202C", .levels = "x 2 x 3 x 2 3 2 x 3 x 2 x" },
    .{ .direction = .left_to_right, .text = "202D 0661 202B 0662 202C 2068 0663 2069 202B 0664 202C 0665 202C", .levels = "x 2 x 4 x 2 6 2 x 4 x 2 x" },
    .{ .direction = null, .text = "202A 05D0 0028 05D1 202C 202D 0029", .levels = "x 3 3 3 x x 2" },
    .{ .direction = null, .text = "202B 0061 0028 0062 202C 202E 0029", .levels = "x 2 2 2 x x 1" },
    .{ .direction = null, .text = "202A 202E 0061 202C 0028 05D0 202C 202D 0029 202C", .levels = "x x 3 x 3 3 x x 2 x" },
    .{ .direction = null, .text = "202A 202E 0061 202C 0028 005B 05D0 202C 202D 005D 0029 202C", .levels = "x x 3 x 3 3 3 x x 2 2 x" },
    .{ .direction = null, .text = "202D 0028 202C 202A 05D0 0029 05D1", .levels = "x 2 x x 3 3 3" },
    .{ .direction = null, .text = "202E 0028 202C 202B 0061 0029 0062", .levels = "x 1 x x 2 2 2" },
    .{ .direction = null, .text = "202D 202E 0061 202C 0028 202C 202A 05D0 0029 05D1", .levels = "x x 3 x 2 x x 3 3 3" },
    .{ .direction = null, .text = "202D 202E 0061 202C 0028 005B 202C 202A 05D0 005D 0029 05D1", .levels = "x x 3 x 2 2 x x 3 3 3 3" },
    .{ .direction = .right_to_left, .text = "0061 0028 0062 0029 0331", .levels = "2 2 2 2 2" },
    .{ .direction = .right_to_left, .text = "0061 0028 0332 0062 0029 0333", .levels = "2 2 2 2 2 2" },
    .{ .direction = .left_to_right, .text = "05D0 0028 05D1 0029 0331", .levels = "1 1 1 1 1" },
    .{ .direction = .left_to_right, .text = "05D0 0028 0332 05D1 0029 0333", .levels = "1 1 1 1 1 1" },
    .{ .direction = .left_to_right, .text = "0661 0028 0662 0029 0331", .levels = "2 1 2 1 1" },
    .{ .direction = .left_to_right, .text = "0661 0028 0332 0662 0029 0333", .levels = "2 1 1 2 1 1" },
    .{ .direction = .left_to_right, .text = "0041 200F 005B 05D0 005D 200D 20D6", .levels = "0 1 1 1 1 x 1" },
    .{ .direction = .right_to_left, .text = "0041 200F 005B 05D0 005D 200D 20D6", .levels = "2 1 1 1 1 x 1" },
    .{ .direction = .left_to_right, .text = "0041 200F 005B 200D 20D6 05D0 005D", .levels = "0 1 1 x 1 1 1" },
    .{ .direction = .right_to_left, .text = "0041 200F 005B 200D 20D6 05D0 005D", .levels = "2 1 1 x 1 1 1" },
    .{ .direction = .left_to_right, .text = "0041 200F 005B 200D 20D6 05D0 005D 200D 20D6", .levels = "0 1 1 x 1 1 1 x 1" },
    .{ .direction = .right_to_left, .text = "0041 200F 005B 200D 20D6 05D0 005D 200D 20D6", .levels = "2 1 1 x 1 1 1 x 1" },
    .{ .direction = .left_to_right, .text = "0041 200F 005B 200D 200B 20D6 05D0 005D 200B 200D 20D6", .levels = "0 1 1 x x 1 1 1 x x 1" },
    .{ .direction = .right_to_left, .text = "0041 200F 005B 200D 200B 20D6 05D0 005D 200B 200D 20D6", .levels = "2 1 1 x x 1 1 1 x x 1" },
    .{ .direction = .left_to_right, .text = "061C", .levels = "1" },
    .{ .direction = .right_to_left, .text = "05D0 2067 202A 0041", .levels = "1 1 x 4" },
    .{ .direction = null, .text = "062A 0031 002F 0032", .levels = "1 2 2 2" },
    .{ .direction = .left_to_right, .text = "062A 0031 002F 0032", .levels = "1 2 2 2" },
    .{ .direction = .right_to_left, .text = "062A 0031 002F 0032", .levels = "1 2 2 2" },
    .{ .direction = .left_to_right, .text = "05D0 2066 202A 2069 05D1", .levels = "1 1 x 1 1" },
    .{ .direction = .left_to_right, .text = "05D0 2066 202B 2069 05D1", .levels = "1 1 x 1 1" },
    .{ .direction = .left_to_right, .text = "05D0 2066 202C 2069 05D1", .levels = "1 1 x 1 1" },
    .{ .direction = .left_to_right, .text = "05D0 2066 202D 2069 05D1", .levels = "1 1 x 1 1" },
    .{ .direction = .left_to_right, .text = "05D0 2066 202E 2069 05D1", .levels = "1 1 x 1 1" },
    .{ .direction = .right_to_left, .text = "0061 202D 202C 0020 0031 0020 0032 002D 0033", .levels = "2 x x 2 2 2 2 2 2" },
    .{ .direction = .right_to_left, .text = "0061 202D 05D0 202C 0020 0031 0020 0032 002D 0033", .levels = "2 x 2 x 2 2 2 2 2 2" },
    .{ .direction = .right_to_left, .text = "0061 202E 0062 202C 0020 0031 0020 0032 002D 0033", .levels = "2 x 3 x 1 2 1 2 2 2" },
    .{ .direction = .left_to_right, .text = "0627 202A 002A 202C 0020 0031 002D 0032", .levels = "1 x 2 x 0 0 0 0" },
    .{ .direction = .left_to_right, .text = "05D0 202A 0062 202C 0020 0031 0020 0032", .levels = "1 x 2 x 0 0 0 0" },
    .{ .direction = .left_to_right, .text = "05D0 202B 0062 202C 0020 0031 0020 0032", .levels = "1 x 2 x 1 2 1 2" },
    .{ .direction = .left_to_right, .text = "0061 202A 05D1 202C 0020 0031 0020 0032", .levels = "0 x 3 x 0 0 0 0" },
    .{ .direction = .right_to_left, .text = "05D0 202A 0062 202C 0020 0031 0020 0032", .levels = "1 x 2 x 2 2 2 2" },
    .{ .direction = .right_to_left, .text = "05D0 202B 05D1 202C 0020 0031 0020 0032", .levels = "1 x 3 x 1 2 1 2" },
    .{ .direction = .right_to_left, .text = "0061 202B 0062 202C 0020 0031 0020 0032", .levels = "2 x 4 x 1 2 1 2" },
    .{ .direction = .left_to_right, .text = "0061 0028 05D0 005B 05D1 005D 0021 0029 0062", .levels = "0 0 1 1 1 1 0 0 0" },
    .{ .direction = .right_to_left, .text = "0061 0028 05D0 005B 05D1 005D 0021 0029 0062", .levels = "2 1 1 1 1 1 1 1 2" },
    .{ .direction = .left_to_right, .text = "05D0 0028 0061 005B 0062 005D 0021 0029 05D1", .levels = "1 0 0 0 0 0 0 0 1" },
    .{ .direction = .right_to_left, .text = "05D0 0028 0061 005B 0062 005D 0021 0029 05D1", .levels = "1 1 2 2 2 2 1 1 1" },
    .{ .direction = .left_to_right, .text = "0061 0028 0028 007B 0062 2680 005B 005D 0029 007D 005B 0063 005B 005D 005D 05D0 0029", .levels = "0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 1 0" },
    .{ .direction = .right_to_left, .text = "0061 0028 0028 007B 0062 2680 005B 005D 0029 007D 005B 0063 005B 005D 005D 05D0 0029", .levels = "2 1 1 1 2 1 1 1 1 1 1 2 1 1 1 1 1" },
    .{ .direction = .left_to_right, .text = "05D0 0028 0028 007B 05D1 2680 005B 005D 0029 007D 005B 05D2 005B 005D 005D 0061 0029", .levels = "1 0 0 0 1 0 0 0 0 0 0 1 0 0 0 0 0" },
    .{ .direction = .right_to_left, .text = "05D0 0028 0028 007B 05D1 2680 005B 005D 0029 007D 005B 05D2 005B 005D 005D 0061 0029", .levels = "1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 2 1" },
    .{ .direction = .left_to_right, .text = "0028 0061 005B 005B 005D 05D0 005D 007B 0028 005B 005D 2680 05D1 007D 0029 0029 05D2", .levels = "0 0 0 0 0 1 0 0 0 0 0 0 1 0 0 0 1" },
    .{ .direction = .right_to_left, .text = "0028 0061 005B 005B 005D 05D0 005D 007B 0028 005B 005D 2680 05D1 007D 0029 0029 05D2", .levels = "1 2 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1" },
    .{ .direction = .left_to_right, .text = "0061 0028 0031 0029", .levels = "0 0 0 0" },
    .{ .direction = .left_to_right, .text = "0661 0028 0061 0029", .levels = "2 0 0 0" },
    .{ .direction = .left_to_right, .text = "0028 0061 0029 0031", .levels = "0 0 0 0" },
    .{ .direction = .left_to_right, .text = "05D0 0028 0661 0029", .levels = "1 1 2 1" },
    .{ .direction = .left_to_right, .text = "0028 0031 0029 05D0", .levels = "0 0 0 1" },
    .{ .direction = .left_to_right, .text = "0028 05D0 0029 0661", .levels = "0 1 0 2" },
    .{ .direction = .right_to_left, .text = "0028 05D0 0627 0029 0020 0031 002D 0032", .levels = "1 1 1 1 1 2 1 2" },
    .{ .direction = .right_to_left, .text = "0661 0028 0627 0029", .levels = "2 1 1 1" },
    .{ .direction = .right_to_left, .text = "0028 06F1 0029 0627", .levels = "1 2 1 1" },
    .{ .direction = .left_to_right, .text = "0028 0627 0029 0020 0031 002A 0032", .levels = "0 1 0 0 2 1 2" },
    .{ .direction = null, .text = "202A 0661 0028 05D0 0029", .levels = "x 4 3 3 3" },
    .{ .direction = .left_to_right, .text = "0661 0028 05D0 202C 0029", .levels = "2 1 1 x 1" },
    .{ .direction = .left_to_right, .text = "05D0 202C 0028 0031 0029", .levels = "1 x 1 2 1" },
    .{ .direction = .right_to_left, .text = "2066 0029 0029 0661 0028 0627 0029", .levels = "1 2 2 4 3 3 3" },
    .{ .direction = .left_to_right, .text = "0061 0028 0062 005B 0063 05D0 0064 005D 0065 0029 0066", .levels = "0 0 0 0 0 1 0 0 0 0 0" },
    .{ .direction = .left_to_right, .text = "05D0 0028 05D1 005B 05D2 0061 05D3 005D 05D4 0029 05D5", .levels = "1 0 1 0 1 0 1 0 1 0 1" },
    .{ .direction = .right_to_left, .text = "0061 0028 0062 202B 202C 0029 0020 0031 0020 0032", .levels = "2 2 2 x x 2 2 2 2 2" },
    .{ .direction = .right_to_left, .text = "0061 0028 0062 202B 0063 202C 0029 0020 0031", .levels = "2 2 2 x 4 x 1 1 2" },
    .{ .direction = .right_to_left, .text = "0061 0028 0062 2067 05D0 005B 05D1 2066 0063 05D3 2069 0065 005D 0066 2069 05D4 0029 05D5", .levels = "2 1 2 1 3 3 3 3 4 5 3 4 3 4 1 1 1 1" },
    .{ .direction = .left_to_right, .text = "05D0 0028 05D1 202A 202C 0029 0020 0062", .levels = "1 1 1 x x 1 0 0" },
    .{ .direction = .left_to_right, .text = "2067 0300", .levels = "0 1" },
    .{ .direction = .right_to_left, .text = "2069 0300", .levels = "1 1" },
    .{ .direction = .left_to_right, .text = "0627 0031", .levels = "1 2" },
    .{ .direction = .right_to_left, .text = "0061 0031", .levels = "2 2" },
    .{ .direction = .right_to_left, .text = "0024 0031", .levels = "2 2" },
    .{ .direction = .left_to_right, .text = "202B 0061 202C", .levels = "x 2 x" },
    .{ .direction = .left_to_right, .text = "0031 0024 200B", .levels = "0 0 x" },
    .{ .direction = .left_to_right, .text = "0031 002B 0031", .levels = "0 0 0" },
    .{ .direction = null, .text = "2068 05D0 2069", .levels = "0 1 0" },
    .{ .direction = null, .text = "05D0 0020 2029", .levels = "1 1 1" },
    .{ .direction = null, .text = "05D0 0009 0061", .levels = "1 1 2" },
    .{ .direction = .left_to_right, .text = "0627 0024 0031", .levels = "1 1 2" },
    .{ .direction = .left_to_right, .text = "0627 0300 0031", .levels = "1 1 2" },
    .{ .direction = .left_to_right, .text = "05D0 0031 0024", .levels = "1 2 2" },
    .{ .direction = .left_to_right, .text = "0661 002B 0661", .levels = "2 1 2" },
    .{ .direction = .right_to_left, .text = "0061 0024 0031", .levels = "2 2 2" },
    .{ .direction = .right_to_left, .text = "0031 002C 0031", .levels = "2 2 2" },
    .{ .direction = .left_to_right, .text = "0661 002C 0661", .levels = "2 2 2" },
    .{ .direction = .left_to_right, .text = "0031 0024 0024 0031", .levels = "0 0 0 0" },
};

test "characters have the levels that Unicode wants" {
    for (cases) |c| {
        var text: [64]u8 = undefined;
        var starts: [32]usize = undefined;
        var length: usize = 0;
        var count: usize = 0;
        var points = std.mem.tokenizeScalar(u8, c.text, ' ');
        while (points.next()) |p| : (count += 1) {
            starts[count] = length;
            length += try std.unicode.utf8Encode(try std.fmt.parseInt(u21, p, 16), text[length..]);
        }
        const found = try bidi.levels(testing.allocator, text[0..length], c.direction);
        defer testing.allocator.free(found);
        errdefer std.debug.print("{s} with {?}: {any}\n", .{ c.text, c.direction, found });
        var wanted = std.mem.tokenizeScalar(u8, c.levels, ' ');
        for (starts[0..count]) |start| {
            const level = wanted.next().?;
            if (level[0] != 'x') try testing.expectEqual(try std.fmt.parseInt(u8, level, 10), found[start]);
        }
        try testing.expectEqual(null, wanted.next());
    }
}

test "text that nests without end has levels, too" {
    const gpa = testing.allocator;
    // Brackets are paired up to a depth of 63.
    const open: [64]u8 = @splat('(');
    const close: [64]u8 = @splat(')');
    for ([_]usize{ 63, 64 }, [_]u8{ 2, 1 }) |depth, level| {
        const text = try std.mem.concat(gpa, u8, &.{ "a", open[0..depth], "b", close[0..depth] });
        defer gpa.free(text);
        const found = try bidi.levels(gpa, text, .right_to_left);
        defer gpa.free(found);
        try testing.expectEqual(level, found[text.len - 1]);
    }
    for ([_][]const u8{ "\u{202B}", "\u{2067}", "\u{2068}", "\u{2069}", "(\u{5D0}" }) |piece| {
        const text = try gpa.alloc(u8, piece.len * 40_000);
        defer gpa.free(text);
        for (text, 0..) |*b, i| b.* = piece[i % piece.len];
        const found = try bidi.levels(gpa, text, null);
        defer gpa.free(found);
        try testing.expect(std.mem.max(u8, found) <= 126);
    }
}

test "each paragraph has its own direction" {
    const found = try bidi.levels(testing.allocator, "\u{5D0} a \na \u{5D0} ", null);
    defer testing.allocator.free(found);
    try testing.expectEqualSlices(u8, &.{ 1, 1, 1, 2, 1, 1, 0, 0, 1, 1, 0 }, found);
}

test "only text with letters from right to left needs levels" {
    for ([_][]const u8{ "", "text", "\u{E9}\u{416}", "\u{4E2D}\u{2026}\u{1F600}", "\xFF\xD7" }) |text| try testing.expect(!bidi.isNeeded(text));
    for ([_][]const u8{ "a\u{5D0}", "\u{4E2D}\u{627}", "\u{202E}abc", "\u{661}" }) |text| try testing.expect(bidi.isNeeded(text));
}
