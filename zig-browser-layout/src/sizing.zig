const std = @import("std");
const style_mod = @import("style.zig");
const box = @import("box.zig");

const LayoutStyle = style_mod.LayoutStyle;
const Length = style_mod.Length;
const BoxSizing = style_mod.BoxSizing;
const Size = box.Size;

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

/// Derives content height from content width using `style.aspect_ratio`,
/// honoring `box-sizing: content-box` vs `border-box`.
pub fn resolveAspectRatioHeight(style: LayoutStyle, content_w: f32) ?f32 {
    const ratio = style.effectiveAspectRatio() orelse return null;
    const cw = sanitizeNonNeg(content_w);
    if (style.box_sizing == .border_box) {
        const bw = cw + style.padding.horiz() + style.border.horiz();
        const bh = bw / ratio;
        return @max(0.0, bh - style.padding.vert() - style.border.vert());
    }
    return @max(0.0, cw / ratio);
}

/// Derives content width from content height using `style.aspect_ratio`,
/// honoring `box-sizing: content-box` vs `border-box`.
pub fn resolveAspectRatioWidth(style: LayoutStyle, content_h: f32) ?f32 {
    const ratio = style.effectiveAspectRatio() orelse return null;
    const ch = sanitizeNonNeg(content_h);
    if (style.box_sizing == .border_box) {
        const bh = ch + style.padding.vert() + style.border.vert();
        const bw = bh * ratio;
        return @max(0.0, bw - style.padding.horiz() - style.border.horiz());
    }
    return @max(0.0, ch * ratio);
}

/// The width of the content box of a box with a ratio and a height that nothing else decides.
pub fn widthFromSpecifiedHeight(style: LayoutStyle) ?f32 {
    if (style.effectiveAspectRatio() == null) return null;
    const none = style_mod.indefinite;
    const extra = style.padding.vert() + style.border.vert();
    const h = contentSizeFromSpecified(style, null, style.height.resolve(none)).h orelse return null;
    return resolveAspectRatioWidth(style, clampAxis(h, style.min_height, style.max_height, none, style.box_sizing, extra));
}

/// The least and the largest width of the content box that the limits of the height mean for a box
/// with a ratio whose width is `auto`.
pub fn widthLimitsFromHeights(style: LayoutStyle) [2]f32 {
    var out: [2]f32 = .{ 0, std.math.inf(f32) };
    if (style.width != .auto or style.effectiveAspectRatio() == null) return out;
    for (&out, [_]Length{ style.min_height, style.max_height }) |*limit, length| {
        const h = contentSizeFromSpecified(style, null, length.resolve(style_mod.indefinite)).h orelse continue;
        limit.* = resolveAspectRatioWidth(style, h) orelse continue;
    }
    return out;
}

/// Resolves replaced `<img>` content size preserving intrinsic or CSS `aspect-ratio` when one or both axes are auto.
pub fn resolveImageSize(
    style: LayoutStyle,
    intrinsic_w: f32,
    intrinsic_h: f32,
    containing_w: f32,
    containing_h: f32,
) Size {
    const spec_raw = contentSizeFromSpecified(
        style,
        style.width.resolve(containing_w),
        style.height.resolve(containing_h),
    );
    const iw = sanitizeNonNeg(intrinsic_w);
    const ih = sanitizeNonNeg(intrinsic_h);
    const style_ratio = style.effectiveAspectRatio();

    const pad_border_h = style.padding.horiz() + style.border.horiz();
    const pad_border_v = style.padding.vert() + style.border.vert();

    var w: f32 = 0;
    var h: f32 = 0;
    if (spec_raw.w != null and spec_raw.h != null) {
        w = clampAxis(spec_raw.w.?, style.min_width, style.max_width, containing_w, style.box_sizing, pad_border_h);
        h = clampAxis(spec_raw.h.?, style.min_height, style.max_height, containing_h, style.box_sizing, pad_border_v);
    } else if (spec_raw.w) |sw| {
        w = clampAxis(sw, style.min_width, style.max_width, containing_w, style.box_sizing, pad_border_h);
        const derived_h: f32 = if (style_ratio != null)
            resolveAspectRatioHeight(style, w) orelse ih
        else if (iw > 0)
            w * (ih / iw)
        else
            ih;
        h = clampAxis(derived_h, style.min_height, style.max_height, containing_h, style.box_sizing, pad_border_v);
    } else if (spec_raw.h) |sh| {
        h = clampAxis(sh, style.min_height, style.max_height, containing_h, style.box_sizing, pad_border_v);
        const derived_w: f32 = if (style_ratio != null)
            resolveAspectRatioWidth(style, h) orelse iw
        else if (ih > 0)
            h * (iw / ih)
        else
            iw;
        w = clampAxis(derived_w, style.min_width, style.max_width, containing_w, style.box_sizing, pad_border_h);
    } else {
        const limits = widthLimitsOfImage(style, iw, ih, containing_h);
        const wanted = @max(limits[0], @min(limits[1], iw));
        w = clampAxis(wanted, style.min_width, style.max_width, containing_w, style.box_sizing, pad_border_h);
        const derived_h: f32 = if (style_ratio != null and w > 0)
            resolveAspectRatioHeight(style, w) orelse ih
        else if (iw > 0)
            w * (ih / iw)
        else
            ih;
        h = clampAxis(derived_h, style.min_height, style.max_height, containing_h, style.box_sizing, pad_border_v);
    }

    return .{ .w = w, .h = h };
}

/// The widths that the limits of the height mean for an image that keeps its ratio.
fn widthLimitsOfImage(style: LayoutStyle, iw: f32, ih: f32, containing_h: f32) [2]f32 {
    var out: [2]f32 = .{ 0, std.math.inf(f32) };
    for (&out, [_]Length{ style.min_height, style.max_height }) |*limit, length| {
        const h = contentSizeFromSpecified(style, null, length.resolve(containing_h)).h orelse continue;
        limit.* = resolveAspectRatioWidth(style, h) orelse if (ih > 0) h * (iw / ih) else continue;
    }
    return out;
}

/// The size of an image whose content box gets the width `w`, and perhaps the height `given_h`.
pub fn resolveImageSizeAtWidth(style: LayoutStyle, intrinsic_w: f32, intrinsic_h: f32, w: f32, given_h: ?f32, containing_h: f32) Size {
    if (given_h) |h| return .{ .w = w, .h = h };
    const iw = sanitizeNonNeg(intrinsic_w);
    const ih = sanitizeNonNeg(intrinsic_h);
    const h = contentSizeFromSpecified(style, null, style.height.resolve(containing_h)).h orelse
        resolveAspectRatioHeight(style, w) orelse if (iw > 0) w * (ih / iw) else ih;
    const extra = style.padding.vert() + style.border.vert();
    return .{ .w = w, .h = clampAxis(h, style.min_height, style.max_height, containing_h, style.box_sizing, extra) };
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
