const std = @import("std");
const css_v2 = @import("css_v2");
const layout_v2 = @import("layout_v2");

pub fn resolveColorValue(cv: css_v2.ColorValue, current: layout_v2.Color) layout_v2.Color {
    return switch (cv) {
        .rgba => |c| .{ .r = c.r, .g = c.g, .b = c.b, .a = c.a },
        .transparent => layout_v2.Color.transparent,
        .current_color => current,
    };
}

pub fn getEdgePx(cs: *const css_v2.ComputedStyle, prop: []const u8, ctx: css_v2.LengthContext) f32 {
    const v = cs.getLengthPx(prop, ctx) orelse return 0.0;
    return if (std.math.isFinite(v)) v else 0.0;
}

pub fn parseLayoutLength(raw: []const u8, ctx: css_v2.LengthContext) layout_v2.Length {
    const s = css_v2.parser.trimCss(raw);
    if (s.len == 0 or std.ascii.eqlIgnoreCase(s, "auto") or std.ascii.eqlIgnoreCase(s, "none")) {
        return .auto;
    }
    if (std.ascii.eqlIgnoreCase(s, "min-content")) return .min_content;
    if (std.ascii.eqlIgnoreCase(s, "max-content")) return .max_content;
    if (std.ascii.eqlIgnoreCase(s, "fit-content")) return .{ .fit_content = 0.0 };
    if (s.len >= 13 and std.ascii.startsWithIgnoreCase(s, "fit-content(") and s[s.len - 1] == ')') {
        const inner = css_v2.parser.trimCss(s[12 .. s.len - 1]);
        if (css_v2.values.parseLength(inner)) |lim| {
            const px = lim.toPx(ctx);
            if (std.math.isFinite(px) and px > 0.0) return .{ .fit_content = px };
        }
        return .{ .fit_content = 0.0 };
    }
    const len = css_v2.values.parseLength(s) orelse return .auto;
    return switch (len.unit) {
        .percent => .{ .pct = len.value },
        else => .{ .px = len.toPx(ctx) },
    };
}
