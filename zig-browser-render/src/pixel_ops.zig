//! 8-bit colour arithmetic on premultiplied RGBA pixels, with the rounding of
//! Skia's CPU rasterizer. Skia rounds differently for constant colours, groups
//! and blend modes, so each kind of paint has a function of its own.

const std = @import("std");
const layout_mod = @import("layout");
const blend_mode = @import("blend_mode.zig");

pub const Rgba = @Vector(4, u8);
const Wide = @Vector(4, u16);
const Wide32 = @Vector(4, u32);

/// `a * b / 255`, rounded.
pub fn mulDiv255(a: u8, b: u8) u8 {
    const p = @as(u32, a) * b + 128;
    return @intCast((p + (p >> 8)) >> 8);
}

/// `v / 255` for sums of products, never below the exact value.
fn ceilDiv255(v: Wide32) Wide32 {
    return (v + @as(Wide32, @splat(255))) >> @splat(8);
}

pub fn premultiply(color: layout_mod.Color, alpha: u8) Rgba {
    return .{ mulDiv255(color.r, alpha), mulDiv255(color.g, alpha), mulDiv255(color.b, alpha), alpha };
}

/// The colour's own alpha times `opacity`, rounded once.
pub fn premultiplyScaled(color: layout_mod.Color, opacity: f32) Rgba {
    return premultiply(color, unitToByte(@as(f32, @floatFromInt(color.a)) / 255.0 * opacity));
}

pub fn unpremultiply(p: Rgba) Rgba {
    const a: u32 = p[3];
    if (a == 0) return @splat(0);
    if (a == 255) return p;
    var out = p;
    inline for (0..3) |i| out[i] = @intCast(@min(255, (@as(u32, p[i]) * 255 + a / 2) / a));
    return out;
}

/// A value in 0..1 as a byte; anything not finite is 0.
pub fn unitToByte(v: f32) u8 {
    if (!std.math.isFinite(v)) return 0;
    return @intFromFloat(@floor(std.math.clamp(v, 0.0, 1.0) * 255.0 + 0.5));
}

/// `src` over `dst`.
pub inline fn over(src: Rgba, dst: Rgba) Rgba {
    const keep: Wide = @splat(256 - @as(u16, src[3]));
    return src +| @as(Rgba, @truncate((@as(Wide, dst) * keep) >> @splat(8)));
}

/// `src` over `dst` where the shape covers `coverage` of the pixel.
pub inline fn overCovered(src: Rgba, dst: Rgba, coverage: u8) Rgba {
    const scale: Wide = @splat(@as(u16, coverage) + 1);
    return over(@truncate((@as(Wide, src) * scale) >> @splat(8)), dst);
}

/// Like `overCovered`, for both pixels of an edge that crosses exactly two.
pub inline fn overPair(src: Rgba, dst: Rgba, coverage: u8) Rgba {
    if (src[3] != 255) return overGroup(src, dst, coverage);
    if (isBlack(src)) return overCovered(src, dst, coverage);
    const scale: u16 = @as(u16, coverage) + (coverage >> 7);
    const sum = @as(Wide, src) * @as(Wide, @splat(scale)) + @as(Wide, dst) * @as(Wide, @splat(256 - scale));
    return @truncate(sum >> @splat(8));
}

fn isBlack(src: Rgba) bool {
    return @reduce(.And, src == Rgba{ 0, 0, 0, 255 });
}

/// A pixel of a group, or of a translucent two-pixel edge, scaled by `alpha`.
pub inline fn overGroup(src: Rgba, dst: Rgba, alpha: u8) Rgba {
    const src_scale: u32 = @as(u32, alpha) + 1;
    const product = 0xffff - @as(u32, src[3]) * src_scale;
    const dst_scale = (product + (product >> 8)) >> 8;
    const sum = @as(Wide32, src) * @as(Wide32, @splat(src_scale)) + @as(Wide32, dst) * @as(Wide32, @splat(dst_scale));
    return @truncate(sum >> @splat(8));
}

/// `src` over `dst` for the pixel of a glyph.
pub inline fn overText(src: Rgba, dst: Rgba, coverage: u8) Rgba {
    const left: Rgba = if (isBlack(src)) .{ 0, 0, 0, coverage } else scaleRoughly(src, coverage);
    // An opaque colour leaves room by the coverage, which rounding may have
    // made one more than the colour's alpha.
    const alpha = if (src[3] == 255) coverage else left[3];
    return left +% scaleRoughly(dst, 255 - alpha);
}

/// `v * by / 255`, at most one too small.
inline fn scaleRoughly(v: Rgba, by: u8) Rgba {
    const wide: Wide = v;
    return @truncate((wide * @as(Wide, @splat(by)) + wide) >> @splat(8));
}

/// Composites with a separable blend mode (Compositing 1, section 10.1).
pub fn blend(mode: blend_mode.MixBlendMode, src: Rgba, dst: Rgba, alpha: u8) Rgba {
    const s: Wide32 = if (alpha == 255) src else ceilDiv255(@as(Wide32, src) * @as(Wide32, @splat(alpha)));
    const d: Wide32 = dst;
    const sa: Wide32 = @splat(s[3]);
    const da: Wide32 = @splat(d[3]);
    const full: Wide32 = @splat(255);
    const two: Wide32 = @splat(2);
    const outside = s * (full - da) + d * (full - sa);
    var out = switch (mode) {
        .normal => s + ceilDiv255(d * (full - sa)),
        .multiply => ceilDiv255(outside + s * d),
        .screen => blk: {
            const p = s * d + @as(Wide32, @splat(128));
            break :blk s + d - ((p + (p >> @splat(8))) >> @splat(8));
        },
        .overlay => ceilDiv255(outside + @select(
            u32,
            two * d <= da,
            two * s * d,
            sa * da -% two * (sa -| s) * (da -| d),
        )),
        .darken => s + d - ceilDiv255(@max(s * da, d * sa)),
        .lighten => s + d - ceilDiv255(@min(s * da, d * sa)),
    };
    out[3] = s[3] + ceilDiv255(d * (full - sa))[3];
    return @truncate(@min(out, full));
}
