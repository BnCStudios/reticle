const std = @import("std");
const style_mod = @import("style.zig");

const LayoutStyle = style_mod.LayoutStyle;
const Length = style_mod.Length;
const BoxSizing = style_mod.BoxSizing;

/// CSS vertical margin collapsing rule:
/// - Both non-negative: max(a, b)
/// - Both negative: min(a, b)
/// - Mixed sign: a + b
pub fn collapseVerticalMargins(a: f32, b: f32) f32 {
    if (a >= 0 and b >= 0) return @max(a, b);
    if (a < 0 and b < 0) return @min(a, b);
    return a + b;
}

pub fn contentSizeFromSpecified(style: LayoutStyle, len_w: ?f32, len_h: ?f32) struct { w: ?f32, h: ?f32 } {
    var cw = len_w;
    var ch = len_h;
    if (style.box_sizing == .border_box) {
        if (cw) |w| {
            cw = @max(0.0, w - style.padding.horiz() - style.border.horiz());
        }
        if (ch) |h| {
            ch = @max(0.0, h - style.padding.vert() - style.border.vert());
        }
    }
    return .{ .w = cw, .h = ch };
}

pub fn clampAxis(val: f32, min_len: Length, max_len: Length, basis: f32, box_sizing: BoxSizing, extra_pad_border: f32) f32 {
    var result = val;
    if (max_len.resolve(basis)) |raw_max| {
        const lim = if (box_sizing == .border_box) @max(0.0, raw_max - extra_pad_border) else raw_max;
        result = @min(result, lim);
    }
    if (min_len.resolve(basis)) |raw_min| {
        const lim = if (box_sizing == .border_box) @max(0.0, raw_min - extra_pad_border) else raw_min;
        result = @max(result, lim);
    }
    return @max(0.0, result);
}

pub fn clampAxisWithIntrinsic(
    val: f32,
    min_len: Length,
    max_len: Length,
    basis: f32,
    avail: f32,
    min_c: f32,
    max_c: f32,
    box_sizing: BoxSizing,
    extra_pad_border: f32,
) f32 {
    var result = val;
    if (max_len.resolveIntrinsic(basis, avail, min_c, max_c)) |raw_max| {
        const lim = if (box_sizing == .border_box and !max_len.isIntrinsic()) @max(0.0, raw_max - extra_pad_border) else raw_max;
        result = @min(result, lim);
    }
    if (min_len.resolveIntrinsic(basis, avail, min_c, max_c)) |raw_min| {
        const lim = if (box_sizing == .border_box and !min_len.isIntrinsic()) @max(0.0, raw_min - extra_pad_border) else raw_min;
        result = @max(result, lim);
    }
    return @max(0.0, result);
}

/// The least and the largest size of the content box that two lengths allow in a containing block of
/// this size, without looking at the content. `extra` is what padding and border take.
pub fn limitsOf(min_len: Length, max_len: Length, basis: f32, margins: f32, box_sizing: BoxSizing, extra: f32) [2]f32 {
    var out: [2]f32 = .{ 0, std.math.inf(f32) };
    const available = @max(0.0, basis - margins - extra);
    for (&out, [_]Length{ min_len, max_len }) |*limit, length| {
        const raw = (if (length == .stretch) length.resolveIntrinsic(basis, available, 0, 0) else length.resolve(basis)) orelse continue;
        limit.* = if (box_sizing == .border_box and length != .stretch) @max(0.0, raw - extra) else raw;
    }
    out[1] = @max(out[0], out[1]);
    return out;
}

/// Derives content height from content width using `style.aspect_ratio`,
/// honoring `box-sizing: content-box` vs `border-box`.
pub fn resolveAspectRatioHeight(style: LayoutStyle, content_w: f32) ?f32 {
    const ratio = style.effectiveAspectRatio() orelse return null;
    const cw = sanitizeNonNeg(content_w);
    if (style.box_sizing == .border_box) {
        const bw = cw + style.padding.horiz() + style.border.horiz();
        const bh = bw / ratio;
        return @max(0.0, style_mod.snap(bh) - style.padding.vert() - style.border.vert());
    }
    return @max(0.0, style_mod.snap(cw / ratio));
}

/// Derives content width from content height using `style.aspect_ratio`,
/// honoring `box-sizing: content-box` vs `border-box`.
pub fn resolveAspectRatioWidth(style: LayoutStyle, content_h: f32) ?f32 {
    const ratio = style.effectiveAspectRatio() orelse return null;
    const ch = sanitizeNonNeg(content_h);
    if (style.box_sizing == .border_box) {
        const bh = ch + style.padding.vert() + style.border.vert();
        const bw = bh * ratio;
        return @max(0.0, style_mod.snap(bw) - style.padding.horiz() - style.border.horiz());
    }
    return @max(0.0, style_mod.snap(ch * ratio));
}

/// The least and the largest width of the content box that the limits of the height mean for a box
/// with a ratio whose width is `auto`.
pub fn widthLimitsFromHeights(style: LayoutStyle, containing_h: f32) [2]f32 {
    var out: [2]f32 = .{ 0, std.math.inf(f32) };
    if (style.width != .auto or style.effectiveAspectRatio() == null) return out;
    for (&out, [_]Length{ style.min_height, style.max_height }) |*limit, length| {
        const h = contentSizeFromSpecified(style, null, length.resolve(containing_h)).h orelse continue;
        limit.* = resolveAspectRatioWidth(style, h) orelse continue;
    }
    return out;
}

pub fn sanitizeFinite(v: f32) f32 {
    return if (std.math.isFinite(v)) v else 0.0;
}

pub fn sanitizeNonNeg(v: f32) f32 {
    if (!std.math.isFinite(v) or v < 0.0) return 0.0;
    return v;
}

pub fn sanitizePos(v: f32, fallback: f32) f32 {
    if (!std.math.isFinite(v) or v <= 0.0) return fallback;
    return v;
}
