const image_fit = @import("../image_fit.zig");
const page_mod = @import("../page.zig");
const style_map = @import("../style_map.zig");

const StyleMap = style_map.StyleMap;

pub fn map(m: *StyleMap) page_mod.RenderError!void {
    const cs = m.cs;
    const len_ctx = m.len_ctx;
    const extra = &m.extra;

    // Image surface options.
    if (cs.get("image-rendering")) |ir| {
        extra.image_rendering = image_fit.parseImageRendering(ir);
    }
    if (cs.get("object-fit")) |of| {
        extra.object_fit = image_fit.parseObjectFit(of);
    }
    if (cs.get("object-position")) |op| {
        extra.object_position = try image_fit.parsePosition2D(m.page.text_arena.allocator(), op, len_ctx, image_fit.Position2D.center);
    }
}
