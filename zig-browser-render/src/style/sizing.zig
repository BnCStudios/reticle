const std = @import("std");
const style_map = @import("../style_map.zig");
const convert = @import("convert.zig");

const StyleMap = style_map.StyleMap;
const getEdgePx = convert.getEdgePx;
const parseLayoutLength = convert.parseLayoutLength;

pub fn map(m: *StyleMap) void {
    const cs = m.cs;
    const len_ctx = m.len_ctx;
    const out = &m.out;

    if (cs.get("box-sizing")) |bs| {
        if (std.ascii.eqlIgnoreCase(bs, "border-box")) out.box_sizing = .border_box;
    }
    if (cs.get("width")) |v| out.width = parseLayoutLength(v, len_ctx);
    if (cs.get("height")) |v| out.height = parseLayoutLength(v, len_ctx);
    if (cs.get("min-width")) |v| out.min_width = parseLayoutLength(v, len_ctx);
    if (cs.get("max-width")) |v| out.max_width = parseLayoutLength(v, len_ctx);
    if (cs.get("min-height")) |v| out.min_height = parseLayoutLength(v, len_ctx);
    if (cs.get("max-height")) |v| out.max_height = parseLayoutLength(v, len_ctx);
    out.margin = .{
        .top = getEdgePx(cs, "margin-top", len_ctx),
        .right = getEdgePx(cs, "margin-right", len_ctx),
        .bottom = getEdgePx(cs, "margin-bottom", len_ctx),
        .left = getEdgePx(cs, "margin-left", len_ctx),
    };
    out.padding = .{
        .top = @max(0.0, getEdgePx(cs, "padding-top", len_ctx)),
        .right = @max(0.0, getEdgePx(cs, "padding-right", len_ctx)),
        .bottom = @max(0.0, getEdgePx(cs, "padding-bottom", len_ctx)),
        .left = @max(0.0, getEdgePx(cs, "padding-left", len_ctx)),
    };
}
