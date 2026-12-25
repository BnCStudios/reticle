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

    out.border_color = out.color;
    inline for (.{ "top", "right", "bottom", "left" }) |side| {
        const line = border_style.parseBorderLineStyle(cs.getOrInitial("border-" ++ side ++ "-style")) orelse .none;
        const width = if (line.isVisible()) css_mod.values.lineWidth(cs.getOrInitial("border-" ++ side ++ "-width"), len_ctx) else 0;
        @field(extra.border_styles, side) = line;
        @field(extra.border_widths, side) = width;
        @field(out.border, side) = width;
        if (cs.getColorForScheme("border-" ++ side ++ "-color", scheme)) |cv| {
            @field(extra.border_colors, side) = resolveColorValue(cv, out.color);
        } else if (width > 0) {
            @field(extra.border_colors, side) = out.color;
        }
    }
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
    if (extra.border_colors.top) |c| out.border_color = c;

    // The outline is painted outside the border box and takes no space.
    if (cs.get("outline-style")) |os_raw| {
        const tos = css_mod.parser.trimCss(os_raw);
        if (std.ascii.eqlIgnoreCase(tos, "auto")) {
            extra.outline.style = .solid;
        } else if (border_style.parseBorderLineStyle(tos)) |st| {
            extra.outline.style = st;
        }
    }
    if (cs.get("outline-width")) |ow_raw| {
        extra.outline.width = @min(css_mod.values.lineWidth(ow_raw, len_ctx), border_style.max_outline_width_px);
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
    if (cs.get("border-top-left-radius")) |v| radii.tl = corner_radii.parseCornerRadiusValue(v, len_ctx);
    if (cs.get("border-top-right-radius")) |v| radii.tr = corner_radii.parseCornerRadiusValue(v, len_ctx);
    if (cs.get("border-bottom-right-radius")) |v| radii.br = corner_radii.parseCornerRadiusValue(v, len_ctx);
    if (cs.get("border-bottom-left-radius")) |v| radii.bl = corner_radii.parseCornerRadiusValue(v, len_ctx);
    return radii;
}
