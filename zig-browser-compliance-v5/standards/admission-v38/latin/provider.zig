const std = @import("std");
const face = @import("backend");
const regular = @embedFile("NotoSans-Regular.ttf");
const bold = @embedFile("NotoSans-Bold.ttf");

test "verified Noto Latin placements preserve byte boundaries and exact face-specific advances" {
    const both = try face.FontSet.init(regular, bold);
    var placements: [16]face.LatinPlacement = undefined;
    const sample = "Café Noël ẞ";
    const normal = both.resolveLatinRun(.{ .family = null, .font_px = 20, .weight = 500, .text = sample }, &placements).run;
    const ends = [_]usize{ 1, 2, 3, 5, 6, 7, 8, 10, 11, 12, 15 };
    const ids = [_]u16{ 38, 68, 73, 171, 3, 49, 82, 173, 79, 3, 1973 };
    const advances = [_]u16{ 632, 561, 344, 564, 260, 760, 605, 564, 258, 260, 709 };
    try std.testing.expectEqual(@as(u32, 1), normal.face_id);
    try std.testing.expectEqual(@as(u16, 1000), normal.units_per_em);
    try std.testing.expectEqual(ends.len, normal.placements.len);
    var start: usize = 0;
    var x: u32 = 0;
    for (ends, ids, advances, normal.placements) |end, id, advance, p| {
        try std.testing.expectEqual(start, p.byte_start);
        try std.testing.expectEqual(end, p.byte_end);
        try std.testing.expectEqual(id, p.glyph_id);
        try std.testing.expectEqual(advance, p.advance);
        try std.testing.expectEqual(x, p.pen_x);
        try std.testing.expectEqual((x * 32 + 12) / 25, p.x_64);
        try std.testing.expectEqual(id != 3, p.has_ink);
        start = end;
        x += advance;
    }
    try std.testing.expectEqual((x * 32 + 12) / 25, normal.total_advance_64);
    const bold_run = both.resolveLatinRun(.{ .family = null, .font_px = 20, .weight = 700, .text = "é" }, &placements).run;
    try std.testing.expectEqual(@as(u32, 2), bold_run.face_id);
    try std.testing.expectEqual(@as(u16, 591), bold_run.placements[0].advance);
    try std.testing.expectEqual(@as(u32, 756), bold_run.total_advance_64);
}

test "reject malformed, unshaped combining, controls, unsupported scripts without output mutation" {
    const set = try face.FontSet.init(regular, null);
    var placements: [2]face.LatinPlacement = undefined;
    const good = set.resolveLatinRun(.{ .family = null, .font_px = 20, .text = "éá" }, &placements);
    try std.testing.expect(good == .run);
    const before = placements;
    for ([_][]const u8{ "e\u{301}", "A\xf4\x90\x80\x80", "Aא", "AΩ", "A\u{200d}", "A🙂" }) |bad| {
        const result = set.resolveLatinRun(.{ .family = null, .font_px = 20, .text = bad }, &placements);
        try std.testing.expect(result == .rejected);
        try std.testing.expectEqual(@as(usize, 1), result.rejected.byte_start);
    }
    const short = set.resolveLatinRun(.{ .family = null, .font_px = 20, .text = "éáç" }, &placements).rejected;
    try std.testing.expectEqual(@as(usize, 6), short.byte_end);
    try std.testing.expectEqualDeep(before, placements);
    try std.testing.expect(set.resolveLatinRun(.{ .family = null, .font_px = 20, .weight = 700, .text = "é" }, &placements) == .unsupported_face);
    const previous = set.provider();
    try std.testing.expectEqual(null, previous.resolve(previous.ctx, .{ .family = null, .font_px = 20, .text = "é" }));
}
