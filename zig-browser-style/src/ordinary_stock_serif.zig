//! Historical Linux Chromium's ordinary UA Times New Roman selection,
//! bound to the two exact installed Liberation Serif identities. This is
//! not the one-link lease. No CSS request can enroll font paths, choose a
//! different family, synthesize weight, or borrow a substitute glyph.
const std = @import("std");
const contract = @import("browser_font_contract");
const sfnt = @import("capture_font_registry.zig");
const identity = @import("sfnt_ascii_identity.zig");
const pairs = @import("sfnt_pair_position.zig");
const advance_kernel = @import("ascii_advance_run.zig");

pub const regular_sha = "9caef765d2e891c10dd73658894f01e660fe0c1c83e0bda7d6edf561d8f623d4";
pub const bold_sha = "443a4dbd694b6e4689925947b456e0532e10b19c90fa32eb39ea6c2cd9db9ebd";
const cap = advance_kernel.limit;
const size: i64 = 16;
const units: i64 = 2048;

pub fn faceId(req: contract.FontRequest) ?u32 {
    if (req.family != null and !req.family.?.isDefault()) return null;
    if (req.font_px != 16.0 or !req.features.isNormal() or req.ligatures != .normal or req.synthesis != null or
        req.allow_latin or req.allow_ahem or req.allow_punctuation_fallback or req.punctuation != null or
        req.letter_spacing_px != 0 or req.measure_clip_ink or req.measure_outline_run_ink)
        return null;
    return if (req.weight == 400) 1 else if (req.weight == 700) 2 else null;
}

fn strut(face: *const sfnt.StaticFace, id: u32) ?contract.FaceMetrics {
    const m = face.metrics;
    if (m.units_per_em != units) return null;
    const a = @divFloor(size * m.ascent + units / 2, units);
    const d = @divFloor(-size * m.descent + units / 2, units);
    const g = @divFloor(size * m.line_gap + units / 2, units);
    if (a <= 0 or d < 0 or g < 0) return null;
    return .{
        .face_id = id,
        .ascent_64 = @intCast(a * 64),
        .descent_64 = @intCast(d * 64),
        .normal_line_height = @intCast(a + d + g),
        .advances_64 = @splat(0),
    };
}

pub fn positioned(face: *const sfnt.StaticFace, bytes: []const u8, id: u32, req: contract.FontRequest, out: []contract.PositionedAsciiGlyph) ?contract.FaceMetrics {
    if (faceId(req) != @as(?u32, id) or req.text.len == 0 or req.text.len > cap or out.len != req.text.len)
        return null;
    var m = strut(face, id) orelse return null;
    var glyphs: [cap]u16 = undefined;
    var saw_alpha = false;
    for (req.text, glyphs[0..out.len]) |c, *g| {
        if (c < ' ' or c > '~') return null;
        g.* = face.glyph(c) catch return null;
        saw_alpha = saw_alpha or std.ascii.isAlphabetic(c);
    }
    const run = glyphs[0..out.len];
    identity.verifyPinnedStockUnsubstitutedIdentity(bytes, run, &.{}, false) catch return null;
    const latin = pairs.PairTable.fromPinnedStockMarkFree(bytes, run) catch return null;
    const common = if (saw_alpha) null else pairs.PairTable.fromDefaultScriptForRun(bytes, run) catch return null;
    var steps: [cap]advance_kernel.Step = undefined;
    for (run, req.text, 0..) |g, c, i| {
        const hmtx = face.metrics.advanceForGlyph(g) orelse return null;
        if (hmtx == 0) return null;
        const delta = if (i + 1 == run.len) 0 else latin.adjustment(g, run[i + 1]) catch return null;
        if (common) |same| {
            if (i + 1 != run.len and delta != (same.adjustment(g, run[i + 1]) catch return null)) return null;
        }
        steps[i] = .{ .hmtx_advance = hmtx, .gpos_delta = delta };
        m.advances_64[c - ' '] = @intCast(-@divFloor(-@as(i64, hmtx) * size * 64, units));
    }
    var slots: [cap]advance_kernel.Slot = undefined;
    _ = advance_kernel.positionLocalTracked(steps[0..run.len], @intCast(units), @intCast(size), 0, slots[0..run.len]) catch return null;
    var above: i64 = 0;
    var below: i64 = 0;
    var right: i64 = 0;
    for (run, req.text, slots[0..run.len]) |glyph, c, slot| {
        const ink = (face.outlines.designBounds(glyph) catch return null) orelse {
            if (c != ' ') return null;
            continue;
        };
        const logical_left = @as(i64, slot.draw_pen_65536) * units + @as(i64, ink.x_min) * size * 65536;
        if (logical_left < 0) return null;
        const logical_right = @as(i64, slot.draw_pen_65536) * units + @as(i64, ink.x_max) * size * 65536;
        right = @max(right, -@divFloor(-logical_right, units * 1024));
        above = @max(above, -@divFloor(-@as(i64, ink.y_max) * size * 64, units));
        below = @max(below, -@divFloor(@as(i64, ink.y_min) * size * 64, units));
    }
    m.positioned_inline_ink = .{ .above = @intCast(above), .below = @intCast(below), .right = @intCast(right) };
    for (out, slots[0..run.len]) |*dst, src|
        dst.* = .{ .layout_advance_64 = src.layout_advance_64, .draw_pen_65536 = src.draw_pen_65536 };
    return m;
}

/// An advance-only consumer may use only an actually independent run,
/// where each exact shaped/painter pen matches the native nominal slots.
/// This does not admit mixed styles, inferred ligatures or multiline
/// reflow; those need their real shaped line boundaries at intake.
pub fn nominal(face: *const sfnt.StaticFace, bytes: []const u8, id: u32, req: contract.FontRequest) ?contract.FaceMetrics {
    if (req.text.len == 0 or req.text.len > cap or req.measure_positioned_inline_ink or req.measure_nominal_vertical_ink) return null;
    var pens: [cap]contract.PositionedAsciiGlyph = undefined;
    var m = positioned(face, bytes, id, req, pens[0..req.text.len]) orelse return null;
    var width: u32 = 0;
    for (req.text, pens[0..req.text.len]) |c, g| {
        if (@as(u64, g.draw_pen_65536) != @as(u64, width) * 1024 or g.layout_advance_64 != m.advances_64[c - ' '])
            return null;
        width += g.layout_advance_64;
    }
    const ink = m.positioned_inline_ink.?;
    if (ink.right > width or ink.above > m.ascent_64 or ink.below > m.descent_64) return null;
    // The established ordinary line formatter can use a nominal run only
    // where a word (or the parent's plain alphabet + space strut sample)
    // cannot silently reshape or rewrap. Retain complete ink bounds.
    for (req.text, 0..) |c, i| {
        if (c == ' ' and i + 1 != req.text.len) return null;
    }
    m.ordinary_single_line_ink = .{ .above = ink.above, .below = ink.below };
    return m;
}

test "ordinary historical serif is authored-default upright regular or bold, never family fallback or synthetic weights" {
    var req: contract.FontRequest = .{ .family = null, .font_px = 16, .text = "three" };
    try std.testing.expectEqual(@as(?u32, 1), faceId(req));
    req.weight = 700;
    try std.testing.expectEqual(@as(?u32, 2), faceId(req));
    req.weight = 500;
    try std.testing.expect(faceId(req) == null);
    req.weight = 400;
    req.font_px = 15;
    try std.testing.expect(faceId(req) == null);
    req.font_px = 16;
    req.allow_latin = true;
    try std.testing.expect(faceId(req) == null);
}
