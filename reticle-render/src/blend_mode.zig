const std = @import("std");
const css_mod = @import("css");

pub const MixBlendMode = enum(u8) {
    normal,
    multiply,
    screen,
    overlay,
    darken,
    lighten,
};

pub fn parseMixBlendMode(raw: []const u8) MixBlendMode {
    const s = css_mod.parser.trimCss(raw);
    if (std.ascii.eqlIgnoreCase(s, "multiply")) return .multiply;
    if (std.ascii.eqlIgnoreCase(s, "screen")) return .screen;
    if (std.ascii.eqlIgnoreCase(s, "overlay")) return .overlay;
    if (std.ascii.eqlIgnoreCase(s, "darken")) return .darken;
    if (std.ascii.eqlIgnoreCase(s, "lighten")) return .lighten;
    return .normal;
}

pub fn clampByte(v: f32) u8 {
    if (!std.math.isFinite(v)) return 0;
    return @intFromFloat(@round(std.math.clamp(v, 0.0, 255.0)));
}
