const std = @import("std");
const Font = @import("sfnt_metrics.zig").Font;
fn compare(comptime name: []const u8) !void {
    const f = try Font.parse(@embedFile(name ++ ".ttf"));
    try std.testing.expectEqual(@as(u16, 1000), f.units_per_em);
    try std.testing.expectEqual(@as(i16, 1069), f.ascent);
    try std.testing.expectEqual(@as(i16, -293), f.descent);
    try std.testing.expectEqual(@as(i16, 0), f.line_gap);
    try std.testing.expectEqual(@as(u16, 3317), f.glyph_count);
    try std.testing.expectEqual(@as(u16, 3316), f.metric_count);
    const map: []const u8 = @embedFile(name ++ ".cp");
    for (0..65536) |cp| {
        const expected = std.mem.readInt(u16, map[2 * cp ..][0..2], .big);
        try std.testing.expectEqual(expected, f.glyphForCodepoint(@intCast(cp)) orelse 0);
    }
    const widths: []const u8 = @embedFile(name ++ ".advance");
    for (0..f.glyph_count) |gid| {
        const expected = std.mem.readInt(u16, widths[2 * gid ..][0..2], .big);
        try std.testing.expectEqual(@as(?u16, expected), f.advanceForGlyph(@intCast(gid)));
    }
}
test "Noto Sans Regular: header, all BMP mappings, all glyph advances" {
    try compare("Regular");
}
test "Noto Sans Bold: header, all BMP mappings, all glyph advances" {
    try compare("Bold");
}
