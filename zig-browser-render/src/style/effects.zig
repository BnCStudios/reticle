const std = @import("std");
const css_mod = @import("css");
const transform = @import("../transform.zig");
const blend_mode = @import("../blend_mode.zig");
const filters = @import("../filters.zig");
const style_map = @import("../style_map.zig");

const StyleMap = style_map.StyleMap;
const eql = std.ascii.eqlIgnoreCase;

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
    out.holds_fixed = holdsFixed(cs, false);
}

const makers = [_][]const u8{ "transform", "translate", "rotate", "scale", "perspective", "filter", "backdrop-filter" };

/// Whether a box with this style, unless it is part of a line, is the containing block of the fixed
/// boxes in it (CSS Transforms 1, 3; Filter Effects 1, 5; CSS Containment 2, 3; CSS Will Change 1, 3).
/// A filter on the root element leaves them to the viewport.
pub fn holdsFixed(cs: *const css_mod.ComputedStyle, is_root: bool) bool {
    const display = cs.getOrInitial("display");
    if (eql(display, "inline") or eql(display, "contents")) return false;
    for (&makers) |name| {
        if (is_root and std.mem.endsWith(u8, name, "filter")) continue;
        if (cs.get(name)) |value| if (!eql(css_mod.parser.trimCss(value), "none")) return true;
    }
    return names(cs.get("contain"), &.{ "layout", "paint", "strict", "content" }) or
        names(cs.get("will-change"), if (is_root) makers[0..5] else &makers);
}

fn names(value: ?[]const u8, words: []const []const u8) bool {
    var given = std.mem.tokenizeAny(u8, value orelse return false, ", \t\r\n\x0c");
    while (given.next()) |one| for (words) |word| if (eql(one, word)) return true;
    return false;
}
