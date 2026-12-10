//! Bounded horizontal OpenType PairPos for a verified Latin mark-free glyph run.
//! Returns only value1 XAdvance adjustments; never performs substitution,
//! fallback, synthesis, positioning placements, or contextual shaping.
const std = @import("std");

pub const Error = error{ InvalidPairTable, UnsupportedPairTable, MissingPairTable };
const max_records: usize = 4096;
const max_lookups: usize = 64;

fn tail(b: []const u8, at: usize) Error![]const u8 {
    if (at > b.len) return error.InvalidPairTable;
    return b[at..];
}
fn u16At(b: []const u8, at: usize) Error!u16 {
    const s = try tail(b, at);
    if (s.len < 2) return error.InvalidPairTable;
    return std.mem.readInt(u16, s[0..2], .big);
}
fn u32At(b: []const u8, at: usize) Error!u32 {
    const s = try tail(b, at);
    if (s.len < 4) return error.InvalidPairTable;
    return std.mem.readInt(u32, s[0..4], .big);
}
fn off16(b: []const u8, at: usize) Error![]const u8 {
    const offset = try u16At(b, at);
    if (offset == 0) return error.InvalidPairTable;
    return tail(b, offset);
}
fn signed(b: []const u8, at: usize) Error!i16 {
    return @bitCast(try u16At(b, at));
}
fn count16(b: []const u8, at: usize, stride: usize, limit: usize) Error!usize {
    const n = try u16At(b, at);
    if (n > limit or (try tail(b, at + 2)).len < @as(usize, n) * stride)
        return error.InvalidPairTable;
    return n;
}
fn tagAt(b: []const u8, at: usize, tag: *const [4]u8) bool {
    return at <= b.len and b.len - at >= 4 and std.mem.eql(u8, b[at..][0..4], tag);
}

fn sfntTable(sfnt: []const u8, tag: *const [4]u8) Error![]const u8 {
    if (try u32At(sfnt, 0) != 0x00010000 and !tagAt(sfnt, 0, "OTTO"))
        return error.InvalidPairTable;
    const n = try u16At(sfnt, 4);
    if (n == 0 or n > 256 or sfnt.len < 12 + @as(usize, n) * 16) return error.InvalidPairTable;
    var found: ?[]const u8 = null;
    for (0..n) |i| {
        const at = 12 + i * 16;
        if (!tagAt(sfnt, at, tag)) continue;
        const start = try u32At(sfnt, at + 8);
        if (start < 12 + @as(usize, n) * 16 or found != null) return error.InvalidPairTable;
        const t = try tail(sfnt, start);
        const len = try u32At(sfnt, at + 12);
        if (len > t.len) return error.InvalidPairTable;
        found = t[0..len];
    }
    return found orelse error.MissingPairTable;
}

/// The subtype's required input coverages are enough to prove absence.
/// Never infer disjointness from backtrack/lookahead or from glyph names.
fn contextualInactive(lookup: []const u8, glyphs: []const u16) Error!void {
    if (glyphs.len == 0 or glyphs.len > 256 or try u16At(lookup, 2) != 0)
        return error.UnsupportedPairTable;
    for (0..try count16(lookup, 4, 2, 128)) |sub_ix| {
        const sub = try off16(lookup, 6 + sub_ix * 2);
        if (try u16At(sub, 0) != 3) return error.UnsupportedPairTable;
        const back = try count16(sub, 2, 2, 128);
        const input_at = 4 + back * 2;
        const input = try count16(sub, input_at, 2, 128);
        if (input == 0) return error.InvalidPairTable;
        const after_at = input_at + 2 + input * 2;
        const after = try count16(sub, after_at, 2, 128);
        _ = try count16(sub, after_at + 2 + after * 2, 4, 128);
        var absent = false;
        for (0..input) |i| {
            const covers = try off16(sub, input_at + 2 + i * 2);
            const disjoint = for (glyphs) |g| {
                if (try coverage(covers, g) != null) break false;
            } else true;
            absent = absent or disjoint;
        }
        if (!absent) return error.UnsupportedPairTable;
    }
}

pub const PairTable = struct {
    lookups: []const u8,
    selected: [max_lookups]u16 = undefined,
    len: usize = 0,

    pub fn fromSfnt(sfnt: []const u8) Error!PairTable {
        return parse(try sfntTable(sfnt, "GPOS"));
    }

    /// Only the default Latin language's horizontal kern feature.
    /// The caller must separately establish substitution/other feature scope.
    pub fn parse(gpos: []const u8) Error!PairTable {
        return parseBound(gpos, null, false, "latn");
    }

    pub fn fromSfntForRun(sfnt: []const u8, glyphs: []const u16) Error!PairTable {
        return parseBound(try sfntTable(sfnt, "GPOS"), glyphs, false, "latn");
    }

    /// Requires pinned stock-English glyphs proven GDEF unclassified or base.
    pub fn fromPinnedStockMarkFree(sfnt: []const u8, glyphs: []const u16) Error!PairTable {
        return parseBound(try sfntTable(sfnt, "GPOS"), glyphs, true, "latn");
    }

    pub fn fromDefaultScriptForRun(sfnt: []const u8, glyphs: []const u16) Error!PairTable {
        return parseBound(try sfntTable(sfnt, "GPOS"), glyphs, false, "DFLT");
    }

    fn parseBound(gpos: []const u8, run: ?[]const u16, mark_free_stock: bool, script: *const [4]u8) Error!PairTable {
        switch (try u32At(gpos, 0)) {
            0x00010000 => {},
            0x00010001 => if (try u32At(gpos, 10) != 0) return error.UnsupportedPairTable,
            else => return error.UnsupportedPairTable,
        }
        const scripts = try off16(gpos, 4);
        const features = try off16(gpos, 6);
        const lookups = try off16(gpos, 8);
        const ns = try count16(scripts, 0, 6, 128);
        const nf = try count16(features, 0, 6, 512);
        const nl = try count16(lookups, 0, 2, 512);
        const latin = for (0..ns) |i| {
            const p = 2 + i * 6;
            if (tagAt(scripts, p, script)) break try off16(scripts, p + 4);
        } else return error.UnsupportedPairTable;
        const lang = try off16(latin, 0);
        if (try u16At(lang, 0) != 0 or try u16At(lang, 2) != 0xffff) return error.UnsupportedPairTable;
        const nf_use = try count16(lang, 4, 2, 256);
        var out: PairTable = .{ .lookups = lookups };
        for (0..nf_use) |i| {
            const j = try u16At(lang, 6 + 2 * i);
            if (j >= nf) return error.InvalidPairTable;
            const p = 2 + @as(usize, j) * 6;
            if (!tagAt(features, p, "kern")) continue;
            const feature = try off16(features, p + 4);
            if (try u16At(feature, 0) != 0) return error.UnsupportedPairTable;
            const nk = try count16(feature, 2, 2, max_lookups);
            for (0..nk) |k| {
                const ix = try u16At(feature, 4 + k * 2);
                if (ix >= nl or out.len >= out.selected.len) return error.InvalidPairTable;
                if (std.mem.indexOfScalar(u16, out.selected[0..out.len], ix) != null) continue;
                const lookup = try off16(lookups, 2 + @as(usize, ix) * 2);
                const kind = try u16At(lookup, 0);
                const flags = try u16At(lookup, 2);
                if (kind == 8) {
                    try contextualInactive(lookup, run orelse return error.UnsupportedPairTable);
                    continue;
                }
                if ((kind != 2 and kind != 9) or (flags != 0 and flags != 8 and !(mark_free_stock and flags == 16)))
                    return error.UnsupportedPairTable;
                out.selected[out.len] = ix;
                out.len += 1;
            }
        }
        // Layout lookup order, not locale table enumeration order.
        std.mem.sort(u16, out.selected[0..out.len], {}, comptime std.sort.asc(u16));
        return out;
    }

    pub fn adjustment(self: PairTable, left: u16, right: u16) Error!i32 {
        var value: i32 = 0;
        for (self.selected[0..self.len]) |ix| {
            const lookup = try off16(self.lookups, 2 + @as(usize, ix) * 2);
            const kind = try u16At(lookup, 0);
            const n = try count16(lookup, 4, 2, 128);
            for (0..n) |j| {
                var pair = try off16(lookup, 6 + j * 2);
                if (kind == 9) {
                    if (try u16At(pair, 0) != 1 or try u16At(pair, 2) != 2)
                        return error.UnsupportedPairTable;
                    const ext = try u32At(pair, 4);
                    if (ext < 8) return error.InvalidPairTable;
                    pair = try tail(pair, ext);
                }
                if (try pairValue(pair, left, right)) |v| {
                    value += v;
                    break; // first matched subtable within this lookup
                }
            }
        }
        return value;
    }
};

fn coverage(b: []const u8, glyph: u16) Error!?usize {
    switch (try u16At(b, 0)) {
        1 => {
            const n = try count16(b, 2, 2, max_records);
            for (0..n) |i| if (try u16At(b, 4 + 2 * i) == glyph) return i;
        },
        2 => {
            const n = try count16(b, 2, 6, max_records);
            for (0..n) |i| {
                const p = 4 + i * 6;
                const a = try u16At(b, p);
                const z = try u16At(b, p + 2);
                if (z < a) return error.InvalidPairTable;
                if (a <= glyph and glyph <= z) return @as(usize, try u16At(b, p + 4)) + glyph - a;
            }
        },
        else => return error.UnsupportedPairTable,
    }
    return null;
}

fn glyphClass(b: []const u8, glyph: u16) Error!usize {
    switch (try u16At(b, 0)) {
        1 => {
            const base = try u16At(b, 2);
            const n = try count16(b, 4, 2, max_records);
            if (glyph >= base and glyph - base < n) return try u16At(b, 6 + @as(usize, glyph - base) * 2);
        },
        2 => {
            const n = try count16(b, 2, 6, max_records);
            for (0..n) |i| {
                const p = 4 + i * 6;
                const a = try u16At(b, p);
                const z = try u16At(b, p + 2);
                if (z < a) return error.InvalidPairTable;
                if (a <= glyph and glyph <= z) return try u16At(b, p + 4);
            }
        },
        else => return error.UnsupportedPairTable,
    }
    return 0;
}

fn pairValue(b: []const u8, left: u16, right: u16) Error!?i16 {
    const fmt = try u16At(b, 0);
    const value1 = try u16At(b, 4);
    if ((value1 != 0 and value1 != 4) or try u16At(b, 6) != 0)
        return error.UnsupportedPairTable;
    const size: usize = if (value1 == 4) 2 else 0;
    const i = try coverage(try off16(b, 2), left) orelse return null;
    switch (fmt) {
        1 => {
            const n = try count16(b, 8, 2, max_records);
            if (i >= n) return error.InvalidPairTable;
            const set = try off16(b, 10 + 2 * i);
            const pairs = try count16(set, 0, 2 + size, max_records);
            for (0..pairs) |k| {
                const p = 2 + k * (2 + size);
                if (try u16At(set, p) == right) return if (size == 0) 0 else try signed(set, p + 2);
            }
            return null;
        },
        2 => {
            const a = try glyphClass(try off16(b, 8), left);
            const z = try glyphClass(try off16(b, 10), right);
            const rows = try u16At(b, 12);
            const cols = try u16At(b, 14);
            if (rows == 0 or cols == 0 or rows > 1024 or cols > 1024 or a >= rows or z >= cols)
                return error.InvalidPairTable;
            const values = try tail(b, 16);
            if (values.len < @as(usize, rows) * @as(usize, cols) * size)
                return error.InvalidPairTable;
            return if (size == 0) 0 else try signed(values, (a * cols + z) * size);
        },
        else => return error.UnsupportedPairTable,
    }
}

test "format one actually matches only covered first and listed second" {
    const b = [_]u8{ 0, 1, 0, 10, 0, 4, 0, 0, 0, 1, 0, 18, 0, 1, 0, 1, 0, 42, 0, 1, 0, 43, 0xff, 0xec };
    // coverage begins at byte 12, following the one PairSet offset.
    var buf = b;
    buf[3] = 12;
    try std.testing.expectEqual(@as(?i16, -20), try pairValue(&buf, 42, 43));
    try std.testing.expectEqual(@as(?i16, null), try pairValue(&buf, 42, 44));
    try std.testing.expectEqual(@as(?i16, null), try pairValue(&buf, 41, 43));
    try std.testing.expectError(error.InvalidPairTable, pairValue(buf[0..22], 42, 43));
}

test "class offsets and value formats fail closed" {
    const b = [_]u8{ 0, 2, 0, 16, 0, 5, 0, 0, 0, 22, 0, 28, 0, 1, 0, 1 };
    try std.testing.expectError(error.UnsupportedPairTable, pairValue(&b, 42, 43));
    try std.testing.expectError(error.InvalidPairTable, PairTable.parse(&.{}));
}

test "default-latin requires a supported kernel type" {
    const gpos = [_]u8{
        0, 1, 0,   0,   0,    10,   0, 30, 0, 44,
        0, 1, 'l', 'a', 't',  'n',  0, 8,  0, 4,
        0, 0, 0,   0,   0xff, 0xff, 0, 1,  0, 0,
        0, 1, 'k', 'e', 'r',  'n',  0, 8,  0, 0,
        0, 1, 0,   0,   0,    1,    0, 4,  0, 8,
        0, 0, 0,   0,
    };
    try std.testing.expectError(error.UnsupportedPairTable, PairTable.parse(&gpos));
}
