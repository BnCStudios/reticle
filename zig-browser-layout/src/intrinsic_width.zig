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
    const n = &tree.nodes.items[id];
    const s = n.style;
    if (s.display == .none) return .{};

    if (n.kind == .image) {
        const sz = sizing.resolveImageSize(s, n.intrinsic_width, n.intrinsic_height, style_mod.indefinite, style_mod.indefinite);
        return .{ .min_w = if (s.width.isRelative()) 0 else sz.w, .max_w = sz.w };
    }

    if (n.kind == .text) {
        return measureTextIntrinsicWidths(n.text, s, measurer);
    }

    if (s.display == .table) return table_columns.measureTable(tree, id, measurer, depth);

    var min_w: f32 = 0;
    var max_w: f32 = 0;
    var inline_line_max: f32 = 0;
    var inline_min: f32 = 0;

    for (n.children.items) |cid| {
        const cn = &tree.nodes.items[cid];
        const cs = cn.style;
        if (cs.display == .none) continue;
        if (cs.position == .absolute or cs.position == .fixed) continue;

        const child_iw = measureNodeIntrinsicWidths(tree, cid, measurer, depth + 1);
        const child_extra = cs.margin.horiz() + cs.border.horiz() + cs.padding.horiz();
        const c_min = if (cs.width.resolve(style_mod.indefinite)) |sw|
            (if (cs.box_sizing == .border_box) sw + cs.margin.horiz() else sw + child_extra)
        else
            child_iw.min_w + child_extra;
        const c_max = if (cs.width.resolve(style_mod.indefinite)) |sw|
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
    const font = style.textFont();
    const wraps = style.white_space == .normal or style.white_space == .pre_wrap;
    var widest_word: f32 = 0;
    var widest_line: f32 = 0;
    var line: text_measure.Extent = .{ .measurer = measurer, .font = font };
    var pieces: text_measure.Pieces = .{
        .text = text,
        .preserve = style.white_space == .pre or style.white_space == .pre_wrap,
    };
    while (pieces.next()) |piece| {
        if (piece.kind == .newline) {
            widest_line = @max(widest_line, line.width());
            line = .{ .measurer = measurer, .font = font };
            continue;
        }
        line.add(piece.text);
        if (!wraps or piece.kind != .word) continue;
        // Close to the widest character, without measuring each.
        const word = if (style.word_break == .break_all) "M" else piece.text;
        widest_word = @max(widest_word, measurer.measure(word, font).width);
    }
    widest_line = text_measure.ceilUnit(@max(widest_line, line.width()));
    if (!wraps) return .{ .min_w = widest_line, .max_w = widest_line };
    widest_word = text_measure.ceilUnit(widest_word);
    return .{ .min_w = widest_word, .max_w = @max(widest_word, widest_line) };
}
