const std = @import("std");
const box = @import("box.zig");
const style_mod = @import("style.zig");
const tree_mod = @import("tree.zig");
const text_measure = @import("text_measure.zig");
const float_context = @import("float_context.zig");
const FloatRun = @import("float_run.zig").FloatRun;
const content_width = @import("content_width.zig");
const flow = @import("flow.zig");
const frames = @import("frames.zig");
const baseline_mod = @import("baseline.zig");
const bidi_order = @import("bidi_order.zig");
const edges = @import("edges.zig");
const inline_items = @import("inline_items.zig");

const NodeId = box.NodeId;
const LayoutTree = tree_mod.LayoutTree;
const TextMeasurer = text_measure.TextMeasurer;
const FloatContext = float_context.FloatContext;
const LayoutError = box.LayoutError;
const resolveShrinkToFitWidth = content_width.resolveShrinkToFitWidth;
const layoutNodeWithFloats = flow.layoutNodeWithFloats;
const InlineItem = inline_items.InlineItem;
const LineBox = inline_items.LineBox;
const LineWidth = inline_items.LineWidth;

pub fn layoutSingleTextBlock(
    tree: *LayoutTree,
    id: NodeId,
    content_x: f32,
    content_y: f32,
    content_w: f32,
    measurer: TextMeasurer,
    float_ctx: *FloatContext,
) LayoutError!f32 {
    const n = &tree.nodes.items[id];
    tree.dropLineRuns(id);
    var items: std.ArrayList(InlineItem) = .empty;
    defer items.deinit(tree.allocator);
    try inline_items.appendText(tree.allocator, id, n.text, &n.style, measurer, &items);
    return flushInlineLine(tree, id, &n.style, content_x, content_y, content_w, true, measurer, float_ctx, &items, &.{}, null);
}

pub fn collectInlineItem(
    tree: *LayoutTree,
    cid: NodeId,
    content_w: f32,
    containing_h: f32,
    measurer: TextMeasurer,
    depth: usize,
    items: *std.ArrayList(InlineItem),
    start: box.Rect,
    /// How far the baseline of the box around it is above that of the line.
    raised: f32,
    /// Boxes out of flow, which take no room but start where they stand.
    out_of_flow: *std.ArrayList(NodeId),
    floats: *FloatRun,
) LayoutError!void {
    if (depth > box.max_depth) return;
    edges.resolveEdges(tree, cid, content_w);
    const cn = &tree.nodes.items[cid];
    if (cn.style.display == .none) {
        tree.syncBoxes(cid, .{});
        return;
    }
    if (cn.style.position == .absolute or cn.style.position == .fixed) return out_of_flow.append(tree.allocator, cid);
    if (cn.style.float != .none) return floats.append(cid);
    const boxes_before: u32 = @intCast(out_of_flow.items.len);
    const floats_before: u32 = @intCast(floats.ids.items.len);
    const first_item = items.items.len;
    // White space that a line break removes makes the list shorter.
    defer if (first_item < items.items.len) for (items.items[first_item..]) |*it| {
        if (it.boxes_before == 0) it.boxes_before = boxes_before;
        if (it.floats_before == 0) it.floats_before = floats_before;
    };

    if (cn.kind == .text) {
        tree.syncBoxes(cid, .{});
        tree.dropLineRuns(cid);
        try inline_items.appendText(tree.allocator, cid, cn.text, &cn.style, measurer, items);
        // Text of the block itself has nothing that it could be aligned with.
        const is_own = cn.parent == box.invalid_node or tree.nodes.items[cn.parent].style.display != .inline_flow;
        for (items.items[@min(first_item, items.items.len)..]) |*it| {
            if (is_own) it.vertical_align = .baseline;
            it.raise(raised);
        }
        return;
    }
    const own_raise = raised + raiseOf(tree, cid, measurer);

    if (cn.style.isInlineAtomic() or cn.kind == .image) {
        const avail_w: f32 = if (cn.kind == .image or cn.style.width != .auto)
            content_w
        else blk: {
            const stf_cw = try resolveShrinkToFitWidth(tree, cid, content_w, .{ .basis = containing_h }, measurer, depth);
            break :blk stf_cw + cn.style.margin.horiz() + cn.style.border.horiz() + cn.style.padding.horiz();
        };

        try layoutNodeWithFloats(tree, cid, 0, 0, avail_w, containing_h, measurer, depth, null);
        const bm = tree.nodes.items[cid].geom.margin;
        const inner = &tree.nodes.items[cid].geom;
        const clips = cn.style.overflow_x.clips() or cn.style.overflow_y.clips();
        // The line that gives the baseline may stand outside a box that is less high than its
        // content, but not outside one that scrolls it.
        const lowest: f32 = if (clips) @max(0, bm.h) else std.math.inf(f32);
        const line_style = if (cn.parent == box.invalid_node) &cn.style else &tree.nodes.items[cn.parent].style;
        const without = line_style.baselineWithout(bm.h);
        const ascent: f32 = if (cn.kind == .image or !frames.sharesLines(&tree.nodes.items[cid]))
            without
        else if (cn.style.inline_level)
            (if (firstBaseline(tree, cid, depth)) |baseline| std.math.clamp(baseline - bm.y, 0, lowest) else without)
        else if (clips)
            without
        else if (inner.has_baseline)
            std.math.clamp(baseline_mod.lastOf(inner) - bm.y, 0, lowest)
        else if (scrollerIn(tree, cid, depth)) |bottom|
            bottom - bm.y
        else if (cn.style.stands_on_border and !line_style.hasMiddleBaseline() and !line_style.flipsLines())
            inner.border.bottom() - bm.y
        else
            without;
        const descent: f32 = bm.h - ascent;

        try inline_items.append(tree.allocator, items, .{
            .node_id = cid,
            .is_text = false,
            .can_wrap = cn.parent == box.invalid_node or tree.nodes.items[cn.parent].style.white_space.wraps(),
            // Rectangles clamp negative extents, but a negative outer width
            // still pulls the next item back along the line.
            .width = inner.border.w + cn.style.margin.horiz(),
            .above = ascent,
            .below = descent,
            .ascent = ascent,
            .descent = descent,
            .font = cn.style.textFont(),
            .color = cn.style.color,
            .vertical_align = cn.style.alignmentInLine(),
        });
        if (first_item < items.items.len) items.items[first_item].raise(own_raise);
        return;
    }

    // Inline flow wrapper element: reset geometry so multi-line bounds accumulate cleanly.
    tree.syncBoxes(cid, .{});
    tree.nodes.items[cid].geom.raised = own_raise;
    // Inline margins and padding occur once, at the outer edges of the first and last
    // fragments. The content bounds themselves still come from the children.
    const child_count = cn.children.items.len;
    const left = cn.style.margin.left + cn.style.padding.left + cn.style.border.left;
    const right = cn.style.margin.right + cn.style.padding.right + cn.style.border.right;
    const use_edges = (left != 0 or right != 0) and cn.style.display == .inline_flow and !hasBlockChild(tree, cid);
    if (use_edges and left != 0) try appendEdge(tree, items, cid, left, null, floats_before);
    const content_at = items.items.len;
    for (0..child_count) |i| {
        const gc = tree.nodes.items[cid].children.items[i];
        try collectInlineItem(tree, gc, content_w, containing_h, measurer, depth + 1, items, start, own_raise, out_of_flow, floats);
    }
    if (use_edges and left != 0 and content_at < items.items.len) items.items[content_at].glued = true;
    // An empty continuation anchors positioned descendants without creating a line.
    if (!use_edges and (cn.is_continuation or cn.next_fragment != box.invalid_node)) {
        for (items.items[@min(first_item, items.items.len)..]) |it| {
            if (!it.collapsible_ws) return;
        }
        const metrics = measurer.measure("", cn.style.textFont());
        tree.syncBoxes(cid, .{ .x = start.x, .y = start.y, .h = metrics.ascent + metrics.descent });
    }
    if (use_edges and right != 0) try appendEdge(tree, items, cid, right, @intCast(out_of_flow.items.len), @intCast(floats.ids.items.len));
}

/// A block child splits the wrapper into anonymous boxes. Its block margins
/// never participate in the enclosing line.
fn hasBlockChild(tree: *const LayoutTree, id: NodeId) bool {
    for (tree.nodes.items[id].children.items) |child| {
        const n = &tree.nodes.items[child];
        if (n.kind == .text or n.kind == .image or n.style.display == .none or n.style.position == .absolute or n.style.position == .fixed or n.style.float != .none) continue;
        if (n.style.display != .inline_flow and !n.style.isInlineAtomic()) return true;
    }
    return false;
}

fn appendEdge(tree: *LayoutTree, items: *std.ArrayList(InlineItem), id: NodeId, width: f32, closing: ?u32, floats_before: u32) !void {
    const s = &tree.nodes.items[id].style;
    const at = items.items.len;
    try inline_items.append(tree.allocator, items, .{
        .node_id = id,
        .is_text = false,
        .width = width,
        // Keep the break opportunity after an atomic box. A margin alone
        // cannot introduce a break in the middle of a word.
        .boxes_before = closing orelse 0,
        .floats_before = floats_before,
        .can_wrap = closing == null and at > 0 and !items.items[at - 1].is_text and items.items[at - 1].can_wrap,
        .above = 0,
        .below = 0,
        .ascent = 0,
        .descent = 0,
        .font = s.textFont(),
        .color = s.color,
        .vertical_align = .baseline,
    });
    if (closing != null and at < items.items.len) items.items[at].glued = true;
}

/// How far a box in a line stands above the baseline of what is around it.
fn raiseOf(tree: *const LayoutTree, id: NodeId, measurer: TextMeasurer) f32 {
    const n = &tree.nodes.items[id];
    if (n.style.vertical_align != .baseline) return 0;
    const parent = if (n.parent == box.invalid_node) &n.style else &tree.nodes.items[n.parent].style;
    const up = switch (n.style.raise) {
        .by => |length| length.resolveSigned(switch (length) {
            .pct, .calc => blk: {
                const line: inline_items.LineBox = .init(&n.style, measurer);
                break :blk line.above + line.below;
            },
            else => 0,
        }) orelse 0,
        .sub => -style_mod.snap(parent.font_size / 5 + 1),
        .super => style_mod.snap(parent.font_size / 3 + 1),
    };
    return if (parent.flipsLines()) -up else up;
}

/// The baseline of a flex or grid container or a table in a line, if anything in it has one.
fn firstBaseline(tree: *const LayoutTree, id: NodeId, depth: usize) ?f32 {
    const n = &tree.nodes.items[id];
    if (n.style.display == .table) return firstLine(tree, id, depth);
    for (n.children.items) |child| {
        const s = &tree.nodes.items[child].style;
        if (s.display != .none and s.position != .absolute and s.position != .fixed) return n.geom.content.y + n.geom.baseline;
    }
    return null;
}

fn firstLine(tree: *const LayoutTree, id: NodeId, depth: usize) ?f32 {
    if (depth > box.max_depth) return null;
    const n = &tree.nodes.items[id];
    if (!frames.sharesLines(n)) return null;
    if (n.first_run) |run| return tree.line_runs.items[run].baseline;
    for (n.children.items) |child| {
        const s = &tree.nodes.items[child].style;
        if (s.position == .absolute or s.position == .fixed or s.float != .none) continue;
        if (firstLine(tree, child, depth + 1)) |baseline| return baseline;
    }
    return null;
}

/// Where the last box inside `id` that scrolls ends. Without lines, that is its baseline.
fn scrollerIn(tree: *const LayoutTree, id: NodeId, depth: usize) ?f32 {
    if (depth > box.max_depth) return null;
    const n = &tree.nodes.items[id];
    if (n.style.display != .block and n.style.display != .inline_block or !frames.sharesLines(n)) return null;
    var i = n.children.items.len;
    while (i > 0) {
        i -= 1;
        const child = &tree.nodes.items[n.children.items[i]];
        const s = &child.style;
        if (s.display == .none or s.position == .absolute or s.position == .fixed or s.float != .none) continue;
        if (s.isScrollContainer()) return child.geom.margin.bottom();
        if (scrollerIn(tree, n.children.items[i], depth + 1)) |bottom| return bottom;
    }
    return null;
}

fn isEdge(tree: *const LayoutTree, it: *const InlineItem) bool {
    if (it.is_text) return false;
    const n = &tree.nodes.items[it.node_id];
    return n.kind != .image and n.style.display == .inline_flow;
}

/// Collapse across inline edges without removing the edges themselves.
fn collapseSpaces(tree: *const LayoutTree, items: *std.ArrayList(InlineItem)) void {
    var space = false;
    var kept: usize = 0;
    for (items.items, 0..) |*it, i| {
        if (it.collapsible_ws and space) continue;
        if (!isEdge(tree, it)) space = it.collapsible_ws;
        if (kept != i) items.items[kept] = it.*;
        kept += 1;
    }
    items.shrinkRetainingCapacity(kept);
}

/// After collapsing, at most one space can occur among a line's leading
/// edges. Move only those edges so the rest of the line stays contiguous.
fn trimStart(tree: *const LayoutTree, items: []InlineItem) usize {
    for (items, 0..) |*it, i| {
        if (it.collapsible_ws) {
            if (it.glued and i + 1 < items.len) items[i + 1].glued = true;
            std.mem.copyBackwards(InlineItem, items[1..][0..i], items[0..i]);
            return 1;
        }
        if (!isEdge(tree, it)) break;
    }
    return 0;
}

/// The width of the white space that goes away if the line ends here.
fn spaceAtEnd(tree: *const LayoutTree, line: []const InlineItem) f32 {
    var i = line.len;
    while (i > 0) {
        i -= 1;
        if (line[i].collapsible_ws) return line[i].width;
        if (!isEdge(tree, &line[i])) break;
    }
    return 0;
}

fn trimEnd(tree: *const LayoutTree, line: *std.ArrayList(InlineItem), rtl: bool) void {
    // An inline edge does not end a line. A space inside its wrapper must
    // stay there when more text follows, but disappears at the line end.
    var start = line.items.len;
    while (start != 0) {
        const it = &line.items[start - 1];
        if (!it.collapsible_ws and !isEdge(tree, it)) break;
        start -= 1;
    }
    var kept = start;
    for (line.items[start..]) |it| {
        if (it.collapsible_ws) continue;
        line.items[kept] = it;
        kept += 1;
    }
    line.shrinkRetainingCapacity(kept);
    var i = line.items.len;
    while (i > 0 and line.items[i - 1].hangs) : (i -= 1) line.items[i - 1].trails = true;
    bidi_order.settleEnd(line.items, rtl);
}

/// Lets the white space at the end of a line count as text if it has room.
fn keepEnd(line: []InlineItem, available: f32) bool {
    if (line.len == 0 or !line[line.len - 1].trails) return false;
    var width: f32 = 0;
    for (line) |*it| width += it.width;
    if (width > available) return false;
    for (line) |*it| it.trails = false;
    return true;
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

/// How far a tab reaches from `position`, which counts from the start of the block.
fn tabWidth(tree: *const LayoutTree, it: *const InlineItem, block: *const style_mod.LayoutStyle, position: f32, measurer: TextMeasurer) f32 {
    return text_measure.tabWidth(tree.nodes.items[it.node_id].style.tab_size, block.textFont(), position, measurer);
}

/// Where a line starts that leaves this much free.
fn alignedStart(style: *const style_mod.LayoutStyle, free: f32) f32 {
    return switch (style.text_align) {
        .left => 0,
        .center => style_mod.snap(@max(0, free * 0.5)),
        .right => @max(0, free),
    };
}

/// Says of boxes out of flow where they would start.
const Starts = struct {
    tree: *LayoutTree,
    boxes: []const NodeId,
    /// Where blocks start.
    x: f32,
    done: usize = 0,

    /// Those before number `end` come next on the line: at `x` if they are inline, and as blocks at `block_y`.
    fn put(self: *Starts, end: usize, x: f32, y: f32, block_y: f32) void {
        while (self.done < end) : (self.done += 1) {
            const id = self.boxes[self.done];
            if (self.tree.nodes.items[id].style.starts_in_line) self.tree.setStaticPosition(id, x, y) else self.tree.setStaticPosition(id, self.x, block_y);
        }
    }
};

pub fn flushInlineLine(
    tree: *LayoutTree,
    parent_id: NodeId,
    parent_style: *const style_mod.LayoutStyle,
    start_x: f32,
    start_y: f32,
    max_width: f32,
    /// Whether nothing but floats is before these lines in their block.
    is_first: bool,
    measurer: TextMeasurer,
    float_ctx: *FloatContext,
    items: *std.ArrayList(InlineItem),
    out_of_flow: []const NodeId,
    /// The floats among the items, all of which get their place here.
    floats: ?*FloatRun,
) LayoutError!f32 {
    defer items.clearRetainingCapacity();
    // Then x runs from the right end of the lines to the left.
    const rtl = parent_style.frame.rtl;
    collapseSpaces(tree, items);
    try bidi_order.split(tree.allocator, items, measurer, rtl);

    var cur_y: f32 = start_y;
    var idx: usize = 0;
    const strut = LineBox.init(parent_style, measurer);
    const min_lh = @max(0.0, strut.above + strut.below);
    var first_line_baseline: ?f32 = null;
    var last_line_baseline: f32 = 0;
    var indent = if (is_first) parent_style.text_indent.resolveSigned(max_width) orelse 0 else 0;

    var starts: Starts = .{ .tree = tree, .boxes = out_of_flow, .x = start_x };

    var line_items: std.ArrayList(InlineItem) = .empty;
    defer line_items.deinit(tree.allocator);

    while (idx < items.items.len) {
        idx += trimStart(tree, items.items[idx..]);
        if (idx >= items.items.len) break;
        if (floats) |f| try f.placeUntil(items.items[idx].floats_before, cur_y);

        // Handle explicit hard newline (`\n` in `pre` / `pre_wrap`).
        if (items.items[idx].is_hard_break) {
            const it = items.items[idx];
            starts.put(it.boxes_before, start_x + indent, cur_y, cur_y);
            const above = @max(strut.above, it.above);
            last_line_baseline = cur_y + above;
            if (first_line_baseline == null) first_line_baseline = last_line_baseline;
            cur_y = float_ctx.clearY(it.clear, cur_y + @max(0.0, above + @max(strut.below, it.below)));
            idx += 1;
            indent = 0;
            continue;
        }

        // Determine available horizontal span at cur_y around active floats.
        var span = float_ctx.availableSpan(cur_y, min_lh, start_x, max_width);
        var line_x = span.left_x;
        var line_avail_w = span.right_x - span.left_x;

        // If the first item won't fit alongside intruding floats, drop below the nearest float.
        while (span.next_y != null) {
            const first_it = items.items[idx];
            const first_width = indent + first_it.width + bidi_order.gluedWidth(items.items[idx..]);
            const first_fits = (first_width <= line_avail_w + 0.001) or (first_it.break_word and line_avail_w > 0);
            if (first_fits) break;
            const ny = span.next_y.?;
            if (ny <= cur_y) break;
            cur_y = ny;
            span = float_ctx.availableSpan(cur_y, min_lh, start_x, max_width);
            line_x = span.left_x;
            line_avail_w = span.right_x - span.left_x;
        }

        // Relative to the text of the line, which starts after the indent.
        var avail_w = line_avail_w - indent;
        line_items.clearRetainingCapacity();
        var float_blocked = false;
        const first = idx;
        // Whether a word that is too wide has the line for itself.
        var one_word = true;
        var measured: LineWidth = .{ .measurer = measurer };
        // The break that ends the line, whose own height counts too.
        var hard_break: ?InlineItem = null;

        while (idx < items.items.len) {
            var it = items.items[idx];
            if (floats) |f| if (!float_blocked and line_items.items.len > 0 and f.done < it.floats_before) {
                // The rest of a word around a float has to fit too, if the word could go to the next line.
                const rest = if (it.glued and !one_word) it.width + bidi_order.gluedWidth(items.items[idx..]) else 0;
                if (try f.placeBeside(it.floats_before, cur_y, min_lh, indent + measured.width() - spaceAtEnd(tree, line_items.items) + rest)) {
                    span = float_ctx.availableSpan(cur_y, min_lh, start_x, max_width);
                    line_x = span.left_x;
                    avail_w = span.right_x - span.left_x - indent;
                }
                // Some may have fit before the first that has to wait for the next line.
                float_blocked = f.done < it.floats_before;
            };
            if (it.is_hard_break) {
                idx += 1;
                hard_break = it;
                break;
            }

            if (it.is_tab) {
                const tab_x = measured.tabStart();
                it.width = tabWidth(tree, &it, parent_style, indent + tab_x, measurer);
                // Tabs that touch are rounded together.
                if (idx + 1 >= items.items.len or !items.items[idx + 1].is_tab) it.width = text_measure.ceilUnit(tab_x + it.width) - tab_x;
                items.items[idx].width = it.width;
            }
            if (!it.glued and line_items.items.len > 0) {
                one_word = false;
                if (!measured.hasRoom(&it, avail_w + 0.001 - bidi_order.gluedWidth(items.items[idx..]))) break;
            }

            // Overflow-wrap: break_word on an oversized single word at start of line.
            if (it.break_word and one_word and
                if (line_items.items.len == 0) it.width > avail_w + 0.001 else !measured.hasRoom(&it, avail_w + 0.001))
            {
                const room = avail_w - measured.width();
                if (line_items.items.len > 0 and measurer.clusterBefore(it.text, room + 0.001, it.font) == 0) break;
                const split_at = inline_items.splitWordPrefix(it.text, it.font, room, measurer);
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

        trimEnd(tree, &line_items, rtl);
        if (floats) |f| if (!float_blocked and hard_break == null and idx >= items.items.len and line_items.items.len > 0) {
            var taken_w = indent;
            for (line_items.items) |*it| taken_w += if (it.trails) 0 else it.width;
            if (try f.placeBeside(f.ids.items.len, cur_y, min_lh, taken_w)) {
                span = float_ctx.availableSpan(cur_y, min_lh, start_x, max_width);
                line_x = span.left_x;
                avail_w = span.right_x - span.left_x - indent;
            }
        };
        if (line_items.items.len == 0 and hard_break == null) continue;

        var taken = line_items.items.len;
        inline_items.joinText(&line_items, measurer);
        // Words can be wider together than one by one.
        while (bidi_order.lastWord(items.items[first..][0..taken]) > 0 and
            LineWidth.exceeds(measurer, line_items.items, avail_w + 0.001))
        {
            taken = bidi_order.lastWord(items.items[first..][0..taken]);
            line_items.clearRetainingCapacity();
            try line_items.appendSlice(tree.allocator, items.items[first..][0..taken]);
            hard_break = null;
            idx = first + taken;
            trimEnd(tree, &line_items, rtl);
            taken = line_items.items.len;
            inline_items.joinText(&line_items, measurer);
        }
        // White space at the end of the text itself hangs only where it has no room.
        const is_last = hard_break != null or idx >= items.items.len;
        if (is_last and keepEnd(line_items.items, avail_w)) inline_items.joinText(&line_items, measurer);

        var above = strut.above;
        var below = strut.below;
        var line_w: f32 = 0;
        var trailing_w: f32 = 0;
        var line_h: f32 = 0;
        for (line_items.items) |*it| (if (it.trails) &trailing_w else &line_w).* += it.width;
        for ([2][]const InlineItem{ line_items.items, if (hard_break) |*it| it[0..1] else &.{} }) |part| for (part) |*it| {
            if (it.vertical_align == .baseline) {
                above = @max(above, it.above);
                below = @max(below, it.below);
            } else if (it.vertical_align == .middle) {
                line_h = @max(line_h, it.height());
            }
        };
        // What stands at an edge of the line makes room for itself at the other one.
        for (line_items.items) |*it| switch (it.vertical_align) {
            .top => below = @max(below, it.height() - above),
            .bottom => above = @max(above, it.height() - below),
            else => {},
        };
        line_h = @max(line_h, above + below);
        const baseline_y = cur_y + above;
        last_line_baseline = baseline_y;
        if (first_line_baseline == null) {
            first_line_baseline = baseline_y;
        }

        if (is_last) line_w += std.math.clamp(avail_w - line_w, 0, @max(0, trailing_w));
        const align_dx = alignedStart(parent_style, avail_w - line_w);
        if (parent_style.justify and !is_last) inline_items.justify(line_items.items, line_w, avail_w, measurer);

        bidi_order.arrange(line_items.items);
        if (rtl) std.mem.reverse(InlineItem, line_items.items);
        var cur_x = line_x + indent + align_dx;
        for (line_items.items, 0..) |it, i| {
            starts.put(it.boxes_before, cur_x, cur_y, if (i > 0) cur_y + line_h else cur_y);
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
                    .baseline = item_baseline - it.raised,
                    .raised = it.raised,
                    .mode = parent_style.frame.mode,
                    .font = it.font,
                    .color = it.color,
                });
                expandNodeBounds(tree, it.node_id, cur_x, item_y, it.width, height);
                propagateInlineAncestorBounds(tree, parent_id, it.node_id, cur_x, item_y, it.width, height);
            } else if (isEdge(tree, &it)) {
                const edge = &tree.nodes.items[it.node_id];
                if (edge.children.items.len == 0) {
                    const metrics = measurer.measure("", edge.style.textFont());
                    const x = cur_x + edge.style.margin.left + edge.style.padding.left + edge.style.border.left;
                    if (edge.geom.content.h == 0) tree.syncBoxes(it.node_id, .{ .x = x, .y = item_baseline - metrics.ascent, .h = metrics.ascent + metrics.descent });
                }
                // The wrapper's bounds come from its children. Only its ancestors include this margin.
                propagateInlineAncestorBounds(tree, parent_id, it.node_id, cur_x, item_y, it.width, 0);
            } else {
                const cur_m = tree.nodes.items[it.node_id].geom.margin;
                tree.shiftSubtree(it.node_id, cur_x - cur_m.x, item_y - cur_m.y, 0);
                tree.nodes.items[it.node_id].geom.line_ascent = baseline_y - item_y;
                const placed_m = tree.nodes.items[it.node_id].geom.margin;
                propagateInlineAncestorBounds(tree, parent_id, it.node_id, placed_m.x, placed_m.y, placed_m.w, placed_m.h);
            }
            cur_x += it.width;
        }

        const next = if (hard_break) |*it| it.boxes_before else if (idx < items.items.len) items.items[idx].boxes_before else out_of_flow.len;
        starts.put(next, cur_x, cur_y, if (line_items.items.len > 0) cur_y + line_h else cur_y);
        cur_y += line_h;
        if (hard_break) |it| cur_y = float_ctx.clearY(it.clear, cur_y);
        indent = 0;
    }

    if (floats) |f| try f.placeUntil(f.ids.items.len, cur_y);
    if (starts.done < out_of_flow.len) {
        const span = float_ctx.availableSpan(cur_y, min_lh, start_x, max_width);
        starts.put(out_of_flow.len, span.left_x + indent + alignedStart(parent_style, span.right_x - span.left_x - indent), cur_y, cur_y);
    }

    if (first_line_baseline) |bl| {
        const g = &tree.nodes.items[parent_id].geom;
        if (!g.has_baseline) g.baseline = bl - g.content.y;
        g.has_baseline = true;
        g.last_baseline = last_line_baseline - g.content.y;
    }

    return @max(0.0, cur_y - start_y);
}
