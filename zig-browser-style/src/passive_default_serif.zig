//! Exact upright Latin/ASCII run for the opted-in passive default stock
//! font. A relay owns the font bytes, CSS selection and actual line scope.
//! This adapter cannot select a CSS family or authorize an overflow hit.
const std = @import("std");
const contract = @import("browser_font_contract");
const native = @import("capture_font_registry.zig");
const identity = @import("sfnt_ascii_identity.zig");
const pairs = @import("sfnt_pair_position.zig");

pub const max_run: usize = 256;
pub const pin = "9caef765d2e891c10dd73658894f01e660fe0c1c83e0bda7d6edf561d8f623d4";
pub const Lease = struct {
    face: native.StaticFace,
    bytes: []const u8,
};

pub fn cssDefault(request: contract.FontRequest) bool {
    return if (request.family) |family| family.isDefault() else true;
}

/// One independently source-checked shaped run. Cumulative prefixes
/// floor only when exported to layout, final advance ceils once, and the
/// SVG uses the actual separately representable rational glyph pen.
pub fn measure(lease: *const Lease, face_id: u32, req: contract.FontRequest, output: []contract.PositionedAsciiGlyph) ?contract.FaceMetrics {
    const text = req.text;
    if (!cssDefault(req) or !std.math.isFinite(req.font_px) or req.font_px < 8 or req.font_px > 96 or
        req.font_px != @floor(req.font_px) or req.weight != 400 or !req.features.isNormal() or req.ligatures != .normal or
        req.letter_spacing_px != 0 or req.synthesis != null or req.allow_ahem or
        req.allow_latin or req.allow_punctuation_fallback or req.punctuation != null or req.measure_clip_ink or
        req.measure_outline_run_ink or req.measure_positioned_inline_ink or req.measure_nominal_vertical_ink or
        text.len == 0 or text.len > max_run or text.len != output.len)
        return null;
    const view = &lease.face;
    var glyphs: [max_run]u16 = undefined;
    var alpha = false;
    for (text, glyphs[0..text.len]) |c, *glyph| {
        if (c < ' ' or c > '~') return null;
        glyph.* = view.glyph(c) catch return null;
        alpha = alpha or std.ascii.isAlphabetic(c);
    }
    const run = glyphs[0..text.len];
    identity.verifyPinnedStockUnsubstitutedIdentity(lease.bytes, run, &.{}, false) catch return null;
    const latin = pairs.PairTable.fromPinnedStockMarkFree(lease.bytes, run) catch return null;
    const common = if (alpha) null else pairs.PairTable.fromDefaultScriptForRun(lease.bytes, run) catch return null;
    const size: i64 = @intFromFloat(req.font_px);
    const em: i64 = view.metrics.units_per_em;
    const a = @divFloor(size * view.metrics.ascent + @divFloor(em, 2), em);
    const d = @divFloor(-size * view.metrics.descent + @divFloor(em, 2), em);
    const g = @divFloor(size * view.metrics.line_gap + @divFloor(em, 2), em);
    if (a <= 0 or d < 0 or g < 0) return null;
    var result: contract.FaceMetrics = .{
        .face_id = face_id,
        .ascent_64 = @intCast(a * 64),
        .descent_64 = @intCast(d * 64),
        .normal_line_height = @intCast(a + d + g),
        .advances_64 = @splat(0),
    };
    var scratch: [max_run]contract.PositionedAsciiGlyph = undefined;
    var design: i64 = 0;
    var above: i64 = 0;
    var below: i64 = 0;
    var right: i64 = 0;
    for (run, text, scratch[0..run.len], 0..) |glyph, byte, *slot, i| {
        const advance = view.metrics.advanceForGlyph(glyph) orelse return null;
        if (advance == 0) return null;
        const delta = if (i + 1 == run.len) 0 else latin.adjustment(glyph, run[i + 1]) catch return null;
        if (common) |neutral| if (i + 1 != run.len and delta != (neutral.adjustment(glyph, run[i + 1]) catch return null))
            return null;
        if (@as(i64, advance) + delta <= 0) return null;
        const prefix = @divFloor(design * size * 64, em);
        const draw = design * size * 65536;
        if (@mod(draw, em) != 0) return null;
        const pen = std.math.cast(u32, @divExact(draw, em)) orelse return null;
        if ((view.outlines.designBounds(glyph) catch return null)) |ink| {
            if (design + ink.x_min < 0) return null;
            right = @max(right, -@divFloor(-size * (design + ink.x_max) * 64, em));
            above = @max(above, -@divFloor(-size * ink.y_max * 64, em));
            below = @max(below, -@divFloor(size * ink.y_min * 64, em));
        } else if (byte != ' ') return null;
        design += @as(i64, advance) + delta;
        const edge = if (i + 1 == run.len) -@divFloor(-design * size * 64, em) else @divFloor(design * size * 64, em);
        if (edge <= prefix) return null;
        slot.* = .{ .layout_advance_64 = @intCast(edge - prefix), .draw_pen_65536 = pen };
        result.advances_64[byte - ' '] = @intCast(-@divFloor(-size * advance * 64, em));
    }
    result.positioned_inline_ink = .{ .above = @intCast(above), .below = @intCast(below), .right = @intCast(right) };
    @memcpy(output, scratch[0..run.len]);
    return result;
}
