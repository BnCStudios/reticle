const tree_mod = @import("tree.zig");
const box = @import("box.zig");
const text_measure = @import("text_measure.zig");
const table_columns = @import("table_columns.zig");
const sizing = @import("sizing.zig");
const style_mod = @import("style.zig");

const LayoutTree = tree_mod.LayoutTree;
const NodeId = box.NodeId;
const TextMeasurer = text_measure.TextMeasurer;
const IntrinsicWidths = table_columns.IntrinsicWidths;

/// Pure, allocation-free intrinsic min/max content width estimator for table cells
/// and shrink-to-fit boxes.
pub fn measureNodeIntrinsicWidths(
    tree: *const LayoutTree,
    id: NodeId,
    measurer: TextMeasurer,
    depth: usize,
) IntrinsicWidths {
    if (depth > box.max_depth or id >= tree.nodes.items.len) return .{};
    const n = tree.nodes.items[id];
    const s = n.style;
    if (s.display == .none) return .{};

    if (n.kind == .image) {
        const sz = sizing.resolveImageSize(s, n.intrinsic_width, n.intrinsic_height, 0, 0);
        return .{ .min_w = sz.w, .max_w = sz.w };
    }

    if (n.kind == .text) {
        return measureTextIntrinsicWidths(n.text, s, measurer);
    }

    var min_w: f32 = 0;
    var max_w: f32 = 0;
    var inline_line_max: f32 = 0;
    var inline_min: f32 = 0;

    for (n.children.items) |cid| {
        const cn = tree.nodes.items[cid];
        const cs = cn.style;
        if (cs.display == .none) continue;
        if (cs.position == .absolute or cs.position == .fixed) continue;

        const child_iw = measureNodeIntrinsicWidths(tree, cid, measurer, depth + 1);
        const child_extra = cs.margin.horiz() + cs.border.horiz() + cs.padding.horiz();
        const c_min = if (cs.width.resolve(0)) |sw|
            (if (cs.box_sizing == .border_box) sw + cs.margin.horiz() else sw + child_extra)
        else
            child_iw.min_w + child_extra;
        const c_max = if (cs.width.resolve(0)) |sw|
            (if (cs.box_sizing == .border_box) sw + cs.margin.horiz() else sw + child_extra)
        else
            child_iw.max_w + child_extra;

        const is_inline = (cn.kind == .text) or (cs.display == .inline_flow) or (cs.display == .inline_block);
        if (is_inline) {
            inline_min = @max(inline_min, c_min);
            inline_line_max += c_max;
        } else {
            min_w = @max(min_w, inline_min);
            max_w = @max(max_w, inline_line_max);
            inline_min = 0;
            inline_line_max = 0;

            min_w = @max(min_w, c_min);
            max_w = @max(max_w, c_max);
        }
    }

    min_w = @max(min_w, inline_min);
    max_w = @max(max_w, inline_line_max);
    return .{ .min_w = min_w, .max_w = @max(min_w, max_w) };
}

pub fn measureTextIntrinsicWidths(
    text: []const u8,
    style: style_mod.LayoutStyle,
    measurer: TextMeasurer,
) IntrinsicWidths {
    if (text.len == 0) return .{};

    if (style.white_space == .nowrap) {
        // Collapses whitespace runs into single space, never wraps.
        var total: f32 = 0;
        var i: usize = 0;
        while (i < text.len) {
            if (isAsciiSpace(text[i])) {
                while (i < text.len and isAsciiSpace(text[i])) : (i += 1) {}
                total += measurer.measure(" ", style.font_size).width;
            } else {
                const start = i;
                while (i < text.len and !isAsciiSpace(text[i])) : (i += 1) {}
                total += measurer.measure(text[start..i], style.font_size).width;
            }
        }
        return .{ .min_w = total, .max_w = total };
    }

    if (style.white_space == .pre) {
        var max_line: f32 = 0;
        var start: usize = 0;
        var i: usize = 0;
        while (i <= text.len) : (i += 1) {
            if (i == text.len or text[i] == '\n') {
                const w = measurer.measure(text[start..i], style.font_size).width;
                max_line = @max(max_line, w);
                start = i + 1;
            }
        }
        return .{ .min_w = max_line, .max_w = max_line };
    }

    // normal / pre_wrap: max_w is longest unbroken line, min_w is widest word (or char if break_all).
    var max_word: f32 = 0;
    var max_line: f32 = 0;
    var cur_line: f32 = 0;
    var i: usize = 0;
    while (i < text.len) {
        if (style.white_space == .pre_wrap and text[i] == '\n') {
            max_line = @max(max_line, cur_line);
            cur_line = 0;
            i += 1;
            continue;
        }
        if (isAsciiSpace(text[i])) {
            if (style.white_space == .pre_wrap) {
                const w = measurer.measure(" ", style.font_size).width;
                cur_line += w;
                i += 1;
            } else {
                while (i < text.len and isAsciiSpace(text[i])) : (i += 1) {}
                cur_line += measurer.measure(" ", style.font_size).width;
            }
        } else {
            const start = i;
            while (i < text.len and !isAsciiSpace(text[i])) : (i += 1) {}
            const word = text[start..i];
            const w = measurer.measure(word, style.font_size).width;
            cur_line += w;
            if (style.word_break == .break_all) {
                // Min width is single codepoint width.
                const cw = measurer.measure("M", style.font_size).width;
                max_word = @max(max_word, cw);
            } else {
                max_word = @max(max_word, w);
            }
        }
    }
    max_line = @max(max_line, cur_line);
    return .{ .min_w = max_word, .max_w = @max(max_word, max_line) };
}

fn isAsciiSpace(c: u8) bool {
    return c == ' ' or c == '\t' or c == '\n' or c == '\r';
}
