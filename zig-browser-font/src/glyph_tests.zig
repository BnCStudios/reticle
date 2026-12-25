const std = @import("std");
const synthetic = @import("synthetic.zig");
const ttf = @import("ttf.zig");
const aa_path = @import("aa_path.zig");
const Point = @import("aa_edge.zig").Point;
const cache = @import("cache.zig");
const contrast = @import("contrast.zig");
const glyph_mod = @import("glyph.zig");
const hint_metrics = @import("hint_metrics.zig");
const testing = std.testing;

fn expectMask(expected: glyph_mod.Mask, rows: []const []const u8, mask: glyph_mod.Mask) !void {
    errdefer {
        std.debug.print("at {d},{d}\n", .{ mask.x, mask.y });
        for (0..mask.height) |y| std.debug.print("{any}\n", .{mask.pixels[y * mask.width ..][0..mask.width]});
    }
    try testing.expectEqual(expected.x, mask.x);
    try testing.expectEqual(expected.y, mask.y);
    try testing.expectEqual(rows.len, mask.height);
    for (rows, 0..) |row, y| try testing.expectEqualSlices(u8, row, mask.pixels[y * mask.width ..][0..mask.width]);
}

const Shapes = struct {
    bytes: []u8,
    font: ttf.Font,

    fn init() !Shapes {
        const bytes = try synthetic.build(testing.allocator, .{ .capitals = true });
        errdefer testing.allocator.free(bytes);
        return .{ .bytes = bytes, .font = try .parse(bytes) };
    }

    fn deinit(self: *Shapes) void {
        testing.allocator.free(self.bytes);
    }

    /// Glyph 1 is a box from 100 to 600 and from 0 to 700.
    fn box(self: *const Shapes, metrics: ?*const hint_metrics.Metrics, options: glyph_mod.Options) !glyph_mod.Mask {
        return glyph_mod.rasterize(testing.allocator, self.font, 1, if (metrics) |m| .{ .automatic = .{ .metrics = m, .non_base = false } } else .none, options);
    }
};

test "the coverage of a glyph is exact" {
    var shapes: Shapes = try .init();
    defer shapes.deinit();
    // 0.5 to 3, and 3.5 high.
    var plain = try shapes.box(null, .{ .size = 5 });
    defer plain.deinit(testing.allocator);
    const top = [_]u8{ 63, 127, 127 };
    const row = [_]u8{ 127, 255, 255 };
    try expectMask(.{ .x = 0, .y = -4 }, &.{ &top, &row, &row, &row }, plain);
    // Three quarters further: 1.25 to 3.75.
    var moved = try shapes.box(null, .{ .size = 5, .offset = 3 });
    defer moved.deinit(testing.allocator);
    const moved_top = [_]u8{ 95, 127, 95 };
    const moved_row = [_]u8{ 191, 255, 191 };
    try expectMask(.{ .x = 1, .y = -4 }, &.{ &moved_top, &moved_row, &moved_row, &moved_row }, moved);
}

test "hinting puts horizontal edges on whole pixels" {
    var shapes: Shapes = try .init();
    defer shapes.deinit();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const metrics = try hint_metrics.measure(arena.allocator(), shapes.font, .latin);
    var mask = try shapes.box(&metrics, .{ .size = 5 });
    defer mask.deinit(testing.allocator);
    // The box is as high as capitals, 3.5, which becomes 4. The sides stay.
    const row = [_]u8{ 127, 255, 255 };
    try expectMask(.{ .x = 0, .y = -4 }, &.{ &row, &row, &row, &row }, mask);
}

test "a symbol moves to where one of its sides meets a pixel" {
    var shapes: Shapes = try .init();
    defer shapes.deinit();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const metrics = try hint_metrics.measure(arena.allocator(), shapes.font, .symbol);
    var mask = try shapes.box(&metrics, .{ .size = 13 });
    defer mask.deinit(testing.allocator);
    // Designed from 1.3 to 7.8. An eighth of a pixel further it still has its width.
    try testing.expectEqual([4]i32{ 1, -10, 7, 10 }, [4]i32{ mask.x, mask.y, @intCast(mask.width), @intCast(mask.height) });
    for ([_]u8{ 147, 255, 255, 255, 255, 255, 235 }, mask.pixels[7..14]) |want, got| {
        try testing.expect(@abs(@as(i32, want) - got) <= 1);
    }
}

test "letters may take whole pixels to the side as well" {
    var shapes: Shapes = try .init();
    defer shapes.deinit();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const metrics = try hint_metrics.measure(arena.allocator(), shapes.font, .latin);
    const automatic: glyph_mod.Automatic = .{ .metrics = &metrics, .whole = true };
    var mask = try glyph_mod.rasterize(testing.allocator, shapes.font, 1, .{ .automatic = automatic }, .{ .size = 14 });
    defer mask.deinit(testing.allocator);
    // Designed from 1.4 to 8.4 and 9.8 high.
    try expectMask(.{ .x = 1, .y = -10 }, &@as([10][]const u8, @splat(&@as([7]u8, @splat(255)))), mask);
    // The space after the box shrinks with it, from 9.8.
    try testing.expectEqual(9, try glyph_mod.fittedAdvance(testing.allocator, shapes.font, 1, automatic, 14));
    try testing.expectEqual(10, glyph_mod.scaledAdvance(shapes.font, 1, 14));
    // Slanted letters keep their widths.
    var italic = automatic;
    italic.italic = true;
    try testing.expectEqual(10, try glyph_mod.fittedAdvance(testing.allocator, shapes.font, 1, italic, 14));
}

test "a bar with a serif below it is fitted like any other, as FreeType does" {
    // A bar from 600 to 700 with a serif down to 500, on a stem with a thin foot.
    const outline = [_]synthetic.Point{
        .{ .x = 100, .y = 500 }, .{ .x = 100, .y = 700 }, .{ .x = 700, .y = 700 }, .{ .x = 700, .y = 600 }, .{ .x = 450, .y = 600 },
        .{ .x = 450, .y = 40 },  .{ .x = 600, .y = 40 },  .{ .x = 600, .y = 0 },   .{ .x = 200, .y = 0 },   .{ .x = 200, .y = 40 },
        .{ .x = 350, .y = 40 },  .{ .x = 350, .y = 600 }, .{ .x = 200, .y = 600 }, .{ .x = 200, .y = 500 },
    };
    const bytes = try synthetic.build(testing.allocator, .{ .capitals = true, .outline = &outline });
    defer testing.allocator.free(bytes);
    const font: ttf.Font = try .parse(bytes);
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const metrics = try hint_metrics.measure(arena.allocator(), font, .latin);
    const automatic: glyph_mod.Automatic = .{ .metrics = &metrics, .whole = true };
    var mask = try glyph_mod.rasterize(testing.allocator, font, 1, .{ .automatic = automatic }, .{ .size = 24 });
    defer mask.deinit(testing.allocator);
    // Designed 2.4 thick. FreeType makes it 2 and 10/64, which is a quarter in
    // the third row, and would leave it at 2.4 if the serif still counted.
    for ([_]u8{ 255, 255, 64, 0 }, 0..) |want, y| try testing.expectEqual(want, mask.pixels[y * mask.width + 10]);
}

test "every glyph has the style of its script" {
    const gpa = testing.allocator;
    for ([_]bool{ false, true }) |ligature| {
        const bytes = try synthetic.build(gpa, .{ .ligature = ligature });
        defer gpa.free(bytes);
        const font: ttf.Font = try .parse(bytes);
        const styles = try hint_metrics.styles(gpa, font, &.init(font));
        defer gpa.free(styles);
        try testing.expectEqual(.latin, styles[font.glyphIndex('A')].script);
        try testing.expectEqual(.symbol, styles[0].script);
        // The triangle is a symbol until it stands for letters.
        try testing.expectEqual(@as(hint_metrics.Script, if (ligature) .latin else .symbol), styles[font.glyphIndex(0x1F600)].script);
    }
}

test "a slanted and a thickened glyph" {
    var shapes: Shapes = try .init();
    defer shapes.deinit();
    var slanted = try shapes.box(null, .{ .size = 40, .oblique = true });
    defer slanted.deinit(testing.allocator);
    // 28 high, so the top is 7 further to the right.
    try testing.expectEqual([4]i32{ 4, -28, 27, 28 }, [4]i32{ slanted.x, slanted.y, @intCast(slanted.width), @intCast(slanted.height) });
    try testing.expectEqual(0, slanted.pixels[0]);
    try testing.expectEqual(255, slanted.pixels[27 - 4]);
    var plain = try shapes.box(null, .{ .size = 40 });
    defer plain.deinit(testing.allocator);
    var thick = try shapes.box(null, .{ .size = 40, .bold = true });
    defer thick.deinit(testing.allocator);
    try testing.expect(thick.width > plain.width and thick.width <= plain.width + 4);
}

test "glyph sizes without sense draw nothing" {
    var shapes: Shapes = try .init();
    defer shapes.deinit();
    for ([_]f32{ 0, -1, std.math.nan(f32), std.math.inf(f32), glyph_mod.max_size + 1 }) |size| {
        const mask = try shapes.box(null, .{ .size = size });
        try testing.expectEqual(0, mask.pixels.len);
    }
}

test "shapes that overlap are filled once and a hole stays open" {
    var path: aa_path.Path = .{};
    defer path.deinit(testing.allocator);
    const Box = struct { x0: f32, y0: f32, x1: f32, y1: f32, back: bool = false };
    // Two boxes across each other, and one inside that winds the other way.
    for ([_]Box{
        .{ .x0 = 0, .y0 = 1, .x1 = 6, .y1 = 3 },
        .{ .x0 = 1, .y0 = 0, .x1 = 2.5, .y1 = 4 },
        .{ .x0 = 4, .y0 = 1.5, .x1 = 5, .y1 = 2.5, .back = true },
    }) |b| {
        try path.moveTo(testing.allocator, .{ .x = b.x0, .y = b.y0 });
        try path.lineTo(testing.allocator, if (b.back) .{ .x = b.x0, .y = b.y1 } else .{ .x = b.x1, .y = b.y0 });
        try path.lineTo(testing.allocator, .{ .x = b.x1, .y = b.y1 });
        try path.lineTo(testing.allocator, if (b.back) .{ .x = b.x1, .y = b.y0 } else .{ .x = b.x0, .y = b.y1 });
        try path.lineTo(testing.allocator, .{ .x = b.x0, .y = b.y0 });
    }
    const area = path.bounds().?;
    var pixels: [6 * 4]u8 = undefined;
    try testing.expectEqual(pixels.len, area.width() * area.height());
    try aa_path.fill(testing.allocator, path, area, &pixels);
    const expected = [_][6]u8{
        .{ 0, 255, 128, 0, 0, 0 },
        .{ 255, 255, 255, 255, 128, 255 },
        .{ 255, 255, 255, 255, 128, 255 },
        .{ 0, 255, 128, 0, 0, 0 },
    };
    for (expected, 0..) |row, y| for (row, pixels[y * 6 ..][0..6], 0..) |want, got, x| {
        errdefer std.debug.print("{d},{d}: {d} instead of {d}\n", .{ x, y, got, want });
        try testing.expect(@abs(@as(i32, want) - got) <= 2);
    };
}

test "pixels in twos under a slanted edge are marked if the shape is not convex" {
    const edge = [_]Point{ .{ .x = 0.5, .y = 0 }, .{ .x = 40, .y = 0 }, .{ .x = 40, .y = 4 }, .{ .x = 4.5, .y = 4 } };
    for ([_]bool{ true, false }) |second_box| {
        var path: aa_path.Path = .{};
        defer path.deinit(testing.allocator);
        const more = [_]Point{ .{ .x = 50, .y = 0 }, .{ .x = 60, .y = 0 }, .{ .x = 60, .y = 4 }, .{ .x = 50, .y = 4 } };
        for ([_][4]Point{ edge, more }, 0..) |points, i| {
            if (i == 1 and !second_box) break;
            try path.moveTo(testing.allocator, points[0]);
            for (points[1..]) |p| try path.lineTo(testing.allocator, p);
            try path.lineTo(testing.allocator, points[0]);
        }
        const area: aa_path.Bounds = .{ .x0 = 0, .y0 = 0, .x1 = 60, .y1 = 4 };
        var pixels: [60 * 4]u8 = undefined;
        var pairs: [60 * 4]bool = undefined;
        try aa_path.fillMarking(testing.allocator, path, area, &pixels, &pairs);
        for (pairs, 0..) |marked, i| {
            const x = i % 60;
            const y = i / 60;
            errdefer std.debug.print("{d},{d}\n", .{ x, y });
            try testing.expectEqual(second_box and (x == y or x == y + 1), marked);
        }
        var plain: [60 * 4]u8 = undefined;
        try aa_path.fill(testing.allocator, path, area, &plain);
        try testing.expectEqualSlices(u8, &plain, &pixels);
    }
}

fn testKey(glyph: u16) cache.Key {
    return .{ .face = 0, .glyph = glyph, .size = 0, .offset = 0, .oblique = false, .bold = false, .whole = false };
}

test "the glyphs not used for longest are forgotten first" {
    const gpa = testing.allocator;
    var glyphs: cache.GlyphCache = .{ .max_entries = 3, .max_bytes = 800 };
    defer glyphs.deinit(gpa);
    for (1..4) |i| _ = try glyphs.put(gpa, testKey(@intCast(i)), .{ .pixels = try gpa.alloc(u8, 10) });
    try testing.expect(glyphs.get(testKey(1)) != null);
    _ = try glyphs.put(gpa, testKey(4), .{ .pixels = try gpa.alloc(u8, 10) });
    try testing.expectEqual(null, glyphs.get(testKey(2)));
    for ([_]u16{ 1, 3, 4 }) |g| try testing.expect(glyphs.get(testKey(g)) != null);

    // The number of bytes is limited as well.
    glyphs.max_entries = 100;
    for (5..20) |i| _ = try glyphs.put(gpa, testKey(@intCast(i)), .{ .pixels = try gpa.alloc(u8, 100) });
    try testing.expectEqual(800, glyphs.bytes);
    try testing.expectEqual(8, glyphs.count());
    try testing.expect(glyphs.get(testKey(19)) != null);
    var large: [101]u8 = undefined;
    try testing.expect(!glyphs.fits(.{ .pixels = &large }));
}

test "coverage depends on the brightness of the text" {
    const tables: contrast.Tables = .init(0.2, 1.1875);
    const black = tables.forColor(0, 0, 0);
    const white = tables.forColor(255, 255, 255);
    for (0..255) |i| {
        try testing.expect(black[i] <= black[i + 1] and white[i] <= white[i + 1]);
    }
    // As Chrome draws them.
    try testing.expectEqual([5]u8{ 0, 64, 125, 187, 255 }, [5]u8{ black[0], black[64], black[128], black[192], black[255] });
    try testing.expectEqual([5]u8{ 0, 80, 143, 201, 255 }, [5]u8{ white[0], white[64], white[128], white[192], white[255] });
    // Green looks brighter than blue.
    try testing.expectEqual(tables.forColor(0, 255, 0), tables.forColor(180, 180, 180));
    try testing.expectEqual(tables.forColor(0, 0, 255), black);
}
