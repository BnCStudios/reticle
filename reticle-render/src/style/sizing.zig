const std = @import("std");
const css_mod = @import("css");
const layout_mod = @import("layout");
const style_map = @import("../style_map.zig");
const convert = @import("convert.zig");

const StyleMap = style_map.StyleMap;
const Allocator = std.mem.Allocator;
const lengthOf = convert.lengthOf;

const sides = [4][]const u8{ "top", "right", "bottom", "left" };

pub fn map(m: *StyleMap) Allocator.Error!void {
    const cs = m.cs;
    const out = &m.out;

    if (cs.get("box-sizing")) |bs| {
        if (std.ascii.eqlIgnoreCase(bs, "border-box")) out.box_sizing = .border_box;
    }
    out.width = try lengthOf(m, "width");
    out.height = try heightOf(m, "height");
    out.min_width = try lengthOf(m, "min-width");
    out.max_width = try lengthOf(m, "max-width");
    out.min_height = try heightOf(m, "min-height");
    out.max_height = try heightOf(m, "max-height");
    if (cs.get("aspect-ratio")) |raw| parseRatio(raw, out);

    var edges: layout_mod.RelativeEdges = .{};
    var relative = false;
    inline for (sides, 0..) |side, i| {
        if (cs.get("margin-" ++ side) != null) edges.margin[i] = try lengthOf(m, "margin-" ++ side);
        if (cs.get("padding-" ++ side) != null) edges.padding[i] = try lengthOf(m, "padding-" ++ side);
        if (edges.margin[i] == .auto or edges.margin[i].isRelative() or edges.padding[i].isRelative()) relative = true;
    }
    out.margin = edges.usedMargin(0);
    out.padding = edges.usedPadding(0);
    if (relative) {
        const kept = try m.page.text_arena.allocator().create(layout_mod.RelativeEdges);
        kept.* = edges;
        out.relative_edges = kept;
    }
}

fn heightOf(m: *StyleMap, property: []const u8) Allocator.Error!layout_mod.Length {
    const length = try lengthOf(m, property);
    return if (length == .stretch) .auto else length;
}

fn parseRatio(raw: []const u8, out: *layout_mod.LayoutStyle) void {
    var s = css_mod.parser.trimCss(raw);
    if (std.ascii.startsWithIgnoreCase(s, "auto")) {
        out.prefers_natural_ratio = true;
        s = css_mod.parser.trimCss(s["auto".len..]);
    } else if (std.ascii.endsWithIgnoreCase(s, "auto")) {
        out.prefers_natural_ratio = true;
        s = css_mod.parser.trimCss(s[0 .. s.len - "auto".len]);
    }
    const slash = std.mem.findScalar(u8, s, '/') orelse s.len;
    const w = std.fmt.parseFloat(f32, css_mod.parser.trimCss(s[0..slash])) catch return;
    const h = if (slash == s.len) 1 else std.fmt.parseFloat(f32, css_mod.parser.trimCss(s[slash + 1 ..])) catch return;
    const ratio = w / h;
    if (std.math.isFinite(ratio) and ratio > 0) out.aspect_ratio = ratio;
}
