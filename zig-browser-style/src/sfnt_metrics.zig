//! Allocation-free metrics for trusted local single-face SFNTs. Borrows storage.
//! Not a sanitizer, webfont decoder, font selector, or shaping engine.
const std = @import("std");
pub const ParseError = error{ InvalidSfnt, MissingTable, UnsupportedCmap };
const Cmap = union(enum) { bmp: []const u8, full: []const u8 };

pub const Font = struct {
    units_per_em: u16,
    /// Global design-unit ink hull from the enrolled SFNT head.
    glyph_y_min: i16 = 0,
    glyph_y_max: i16 = 0,
    ascent: i16,
    descent: i16,
    line_gap: i16,
    x_height: ?u16 = null,
    cap_height: ?u16 = null,
    glyph_count: u16,
    metric_count: u16,
    hmtx: []const u8,
    cmap: Cmap,

    pub fn parse(b: []const u8) ParseError!Font {
        if (b.len < 12 or b.len > 32 * 1024 * 1024) return error.InvalidSfnt;
        if (read32(b, 0) != 0x00010000 and !std.mem.eql(u8, b[0..4], "OTTO")) return error.InvalidSfnt;
        const count: usize = read16(b, 4);
        const end = 12 + count * 16;
        if (count == 0 or count > 256 or end > b.len) return error.InvalidSfnt;
        const tags = [_]*const [4]u8{ "head", "hhea", "maxp", "hmtx", "cmap", "OS/2" };
        var found: [tags.len]?[]const u8 = @splat(null);
        var offsets: [tags.len]usize = undefined;
        for (0..count) |i| {
            const r = 12 + i * 16;
            for (tags, 0..) |tag, j| {
                if (!std.mem.eql(u8, b[r..][0..4], tag)) continue;
                const p: usize = read32(b, r + 8);
                const n: usize = read32(b, r + 12);
                if (found[j] != null or p < end or p > b.len or n > b.len - p) return error.InvalidSfnt;
                for (found, 0..) |prior, k| if (prior) |other| {
                    if (p < offsets[k] + other.len and offsets[k] < p + n) return error.InvalidSfnt;
                };
                offsets[j] = p;
                found[j] = b[p..][0..n];
            }
        }
        const head = found[0] orelse return error.MissingTable;
        const hhea = found[1] orelse return error.MissingTable;
        const maxp = found[2] orelse return error.MissingTable;
        const hmtx = found[3] orelse return error.MissingTable;
        const cmap = found[4] orelse return error.MissingTable;
        if (head.len < 54 or hhea.len < 36 or maxp.len < 6) return error.InvalidSfnt;
        if (read32(head, 0) != 0x00010000 or read32(head, 12) != 0x5f0f3cf5 or
            read32(hhea, 0) != 0x00010000 or read16(hhea, 32) != 0) return error.InvalidSfnt;
        switch (read32(maxp, 0)) {
            0x00005000 => {},
            0x00010000 => if (maxp.len < 32) return error.InvalidSfnt,
            else => return error.InvalidSfnt,
        }
        const units = read16(head, 18);
        const glyphs = read16(maxp, 4);
        const metrics = read16(hhea, 34);
        if (units < 16 or units > 16384 or metrics == 0 or metrics > glyphs) return error.InvalidSfnt;
        if (hmtx.len < @as(usize, metrics) * 4 + @as(usize, glyphs - metrics) * 2) return error.InvalidSfnt;
        return .{
            .units_per_em = units,
            .glyph_y_min = @bitCast(read16(head, 38)),
            .glyph_y_max = @bitCast(read16(head, 42)),
            .ascent = @bitCast(read16(hhea, 4)),
            .descent = @bitCast(read16(hhea, 6)),
            .line_gap = @bitCast(read16(hhea, 8)),
            .x_height = if (found[5]) |os2| if (os2.len >= 88 and read16(os2, 0) >= 2) x: {
                const metric: i16 = @bitCast(read16(os2, 86));
                break :x if (metric > 0) @intCast(metric) else null;
            } else null else null,
            .cap_height = if (found[5]) |os2| if (os2.len >= 90 and read16(os2, 0) >= 2) x: {
                const metric: i16 = @bitCast(read16(os2, 88));
                break :x if (metric > 0) @intCast(metric) else null;
            } else null else null,
            .glyph_count = glyphs,
            .metric_count = metrics,
            .hmtx = hmtx,
            .cmap = try selectCmap(cmap, glyphs),
        };
    }

    pub fn advanceForGlyph(self: Font, glyph: u16) ?u16 {
        if (glyph >= self.glyph_count) return null;
        return read16(self.hmtx, @as(usize, @min(glyph, self.metric_count - 1)) * 4);
    }

    // Glyph zero is the explicit .notdef metric, not a Unicode mapping.
    pub fn glyphForCodepoint(self: Font, cp: u32) ?u16 {
        if (cp > 0x10ffff or (cp >= 0xd800 and cp <= 0xdfff)) return null;
        const id = switch (self.cmap) {
            .bmp => |b| findBmp(b, cp),
            .full => |b| findFull(b, cp),
        };
        return if (id != 0 and id < self.glyph_count) id else null;
    }

    pub fn advanceForCodepoint(self: Font, cp: u32) ?u16 {
        return self.advanceForGlyph(self.glyphForCodepoint(cp) orelse return null);
    }
};

fn read16(b: []const u8, p: usize) u16 {
    return std.mem.readInt(u16, b[p..][0..2], .big);
}
fn read32(b: []const u8, p: usize) u32 {
    return std.mem.readInt(u32, b[p..][0..4], .big);
}

fn selectCmap(b: []const u8, glyphs: u16) ParseError!Cmap {
    if (b.len < 4 or read16(b, 0) != 0) return error.InvalidSfnt;
    const count: usize = read16(b, 2);
    const end = 4 + count * 8;
    if (count == 0 or count > 128 or end > b.len) return error.InvalidSfnt;
    var bmp: ?[]const u8 = null;
    var full: ?[]const u8 = null;
    for (0..count) |i| {
        const r = 4 + i * 8;
        const platform = read16(b, r);
        const encoding = read16(b, r + 2);
        const can_full = (platform == 0 and encoding == 4) or (platform == 3 and encoding == 10);
        const can_bmp = (platform == 0 and encoding <= 3) or (platform == 3 and encoding == 1);
        if (!can_full and !can_bmp) continue;
        const p: usize = read32(b, r + 4);
        if (p < end or p > b.len or b.len - p < 2) return error.InvalidSfnt;
        switch (read16(b, p)) {
            4 => if (can_bmp and bmp == null) {
                bmp = b[p..];
            },
            12 => if (can_full and full == null) {
                full = b[p..];
            },
            else => {},
        }
    }
    if (full) |rest| return .{ .full = try validateFull(rest, glyphs) };
    if (bmp) |rest| return .{ .bmp = try validateBmp(rest) };
    return error.UnsupportedCmap;
}

fn validateBmp(rest: []const u8) ParseError![]const u8 {
    if (rest.len < 16) return error.InvalidSfnt;
    const len: usize = read16(rest, 2);
    const twice: usize = read16(rest, 6);
    if (twice == 0 or twice % 2 != 0 or len % 2 != 0 or len > rest.len or len < 16 + twice * 4) return error.InvalidSfnt;
    const b = rest[0..len];
    if (read16(b, 14 + twice) != 0 or read16(b, 12 + twice) != 0xffff) return error.InvalidSfnt;
    var prev: ?u16 = null;
    for (0..twice / 2) |i| {
        const start = read16(b, 16 + twice + 2 * i);
        const end = read16(b, 14 + 2 * i);
        if (start > end or (prev != null and prev.? >= start)) return error.InvalidSfnt;
        prev = end;
        const slot = 16 + twice * 3 + 2 * i;
        const offset = read16(b, slot);
        if (offset != 0) {
            const first = slot + offset;
            const last = first + 2 * @as(usize, end - start);
            if (offset % 2 != 0 or first < 16 + twice * 4 or last + 2 > b.len) return error.InvalidSfnt;
        }
    }
    return b;
}

fn findBmp(b: []const u8, cp: u32) u16 {
    if (cp >= 0xffff) return 0;
    const twice: usize = read16(b, 6);
    var lo: usize = 0;
    var hi = twice / 2;
    while (lo < hi) {
        const mid = lo + (hi - lo) / 2;
        if (cp > read16(b, 14 + 2 * mid)) lo = mid + 1 else hi = mid;
    }
    const start = read16(b, 16 + twice + 2 * lo);
    if (cp < start) return 0;
    const delta = read16(b, 16 + twice * 2 + 2 * lo);
    const slot = 16 + twice * 3 + 2 * lo;
    const offset = read16(b, slot);
    if (offset == 0) return @as(u16, @intCast(cp)) +% delta;
    const gid = read16(b, slot + offset + 2 * @as(usize, @intCast(cp - start)));
    return if (gid == 0) 0 else gid +% delta;
}

fn validateFull(rest: []const u8, glyphs: u16) ParseError![]const u8 {
    if (rest.len < 16 or read16(rest, 2) != 0) return error.InvalidSfnt;
    const len: usize = read32(rest, 4);
    const count: usize = read32(rest, 12);
    if (count == 0 or count > 65536 or len != 16 + count * 12 or len > rest.len) return error.InvalidSfnt;
    const b = rest[0..len];
    var prev: ?u32 = null;
    for (0..count) |i| {
        const p = 16 + i * 12;
        const start = read32(b, p);
        const end = read32(b, p + 4);
        const first = read32(b, p + 8);
        if (start > end or end > 0x10ffff or (prev != null and prev.? >= start) or
            first >= glyphs or end - start >= glyphs - first) return error.InvalidSfnt;
        prev = end;
    }
    return b;
}

fn findFull(b: []const u8, cp: u32) u16 {
    var lo: usize = 0;
    var hi: usize = read32(b, 12);
    while (lo < hi) {
        const mid = lo + (hi - lo) / 2;
        const p = 16 + mid * 12;
        const start = read32(b, p);
        const end = read32(b, p + 4);
        if (cp < start) {
            hi = mid;
        } else if (cp > end) {
            lo = mid + 1;
        } else return @intCast(read32(b, p + 8) + cp - start);
    }
    return 0;
}

fn put16(b: []u8, p: usize, n: u16) void {
    std.mem.writeInt(u16, b[p..][0..2], n, .big);
}
fn put32(b: []u8, p: usize, n: u32) void {
    std.mem.writeInt(u32, b[p..][0..4], n, .big);
}

fn fixture(full: bool) [244]u8 {
    var b: [244]u8 = @splat(0);
    put32(&b, 0, 0x00010000);
    put16(&b, 4, 5);
    const names = [_]*const [4]u8{ "head", "hhea", "maxp", "hmtx", "cmap" };
    const starts = [_]u32{ 92, 146, 182, 188, 200 };
    const lengths = [_]u32{ 54, 36, 6, 12, 44 };
    for (names, starts, lengths, 0..) |name, start, len, i| {
        @memcpy(b[12 + i * 16 ..][0..4], name);
        put32(&b, 20 + i * 16, start);
        put32(&b, 24 + i * 16, len);
    }
    put32(&b, 92, 0x00010000);
    put32(&b, 104, 0x5f0f3cf5);
    put16(&b, 110, 1000);
    put32(&b, 146, 0x00010000);
    put16(&b, 150, 800);
    put16(&b, 152, @bitCast(@as(i16, -200)));
    put16(&b, 154, @bitCast(@as(i16, -30)));
    put16(&b, 180, 2);
    put32(&b, 182, 0x00005000);
    put16(&b, 186, 4);
    put16(&b, 188, 420);
    put16(&b, 192, 675);
    put16(&b, 202, 1);
    put16(&b, 204, 3);
    put16(&b, 206, if (full) 10 else 1);
    put32(&b, 208, 12);
    if (full) {
        put16(&b, 212, 12);
        put32(&b, 216, 28);
        put32(&b, 224, 1);
        put32(&b, 228, 0x1f600);
        put32(&b, 232, 0x1f602);
        put32(&b, 236, 1);
    } else {
        put16(&b, 212, 4);
        put16(&b, 214, 32);
        put16(&b, 218, 4);
        put16(&b, 226, 'A');
        put16(&b, 228, 0xffff);
        put16(&b, 232, 'A');
        put16(&b, 234, 0xffff);
        put16(&b, 236, 1 -% @as(u16, 'A'));
        put16(&b, 238, 1);
    }
    return b;
}

test "head units and signed hhea fields retain font units" {
    const data = fixture(false);
    const font = try Font.parse(&data);
    try std.testing.expectEqual(@as(u16, 1000), font.units_per_em);
    try std.testing.expectEqual(@as(i16, 800), font.ascent);
    try std.testing.expectEqual(@as(i16, -200), font.descent);
    try std.testing.expectEqual(@as(i16, -30), font.line_gap);
}

test "hmtx repeats last long metric and exposes notdef by index" {
    const data = fixture(false);
    const font = try Font.parse(&data);
    try std.testing.expectEqual(@as(?u16, 420), font.advanceForGlyph(0));
    for (1..4) |i| try std.testing.expectEqual(@as(?u16, 675), font.advanceForGlyph(@intCast(i)));
    try std.testing.expectEqual(null, font.advanceForGlyph(4));
}

test "format 4 delta wraps and excludes missing and sentinel" {
    const data = fixture(false);
    const font = try Font.parse(&data);
    try std.testing.expectEqual(@as(?u16, 1), font.glyphForCodepoint('A'));
    try std.testing.expectEqual(@as(?u16, 675), font.advanceForCodepoint('A'));
    for ([_]u32{ 'B', 0xffff, 0x10000 }) |c| try std.testing.expectEqual(null, font.glyphForCodepoint(c));
}

test "format 4 glyph array uses slot-relative offsets and preserves zero" {
    var data = fixture(false);
    put16(&data, 236, 1);
    put16(&data, 240, 4);
    put16(&data, 214, 34);
    var expanded: [246]u8 = undefined;
    @memcpy(expanded[0..244], &data);
    put32(&expanded, 88, 46);
    put16(&expanded, 244, 2);
    try std.testing.expectEqual(@as(?u16, 3), (try Font.parse(&expanded)).glyphForCodepoint('A'));
    put16(&expanded, 244, 0);
    try std.testing.expectEqual(null, (try Font.parse(&expanded)).glyphForCodepoint('A'));
    put16(&expanded, 240, 3);
    try std.testing.expectError(error.InvalidSfnt, Font.parse(&expanded));
}

test "format 12 maps supplementary Unicode, not surrogates or out-of-range scalars" {
    const data = fixture(true);
    const font = try Font.parse(&data);
    try std.testing.expectEqual(@as(?u16, 1), font.glyphForCodepoint(0x1f600));
    try std.testing.expectEqual(@as(?u16, 3), font.glyphForCodepoint(0x1f602));
    for ([_]u32{ 0x1f603, 0xd800, 0x110000 }) |c| try std.testing.expectEqual(null, font.glyphForCodepoint(c));
}

test "format 12 rejects overflowing glyph runs" {
    var data = fixture(true);
    put32(&data, 236, 2);
    try std.testing.expectError(error.InvalidSfnt, Font.parse(&data));
}

test "every truncated prefix fails closed" {
    const data = fixture(false);
    for (0..data.len) |i| try std.testing.expectError(error.InvalidSfnt, Font.parse(data[0..i]));
}

test "required duplicate, missing, overlapping and out-of-file tables reject" {
    var data = fixture(false);
    @memcpy(data[76..80], "head");
    try std.testing.expectError(error.InvalidSfnt, Font.parse(&data));
    @memcpy(data[76..80], "kern");
    try std.testing.expectError(error.MissingTable, Font.parse(&data));
    data = fixture(false);
    put32(&data, 84, 192);
    try std.testing.expectError(error.InvalidSfnt, Font.parse(&data));
    put32(&data, 84, 0xffffffff);
    try std.testing.expectError(error.InvalidSfnt, Font.parse(&data));
}

test "unsupported container and legacy symbol cmap do not silently substitute" {
    var data = fixture(false);
    @memcpy(data[0..4], "wOF2");
    try std.testing.expectError(error.InvalidSfnt, Font.parse(&data));
    data = fixture(false);
    put16(&data, 206, 0);
    try std.testing.expectError(error.UnsupportedCmap, Font.parse(&data));
}

test "zero metrics and truncated hmtx reject" {
    var data = fixture(false);
    put16(&data, 180, 0);
    try std.testing.expectError(error.InvalidSfnt, Font.parse(&data));
    data = fixture(false);
    put32(&data, 72, 11);
    try std.testing.expectError(error.InvalidSfnt, Font.parse(&data));
}
