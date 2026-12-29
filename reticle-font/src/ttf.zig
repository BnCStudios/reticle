const std = @import("std");

pub const max_font_bytes: usize = 32 * 1024 * 1024;
pub const max_tables: u16 = 64;
pub const max_members: u32 = 64;
pub const max_glyphs: u32 = 65535;
pub const max_contours: usize = 512;
pub const max_points: usize = 4096;
pub const max_composite_depth: usize = 8;
pub const max_composite_components: usize = 64;
pub const max_cmap_segments: usize = 4096;
pub const max_cmap12_groups: usize = 16384;
pub const max_kern_subtables: usize = 32;
pub const max_kern_pairs: usize = 16384;

pub const Error = error{
    FontTooLarge,
    Truncated,
    InvalidMagic,
    TooManyTables,
    InvalidTableBounds,
    MissingRequiredTable,
    InvalidHead,
    InvalidMaxp,
    InvalidHhea,
    InvalidHmtx,
    InvalidCmap,
    InvalidLoca,
    InvalidGlyphId,
    InvalidGlyph,
    TooManyContours,
    TooManyPoints,
    CompositeDepthExceeded,
    TooManyComponents,
    UnsupportedComposite,
    OutOfMemory,
};

pub const Tag = [4]u8;

pub const TableRecord = struct {
    tag: Tag,
    checksum: u32,
    offset: u32,
    length: u32,
};

pub const Head = struct {
    units_per_em: u16,
    x_min: i16,
    y_min: i16,
    x_max: i16,
    y_max: i16,
    index_to_loc_format: i16,
};

pub const Hhea = struct {
    ascent: i16,
    descent: i16,
    line_gap: i16,
    advance_width_max: u16,
    num_h_metrics: u16,
};

pub const HMetric = struct {
    advance_width: u16,
    left_side_bearing: i16,
};

pub const LineMetrics = struct {
    ascent: i32,
    descent: i32,
    line_gap: i32,
};

pub const Point = struct {
    x: f32,
    y: f32,
    on_curve: bool,
};

pub const Outline = struct {
    points: []Point = &.{},
    contour_ends: []u16 = &.{},
    x_min: f32 = 0,
    y_min: f32 = 0,
    x_max: f32 = 0,
    y_max: f32 = 0,

    pub fn deinit(self: *Outline, allocator: std.mem.Allocator) void {
        if (self.points.len > 0) allocator.free(self.points);
        if (self.contour_ends.len > 0) allocator.free(self.contour_ends);
        self.* = .{};
    }

    pub fn isEmpty(self: Outline) bool {
        return self.points.len == 0 or self.contour_ends.len == 0;
    }
};

const CmapFormat = enum {
    format4,
    format12,
};

const CmapSelection = struct {
    format: CmapFormat,
    slice: []const u8,
};

pub const Transform2D = struct {
    a: f32 = 1.0,
    b: f32 = 0.0,
    c: f32 = 0.0,
    d: f32 = 1.0,
    dx: f32 = 0.0,
    dy: f32 = 0.0,

    fn apply(self: Transform2D, x: f32, y: f32) struct { x: f32, y: f32 } {
        return .{
            .x = self.a * x + self.c * y + self.dx,
            .y = self.b * x + self.d * y + self.dy,
        };
    }

    fn compose(parent: Transform2D, child: Transform2D) Transform2D {
        const t = parent.apply(child.dx, child.dy);
        return .{
            .a = parent.a * child.a + parent.c * child.b,
            .b = parent.b * child.a + parent.d * child.b,
            .c = parent.a * child.c + parent.c * child.d,
            .d = parent.b * child.c + parent.d * child.d,
            .dx = t.x,
            .dy = t.y,
        };
    }
};

pub const Font = struct {
    data: []const u8,
    head: Head,
    num_glyphs: u16,
    hhea: Hhea,
    hmtx: []const u8,
    cmap: CmapSelection,
    loca: []const u8,
    glyf: []const u8,
    kern: ?[]const u8,
    num_tables: u16,
    /// Where this font's table directory starts in a collection.
    directory: usize,

    pub fn parse(data: []const u8) Error!Font {
        return parseMember(data, 0);
    }

    /// Font `index` of a collection; a plain font file has only index 0.
    pub fn parseMember(data: []const u8, index: u32) Error!Font {
        if (data.len > max_font_bytes) return error.FontTooLarge;
        if (data.len < 12) return error.Truncated;

        const directory = try memberOffset(data, index);
        const sfnt_version = try readU32(data, directory);
        if (sfnt_version != 0x00010000 and sfnt_version != 0x74727565) {
            return error.InvalidMagic;
        }

        const num_tables = try readU16(data, directory + 4);
        if (num_tables == 0 or num_tables > max_tables) return error.TooManyTables;

        const dir_end = std.math.add(usize, directory + 12, @as(usize, num_tables) * 16) catch return error.InvalidTableBounds;
        if (dir_end > data.len) return error.Truncated;

        var head_slice: ?[]const u8 = null;
        var maxp_slice: ?[]const u8 = null;
        var hhea_slice: ?[]const u8 = null;
        var hmtx_slice: ?[]const u8 = null;
        var cmap_slice: ?[]const u8 = null;
        var loca_slice: ?[]const u8 = null;
        var glyf_slice: ?[]const u8 = null;
        var kern_slice: ?[]const u8 = null;

        var i: u16 = 0;
        while (i < num_tables) : (i += 1) {
            const base: usize = directory + 12 + @as(usize, i) * 16;
            const tag: Tag = data[base..][0..4].*;
            const offset = try readU32(data, base + 8);
            const length = try readU32(data, base + 12);
            const table = try sliceAt(data, offset, length);

            if (std.mem.eql(u8, &tag, "head")) {
                head_slice = table;
            } else if (std.mem.eql(u8, &tag, "maxp")) {
                maxp_slice = table;
            } else if (std.mem.eql(u8, &tag, "hhea")) {
                hhea_slice = table;
            } else if (std.mem.eql(u8, &tag, "hmtx")) {
                hmtx_slice = table;
            } else if (std.mem.eql(u8, &tag, "cmap")) {
                cmap_slice = table;
            } else if (std.mem.eql(u8, &tag, "loca")) {
                loca_slice = table;
            } else if (std.mem.eql(u8, &tag, "glyf")) {
                glyf_slice = table;
            } else if (std.mem.eql(u8, &tag, "kern")) {
                kern_slice = table;
            }
        }

        const head_data = head_slice orelse return error.MissingRequiredTable;
        const maxp_data = maxp_slice orelse return error.MissingRequiredTable;
        const hhea_data = hhea_slice orelse return error.MissingRequiredTable;
        const hmtx_data = hmtx_slice orelse return error.MissingRequiredTable;
        const cmap_data = cmap_slice orelse return error.MissingRequiredTable;
        const loca_data = loca_slice orelse return error.MissingRequiredTable;
        const glyf_data = glyf_slice orelse return error.MissingRequiredTable;

        const head = try parseHead(head_data);
        const num_glyphs = try parseMaxp(maxp_data);
        const hhea = try parseHhea(hhea_data, num_glyphs);
        try validateHmtx(hmtx_data, num_glyphs, hhea.num_h_metrics);
        const cmap = try selectCmapSubtable(cmap_data);
        try validateLoca(loca_data, glyf_data.len, num_glyphs, head.index_to_loc_format);

        return .{
            .data = data,
            .head = head,
            .num_glyphs = num_glyphs,
            .hhea = hhea,
            .hmtx = hmtx_data,
            .cmap = cmap,
            .loca = loca_data,
            .glyf = glyf_data,
            .kern = kern_slice,
            .num_tables = num_tables,
            .directory = directory,
        };
    }

    pub fn lookupTable(self: Font, tag: Tag) ?[]const u8 {
        var i: u16 = 0;
        while (i < self.num_tables) : (i += 1) {
            const base: usize = self.directory + 12 + @as(usize, i) * 16;
            const t: Tag = self.data[base..][0..4].*;
            if (std.mem.eql(u8, &t, &tag)) {
                const offset = readU32(self.data, base + 8) catch return null;
                const length = readU32(self.data, base + 12) catch return null;
                return sliceAt(self.data, offset, length) catch null;
            }
        }
        return null;
    }

    pub fn glyphIndex(self: Font, codepoint: u21) u16 {
        return switch (self.cmap.format) {
            .format4 => lookupCmapFormat4(self.cmap.slice, codepoint, self.num_glyphs),
            .format12 => lookupCmapFormat12(self.cmap.slice, codepoint, self.num_glyphs),
        };
    }

    pub fn horizontalMetrics(self: Font, glyph_id: u16) Error!HMetric {
        if (glyph_id >= self.num_glyphs) return error.InvalidGlyphId;
        const nhm = self.hhea.num_h_metrics;
        if (glyph_id < nhm) {
            const off = @as(usize, glyph_id) * 4;
            return .{
                .advance_width = try readU16(self.hmtx, off),
                .left_side_bearing = try readI16(self.hmtx, off + 2),
            };
        }
        const last_adv = try readU16(self.hmtx, (@as(usize, nhm) - 1) * 4);
        const lsb_off = @as(usize, nhm) * 4 + (@as(usize, glyph_id) - @as(usize, nhm)) * 2;
        return .{
            .advance_width = last_adv,
            .left_side_bearing = try readI16(self.hmtx, lsb_off),
        };
    }

    /// Font units; the descent is positive.
    pub fn lineMetrics(self: Font) LineMetrics {
        const h = self.hhea;
        if (self.lookupTable("OS/2".*)) |os2| if (os2.len >= 78) {
            const use_typographic = (readU16(os2, 62) catch 0) & 0x80 != 0;
            if (use_typographic or (h.ascent == 0 and h.descent == 0)) return .{
                .ascent = readI16(os2, 68) catch 0,
                .descent = -@as(i32, readI16(os2, 70) catch 0),
                .line_gap = readI16(os2, 72) catch 0,
            };
        };
        return .{ .ascent = h.ascent, .descent = -@as(i32, h.descent), .line_gap = h.line_gap };
    }

    pub fn kerning(self: Font, left_glyph: u16, right_glyph: u16) i16 {
        const kern_data = self.kern orelse return 0;
        if (kern_data.len < 4) return 0;
        const version = readU16(kern_data, 0) catch return 0;
        if (version != 0) return 0;
        const n_tables = readU16(kern_data, 2) catch return 0;
        const limit: usize = @min(@as(usize, n_tables), max_kern_subtables);

        var total: i32 = 0;
        var pos: usize = 4;
        var t: usize = 0;
        while (t < limit) : (t += 1) {
            if (pos + 6 > kern_data.len) break;
            const length = readU16(kern_data, pos + 2) catch break;
            const coverage = readU16(kern_data, pos + 4) catch break;
            if (length < 6) break;
            const end = std.math.add(usize, pos, length) catch break;
            if (end > kern_data.len) break;

            const sub_format = coverage >> 8;
            const horizontal = (coverage & 0x0001) != 0;
            const minimum = (coverage & 0x0002) != 0;
            const cross_stream = (coverage & 0x0004) != 0;
            const override = (coverage & 0x0008) != 0;

            if (sub_format == 0 and horizontal and !minimum and !cross_stream) {
                const sub = kern_data[pos + 6 .. end];
                const val = lookupKernFormat0(sub, left_glyph, right_glyph);
                if (val != 0) {
                    if (override) {
                        total = val;
                    } else {
                        total += val;
                    }
                }
            }
            pos = end;
        }
        return std.math.cast(i16, std.math.clamp(total, std.math.minInt(i16), std.math.maxInt(i16))) orelse 0;
    }

    /// How high a lower case `x` is, in units of the font. Null when nothing says it.
    pub fn xHeight(self: Font) ?i32 {
        if (self.lookupTable("OS/2".*)) |os2| if (os2.len >= 88 and (readU16(os2, 0) catch 0) >= 2) {
            const known = readI16(os2, 86) catch 0;
            if (known > 0) return known;
        };
        const glyph = self.glyphIndex('x');
        if (glyph == 0) return null;
        const outline = self.glyphRange(glyph) catch return null;
        const top = readI16(outline, 8) catch return null;
        return if (top > 0) top else null;
    }

    pub fn glyphRange(self: Font, glyph_id: u16) Error![]const u8 {
        if (glyph_id >= self.num_glyphs) return error.InvalidGlyphId;
        const idx: usize = glyph_id;
        const start: usize = if (self.head.index_to_loc_format == 0)
            @as(usize, try readU16(self.loca, idx * 2)) * 2
        else
            try readU32(self.loca, idx * 4);
        const end: usize = if (self.head.index_to_loc_format == 0)
            @as(usize, try readU16(self.loca, (idx + 1) * 2)) * 2
        else
            try readU32(self.loca, (idx + 1) * 4);
        if (start > end or end > self.glyf.len) return error.InvalidLoca;
        return self.glyf[start..end];
    }

    pub fn decodeGlyph(self: Font, allocator: std.mem.Allocator, glyph_id: u16) Error!Outline {
        var points: std.ArrayList(Point) = .empty;
        errdefer points.deinit(allocator);
        var contour_ends: std.ArrayList(u16) = .empty;
        errdefer contour_ends.deinit(allocator);
        var component_count: usize = 0;

        try self.decodeGlyphRecursive(
            allocator,
            glyph_id,
            .{},
            0,
            &component_count,
            &points,
            &contour_ends,
        );

        if (points.items.len == 0 or contour_ends.items.len == 0) {
            points.deinit(allocator);
            contour_ends.deinit(allocator);
            return .{};
        }

        var x_min = points.items[0].x;
        var y_min = points.items[0].y;
        var x_max = points.items[0].x;
        var y_max = points.items[0].y;
        for (points.items[1..]) |pt| {
            if (pt.x < x_min) x_min = pt.x;
            if (pt.y < y_min) y_min = pt.y;
            if (pt.x > x_max) x_max = pt.x;
            if (pt.y > y_max) y_max = pt.y;
        }

        const owned_points = try points.toOwnedSlice(allocator);
        errdefer allocator.free(owned_points);
        const owned_ends = try contour_ends.toOwnedSlice(allocator);

        return .{
            .points = owned_points,
            .contour_ends = owned_ends,
            .x_min = x_min,
            .y_min = y_min,
            .x_max = x_max,
            .y_max = y_max,
        };
    }

    fn decodeGlyphRecursive(
        self: Font,
        allocator: std.mem.Allocator,
        glyph_id: u16,
        transform: Transform2D,
        depth: usize,
        component_count: *usize,
        points: *std.ArrayList(Point),
        contour_ends: *std.ArrayList(u16),
    ) Error!void {
        if (depth > max_composite_depth) return error.CompositeDepthExceeded;
        const g = try self.glyphRange(glyph_id);
        if (g.len == 0) return;
        if (g.len < 10) return error.InvalidGlyph;

        const number_of_contours = try readI16(g, 0);
        if (number_of_contours == 0) return;
        if (number_of_contours > 0) {
            try decodeSimpleGlyph(
                allocator,
                g,
                @intCast(number_of_contours),
                transform,
                points,
                contour_ends,
            );
        } else {
            if (depth == max_composite_depth) return error.CompositeDepthExceeded;
            try self.decodeCompositeGlyph(
                allocator,
                g,
                transform,
                depth,
                component_count,
                points,
                contour_ends,
            );
        }
    }

    fn decodeCompositeGlyph(
        self: Font,
        allocator: std.mem.Allocator,
        g: []const u8,
        parent_transform: Transform2D,
        depth: usize,
        component_count: *usize,
        points: *std.ArrayList(Point),
        contour_ends: *std.ArrayList(u16),
    ) Error!void {
        const arg_1_and_2_are_words: u16 = 0x0001;
        const args_are_xy_values: u16 = 0x0002;
        const more_components: u16 = 0x0020;
        const we_have_a_scale: u16 = 0x0008;
        const we_have_an_x_and_y_scale: u16 = 0x0040;
        const we_have_a_two_by_two: u16 = 0x0080;

        var pos: usize = 10;
        while (true) {
            component_count.* += 1;
            if (component_count.* > max_composite_components) return error.TooManyComponents;

            const flags = try readU16(g, pos);
            const sub_glyph_id = try readU16(g, pos + 2);
            pos += 4;
            if (sub_glyph_id >= self.num_glyphs) return error.InvalidGlyphId;

            var local: Transform2D = .{};
            if ((flags & arg_1_and_2_are_words) != 0) {
                const a1 = try readI16(g, pos);
                const a2 = try readI16(g, pos + 2);
                pos += 4;
                if ((flags & args_are_xy_values) != 0) {
                    local.dx = @floatFromInt(a1);
                    local.dy = @floatFromInt(a2);
                } else {
                    return error.UnsupportedComposite;
                }
            } else {
                if (pos + 2 > g.len) return error.InvalidGlyph;
                const a1: i8 = @bitCast(g[pos]);
                const a2: i8 = @bitCast(g[pos + 1]);
                pos += 2;
                if ((flags & args_are_xy_values) != 0) {
                    local.dx = @floatFromInt(a1);
                    local.dy = @floatFromInt(a2);
                } else {
                    return error.UnsupportedComposite;
                }
            }

            if ((flags & we_have_a_scale) != 0) {
                const s = f2dot14(try readI16(g, pos));
                pos += 2;
                local.a = s;
                local.d = s;
            } else if ((flags & we_have_an_x_and_y_scale) != 0) {
                local.a = f2dot14(try readI16(g, pos));
                local.d = f2dot14(try readI16(g, pos + 2));
                pos += 4;
            } else if ((flags & we_have_a_two_by_two) != 0) {
                local.a = f2dot14(try readI16(g, pos));
                local.b = f2dot14(try readI16(g, pos + 2));
                local.c = f2dot14(try readI16(g, pos + 4));
                local.d = f2dot14(try readI16(g, pos + 6));
                pos += 8;
            }

            const combined = Transform2D.compose(parent_transform, local);
            try self.decodeGlyphRecursive(
                allocator,
                sub_glyph_id,
                combined,
                depth + 1,
                component_count,
                points,
                contour_ends,
            );

            if ((flags & more_components) == 0) break;
        }
    }
};

pub fn decodeSimpleGlyph(
    allocator: std.mem.Allocator,
    g: []const u8,
    contour_count: usize,
    transform: Transform2D,
    points: *std.ArrayList(Point),
    contour_ends: *std.ArrayList(u16),
) Error!void {
    if (contour_count > max_contours) return error.TooManyContours;
    if (contour_ends.items.len + contour_count > max_contours) return error.TooManyContours;

    const end_pts_off: usize = 10;
    const end_pts_bytes = contour_count * 2;
    const inst_len_off = end_pts_off + end_pts_bytes;
    if (inst_len_off + 2 > g.len) return error.InvalidGlyph;

    var prev_end: i32 = -1;
    var last_end: u16 = 0;
    for (0..contour_count) |c| {
        const end_pt = try readU16(g, end_pts_off + c * 2);
        if (@as(i32, end_pt) <= prev_end) return error.InvalidGlyph;
        prev_end = end_pt;
        last_end = end_pt;
    }

    const point_count: usize = @as(usize, last_end) + 1;
    if (point_count > max_points) return error.TooManyPoints;
    if (points.items.len + point_count > max_points) return error.TooManyPoints;

    const instruction_len = try readU16(g, inst_len_off);
    var pos = std.math.add(usize, inst_len_off + 2, instruction_len) catch return error.InvalidGlyph;
    if (pos > g.len) return error.InvalidGlyph;

    const flags = try allocator.alloc(u8, point_count);
    defer allocator.free(flags);

    var fi: usize = 0;
    while (fi < point_count) {
        if (pos >= g.len) return error.InvalidGlyph;
        const flag = g[pos];
        pos += 1;
        flags[fi] = flag;
        fi += 1;
        if ((flag & 0x08) != 0) {
            if (pos >= g.len) return error.InvalidGlyph;
            const repeat: usize = g[pos];
            pos += 1;
            if (fi + repeat > point_count) return error.InvalidGlyph;
            for (0..repeat) |_| {
                flags[fi] = flag;
                fi += 1;
            }
        }
    }

    const xs = try allocator.alloc(i32, point_count);
    defer allocator.free(xs);
    var cur_x: i32 = 0;
    for (0..point_count) |i| {
        const flag = flags[i];
        const short_vec = (flag & 0x02) != 0;
        const same_or_pos = (flag & 0x10) != 0;
        if (short_vec) {
            if (pos >= g.len) return error.InvalidGlyph;
            const d: i32 = g[pos];
            pos += 1;
            cur_x += if (same_or_pos) d else -d;
        } else if (!same_or_pos) {
            const d: i32 = try readI16(g, pos);
            pos += 2;
            cur_x += d;
        }
        xs[i] = cur_x;
    }

    const base_point_index: usize = points.items.len;
    var cur_y: i32 = 0;
    for (0..point_count) |i| {
        const flag = flags[i];
        const short_vec = (flag & 0x04) != 0;
        const same_or_pos = (flag & 0x20) != 0;
        if (short_vec) {
            if (pos >= g.len) return error.InvalidGlyph;
            const d: i32 = g[pos];
            pos += 1;
            cur_y += if (same_or_pos) d else -d;
        } else if (!same_or_pos) {
            const d: i32 = try readI16(g, pos);
            pos += 2;
            cur_y += d;
        }
        const pt = transform.apply(@floatFromInt(xs[i]), @floatFromInt(cur_y));
        try points.append(allocator, .{
            .x = pt.x,
            .y = pt.y,
            .on_curve = (flag & 0x01) != 0,
        });
    }

    for (0..contour_count) |c| {
        const local_end = try readU16(g, end_pts_off + c * 2);
        const abs_end = base_point_index + @as(usize, local_end);
        if (abs_end > std.math.maxInt(u16)) return error.TooManyPoints;
        try contour_ends.append(allocator, @intCast(abs_end));
    }
}

fn parseHead(head: []const u8) Error!Head {
    if (head.len < 54) return error.InvalidHead;
    const major = try readU16(head, 0);
    const minor = try readU16(head, 2);
    if (major != 1 or minor != 0) return error.InvalidHead;
    const magic = try readU32(head, 12);
    if (magic != 0x5F0F3CF5) return error.InvalidHead;
    const units_per_em = try readU16(head, 18);
    if (units_per_em < 16 or units_per_em > 16384) return error.InvalidHead;
    const x_min = try readI16(head, 36);
    const y_min = try readI16(head, 38);
    const x_max = try readI16(head, 40);
    const y_max = try readI16(head, 42);
    const index_to_loc_format = try readI16(head, 50);
    if (index_to_loc_format != 0 and index_to_loc_format != 1) return error.InvalidHead;
    return .{
        .units_per_em = units_per_em,
        .x_min = x_min,
        .y_min = y_min,
        .x_max = x_max,
        .y_max = y_max,
        .index_to_loc_format = index_to_loc_format,
    };
}

fn parseMaxp(maxp: []const u8) Error!u16 {
    if (maxp.len < 6) return error.InvalidMaxp;
    const num_glyphs = try readU16(maxp, 4);
    if (num_glyphs == 0 or num_glyphs > max_glyphs) return error.InvalidMaxp;
    return num_glyphs;
}

fn parseHhea(hhea: []const u8, num_glyphs: u16) Error!Hhea {
    if (hhea.len < 36) return error.InvalidHhea;
    const ascent = try readI16(hhea, 4);
    const descent = try readI16(hhea, 6);
    const line_gap = try readI16(hhea, 8);
    const advance_width_max = try readU16(hhea, 10);
    const num_h_metrics = try readU16(hhea, 34);
    if (num_h_metrics == 0 or num_h_metrics > num_glyphs) return error.InvalidHhea;
    return .{
        .ascent = ascent,
        .descent = descent,
        .line_gap = line_gap,
        .advance_width_max = advance_width_max,
        .num_h_metrics = num_h_metrics,
    };
}

fn validateHmtx(hmtx: []const u8, num_glyphs: u16, num_h_metrics: u16) Error!void {
    const required = @as(usize, num_h_metrics) * 4 + (@as(usize, num_glyphs) - @as(usize, num_h_metrics)) * 2;
    if (hmtx.len < required) return error.InvalidHmtx;
}

fn validateLoca(loca: []const u8, glyf_len: usize, num_glyphs: u16, format: i16) Error!void {
    const entries: usize = @as(usize, num_glyphs) + 1;
    const stride: usize = if (format == 0) 2 else 4;
    const required = std.math.mul(usize, entries, stride) catch return error.InvalidLoca;
    if (loca.len < required) return error.InvalidLoca;

    var prev: usize = 0;
    for (0..entries) |i| {
        const off: usize = if (format == 0)
            @as(usize, try readU16(loca, i * 2)) * 2
        else
            try readU32(loca, i * 4);
        if (off < prev or off > glyf_len) return error.InvalidLoca;
        prev = off;
    }
}

fn selectCmapSubtable(cmap: []const u8) Error!CmapSelection {
    if (cmap.len < 4) return error.InvalidCmap;
    const num_tables = try readU16(cmap, 2);
    const records_end = std.math.add(usize, 4, @as(usize, num_tables) * 8) catch return error.InvalidCmap;
    if (records_end > cmap.len) return error.InvalidCmap;

    var best_score: u8 = 0;
    var best: ?CmapSelection = null;

    var i: usize = 0;
    while (i < num_tables) : (i += 1) {
        const base = 4 + i * 8;
        const platform = try readU16(cmap, base);
        const encoding = try readU16(cmap, base + 2);
        const offset = try readU32(cmap, base + 4);
        if (offset >= cmap.len) continue;
        const sub = cmap[offset..];
        if (sub.len < 2) continue;
        const fmt = readU16(sub, 0) catch continue;

        var score: u8 = 0;
        var sel_fmt: ?CmapFormat = null;
        if (fmt == 12) {
            if (sub.len < 16) continue;
            const len = readU32(sub, 4) catch continue;
            const sub_slice = sliceAt(cmap, offset, len) catch continue;
            const n_groups = readU32(sub_slice, 12) catch continue;
            if (n_groups > max_cmap12_groups) continue;
            if (16 + @as(usize, n_groups) * 12 > sub_slice.len) continue;
            if ((platform == 3 and encoding == 10) or platform == 0) {
                score = 4;
                sel_fmt = .format12;
            }
        } else if (fmt == 4) {
            if (sub.len < 14) continue;
            const len = readU16(sub, 2) catch continue;
            const sub_slice = sliceAt(cmap, offset, len) catch continue;
            const seg_count_x2 = readU16(sub_slice, 6) catch continue;
            if (seg_count_x2 == 0 or (seg_count_x2 & 1) != 0) continue;
            const seg_count: usize = seg_count_x2 / 2;
            if (seg_count > max_cmap_segments) continue;
            const min_len = 16 + seg_count * 8;
            if (sub_slice.len < min_len) continue;
            if (platform == 3 and encoding == 1) {
                score = 3;
                sel_fmt = .format4;
            } else if (platform == 0) {
                score = 2;
                sel_fmt = .format4;
            }
        }

        if (sel_fmt) |sf| {
            if (score > best_score) {
                const sub_len: usize = if (sf == .format12)
                    try readU32(sub, 4)
                else
                    try readU16(sub, 2);
                best_score = score;
                best = .{
                    .format = sf,
                    .slice = cmap[offset .. offset + sub_len],
                };
            }
        }
    }

    return best orelse error.InvalidCmap;
}

fn lookupCmapFormat4(sub: []const u8, codepoint: u21, num_glyphs: u16) u16 {
    if (codepoint > 0xFFFF) return 0;
    const cp: u16 = @intCast(codepoint);
    const seg_count_x2 = readU16(sub, 6) catch return 0;
    const seg_count: usize = seg_count_x2 / 2;
    const end_code_off: usize = 14;
    const start_code_off: usize = end_code_off + seg_count * 2 + 2;
    const id_delta_off: usize = start_code_off + seg_count * 2;
    const id_range_off: usize = id_delta_off + seg_count * 2;

    var lo: usize = 0;
    var hi: usize = seg_count;
    while (lo < hi) {
        const mid = lo + (hi - lo) / 2;
        const end_code = readU16(sub, end_code_off + mid * 2) catch return 0;
        if (cp > end_code) {
            lo = mid + 1;
        } else {
            hi = mid;
        }
    }
    if (lo >= seg_count) return 0;

    const start_code = readU16(sub, start_code_off + lo * 2) catch return 0;
    if (cp < start_code) return 0;

    const id_delta = readI16(sub, id_delta_off + lo * 2) catch return 0;
    const range_offset_pos = id_range_off + lo * 2;
    const range_offset = readU16(sub, range_offset_pos) catch return 0;

    if (range_offset == 0) {
        const gid: u16 = @bitCast(@as(i16, @bitCast(cp)) +% id_delta);
        return if (gid < num_glyphs) gid else 0;
    }

    const glyph_pos = range_offset_pos + @as(usize, range_offset) + @as(usize, cp - start_code) * 2;
    const raw_gid = readU16(sub, glyph_pos) catch return 0;
    if (raw_gid == 0) return 0;
    const gid: u16 = @bitCast(@as(i16, @bitCast(raw_gid)) +% id_delta);
    return if (gid < num_glyphs) gid else 0;
}

fn lookupCmapFormat12(sub: []const u8, codepoint: u21, num_glyphs: u16) u16 {
    const cp: u32 = codepoint;
    const n_groups = readU32(sub, 12) catch return 0;
    var lo: usize = 0;
    var hi: usize = n_groups;
    while (lo < hi) {
        const mid = lo + (hi - lo) / 2;
        const g_off = 16 + mid * 12;
        const end_cp = readU32(sub, g_off + 4) catch return 0;
        if (cp > end_cp) {
            lo = mid + 1;
        } else {
            hi = mid;
        }
    }
    if (lo >= n_groups) return 0;
    const g_off = 16 + lo * 12;
    const start_cp = readU32(sub, g_off) catch return 0;
    if (cp < start_cp) return 0;
    const start_gid = readU32(sub, g_off + 8) catch return 0;
    const gid_u32 = std.math.add(u32, start_gid, cp - start_cp) catch return 0;
    if (gid_u32 >= num_glyphs) return 0;
    return @intCast(gid_u32);
}

fn lookupKernFormat0(sub: []const u8, left_glyph: u16, right_glyph: u16) i16 {
    if (sub.len < 8) return 0;
    const n_pairs = readU16(sub, 0) catch return 0;
    if (n_pairs > max_kern_pairs) return 0;
    const pairs_bytes = @as(usize, n_pairs) * 6;
    if (8 + pairs_bytes > sub.len) return 0;

    const target: u32 = (@as(u32, left_glyph) << 16) | @as(u32, right_glyph);
    var lo: usize = 0;
    var hi: usize = n_pairs;
    while (lo < hi) {
        const mid = lo + (hi - lo) / 2;
        const off = 8 + mid * 6;
        const key = readU32(sub, off) catch return 0;
        if (target > key) {
            lo = mid + 1;
        } else if (target < key) {
            hi = mid;
        } else {
            return readI16(sub, off + 4) catch 0;
        }
    }
    return 0;
}

/// How many fonts the file holds.
pub fn memberCount(data: []const u8) u32 {
    if (data.len < 12 or !std.mem.eql(u8, data[0..4], "ttcf")) return 1;
    return @min(readU32(data, 8) catch 0, max_members);
}

fn memberOffset(data: []const u8, index: u32) Error!usize {
    if (index >= memberCount(data)) return error.InvalidMagic;
    if (!std.mem.eql(u8, data[0..4], "ttcf")) return 0;
    const offset = try readU32(data, 12 + @as(usize, index) * 4);
    if (offset > data.len) return error.InvalidTableBounds;
    return offset;
}

fn f2dot14(raw: i16) f32 {
    return @as(f32, @floatFromInt(raw)) / 16384.0;
}

fn sliceAt(data: []const u8, offset: u32, length: u32) Error![]const u8 {
    const start: usize = offset;
    const len: usize = length;
    const end = std.math.add(usize, start, len) catch return error.InvalidTableBounds;
    if (end > data.len) return error.InvalidTableBounds;
    return data[start..end];
}

pub fn readU16(data: []const u8, offset: usize) Error!u16 {
    const end = std.math.add(usize, offset, 2) catch return error.Truncated;
    if (end > data.len) return error.Truncated;
    return std.mem.readInt(u16, data[offset..][0..2], .big);
}

pub fn readI16(data: []const u8, offset: usize) Error!i16 {
    return @bitCast(try readU16(data, offset));
}

pub fn readU32(data: []const u8, offset: usize) Error!u32 {
    const end = std.math.add(usize, offset, 4) catch return error.Truncated;
    if (end > data.len) return error.Truncated;
    return std.mem.readInt(u32, data[offset..][0..4], .big);
}
