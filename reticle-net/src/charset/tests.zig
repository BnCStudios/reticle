const std = @import("std");
const charset = @import("../charset.zig");

const Encoding = charset.Encoding;

fn expectText(encoding: Encoding, bytes: []const u8, expected: []const u8) !void {
    const gpa = std.testing.allocator;
    errdefer std.debug.print("{s}: {x}\n", .{ charset.nameOf(encoding), bytes });
    // The same whatever the pieces are.
    for ([_]usize{ 1, 2, 3, 5, @max(bytes.len, 1) }) |size| {
        var out: std.ArrayList(u8) = .empty;
        defer out.deinit(gpa);
        var decoder: charset.Decoder = .{ .encoding = encoding };
        var pieces = std.mem.window(u8, bytes, size, size);
        while (pieces.next()) |piece| try decoder.write(gpa, &out, piece, .{ .is_last = false });
        try decoder.write(gpa, &out, "", .{});
        try std.testing.expectEqualStrings(expected, out.items);
    }
}

test "bytes are the characters of their encoding, and what is wrong is U+FFFD" {
    for ([_]struct { Encoding, []const u8, []const u8 }{
        .{ .utf8, "a\xe2\x82\xacb\xe2\x82c\xf0\x9f\x92\xa9\xc0\xed\xa0\x80\xf0\x9f", "a€b\u{fffd}c💩\u{fffd}\u{fffd}\u{fffd}\u{fffd}\u{fffd}" },
        .{ .utf16le, "a\x00=\xd8\xa9\xdc=\xd8b\x00\xa9\xdc=\xd8c", "a💩\u{fffd}b\u{fffd}\u{fffd}" },
        .{ .utf16be, "\xd8=\xdc\xa9\x00", "💩\u{fffd}" },
        .{ .windows1252, "\x80\x81\xe4", "€\u{81}ä" },
        .{ .windows874, "\xa1\xdb", "ก\u{fffd}" },
        .{ .iso8859_8_i, "\xe0", "א" },
        .{ .x_user_defined, "a\x80\xff", "a\u{f780}\u{f7ff}" },
        .{ .replacement, "abc", "\u{fffd}" },
        .{ .replacement, "", "" },
        .{ .gb18030, "\xb0\xa1\x80\x81\x30\x81\x30\x84\x31\xa4\x37\x94\x39\xda\x33\xfe\x59\x81\x35\xf4\x37", "啊€\u{80}\u{fffd}💩\u{9fb4}\u{e7c7}" },
        .{ .gbk, "\x81\x30\x81a\x81\x7f\x81\x20\xff\xb0", "\u{fffd}0\u{4e64}\u{fffd}\x7f\u{fffd} \u{fffd}\u{fffd}" },
        .{ .gb18030, "\xfe\x39\xfe\x39\x81\x30\x81", "\u{fffd}\u{fffd}" },
        .{ .big5, "\xa4@\x88\x62\x88\xa5\x87\x45\x88\x64\xa4\x20\xa4", "一\u{ca}\u{304}\u{ea}\u{30c}\u{27267}\u{ca}\u{30c}\u{fffd} \u{fffd}" },
        .{ .euc_jp, "\xa4\xa2\x8e\xb1\x8f\xb0\xa1\x8e\x41\x8f\xa1\x41\xa9\xa9\xff\xa4", "あｱ丂\u{fffd}A\u{fffd}A\u{fffd}\u{fffd}\u{fffd}" },
        .{ .shift_jis, "\x82\xa0\xb1\x5c\x80\xf0\x40\xf9\xfc\x81\x20\xa0\x82", "あｱ\\\u{80}\u{e000}\u{e757}\u{fffd} \u{fffd}\u{fffd}" },
        .{ .euc_kr, "\xb0\xa1\x81\x41\xc8\xfe\xc9\x41\xb0\x20\xb0", "가갂힝\u{fffd}A\u{fffd} \u{fffd}" },
        .{ .iso2022_jp, "a\x1b$B$\"\x1b(J\\~\x1b(I1\x1b(Bb\\", "aあ¥‾ｱb\\" },
        .{ .iso2022_jp, "\x1b(J\x1b(Ba\x0e\x80", "\u{fffd}a\u{fffd}\u{fffd}" },
        .{ .iso2022_jp, "\x1b$B$\x1b(Ba\x1b(Xb\x1b$", "\u{fffd}a\u{fffd}(Xb\u{fffd}$" },
        .{ .iso2022_jp, "\x1b$B$\x20$", "\u{fffd}\u{fffd}" },
        .{ .iso2022_jp, "\x1b", "\u{fffd}" },
    }) |case| try expectText(case[0], case[1], case[2]);
}

test "a decoder that is strict stops at the first error and can start anew" {
    const gpa = std.testing.allocator;
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(gpa);
    var decoder: charset.Decoder = .{ .encoding = .shift_jis };
    try decoder.write(gpa, &out, "\x82", .{ .is_last = false, .is_fatal = true });
    try std.testing.expectError(error.Invalid, decoder.write(gpa, &out, "", .{ .is_fatal = true }));
    try decoder.write(gpa, &out, "\x82\xa0", .{ .is_fatal = true });
    try std.testing.expectEqualStrings("あ", out.items);
}

test "a form is written in its encoding, with references for what that lacks" {
    const gpa = std.testing.allocator;
    for ([_]struct { []const u8, Encoding, []const u8 }{
        .{ "a\u{e1}\u{20ac}\u{4e00}\u{1f4a9}\u{81}", .windows1252, "a\xe1\x80&#19968;&#128169;\x81" },
        .{ "\xed\xa0\x80!", .windows1252, "&#65533;!" },
        .{ "\xed\xa0\x80!\xff", .utf8, "\u{fffd}!\u{fffd}" },
        .{ "\u{e1}", .utf16be, "\u{e1}" },
        .{ "\u{e1}", .replacement, "\u{e1}" },
        .{ "\u{f7e4}\u{e4}", .x_user_defined, "\xe4&#228;" },
        .{ "가a힣☃갂", .euc_kr, "\xb0\xa1a\xc6\x52&#9731;\x81\x41" },
        .{ "€\u{e5e5}\u{4e02}\u{1f4a9}\u{e81e}\u{e4c6}", .gbk, "\x80&#58853;\x81@&#128169;\xfeY\xa1@" },
        .{ "€\u{1f4a9}\u{e7c7}\u{e7c8}\u{80}\u{ffff}", .gb18030, "\xa2\xe3\x949\xda3\x815\xf47\x836\xc80\x810\x810\x841\xa49" },
        .{ "\u{9ea6}\u{2626b}\u{3000}\u{2550}\u{203b5}\u{5341}\u{ffe2}", .big5, "&#40614;&#156267;\xa1@\xf9\xf9\xfdj\xa4\x51\xc8\xcd" },
        .{ "あ¥‾ｱ−\u{4e02}纊", .euc_jp, "\xa4\xa2\\~\x8e\xb1\xa1\xdd&#19970;\xf9\xa1" },
        .{ "あ¥‾ｱ−\u{80}纊\u{e000}", .shift_jis, "\x82\xa0\\~\xb1\x81\x7c\x80\xfa\\&#57344;" },
        .{ "¥‾s\\ﾐ佩", .iso2022_jp, "\x1b(J\\~s\x1b(B\\\x1b$B%_PP\x1b(B" },
        .{ "あ\x0e\u{203e}\x1b☃", .iso2022_jp, "\x1b$B$\"\x1b(B&#65533;\x1b(J~&#65533;&#9731;\x1b(B" },
    }) |case| {
        const got = try charset.encodeForForm(gpa, case[0], case[1]);
        defer gpa.free(got);
        errdefer std.debug.print("{s} {x}\n", .{ charset.nameOf(case[1]), got });
        try std.testing.expectEqualStrings(case[2], got);
    }
}

test "the query of an address has the bytes of its document" {
    const gpa = std.testing.allocator;
    for ([_]struct { []const u8, Encoding, []const u8 }{
        .{ "a=ä&b=%E4 '#☃", .windows1252, "a=%E4&b=%E4%20%27%23%26%239731%3B" },
        .{ "\u{3000}一", .big5, "%A1@%A4@" },
        .{ "\u{0393}", .iso2022_jp, "%1B$B&%23%1B(B" },
    }) |case| {
        const got = try charset.encodeQuery(gpa, case[0], case[1]);
        defer gpa.free(got);
        try std.testing.expectEqualStrings(case[2], got);
        try std.testing.expect(charset.changesQuery(case[0], case[1]));
    }
    try std.testing.expect(!charset.changesQuery("a=b", .big5));
    try std.testing.expect(!charset.changesQuery("ä", .utf16le));
    try std.testing.expect(!charset.changesQuery("ä", .utf8));
    try std.testing.expect(charset.changesQuery("\x1b", .iso2022_jp));
}

test "what an encoding writes it reads again, one character as well as many" {
    const gpa = std.testing.allocator;
    var text: std.ArrayList(u8) = .empty;
    defer text.deinit(gpa);
    for ([_][2]u21{ .{ 0x20, 0x7e }, .{ 0xa0, 0x4ff }, .{ 0x2000, 0x33ff }, .{ 0x4e00, 0x9fff }, .{ 0xac00, 0xd7a3 }, .{ 0xff01, 0xffe6 }, .{ 0x20000, 0x202ff } }) |range| {
        for (range[0]..range[1] + 1) |code| {
            // One in seven of the many is enough, and quick.
            if (code >= 0x2000 and code % 7 != 0) continue;
            var buf: [4]u8 = undefined;
            try text.appendSlice(gpa, buf[0..try std.unicode.utf8Encode(@intCast(code), &buf)]);
        }
    }
    for (std.enums.values(Encoding)) |encoding| {
        errdefer std.debug.print("{s}\n", .{charset.nameOf(encoding)});
        const bytes = try charset.encodeForForm(gpa, text.items, encoding);
        defer gpa.free(bytes);
        const read = try charset.toUtf8(gpa, bytes, charset.outputOf(encoding));
        defer gpa.free(read);
        var wanted: std.ArrayList(u8) = .empty;
        defer wanted.deinit(gpa);
        var singly: std.ArrayList(u8) = .empty;
        defer singly.deinit(gpa);
        var codes = (try std.unicode.Utf8View.init(text.items)).iterator();
        while (codes.nextCodepointSlice()) |one| {
            const alone = try charset.encodeForForm(gpa, one, encoding);
            defer gpa.free(alone);
            if (encoding != .iso2022_jp) try singly.appendSlice(gpa, alone);
            const back = try charset.toUtf8(gpa, alone, charset.outputOf(encoding));
            defer gpa.free(back);
            try wanted.appendSlice(gpa, back);
        }
        try std.testing.expectEqualStrings(wanted.items, read);
        if (encoding != .iso2022_jp) try std.testing.expectEqualSlices(u8, singly.items, bytes);
    }
}
