//! A small font made of simple shapes, for the tests of packages that draw text.

const std = @import("std");

pub const Options = struct {
    long_loca: bool = false,
    include_format12: bool = true,
    include_kern: bool = true,
    composite_cycle: bool = false,
    family: []const u8 = "Shapes",
    weight: u16 = 400,
    italic: bool = false,
    /// "AB" is one glyph, the triangle.
    ligature: bool = false,
    /// E, H, L and Z look like A. Hinting takes the height of capitals from
    /// them. Needs format 12.
    capitals: bool = false,
    /// The ellipsis looks like A too. Needs format 12.
    ellipsis: bool = false,
    /// Kerning in a GPOS table, which replaces the kern table: "AC" stands 200 closer.
    pair_table: bool = false,
    instructions: ?Instructions = null,
    /// How high the font says that a lower case `x` is.
    x_height: ?i16 = null,
    /// What A looks like instead of a box. O looks the same, and hinting takes
    /// the usual thickness of strokes from it. Needs format 12.
    outline: ?[]const Point = null,
};

pub const Point = struct { x: i16, y: i16, on: bool = true };

/// Programs that fit the glyphs to the pixels.
pub const Instructions = struct {
    font: []const u8 = &.{},
    control_values: []const u8 = &.{},
    values: []const i16 = &.{},
    /// Those of the box and, as a part of it, of C.
    box: []const u8 = &.{},
    /// A size at which the font itself says how wide each of its glyphs is.
    widths: ?struct { size: u8, width: u8 } = null,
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

fn writeWords(list: *std.ArrayList(u8), allocator: std.mem.Allocator, words: []const u16) !void {
    for (words) |w| try writeU16(list, allocator, w);
}

/// The start of a GSUB or GPOS table with one feature for Latin; the subtable
/// of its only lookup follows.
fn writeLayout(list: *std.ArrayList(u8), allocator: std.mem.Allocator, feature: *const [4]u8, kind: u16) !void {
    try writeWords(list, allocator, &.{ 1, 0, 10, 30, 44, 1 });
    try list.appendSlice(allocator, "latn");
    try writeWords(list, allocator, &.{ 8, 4, 0, 0, 0xFFFF, 1, 0, 1 });
    try list.appendSlice(allocator, feature);
    try writeWords(list, allocator, &.{ 8, 0, 1, 0, 1, 4, kind, 0, 1, 8 });
}

/// Encodes a simple glyph with a single contour using 16-bit deltas.
fn encodeSimpleGlyph(
    allocator: std.mem.Allocator,
    pts: []const Point,
    code: []const u8,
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
    try writeU16(&g, allocator, @intCast(code.len));
    try g.appendSlice(allocator, code);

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

/// Builds a small TrueType font with 1000 units per em and 5 glyphs:
///   0: .notdef (empty)
///   1: 'A' (0x41) - simple square contour (100..600, 0..700)
///   2: 'B' (0x42) - quadratic Bezier arch contour (true curves)
///   3: 'C' (0x43) - composite glyph referencing 'A', translated (+50, +100) and scaled 0.5x
///   4: U+1F600    - simple triangle contour (mapped only via cmap format 12)
pub fn build(allocator: std.mem.Allocator, opts: Options) ![]u8 {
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
    try writeU32(&maxp, allocator, if (opts.instructions != null) 0x00010000 else 0x00005000);
    try writeU16(&maxp, allocator, num_glyphs);
    // Two zones, 4 points outside a glyph, 4 stored numbers, 4 functions, 4 instructions, a stack of 16.
    if (opts.instructions != null) try writeWords(&maxp, allocator, &.{ 8, 1, 8, 1, 2, 4, 4, 4, 4, 16, 64, 1, 1 });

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
    const g1 = try encodeSimpleGlyph(allocator, opts.outline orelse &.{
        .{ .x = 100, .y = 0, .on = true },
        .{ .x = 100, .y = 700, .on = true },
        .{ .x = 600, .y = 700, .on = true },
        .{ .x = 600, .y = 0, .on = true },
    }, if (opts.instructions) |i| i.box else &.{});
    defer allocator.free(g1);

    // Curved contour with consecutive off-curve points to exercise midpoint synthesis.
    const g2 = try encodeSimpleGlyph(allocator, &.{
        .{ .x = 100, .y = 0, .on = true },
        .{ .x = 50, .y = 500, .on = false },
        .{ .x = 350, .y = 780, .on = false },
        .{ .x = 650, .y = 500, .on = false },
        .{ .x = 600, .y = 0, .on = true },
    }, &.{});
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
    }, &.{});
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
        const Group = struct { u32, u32, u32 };
        const capitals = [_]Group{ .{ 'A', 'C', 1 }, .{ 'E', 'E', 1 }, .{ 'H', 'H', 1 }, .{ 'L', 'L', 1 }, .{ 'Z', 'Z', 1 } };
        var all: [capitals.len + 3]Group = undefined;
        var groups: std.ArrayList(Group) = .initBuffer(&all);
        groups.appendSliceAssumeCapacity(if (opts.capitals) &capitals else capitals[0..1]);
        if (opts.outline != null) {
            groups.appendAssumeCapacity(.{ 'O', 'O', 1 });
            if (opts.capitals) std.mem.swap(Group, &groups.items[4], &groups.items[5]);
        }
        if (opts.ellipsis) groups.appendAssumeCapacity(.{ 0x2026, 0x2026, 1 });
        groups.appendAssumeCapacity(.{ 0x1F600, 0x1F600, 4 });
        try writeU32(&fmt12, allocator, @intCast(16 + groups.items.len * 12)); // length
        try writeU32(&fmt12, allocator, 0); // language
        try writeU32(&fmt12, allocator, @intCast(groups.items.len));
        for (groups.items) |g| inline for (g) |v| try writeU32(&fmt12, allocator, v);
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

    var os2: std.ArrayList(u8) = .empty;
    defer os2.deinit(allocator);
    try os2.appendNTimes(allocator, 0, 78);
    std.mem.writeInt(u16, os2.items[4..6], opts.weight, .big);
    std.mem.writeInt(u16, os2.items[62..64], if (opts.italic) 1 else 0, .big);

    var name: std.ArrayList(u8) = .empty;
    defer name.deinit(allocator);
    try writeWords(&name, allocator, &.{ 0, 1, 18, 3, 1, 0x409, 1, @intCast(opts.family.len * 2), 0 });
    for (opts.family) |c| try writeU16(&name, allocator, c);

    var gsub: std.ArrayList(u8) = .empty;
    defer gsub.deinit(allocator);
    try writeLayout(&gsub, allocator, "liga", 4);
    // A and B become the triangle.
    try writeWords(&gsub, allocator, &.{ 1, 18, 1, 8, 1, 4, 4, 2, 2, 1, 1, 1 });

    var gpos: std.ArrayList(u8) = .empty;
    defer gpos.deinit(allocator);
    try writeLayout(&gpos, allocator, "kern", 2);
    // A before C.
    try writeWords(&gpos, allocator, &.{ 1, 18, 4, 0, 1, 12, 1, 3, @bitCast(@as(i16, -200)), 1, 1, 1 });

    var cvt: std.ArrayList(u8) = .empty;
    defer cvt.deinit(allocator);
    var hdmx: std.ArrayList(u8) = .empty;
    defer hdmx.deinit(allocator);
    if (opts.instructions) |instructions| {
        for (instructions.values) |v| try writeI16(&cvt, allocator, v);
        if (instructions.widths) |w| {
            try writeWords(&hdmx, allocator, &.{ 0, 1, 0, num_glyphs + 3 });
            try hdmx.appendSlice(allocator, &.{ w.size, w.width });
            try hdmx.appendNTimes(allocator, w.width, num_glyphs + 1);
        }
    }

    if (opts.x_height) |height| {
        try os2.appendNTimes(allocator, 0, 88 - os2.items.len);
        std.mem.writeInt(u16, os2.items[0..2], 2, .big);
        std.mem.writeInt(i16, os2.items[86..88], height, .big);
    }

    const TableDef = struct { tag: [4]u8, bytes: []const u8 };
    var defs: std.ArrayList(TableDef) = .empty;
    defer defs.deinit(allocator);
    if (opts.pair_table) try defs.append(allocator, .{ .tag = "GPOS".*, .bytes = gpos.items });
    if (opts.ligature) try defs.append(allocator, .{ .tag = "GSUB".*, .bytes = gsub.items });
    try defs.append(allocator, .{ .tag = "OS/2".*, .bytes = os2.items });
    try defs.append(allocator, .{ .tag = "cmap".*, .bytes = cmap.items });
    if (opts.instructions) |i| {
        try defs.append(allocator, .{ .tag = "cvt ".*, .bytes = cvt.items });
        try defs.append(allocator, .{ .tag = "fpgm".*, .bytes = i.font });
    }
    try defs.append(allocator, .{ .tag = "glyf".*, .bytes = glyf.items });
    if (hdmx.items.len > 0) try defs.append(allocator, .{ .tag = "hdmx".*, .bytes = hdmx.items });
    try defs.append(allocator, .{ .tag = "head".*, .bytes = head.items });
    try defs.append(allocator, .{ .tag = "hhea".*, .bytes = hhea.items });
    try defs.append(allocator, .{ .tag = "hmtx".*, .bytes = hmtx.items });
    if (opts.include_kern) {
        try defs.append(allocator, .{ .tag = "kern".*, .bytes = kern.items });
    }
    try defs.append(allocator, .{ .tag = "loca".*, .bytes = loca.items });
    try defs.append(allocator, .{ .tag = "maxp".*, .bytes = maxp.items });
    try defs.append(allocator, .{ .tag = "name".*, .bytes = name.items });
    if (opts.instructions) |i| try defs.append(allocator, .{ .tag = "prep".*, .bytes = i.control_values });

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
