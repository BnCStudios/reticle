//! Validate one ordinary horizontal, unbroken, authentic positioned run.
//! This leaf measures no font itself and owns no fallback, admission, CSS
//! selection, generated text, fitting algorithm or raster. Read-only proof
//! shared by native owners of already settled one-line apertures.
const std = @import("std");
const font = @import("browser_font_contract.zig");
const layout = @import("layout");
const latin = @import("latin_runs.zig");

pub const Error = error{UnprovedOrdinaryOutlineRun};
const hold = error.UnprovedOrdinaryOutlineRun;
pub const max_bytes = 128;

pub const Lane = enum { positioned_ascii, captured_latin };
pub const WidthProof = struct {
    /// Must be selected by the caller's existing authentic face roster.
    /// A callback cannot approve its own returned face ID for this run.
    exact_used_face: u32,
    line_box_64: u32,
    content_inline_64: u32,
    /// Only permit the same genuine 16px face’s ordinary strut marker.
    /// The caller still needs the exact used-face and ordinary CSS line proof.
    allow_authentic_ordinary_strut: bool = false,
};

pub const Verified = struct {
    /// Borrowed settled source bytes, not a reconstructed substitute.
    source: []const u8,
    width_64: u32,
    /// Only ordinary alphabetic strut. Profile-specific baseline paths
    /// must use their own qualified calibration and are rejected here.
    strut_64: [2]i32,
    ink: font.OutlineRunInk,
    face: font.FaceMetrics,
    positions: union(Lane) {
        positioned_ascii: [max_bytes]font.PositionedAsciiGlyph,
        captured_latin: struct { items: [max_bytes]font.CapturedGlyphCluster, count: u16 },
    },

    /// This is the actual outward outline hull, not the advance rectangle,
    /// a clipping decision, or a promise of equal browser rasterization.
    pub fn inkAt(self: *const Verified, initial_pen_64: i64, baseline_64: i64) Error![4]i64 {
        return .{
            std.math.add(i64, initial_pen_64, self.ink.left_64) catch return hold,
            std.math.add(i64, baseline_64, self.ink.top_64) catch return hold,
            std.math.add(i64, initial_pen_64, self.ink.right_64) catch return hold,
            std.math.add(i64, baseline_64, self.ink.bottom_64) catch return hold,
        };
    }
};

pub fn position(provider: font.TextMetricsProvider, request: font.FontRequest, lane: Lane, evidence: WidthProof) Error!Verified {
    const source = request.text;
    if (source.len == 0 or source.len > max_bytes or evidence.exact_used_face == 0 or
        evidence.line_box_64 == 0 or evidence.line_box_64 > layout.max_metric * 64 or
        evidence.content_inline_64 == 0 or evidence.content_inline_64 > layout.max_viewport_axis * 64 or
        !std.math.isFinite(request.font_px) or request.font_px <= 0 or request.font_px > layout.max_metric or
        !std.math.isFinite(request.letter_spacing_px) or request.allow_ahem or
        request.allow_punctuation_fallback or request.punctuation != null or source[0] == ' ' or
        source[source.len - 1] == ' ' or std.mem.indexOf(u8, source, "  ") != null)
        return hold;

    // Request complete positioned geometry but no unrelated backend mode.
    // Other measurement flags need a separate and explicit proof consumer.
    var req = request;
    req.measure_outline_run_ink = true;
    req.measure_clip_ink = false;
    req.measure_positioned_inline_ink = false;
    req.measure_nominal_vertical_ink = false;
    var result: Verified = undefined;
    var width: u32 = 0;
    switch (lane) {
        .positioned_ascii => {
            for (source) |byte| if (byte < ' ' or byte > '~') return hold;
            const shape = provider.position_ascii orelse return hold;
            result.positions = .{ .positioned_ascii = @splat(.{ .layout_advance_64 = 0, .draw_pen_65536 = 0 }) };
            const slots = result.positions.positioned_ascii[0..source.len];
            result.face = shape(provider.ctx, req, slots) orelse return hold;
            for (slots, source) |slot, byte| {
                // Either original scalar is backed by hmtx or the certified
                // shaper supplied an explicit substituted glyph in that face.
                if (slot.substitute_glyph == 0 and result.face.advance(byte) == 0) return hold;
                width = try accumulate(width, slot.layout_advance_64, slot.draw_pen_65536, evidence.content_inline_64);
            }
        },
        .captured_latin => {
            // A caller has already proved used whitespace/bidi and that
            // this is a single unbroken run. Reject controls independently.
            const utf8 = std.unicode.Utf8View.init(source) catch return hold;
            var it = utf8.iterator();
            while (it.nextCodepoint()) |cp| if (!latin.isDirectScalar(cp)) return hold;
            const shape = provider.position_captured_latin_clusters orelse return hold;
            result.positions = .{ .captured_latin = .{
                .items = @splat(.{ .byte_start = 0, .byte_len = 0, .glyph_id = 0, .layout_advance_64 = 0, .draw_pen_65536 = 0 }),
                .count = 0,
            } };
            const run = shape(provider.ctx, req, &result.positions.captured_latin.items) orelse return hold;
            if (run.cluster_count == 0 or run.cluster_count > source.len) return hold;
            result.face = run.face;
            result.positions.captured_latin.count = run.cluster_count;
            var at: usize = 0;
            for (result.positions.captured_latin.items[0..run.cluster_count]) |slot| {
                if (slot.byte_start != at or slot.byte_len == 0 or slot.byte_len > source.len - at or slot.glyph_id == 0) return hold;
                const bytes = source[at..][0..slot.byte_len];
                if (!std.unicode.utf8ValidateSlice(bytes)) return hold;
                // Match the current provider's explicit homogeneous ASCII
                // letter-ligature proof; never fold arbitrary DOM scalars.
                if ((std.unicode.utf8ByteSequenceLength(bytes[0]) catch return hold) != bytes.len) {
                    if (bytes.len < 2 or bytes.len > 4) return hold;
                    for (bytes) |b| if (!std.ascii.isAlphabetic(b)) return hold;
                }
                at += bytes.len;
                width = try accumulate(width, slot.layout_advance_64, slot.draw_pen_65536, evidence.content_inline_64);
            }
            if (at != source.len or width != run.width_64) return hold;
        },
    }
    if (result.face.face_id != evidence.exact_used_face or result.face.unicode_count > result.face.unicode.len or
        result.face.pinned_capture_integral_baseline) return hold;
    switch (result.face.capture_inline_band_role) {
        .none => {},
        .strut => if (!evidence.allow_authentic_ordinary_strut or req.font_px != 16) return hold,
        else => return hold,
    }
    const ink = result.face.measured_outline_run_ink orelse return hold;
    // Negative bearings and descenders are genuine; never clamp them to
    // the line rectangle. Bound only absurd input before caller addition.
    const outer: i32 = layout.max_viewport_axis * 64;
    if (ink.left_64 >= ink.right_64 or ink.top_64 >= ink.bottom_64 or
        ink.left_64 < -outer or ink.top_64 < -outer or ink.right_64 > outer or ink.bottom_64 > outer)
        return hold;
    const metrics: layout.TextMetrics = .{
        .face = result.face,
        .font_px = req.font_px,
        .line_height = layout.ceilPx(evidence.line_box_64),
        .line_height_64 = evidence.line_box_64,
    };
    result.strut_64 = metrics.strutExtents() orelse return hold;
    result.source = source;
    result.ink = ink;
    result.width_64 = width;
    return result;
}

fn accumulate(total: u32, advance: u32, pen: u32, limit: u32) Error!u32 {
    // Proven native runs align floor(Q16 pen) to the incoming px64
    // caret. Preserve the original Q16 pen for downstream paint.
    if (advance == 0 or pen / 1024 != total) return hold;
    const next = std.math.add(u32, total, advance) catch return hold;
    return if (next > limit) hold else next;
}

const Fixture = struct {
    with_ink: bool = true,
    wrong_pen: bool = false,
    calibrated: bool = false,
    role: @FieldType(font.FaceMetrics, "capture_inline_band_role") = .none,
    bad_span: bool = false,
    fn miss(_: *const anyopaque, _: font.FontRequest) ?font.FaceMetrics {
        return null;
    }
    fn place(raw: *const anyopaque, req: font.FontRequest, out: []font.PositionedAsciiGlyph) ?font.FaceMetrics {
        const self: *const Fixture = @ptrCast(@alignCast(raw));
        if (!req.measure_outline_run_ink or out.len != 2) return null;
        out[0] = .{ .layout_advance_64 = 448, .draw_pen_65536 = 0 };
        out[1] = .{ .layout_advance_64 = 576, .draw_pen_65536 = if (self.wrong_pen) 0 else 448 * 1024 + 17 };
        return .{
            .face_id = 9,
            .ascent_64 = 768,
            .descent_64 = 256,
            .normal_line_height = 16,
            .measured_outline_run_ink = if (self.with_ink) .{ .left_64 = -4, .top_64 = -700, .right_64 = 981, .bottom_64 = 100 } else null,
            .pinned_capture_integral_baseline = self.calibrated,
            .capture_inline_band_role = self.role,
            .advances_64 = @splat(360),
        };
    }
    fn capture(raw: *const anyopaque, req: font.FontRequest, out: []font.CapturedGlyphCluster) ?font.CapturedLatinRun {
        const self: *const Fixture = @ptrCast(@alignCast(raw));
        if (!std.mem.eql(u8, req.text, "fié") or out.len < 2) return null;
        var numeric: [2]font.PositionedAsciiGlyph = undefined;
        const face = place(raw, req, &numeric) orelse return null;
        out[0] = .{ .byte_start = 0, .byte_len = 2, .glyph_id = 10, .layout_advance_64 = numeric[0].layout_advance_64, .draw_pen_65536 = numeric[0].draw_pen_65536 };
        out[1] = .{ .byte_start = if (self.bad_span) 3 else 2, .byte_len = 2, .glyph_id = 11, .layout_advance_64 = numeric[1].layout_advance_64, .draw_pen_65536 = numeric[1].draw_pen_65536 };
        return .{ .cluster_count = 2, .width_64 = 1024, .face = face };
    }
};

test "captured placement retains a true Latin ligature and scalar instead of splitting or recoding" {
    var f: Fixture = .{};
    const p: font.TextMetricsProvider = .{ .ctx = &f, .resolve = Fixture.miss, .position_captured_latin_clusters = Fixture.capture };
    const req: font.FontRequest = .{ .family = null, .font_px = 16, .text = "fié" };
    const proof: WidthProof = .{ .exact_used_face = 9, .line_box_64 = 1216, .content_inline_64 = 1024 };
    const run = try position(p, req, .captured_latin, proof);
    try std.testing.expectEqualStrings("fié", run.source);
    try std.testing.expectEqual(@as(u16, 2), run.positions.captured_latin.count);
    try std.testing.expectEqual(@as(u16, 11), run.positions.captured_latin.items[1].glyph_id);
    f.bad_span = true;
    try std.testing.expectError(hold, position(p, req, .captured_latin, proof));
}

test "separates authentic provider width, q16 pen, outline hull and ordinary native strut" {
    const f: Fixture = .{};
    const p: font.TextMetricsProvider = .{ .ctx = &f, .resolve = Fixture.miss, .position_ascii = Fixture.place };
    const req: font.FontRequest = .{ .family = null, .font_px = 16, .text = "Ag" };
    const run = try position(p, req, .positioned_ascii, .{ .exact_used_face = 9, .line_box_64 = 1216, .content_inline_64 = 1024 });
    try std.testing.expectEqual(@as(u32, 1024), run.width_64);
    try std.testing.expectEqual(@as(u32, 448 * 1024 + 17), run.positions.positioned_ascii[1].draw_pen_65536);
    try std.testing.expectEqual([2]i32{ 864, 352 }, run.strut_64);
    try std.testing.expectEqual([4]i64{ 60, 164, 1045, 964 }, try run.inkAt(64, 864));
    try std.testing.expectError(hold, run.inkAt(std.math.minInt(i64), 0));
}

test "no fabricated ink, wrong face, pen gap, synthetic calibration, fit, or lane substitution" {
    var f: Fixture = .{};
    const p: font.TextMetricsProvider = .{ .ctx = &f, .resolve = Fixture.miss, .position_ascii = Fixture.place };
    const req: font.FontRequest = .{ .family = null, .font_px = 16, .text = "Ag" };
    var proof: WidthProof = .{ .exact_used_face = 8, .line_box_64 = 1216, .content_inline_64 = 1024 };
    try std.testing.expectError(hold, position(p, req, .positioned_ascii, proof));
    proof.exact_used_face = 9;
    try std.testing.expectError(hold, position(p, req, .captured_latin, proof));
    proof.content_inline_64 -= 1;
    try std.testing.expectError(hold, position(p, req, .positioned_ascii, proof));
    proof.content_inline_64 += 1;
    f.wrong_pen = true;
    try std.testing.expectError(hold, position(p, req, .positioned_ascii, proof));
    f.wrong_pen = false;
    f.with_ink = false;
    try std.testing.expectError(hold, position(p, req, .positioned_ascii, proof));
    f.with_ink = true;
    f.calibrated = true;
    try std.testing.expectError(hold, position(p, req, .positioned_ascii, proof));
    f.calibrated = false;
    f.role = .strut;
    try std.testing.expectError(hold, position(p, req, .positioned_ascii, proof));
    proof.allow_authentic_ordinary_strut = true;
    const valid = try position(p, req, .positioned_ascii, proof);
    try std.testing.expectEqual([2]i32{ 864, 352 }, valid.strut_64);
    f.role = .strut_24_regular_for_500;
    try std.testing.expectError(hold, position(p, req, .positioned_ascii, proof));
}
