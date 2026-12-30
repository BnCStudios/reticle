const std = @import("std");
const css_mod = @import("css");
const layout_mod = @import("layout");
const style_map = @import("../style_map.zig");

const StyleMap = style_map.StyleMap;
const Allocator = std.mem.Allocator;

pub fn resolveColorValue(cv: css_mod.ColorValue, current: layout_mod.Color) layout_mod.Color {
    return switch (cv) {
        .rgba => |c| .{ .r = c.r, .g = c.g, .b = c.b, .a = c.a },
        .transparent => layout_mod.Color.transparent,
        .current_color => current,
    };
}

/// A length that needs the size of the containing block for more than one factor.
const Percentages = struct {
    calc: layout_mod.Calc = .{ .eval = eval },
    length: css_mod.Length,
    units: css_mod.LengthContext,

    fn eval(calc: *const layout_mod.Calc, basis: f32) ?f32 {
        const self: *const Percentages = @alignCast(@fieldParentPtr("calc", calc));
        var units = self.units;
        units.percent_base = basis;
        return self.length.tryToPx(units);
    }
};

/// The value of a property as layout takes it. A missing or invalid one is `auto`.
pub fn lengthOf(m: *StyleMap, property: []const u8) Allocator.Error!layout_mod.Length {
    return parsedLength(m, m.cs.get(property) orelse return .auto);
}

pub fn parsedLength(m: *StyleMap, text: []const u8) Allocator.Error!layout_mod.Length {
    const s = css_mod.parser.trimCss(text);
    const units = m.len_ctx;
    if (std.ascii.eqlIgnoreCase(s, "min-content")) return .min_content;
    if (std.ascii.eqlIgnoreCase(s, "max-content")) return .max_content;
    if (std.ascii.eqlIgnoreCase(s, "stretch") or std.ascii.eqlIgnoreCase(s, "-webkit-fill-available")) return .stretch;
    if (std.ascii.eqlIgnoreCase(s, "fit-content")) return .{ .fit_content = 0.0 };
    if (s.len >= 13 and std.ascii.startsWithIgnoreCase(s, "fit-content(") and s[s.len - 1] == ')') {
        if (css_mod.values.parseLength(s[12 .. s.len - 1])) |lim| {
            const px = lim.toPx(units);
            if (std.math.isFinite(px) and px > 0.0) return .{ .fit_content = px };
        }
        return .{ .fit_content = 0.0 };
    }
    const len = css_mod.values.parseLength(s) orelse return .auto;
    if (!len.dependsOnPercentage()) return .{ .px = len.toPx(units) };
    if (len.unit == .percent and !len.is_calc and !len.has_math_expr) return .{ .pct = len.value };
    const share = try m.page.text_arena.allocator().create(Percentages);
    share.* = .{ .length = len, .units = units };
    return .{ .calc = &share.calc };
}
