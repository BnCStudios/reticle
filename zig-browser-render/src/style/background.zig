const css_mod = @import("css");
const page_mod = @import("../page.zig");
const image_fit = @import("../image_fit.zig");
const gradient = @import("../gradient.zig");
const background_image = @import("../background_image.zig");
const page_images = @import("../page_images.zig");
const style_map = @import("../style_map.zig");
const convert = @import("convert.zig");

const RenderError = page_mod.RenderError;
const max_gradients = page_mod.max_gradients;
const loadImageFromSrc = page_images.loadImageFromSrc;
const StyleMap = style_map.StyleMap;
const resolveColorValue = convert.resolveColorValue;

pub fn map(m: *StyleMap) RenderError!void {
    const page = m.page;
    const options = m.options;
    const cs = m.cs;
    const len_ctx = m.len_ctx;
    const scheme = m.scheme;
    const out = &m.out;
    const extra = &m.extra;

    if (cs.getColorForScheme("background-color", scheme)) |cv| {
        out.background_color = resolveColorValue(cv, out.color);
    }
    if (firstLayer(cs.get("background-image"))) |bg_raw| {
        if (gradient.parseBackgroundGradientWithScheme(bg_raw, out.color, len_ctx, scheme)) |grad| {
            if (page.gradients.items.len < max_gradients) {
                const gi: u32 = @intCast(page.gradients.items.len);
                try page.gradients.append(page.allocator, grad);
                extra.gradient_index = gi;
                if (!out.background_color.isVisible()) {
                    // Emit a background display command at the exact stacking slot
                    // while skipping solid fill in raster.zig.
                    extra.has_solid_bg = false;
                    out.background_color = .{ .r = 0, .g = 0, .b = 0, .a = 1 };
                }
            }
        } else if (background_image.extractCssUrl(bg_raw)) |bg_url| {
            if (try loadImageFromSrc(page, options, bg_url, null, null)) |decoded| {
                extra.bg_image.image_id = decoded.id;
                if (!out.background_color.isVisible()) {
                    extra.has_solid_bg = false;
                    out.background_color = .{ .r = 0, .g = 0, .b = 0, .a = 1 };
                }
            }
        }
    }
    if (firstLayer(cs.get("background-repeat"))) |br| {
        extra.bg_image.repeat = background_image.parseBackgroundRepeat(br);
    }
    if (firstLayer(cs.get("background-size"))) |bs| {
        extra.bg_image.size = background_image.parseBackgroundSize(bs, len_ctx);
    }
    if (firstLayer(cs.get("background-position"))) |bp| {
        extra.bg_image.position = image_fit.parsePosition2D(bp, len_ctx, image_fit.Position2D.top_left);
    }
}

/// Only one layer is painted.
fn firstLayer(list: ?[]const u8) ?[]const u8 {
    const text = list orelse return null;
    return if (css_mod.parser.findTopLevelComma(text)) |comma| text[0..comma] else text;
}
