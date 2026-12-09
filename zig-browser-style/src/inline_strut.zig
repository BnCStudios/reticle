//! Single-face, alphabetic-baseline strut contribution, not glyph shaping or
//! a complete inline formatting context. CSS Inline Level 3 §5.3:
//! https://www.w3.org/TR/css-inline-3/#inline-height
const std = @import("std");
const line_height = @import("line_height.zig");

/// Design units from a caller-selected vertical metric set. Descent is a
/// distance below the baseline (convert signed OpenType descender at the boundary).
pub const Face = struct {
    units_per_em: u16,
    ascent: u16,
    descent: u16,
    line_gap: i16,
};
pub const Error = line_height.Error || error{ InvalidFaceMetrics, InlineBoundsLimit };
pub const Bounds = struct {
    above: f64,
    below: f64,

    pub fn height(self: Bounds) f64 {
        return self.above + self.below;
    }

    /// Positive shift raises the other alphabetic baseline. Retain any
    /// negative half-leading during union; do not clip it to the glyph bounds.
    pub fn include(self: Bounds, other: Bounds, raise_px: f64) Error!Bounds {
        if (!bounded(raise_px) or !bounded(self.above) or !bounded(self.below) or
            !bounded(other.above) or !bounded(other.below)) return error.InlineBoundsLimit;
        return checked(.{ .above = @max(self.above, other.above + raise_px), .below = @max(self.below, other.below - raise_px) });
    }
};

fn bounded(v: f64) bool {
    return std.math.isFinite(v) and @abs(v) <= 4 * line_height.max_px;
}

fn checked(result: Bounds) Error!Bounds {
    if (!bounded(result.above) or !bounded(result.below) or !bounded(result.height()))
        return error.InlineBoundsLimit;
    return result;
}

/// The caller explicitly opts into normal's font gap for the CSS context
/// where its chosen face metric set requires it. For author lengths and
/// numbers, symmetric half-leading may be negative; geometry stays fractional.
pub fn contribution(face: Face, font_px: f64, computed: line_height.Computed, normal_includes_gap: bool) Error!Bounds {
    if (face.units_per_em < 16 or face.units_per_em > 16_384 or
        @as(u32, face.ascent) + face.descent == 0) return error.InvalidFaceMetrics;
    if (!std.math.isFinite(font_px) or font_px < 0 or font_px > line_height.max_px)
        return error.InvalidFontBasis;
    const scale = font_px / @as(f64, @floatFromInt(face.units_per_em));
    const a = @as(f64, @floatFromInt(face.ascent)) * scale;
    const d = @as(f64, @floatFromInt(face.descent)) * scale;
    const leading = switch (try computed.used(font_px)) {
        .px => |height| height - (a + d),
        .font_metrics => if (normal_includes_gap) @as(f64, @floatFromInt(face.line_gap)) * scale else 0,
    };
    return checked(.{ .above = a + leading / 2, .below = d + leading / 2 });
}

const metric_face: Face = .{ .units_per_em = 1000, .ascent = 800, .descent = 200, .line_gap = 200 };

test "normal chooses explicit face gap policy and preserves an asymmetric baseline" {
    try std.testing.expectEqual(Bounds{ .above = 9, .below = 3 }, try contribution(metric_face, 10, .normal, true));
    try std.testing.expectEqual(Bounds{ .above = 8, .below = 2 }, try contribution(metric_face, 10, .normal, false));
}

test "specified fractional length is split around an actual font baseline" {
    const r = try contribution(metric_face, 10, .{ .px = 13.5 }, true);
    try std.testing.expectEqual(Bounds{ .above = 9.75, .below = 3.75 }, r);
    try std.testing.expectEqual(@as(f64, 13.5), r.height());
}

test "negative half-leading crosses the baseline without glyph clipping" {
    try std.testing.expectEqual(Bounds{ .above = 4, .below = -2 }, try contribution(metric_face, 10, .{ .px = 2 }, false));
}

test "unitless inherited contribution follows child size unlike resolved px" {
    try std.testing.expectEqual(@as(f64, 30), (try contribution(metric_face, 20, .{ .number = 1.5 }, false)).height());
    try std.testing.expectEqual(@as(f64, 15), (try contribution(metric_face, 20, .{ .px = 15 }, false)).height());
}

test "mixed baseline raises one run without discarding another run descent" {
    const base: Bounds = .{ .above = 8, .below = 4 };
    try std.testing.expectEqual(Bounds{ .above = 11, .below = 4 }, try base.include(.{ .above = 7, .below = 2 }, 4));
    try std.testing.expectEqual(Bounds{ .above = 8, .below = 7 }, try base.include(.{ .above = 6, .below = 3 }, -4));
}

test "invalid font metrics and nonfinite shifts are rejected" {
    try std.testing.expectError(error.InvalidFaceMetrics, contribution(.{ .units_per_em = 0, .ascent = 8, .descent = 2, .line_gap = 0 }, 10, .normal, true));
    try std.testing.expectError(error.InvalidFontBasis, contribution(metric_face, std.math.inf(f64), .normal, true));
    const r: Bounds = .{ .above = 8, .below = 2 };
    try std.testing.expectError(error.InlineBoundsLimit, r.include(r, std.math.nan(f64)));
}
