const std = @import("std");
const font_lib = @import("root.zig");
const ttf = font_lib.ttf;
const raster = font_lib.raster;
const cache = font_lib.cache;

const SyntheticFontOptions = struct {
    long_loca: bool = false,
    include_format12: bool = true,
    include_kern: bool = true,
    composite_cycle: bool = false,
};

fn writeU16(list: *std.ArrayList(u8), allocator: std.mem.Allocator, v: u16) !void {
    var buf: [2]u8 = undefined;
    std.mem.writeInt(u16, &buf, v, .big);
    try list.appendSlice(allocator, &buf);
}

fn writeI16(list: *std.ArrayList(u8), allocator: std.mem.Allocator, v: i16) !void {
    try writeU16(list, allocator, @bitCast(v));
}

fn writeU32(list: *std.ArrayList(u8), allocator: std.mem.Allocator, v: u32) !void {
    var buf: [4]u8 = undefined;
    std.mem.writeInt(u32, &buf, v, .big);
    try list.appendSlice(allocator, &buf);
}

fn pad4(list: *std.ArrayList(u8), allocator: std.mem.Allocator) !void {
    while ((list.items.len & 3) != 0) {
        try list.append(allocator, 0);
    }
}

/// Encodes a simple glyph with a single contour using 16-bit deltas.
fn encodeSimpleGlyph(
    allocator: std.mem.Allocator,
    pts: []const struct { x: i16, y: i16, on: bool },
) ![]u8 {
    var g: std.ArrayList(u8) = .empty;
    errdefer g.deinit(allocator);

    var min_x = pts[0].x;
    var min_y = pts[0].y;
    var max_x = pts[0].x;
    var max_y = pts[0].y;
    for (pts[1..]) |p| {
        min_x = @min(min_x, p.x);
        min_y = @min(min_y, p.y);
        max_x = @max(max_x, p.x);
        max_y = @max(max_y, p.y);
    }

    try writeI16(&g, allocator, 1); // numberOfContours
    try writeI16(&g, allocator, min_x);
    try writeI16(&g, allocator, min_y);
    try writeI16(&g, allocator, max_x);
    try writeI16(&g, allocator, max_y);
    try writeU16(&g, allocator, @intCast(pts.len - 1)); // endPtsOfContours[0]
    try writeU16(&g, allocator, 0); // instructionLength

    for (pts) |p| {
        const flag: u8 = if (p.on) 0x01 else 0x00;
        try g.append(allocator, flag);
    }
    var prev_x: i16 = 0;
    for (pts) |p| {
        try writeI16(&g, allocator, p.x - prev_x);
        prev_x = p.x;
    }
    var prev_y: i16 = 0;
    for (pts) |p| {
        try writeI16(&g, allocator, p.y - prev_y);
        prev_y = p.y;
    }
    if ((g.items.len & 1) != 0) try g.append(allocator, 0);
    return g.toOwnedSlice(allocator);
}

fn encodeCompositeGlyph(
    allocator: std.mem.Allocator,
    sub_glyph_id: u16,
    dx: i16,
    dy: i16,
    scale_f2dot14: i16,
) ![]u8 {
    var g: std.ArrayList(u8) = .empty;
    errdefer g.deinit(allocator);

    try writeI16(&g, allocator, -1); // composite
    try writeI16(&g, allocator, 0);
    try writeI16(&g, allocator, 0);
    try writeI16(&g, allocator, 1000);
    try writeI16(&g, allocator, 1000);

    // ARG_1_AND_2_ARE_WORDS (0x0001) | ARGS_ARE_XY_VALUES (0x0002) | WE_HAVE_A_SCALE (0x0008)
    try writeU16(&g, allocator, 0x0001 | 0x0002 | 0x0008);
    try writeU16(&g, allocator, sub_glyph_id);
    try writeI16(&g, allocator, dx);
    try writeI16(&g, allocator, dy);
    try writeI16(&g, allocator, scale_f2dot14);
    if ((g.items.len & 1) != 0) try g.append(allocator, 0);
    return g.toOwnedSlice(allocator);
}

/// Builds a minimal valid TrueType font with 5 glyphs:
///   0: .notdef (empty)
///   1: 'A' (0x41) — simple square contour (100..600, 0..700)
///   2: 'B' (0x42) — quadratic Bezier arch contour (true curves)
///   3: 'C' (0x43) — composite glyph referencing 'A', translated (+50, +100) and scaled 0.5x
///   4: U+1F600    — simple triangle contour (mapped only via cmap format 12)
fn buildSyntheticTtf(allocator: std.mem.Allocator, opts: SyntheticFontOptions) ![]u8 {
    const num_glyphs: u16 = 5;
    const units_per_em: u16 = 1000;

    // 1. head
    var head: std.ArrayList(u8) = .empty;
    defer head.deinit(allocator);
    try writeU16(&head, allocator, 1); // major
    try writeU16(&head, allocator, 0); // minor
    try writeU32(&head, allocator, 0x00010000); // fontRevision
    try writeU32(&head, allocator, 0); // checksumAdjustment
    try writeU32(&head, allocator, 0x5F0F3CF5); // magicNumber
    try writeU16(&head, allocator, 0); // flags
    try writeU16(&head, allocator, units_per_em);
    try head.appendNTimes(allocator, 0, 16); // created + modified
    try writeI16(&head, allocator, 0); // xMin
    try writeI16(&head, allocator, -200); // yMin
    try writeI16(&head, allocator, 900); // xMax
    try writeI16(&head, allocator, 800); // yMax
    try writeU16(&head, allocator, 0); // macStyle
    try writeU16(&head, allocator, 8); // lowestRecPPEM
    try writeI16(&head, allocator, 2); // fontDirectionHint
    try writeI16(&head, allocator, if (opts.long_loca) 1 else 0);
    try writeI16(&head, allocator, 0); // glyphDataFormat

    // 2. maxp
    var maxp: std.ArrayList(u8) = .empty;
    defer maxp.deinit(allocator);
    try writeU32(&maxp, allocator, 0x00005000); // version 0.5
    try writeU16(&maxp, allocator, num_glyphs);

    // 3. hhea
    var hhea: std.ArrayList(u8) = .empty;
    defer hhea.deinit(allocator);
    try writeU32(&hhea, allocator, 0x00010000); // version 1.0
    try writeI16(&hhea, allocator, 800); // ascent
    try writeI16(&hhea, allocator, -200); // descent
    try writeI16(&hhea, allocator, 100); // lineGap
    try writeU16(&hhea, allocator, 750); // advanceWidthMax
    try hhea.appendNTimes(allocator, 0, 22); // metrics/reserved
    try writeU16(&hhea, allocator, num_glyphs); // numberOfHMetrics

    // 4. hmtx
    var hmtx: std.ArrayList(u8) = .empty;
    defer hmtx.deinit(allocator);
    const advances = [_]u16{ 500, 700, 650, 600, 750 };
    const lsbs = [_]i16{ 0, 100, 50, 50, 20 };
    for (0..num_glyphs) |i| {
        try writeU16(&hmtx, allocator, advances[i]);
        try writeI16(&hmtx, allocator, lsbs[i]);
    }

    // 5. glyf + loca
    const g1 = try encodeSimpleGlyph(allocator, &.{
        .{ .x = 100, .y = 0, .on = true },
        .{ .x = 100, .y = 700, .on = true },
        .{ .x = 600, .y = 700, .on = true },
        .{ .x = 600, .y = 0, .on = true },
    });
    defer allocator.free(g1);

    // Curved contour with consecutive off-curve points to exercise midpoint synthesis.
    const g2 = try encodeSimpleGlyph(allocator, &.{
        .{ .x = 100, .y = 0, .on = true },
        .{ .x = 50, .y = 500, .on = false },
        .{ .x = 350, .y = 780, .on = false },
        .{ .x = 650, .y = 500, .on = false },
        .{ .x = 600, .y = 0, .on = true },
    });
    defer allocator.free(g2);

    const g3 = if (opts.composite_cycle)
        try encodeCompositeGlyph(allocator, 3, 0, 0, 16384)
    else
        try encodeCompositeGlyph(allocator, 1, 50, 100, 8192);
    defer allocator.free(g3);

    const g4 = try encodeSimpleGlyph(allocator, &.{
        .{ .x = 100, .y = 0, .on = true },
        .{ .x = 400, .y = 700, .on = true },
        .{ .x = 700, .y = 0, .on = true },
    });
    defer allocator.free(g4);

    var glyf: std.ArrayList(u8) = .empty;
    defer glyf.deinit(allocator);
    var offsets: [num_glyphs + 1]u32 = undefined;
    offsets[0] = 0;
    offsets[1] = @intCast(glyf.items.len); // empty .notdef
    try glyf.appendSlice(allocator, g1);
    offsets[2] = @intCast(glyf.items.len);
    try glyf.appendSlice(allocator, g2);
    offsets[3] = @intCast(glyf.items.len);
    try glyf.appendSlice(allocator, g3);
    offsets[4] = @intCast(glyf.items.len);
    try glyf.appendSlice(allocator, g4);
    offsets[5] = @intCast(glyf.items.len);

    var loca: std.ArrayList(u8) = .empty;
    defer loca.deinit(allocator);
    for (offsets) |off| {
        if (opts.long_loca) {
            try writeU32(&loca, allocator, off);
        } else {
            try writeU16(&loca, allocator, @intCast(off / 2));
        }
    }

    // 6. cmap (format 4 for BMP + optional format 12 for astral U+1F600)
    var fmt4: std.ArrayList(u8) = .empty;
    defer fmt4.deinit(allocator);
    const seg_count: u16 = 2; // ['A'..'C' -> 1..3], [0xFFFF..0xFFFF -> 0]
    try writeU16(&fmt4, allocator, 4); // format
    try writeU16(&fmt4, allocator, 16 + seg_count * 8); // length
    try writeU16(&fmt4, allocator, 0); // language
    try writeU16(&fmt4, allocator, seg_count * 2); // segCountX2
    try writeU16(&fmt4, allocator, 4); // searchRange
    try writeU16(&fmt4, allocator, 1); // entrySelector
    try writeU16(&fmt4, allocator, 0); // rangeShift
    // endCode
    try writeU16(&fmt4, allocator, 'C');
    try writeU16(&fmt4, allocator, 0xFFFF);
    try writeU16(&fmt4, allocator, 0); // reservedPad
    // startCode
    try writeU16(&fmt4, allocator, 'A');
    try writeU16(&fmt4, allocator, 0xFFFF);
    // idDelta: 'A'(65) + (-64) = 1
    try writeI16(&fmt4, allocator, -64);
    try writeI16(&fmt4, allocator, 1);
    // idRangeOffset
    try writeU16(&fmt4, allocator, 0);
    try writeU16(&fmt4, allocator, 0);

    var fmt12: std.ArrayList(u8) = .empty;
    defer fmt12.deinit(allocator);
    if (opts.include_format12) {
        try writeU16(&fmt12, allocator, 12); // format
        try writeU16(&fmt12, allocator, 0); // reserved
        try writeU32(&fmt12, allocator, 16 + 2 * 12); // length
        try writeU32(&fmt12, allocator, 0); // language
        try writeU32(&fmt12, allocator, 2); // numGroups
        // group 0: 'A'..'C' -> 1..3
        try writeU32(&fmt12, allocator, 'A');
        try writeU32(&fmt12, allocator, 'C');
        try writeU32(&fmt12, allocator, 1);
        // group 1: U+1F600 -> 4
        try writeU32(&fmt12, allocator, 0x1F600);
        try writeU32(&fmt12, allocator, 0x1F600);
        try writeU32(&fmt12, allocator, 4);
    }

    var cmap: std.ArrayList(u8) = .empty;
    defer cmap.deinit(allocator);
    const cmap_tables: u16 = if (opts.include_format12) 2 else 1;
    try writeU16(&cmap, allocator, 0); // version
    try writeU16(&cmap, allocator, cmap_tables);
    const fmt4_off: u32 = 4 + @as(u32, cmap_tables) * 8;
    try writeU16(&cmap, allocator, 3); // platform Windows
    try writeU16(&cmap, allocator, 1); // Unicode BMP
    try writeU32(&cmap, allocator, fmt4_off);
    if (opts.include_format12) {
        try writeU16(&cmap, allocator, 3); // platform Windows
        try writeU16(&cmap, allocator, 10); // Unicode full
        try writeU32(&cmap, allocator, fmt4_off + @as(u32, @intCast(fmt4.items.len)));
    }
    try cmap.appendSlice(allocator, fmt4.items);
    if (opts.include_format12) try cmap.appendSlice(allocator, fmt12.items);

    // 7. kern (optional format 0)
    var kern: std.ArrayList(u8) = .empty;
    defer kern.deinit(allocator);
    if (opts.include_kern) {
        try writeU16(&kern, allocator, 0); // version
        try writeU16(&kern, allocator, 1); // nTables
        // subtable header (6 bytes) + format 0 header (8 bytes) + 2 pairs (12 bytes) = 26 bytes
        try writeU16(&kern, allocator, 0); // subtable version
        try writeU16(&kern, allocator, 26); // length
        try writeU16(&kern, allocator, 0x0001); // format 0, horizontal
        try writeU16(&kern, allocator, 2); // nPairs
        try writeU16(&kern, allocator, 12); // searchRange
        try writeU16(&kern, allocator, 1); // entrySelector
        try writeU16(&kern, allocator, 0); // rangeShift
        // ('A'=1, 'B'=2) -> -80
        try writeU16(&kern, allocator, 1);
        try writeU16(&kern, allocator, 2);
        try writeI16(&kern, allocator, -80);
        // ('B'=2, 'C'=3) -> +30
        try writeU16(&kern, allocator, 2);
        try writeU16(&kern, allocator, 3);
        try writeI16(&kern, allocator, 30);
    }

    const TableDef = struct { tag: [4]u8, bytes: []const u8 };
    var defs: std.ArrayList(TableDef) = .empty;
    defer defs.deinit(allocator);
    try defs.append(allocator, .{ .tag = "cmap".*, .bytes = cmap.items });
    try defs.append(allocator, .{ .tag = "glyf".*, .bytes = glyf.items });
    try defs.append(allocator, .{ .tag = "head".*, .bytes = head.items });
    try defs.append(allocator, .{ .tag = "hhea".*, .bytes = hhea.items });
    try defs.append(allocator, .{ .tag = "hmtx".*, .bytes = hmtx.items });
    if (opts.include_kern) {
        try defs.append(allocator, .{ .tag = "kern".*, .bytes = kern.items });
    }
    try defs.append(allocator, .{ .tag = "loca".*, .bytes = loca.items });
    try defs.append(allocator, .{ .tag = "maxp".*, .bytes = maxp.items });

    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);

    const n_tables: u16 = @intCast(defs.items.len);
    try writeU32(&out, allocator, 0x00010000);
    try writeU16(&out, allocator, n_tables);
    try writeU16(&out, allocator, 0);
    try writeU16(&out, allocator, 0);
    try writeU16(&out, allocator, 0);

    const dir_start = out.items.len;
    try out.appendNTimes(allocator, 0, @as(usize, n_tables) * 16);

    for (defs.items, 0..) |def, i| {
        try pad4(&out, allocator);
        const off: u32 = @intCast(out.items.len);
        const len: u32 = @intCast(def.bytes.len);
        try out.appendSlice(allocator, def.bytes);

        const rec_off = dir_start + i * 16;
        @memcpy(out.items[rec_off .. rec_off + 4], &def.tag);
        std.mem.writeInt(u32, out.items[rec_off + 4 ..][0..4], 0, .big);
        std.mem.writeInt(u32, out.items[rec_off + 8 ..][0..4], off, .big);
        std.mem.writeInt(u32, out.items[rec_off + 12 ..][0..4], len, .big);
    }

    return out.toOwnedSlice(allocator);
}

test "parse synthetic TTF tables, cmap format 4 and 12, metrics, and kerning" {
    const allocator = std.testing.allocator;

    // Format 12 + short loca
    const bytes12 = try buildSyntheticTtf(allocator, .{ .long_loca = false, .include_format12 = true, .include_kern = true });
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

    const lm = font12.lineMetrics(64); // 16px
    try std.testing.expectApproxEqAbs(@as(f32, 12.8), lm.ascent, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, -3.2), lm.descent, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 17.6), lm.line_height, 0.01);

    // Format 4 + long loca + no kern
    const bytes4 = try buildSyntheticTtf(allocator, .{ .long_loca = true, .include_format12 = false, .include_kern = false });
    defer allocator.free(bytes4);
    const font4 = try ttf.Font.parse(bytes4);
    try std.testing.expectEqual(@as(u16, 1), font4.glyphIndex('A'));
    try std.testing.expectEqual(@as(u16, 3), font4.glyphIndex('C'));
    try std.testing.expectEqual(@as(u16, 0), font4.glyphIndex(0x1F600));
    try std.testing.expectEqual(@as(i16, 0), font4.kerning(1, 2));
}

test "decode simple, curved, and composite glyphs with transforms" {
    const allocator = std.testing.allocator;
    const bytes = try buildSyntheticTtf(allocator, .{});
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

test "AA rasterizer produces non-blank coverage with intermediate alpha values" {
    const allocator = std.testing.allocator;
    const bytes = try buildSyntheticTtf(allocator, .{});
    defer allocator.free(bytes);
    const font = try ttf.Font.parse(bytes);

    // Curved arch glyph 'B' at 20px (80 quarter-pt)
    var outline = try font.decodeGlyph(allocator, 2);
    defer outline.deinit(allocator);
    var bmp = try raster.rasterizeOutline(allocator, outline, font.head.units_per_em, 650, 80);
    defer bmp.deinit(allocator);

    try std.testing.expect(bmp.width > 0);
    try std.testing.expect(bmp.height > 0);
    try std.testing.expectApproxEqAbs(@as(f32, 13.0), bmp.advance_x, 0.01);

    var zero_count: usize = 0;
    var mid_count: usize = 0;
    var full_count: usize = 0;
    for (bmp.pixels) |p| {
        if (p == 0) {
            zero_count += 1;
        } else if (p == 255) {
            full_count += 1;
        } else {
            mid_count += 1;
        }
    }
    try std.testing.expect(full_count > 0);
    try std.testing.expect(mid_count > 0);
    try std.testing.expect(zero_count > 0);
}

test "LRU glyph cache enforces entry count and byte budget evictions without leaks" {
    const allocator = std.testing.allocator;
    const bytes = try buildSyntheticTtf(allocator, .{});
    defer allocator.free(bytes);
    const font = try ttf.Font.parse(bytes);

    try std.testing.expectError(error.InvalidBudget, cache.GlyphCache.init(allocator, 0, 1024));
    try std.testing.expectError(error.InvalidBudget, cache.GlyphCache.init(allocator, 8, 0));

    var gc = try cache.GlyphCache.init(allocator, 2, 4096);
    defer gc.deinit();

    const k_a: cache.GlyphKey = .{ .codepoint = 'A', .px_size_quarter_pt = 64 };
    const k_b: cache.GlyphKey = .{ .codepoint = 'B', .px_size_quarter_pt = 64 };
    const k_c: cache.GlyphKey = .{ .codepoint = 'C', .px_size_quarter_pt = 64 };

    _ = try gc.getOrRasterize(font, k_a);
    _ = try gc.getOrRasterize(font, k_b);
    try std.testing.expectEqual(@as(usize, 2), gc.count());
    try std.testing.expectEqual(@as(usize, 0), gc.evictions);

    // Touch 'A' so 'B' becomes LRU.
    try std.testing.expect(gc.get(k_a) != null);
    _ = try gc.getOrRasterize(font, k_c);
    try std.testing.expectEqual(@as(usize, 2), gc.count());
    try std.testing.expectEqual(@as(usize, 1), gc.evictions);
    try std.testing.expect(gc.get(k_b) == null);
    try std.testing.expect(gc.get(k_a) != null);
    try std.testing.expect(gc.get(k_c) != null);

    // Byte-cap eviction.
    var byte_cache = try cache.GlyphCache.init(allocator, 16, 150);
    defer byte_cache.deinit();
    _ = try byte_cache.getOrRasterize(font, k_a);
    _ = try byte_cache.getOrRasterize(font, k_b);
    try std.testing.expect(byte_cache.bytes_used <= 150);
    try std.testing.expect(byte_cache.evictions >= 1);
}

test "measureText includes kerning and UTF-8; blitGlyphRgba blends and clips safely" {
    const allocator = std.testing.allocator;
    const bytes = try buildSyntheticTtf(allocator, .{});
    defer allocator.free(bytes);
    const font = try ttf.Font.parse(bytes);

    // "ABC" at 16px (64 quarter-pt): advances = 700+650+600 = 1950, kerns = -80+30 = -50 -> 1900 * 0.016 = 30.4
    const m = cache.measureText(font, "ABC", 64);
    try std.testing.expectApproxEqAbs(@as(f32, 30.4), m.width, 0.02);

    // UTF-8 astral codepoint U+1F600: advance 750 * 0.016 = 12.0
    const m_astral = cache.measureText(font, "\xF0\x9F\x98\x80", 64);
    try std.testing.expectApproxEqAbs(@as(f32, 12.0), m_astral.width, 0.02);

    // Invalid UTF-8 bytes are skipped safely without panicking.
    const m_bad = cache.measureText(font, "A\xFF\xFEB", 64);
    try std.testing.expectApproxEqAbs(@as(f32, (700.0 + 650.0) * 0.016), m_bad.width, 0.02);

    // Blit onto an RGBA8888 surface and verify blending + edge clipping.
    var outline = try font.decodeGlyph(allocator, 1);
    defer outline.deinit(allocator);
    var bmp = try raster.rasterizeOutline(allocator, outline, font.head.units_per_em, 700, 64);
    defer bmp.deinit(allocator);

    const sw: u32 = 32;
    const sh: u32 = 32;
    const stride: usize = sw * 4;
    const surface = try allocator.alloc(u8, stride * sh);
    defer allocator.free(surface);
    @memset(surface, 0);

    // Normal blit
    cache.blitGlyphRgba(surface, sw, sh, stride, 4, 4, bmp, .{ .r = 255, .g = 128, .b = 0, .a = 255 });
    var nonzero_alpha: usize = 0;
    for (0..sw * sh) |i| {
        if (surface[i * 4 + 3] > 0) nonzero_alpha += 1;
    }
    try std.testing.expect(nonzero_alpha > 0);

    // Clipped negative and beyond-edge blits must not panic or corrupt bounds.
    cache.blitGlyphRgba(surface, sw, sh, stride, -100, -100, bmp, .{ .r = 0, .g = 255, .b = 0, .a = 255 });
    cache.blitGlyphRgba(surface, sw, sh, stride, 28, 28, bmp, .{ .r = 0, .g = 0, .b = 255, .a = 255 });
}

test "malformed, truncated, and cyclic TTF inputs fail closed without panics or leaks" {
    const allocator = std.testing.allocator;

    try std.testing.expectError(error.Truncated, ttf.Font.parse(""));
    try std.testing.expectError(error.Truncated, ttf.Font.parse("short"));
    try std.testing.expectError(error.InvalidMagic, ttf.Font.parse(&[_]u8{ 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0 }));

    var bad_tables = [_]u8{ 0x00, 0x01, 0x00, 0x00, 0xFF, 0xFF, 0, 0, 0, 0, 0, 0 };
    try std.testing.expectError(error.TooManyTables, ttf.Font.parse(&bad_tables));

    // Every truncation prefix of a valid font must return an error cleanly.
    const valid = try buildSyntheticTtf(allocator, .{});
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
    const cyclic = try buildSyntheticTtf(allocator, .{ .composite_cycle = true });
    defer allocator.free(cyclic);
    const cyclic_font = try ttf.Font.parse(cyclic);
    try std.testing.expectError(error.CompositeDepthExceeded, cyclic_font.decodeGlyph(allocator, 3));

    // Out-of-range glyph id fails closed.
    try std.testing.expectError(error.InvalidGlyphId, cyclic_font.horizontalMetrics(99));
    try std.testing.expectError(error.InvalidGlyphId, cyclic_font.decodeGlyph(allocator, 99));
}

test "rasterizeOutline rejects invalid units_per_em without panicking" {
    const allocator = std.testing.allocator;
    const data = try buildSyntheticTtf(allocator, .{});
    defer allocator.free(data);
    const font = try ttf.Font.parse(data);

    var outline = try font.decodeGlyph(allocator, 1);
    defer outline.deinit(allocator);

    try std.testing.expectError(error.InvalidSize, raster.rasterizeOutline(allocator, outline, 0, 700, 64));
    try std.testing.expectError(error.InvalidSize, raster.rasterizeOutline(allocator, outline, 15, 700, 64));
    try std.testing.expectError(error.InvalidSize, raster.rasterizeOutline(allocator, outline, 16385, 700, 64));
}

test "GlyphCache.getOrRasterize handles OOM cleanly without double-free or slot leaks" {
    const base_alloc = std.testing.allocator;
    const data = try buildSyntheticTtf(base_alloc, .{});
    defer base_alloc.free(data);
    const font = try ttf.Font.parse(data);

    // Sweep every allocation point during initial insert and during LRU eviction.
    var fail_index: usize = 0;
    while (fail_index < 64) : (fail_index += 1) {
        var failing = std.testing.FailingAllocator.init(base_alloc, .{ .fail_index = fail_index });
        var gc = try cache.GlyphCache.init(failing.allocator(), 2, 1024 * 1024);
        defer gc.deinit();

        const r1 = gc.getOrRasterize(font, .{ .codepoint = 'A', .px_size_quarter_pt = 64 });
        if (r1) |_| {} else |err| {
            try std.testing.expectEqual(error.OutOfMemory, err);
            try std.testing.expect(gc.entries.items.len <= 2);
            continue;
        }

        const r2 = gc.getOrRasterize(font, .{ .codepoint = 'B', .px_size_quarter_pt = 64 });
        if (r2) |_| {} else |err| {
            try std.testing.expectEqual(error.OutOfMemory, err);
            try std.testing.expect(gc.entries.items.len <= 2);
            continue;
        }

        // Triggers eviction of 'A' and slot recycling into free_slots.
        const r3 = gc.getOrRasterize(font, .{ .codepoint = 'C', .px_size_quarter_pt = 64 });
        if (r3) |_| {
            try std.testing.expectEqual(@as(usize, 2), gc.count());
            try std.testing.expect(gc.entries.items.len <= 2);
            break;
        } else |err| {
            try std.testing.expectEqual(error.OutOfMemory, err);
            try std.testing.expect(gc.entries.items.len <= 2);
        }
    }
    try std.testing.expect(fail_index < 64);
}
