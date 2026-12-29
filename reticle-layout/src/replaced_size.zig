//! The sizes of boxes whose content comes with a size of its own, such as images (CSS 2.2, 10.3.2
//! and 10.6.2).

const std = @import("std");
const box = @import("box.zig");
const sizing = @import("sizing.zig");
const style_mod = @import("style.zig");

const LayoutStyle = style_mod.LayoutStyle;
const Length = style_mod.Length;
const sanitizeNonNeg = sizing.sanitizeNonNeg;

/// What the content says of its size. Without any of it a box is 300 by 150.
pub const Natural = struct {
    w: ?f32 = null,
    h: ?f32 = null,
    /// Width by height.
    ratio: ?f32 = null,
    /// Whether width and height mean each other, as the box is described in a frame of vertical lines.
    is_turned: bool = false,

    /// Of a picture, which keeps its ratio.
    pub fn of(w: f32, h: f32) Natural {
        const nw = sanitizeNonNeg(w);
        const nh = sanitizeNonNeg(h);
        return .{ .w = nw, .h = nh, .ratio = if (nw > 0 and nh > 0) nw / nh else null };
    }

    fn width(self: Natural) ?f32 {
        return if (self.is_turned) self.h else self.w;
    }

    fn height(self: Natural) ?f32 {
        return if (self.is_turned) self.w else self.h;
    }

    fn widthOrUsual(self: Natural) f32 {
        return self.width() orelse if (self.is_turned) 150 else 300;
    }

    /// Width by height, in the frame of the box.
    pub fn ratioNow(self: Natural) ?f32 {
        const ratio = self.ratio orelse return null;
        return if (self.is_turned) 1 / ratio else ratio;
    }

    fn ratioOfStyle(self: Natural, s: *const LayoutStyle) ?f32 {
        return if (s.prefers_natural_ratio and self.ratio != null) null else s.effectiveAspectRatio();
    }

    /// The width of the content box that belongs to the height `h`.
    pub fn widthAt(self: Natural, s: *const LayoutStyle, h: f32) f32 {
        if (self.ratioOfStyle(s) != null) return sizing.resolveAspectRatioWidth(s.*, h).?;
        if (self.ratioNow()) |ratio| return style_mod.snap(h * ratio);
        return self.widthOrUsual();
    }

    pub fn heightAt(self: Natural, s: *const LayoutStyle, w: f32) f32 {
        if (self.ratioOfStyle(s) != null) return sizing.resolveAspectRatioHeight(s.*, w).?;
        if (self.ratioNow()) |ratio| return style_mod.snap(w / ratio);
        return self.height() orelse if (self.is_turned) 300 else 150;
    }

    fn hasRatio(self: Natural, s: *const LayoutStyle) bool {
        return self.ratio != null or s.effectiveAspectRatio() != null;
    }
};

fn clampHeight(s: *const LayoutStyle, h: f32, containing_h: f32) f32 {
    return sizing.clampAxis(h, s.min_height, s.max_height, containing_h, s.box_sizing, s.padding.vert() + s.border.vert());
}

/// The size of the content box in a containing block of this size, which may be indefinite.
pub fn resolve(s: *const LayoutStyle, natural: Natural, containing_w: f32, containing_h: f32) box.Size {
    const own = s.padding.horiz() + s.border.horiz();
    const available = @max(0, containing_w - own - s.margin.horiz());
    const specified = sizing.contentSizeFromSpecified(s.*, s.width.resolve(containing_w), s.height.resolve(containing_h));
    const height: ?f32 = if (specified.h) |h| clampHeight(s, h, containing_h) else null;
    const automatic = automaticWidth(s, natural, height, available, containing_h);
    const w = sizing.clampAxisWithIntrinsic(specified.w orelse automatic, s.min_width, s.max_width, containing_w, available, automatic, automatic, s.box_sizing, own);
    return .{ .w = w, .h = height orelse clampHeight(s, natural.heightAt(s, w), containing_h) };
}

/// The width that the content asks for, whatever the style says of the width. `height` is that of
/// the content box if it is known. Content with nothing but a ratio takes the `available` width.
pub fn automaticWidth(s: *const LayoutStyle, natural: Natural, height: ?f32, available: f32, containing_h: f32) f32 {
    if (height) |h| return natural.widthAt(s, h);
    const least, const most = widthLimits(s, natural, containing_h);
    const wanted = natural.width() orelse if (!natural.hasRatio(s))
        natural.widthOrUsual()
    else if (natural.height()) |h|
        natural.widthAt(s, h)
    else if (std.math.isFinite(available)) available else natural.widthOrUsual();
    return @max(least, @min(most, wanted));
}

/// The height that the content asks for, whatever the style says of the height.
pub fn automaticHeight(s: *const LayoutStyle, natural: Natural, containing_w: f32) f32 {
    var free = s.*;
    free.height = .auto;
    free.min_height = .auto;
    free.max_height = .auto;
    return resolve(&free, natural, containing_w, style_mod.indefinite).h;
}

/// The widths that the limits of the height mean for a box that keeps its ratio.
fn widthLimits(s: *const LayoutStyle, natural: Natural, containing_h: f32) [2]f32 {
    var out: [2]f32 = .{ 0, std.math.inf(f32) };
    if (!natural.hasRatio(s)) return out;
    for (&out, [_]Length{ s.min_height, s.max_height }) |*limit, length| {
        const h = sizing.contentSizeFromSpecified(s.*, null, length.resolve(containing_h)).h orelse continue;
        limit.* = natural.widthAt(s, h);
    }
    return out;
}

/// The size if the content box gets the width `w`, and perhaps the height `given_h`.
pub fn resolveAtWidth(s: *const LayoutStyle, natural: Natural, w: f32, given_h: ?f32, containing_h: f32) box.Size {
    if (given_h) |h| return .{ .w = w, .h = h };
    const h = sizing.contentSizeFromSpecified(s.*, null, s.height.resolve(containing_h)).h orelse natural.heightAt(s, w);
    return .{ .w = w, .h = clampHeight(s, h, containing_h) };
}
