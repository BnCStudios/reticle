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
    const out = &m.out;

    if (cs.get("flex-direction")) |fd| out.flex_direction = parseFlexDirection(fd);
    if (cs.get("flex-wrap")) |fw| {
        if (std.ascii.eqlIgnoreCase(fw, "wrap")) out.flex_wrap = .wrap;
    }
    if (cs.get("justify-content")) |jc| out.justify_content = parseJustifyContent(jc);
    if (cs.get("align-items")) |ai| out.align_items = parseAlignItems(ai);
    if (cs.get("align-self")) |as| out.align_self = parseAlignSelf(as);
    if (cs.get("flex-grow")) |fg| {
        if (std.fmt.parseFloat(f32, css_mod.parser.trimCss(fg))) |f| {
            if (std.math.isFinite(f) and f >= 0) out.flex_grow = f;
        } else |_| {}
    }
    if (cs.get("flex-shrink")) |fs_s| {
        if (std.fmt.parseFloat(f32, css_mod.parser.trimCss(fs_s))) |f| {
            if (std.math.isFinite(f) and f >= 0) out.flex_shrink = f;
        } else |_| {}
    }
    if (cs.get("flex-basis")) |fb| out.flex_basis = parseLayoutLength(fb, len_ctx);
    if (cs.get("order")) |ord| {
        if (std.fmt.parseInt(i32, css_mod.parser.trimCss(ord), 10)) |o| out.order = o else |_| {}
    }
    if (cs.getLengthPx("gap", len_ctx)) |g| {
        out.row_gap = @max(0.0, g);
        out.column_gap = @max(0.0, g);
    }
    if (cs.getLengthPx("row-gap", len_ctx)) |rg| out.row_gap = @max(0.0, rg);
    if (cs.getLengthPx("column-gap", len_ctx)) |cg| out.column_gap = @max(0.0, cg);
}

fn parseFlexDirection(raw: []const u8) layout_mod.FlexDirection {
    const s = css_mod.parser.trimCss(raw);
    if (std.ascii.eqlIgnoreCase(s, "column")) return .column;
    if (std.ascii.eqlIgnoreCase(s, "row-reverse")) return .row_reverse;
    if (std.ascii.eqlIgnoreCase(s, "column-reverse")) return .column_reverse;
    return .row;
}

fn parseJustifyContent(raw: []const u8) layout_mod.JustifyContent {
    const s = css_mod.parser.trimCss(raw);
    if (std.ascii.eqlIgnoreCase(s, "center")) return .center;
    if (std.ascii.eqlIgnoreCase(s, "flex-end") or std.ascii.eqlIgnoreCase(s, "end")) return .flex_end;
    if (std.ascii.eqlIgnoreCase(s, "space-between")) return .space_between;
    if (std.ascii.eqlIgnoreCase(s, "space-around")) return .space_around;
    if (std.ascii.eqlIgnoreCase(s, "space-evenly")) return .space_evenly;
    return .flex_start;
}

fn parseAlignItems(raw: []const u8) layout_mod.AlignItems {
    const s = css_mod.parser.trimCss(raw);
    if (std.ascii.eqlIgnoreCase(s, "flex-start") or std.ascii.eqlIgnoreCase(s, "start")) return .flex_start;
    if (std.ascii.eqlIgnoreCase(s, "center")) return .center;
    if (std.ascii.eqlIgnoreCase(s, "flex-end") or std.ascii.eqlIgnoreCase(s, "end")) return .flex_end;
    if (std.ascii.eqlIgnoreCase(s, "baseline")) return .baseline;
    return .stretch;
}

fn parseAlignSelf(raw: []const u8) layout_mod.AlignSelf {
    const s = css_mod.parser.trimCss(raw);
    if (std.ascii.eqlIgnoreCase(s, "stretch")) return .stretch;
    if (std.ascii.eqlIgnoreCase(s, "flex-start") or std.ascii.eqlIgnoreCase(s, "start")) return .flex_start;
    if (std.ascii.eqlIgnoreCase(s, "center")) return .center;
    if (std.ascii.eqlIgnoreCase(s, "flex-end") or std.ascii.eqlIgnoreCase(s, "end")) return .flex_end;
    if (std.ascii.eqlIgnoreCase(s, "baseline")) return .baseline;
    return .auto;
}
