const std = @import("std");
const css_mod = @import("css");
const font_mod = @import("font");
const layout_mod = @import("layout");
const page_mod = @import("../page.zig");
const text_paint_style = @import("../text_paint_style.zig");
const style_map = @import("../style_map.zig");
const convert = @import("convert.zig");

const RenderError = page_mod.RenderError;
const StyleMap = style_map.StyleMap;
const resolveColorValue = convert.resolveColorValue;

pub fn map(m: *StyleMap) RenderError!void {
    const page = m.page;
    const cs = m.cs;
    const len_ctx = m.len_ctx;
    const scheme = m.scheme;
    const out = &m.out;
    const extra = &m.extra;

    extra.text_transform = .parse(cs.getOrInitial("text-transform"));
    if (page.fonts) |fonts| out.font = try selectFont(fonts, cs);
    if (cs.get("white-space")) |ws| {
        out.white_space = parseWhiteSpace(ws);
    }
    if (cs.get("line-height")) |lh_str| {
        if (css_mod.values.parseLength(lh_str)) |lh_len| {
            const height = lh_len.toPx(len_ctx);
            if (std.math.isFinite(height)) out.line_height = @max(0, height);
        } else if (std.fmt.parseFloat(f32, css_mod.parser.trimCss(lh_str))) |mult| {
            if (std.math.isFinite(mult) and mult >= 0) out.line_height = mult * out.font_size;
        } else |_| {}
    }
    if (cs.get("text-orientation")) |raw| {
        const orientation = css_mod.parser.trimCss(raw);
        if (std.ascii.eqlIgnoreCase(orientation, "upright")) out.text_orientation = .upright;
        if (std.ascii.eqlIgnoreCase(orientation, "sideways")) out.text_orientation = .sideways;
    }
    if (out.writing.rtl) out.text_align = .right;
    if (cs.get("text-align")) |ta| {
        const at_end = std.ascii.eqlIgnoreCase(ta, "end");
        const side = if (std.ascii.startsWithIgnoreCase(ta, "-webkit-")) ta["-webkit-".len..] else ta;
        if (std.ascii.eqlIgnoreCase(side, "center")) {
            out.text_align = .center;
        } else if (std.ascii.eqlIgnoreCase(side, "left") or std.ascii.eqlIgnoreCase(side, "right")) {
            out.text_align = if (std.ascii.eqlIgnoreCase(side, "right")) .right else .left;
        } else out.text_align = if (at_end != out.writing.rtl) .right else .left;
        out.justify = std.ascii.eqlIgnoreCase(ta, "justify");
    }
    out.letter_spacing = spacing(m, "letter-spacing");
    out.word_spacing = spacing(m, "word-spacing");
    const indent = try convert.lengthOf(m, "text-indent");
    if (indent != .auto) out.text_indent = indent;
    if (cs.get("tab-size")) |raw| {
        if (std.fmt.parseFloat(f32, css_mod.parser.trimCss(raw))) |count| {
            if (std.math.isFinite(count) and count >= 0) out.tab_size = .{ .spaces = count };
        } else |_| if (css_mod.values.parseLength(raw)) |len| {
            const px = len.toPx(len_ctx);
            if (std.math.isFinite(px) and px >= 0) out.tab_size = .{ .px = px };
        }
    }
    if (cs.get("vertical-align")) |va| {
        if (std.ascii.eqlIgnoreCase(va, "middle")) out.vertical_align = .middle else if (std.ascii.eqlIgnoreCase(va, "top")) out.vertical_align = .top else if (std.ascii.eqlIgnoreCase(va, "bottom")) out.vertical_align = .bottom else {
            out.vertical_align = .baseline;
            if (std.ascii.eqlIgnoreCase(va, "sub")) out.raise = .sub else if (std.ascii.eqlIgnoreCase(va, "super")) out.raise = .super else {
                const by = try convert.parsedLength(m, va);
                if (by != .auto) out.raise = .{ .by = by };
            }
        }
    }
    if (cs.get("word-break")) |wb| {
        if (std.ascii.eqlIgnoreCase(wb, "break-all")) out.word_break = .break_all;
        if (std.ascii.eqlIgnoreCase(wb, "break-word")) out.overflow_wrap = .break_word;
    }
    if (cs.get("overflow-wrap")) |ow| {
        if (!std.ascii.eqlIgnoreCase(ow, "normal")) out.overflow_wrap = .break_word;
    }
    if (cs.getColorForScheme("color", scheme)) |cv| {
        out.color = resolveColorValue(cv, layout_mod.Color.black);
    }

    // Text polish: text-decoration, text-shadow, text-overflow.
    if (cs.get("text-decoration-line")) |line| {
        const parts = [_][]const u8{
            line,
            cs.getOrInitial("text-decoration-style"),
            cs.getOrInitial("text-decoration-color"),
            cs.getOrInitial("text-decoration-thickness"),
        };
        const all = try std.mem.join(page.text_arena.allocator(), " ", &parts);
        extra.text_decoration = text_paint_style.parseTextDecorationWithScheme(all, out.color, len_ctx, extra.text_decoration, scheme);
    }
    if (cs.get("text-shadow")) |ts_raw| {
        const trimmed_ts = css_mod.parser.trimCss(ts_raw);
        if (std.ascii.eqlIgnoreCase(trimmed_ts, "none")) {
            extra.text_shadows = .{};
        } else {
            var tsh_buf: [text_paint_style.max_text_shadows_per_node]text_paint_style.TextShadow = undefined;
            const tsh_count = text_paint_style.parseTextShadowWithScheme(trimmed_ts, out.color, len_ctx, &tsh_buf, scheme);
            if (tsh_count > 0 and page.text_shadows.items.len + tsh_count <= text_paint_style.max_text_shadows_total) {
                const start_idx: u32 = @intCast(page.text_shadows.items.len);
                try page.text_shadows.appendSlice(page.allocator, tsh_buf[0..tsh_count]);
                extra.text_shadows = .{ .start = start_idx, .len = @intCast(tsh_count) };
            }
        }
    }
    if (cs.get("text-overflow")) |tov| {
        extra.text_overflow = text_paint_style.parseTextOverflow(tov);
    }
}

/// Zero for `normal`.
fn spacing(m: *const StyleMap, property: []const u8) f32 {
    const len = css_mod.values.parseLength(m.cs.get(property) orelse return 0) orelse return 0;
    var units = m.len_ctx;
    // A percentage is a share of the font size.
    units.percent_base = units.em_px;
    const px = len.toPx(units);
    if (!std.math.isFinite(px)) return 0;
    // Chrome counts in steps of 1/65536.
    return @trunc(std.math.clamp(px, -10_000, 10_000) * 65536) / 65536;
}

pub fn selectFont(fonts: *font_mod.Library, cs: *const css_mod.ComputedStyle) error{OutOfMemory}!u32 {
    const weight = css_mod.parser.trimCss(cs.get("font-weight") orelse "normal");
    const slant = css_mod.parser.trimCss(cs.get("font-style") orelse "normal");
    const number: u16 = if (std.ascii.eqlIgnoreCase(weight, "bold") or std.ascii.eqlIgnoreCase(weight, "bolder"))
        700
    else if (std.fmt.parseFloat(f32, weight)) |v|
        @intFromFloat(if (std.math.isFinite(v)) std.math.clamp(v, 1, 1000) else 400)
    else |_|
        400;
    const upright = slant.len == 0 or std.ascii.eqlIgnoreCase(slant, "normal");
    return fonts.select(cs.get("font-family") orelse "", number, !upright);
}

fn parseWhiteSpace(raw: []const u8) layout_mod.box.WhiteSpace {
    const s = css_mod.parser.trimCss(raw);
    if (std.ascii.eqlIgnoreCase(s, "nowrap")) return .nowrap;
    if (std.ascii.eqlIgnoreCase(s, "pre")) return .pre;
    if (std.ascii.eqlIgnoreCase(s, "pre-wrap")) return .pre_wrap;
    if (std.ascii.eqlIgnoreCase(s, "pre-line")) return .pre_line;
    if (std.ascii.eqlIgnoreCase(s, "break-spaces")) return .break_spaces;
    return .normal;
}
