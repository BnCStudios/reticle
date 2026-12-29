const std = @import("std");
const css_mod = @import("css");
const layout_mod = @import("layout");
const style_map = @import("../style_map.zig");
const convert = @import("convert.zig");

const StyleMap = style_map.StyleMap;
const lengthOf = convert.lengthOf;

pub fn map(m: *StyleMap) std.mem.Allocator.Error!void {
    const cs = m.cs;
    const out = &m.out;

    if (cs.get("flex-direction")) |fd| out.flex_direction = parseFlexDirection(fd);
    if (cs.get("flex-wrap")) |fw| {
        if (std.ascii.eqlIgnoreCase(fw, "wrap")) out.flex_wrap = .wrap;
        if (std.ascii.eqlIgnoreCase(fw, "wrap-reverse")) out.flex_wrap = .wrap_reverse;
    }
    if (cs.get("justify-content")) |jc| out.justify_content = parseJustifyContent(jc, out);
    if (cs.get("align-content")) |ac| out.align_content = parseAlignContent(ac);
    if (cs.get("align-items")) |ai| out.align_items = parseAlignItems(ai);
    if (cs.get("align-self")) |as| out.align_self = parseAlignSelf(as);
    if (cs.get("justify-items")) |ji| out.justify_items = parseAlignItems(ji);
    if (cs.get("justify-self")) |js| out.justify_self = parseAlignSelf(js);
    inline for (comptime std.meta.fieldNames(@TypeOf(out.safe))) |name| {
        const property = comptime blk: {
            var dashed = name[0..name.len].*;
            std.mem.replaceScalar(u8, &dashed, '_', '-');
            break :blk dashed;
        };
        if (cs.get(&property)) |value| @field(out.safe, name) = std.ascii.startsWithIgnoreCase(css_mod.parser.trimCss(value), "safe ");
    }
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
    out.flex_basis = try lengthOf(m, "flex-basis");
    if (cs.get("order")) |ord| {
        if (std.fmt.parseInt(i32, css_mod.parser.trimCss(ord), 10)) |o| out.order = o else |_| {}
    }
    inline for (.{ "row", "column" }) |axis| {
        switch (try lengthOf(m, axis ++ "-gap")) {
            .px => |v| @field(out, axis ++ "_gap") = @max(0.0, v),
            .pct, .calc => @field(out, "relative_" ++ axis ++ "_gap") = try lengthOf(m, axis ++ "-gap"),
            else => {},
        }
    }
}

fn parseFlexDirection(raw: []const u8) layout_mod.FlexDirection {
    const s = css_mod.parser.trimCss(raw);
    if (std.ascii.eqlIgnoreCase(s, "column")) return .column;
    if (std.ascii.eqlIgnoreCase(s, "row-reverse")) return .row_reverse;
    if (std.ascii.eqlIgnoreCase(s, "column-reverse")) return .column_reverse;
    return .row;
}

/// Without a known keyword it is `normal`, which `stretch` equals.
fn parseJustifyContent(raw: []const u8, style: *const layout_mod.LayoutStyle) layout_mod.JustifyContent {
    const s = css_mod.parser.trimCss(raw);
    const to_right = std.ascii.endsWithIgnoreCase(s, "right");
    if (to_right or std.ascii.endsWithIgnoreCase(s, "left")) {
        const starts_right = if (style.display != .flex or style.flex_direction.isRow())
            style.writing.rtl
        else if (style.writing.isVertical())
            style.writing.flipsBlock()
        else
            // The items of a column have no left and right to go to.
            return .start;
        return if (to_right == starts_right) .start else .end;
    }
    if (std.ascii.eqlIgnoreCase(s, "space-between")) return .space_between;
    if (std.ascii.eqlIgnoreCase(s, "space-around")) return .space_around;
    if (std.ascii.eqlIgnoreCase(s, "space-evenly")) return .space_evenly;
    const of_line = std.ascii.endsWithIgnoreCase(s, "flex-start") or std.ascii.endsWithIgnoreCase(s, "flex-end");
    return switch (edgeOf(s) orelse return .normal) {
        .start => if (of_line) .flex_start else .start,
        .center => .center,
        .end => if (of_line) .flex_end else .end,
    };
}

fn parseAlignContent(raw: []const u8) layout_mod.AlignContent {
    const s = css_mod.parser.trimCss(raw);
    if (std.ascii.eqlIgnoreCase(s, "space-between")) return .space_between;
    if (std.ascii.eqlIgnoreCase(s, "space-around")) return .space_around;
    if (std.ascii.eqlIgnoreCase(s, "space-evenly")) return .space_evenly;
    if (std.ascii.endsWithIgnoreCase(s, "baseline")) return .flex_start;
    const of_line = std.ascii.endsWithIgnoreCase(s, "flex-start") or std.ascii.endsWithIgnoreCase(s, "flex-end");
    return switch (edgeOf(s) orelse return .stretch) {
        .start => if (of_line) .flex_start else .start,
        .center => .center,
        .end => if (of_line) .flex_end else .end,
    };
}

fn parseAlignItems(raw: []const u8) layout_mod.AlignItems {
    const s = css_mod.parser.trimCss(raw);
    return switch (parseAlignSelf(s)) {
        .auto, .normal => .stretch,
        inline else => |mode| @field(layout_mod.AlignItems, @tagName(mode)),
    };
}

fn parseAlignSelf(raw: []const u8) layout_mod.AlignSelf {
    const s = css_mod.parser.trimCss(raw);
    if (std.ascii.eqlIgnoreCase(s, "normal")) return .normal;
    if (std.ascii.eqlIgnoreCase(s, "stretch")) return .stretch;
    if (std.ascii.endsWithIgnoreCase(s, "baseline")) return if (std.ascii.startsWithIgnoreCase(s, "last")) .last_baseline else .baseline;
    inline for (.{ .{ "self-start", .self_start }, .{ "self-end", .self_end }, .{ "left", .left }, .{ "right", .right } }) |known| {
        if (std.ascii.endsWithIgnoreCase(s, known[0])) return known[1];
    }
    const of_line = std.ascii.endsWithIgnoreCase(s, "flex-start") or std.ascii.endsWithIgnoreCase(s, "flex-end");
    return switch (edgeOf(s) orelse return .auto) {
        .start => if (of_line) .flex_start else .start,
        .center => .center,
        .end => if (of_line) .flex_end else .end,
    };
}

const Edge = enum { start, center, end };

/// The edge that an alignment names, without telling apart whose start and end it means.
fn edgeOf(value: []const u8) ?Edge {
    var words = std.mem.tokenizeAny(u8, value, " \t\r\n\x0c");
    const first = words.next() orelse return null;
    const last = words.next() orelse first;
    for ([_][]const u8{ "start", "flex-start", "flow-start", "self-start", "left" }) |k| if (std.ascii.eqlIgnoreCase(last, k)) return .start;
    for ([_][]const u8{ "end", "flex-end", "flow-end", "self-end", "right" }) |k| if (std.ascii.eqlIgnoreCase(last, k)) return .end;
    return if (std.ascii.eqlIgnoreCase(last, "center")) .center else null;
}
