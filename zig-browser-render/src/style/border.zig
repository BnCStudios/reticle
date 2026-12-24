const std = @import("std");
const css_mod = @import("css");
const page_mod = @import("../page.zig");
const border_style = @import("../border_style.zig");
const box_shadow = @import("../box_shadow.zig");
const corner_radii = @import("../corner_radii.zig");
const style_map = @import("../style_map.zig");
const convert = @import("convert.zig");

const RenderError = page_mod.RenderError;
const StyleMap = style_map.StyleMap;
const resolveColorValue = convert.resolveColorValue;

pub fn map(m: *StyleMap) RenderError!void {
    const page = m.page;
    const cs = m.cs;
    const len_ctx = m.len_ctx;
    const scheme = m.scheme;
    const out = &m.out;
    const extra = &m.extra;

    extra.border_styles = extractBorderStyles(cs);
    const bw_fallback = if (cs.get("border-width")) |bw|
        border_style.parseBorderWidthShorthand(bw, len_ctx) orelse border_style.BorderWidths{}
    else
        border_style.BorderWidths{};
    const raw_bt = getBorderEdgePx(cs, "border-top-width", bw_fallback.top, len_ctx);
    const raw_br = getBorderEdgePx(cs, "border-right-width", bw_fallback.right, len_ctx);
    const raw_bb = getBorderEdgePx(cs, "border-bottom-width", bw_fallback.bottom, len_ctx);
    const raw_bl = getBorderEdgePx(cs, "border-left-width", bw_fallback.left, len_ctx);
    out.border = .{
        .top = if (extra.border_styles.top.isVisible()) raw_bt else 0.0,
        .right = if (extra.border_styles.right.isVisible()) raw_br else 0.0,
        .bottom = if (extra.border_styles.bottom.isVisible()) raw_bb else 0.0,
        .left = if (extra.border_styles.left.isVisible()) raw_bl else 0.0,
    };
    extra.border_widths = .{
        .top = out.border.top,
        .right = out.border.right,
        .bottom = out.border.bottom,
        .left = out.border.left,
    };
    extra.corner_radii = extractCornerRadii(cs, len_ctx);
    out.border_radius = extra.corner_radii.maxPxHint();
    if (cs.get("box-shadow")) |bs_raw| {
        var sh_buf: [box_shadow.max_shadows_per_node]box_shadow.BoxShadow = undefined;
        const sh_count = box_shadow.parseBoxShadowWithScheme(bs_raw, out.color, len_ctx, &sh_buf, scheme);
        if (sh_count > 0 and page.shadows.items.len + sh_count <= box_shadow.max_shadow_layers_total) {
            const start_idx: u32 = @intCast(page.shadows.items.len);
            try page.shadows.appendSlice(page.allocator, sh_buf[0..sh_count]);
            extra.shadows = .{ .start = start_idx, .len = @intCast(sh_count) };
            if (!out.background_color.isVisible()) {
                extra.has_solid_bg = false;
                out.background_color = .{ .r = 0, .g = 0, .b = 0, .a = 1 };
            }
        }
    }
    if (cs.getColorForScheme("border-color", scheme) orelse cs.getColorForScheme("border-top-color", scheme)) |cv| {
        out.border_color = resolveColorValue(cv, out.color);
    }
    if (cs.getColorForScheme("border-top-color", scheme)) |cv| extra.border_colors.top = resolveColorValue(cv, out.color);
    if (cs.getColorForScheme("border-right-color", scheme)) |cv| extra.border_colors.right = resolveColorValue(cv, out.color);
    if (cs.getColorForScheme("border-bottom-color", scheme)) |cv| extra.border_colors.bottom = resolveColorValue(cv, out.color);
    if (cs.getColorForScheme("border-left-color", scheme)) |cv| extra.border_colors.left = resolveColorValue(cv, out.color);

    // CSS outline shorthand + longhands (non-layout-affecting, painted outside border box).
    if (cs.get("outline")) |ol_raw| {
        if (border_style.parseOutlineShorthandWithScheme(ol_raw, out.color, len_ctx, scheme)) |parsed| {
            extra.outline = parsed;
        }
    }
    if (cs.get("outline-style")) |os_raw| {
        const tos = css_mod.parser.trimCss(os_raw);
        if (std.ascii.eqlIgnoreCase(tos, "auto")) {
            extra.outline.style = .solid;
        } else if (border_style.parseBorderLineStyle(tos)) |st| {
            extra.outline.style = st;
        }
    }
    if (cs.get("outline-width")) |ow_raw| {
        if (border_style.parseBorderWidthToken(ow_raw, len_ctx)) |w| {
            extra.outline.width = std.math.clamp(w, 0.0, border_style.max_outline_width_px);
        }
    }
    if (cs.getColorForScheme("outline-color", scheme)) |cv| {
        extra.outline.color = resolveColorValue(cv, out.color);
    } else if (cs.get("outline-color")) |oc_raw| {
        if (std.ascii.eqlIgnoreCase(css_mod.parser.trimCss(oc_raw), "invert")) {
            extra.outline.color = out.color;
        }
    }
    if (cs.get("outline-offset")) |oo_raw| {
        if (border_style.parseOutlineOffset(oo_raw, len_ctx)) |off| {
            extra.outline.offset = off;
        }
    }
}

fn extractCornerRadii(cs: *const css_mod.ComputedStyle, len_ctx: css_mod.LengthContext) corner_radii.CornerRadiiSpec {
    var radii: corner_radii.CornerRadiiSpec = .{};
    var has_longhand = false;
    if (cs.get("border-top-left-radius")) |v| {
        radii.tl = corner_radii.parseCornerRadiusValue(v, len_ctx);
        has_longhand = true;
    }
    if (cs.get("border-top-right-radius")) |v| {
        radii.tr = corner_radii.parseCornerRadiusValue(v, len_ctx);
        has_longhand = true;
    }
    if (cs.get("border-bottom-right-radius")) |v| {
        radii.br = corner_radii.parseCornerRadiusValue(v, len_ctx);
        has_longhand = true;
    }
    if (cs.get("border-bottom-left-radius")) |v| {
        radii.bl = corner_radii.parseCornerRadiusValue(v, len_ctx);
        has_longhand = true;
    }
    if (!has_longhand) {
        if (cs.get("border-radius")) |sh| {
            radii = corner_radii.parseBorderRadiusShorthand(sh, len_ctx);
        }
    }
    return radii;
}

fn extractBorderStyles(cs: *const css_mod.ComputedStyle) border_style.BorderEdgeStyles {
    var styles: border_style.BorderEdgeStyles = .{};
    if (cs.get("border-style")) |sh| {
        if (border_style.parseBorderStyleShorthand(sh)) |parsed| {
            styles = parsed;
        }
    }
    if (cs.get("border-top-style")) |v| {
        if (border_style.parseBorderLineStyle(v)) |s| styles.top = s;
    }
    if (cs.get("border-right-style")) |v| {
        if (border_style.parseBorderLineStyle(v)) |s| styles.right = s;
    }
    if (cs.get("border-bottom-style")) |v| {
        if (border_style.parseBorderLineStyle(v)) |s| styles.bottom = s;
    }
    if (cs.get("border-left-style")) |v| {
        if (border_style.parseBorderLineStyle(v)) |s| styles.left = s;
    }
    return styles;
}

fn getBorderEdgePx(cs: *const css_mod.ComputedStyle, prop: []const u8, fallback: f32, ctx: css_mod.LengthContext) f32 {
    if (cs.get(prop)) |raw| {
        if (border_style.parseBorderWidthToken(raw, ctx)) |px| return px;
    }
    return @max(0.0, fallback);
}
