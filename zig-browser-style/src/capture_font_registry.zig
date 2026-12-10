//! Detached static font registry for host-predecoded, independently pinned
//! capture resources. No fetch, OS fonts, decoding, shaping, or CSS parsing.
//! Pin values must originate outside the document. A trusted preparation
//! process is responsible for demonstrating the WOFF2↔SFNT relationship;
//! matching a pair of independent hashes does not prove that relationship.
const std = @import("std");
const metrics = @import("sfnt_metrics.zig");
const outline = @import("sfnt_outline.zig");
const weights = @import("font_weight_match.zig");

pub const max_faces = 16;
pub const max_ranges = 32;
pub const max_compressed = 256 * 1024;
pub const max_sfnt = 1024 * 1024;
pub const max_total_sfnt = 4 * 1024 * 1024;
pub const Digest = [32]u8;
pub const Style = enum { normal, italic };
pub const Range = struct { first: u21, last: u21 };
pub const FaceId = enum(u8) { _ };
pub const Descriptor = struct {
    // For this envelope a family is a trimmed ASCII name; caller decodes CSS
    // strings and descriptions before binding this descriptor.
    family: []const u8,
    weight: u16,
    style: Style,
    ranges: []const Range,
};
pub const Pin = struct {
    origin: []const u8,
    path: []const u8,
    woff2_sha256: Digest,
    sfnt_sha256: Digest,
};
pub const Captured = struct {
    origin: []const u8,
    path: []const u8,
    raw_woff2: []const u8,
    host_decoded_sfnt: []const u8,
};
pub const StaticFace = struct {
    metrics: metrics.Font,
    outlines: outline.OutlineFont,

    pub fn glyph(self: *const StaticFace, byte: u8) !u16 {
        return self.metrics.glyphForCodepoint(byte) orelse error.MissingTrustedGlyph;
    }
};
const Entry = struct {
    family: [64]u8 = undefined,
    family_len: u8,
    weight: u16,
    style: Style,
    ranges: [max_ranges]Range = undefined,
    range_count: u8,
    owned_sfnt: []u8,
    static: StaticFace,
};
pub const Glyph = struct {
    face: FaceId,
    id: u16,
    advance: u16,
    units_per_em: u16,
    ascent: i16,
    descent: i16,
    line_gap: i16,
    // This is a slice of the caller's destination buffer.
    segments: []const outline.Segment,
};

pub const Registry = struct {
    entries: [max_faces]Entry = undefined,
    len: u8 = 0,
    stored_bytes: usize = 0,
    allocator: std.mem.Allocator,

    pub fn init(allocator: std.mem.Allocator) Registry {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *Registry) void {
        for (self.entries[0..self.len]) |entry| self.allocator.free(entry.owned_sfnt);
        self.len = 0;
        self.stored_bytes = 0;
    }

    /// This is transactional for a single face: descriptor checks, resource
    /// provenance, allocation and both parsers finish before the ID exists.
    pub fn register(self: *Registry, d: Descriptor, pin: Pin, source: Captured) !FaceId {
        if (self.len == max_faces) return error.FaceLimit;
        if (!validFamily(d.family) or d.weight < 1 or d.weight > 1000 or !validRanges(d.ranges))
            return error.InvalidDescriptor;
        if (!validOrigin(pin.origin) or !validPath(pin.path)) return error.InvalidCaptureRoute;
        if (!std.mem.eql(u8, pin.origin, source.origin) or !std.mem.eql(u8, pin.path, source.path))
            return error.RouteMismatch;
        if (source.host_decoded_sfnt.len > max_sfnt or
            source.host_decoded_sfnt.len > max_total_sfnt - self.stored_bytes)
            return error.DecodedLimit;
        if (!validWOFF2(source.raw_woff2)) return error.InvalidWOFF2Envelope;
        if (!std.mem.eql(u8, &digest(source.raw_woff2), &pin.woff2_sha256) or
            !std.mem.eql(u8, &digest(source.host_decoded_sfnt), &pin.sfnt_sha256))
            return error.ResourceIdentityMismatch;
        // Reject ambiguous same-family, same-style, same-weight coverage.
        // CSS source-order ties and overlapping unicode-range descriptors
        // are deliberately outside this bounded registry.
        for (self.entries[0..self.len]) |e| {
            if (e.weight == d.weight and e.style == d.style and
                std.ascii.eqlIgnoreCase(e.family[0..e.family_len], d.family) and
                rangesOverlap(e.ranges[0..e.range_count], d.ranges))
                return error.OverlappingDescriptor;
        }
        try validateStaticDirectory(source.host_decoded_sfnt);
        const owned = try self.allocator.dupe(u8, source.host_decoded_sfnt);
        errdefer self.allocator.free(owned);
        const f = try metrics.Font.parse(owned);
        const geometry = try outline.OutlineFont.parse(owned);
        if (f.ascent <= 0 or f.descent > 0 or f.line_gap < 0)
            return error.UnsupportedMetrics;
        var entry: Entry = .{ .family_len = @intCast(d.family.len), .weight = d.weight, .style = d.style, .range_count = @intCast(d.ranges.len), .owned_sfnt = owned, .static = .{ .metrics = f, .outlines = geometry } };
        @memcpy(entry.family[0..d.family.len], d.family);
        @memcpy(entry.ranges[0..d.ranges.len], d.ranges);
        const id: FaceId = @fromBackingInt(@intCast(self.len));
        self.entries[self.len] = entry;
        self.len += 1;
        self.stored_bytes += owned.len;
        return id;
    }

    /// A host has already chosen the author family; this module selects an
    /// exact style and real static weight in that family. It does not
    /// synthesize style or choose an ambient fallback. No ligature/kerning.
    pub fn resolve(self: *const Registry, family: []const u8, style: Style, weight: f64, scalar: u21) ?FaceId {
        return self.resolveActive(family, style, weight, scalar, null);
    }

    pub fn resolveActive(self: *const Registry, family: []const u8, style: Style, weight: f64, scalar: u21, active: ?*const [max_faces]bool) ?FaceId {
        if (!validFamily(family) or !validScalar(scalar)) return null;
        var candidates: [max_faces]weights.Candidate = undefined;
        var n: usize = 0;
        for (self.entries[0..self.len], 0..) |e, i| {
            if (active) |mask| if (!mask[i]) continue;
            if (style != e.style or !std.ascii.eqlIgnoreCase(family, e.family[0..e.family_len]) or
                !contains(e.ranges[0..e.range_count], scalar)) continue;
            candidates[n] = .{ .id = @intCast(i), .weight = @floatFromInt(e.weight) };
            n += 1;
        }
        const selected = weights.select(weight, candidates[0..n]) orelse return null;
        // Do not quietly use another weight when the selected face does not
        // contain the glyph. Family fallback is the browser's responsibility.
        const e = &self.entries[selected.id];
        if (e.static.metrics.glyphForCodepoint(scalar) == null) return null;
        return @fromBackingInt(@intCast(selected.id));
    }

    pub fn weightAt(self: *const Registry, id: FaceId) ?u16 {
        const raw = @backingInt(id);
        return if (raw >= self.len) null else self.entries[raw].weight;
    }

    pub fn preparedBytes(self: *const Registry, id: FaceId) ?[]const u8 {
        const i = @backingInt(id);
        return if (i < self.len) self.entries[i].owned_sfnt else null;
    }

    pub fn faceAt(self: *const Registry, id: FaceId) ?*const StaticFace {
        const raw = @backingInt(id);
        return if (raw >= self.len) null else &self.entries[raw].static;
    }

    pub fn glyph(self: *const Registry, id: FaceId, scalar: u21, out: []outline.Segment) !Glyph {
        const raw = @backingInt(id);
        if (raw >= self.len) return error.UnknownFace;
        const e = &self.entries[raw];
        if (!validScalar(scalar) or !contains(e.ranges[0..e.range_count], scalar)) return error.UncoveredScalar;
        const gid = e.static.metrics.glyphForCodepoint(scalar) orelse return error.UncoveredScalar;
        const advance = e.static.metrics.advanceForGlyph(gid) orelse return error.UnsupportedMetrics;
        const commands = try e.static.outlines.glyphSegments(gid, out);
        return .{ .face = id, .id = gid, .advance = advance, .units_per_em = e.static.metrics.units_per_em, .ascent = e.static.metrics.ascent, .descent = e.static.metrics.descent, .line_gap = e.static.metrics.line_gap, .segments = commands };
    }
};

fn validFamily(s: []const u8) bool {
    if (s.len == 0 or s.len > 64 or s[0] == ' ' or s[s.len - 1] == ' ') return false;
    for (s) |c| if (!(std.ascii.isAlphanumeric(c) or c == '-' or c == ' ')) return false;
    return true;
}

fn validOrigin(s: []const u8) bool {
    if (!std.mem.startsWith(u8, s, "https://") or s.len > 128) return false;
    const host = s["https://".len..];
    if (host.len == 0 or !std.mem.containsAtLeast(u8, host, 1, ".")) return false;
    var it = std.mem.splitScalar(u8, host, '.');
    while (it.next()) |label| {
        if (label.len == 0 or label.len > 63 or label[0] == '-' or label[label.len - 1] == '-') return false;
        for (label) |c| if (!(std.ascii.isLower(c) or std.ascii.isDigit(c) or c == '-')) return false;
    }
    return true;
}

fn validPath(s: []const u8) bool {
    if (s.len < 7 or s.len > 256 or s[0] != '/' or !std.mem.endsWith(u8, s, ".woff2")) return false;
    var it = std.mem.splitScalar(u8, s[1..], '/');
    while (it.next()) |segment| {
        if (segment.len == 0 or std.mem.eql(u8, segment, ".") or std.mem.eql(u8, segment, "..")) return false;
        for (segment) |c| if (!(std.ascii.isAlphanumeric(c) or c == '-' or c == '_' or c == '.')) return false;
    }
    return true;
}

fn validScalar(s: u21) bool {
    return s <= 0x10ffff and (s < 0xd800 or s > 0xdfff);
}

fn validRanges(ranges: []const Range) bool {
    if (ranges.len == 0 or ranges.len > max_ranges) return false;
    var prev: ?u21 = null;
    for (ranges) |r| {
        if (!validScalar(r.first) or !validScalar(r.last) or r.first > r.last or
            (r.first <= 0xdfff and r.last >= 0xd800)) return false;
        if (prev) |last| if (last >= r.first) return false;
        prev = r.last;
    }
    return true;
}

fn contains(ranges: []const Range, scalar: u21) bool {
    for (ranges) |r| {
        if (scalar < r.first) return false;
        if (scalar <= r.last) return true;
    }
    return false;
}

fn rangesOverlap(a: []const Range, b: []const Range) bool {
    var i: usize = 0;
    var j: usize = 0;
    while (i < a.len and j < b.len) {
        if (a[i].last < b[j].first) i += 1 else if (b[j].last < a[i].first) j += 1 else return true;
    }
    return false;
}

fn digest(bytes: []const u8) Digest {
    var result: Digest = undefined;
    std.crypto.hash.sha2.Sha256.hash(bytes, &result, .{});
    return result;
}

fn read16(b: []const u8, start: usize) u16 {
    return std.mem.readInt(u16, b[start..][0..2], .big);
}
fn read32(b: []const u8, start: usize) u32 {
    return std.mem.readInt(u32, b[start..][0..4], .big);
}

fn validWOFF2(b: []const u8) bool {
    if (b.len <= 48 or b.len > max_compressed or !std.mem.eql(u8, b[0..4], "wOF2")) return false;
    const count = read16(b, 12);
    const compressed = read32(b, 20);
    // No collections, postscript outlines, transformed metadata or private
    // payloads in the admitted archive envelope.
    return read32(b, 4) == 0x10000 and read32(b, 8) == b.len and count > 0 and count <= 64 and
        read16(b, 14) == 0 and read32(b, 16) >= 12 and read32(b, 16) <= max_sfnt and
        compressed > 0 and compressed <= b.len - 48 and std.mem.allEqual(u8, b[28..48], 0);
}

fn validateStaticDirectory(b: []const u8) !void {
    if (b.len < 12 or read32(b, 0) != 0x10000) return error.UnsupportedSFNT;
    const count: usize = read16(b, 4);
    if (count == 0 or count > 64 or count * 16 > b.len - 12) return error.InvalidTableDirectory;
    const end = 12 + count * 16;
    for (0..count) |i| {
        const t = 12 + i * 16;
        const tag = b[t..][0..4];
        for ([_][]const u8{ "fvar", "avar", "gvar", "HVAR", "VVAR", "MVAR", "CFF ", "CFF2", "COLR", "SVG ", "CBDT", "sbix" }) |outside| {
            if (std.mem.eql(u8, tag, outside)) return error.UnsupportedSFNT;
        }
        const start: usize = read32(b, t + 8);
        const size: usize = read32(b, t + 12);
        if (start < end or start > b.len or size > b.len - start or start % 4 != 0) return error.InvalidTableDirectory;
        for (0..i) |j| {
            const prev = 12 + j * 16;
            if (std.mem.eql(u8, tag, b[prev..][0..4])) return error.InvalidTableDirectory;
            const previous: usize = read32(b, prev + 8);
            const previous_size: usize = read32(b, prev + 12);
            if (size != 0 and previous_size != 0 and start < previous + previous_size and previous < start + size)
                return error.InvalidTableDirectory;
        }
    }
}

test "descriptors reject unbounded or ambiguous Unicode ranges and request URLs" {
    try std.testing.expect(validFamily("Mozilla Text"));
    try std.testing.expect(!validFamily(" Mozilla Text"));
    try std.testing.expect(validOrigin("https://www.mozilla.org"));
    for ([_][]const u8{ "https://a..b.org", "https://a.org:444", "https://x@foo.org", "http://www.mozilla.org", "https://x.org/" }) |bad|
        try std.testing.expect(!validOrigin(bad));
    try std.testing.expect(validPath("/media/MozillaText-Regular.71c103450d6d.woff2"));
    for ([_][]const u8{ "//media/font.woff2", "/./font.woff2", "/%2e/font.woff2", "/media/font.woff2?x=1", "/media/font.woff2#x" }) |bad|
        try std.testing.expect(!validPath(bad));
    try std.testing.expect(!validRanges(&.{.{ .first = 0xd7ff, .last = 0xe000 }}));
    try std.testing.expect(!validRanges(&.{ .{ .first = 32, .last = 95 }, .{ .first = 95, .last = 128 } }));
    try std.testing.expect(!validRanges(&.{.{ .first = 0x10ffff, .last = 0x110000 }}));
    try std.testing.expect(validRanges(&.{ .{ .first = 32, .last = 126 }, .{ .first = 0x2000, .last = 0x20ff } }));
}

test "repinned malformed SFNT cannot create a partial face" {
    // A minimum WOFF2 headers-only witness verifies that the registry
    // independently rejects unusable decoded tables after identity checks.
    var woff: [49]u8 = @splat(0);
    woff[0..4].* = "wOF2".*;
    std.mem.writeInt(u32, woff[4..8], 0x10000, .big);
    std.mem.writeInt(u32, woff[8..12], woff.len, .big);
    std.mem.writeInt(u16, woff[12..14], 1, .big);
    std.mem.writeInt(u32, woff[16..20], 12, .big);
    std.mem.writeInt(u32, woff[20..24], 1, .big);
    var sfnt: [28]u8 = @splat(0);
    std.mem.writeInt(u32, sfnt[0..4], 0x10000, .big);
    std.mem.writeInt(u16, sfnt[4..6], 1, .big);
    sfnt[12..16].* = "head".*;
    std.mem.writeInt(u32, sfnt[20..24], 100, .big);
    std.mem.writeInt(u32, sfnt[24..28], 22, .big);
    const route = "/font/raw.woff2";
    var r = Registry.init(std.testing.allocator);
    defer r.deinit();
    const p: Pin = .{ .origin = "https://capture.example", .path = route, .woff2_sha256 = digest(&woff), .sfnt_sha256 = digest(&sfnt) };
    try std.testing.expectError(error.InvalidTableDirectory, r.register(
        .{ .family = "Test Face", .weight = 400, .style = .normal, .ranges = &.{.{ .first = 32, .last = 126 }} },
        p,
        .{ .origin = p.origin, .path = route, .raw_woff2 = &woff, .host_decoded_sfnt = &sfnt },
    ));
    try std.testing.expectEqual(@as(usize, 0), r.stored_bytes);
    try std.testing.expectEqual(@as(u8, 0), r.len);
}
