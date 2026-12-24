const std = @import("std");
const box = @import("box.zig");
const style_mod = @import("style.zig");
const tree_mod = @import("tree.zig");
const text_measure = @import("text_measure.zig");
const float_context = @import("float_context.zig");
const sizing = @import("sizing.zig");
const content_width = @import("content_width.zig");
const flow = @import("flow.zig");

const NodeId = box.NodeId;
const LayoutTree = tree_mod.LayoutTree;
const TextMeasurer = text_measure.TextMeasurer;
const FloatContext = float_context.FloatContext;
const LayoutError = box.LayoutError;
const resolveShrinkToFitWidth = content_width.resolveShrinkToFitWidth;
const layoutNodeWithFloats = flow.layoutNodeWithFloats;

pub const InlineItem = struct {
    node_id: NodeId,
    is_text: bool,
    is_hard_break: bool = false,
    collapsible_ws: bool = false,
    can_wrap: bool = true,
    break_word: bool = false,
    text: []const u8 = "",
    width: f32,
    height: f32,
    ascent: f32,
    descent: f32,
    font_size: f32,
    color: box.Color,
    vertical_align: style_mod.VerticalAlign,
};

pub fn layoutSingleTextBlock(
    tree: *LayoutTree,
    id: NodeId,
    content_x: f32,
    content_y: f32,
    content_w: f32,
    measurer: TextMeasurer,
    float_ctx: *const FloatContext,
) LayoutError!f32 {
    const n = tree.nodes.items[id];
    var items: std.ArrayList(InlineItem) = .empty;
    defer items.deinit(tree.allocator);
    try collectTextWords(
        tree.allocator,
        id,
        n.text,
        n.style,
        n.style.white_space,
        n.style.word_break,
        n.style.overflow_wrap,
        measurer,
        &items,
    );
    return flushInlineLine(tree, id, n.style, content_x, content_y, content_w, measurer, float_ctx, &items);
}

pub fn collectInlineItem(
    tree: *LayoutTree,
    cid: NodeId,
    content_w: f32,
    containing_h: f32,
    measurer: TextMeasurer,
    depth: usize,
    inherited_ws: style_mod.WhiteSpace,
    inherited_wb: style_mod.WordBreak,
    inherited_ow: style_mod.OverflowWrap,
    items: *std.ArrayList(InlineItem),
) LayoutError!void {
    if (depth > box.max_depth) return error.MaxDepthExceeded;
    const cn = tree.nodes.items[cid];
    if (cn.style.display == .none) {
        tree.syncBoxes(cid, .{});
        return;
    }

    const eff_ws = if (cn.style.white_space != .normal) cn.style.white_space else inherited_ws;
    const eff_wb = if (cn.style.word_break != .normal) cn.style.word_break else inherited_wb;
    const eff_ow = if (cn.style.overflow_wrap != .normal) cn.style.overflow_wrap else inherited_ow;

    if (cn.kind == .text) {
        tree.syncBoxes(cid, .{});
        try collectTextWords(tree.allocator, cid, cn.text, cn.style, eff_ws, eff_wb, eff_ow, measurer, items);
        return;
    }

    if (cn.style.display == .inline_block or cn.kind == .image) {
        const avail_w: f32 = if (cn.kind == .image)
            sizing.resolveImageSize(cn.style, cn.intrinsic_width, cn.intrinsic_height, content_w, containing_h).w +
                cn.style.margin.horiz() + cn.style.border.horiz() + cn.style.padding.horiz()
        else if (cn.style.width != .auto)
            content_w
        else blk: {
            const stf_cw = resolveShrinkToFitWidth(tree, cid, content_w, containing_h, measurer, depth);
            break :blk stf_cw + cn.style.margin.horiz() + cn.style.border.horiz() + cn.style.padding.horiz();
        };

        try layoutNodeWithFloats(tree, cid, 0, 0, avail_w, containing_h, measurer, depth, null);
        const bm = tree.nodes.items[cid].geom.margin;
        const inner_baseline = tree.nodes.items[cid].geom.baseline;
        const clips = cn.style.overflow_x.clips() or cn.style.overflow_y.clips();
        const ascent: f32 = if (cn.kind == .image or clips or inner_baseline <= 0)
            bm.h
        else
            @min(bm.h, cn.style.margin.top + cn.style.border.top + cn.style.padding.top + inner_baseline);
        const descent: f32 = @max(0.0, bm.h - ascent);

        if (items.items.len >= box.max_inline_items) return error.TooManyCommands;
        try items.append(tree.allocator, .{
            .node_id = cid,
            .is_text = false,
            .can_wrap = (eff_ws == .normal or eff_ws == .pre_wrap),
            .width = bm.w,
            .height = bm.h,
            .ascent = ascent,
            .descent = descent,
            .font_size = cn.style.font_size,
            .color = cn.style.color,
            .vertical_align = cn.style.vertical_align,
        });
        return;
    }

    // Inline flow wrapper element: reset geometry so multi-line bounds accumulate cleanly.
    tree.syncBoxes(cid, .{});
    const child_count = tree.nodes.items[cid].children.items.len;
    for (0..child_count) |i| {
        const gc = tree.nodes.items[cid].children.items[i];
        try collectInlineItem(tree, gc, content_w, containing_h, measurer, depth + 1, eff_ws, eff_wb, eff_ow, items);
    }
}

fn collectTextWords(
    allocator: std.mem.Allocator,
    node_id: NodeId,
    text: []const u8,
    style: style_mod.LayoutStyle,
    ws: style_mod.WhiteSpace,
    wb: style_mod.WordBreak,
    ow: style_mod.OverflowWrap,
    measurer: TextMeasurer,
    items: *std.ArrayList(InlineItem),
) LayoutError!void {
    if (text.len == 0) return;
    const lh = style.effectiveLineHeight();
    const can_wrap = (ws == .normal or ws == .pre_wrap);
    const preserve_ws = (ws == .pre or ws == .pre_wrap);
    const break_word = can_wrap and (ow == .break_word);

    var i: usize = 0;
    while (i < text.len) {
        if (items.items.len >= box.max_inline_items) return error.TooManyCommands;

        if (preserve_ws and (text[i] == '\n' or text[i] == '\r')) {
            if (text[i] == '\r' and i + 1 < text.len and text[i + 1] == '\n') {
                i += 2;
            } else {
                i += 1;
            }
            const m = measurer.measure("", style.font_size);
            try items.append(allocator, .{
                .node_id = node_id,
                .is_text = true,
                .is_hard_break = true,
                .can_wrap = can_wrap,
                .width = 0,
                .height = @max(lh, m.line_height),
                .ascent = m.ascent,
                .descent = m.descent,
                .font_size = style.font_size,
                .color = style.color,
                .vertical_align = style.vertical_align,
            });
            continue;
        }

        if (preserve_ws and (text[i] == ' ' or text[i] == '\t')) {
            const start = i;
            i += 1;
            const slice = if (text[start] == '\t') "    " else text[start..i];
            const m = measurer.measure(slice, style.font_size);
            try items.append(allocator, .{
                .node_id = node_id,
                .is_text = true,
                .collapsible_ws = false,
                .can_wrap = can_wrap,
                .text = slice,
                .width = m.width,
                .height = @max(lh, m.line_height),
                .ascent = m.ascent,
                .descent = m.descent,
                .font_size = style.font_size,
                .color = style.color,
                .vertical_align = style.vertical_align,
            });
            continue;
        }

        if (!preserve_ws and isAsciiSpace(text[i])) {
            while (i < text.len and isAsciiSpace(text[i])) : (i += 1) {}
            const m = measurer.measure(" ", style.font_size);
            try items.append(allocator, .{
                .node_id = node_id,
                .is_text = true,
                .collapsible_ws = true,
                .can_wrap = can_wrap,
                .text = " ",
                .width = m.width,
                .height = @max(lh, m.line_height),
                .ascent = m.ascent,
                .descent = m.descent,
                .font_size = style.font_size,
                .color = style.color,
                .vertical_align = style.vertical_align,
            });
            continue;
        }

        const start = i;
        while (i < text.len and !isAsciiSpace(text[i])) : (i += 1) {}
        const word = text[start..i];

        if (can_wrap and wb == .break_all) {
            var wi: usize = 0;
            while (wi < word.len) {
                if (items.items.len >= box.max_inline_items) return error.TooManyCommands;
                const seq_len = utf8Step(word, wi);
                const ch_slice = word[wi .. wi + seq_len];
                const m = measurer.measure(ch_slice, style.font_size);
                try items.append(allocator, .{
                    .node_id = node_id,
                    .is_text = true,
                    .can_wrap = true,
                    .break_word = false,
                    .text = ch_slice,
                    .width = m.width,
                    .height = @max(lh, m.line_height),
                    .ascent = m.ascent,
                    .descent = m.descent,
                    .font_size = style.font_size,
                    .color = style.color,
                    .vertical_align = style.vertical_align,
                });
                wi += seq_len;
            }
        } else {
            const m = measurer.measure(word, style.font_size);
            try items.append(allocator, .{
                .node_id = node_id,
                .is_text = true,
                .can_wrap = can_wrap,
                .break_word = break_word,
                .text = word,
                .width = m.width,
                .height = @max(lh, m.line_height),
                .ascent = m.ascent,
                .descent = m.descent,
                .font_size = style.font_size,
                .color = style.color,
                .vertical_align = style.vertical_align,
            });
        }
    }
}

fn isAsciiSpace(c: u8) bool {
    return c == ' ' or c == '\t' or c == '\n' or c == '\r';
}

fn utf8Step(s: []const u8, pos: usize) usize {
    if (pos >= s.len) return 0;
    const seq_len = std.unicode.utf8ByteSequenceLength(s[pos]) catch return 1;
    return if (pos + seq_len <= s.len) seq_len else s.len - pos;
}

/// Finds the largest UTF-8 codepoint prefix of `text` that fits within `max_w`
/// (always returning at least one codepoint when `text.len > 0`).
fn splitWordPrefix(text: []const u8, font_size: f32, max_w: f32, measurer: TextMeasurer) usize {
    if (text.len == 0) return 0;
    const first_step = utf8Step(text, 0);
    var best = first_step;
    var pos = first_step;
    while (pos < text.len) {
        const step = utf8Step(text, pos);
        const next_pos = pos + step;
        const m = measurer.measure(text[0..next_pos], font_size);
        if (m.width > max_w + 0.001) break;
        best = next_pos;
        pos = next_pos;
    }
    return best;
}

fn expandNodeBounds(tree: *LayoutTree, id: NodeId, x: f32, y: f32, w: f32, h: f32) void {
    const prev = tree.nodes.items[id].geom.content;
    if (prev.w == 0 and prev.h == 0) {
        tree.syncBoxes(id, .{ .x = x, .y = y, .w = w, .h = h });
    } else {
        const x0 = @min(prev.x, x);
        const y0 = @min(prev.y, y);
        const x1 = @max(prev.right(), x + w);
        const y1 = @max(prev.bottom(), y + h);
        tree.syncBoxes(id, .{ .x = x0, .y = y0, .w = x1 - x0, .h = y1 - y0 });
    }
}

fn propagateInlineAncestorBounds(tree: *LayoutTree, block_parent_id: NodeId, leaf_id: NodeId, x: f32, y: f32, w: f32, h: f32) void {
    var cur = tree.nodes.items[leaf_id].parent;
    var steps: usize = 0;
    while (cur != box.invalid_node and cur != block_parent_id and steps < box.max_depth) : (steps += 1) {
        if (tree.nodes.items[cur].style.display != .inline_flow) break;
        expandNodeBounds(tree, cur, x, y, w, h);
        cur = tree.nodes.items[cur].parent;
    }
}

pub fn flushInlineLine(
    tree: *LayoutTree,
    parent_id: NodeId,
    parent_style: style_mod.LayoutStyle,
    start_x: f32,
    start_y: f32,
    max_width: f32,
    measurer: TextMeasurer,
    float_ctx: *const FloatContext,
    items: *std.ArrayList(InlineItem),
) LayoutError!f32 {
    defer items.clearRetainingCapacity();
    if (items.items.len == 0) return 0;

    var cur_y: f32 = start_y;
    var idx: usize = 0;
    const min_lh = parent_style.effectiveLineHeight();
    var first_line_baseline: ?f32 = null;

    var line_items: std.ArrayList(InlineItem) = .empty;
    defer line_items.deinit(tree.allocator);

    var safety_lines: usize = 0;
    while (idx < items.items.len and safety_lines < box.max_line_runs) : (safety_lines += 1) {
        // Trim leading collapsible spaces at the start of a line.
        while (idx < items.items.len and items.items[idx].collapsible_ws) : (idx += 1) {}
        if (idx >= items.items.len) break;

        // Handle explicit hard newline (`\n` in `pre` / `pre_wrap`).
        if (items.items[idx].is_hard_break) {
            const hb_h = @max(min_lh, items.items[idx].height);
            if (first_line_baseline == null) {
                const hl = @max(0.0, (hb_h - (items.items[idx].ascent + items.items[idx].descent)) * 0.5);
                first_line_baseline = cur_y + hl + items.items[idx].ascent;
            }
            cur_y += hb_h;
            idx += 1;
            continue;
        }

        // Determine available horizontal span at cur_y around active floats.
        var span = float_ctx.availableSpan(cur_y, min_lh, start_x, max_width);
        var line_x = span.left_x;
        var line_avail_w = span.right_x - span.left_x;

        // If the first item won't fit alongside intruding floats, drop below the nearest float.
        var drop_iters: usize = 0;
        while (span.next_y != null and drop_iters < box.max_floats_per_bfc) : (drop_iters += 1) {
            const first_it = items.items[idx];
            const first_fits = (first_it.width <= line_avail_w + 0.001) or (first_it.break_word and line_avail_w > 0);
            if (first_fits) break;
            const ny = span.next_y.?;
            if (ny <= cur_y) break;
            cur_y = ny;
            span = float_ctx.availableSpan(cur_y, min_lh, start_x, max_width);
            line_x = span.left_x;
            line_avail_w = span.right_x - span.left_x;
        }

        line_items.clearRetainingCapacity();
        var line_w: f32 = 0;
        var hit_hard_break = false;

        while (idx < items.items.len) {
            const it = items.items[idx];
            if (it.is_hard_break) {
                idx += 1;
                hit_hard_break = true;
                break;
            }

            if (it.can_wrap and line_avail_w > 0 and line_items.items.len > 0 and line_w + it.width > line_avail_w + 0.001) {
                break;
            }

            // Overflow-wrap: break_word on an oversized single word at start of line.
            if (line_items.items.len == 0 and it.is_text and it.break_word and line_avail_w > 0 and it.width > line_avail_w + 0.001 and it.text.len > 0) {
                const split_at = splitWordPrefix(it.text, it.font_size, line_avail_w, measurer);
                if (split_at > 0 and split_at < it.text.len) {
                    const head_text = it.text[0..split_at];
                    const tail_text = it.text[split_at..];
                    const hm = measurer.measure(head_text, it.font_size);
                    const tm = measurer.measure(tail_text, it.font_size);

                    var head_item = it;
                    head_item.text = head_text;
                    head_item.width = hm.width;
                    try line_items.append(tree.allocator, head_item);
                    line_w += head_item.width;

                    items.items[idx].text = tail_text;
                    items.items[idx].width = tm.width;
                    break;
                }
            }

            try line_items.append(tree.allocator, it);
            line_w += it.width;
            idx += 1;
        }

        // Trim trailing collapsible whitespace from line width.
        while (line_items.items.len > 0 and line_items.items[line_items.items.len - 1].collapsible_ws) {
            const removed = line_items.pop().?;
            line_w -= removed.width;
        }

        if (line_items.items.len == 0 and !hit_hard_break) continue;

        var max_ascent: f32 = 0;
        var max_descent: f32 = 0;
        var line_h: f32 = min_lh;
        for (line_items.items) |it| {
            if (it.vertical_align == .baseline) {
                max_ascent = @max(max_ascent, it.ascent);
                max_descent = @max(max_descent, it.descent);
            }
            line_h = @max(line_h, it.height);
        }
        line_h = @max(line_h, max_ascent + max_descent);

        const half_leading = @max(0.0, (line_h - (max_ascent + max_descent)) * 0.5);
        const baseline_y = cur_y + half_leading + max_ascent;
        if (first_line_baseline == null) {
            first_line_baseline = baseline_y;
        }

        const align_dx: f32 = switch (parent_style.text_align) {
            .left => 0,
            .center => @max(0.0, (line_avail_w - line_w) * 0.5),
            .right => @max(0.0, line_avail_w - line_w),
        };

        var cur_x = line_x + align_dx;
        for (line_items.items) |it| {
            const item_y: f32 = switch (it.vertical_align) {
                .baseline => baseline_y - it.ascent,
                .top => cur_y,
                .bottom => cur_y + line_h - it.height,
                .middle => cur_y + (line_h - it.height) * 0.5,
            };

            if (it.is_text) {
                try tree.addLineRun(.{
                    .node_id = it.node_id,
                    .text = it.text,
                    .x = cur_x,
                    .y = item_y,
                    .width = it.width,
                    .height = it.height,
                    .baseline = item_y + it.ascent,
                    .font_size = it.font_size,
                    .color = it.color,
                });
                expandNodeBounds(tree, it.node_id, cur_x, item_y, it.width, it.height);
                propagateInlineAncestorBounds(tree, parent_id, it.node_id, cur_x, item_y, it.width, it.height);
            } else {
                const cur_m = tree.nodes.items[it.node_id].geom.margin;
                tree.shiftSubtree(it.node_id, cur_x - cur_m.x, item_y - cur_m.y, 0);
                const placed_m = tree.nodes.items[it.node_id].geom.margin;
                propagateInlineAncestorBounds(tree, parent_id, it.node_id, placed_m.x, placed_m.y, placed_m.w, placed_m.h);
            }
            cur_x += it.width;
        }

        cur_y += line_h;
    }

    if (first_line_baseline) |bl| {
        if (tree.nodes.items[parent_id].geom.baseline <= 0) {
            tree.nodes.items[parent_id].geom.baseline = @max(0.0, bl - tree.nodes.items[parent_id].geom.content.y);
        }
    }

    return @max(0.0, cur_y - start_y);
}
