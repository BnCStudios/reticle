const std = @import("std");
const css_mod = @import("css");
const style_map = @import("../style_map.zig");

const StyleMap = style_map.StyleMap;

pub fn map(m: *StyleMap) void {
    const cs = m.cs;
    const out = &m.out;

    if (std.ascii.eqlIgnoreCase(cs.getOrInitial("table-layout"), "fixed")) out.table_layout = .fixed;
    if (std.ascii.eqlIgnoreCase(cs.getOrInitial("border-collapse"), "collapse")) out.border_collapse = .collapse;
    if (std.ascii.eqlIgnoreCase(cs.getOrInitial("caption-side"), "bottom")) out.caption_side = .bottom;
    if (out.border_collapse == .separate and std.ascii.eqlIgnoreCase(cs.getOrInitial("empty-cells"), "hide")) m.extra.hides_if_empty = true;
    if (cs.get("border-spacing")) |raw| {
        var words = std.mem.tokenizeAny(u8, raw, " \t\r\n\x0c");
        const x = css_mod.values.parseLength(words.next() orelse return) orelse return;
        const y = css_mod.values.parseLength(words.next() orelse raw) orelse x;
        out.border_spacing_x = @max(0, x.toPx(m.len_ctx));
        out.border_spacing_y = @max(0, y.toPx(m.len_ctx));
    }
}
