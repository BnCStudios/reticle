const std = @import("std");
const css_v2 = @import("css_v2");

pub const MixBlendMode = enum(u8) {
    normal,
    multiply,
    screen,
    overlay,
    darken,
    lighten,
};

pub fn parseMixBlendMode(raw: []const u8) MixBlendMode {
    const s = css_v2.parser.trimCss(raw);
    if (std.ascii.eqlIgnoreCase(s, "multiply")) return .multiply;
    if (std.ascii.eqlIgnoreCase(s, "screen")) return .screen;
    if (std.ascii.eqlIgnoreCase(s, "overlay")) return .overlay;
    if (std.ascii.eqlIgnoreCase(s, "darken")) return .darken;
    if (std.ascii.eqlIgnoreCase(s, "lighten")) return .lighten;
    return .normal;
}

/// W3C Compositing & Blending Level 1 separable blend function `B(Cb, Cs)`.
pub fn blendChannel(mode: MixBlendMode, cb: f32, cs: f32) f32 {
    return switch (mode) {
        .normal => cs,
        .multiply => cb * cs,
        .screen => cb + cs - cb * cs,
        .overlay => if (cb <= 0.5) 2.0 * cb * cs else 1.0 - 2.0 * (1.0 - cb) * (1.0 - cs),
        .darken => @min(cb, cs),
        .lighten => @max(cb, cs),
    };
}

/// Composites premultiplied source `(sr_p, sg_p, sb_p, sa)` over backdrop
/// `(dr_p, dg_p, db_p, da)` in `[0, 1]` using `MixBlendMode` per W3C Compositing 1 §9.
pub fn compositeBlendPremul(
    mode: MixBlendMode,
    sr_p: f32,
    sg_p: f32,
    sb_p: f32,
    sa: f32,
    dr_p: f32,
    dg_p: f32,
    db_p: f32,
    da: f32,
) struct { r_p: f32, g_p: f32, b_p: f32, a: f32 } {
    const out_a = sa + da * (1.0 - sa);
    if (mode == .normal or sa <= 1e-6 or da <= 1e-6) {
        const inv = 1.0 - sa;
        return .{
            .r_p = sr_p + dr_p * inv,
            .g_p = sg_p + dg_p * inv,
            .b_p = sb_p + db_p * inv,
            .a = out_a,
        };
    }

    const cs_r = std.math.clamp(sr_p / sa, 0.0, 1.0);
    const cs_g = std.math.clamp(sg_p / sa, 0.0, 1.0);
    const cs_b = std.math.clamp(sb_p / sa, 0.0, 1.0);
    const cb_r = std.math.clamp(dr_p / da, 0.0, 1.0);
    const cb_g = std.math.clamp(dg_p / da, 0.0, 1.0);
    const cb_b = std.math.clamp(db_p / da, 0.0, 1.0);

    const br = blendChannel(mode, cb_r, cs_r);
    const bg = blendChannel(mode, cb_g, cs_g);
    const bb = blendChannel(mode, cb_b, cs_b);

    const k_both = sa * da;
    const k_src = sa * (1.0 - da);
    const k_dst = da * (1.0 - sa);

    return .{
        .r_p = std.math.clamp(k_src * cs_r + k_dst * cb_r + k_both * br, 0.0, 1.0),
        .g_p = std.math.clamp(k_src * cs_g + k_dst * cb_g + k_both * bg, 0.0, 1.0),
        .b_p = std.math.clamp(k_src * cs_b + k_dst * cb_b + k_both * bb, 0.0, 1.0),
        .a = std.math.clamp(out_a, 0.0, 1.0),
    };
}

pub fn clampByte(v: f32) u8 {
    if (!std.math.isFinite(v)) return 0;
    return @intFromFloat(@round(std.math.clamp(v, 0.0, 255.0)));
}
