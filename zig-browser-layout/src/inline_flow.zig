const std = @import("std");
const box = @import("box.zig");
const style_mod = @import("style.zig");
const tree_mod = @import("tree.zig");
const text_measure = @import("text_measure.zig");
const float_context = @import("float_context.zig");
const sizing = @import("sizing.zig");
const content_width = @import("content_width.zig");
const flow = @import("flow.zig");
const edges = @import("edges.zig");

const NodeId = box.NodeId;
const LayoutTree = tree_mod.LayoutTree;
const TextMeasurer = text_measure.TextMeasurer;
const FloatContext = float_context.FloatContext;
const LayoutError = box.LayoutError;
const resolveShrinkToFitWidth = content_width.resolveShrinkToFitWidth;
const layoutNodeWithFloats = flow.layoutNodeWithFloats;
const TextFont = text_measure.TextFont;

pub const InlineItem = struct {
    node_id: NodeId,
    is_text: bool,
    is_hard_break: bool = false,
    collapsible_ws: bool = false,
    can_wrap: bool = true,
    break_word: bool = false,
    text: []const u8 = "",
    width: f32,
    /// The part of the line that it takes, above and below the baseline.
    above: f32,
    below: f32,
    /// The painted box, which for text does not depend on the line height.
    ascent: f32,
    descent: f32,
    font: TextFont,
    color: box.Color,
    vertical_align: style_mod.VerticalAlign,

    fn height(self: *const InlineItem) f32 {
        return self.above + self.below;
    }
};

/// Text metrics together with the CSS line height.
const LineBox = struct {
    metrics: text_measure.TextMetrics,
    above: f32,
    below: f32,

    fn init(style: *const style_mod.LayoutStyle, measurer: TextMeasurer) LineBox {
        const m = measurer.measure("", style.textFont());
        const height = if (style.line_height > 0 and std.math.isFinite(style.line_height)) style.line_height else m.line_height;
        // Lines keep whole-pixel distances from the baseline. The small term
        // keeps a whole number whole that rounding made slightly less.
        const above = m.ascent + @floor((height - m.ascent - m.descent) * 0.5 + 0.001);
        return .{ .metrics = m, .above = above, .below = height - above };
    }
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
    const n = &tree.nodes.items[id];
    tree.dropLineRuns(id);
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
    edges.resolveEdges(tree, cid, content_w);
    const cn = tree.nodes.items[cid];
    if (cn.style.position == .absolute or cn.style.position == .fixed) return;
    if (cn.style.display == .none) {
        tree.syncBoxes(cid, .{});
        return;
    }

    const eff_ws = if (cn.style.white_space != .normal) cn.style.white_space else inherited_ws;
    const eff_wb = if (cn.style.word_break != .normal) cn.style.word_break else inherited_wb;
    const eff_ow = if (cn.style.overflow_wrap != .normal) cn.style.overflow_wrap else inherited_ow;

    if (cn.kind == .text) {
        tree.syncBoxes(cid, .{});
        tree.dropLineRuns(cid);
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
        const ascent: f32 = if (cn.kind == .image or clips)
            bm.h
        else if (lastLine(tree, cid, depth)) |baseline|
            std.math.clamp(baseline - bm.y, 0.0, @max(0.0, bm.h))
        else if (inner_baseline <= 0)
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
            .above = ascent,
            .below = descent,
            .ascent = ascent,
            .descent = descent,
            .font = cn.style.textFont(),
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

/// The baseline of the last line in the flow of box `id`.
fn lastLine(tree: *const LayoutTree, id: NodeId, depth: usize) ?f32 {
    if (depth > box.max_depth) return null;
    const n = &tree.nodes.items[id];
    if (n.last_run) |run| return tree.line_runs.items[run].baseline;
    var i = n.children.items.len;
    while (i > 0) {
        i -= 1;
        const child = n.children.items[i];
        const s = &tree.nodes.items[child].style;
        if (s.position == .absolute or s.position == .fixed or s.float != .none) continue;
        if (lastLine(tree, child, depth + 1)) |baseline| return baseline;
    }
    return null;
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
    const line = LineBox.init(&style, measurer);
    const can_wrap = (ws == .normal or ws == .pre_wrap);
    const preserve_ws = (ws == .pre or ws == .pre_wrap);
    const common: InlineItem = .{
        .node_id = node_id,
        .is_text = true,
        .can_wrap = can_wrap,
        .width = 0,
        .above = line.above,
        .below = line.below,
        .ascent = line.metrics.ascent,
        .descent = line.metrics.descent,
        .font = style.textFont(),
        .color = style.color,
        .vertical_align = style.vertical_align,
    };

    var pieces: text_measure.Pieces = .{ .text = text, .preserve = preserve_ws };
    while (pieces.next()) |piece| {
        var rest = piece.text;
        while (rest.len > 0) {
            if (items.items.len >= box.max_inline_items) return error.TooManyCommands;
            const by_letter = piece.kind == .word and can_wrap and wb == .break_all;
            const len = if (by_letter) utf8Step(rest, 0) else rest.len;
            var item = common;
            switch (piece.kind) {
                .newline => item.is_hard_break = true,
                .space => item.collapsible_ws = !preserve_ws,
                .word => item.break_word = can_wrap and ow == .break_word and !by_letter,
            }
            if (!item.is_hard_break) {
                item.text = rest[0..len];
                item.width = measurer.measure(item.text, item.font).width;
            }
            try items.append(allocator, item);
            rest = rest[len..];
        }
    }
}

fn utf8Step(s: []const u8, pos: usize) usize {
    if (pos >= s.len) return 0;
    const seq_len = std.unicode.utf8ByteSequenceLength(s[pos]) catch return 1;
    return if (pos + seq_len <= s.len) seq_len else s.len - pos;
}

/// As much of `text` as fits, but at least one cluster.
fn splitWordPrefix(text: []const u8, font: TextFont, max_w: f32, measurer: TextMeasurer) usize {
    const fits = measurer.clusterBefore(text, max_w + 0.001, font);
    if (fits > 0) return fits;
    var end = utf8Step(text, 0);
    // Nothing advances within a cluster.
    while (end < text.len and measurer.clusterX(text, end, font) <= 0) end += utf8Step(text, end);
    return end;
}

/// The width of a line while it is filled.
const LineWidth = struct {
    measurer: TextMeasurer,
    done: f32 = 0,
    open: ?InlineItem = null,
    /// The widths of the words alone, which differ a little from that of the
    /// text as a whole.
    rough: f32 = 0,

    fn add(self: *LineWidth, it: *const InlineItem) void {
        self.rough += it.width;
        if (self.open) |*open| {
            if (joinable(open, it)) |text| {
                open.text = text;
                return;
            }
            self.done += self.widthOf(open);
        }
        self.open = it.*;
    }

    fn hasRoom(self: *const LineWidth, it: *const InlineItem, available: f32) bool {
        if (self.rough + it.width <= available) return true;
        if (!it.is_text) return false;
        var longer = self.*;
        longer.add(it);
        return longer.done + longer.widthOf(&longer.open.?) <= available;
    }

    /// Whether the line, with its texts joined, does not fit.
    fn exceeds(measurer: TextMeasurer, line: []const InlineItem, available: f32) bool {
        var rounded: f32 = 0;
        for (line) |it| rounded += it.width;
        if (rounded <= available) return false;
        var exact: f32 = 0;
        for (line) |it| exact += if (it.is_text) measurer.measure(it.text, it.font).width else it.width;
        return exact > available;
    }

    fn widthOf(self: *const LineWidth, it: *const InlineItem) f32 {
        return if (it.is_text) self.measurer.measure(it.text, it.font).width else it.width;
    }
};

fn trimEnd(line: *std.ArrayList(InlineItem)) void {
    while (line.items.len > 0 and line.items[line.items.len - 1].collapsible_ws) _ = line.pop();
}

fn joinable(a: *const InlineItem, b: *const InlineItem) ?[]const u8 {
    if (!a.is_text or !b.is_text or a.node_id != b.node_id) return null;
    return text_measure.joined(a.text, b.text);
}

/// Makes one item of neighbouring words, so that they are painted as they were
/// measured, and gives every text its final width.
fn joinText(line: *std.ArrayList(InlineItem), measurer: TextMeasurer) void {
    var kept: usize = 0;
    for (line.items) |it| {
        if (kept > 0) if (joinable(&line.items[kept - 1], &it)) |text| {
            line.items[kept - 1].text = text;
            continue;
        };
        line.items[kept] = it;
        kept += 1;
    }
    line.shrinkRetainingCapacity(kept);
    for (line.items, 0..) |*it, i| {
        if (!it.is_text) continue;
        it.width = measurer.measure(it.text, it.font).width;
        const last = i + 1 == kept or line.items[i + 1].node_id != it.node_id;
        if (last) it.width = text_measure.ceilUnit(it.width);
    }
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
    const strut = LineBox.init(&parent_style, measurer);
    const min_lh = @max(0.0, strut.above + strut.below);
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
            const it = items.items[idx];
            const above = @max(strut.above, it.above);
            if (first_line_baseline == null) first_line_baseline = cur_y + above;
            cur_y += @max(0.0, above + @max(strut.below, it.below));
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
        const first = idx;
        var measured: LineWidth = .{ .measurer = measurer };
        var hit_hard_break = false;

        while (idx < items.items.len) {
            const it = items.items[idx];
            if (it.is_hard_break) {
                idx += 1;
                hit_hard_break = true;
                break;
            }

            if (it.can_wrap and line_avail_w > 0 and line_items.items.len > 0 and !measured.hasRoom(&it, line_avail_w + 0.001)) {
                break;
            }

            // Overflow-wrap: break_word on an oversized single word at start of line.
            if (line_items.items.len == 0 and it.is_text and it.break_word and line_avail_w > 0 and it.width > line_avail_w + 0.001 and it.text.len > 0) {
                const split_at = splitWordPrefix(it.text, it.font, line_avail_w, measurer);
                if (split_at < it.text.len) {
                    var head_item = it;
                    head_item.text = it.text[0..split_at];
                    head_item.width = measurer.clusterX(it.text, split_at, it.font);
                    try line_items.append(tree.allocator, head_item);

                    items.items[idx].text = it.text[split_at..];
                    items.items[idx].width = @max(0.0, it.width - head_item.width);
                    break;
                }
            }

            try line_items.append(tree.allocator, it);
            measured.add(&it);
            idx += 1;
        }

        trimEnd(&line_items);
        if (line_items.items.len == 0 and !hit_hard_break) continue;

        var taken = line_items.items.len;
        joinText(&line_items, measurer);
        // Words can be wider together than one by one.
        while (line_avail_w > 0 and taken > 1 and items.items[first + taken - 1].can_wrap and
            LineWidth.exceeds(measurer, line_items.items, line_avail_w + 0.001))
        {
            line_items.clearRetainingCapacity();
            try line_items.appendSlice(tree.allocator, items.items[first..][0 .. taken - 1]);
            hit_hard_break = false;
            idx = first + taken - 1;
            trimEnd(&line_items);
            taken = line_items.items.len;
            joinText(&line_items, measurer);
        }

        var above = strut.above;
        var below = strut.below;
        var line_w: f32 = 0;
        var line_h: f32 = 0;
        for (line_items.items) |*it| {
            line_w += it.width;
            if (it.vertical_align == .baseline) {
                above = @max(above, it.above);
                below = @max(below, it.below);
            } else {
                line_h = @max(line_h, it.height());
            }
        }
        line_h = @max(line_h, above + below);
        const baseline_y = cur_y + above;
        if (first_line_baseline == null) {
            first_line_baseline = baseline_y;
        }

        const align_dx: f32 = switch (parent_style.text_align) {
            .left => 0,
            .center => @floor(@max(0.0, (line_avail_w - line_w) * 0.5) * 64.0) / 64.0,
            .right => @max(0.0, line_avail_w - line_w),
        };

        var cur_x = line_x + align_dx;
        for (line_items.items) |it| {
            const item_baseline: f32 = switch (it.vertical_align) {
                .baseline => baseline_y,
                .top => cur_y + it.above,
                .bottom => cur_y + line_h - it.below,
                .middle => cur_y + (line_h - it.height()) * 0.5 + it.above,
            };
            const item_y = item_baseline - it.ascent;

            if (it.is_text) {
                const height = it.ascent + it.descent;
                try tree.addLineRun(.{
                    .node_id = it.node_id,
                    .text = it.text,
                    .x = cur_x,
                    .y = item_y,
                    .width = it.width,
                    .height = height,
                    .baseline = item_baseline,
                    .font = it.font,
                    .color = it.color,
                });
                expandNodeBounds(tree, it.node_id, cur_x, item_y, it.width, height);
                propagateInlineAncestorBounds(tree, parent_id, it.node_id, cur_x, item_y, it.width, height);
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
