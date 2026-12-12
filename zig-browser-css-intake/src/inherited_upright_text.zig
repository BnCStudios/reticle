//! Independent face-request compatibility for normal inherited text.
//! This is not a font resolver; actual admitted lines still measure and
//! paint through the existing trusted registered-face provider.
const std = @import("std");
const cascade = @import("cascade");

pub fn preserves(parent: *const cascade.Computed, child: *const cascade.Computed) bool {
    if (parent.author_font_reset_in_chain or child.author_font_reset_in_chain) return false;
    if (!std.math.isFinite(parent.font_px) or parent.font_px < 8 or parent.font_px > 96 or
        parent.font_px != child.font_px or
        (parent.style.font_weight orelse 400) != 400 or (child.style.font_weight orelse 400) != 400 or
        !std.meta.eql(parent.style.font_family, child.style.font_family)) return false;
    return normal(&parent.style) and normal(&child.style);
}

fn normal(style: *const cascade.Style) bool {
    // font-style/slant isn't a projected field. The rest of the unknown
    // reset authority is deliberately retained as an explicit hold above.
    return (style.letter_spacing orelse 0) == 0 and
        (style.font_variant_ligatures orelse .normal) == .normal and
        style.font_variant_numeric != .tabular and
        (style.font_feature_settings orelse cascade.FontFeatures{}).isNormal() and
        style.authoredSynthesis() == null and
        (style.direction orelse .ltr) == .ltr and
        (style.white_space orelse .normal) == .normal and
        (style.text_transform orelse .none) == .none and
        (style.text_decoration_line orelse .none) == .none;
}

test "ordinary inherited upright proof keeps the caller face and source line height" {
    const p: cascade.Computed = .{};
    var child: cascade.Computed = .{};
    child.style.line_height = .{ .px = 24 };
    try std.testing.expect(preserves(&p, &child));
    child.style.font_family = .{};
    try std.testing.expect(!preserves(&p, &child));
    child.style.font_family = null;
    child.style.font_weight = 700;
    try std.testing.expect(!preserves(&p, &child));
    child.style.font_weight = 400;
    child.author_font_reset_in_chain = true;
    try std.testing.expect(!preserves(&p, &child));
    child.author_font_reset_in_chain = false;
    child.font_px = 24;
    try std.testing.expect(!preserves(&p, &child));
}
