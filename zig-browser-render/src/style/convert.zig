const std = @import("std");
const css_mod = @import("css");
const layout_mod = @import("layout");

pub fn resolveColorValue(cv: css_mod.ColorValue, current: layout_mod.Color) layout_mod.Color {
    return switch (cv) {
        .rgba => |c| .{ .r = c.r, .g = c.g, .b = c.b, .a = c.a },
        .transparent => layout_mod.Color.transparent,
        .current_color => current,
    };
}

pub fn getEdgePx(cs: *const css_mod.ComputedStyle, prop: []const u8, ctx: css_mod.LengthContext) f32 {
    const v = cs.getLengthPx(prop, ctx) orelse return 0.0;
    return if (std.math.isFinite(v)) v else 0.0;
}

pub fn parseLayoutLength(raw: []const u8, ctx: css_mod.LengthContext) layout_mod.Length {
    const s = css_mod.parser.trimCss(raw);
    if (s.len == 0 or std.ascii.eqlIgnoreCase(s, "auto") or std.ascii.eqlIgnoreCase(s, "none")) {
        return .auto;
    }
    if (std.ascii.eqlIgnoreCase(s, "min-content")) return .min_content;
    if (std.ascii.eqlIgnoreCase(s, "max-content")) return .max_content;
    if (std.ascii.eqlIgnoreCase(s, "fit-content")) return .{ .fit_content = 0.0 };
    if (s.len >= 13 and std.ascii.startsWithIgnoreCase(s, "fit-content(") and s[s.len - 1] == ')') {
        const inner = css_mod.parser.trimCss(s[12 .. s.len - 1]);
        if (css_mod.values.parseLength(inner)) |lim| {
            const px = lim.toPx(ctx);
            if (std.math.isFinite(px) and px > 0.0) return .{ .fit_content = px };
        }
        return .{ .fit_content = 0.0 };
    }
    const len = css_mod.values.parseLength(s) orelse return .auto;
    return switch (len.unit) {
        .percent => .{ .pct = len.value },
        else => .{ .px = len.toPx(ctx) },
    };
}
