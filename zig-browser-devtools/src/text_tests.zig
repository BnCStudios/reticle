const std = @import("std");
const devtools = @import("devtools");

const testing = std.testing;
const input = devtools.input;
const boundaries = input.text_boundaries;

/// Checks that `next` and `previous` stop at every `|` of `marked` and nowhere else.
fn expectStops(marked: []const u8, next: *const fn ([]const u8, usize) usize, previous: *const fn ([]const u8, usize) usize) !void {
    errdefer std.debug.print("text: {s}\n", .{marked});
    var text: [256]u8 = undefined;
    var stops: [64]usize = undefined;
    var len: usize = 0;
    var count: usize = 0;
    for (marked) |c| {
        if (c == '|') {
            stops[count] = len;
            count += 1;
        } else {
            text[len] = c;
            len += 1;
        }
    }
    var at: usize = 0;
    for (stops[0..count]) |stop| {
        at = next(text[0..len], at);
        try testing.expectEqual(stop, at);
    }
    try testing.expectEqual(len, next(text[0..len], len));
    var left = count;
    while (left > 0) : (left -= 1) {
        const before = if (left == 1) 0 else stops[left - 2];
        at = previous(text[0..len], stops[left - 1]);
        try testing.expectEqual(before, at);
    }
    try testing.expectEqual(@as(usize, 0), previous(text[0..len], 0));
}

test "the caret passes one character of the reader at a time" {
    for ([_][]const u8{
        "a|b|",
        "\r\n|\n|\r|x|",
        "e\u{301}\u{302}|\u{e9}|",
        "\u{1f468}\u{200d}\u{1f469}\u{200d}\u{1f467}|\u{1f44d}\u{1f3fd}|\u{2764}\u{fe0f}|1\u{fe0f}\u{20e3}|",
        "\u{1f1eb}\u{1f1f7}|\u{1f1e9}\u{1f1ea}|\u{1f1eb}|",
        "\u{1112}\u{1161}\u{11ab}|\u{ae00}|\u{d55c}\u{11a8}|",
        "\u{928}\u{93f}|\u{e01}\u{e34}|",
        "\n|\u{301}|",
        // Bytes that are not text still move the caret on.
        "\xff|\x80|a|",
    }) |marked| {
        try expectStops(marked, boundaries.nextCharacter, boundaries.previousCharacter);
    }
}

test "words end and begin where Chrome ends and begins them" {
    const Case = struct { text: []const u8, ends: []const usize, starts: []const usize };
    for ([_]Case{
        .{ .text = "foo bar, baz-qux  (a.b) it's 3.14 x_y", .ends = &.{ 3, 7, 8, 12, 13, 16, 19, 20, 21, 22, 23, 28, 33, 37 }, .starts = &.{ 34, 29, 24, 22, 21, 20, 19, 18, 13, 12, 9, 7, 4, 0 } },
        .{ .text = "ab... c!? --d ##_a 1,234.5 a:b $5% ", .ends = &.{ 2, 5, 7, 9, 12, 13, 18, 26, 28, 29, 30, 32, 33, 34, 35 }, .starts = &.{ 33, 32, 31, 29, 28, 27, 19, 14, 12, 10, 7, 6, 2, 0 } },
        .{ .text = "ab cd\n\nef  gh\nij", .ends = &.{ 2, 5, 6, 7, 9, 13, 14, 16 }, .starts = &.{ 14, 11, 7, 3, 0 } },
        .{ .text = "\u{fc}ber \u{65e5}\u{672c}\u{8a9e} \u{1f600}\u{1f600}x", .ends = &.{ 5, 15, 24, 25 }, .starts = &.{ 24, 16, 6, 0 } },
        .{ .text = "  ", .ends = &.{2}, .starts = &.{0} },
        .{ .text = "", .ends = &.{0}, .starts = &.{0} },
    }) |case| {
        errdefer std.debug.print("text: {s}\n", .{case.text});
        var at: usize = 0;
        for (case.ends) |end| {
            at = boundaries.nextWordEnd(case.text, at);
            try testing.expectEqual(end, at);
        }
        at = case.text.len;
        for (case.starts) |start| {
            at = boundaries.previousWordStart(case.text, at);
            try testing.expectEqual(start, at);
        }
    }
    for ([_]struct { usize, [2]usize }{ .{ 0, .{ 0, 2 } }, .{ 2, .{ 2, 3 } }, .{ 5, .{ 5, 6 } }, .{ 7, .{ 7, 8 } }, .{ 8, .{ 8, 9 } }, .{ 99, .{ 9, 10 } } }) |case| {
        try testing.expectEqual(case[1], boundaries.wordAround("ab... c!\nd", case[0]));
    }
}

test "moving through text of any bytes ends and never goes back" {
    var prng = std.Random.DefaultPrng.init(7);
    const random = prng.random();
    const pieces = [_][]const u8{ "a", " ", "\n", "\r", ".", "'", "_", "7", "\xff", "\x80", "\xf0\x9f", "\u{301}", "\u{200d}", "\u{1f468}", "\u{1f3fd}", "\u{1f1eb}", "\u{1100}", "\u{1161}", "\u{ac00}", "\u{5d0}", "\u{e0067}", "\u{e007f}" };
    for (0..2000) |_| {
        var text: [96]u8 = undefined;
        var len: usize = 0;
        for (0..random.uintLessThan(usize, 20)) |_| {
            const piece = pieces[random.uintLessThan(usize, pieces.len)];
            @memcpy(text[len..][0..piece.len], piece);
            len += piece.len;
        }
        const shown = text[0..len];
        for (0..len + 1) |at| {
            for ([_]usize{ boundaries.nextCharacter(shown, at), boundaries.nextWordEnd(shown, at) }) |to| {
                try testing.expect(to <= len and (to > at or at == len));
            }
            for ([_]usize{ boundaries.previousCharacter(shown, at), boundaries.previousWordStart(shown, at) }) |to| {
                try testing.expect(to < at or at == 0);
            }
            const word = boundaries.wordAround(shown, at);
            try testing.expect(word[0] <= word[1] and word[1] <= len);
        }
    }
}

test "a chord names its modifiers and one key" {
    const Case = struct { chord: []const u8, key: []const u8, code: []const u8, text: []const u8 = "", modifiers: input.Modifiers = .{} };
    for ([_]Case{
        .{ .chord = "Control+Shift+ArrowLeft", .key = "ArrowLeft", .code = "ArrowLeft", .modifiers = .{ .ctrl = true, .shift = true } },
        .{ .chord = "control+C", .key = "c", .code = "KeyC", .modifiers = .{ .ctrl = true } },
        .{ .chord = "Control+Shift+z", .key = "Z", .code = "KeyZ", .modifiers = .{ .ctrl = true, .shift = true } },
        .{ .chord = "Shift+a", .key = "A", .code = "KeyA", .text = "A", .modifiers = .{ .shift = true } },
        .{ .chord = "+", .key = "+", .code = "Equal", .text = "+", .modifiers = .{ .shift = true } },
        .{ .chord = "Control++", .key = "+", .code = "Equal", .modifiers = .{ .ctrl = true, .shift = true } },
        .{ .chord = "Shift+Enter", .key = "Enter", .code = "Enter", .text = "\r", .modifiers = .{ .shift = true } },
        .{ .chord = "PageDown", .key = "PageDown", .code = "PageDown" },
        .{ .chord = "\u{e9}", .key = "\u{e9}", .code = "", .text = "\u{e9}" },
    }) |case| {
        errdefer std.debug.print("chord: {s}\n", .{case.chord});
        const down = input.keyDownFor(case.chord).?;
        try testing.expectEqualStrings(case.key, down.key);
        try testing.expectEqualStrings(case.code, down.code);
        try testing.expectEqualStrings(case.text, down.text);
        try testing.expectEqual(case.modifiers, down.modifiers);
    }
    for ([_][]const u8{ "", "Hyper+a", "Control+", "Control+ab", "+a", "ControlControl+a" }) |chord| {
        try testing.expectEqual(null, input.keyDownFor(chord));
    }
}

test "characters that a number cannot have there are dropped" {
    const cases = [_][4][]const u8{
        .{ "", " 1 2", "", "12" },      .{ "", "1,5", "", "15" },     .{ "", "--1", "", "--1" },
        .{ "", "1e5e5", "", "1e55" },   .{ "", "1..2", "", "1.2" },   .{ "", "+5", "", "+5" },
        .{ "", "abc", "", "" },         .{ "", "\u{ff15}", "", "5" }, .{ "", "-", "5", "-" },
        .{ "1e", "12ab-3", "", "123" }, .{ "1e-", ".", "", "" },      .{ "1e-5", "E", "", "" },
        .{ "1", "-", "", "-" },         .{ "", "7", "-5", "" },       .{ "", ".", "-5", "" },
        .{ "1e", "7", "-5", "" },       .{ "1", "e", ".5", "" },      .{ "--", "-", "", "" },
        .{ "", "-", "1e5", "-" },       .{ "1", "-", "e5", "" },      .{ "1e", "\xff\xc3", "", "" },
    };
    for (cases) |case| {
        const got = try input.acceptedText(testing.allocator, case[0], case[1], case[2]);
        defer testing.allocator.free(got);
        try testing.expectEqualStrings(case[3], got);
    }
}
