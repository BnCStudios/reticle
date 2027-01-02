const std = @import("std");
const css_mod = @import("css");
const layout_mod = @import("layout");
const style_map = @import("../style_map.zig");
const convert = @import("convert.zig");

const StyleMap = style_map.StyleMap;
const lengthOf = convert.lengthOf;

pub fn map(m: *StyleMap) std.mem.Allocator.Error!void {
    const cs = m.cs;
    const parent_pointer_events = m.parent_pointer_events;
    const out = &m.out;

    const display = css_mod.parser.trimCss(cs.getOrInitial("display"));
    out.display = parseDisplay(display);
    out.inline_level = for ([_][]const u8{ "inline-flex", "inline-grid", "inline-table" }) |name| {
        if (std.ascii.eqlIgnoreCase(display, name)) break true;
    } else false;
    out.starts_in_line = cs.inline_by_itself;
    out.flow_root = std.ascii.eqlIgnoreCase(display, "flow-root");
    out.writing = .{ .mode = parseWritingMode(cs.getOrInitial("writing-mode")), .rtl = std.ascii.eqlIgnoreCase(cs.getOrInitial("direction"), "rtl") };
    if (cs.get("position")) |p| {
        out.position = parsePosition(p);
    }
    if (out.position == .absolute or out.position == .fixed) {
        if (cs.get("clip")) |raw| {
            if (css_mod.values.clipRect(raw)) |edges| {
                var rect: [4]?f32 = @splat(null);
                for (edges, &rect) |edge, *px| {
                    if (edge) |length| px.* = length.toPx(m.len_ctx);
                }
                m.extra.clip_rect = rect;
            }
        }
    }
    if (cs.get("float")) |fl| {
        out.float = parseFloat(fl, out.writing.rtl);
    }
    if (cs.get("clear")) |cl| {
        out.clear = parseClear(cl, out.writing.rtl);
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
            out.collapses = tv.len == "collapse".len;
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
    out.top = try lengthOf(m, "top");
    out.right = try lengthOf(m, "right");
    out.bottom = try lengthOf(m, "bottom");
    out.left = try lengthOf(m, "left");
}

fn parseDisplay(s: []const u8) layout_mod.Display {
    const names = [_]struct { []const u8, layout_mod.Display }{
        .{ "none", .none },
        .{ "inline", .inline_flow },
        .{ "inline-block", .inline_block },
        .{ "flex", .flex },
        .{ "inline-flex", .flex },
        .{ "grid", .grid },
        .{ "inline-grid", .grid },
        .{ "table", .table },
        .{ "inline-table", .table },
        .{ "table-row-group", .table_row_group },
        .{ "table-header-group", .table_header_group },
        .{ "table-footer-group", .table_footer_group },
        .{ "table-row", .table_row },
        .{ "table-cell", .table_cell },
        .{ "table-caption", .table_caption },
        .{ "table-column", .table_column },
        .{ "table-column-group", .table_column_group },
    };
    for (names) |n| if (std.ascii.eqlIgnoreCase(s, n[0])) return n[1];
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

fn parseWritingMode(raw: []const u8) layout_mod.WritingMode {
    const s = css_mod.parser.trimCss(raw);
    const names = [_]struct { []const u8, layout_mod.WritingMode }{
        .{ "vertical-rl", .vertical_rl },
        .{ "vertical-lr", .vertical_lr },
        .{ "sideways-rl", .sideways_rl },
        .{ "sideways-lr", .sideways_lr },
        .{ "tb-rl", .vertical_rl },
        .{ "tb", .vertical_rl },
    };
    for (names) |n| if (std.ascii.eqlIgnoreCase(s, n[0])) return n[1];
    return .horizontal_tb;
}

fn parseFloat(raw: []const u8, rtl: bool) layout_mod.box.Float {
    const s = css_mod.parser.trimCss(raw);
    if (std.ascii.eqlIgnoreCase(s, "left") or std.ascii.eqlIgnoreCase(s, if (rtl) "inline-end" else "inline-start")) return .left;
    if (std.ascii.eqlIgnoreCase(s, "right") or std.ascii.eqlIgnoreCase(s, if (rtl) "inline-start" else "inline-end")) return .right;
    return .none;
}

fn parseClear(raw: []const u8, rtl: bool) layout_mod.box.Clear {
    const s = css_mod.parser.trimCss(raw);
    if (std.ascii.eqlIgnoreCase(s, "left") or std.ascii.eqlIgnoreCase(s, if (rtl) "inline-end" else "inline-start")) return .left;
    if (std.ascii.eqlIgnoreCase(s, "right") or std.ascii.eqlIgnoreCase(s, if (rtl) "inline-start" else "inline-end")) return .right;
    if (std.ascii.eqlIgnoreCase(s, "both")) return .both;
    return .none;
}

fn parseOverflow(raw: []const u8) layout_mod.Overflow {
    const s = css_mod.parser.trimCss(raw);
    if (std.ascii.eqlIgnoreCase(s, "clip")) return .clip;
    if (std.ascii.eqlIgnoreCase(s, "hidden")) return .hidden;
    if (std.ascii.eqlIgnoreCase(s, "scroll")) return .scroll;
    if (std.ascii.eqlIgnoreCase(s, "auto")) return .auto;
    return .visible;
}
