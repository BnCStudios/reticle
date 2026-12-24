const std = @import("std");
const css_mod = @import("css");
const layout_mod = @import("layout");
const style_map = @import("../style_map.zig");
const convert = @import("convert.zig");

const StyleMap = style_map.StyleMap;
const parseLayoutLength = convert.parseLayoutLength;

pub fn map(m: *StyleMap) void {
    const cs = m.cs;
    const len_ctx = m.len_ctx;
    const parent_pointer_events = m.parent_pointer_events;
    const out = &m.out;

    if (cs.get("display")) |d| {
        out.display = parseDisplay(d);
    }
    if (cs.get("position")) |p| {
        out.position = parsePosition(p);
    }
    if (cs.get("float")) |fl| {
        out.float = parseFloat(fl);
    }
    if (cs.get("clear")) |cl| {
        out.clear = parseClear(cl);
    }
    if (cs.get("overflow")) |ov| {
        const o = parseOverflow(ov);
        out.overflow_x = o;
        out.overflow_y = o;
    }
    if (cs.get("overflow-x")) |ov| out.overflow_x = parseOverflow(ov);
    if (cs.get("overflow-y")) |ov| out.overflow_y = parseOverflow(ov);
    if (cs.get("z-index")) |z| {
        if (std.fmt.parseInt(i32, css_mod.parser.trimCss(z), 10)) |zi| {
            out.z_index = zi;
        } else |_| {}
    }
    if (cs.get("visibility")) |vis| {
        const tv = css_mod.parser.trimCss(vis);
        if (std.ascii.eqlIgnoreCase(tv, "hidden") or std.ascii.eqlIgnoreCase(tv, "collapse")) {
            out.visible = false;
        } else if (std.ascii.eqlIgnoreCase(tv, "visible")) {
            out.visible = true;
        }
    }
    if (cs.get("pointer-events")) |pe| {
        const tpe = css_mod.parser.trimCss(pe);
        if (std.ascii.eqlIgnoreCase(tpe, "none")) {
            out.pointer_events = false;
        } else if (std.ascii.eqlIgnoreCase(tpe, "inherit")) {
            out.pointer_events = parent_pointer_events;
        } else if (std.ascii.eqlIgnoreCase(tpe, "auto") or
            std.ascii.eqlIgnoreCase(tpe, "all") or
            std.ascii.eqlIgnoreCase(tpe, "visible") or
            std.ascii.eqlIgnoreCase(tpe, "visiblepainted") or
            std.ascii.eqlIgnoreCase(tpe, "visiblefill") or
            std.ascii.eqlIgnoreCase(tpe, "visiblestroke") or
            std.ascii.eqlIgnoreCase(tpe, "painted") or
            std.ascii.eqlIgnoreCase(tpe, "fill") or
            std.ascii.eqlIgnoreCase(tpe, "stroke"))
        {
            out.pointer_events = true;
        }
    }
    if (cs.get("top")) |v| out.top = parseLayoutLength(v, len_ctx);
    if (cs.get("right")) |v| out.right = parseLayoutLength(v, len_ctx);
    if (cs.get("bottom")) |v| out.bottom = parseLayoutLength(v, len_ctx);
    if (cs.get("left")) |v| out.left = parseLayoutLength(v, len_ctx);
}

fn parseDisplay(raw: []const u8) layout_mod.Display {
    const s = css_mod.parser.trimCss(raw);
    if (std.ascii.eqlIgnoreCase(s, "none")) return .none;
    if (std.ascii.eqlIgnoreCase(s, "inline")) return .inline_flow;
    if (std.ascii.eqlIgnoreCase(s, "inline-block")) return .inline_block;
    if (std.ascii.eqlIgnoreCase(s, "flex") or std.ascii.eqlIgnoreCase(s, "inline-flex")) return .flex;
    if (std.ascii.eqlIgnoreCase(s, "grid") or std.ascii.eqlIgnoreCase(s, "inline-grid")) return .grid;
    if (std.ascii.eqlIgnoreCase(s, "table")) return .table;
    if (std.ascii.eqlIgnoreCase(s, "table-row")) return .table_row;
    if (std.ascii.eqlIgnoreCase(s, "table-cell")) return .table_cell;
    return .block;
}

fn parsePosition(raw: []const u8) layout_mod.Position {
    const s = css_mod.parser.trimCss(raw);
    if (std.ascii.eqlIgnoreCase(s, "relative")) return .relative;
    if (std.ascii.eqlIgnoreCase(s, "absolute")) return .absolute;
    if (std.ascii.eqlIgnoreCase(s, "fixed")) return .fixed;
    if (std.ascii.eqlIgnoreCase(s, "sticky")) return .sticky;
    return .static;
}

fn parseFloat(raw: []const u8) layout_mod.box.Float {
    const s = css_mod.parser.trimCss(raw);
    if (std.ascii.eqlIgnoreCase(s, "left")) return .left;
    if (std.ascii.eqlIgnoreCase(s, "right")) return .right;
    return .none;
}

fn parseClear(raw: []const u8) layout_mod.box.Clear {
    const s = css_mod.parser.trimCss(raw);
    if (std.ascii.eqlIgnoreCase(s, "left")) return .left;
    if (std.ascii.eqlIgnoreCase(s, "right")) return .right;
    if (std.ascii.eqlIgnoreCase(s, "both")) return .both;
    return .none;
}

fn parseOverflow(raw: []const u8) layout_mod.Overflow {
    const s = css_mod.parser.trimCss(raw);
    if (std.ascii.eqlIgnoreCase(s, "hidden") or std.ascii.eqlIgnoreCase(s, "clip")) return .hidden;
    if (std.ascii.eqlIgnoreCase(s, "scroll")) return .scroll;
    if (std.ascii.eqlIgnoreCase(s, "auto")) return .auto;
    return .visible;
}
