const std = @import("std");
const OutlineFont = @import("sfnt_outline.zig").OutlineFont;
const Segment = @import("sfnt_outline.zig").Segment;
const Point = @import("sfnt_outline.zig").Point;
fn i32be(b: []const u8) i32 {
    return std.mem.readInt(i32, b[0..4], .big);
}
fn point(b: []const u8) Point {
    return .{ .x = i32be(b), .y = i32be(b[4..]) };
}
fn compare(comptime face: []const u8) !void {
    const f = try OutlineFont.parse(@embedFile("NotoSans-" ++ face ++ ".ttf"));
    const expected: []const u8 = @embedFile(face ++ ".expected");
    var pos: usize = 0;
    var out: [2600]Segment = undefined;
    for (0..f.glyph_count) |id| {
        const n = std.mem.readInt(u16, expected[pos..][0..2], .big);
        pos += 2;
        if (n == 65535) {
            try std.testing.expectError(error.UnsupportedComposite, f.glyphSegments(@intCast(id), &out));
            continue;
        }
        const actual = f.glyphSegments(@intCast(id), &out) catch |e| {
            std.debug.print("unreadable glyph {d}\n", .{id});
            return e;
        };
        try std.testing.expectEqual(n, actual.len);
        for (actual) |s| {
            const b = expected[pos..][0..17];
            const seg: Segment = switch (b[0]) {
                0 => .{ .move = point(b[1..]) },
                1 => .{ .line = point(b[1..]) },
                2 => .{ .quad = .{ .control = point(b[1..]), .end = point(b[9..]) } },
                3 => .close,
                else => unreachable,
            };
            try std.testing.expectEqualDeep(seg, s);
            pos += 17;
        }
    }
    try std.testing.expectEqual(expected.len, pos);
}
test "Regular full glyph set" {
    try compare("Regular");
}
test "Bold full glyph set" {
    try compare("Bold");
}
