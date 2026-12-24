const std = @import("std");
const css_v2 = @import("css_v2");
const transform = @import("../transform.zig");
const blend_mode = @import("../blend_mode.zig");
const filters = @import("../filters.zig");
const style_map = @import("../style_map.zig");

const StyleMap = style_map.StyleMap;

pub fn map(m: *StyleMap) void {
    const cs = m.cs;
    const len_ctx = m.len_ctx;
    const scheme = m.scheme;
    const out = &m.out;
    const extra = &m.extra;

    if (cs.get("opacity")) |op| {
        if (std.fmt.parseFloat(f32, css_v2.parser.trimCss(op))) |f| {
            if (std.math.isFinite(f)) out.opacity = std.math.clamp(f, 0.0, 1.0);
        } else |_| {}
    }

    // 2D CSS transforms & transform-origin.
    if (cs.get("transform")) |tr| {
        extra.transforms = transform.parseTransform(tr, len_ctx);
    }
    if (cs.get("transform-origin")) |to| {
        extra.transform_origin = transform.parseTransformOrigin(to, len_ctx);
    }

    // Blend modes, isolation, and CSS filters.
    if (cs.get("mix-blend-mode")) |mbm| {
        extra.mix_blend_mode = blend_mode.parseMixBlendMode(mbm);
    }
    if (cs.get("isolation")) |iso| {
        if (std.ascii.eqlIgnoreCase(css_v2.parser.trimCss(iso), "isolate")) {
            extra.isolation_isolate = true;
        }
    }

    // Parse filter after `color` so `drop-shadow` defaults to `currentColor`.
    if (cs.get("filter")) |flt| {
        extra.filters = filters.parseFilterWithScheme(flt, out.color, len_ctx, scheme);
    }
}
