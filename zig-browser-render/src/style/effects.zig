const std = @import("std");
const css_mod = @import("css");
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
        const s = css_mod.parser.trimCss(op);
        const percent = std.mem.endsWith(u8, s, "%");
        if (std.fmt.parseFloat(f32, if (percent) s[0 .. s.len - 1] else s)) |f| {
            if (std.math.isFinite(f)) out.opacity = std.math.clamp(if (percent) f / 100 else f, 0.0, 1.0);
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
        if (std.ascii.eqlIgnoreCase(css_mod.parser.trimCss(iso), "isolate")) {
            extra.isolation_isolate = true;
        }
    }

    // Parse filter after `color` so `drop-shadow` defaults to `currentColor`.
    if (cs.get("filter")) |flt| {
        extra.filters = filters.parseFilterWithScheme(flt, out.color, len_ctx, scheme);
    }
}
