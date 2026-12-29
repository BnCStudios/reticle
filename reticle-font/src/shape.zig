//! What a font says about glyphs next to each other: ligatures (GSUB) and
//! kerning (GPOS, or the older kern table).

const std = @import("std");
const ttf = @import("ttf.zig");

const readU16 = ttf.readU16;
const readI16 = ttf.readI16;
const readU32 = ttf.readU32;

const max_lookups = 8;
const max_subtables = 64;
pub const max_components = 8;

pub const Tables = struct {
    font: ttf.Font,
    /// The lookup tables of a feature, from their own start to the end of the font table.
    ligatures: [max_lookups][]const u8 = @splat(&.{}),
    kerning: [max_lookups][]const u8 = @splat(&.{}),
    has_kerning: bool = false,

    pub fn init(font: ttf.Font) Tables {
        var self: Tables = .{ .font = font };
        if (font.lookupTable("GSUB".*)) |t| _ = findLookups(t, "liga".*, &self.ligatures) catch false;
        if (font.lookupTable("GPOS".*)) |t| self.has_kerning = findLookups(t, "kern".*, &self.kerning) catch false;
        return self;
    }

    pub const Ligature = struct { glyph: u16, components: usize };

    /// The ligature that stands for the first few of `glyphs`.
    pub fn ligature(self: *const Tables, glyphs: []const u16) ?Ligature {
        if (glyphs.len < 2) return null;
        for (self.ligatures) |lookup| {
            if (lookup.len == 0) break;
            const found = findLigature(lookup, glyphs) catch null;
            if (found) |l| if (l.glyph < self.font.num_glyphs) return l;
        }
        return null;
    }

    pub fn startsLigature(self: *const Tables, glyph: u16) bool {
        for (self.ligatures) |lookup| {
            if (lookup.len == 0) break;
            if (eachSubtable(lookup, 4, 7, glyph, ligatureStart) catch null) |_| return true;
        }
        return false;
    }

    pub fn ligatureGlyphs(self: *const Tables) LigatureGlyphs {
        return .{ .lookups = &self.ligatures };
    }

    /// What to add to the advance of `left` before `right`, in font units.
    pub fn kern(self: *const Tables, left: u16, right: u16) i32 {
        if (!self.has_kerning) return self.font.kerning(left, right);
        var sum: i32 = 0;
        for (self.kerning) |lookup| {
            if (lookup.len == 0) break;
            sum += findPair(lookup, left, right) catch 0;
        }
        return sum;
    }
};

/// Every glyph that stands for several letters.
pub const LigatureGlyphs = struct {
    lookups: []const []const u8,
    table: u16 = 0,
    set: u16 = 0,
    entry: u16 = 0,

    pub fn next(self: *LigatureGlyphs) ?u16 {
        while (self.lookups.len > 0 and self.lookups[0].len > 0) {
            const lookup = self.lookups[0];
            const tables = @min(readU16(lookup, 4) catch 0, max_subtables);
            while (self.table < tables) : (self.table += 1) {
                const sub = (ligatureTable(lookup, self.table) catch null) orelse continue;
                while (self.set < readU16(sub, 4) catch 0) : (self.set += 1) {
                    const set = subtable(sub, 6 + @as(usize, self.set) * 2) catch break;
                    const count = readU16(set, 0) catch 0;
                    while (self.entry < count) {
                        self.entry += 1;
                        const entry = subtable(set, @as(usize, self.entry) * 2) catch break;
                        return readU16(entry, 0) catch break;
                    }
                    self.entry = 0;
                }
                self.set = 0;
            }
            self.table = 0;
            self.lookups = self.lookups[1..];
        }
        return null;
    }

    fn ligatureTable(lookup: []const u8, index: usize) Error!?[]const u8 {
        const kind = try readU16(lookup, 0);
        const sub = try subtable(lookup, 6 + index * 2);
        if (kind == 4) return sub;
        if (kind != 7 or try readU16(sub, 2) != 4) return null;
        return try from(sub, try readU32(sub, 4));
    }
};

const Error = ttf.Error;

fn from(table: []const u8, offset: usize) Error![]const u8 {
    return if (offset > table.len) error.Truncated else table[offset..];
}

fn subtable(table: []const u8, at: usize) Error![]const u8 {
    return from(table, try readU16(table, at));
}

/// False when the font does not have the feature for Latin or by default.
fn findLookups(table: []const u8, feature: ttf.Tag, out: *[max_lookups][]const u8) Error!bool {
    const scripts = try subtable(table, 4);
    const features = try subtable(table, 6);
    const lookups = try subtable(table, 8);
    const script = blk: {
        var chosen: ?[]const u8 = null;
        for (0..try readU16(scripts, 0)) |i| {
            const record = 2 + i * 6;
            const tag = (try from(scripts, record))[0..@min(4, scripts.len - record)];
            const latin = std.mem.eql(u8, tag, "latn");
            if (latin or (std.mem.eql(u8, tag, "DFLT") and chosen == null)) chosen = try subtable(scripts, record + 4);
            if (latin) break;
        }
        break :blk chosen orelse return false;
    };
    const language_offset = try readU16(script, 0);
    if (language_offset == 0) return false;
    const language = try from(script, language_offset);
    const feature_count = try readU16(features, 0);
    const lookup_count = try readU16(lookups, 0);
    for (0..try readU16(language, 4)) |i| {
        const index = try readU16(language, 6 + i * 2);
        if (index >= feature_count) continue;
        const record = 2 + @as(usize, index) * 6;
        const tag = try from(features, record);
        if (tag.len < 4 or !std.mem.eql(u8, tag[0..4], &feature)) continue;
        const entry = try subtable(features, record + 4);
        var indices: [max_lookups]u16 = undefined;
        const count = @min(try readU16(entry, 2), max_lookups);
        for (indices[0..count], 0..) |*l, k| l.* = try readU16(entry, 4 + k * 2);
        std.mem.sort(u16, indices[0..count], {}, std.sort.asc(u16));
        for (indices[0..count], out[0..count]) |l, *lookup| {
            if (l >= lookup_count) return false;
            lookup.* = try subtable(lookups, 2 + @as(usize, l) * 2);
        }
        return count > 0;
    }
    return false;
}

/// Calls `visit` with each subtable of the wanted type until it finds something.
fn eachSubtable(lookup: []const u8, wanted: u16, extension: u16, glyphs: anytype, comptime visit: anytype) @typeInfo(@TypeOf(visit)).@"fn".return_type.? {
    const kind = try readU16(lookup, 0);
    if (kind != wanted and kind != extension) return null;
    for (0..@min(try readU16(lookup, 4), max_subtables)) |i| {
        var sub = try subtable(lookup, 6 + i * 2);
        if (kind == extension) {
            if (try readU16(sub, 2) != wanted) continue;
            sub = try from(sub, try readU32(sub, 4));
        }
        if (visit(sub, glyphs) catch null) |found| return found;
    }
    return null;
}

fn findLigature(lookup: []const u8, glyphs: []const u16) Error!?Tables.Ligature {
    return eachSubtable(lookup, 4, 7, glyphs, ligatureIn);
}

fn ligatureStart(sub: []const u8, glyph: u16) Error!?usize {
    return coverage(try subtable(sub, 2), glyph);
}

fn ligatureIn(sub: []const u8, glyphs: []const u16) Error!?Tables.Ligature {
    if (try readU16(sub, 0) != 1) return null;
    const index = try coverage(try subtable(sub, 2), glyphs[0]) orelse return null;
    if (index >= try readU16(sub, 4)) return null;
    const set = try subtable(sub, 6 + index * 2);
    next: for (0..try readU16(set, 0)) |i| {
        const entry = try subtable(set, 2 + i * 2);
        const components = try readU16(entry, 2);
        if (components < 2 or components > glyphs.len) continue;
        for (glyphs[1..components], 0..) |g, k| {
            if (try readU16(entry, 4 + k * 2) != g) continue :next;
        }
        return .{ .glyph = try readU16(entry, 0), .components = components };
    }
    return null;
}

fn findPair(lookup: []const u8, left: u16, right: u16) Error!i32 {
    return try eachSubtable(lookup, 2, 9, [2]u16{ left, right }, pairIn) orelse 0;
}

fn pairIn(sub: []const u8, pair: [2]u16) Error!?i32 {
    const format = try readU16(sub, 0);
    const index = try coverage(try subtable(sub, 2), pair[0]) orelse return null;
    const first_format = try readU16(sub, 4);
    const second_format = try readU16(sub, 6);
    const first_size = @as(usize, @popCount(first_format)) * 2;
    const second_size = @as(usize, @popCount(second_format)) * 2;
    // The advance follows the two placements, if they are there.
    const advance_at = @as(usize, @popCount(first_format & 3)) * 2;
    const has_advance = first_format & 4 != 0;
    if (format == 1) {
        if (index >= try readU16(sub, 8)) return null;
        const set = try subtable(sub, 10 + index * 2);
        const size = 2 + first_size + second_size;
        var lo: usize = 0;
        var hi: usize = try readU16(set, 0);
        while (lo < hi) {
            const mid = lo + (hi - lo) / 2;
            const at = 2 + mid * size;
            const glyph = try readU16(set, at);
            if (glyph == pair[1]) return if (has_advance) try readI16(set, at + 2 + advance_at) else 0;
            if (glyph < pair[1]) lo = mid + 1 else hi = mid;
        }
        return null;
    }
    if (format != 2) return null;
    const left = try class(try subtable(sub, 8), pair[0]);
    const right = try class(try subtable(sub, 10), pair[1]);
    const right_count = try readU16(sub, 14);
    if (left >= try readU16(sub, 12) or right >= right_count) return null;
    const at = 16 + (@as(usize, left) * right_count + right) * (first_size + second_size);
    return if (has_advance) try readI16(sub, at + advance_at) else 0;
}

/// Where a coverage table lists the glyph.
fn coverage(table: []const u8, glyph: u16) Error!?usize {
    const by_range = try readU16(table, 0) == 2;
    var lo: usize = 0;
    var hi: usize = try readU16(table, 2);
    while (lo < hi) {
        const mid = lo + (hi - lo) / 2;
        const at = 4 + mid * @as(usize, if (by_range) 6 else 2);
        const first = try readU16(table, at);
        const last = if (by_range) try readU16(table, at + 2) else first;
        if (glyph < first) {
            hi = mid;
        } else if (glyph > last) {
            lo = mid + 1;
        } else {
            return if (by_range) @as(usize, try readU16(table, at + 4)) + (glyph - first) else mid;
        }
    }
    return null;
}

fn class(table: []const u8, glyph: u16) Error!u16 {
    if (try readU16(table, 0) == 1) {
        const first = try readU16(table, 2);
        if (glyph < first or glyph - first >= try readU16(table, 4)) return 0;
        return readU16(table, 6 + @as(usize, glyph - first) * 2);
    }
    var lo: usize = 0;
    var hi: usize = try readU16(table, 2);
    while (lo < hi) {
        const mid = lo + (hi - lo) / 2;
        const at = 4 + mid * 6;
        if (glyph < try readU16(table, at)) {
            hi = mid;
        } else if (glyph > try readU16(table, at + 2)) {
            lo = mid + 1;
        } else {
            return readU16(table, at + 4);
        }
    }
    return 0;
}
