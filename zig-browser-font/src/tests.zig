const std = @import("std");
const font_lib = @import("root.zig");
const synthetic = @import("synthetic.zig");
const ttf = font_lib.ttf;

comptime {
    _ = @import("bidi_tests.zig");
    _ = @import("bytecode_tests.zig");
    _ = @import("glyph_tests.zig");
    _ = @import("library_tests.zig");
}

test "parse synthetic TTF tables, cmap format 4 and 12, metrics, and kerning" {
    const allocator = std.testing.allocator;

    // Format 12 + short loca
    const bytes12 = try synthetic.build(allocator, .{ .long_loca = false, .include_format12 = true, .include_kern = true });
    defer allocator.free(bytes12);
    const font12 = try ttf.Font.parse(bytes12);
    try std.testing.expectEqual(@as(u16, 1000), font12.head.units_per_em);
    try std.testing.expectEqual(@as(u16, 5), font12.num_glyphs);
    try std.testing.expectEqual(@as(u16, 1), font12.glyphIndex('A'));
    try std.testing.expectEqual(@as(u16, 2), font12.glyphIndex('B'));
    try std.testing.expectEqual(@as(u16, 3), font12.glyphIndex('C'));
    try std.testing.expectEqual(@as(u16, 4), font12.glyphIndex(0x1F600));
    try std.testing.expectEqual(@as(u16, 0), font12.glyphIndex('Z'));

    const hm_a = try font12.horizontalMetrics(1);
    try std.testing.expectEqual(@as(u16, 700), hm_a.advance_width);
    try std.testing.expectEqual(@as(i16, 100), hm_a.left_side_bearing);
    try std.testing.expectEqual(@as(i16, -80), font12.kerning(1, 2));
    try std.testing.expectEqual(@as(i16, 30), font12.kerning(2, 3));
    try std.testing.expectEqual(@as(i16, 0), font12.kerning(1, 3));

    try std.testing.expectEqual(ttf.LineMetrics{ .ascent = 800, .descent = 200, .line_gap = 100 }, font12.lineMetrics());

    // Format 4 + long loca + no kern
    const bytes4 = try synthetic.build(allocator, .{ .long_loca = true, .include_format12 = false, .include_kern = false });
    defer allocator.free(bytes4);
    const font4 = try ttf.Font.parse(bytes4);
    try std.testing.expectEqual(@as(u16, 1), font4.glyphIndex('A'));
    try std.testing.expectEqual(@as(u16, 3), font4.glyphIndex('C'));
    try std.testing.expectEqual(@as(u16, 0), font4.glyphIndex(0x1F600));
    try std.testing.expectEqual(@as(i16, 0), font4.kerning(1, 2));
}

test "decode simple, curved, and composite glyphs with transforms" {
    const allocator = std.testing.allocator;
    const bytes = try synthetic.build(allocator, .{});
    defer allocator.free(bytes);
    const font = try ttf.Font.parse(bytes);

    var empty = try font.decodeGlyph(allocator, 0);
    defer empty.deinit(allocator);
    try std.testing.expect(empty.isEmpty());

    var simple = try font.decodeGlyph(allocator, 1);
    defer simple.deinit(allocator);
    try std.testing.expectEqual(@as(usize, 4), simple.points.len);
    try std.testing.expectEqual(@as(usize, 1), simple.contour_ends.len);
    try std.testing.expectApproxEqAbs(@as(f32, 100), simple.x_min, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 600), simple.x_max, 0.01);

    var curved = try font.decodeGlyph(allocator, 2);
    defer curved.deinit(allocator);
    try std.testing.expectEqual(@as(usize, 5), curved.points.len);
    try std.testing.expect(!curved.points[1].on_curve);
    try std.testing.expect(!curved.points[2].on_curve);

    // Composite glyph 'C' references 'A' (100..600, 0..700) scaled by 0.5 and offset (+50, +100).
    var comp = try font.decodeGlyph(allocator, 3);
    defer comp.deinit(allocator);
    try std.testing.expectEqual(@as(usize, 4), comp.points.len);
    try std.testing.expectApproxEqAbs(@as(f32, 100), comp.x_min, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 350), comp.x_max, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 100), comp.y_min, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 450), comp.y_max, 0.01);
}

test "malformed, truncated, and cyclic TTF inputs fail closed without panics or leaks" {
    const allocator = std.testing.allocator;

    try std.testing.expectError(error.Truncated, ttf.Font.parse(""));
    try std.testing.expectError(error.Truncated, ttf.Font.parse("short"));
    try std.testing.expectError(error.InvalidMagic, ttf.Font.parse(&[_]u8{ 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0 }));

    var bad_tables = [_]u8{ 0x00, 0x01, 0x00, 0x00, 0xFF, 0xFF, 0, 0, 0, 0, 0, 0 };
    try std.testing.expectError(error.TooManyTables, ttf.Font.parse(&bad_tables));

    // Every truncation prefix of a valid font must return an error cleanly.
    const valid = try synthetic.build(allocator, .{});
    defer allocator.free(valid);
    var len: usize = 0;
    while (len < valid.len) : (len += 1) {
        if (ttf.Font.parse(valid[0..len])) |_| {
            return error.TestUnexpectedResult;
        } else |err| switch (err) {
            error.Truncated,
            error.InvalidTableBounds,
            error.MissingRequiredTable,
            error.InvalidHead,
            error.InvalidMaxp,
            error.InvalidHhea,
            error.InvalidHmtx,
            error.InvalidCmap,
            error.InvalidLoca,
            error.TooManyTables,
            => {},
            else => return err,
        }
    }

    // Cyclic composite glyph must fail with CompositeDepthExceeded.
    const cyclic = try synthetic.build(allocator, .{ .composite_cycle = true });
    defer allocator.free(cyclic);
    const cyclic_font = try ttf.Font.parse(cyclic);
    try std.testing.expectError(error.CompositeDepthExceeded, cyclic_font.decodeGlyph(allocator, 3));

    // Out-of-range glyph id fails closed.
    try std.testing.expectError(error.InvalidGlyphId, cyclic_font.horizontalMetrics(99));
    try std.testing.expectError(error.InvalidGlyphId, cyclic_font.decodeGlyph(allocator, 99));
}
