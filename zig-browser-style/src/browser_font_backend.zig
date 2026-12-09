//! Explicit host-owned faces for the native page compositor. No ambient
//! discovery, web font loading, fallback-to-a-lookalike, or hinting.
const std = @import("std");
const intake = @import("intake");
const metrics = @import("sfnt_metrics.zig");
const latin = @import("latin_runs.zig");
const weight_match = @import("font_weight_match.zig");
const outline = @import("sfnt_outline.zig");

pub const Segment = outline.Segment;
pub const Point = outline.Point;
const Sha256 = std.crypto.hash.sha2.Sha256;
const regular_sha = "89c3c497f618fdaa0b2d1e98fef93582f28c71debd2c4a8cdf41f190ced2909d";
const bold_sha = "e83493c945848ecd4a9ad0f6d19164541a0d3e23a9c952304a00a46e00272ac5";
const ahem_sha = "b719ecb31c5b21fc573c03f6421c74ac63c271a5a3ff841e34f9705fb94b8448";

pub const ahem_face_id: u32 = 3;
pub const punctuation_math_id: u32 = 4;
pub const punctuation_symbols_id: u32 = 5;
pub const max_face_id: u32 = punctuation_symbols_id;
const punctuation_symbols_sha = "876598db5f1e3bef2bc77c4d94c5b0d5d2c1620be4878a06f18fb5434e331688";

const RegisteredPunctuation = struct {
    face: Face,
    id: u32,

    fn parse(bytes: []const u8) !RegisteredPunctuation {
        // Recognize exactly two authorized font byte identities, never an ambient fallback.
        if (Face.parse(bytes, punctuation_math_sha)) |face| {
            return .{ .face = face, .id = punctuation_math_id };
        } else |err| {
            if (err != error.TrustedFontIdentityMismatch) return err;
        }
        return .{ .face = try Face.parse(bytes, punctuation_symbols_sha), .id = punctuation_symbols_id };
    }

    fn supports(self: RegisteredPunctuation, cp: u21) bool {
        // Symbols 2 has only mark/mkmk GPOS and ccmp ligatures. Admit
        // this audited odd-scalar bracket family, with no applicable
        // lookup for a lone glyph in an isolated default LTR face run.
        return self.id == punctuation_math_id or (cp >= 0x2769 and cp <= 0x2775 and cp & 1 == 1);
    }
};
const punctuation_math_sha = "8242bd1e55368b27e32455260754cf9aa58f3ad7ea80664b66c21f1b09910d6c";

pub const Face = struct {
    metrics: metrics.Font,
    outlines: outline.OutlineFont,

    fn parse(bytes: []const u8, expected: []const u8) !Face {
        var raw: [32]u8 = undefined;
        Sha256.hash(bytes, &raw, .{});
        const digest = std.fmt.bytesToHex(raw, .lower);
        if (!std.mem.eql(u8, &digest, expected)) return error.TrustedFontIdentityMismatch;
        const font = try metrics.Font.parse(bytes);
        if (font.ascent <= 0 or font.descent > 0 or font.line_gap < 0)
            return error.UnsupportedFaceMetrics;
        return .{ .metrics = font, .outlines = try outline.OutlineFont.parse(bytes) };
    }

    pub fn glyph(self: *const Face, byte: u8) !u16 {
        return self.metrics.glyphForCodepoint(byte) orelse error.MissingTrustedGlyph;
    }
};

pub const max_latin_clusters = 256;
pub const LatinPlacement = struct {
    byte_start: usize,
    byte_end: usize,
    scalar: u21,
    glyph_id: u16,
    /// Natural hmtx origins/advances before CSS size scaling.
    pen_x: u32,
    advance: u16,
    /// Cumulative origin scaled to 1/64 CSS px; rounding does not drift.
    x_64: u32,
    advance_64: u32,
    has_ink: bool,
};
pub const LatinRun = struct {
    face_id: u32,
    units_per_em: u16,
    ascent_64: u32,
    descent_64: u32,
    normal_line_height: u32,
    total_advance_64: u32,
    placements: []const LatinPlacement,
};
pub const LatinResolution = union(enum) {
    run: LatinRun,
    rejected: latin.Rejection,
    unsupported_face,
    unsupported_punctuation_pair,
    unsupported_outline: struct { byte_start: usize, byte_end: usize, glyph_id: u16, reason: outline.OutlineError },
};

pub const FontSet = struct {
    regular: Face,
    bold: ?Face,
    ahem: ?Face = null,
    punctuation_fallback: ?RegisteredPunctuation = null,

    pub fn init(regular: []const u8, bold: ?[]const u8) !FontSet {
        return initWithAhem(regular, bold, null);
    }

    /// All supplied byte slices are host-owned and must remain valid until
    /// the snapshot has committed. Ahem is opt-in and never a default face.
    pub fn initWithAhem(regular: []const u8, bold: ?[]const u8, ahem: ?[]const u8) !FontSet {
        return initWithFallback(regular, bold, ahem, null);
    }

    pub fn initWithFallback(regular: []const u8, bold: ?[]const u8, ahem: ?[]const u8, punctuation_fallback: ?[]const u8) !FontSet {
        return .{
            .regular = try Face.parse(regular, regular_sha),
            .bold = if (bold) |b| try Face.parse(b, bold_sha) else null,
            .ahem = if (ahem) |a| try Face.parse(a, ahem_sha) else null,
            .punctuation_fallback = if (punctuation_fallback) |f| try RegisteredPunctuation.parse(f) else null,
        };
    }

    pub fn faceAt(self: *const FontSet, id: u32) ?*const Face {
        return switch (id) {
            1 => &self.regular,
            2 => if (self.bold) |*b| b else null,
            ahem_face_id => if (self.ahem) |*a| a else null,
            punctuation_math_id, punctuation_symbols_id => if (self.punctuation_fallback) |*f| (if (f.id == id) &f.face else null) else null,
            else => null,
        };
    }

    /// Strict direct-mapped adapter. Only the explicit Latin request uses
    /// non-ASCII placements in the trusted page provider.
    /// Text is validated before touching caller output; no shaping, kerning,
    /// font substitution, synthesis, normalization, or fallback to .notdef.
    pub fn resolveLatinRun(self: *const FontSet, req: intake.FontRequest, out: []LatinPlacement) LatinResolution {
        if (!std.math.isFinite(req.font_px) or req.font_px < 8 or req.font_px > 96)
            return .unsupported_face;
        const id = registeredFace(req, self.bold != null, self.ahem != null) orelse return .unsupported_face;
        const face = self.faceAt(id) orelse unreachable;
        var raw: [max_latin_clusters]latin.Cluster = undefined;
        const clusters = switch (latin.inspectWithPunctuation(req.text, face.metrics, &raw, req.punctuation)) {
            .rejected => |reject| return .{ .rejected = reject },
            .run => |run| run,
        };
        if (req.punctuation) |admit| {
            if (clusters.clusters.len > 1) for (clusters.clusters[0 .. clusters.clusters.len - 1], clusters.clusters[1..]) |left, right| {
                if (admit(left.scalar) or admit(right.scalar)) {
                    if (@import("kern_guard.zig").rejects(id, left.glyph, right.glyph)) return .unsupported_punctuation_pair;
                }
            };
        }
        if (clusters.clusters.len > out.len) return .{ .rejected = .{
            .reason = .output_capacity,
            .byte_start = 0,
            .byte_end = req.text.len,
        } };
        var ink: [max_latin_clusters]bool = undefined;
        var scratch: [4096]Segment = undefined;
        for (clusters.clusters, 0..) |cluster, i| {
            const segments = face.outlines.glyphSegments(cluster.glyph, &scratch) catch |err|
                return .{ .unsupported_outline = .{
                    .byte_start = cluster.byte_start,
                    .byte_end = cluster.byte_end,
                    .glyph_id = cluster.glyph,
                    .reason = err,
                } };
            ink[i] = segments.len != 0;
        }
        const scale = req.font_px / @as(f64, @floatFromInt(face.metrics.units_per_em));
        const asc = @as(f64, @floatFromInt(face.metrics.ascent)) * scale;
        const desc = @as(f64, @floatFromInt(-@as(i32, face.metrics.descent))) * scale;
        const leading = @as(f64, @floatFromInt(face.metrics.line_gap)) * scale;
        for (clusters.clusters, 0..) |cluster, i| {
            const curr = fixed(scale * @as(f64, @floatFromInt(cluster.pen_x)));
            const next = fixed(scale * @as(f64, @floatFromInt(cluster.pen_x + cluster.advance)));
            out[i] = .{
                .byte_start = cluster.byte_start,
                .byte_end = cluster.byte_end,
                .scalar = cluster.scalar,
                .glyph_id = cluster.glyph,
                .pen_x = cluster.pen_x,
                .advance = cluster.advance,
                .x_64 = curr,
                .advance_64 = next - curr,
                .has_ink = ink[i],
            };
        }
        return .{ .run = .{
            .face_id = id,
            .units_per_em = face.metrics.units_per_em,
            .ascent_64 = fixed(asc),
            .descent_64 = fixed(desc),
            .normal_line_height = @intFromFloat(@ceil(asc + desc + leading)),
            .total_advance_64 = fixed(scale * @as(f64, @floatFromInt(clusters.advance))),
            .placements = out[0..clusters.clusters.len],
        } };
    }

    pub fn provider(self: *const FontSet) intake.TextMetricsProvider {
        return .{ .ctx = self, .resolve = resolve, .punctuation_fallback = self.punctuation_fallback != null };
    }

    /// Scoped to an explicit-line-height regular-weight LTR punctuation
    /// run. Its strut is already populated from pinned Noto Sans. Each
    /// missing scalar must be available in explicitly registered Noto Sans
    /// Math, in its own isolated one-glyph fallback run. This pinned fallback
    /// has mark/mkmk GPOS but no pair positioning; combining marks are excluded.
    /// Its alternate, full-width and RTL substitutions are not active here.
    fn resolvePunctuationFallback(self: *const FontSet, req: intake.FontRequest, primary: *const Face, out: *intake.FaceMetrics) bool {
        const registered = if (self.punctuation_fallback) |*f| f else return false;
        const fallback = &registered.face;
        const allowed = req.punctuation orelse return false;
        if (!req.allow_punctuation_fallback or out.face_id != 1 or req.weight != 400) return false;
        const Prior = struct { id: u32, glyph: u16, punctuation: bool };
        var prior: ?Prior = null;
        var saw_fallback = false;
        var cursor: usize = 0;
        var outline_scratch: [4096]Segment = undefined;
        while (cursor < req.text.len) {
            const len = std.unicode.utf8ByteSequenceLength(req.text[cursor]) catch return false;
            if (len > req.text.len - cursor) return false;
            const cp = std.unicode.utf8Decode(req.text[cursor..][0..len]) catch return false;
            const is_punct = cp > 0x7f and allowed(cp);
            if (!(cp >= ' ' and cp <= '~') and !is_punct) return false;
            const primary_glyph = primary.metrics.glyphForCodepoint(cp);
            const uses_fallback = primary_glyph == null or primary_glyph.? == 0;
            if (uses_fallback and (!is_punct or !registered.supports(cp))) return false;
            const face = if (uses_fallback) fallback else primary;
            const face_id = if (uses_fallback) registered.id else out.face_id;
            const glyph = if (uses_fallback) (face.metrics.glyphForCodepoint(cp) orelse return false) else primary_glyph.?;
            if (glyph == 0) return false;
            const advance = face.metrics.advanceForGlyph(glyph) orelse return false;
            if (advance == 0) return false;
            if (prior) |prev| {
                // Multi-glyph fallback shaping not attested. Known positioning
                // in an adjacent pair that stays in the primary face also
                // remains a refusal.
                if (uses_fallback and prev.id == face_id) return false;
                if (!uses_fallback and prev.id == face_id and (prev.punctuation or is_punct) and
                    @import("kern_guard.zig").rejects(face_id, prev.glyph, glyph)) return false;
            }
            if (uses_fallback and (face.outlines.glyphSegments(glyph, &outline_scratch) catch return false).len == 0) return false;
            if (len > 1) {
                if (out.unicode_count == out.unicode.len) return false;
                const scale = req.font_px / @as(f64, @floatFromInt(face.metrics.units_per_em));
                out.unicode[out.unicode_count] = .{
                    .byte_start = cursor,
                    .byte_len = len,
                    .glyph_id = glyph,
                    .advance_64 = fixed(scale * @as(f64, @floatFromInt(advance))),
                    .fallback_face_id = if (uses_fallback) face_id else null,
                };
                out.unicode_count += 1;
            }
            saw_fallback = saw_fallback or uses_fallback;
            prior = .{ .id = face_id, .glyph = glyph, .punctuation = is_punct };
            cursor += len;
        }
        return saw_fallback;
    }

    /// SHA-pinned Ahem has no GPOS/GSUB. Accept a missing mark only
    /// if an actual canonically equivalent precomposed glyph exists.
    /// Selection and labels still refer to the immutable input bytes.
    fn bindAhemCanonicalPairs(face: *const Face, req: intake.FontRequest, out: *intake.FaceMetrics) bool {
        const pairs = @import("canonical_ahem_pairs.zig");
        const scale = req.font_px / @as(f64, @floatFromInt(face.metrics.units_per_em));
        var resolved = out.*;
        var saw_pair = false;
        var cursor: usize = 0;
        var scalars: usize = 0;
        var outline_scratch: [4096]Segment = undefined;
        while (cursor < req.text.len) {
            scalars += 1;
            if (scalars > max_latin_clusters) return false;
            const len = std.unicode.utf8ByteSequenceLength(req.text[cursor]) catch return false;
            if (len > req.text.len - cursor) return false;
            var cp = std.unicode.utf8Decode(req.text[cursor..][0..len]) catch return false;
            var width: u8 = len;
            var source: @FieldType(intake.UnicodeGlyph, "source") = .scalar;
            if (cp < 128 and std.ascii.isAlphabetic(@intCast(cp)) and cursor + 1 < req.text.len and req.text[cursor + 1] >= 0x80) {
                const mark_len = std.unicode.utf8ByteSequenceLength(req.text[cursor + 1]) catch return false;
                if (mark_len > req.text.len - cursor - 1) return false;
                const mark = std.unicode.utf8Decode(req.text[cursor + 1 ..][0..mark_len]) catch return false;
                if (pairs.lookup(cp, mark)) |composed| {
                    if (face.metrics.glyphForCodepoint(mark) != null or face.metrics.glyphForCodepoint(cp) == null) return false;
                    cp = composed;
                    width += mark_len;
                    source = .ascii_base_mark_pair;
                    saw_pair = true;
                }
            }
            if (source == .scalar and !latin.isDirectScalar(cp)) return false;
            const id = face.metrics.glyphForCodepoint(cp) orelse return false;
            const advance = face.metrics.advanceForGlyph(id) orelse return false;
            if (advance == 0) return false;
            if (width > 1) {
                if (resolved.unicode_count == resolved.unicode.len) return false;
                _ = face.outlines.glyphSegments(id, &outline_scratch) catch return false;
                resolved.unicode[resolved.unicode_count] = .{
                    .byte_start = cursor,
                    .byte_len = width,
                    .glyph_id = id,
                    .advance_64 = fixed(scale * @as(f64, @floatFromInt(advance))),
                    .source = source,
                };
                resolved.unicode_count += 1;
            }
            cursor += width;
        }
        if (!saw_pair) return false;
        out.* = resolved;
        return true;
    }

    fn resolve(ctx: *const anyopaque, req: intake.FontRequest) ?intake.FaceMetrics {
        const self: *const FontSet = @ptrCast(@alignCast(ctx));
        if (!std.math.isFinite(req.font_px) or req.font_px < 8 or req.font_px > 96) return null;
        // FontSet only authorizes these supplied identities. Weight matching
        // must not manufacture a Medium face or rewrite the computed weight.
        const id = registeredFace(req, self.bold != null, self.ahem != null) orelse return null;
        const face = self.faceAt(id) orelse unreachable;

        const font = face.metrics;
        // Advance-only lane, no cross-scalar substitution or pair shaping.
        // Do not fall back to .notdef or a legacy prototype glyph.
        if (!req.allow_latin) for (req.text) |c| {
            if (c < 0x20 or c > 0x7e or font.glyphForCodepoint(c) == null) return null;
        };
        const scale = req.font_px / @as(f64, @floatFromInt(font.units_per_em));
        const asc = @as(f64, @floatFromInt(font.ascent)) * scale;
        const desc = @as(f64, @floatFromInt(-@as(i32, font.descent))) * scale;
        const leading = @as(f64, @floatFromInt(font.line_gap)) * scale;
        var out: intake.FaceMetrics = .{
            .face_id = id,
            .ascent_64 = fixed(asc),
            .descent_64 = fixed(desc),
            .normal_line_height = @intFromFloat(@ceil(asc + desc + leading)),
            .x_height_64 = if (font.x_height) |metric| fixed(@as(f64, @floatFromInt(metric)) * scale) else null,
            .advances_64 = @splat(0),
        };
        if (id == ahem_face_id) {
            // The SHA-pinned Ahem's ASCII alphanumerics fill their exact
            // advance/ascent/descent cell; a space contributes no ink.
            out.tight_cell_ink = for (req.text) |c| {
                if (c != ' ' and !std.ascii.isAlphanumeric(c)) break false;
            } else true;
        }
        for (&out.advances_64, 0..) |*slot, offset| {
            const c: u8 = @intCast(0x20 + offset);
            if (font.advanceForCodepoint(c)) |advance|
                slot.* = fixed(scale * @as(f64, @floatFromInt(advance)));
        }
        if (req.allow_latin) {
            if (id == ahem_face_id and bindAhemCanonicalPairs(face, req, &out)) return out;
            var storage: [max_latin_clusters]LatinPlacement = undefined;
            const run = switch (self.resolveLatinRun(req, &storage)) {
                .run => |bound| bound,
                .rejected => |why| if (why.reason == .missing_glyph and self.resolvePunctuationFallback(req, face, &out))
                    return out
                else
                    return null,
                else => return null,
            };
            for (run.placements) |glyph| {
                if (glyph.byte_end == glyph.byte_start + 1) continue;
                if (out.unicode_count >= out.unicode.len) return null;
                out.unicode[out.unicode_count] = .{
                    .byte_start = glyph.byte_start,
                    .byte_len = @intCast(glyph.byte_end - glyph.byte_start),
                    .glyph_id = glyph.glyph_id,
                    .advance_64 = fixed(scale * @as(f64, @floatFromInt(glyph.advance))),
                };
                out.unicode_count += 1;
            }
        }
        return out;
    }
};

fn registeredWeight(weight: f64, has_bold: bool) ?u32 {
    // Without Bold, heavier requests may require browser synthesis. This
    // advance-only lane has not certified font-synthesis or an equivalent
    // synthetic outline, so it must conservatively refuse those requests.
    if (!has_bold and weight > 500) return null;
    const real = [_]weight_match.Candidate{ .{ .id = 1, .weight = 400 }, .{ .id = 2, .weight = 700 } };
    const choice = weight_match.select(weight, real[0..if (has_bold) @as(usize, 2) else 1]) orelse return null;
    return choice.id;
}

test "register only real static faces and refuse a required unimplemented synthesis" {
    try std.testing.expectEqual(@as(?u32, 1), registeredWeight(500, false));
    try std.testing.expectEqual(@as(?u32, 1), registeredWeight(500, true));
    try std.testing.expectEqual(@as(?u32, 2), registeredWeight(500.125, true));
    try std.testing.expectEqual(@as(?u32, 2), registeredWeight(700, true));
    try std.testing.expectEqual(null, registeredWeight(500.125, false));
    try std.testing.expectEqual(null, registeredWeight(700, false));
}

fn fixed(px: f64) u32 {
    return @intFromFloat(@round(px * 64));
}

fn registeredFace(req: intake.FontRequest, has_bold: bool, has_ahem: bool) ?u32 {
    // Explicitly chosen mapping for this host profile only; not an OS lookup.
    if (req.family) |stack| {
        if (stack.isDefault()) return registeredWeight(req.weight, has_bold);
        var earlier_unbound = false;
        var i: usize = 0;
        while (stack.at(i)) |family| : (i += 1) {
            switch (family) {
                .name => |name| {
                    if (std.ascii.eqlIgnoreCase(name, "Noto Sans"))
                        return registeredWeight(req.weight, has_bold);
                    if (std.ascii.eqlIgnoreCase(name, "Ahem")) {
                        // Do not silently substitute another face for a named
                        // Ahem request, and do not skip a potentially usable
                        // earlier family to get to Ahem.
                        if (!req.allow_ahem or !has_ahem or earlier_unbound or registeredWeight(req.weight, false) == null)
                            return null;
                        return ahem_face_id;
                    }
                },
                .generic => |g| switch (g) {
                    .system_ui, .sans_serif, .ui_sans_serif => return registeredWeight(req.weight, has_bold),
                    else => {},
                },
            }
            earlier_unbound = true;
        }
        return null;
    }
    return registeredWeight(req.weight, has_bold);
}
