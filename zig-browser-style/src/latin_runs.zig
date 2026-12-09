//! Strict, intentionally unshaped LTR Latin runs for trusted local font faces.
//! Logical byte-cluster boundaries and advances are in source/font units.
//! This does not do normalization, bidi, kerning, ligatures, CSS whitespace,
//! grapheme segmentation, or fallback. One allowed scalar is one cluster.
const std = @import("std");

pub const max_bytes = 32768;
pub const max_clusters = 8192;
pub const Reason = enum {
    invalid_utf8,
    unsupported_combining,
    unsupported_bidi,
    unsupported_control,
    unsupported_repertoire,
    missing_glyph,
    missing_advance,
    byte_limit,
    cluster_limit,
    output_capacity,
};
pub const Rejection = struct { reason: Reason, byte_start: usize, byte_end: usize, scalar: ?u21 = null };
pub const Cluster = struct {
    byte_start: usize,
    byte_end: usize,
    scalar: u21,
    glyph: u16,
    pen_x: u32,
    advance: u16,
};
pub const Run = struct { clusters: []const Cluster, advance: u32 };
pub const Result = union(enum) { run: Run, rejected: Rejection };

/// Requires an immutable, deterministic font view with glyphForCodepoint(u32)
/// and advanceForGlyph(u16), returning ?u16. Source and destination must not
/// overlap. An explicit .notdef index (zero) is not Unicode coverage.
pub fn inspect(text: []const u8, font: anytype, out: []Cluster) Result {
    return inspectWithPunctuation(text, font, out, null);
}

pub fn inspectWithPunctuation(text: []const u8, font: anytype, out: []Cluster, punct: ?*const fn (u21) bool) Result {
    if (text.len > max_bytes) return reject(.byte_limit, max_bytes, text.len, null);
    var count: usize = 0;
    var pen: u32 = 0;
    var pos: usize = 0;
    while (pos < text.len) {
        const decoded = decode(text, pos) orelse return reject(.invalid_utf8, pos, pos + 1, null);
        if (classification(decoded.scalar)) |reason| {
            if (punct == null or !punct.?(decoded.scalar))
                return reject(reason, pos, decoded.end, decoded.scalar);
        }
        const glyph = font.glyphForCodepoint(decoded.scalar) orelse return reject(.missing_glyph, pos, decoded.end, decoded.scalar);
        if (glyph == 0) return reject(.missing_glyph, pos, decoded.end, decoded.scalar);
        const advance = font.advanceForGlyph(glyph) orelse return reject(.missing_advance, pos, decoded.end, decoded.scalar);
        if (count == max_clusters) return reject(.cluster_limit, pos, decoded.end, decoded.scalar);
        // Maximum possible run advance = 8192 * maxInt(u16), below u32.
        pen += advance;
        count += 1;
        pos = decoded.end;
    }
    if (count > out.len) return reject(.output_capacity, 0, text.len, null);
    pos = 0;
    var x: u32 = 0;
    for (out[0..count]) |*c| {
        const d = decode(text, pos) orelse unreachable;
        const glyph = font.glyphForCodepoint(d.scalar) orelse unreachable;
        const advance = font.advanceForGlyph(glyph) orelse unreachable;
        c.* = .{ .byte_start = pos, .byte_end = d.end, .scalar = d.scalar, .glyph = glyph, .pen_x = x, .advance = advance };
        x += advance;
        pos = d.end;
    }
    return .{ .run = .{ .clusters = out[0..count], .advance = pen } };
}

fn reject(reason: Reason, start: usize, end: usize, scalar: ?u21) Result {
    return .{ .rejected = .{ .reason = reason, .byte_start = start, .byte_end = end, .scalar = scalar } };
}

const Scalar = struct { scalar: u21, end: usize };
fn decode(text: []const u8, pos: usize) ?Scalar {
    const n = std.unicode.utf8ByteSequenceLength(text[pos]) catch return null;
    if (n > text.len - pos) return null;
    const end = pos + n;
    const cp = std.unicode.utf8Decode(text[pos..end]) catch return null;
    return .{ .scalar = cp, .end = end };
}

pub fn isDirectScalar(cp: u21) bool {
    return classification(cp) == null;
}

fn classification(cp: u21) ?Reason {
    return switch (cp) {
        // Left-to-right letters and an explicit punctuation/space allowlist.
        0x20...0x7e, 0xa0, 0xab, 0xbb, 0xc0...0xd6, 0xd8...0xf6, 0xf8...0x17f, 0x1e00...0x1eff, 0x2010...0x2014, 0x2018...0x2019, 0x201c...0x201d, 0x2022, 0x2026 => null,
        // Common combining-mark blocks, including variation selectors.
        0x300...0x36f, 0x1ab0...0x1aff, 0x1dc0...0x1dff, 0x20d0...0x20ff, 0xfe00...0xfe0f, 0xfe20...0xfe2f, 0xe0100...0xe01ef => .unsupported_combining,
        // Directional marks/embeddings/isolates, or likely RTL script ranges.
        0x590...0x8ff, 0x200e...0x200f, 0x202a...0x202e, 0x2066...0x2069, 0xfb1d...0xfdff, 0xfe70...0xfefc, 0x1ee00...0x1eeff => .unsupported_bidi,
        0...0x1f, 0x7f...0x9f, 0xad, 0x200b...0x200d, 0x2028...0x2029, 0x2060...0x2065, 0x206a...0x206f, 0xfeff => .unsupported_control,
        else => .unsupported_repertoire,
    };
}

const Fake = struct {
    pub fn glyphForCodepoint(_: Fake, cp: u32) ?u16 {
        return switch (cp) {
            'M' => null,
            'N' => 0,
            'P' => 1,
            else => @truncate(cp),
        };
    }
    pub fn advanceForGlyph(_: Fake, glyph: u16) ?u16 {
        return switch (glyph) {
            1 => null,
            'i' => 210,
            ' ' => 260,
            else => 590,
        };
    }
};

test "cluster byte spans and proportional advances preserve source provenance" {
    var out: [6]Cluster = undefined;
    const r = inspect("Ai éẞ", Fake{}, &out).run;
    try std.testing.expectEqual(@as(usize, 5), r.clusters.len);
    try std.testing.expectEqual(@as(u32, 2240), r.advance);
    try std.testing.expectEqualDeep(Cluster{ .byte_start = 3, .byte_end = 5, .scalar = 'é', .glyph = 'é', .pen_x = 1060, .advance = 590 }, r.clusters[3]);
    try std.testing.expectEqualDeep(Cluster{ .byte_start = 5, .byte_end = 8, .scalar = 'ẞ', .glyph = 'ẞ', .pen_x = 1650, .advance = 590 }, r.clusters[4]);
}

test "empty run needs no buffer or font coverage" {
    const r = inspect("", Fake{}, &.{}).run;
    try std.testing.expectEqual(@as(usize, 0), r.clusters.len);
    try std.testing.expectEqual(@as(u32, 0), r.advance);
}

test "UTF-8 rejects overlong, surrogate, beyond-Unicode, short, and stray continuation" {
    var out: [5]Cluster = undefined;
    for ([_][]const u8{ "A\xc0\xaf", "A\xe0\x80\x80", "A\xed\xa0\x80", "A\xf4\x90\x80\x80", "A\xe2\x82", "A\x80", "A\xe9xy" }) |s| {
        try std.testing.expectEqualDeep(Rejection{ .reason = .invalid_utf8, .byte_start = 1, .byte_end = 2 }, inspect(s, Fake{}, &out).rejected);
    }
}

test "precomposed supported codepoint and equivalent combining sequence stay visibly different" {
    var out: [2]Cluster = undefined;
    try std.testing.expectEqual(@as(u21, 'é'), inspect("é", Fake{}, &out).run.clusters[0].scalar);
    try std.testing.expectEqualDeep(Rejection{ .reason = .unsupported_combining, .byte_start = 1, .byte_end = 3, .scalar = 0x301 }, inspect("e\u{301}", Fake{}, &out).rejected);
    try std.testing.expectEqual(Reason.unsupported_combining, inspect("A\u{E0100}", Fake{}, &out).rejected.reason);
}

test "bidi directives and non-Latin scripts are not emitted" {
    var out: [4]Cluster = undefined;
    for ([_][]const u8{ "A\u{200f}", "A\u{202e}", "A\u{2067}", "Aא", "Aش" }) |s|
        try std.testing.expectEqual(Reason.unsupported_bidi, inspect(s, Fake{}, &out).rejected.reason);
    for ([_][]const u8{ "A界", "A🙂", "AΩ", "AЖ" }) |s|
        try std.testing.expectEqual(Reason.unsupported_repertoire, inspect(s, Fake{}, &out).rejected.reason);
}

test "controls and line separators require outer layout handling" {
    var out: [2]Cluster = undefined;
    for ([_][]const u8{ "A\n", "A\t", "A\x00", "A\u{ad}", "A\u{200d}", "A\u{2029}", "A\u{feff}" }) |s|
        try std.testing.expectEqual(Reason.unsupported_control, inspect(s, Fake{}, &out).rejected.reason);
}

test "no .notdef fallback and no partial mutation on failure" {
    var out: [2]Cluster = undefined;
    out[0] = .{ .byte_start = 0, .byte_end = 0, .scalar = 0, .glyph = 0, .pen_x = 0, .advance = 0 };
    out[1] = out[0];
    const before = out;
    try std.testing.expectEqual(Reason.missing_glyph, inspect("AM", Fake{}, &out).rejected.reason);
    try std.testing.expectEqual(Reason.missing_glyph, inspect("AN", Fake{}, &out).rejected.reason);
    try std.testing.expectEqual(Reason.missing_advance, inspect("AP", Fake{}, &out).rejected.reason);
    try std.testing.expectEqual(Reason.output_capacity, inspect("ABC", Fake{}, &out).rejected.reason);
    try std.testing.expectEqualDeep(before, out);
}

test "byte and scalar budgets leave output unchanged" {
    const input: [max_bytes + 1]u8 = @splat('A');
    var out: [1]Cluster = undefined;
    try std.testing.expectEqual(Reason.byte_limit, inspect(&input, Fake{}, &out).rejected.reason);
    try std.testing.expectEqualDeep(Rejection{ .reason = .cluster_limit, .byte_start = max_clusters, .byte_end = max_clusters + 1, .scalar = 'A' }, inspect(input[0 .. max_clusters + 1], Fake{}, &out).rejected);
}
