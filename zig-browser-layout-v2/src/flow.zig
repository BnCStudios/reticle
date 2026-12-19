const std = @import("std");
const box = @import("box.zig");
const flex = @import("flex.zig");
const grid = @import("grid.zig");

const NodeId = box.NodeId;
const LayoutTree = box.LayoutTree;
const LayoutError = box.LayoutError;
const TextMeasurer = box.TextMeasurer;

pub fn layoutNode(
    tree: *LayoutTree,
    id: NodeId,
    containing_x: f32,
    containing_y: f32,
    containing_w: f32,
    containing_h: f32,
    measurer: TextMeasurer,
    depth: usize,
) LayoutError!void {
    if (depth > box.max_depth) return error.MaxDepthExceeded;
    if (id >= tree.nodes.items.len) return error.InvalidNode;

    tree.nodes.items[id].geom.sticky_dx = 0;
    tree.nodes.items[id].geom.sticky_dy = 0;

    const style = tree.nodes.items[id].style;
    const kind = tree.nodes.items[id].kind;
    if (style.display == .none) {
        tree.syncBoxes(id, .{ .x = containing_x, .y = containing_y, .w = 0, .h = 0 });
        return;
    }

    if (kind == .image) {
        const img_size = box.resolveImageSize(
            style,
            tree.nodes.items[id].intrinsic_width,
            tree.nodes.items[id].intrinsic_height,
            containing_w,
            containing_h,
        );
        const cx = containing_x + style.margin.left + style.border.left + style.padding.left;
        const cy = containing_y + style.margin.top + style.border.top + style.padding.top;
        tree.syncBoxes(id, .{ .x = cx, .y = cy, .w = img_size.w, .h = img_size.h });
        tree.nodes.items[id].geom.baseline = img_size.h;
        return;
    }

    const cw = resolveBlockContentWidthWithHeight(style, containing_w, containing_h);
    const cx = containing_x + style.margin.left + style.border.left + style.padding.left;
    const cy = containing_y + style.margin.top + style.border.top + style.padding.top;

    // Position the node before laying out children so children see the resolved origin.
    tree.syncBoxes(id, .{ .x = cx, .y = cy, .w = cw, .h = 0 });

    const auto_h: f32 = switch (style.display) {
        .flex => try flex.layoutFlex(tree, id, cx, cy, cw, containing_h, measurer, depth + 1),
        .grid => try grid.layoutGrid(tree, id, cx, cy, cw, containing_h, measurer, depth + 1),
        .table => try grid.layoutTable(tree, id, cx, cy, cw, containing_h, measurer, depth + 1),
        else => try layoutBlockChildren(tree, id, cx, cy, cw, containing_h, measurer, depth + 1),
    };

    const specified_h = box.contentSizeFromSpecified(style, null, style.height.resolve(containing_h)).h;
    var ch: f32 = if (specified_h) |sh|
        sh
    else if (box.resolveAspectRatioHeight(style, cw)) |ratio_h|
        (if (style.overflow_y.clips()) ratio_h else @max(auto_h, ratio_h))
    else
        auto_h;

    ch = box.clampAxis(
        ch,
        style.min_height,
        style.max_height,
        containing_h,
        style.box_sizing,
        style.padding.vert() + style.border.vert(),
    );

    tree.syncBoxes(id, .{ .x = cx, .y = cy, .w = cw, .h = ch });
    if (tree.nodes.items[id].geom.baseline <= 0) {
        tree.nodes.items[id].geom.baseline = ch;
    }

    // Track scroll_size and clamp scroll offsets independently for overflow-x / overflow-y.
    finalizeScrollBounds(tree, id, depth);
}

pub fn finalizeScrollBounds(tree: *LayoutTree, id: NodeId, depth: usize) void {
    if (id >= tree.nodes.items.len) return;
    const style = tree.nodes.items[id].style;
    if (!style.overflow_x.clips() and !style.overflow_y.clips()) return;
    const pad_rect = tree.nodes.items[id].geom.padding;
    var max_r: f32 = pad_rect.x + pad_rect.w;
    var max_b: f32 = pad_rect.y + pad_rect.h;
    accumulateScrollExtents(tree, id, &max_r, &max_b, depth);

    tree.nodes.items[id].geom.scroll_size = .{
        .w = @max(pad_rect.w, max_r - pad_rect.x),
        .h = @max(pad_rect.h, max_b - pad_rect.y),
    };
    const max_sx: f32 = if (style.overflow_x.scrolls())
        @max(0.0, tree.nodes.items[id].geom.scroll_size.w - pad_rect.w)
    else
        0.0;
    const max_sy: f32 = if (style.overflow_y.scrolls())
        @max(0.0, tree.nodes.items[id].geom.scroll_size.h - pad_rect.h)
    else
        0.0;
    tree.nodes.items[id].scroll_x = std.math.clamp(tree.nodes.items[id].scroll_x, 0.0, max_sx);
    tree.nodes.items[id].scroll_y = std.math.clamp(tree.nodes.items[id].scroll_y, 0.0, max_sy);
    tree.nodes.items[id].geom.scroll_offset = .{
        .w = tree.nodes.items[id].scroll_x,
        .h = tree.nodes.items[id].scroll_y,
    };
}

fn accumulateScrollExtents(
    tree: *const LayoutTree,
    parent_id: NodeId,
    max_r: *f32,
    max_b: *f32,
    depth: usize,
) void {
    if (depth >= box.max_depth or parent_id >= tree.nodes.items.len) return;
    for (tree.nodes.items[parent_id].children.items) |cid| {
        const cn = tree.nodes.items[cid];
        if (cn.style.display == .none) continue;
        if (cn.style.position == .absolute or cn.style.position == .fixed) continue;
        max_r.* = @max(max_r.*, cn.geom.margin.right());
        max_b.* = @max(max_b.*, cn.geom.margin.bottom());
        if (!cn.style.overflow_x.clips() or !cn.style.overflow_y.clips()) {
            var sub_r = max_r.*;
            var sub_b = max_b.*;
            accumulateScrollExtents(tree, cid, &sub_r, &sub_b, depth + 1);
            if (!cn.style.overflow_x.clips()) max_r.* = @max(max_r.*, sub_r);
            if (!cn.style.overflow_y.clips()) max_b.* = @max(max_b.*, sub_b);
        }
    }
}

pub fn resolveBlockContentWidth(style: box.LayoutStyle, containing_w: f32) f32 {
    const spec = box.contentSizeFromSpecified(style, style.width.resolve(containing_w), null);
    var cw: f32 = spec.w orelse @max(0.0, containing_w - style.margin.horiz() - style.border.horiz() - style.padding.horiz());
    cw = box.clampAxis(
        cw,
        style.min_width,
        style.max_width,
        containing_w,
        style.box_sizing,
        style.padding.horiz() + style.border.horiz(),
    );
    return cw;
}

fn resolveBlockContentWidthWithHeight(style: box.LayoutStyle, containing_w: f32, containing_h: f32) f32 {
    // Height-driven aspect-ratio sizing when `width: auto` and `height` is definite.
    if (style.width == .auto and style.height != .auto and style.effectiveAspectRatio() != null) {
        if (box.contentSizeFromSpecified(style, null, style.height.resolve(containing_h)).h) |raw_h| {
            const clamped_h = box.clampAxis(
                raw_h,
                style.min_height,
                style.max_height,
                containing_h,
                style.box_sizing,
                style.padding.vert() + style.border.vert(),
            );
            if (box.resolveAspectRatioWidth(style, clamped_h)) |ratio_w| {
                return box.clampAxis(
                    ratio_w,
                    style.min_width,
                    style.max_width,
                    containing_w,
                    style.box_sizing,
                    style.padding.horiz() + style.border.horiz(),
                );
            }
        }
    }
    return resolveBlockContentWidth(style, containing_w);
}

const InlineItem = struct {
    node_id: NodeId,
    is_text: bool,
    text: []const u8 = "",
    width: f32,
    height: f32,
    ascent: f32,
    descent: f32,
    font_size: f32,
    color: box.Color,
    vertical_align: box.VerticalAlign,
};

fn layoutBlockChildren(
    tree: *LayoutTree,
    parent_id: NodeId,
    content_x: f32,
    content_y: f32,
    content_w: f32,
    containing_h: f32,
    measurer: TextMeasurer,
    depth: usize,
) LayoutError!f32 {
    const parent_style = tree.nodes.items[parent_id].style;
    const is_root = tree.root == parent_id;
    const parent_bfc = parent_style.establishesBfc(is_root);
    const parent_blocks_top_collapse = parent_bfc or parent_style.padding.top != 0 or parent_style.border.top != 0;
    const parent_blocks_bot_collapse = parent_bfc or parent_style.padding.bottom != 0 or parent_style.border.bottom != 0;

    // Copy child IDs to avoid iterator invalidation if tree grows (it won't during layout, but safer).
    const child_count = tree.nodes.items[parent_id].children.items.len;
    if (child_count == 0) {
        if (tree.nodes.items[parent_id].kind == .text) {
            return layoutSingleTextBlock(tree, parent_id, content_x, content_y, content_w, measurer);
        }
        return 0;
    }

    var cursor_y: f32 = 0;
    var prev_margin_bottom: ?f32 = null;
    var first_block_seen = false;
    var collapsed_parent_top: f32 = 0;
    var inline_items: std.ArrayList(InlineItem) = .empty;
    defer inline_items.deinit(tree.allocator);

    var i: usize = 0;
    while (i < child_count) : (i += 1) {
        const cid = tree.nodes.items[parent_id].children.items[i];
        const cs = tree.nodes.items[cid].style;
        const ck = tree.nodes.items[cid].kind;

        if (cs.display == .none) {
            tree.syncBoxes(cid, .{ .x = content_x, .y = content_y + cursor_y, .w = 0, .h = 0 });
            continue;
        }
        if (cs.position == .absolute or cs.position == .fixed) {
            // Laid out in the positioning pass inside paint_list.zig.
            continue;
        }

        const is_inline = (ck == .text) or (cs.display == .inline_flow) or (cs.display == .inline_block);
        if (is_inline) {
            try collectInlineItem(tree, cid, content_w, containing_h, measurer, depth, &inline_items);
            continue;
        }

        // Flush any accumulated inline run before laying out a block child.
        if (inline_items.items.len > 0) {
            const lh = try flushInlineLine(tree, parent_style, content_x, content_y + cursor_y, content_w, &inline_items);
            cursor_y += lh;
            prev_margin_bottom = null;
            first_block_seen = true;
        }

        try layoutNode(tree, cid, content_x, content_y + cursor_y, content_w, containing_h, measurer, depth);

        const c_top_raw = if (tree.nodes.items[cid].collapsed_top != 0)
            tree.nodes.items[cid].collapsed_top
        else
            tree.nodes.items[cid].style.margin.top;
        const c_bot_raw = if (tree.nodes.items[cid].collapsed_bottom != 0)
            tree.nodes.items[cid].collapsed_bottom
        else
            tree.nodes.items[cid].style.margin.bottom;

        // Place child relative to cursor_y with vertical margin collapsing.
        var desired_border_y: f32 = undefined;
        if (!first_block_seen and !parent_blocks_top_collapse) {
            collapsed_parent_top = box.collapseVerticalMargins(parent_style.margin.top, c_top_raw);
            desired_border_y = content_y + cursor_y;
        } else if (prev_margin_bottom) |pmb| {
            const collapsed = box.collapseVerticalMargins(pmb, c_top_raw);
            desired_border_y = content_y + cursor_y - pmb + collapsed;
        } else {
            desired_border_y = content_y + cursor_y + c_top_raw;
        }

        const current_border_y = tree.nodes.items[cid].geom.border.y;
        const dy = desired_border_y - current_border_y;
        if (dy != 0) {
            tree.shiftSubtree(cid, 0, dy, depth);
        }

        const border_h = tree.nodes.items[cid].geom.border.h;
        cursor_y = (desired_border_y - content_y) + border_h + c_bot_raw;
        prev_margin_bottom = c_bot_raw;
        first_block_seen = true;
    }

    if (inline_items.items.len > 0) {
        const lh = try flushInlineLine(tree, parent_style, content_x, content_y + cursor_y, content_w, &inline_items);
        cursor_y += lh;
        prev_margin_bottom = null;
    }

    // Store parent-child collapsed margin metadata.
    if (!parent_blocks_top_collapse and first_block_seen) {
        tree.nodes.items[parent_id].collapsed_top = collapsed_parent_top;
    } else {
        tree.nodes.items[parent_id].collapsed_top = parent_style.margin.top;
    }

    if (!parent_blocks_bot_collapse) {
        if (prev_margin_bottom) |pmb| {
            cursor_y -= pmb;
            tree.nodes.items[parent_id].collapsed_bottom = box.collapseVerticalMargins(parent_style.margin.bottom, pmb);
        } else {
            tree.nodes.items[parent_id].collapsed_bottom = parent_style.margin.bottom;
        }
    } else {
        tree.nodes.items[parent_id].collapsed_bottom = parent_style.margin.bottom;
    }

    return @max(0.0, cursor_y);
}

fn layoutSingleTextBlock(
    tree: *LayoutTree,
    id: NodeId,
    content_x: f32,
    content_y: f32,
    content_w: f32,
    measurer: TextMeasurer,
) LayoutError!f32 {
    const n = tree.nodes.items[id];
    var items: std.ArrayList(InlineItem) = .empty;
    defer items.deinit(tree.allocator);
    try collectTextWords(tree.allocator, id, n.text, n.style, measurer, &items);
    return flushInlineLine(tree, n.style, content_x, content_y, content_w, &items);
}

fn collectInlineItem(
    tree: *LayoutTree,
    cid: NodeId,
    content_w: f32,
    containing_h: f32,
    measurer: TextMeasurer,
    depth: usize,
    items: *std.ArrayList(InlineItem),
) LayoutError!void {
    const cn = tree.nodes.items[cid];
    if (cn.kind == .text) {
        try collectTextWords(tree.allocator, cid, cn.text, cn.style, measurer, items);
        return;
    }
    if (cn.style.display == .inline_block or cn.kind == .image) {
        const iw: f32 = if (cn.kind == .image)
            box.resolveImageSize(cn.style, cn.intrinsic_width, cn.intrinsic_height, content_w, containing_h).w
        else if (cn.style.width.resolve(content_w)) |sw|
            sw
        else if (cn.style.height != .auto and cn.style.effectiveAspectRatio() != null)
            resolveBlockContentWidthWithHeight(cn.style, content_w, containing_h)
        else
            @min(content_w, 120.0);

        const avail_w = iw + cn.style.margin.horiz() + cn.style.border.horiz() + cn.style.padding.horiz();
        try layoutNode(tree, cid, 0, 0, avail_w, containing_h, measurer, depth);
        const bm = tree.nodes.items[cid].geom.margin;
        try items.append(tree.allocator, .{
            .node_id = cid,
            .is_text = false,
            .width = bm.w,
            .height = bm.h,
            .ascent = bm.h,
            .descent = 0,
            .font_size = cn.style.font_size,
            .color = cn.style.color,
            .vertical_align = cn.style.vertical_align,
        });
        return;
    }
    // Inline flow element: flatten its text children.
    for (cn.children.items) |gc| {
        try collectInlineItem(tree, gc, content_w, containing_h, measurer, depth + 1, items);
    }
}

fn collectTextWords(
    allocator: std.mem.Allocator,
    node_id: NodeId,
    text: []const u8,
    style: box.LayoutStyle,
    measurer: TextMeasurer,
    items: *std.ArrayList(InlineItem),
) LayoutError!void {
    if (text.len == 0) return;
    const lh = style.effectiveLineHeight();
    var i: usize = 0;
    while (i < text.len) {
        const start = i;
        if (text[i] == ' ' or text[i] == '\t' or text[i] == '\n' or text[i] == '\r') {
            while (i < text.len and (text[i] == ' ' or text[i] == '\t' or text[i] == '\n' or text[i] == '\r')) : (i += 1) {}
            const m = measurer.measure(" ", style.font_size);
            try items.append(allocator, .{
                .node_id = node_id,
                .is_text = true,
                .text = " ",
                .width = m.width,
                .height = @max(lh, m.line_height),
                .ascent = m.ascent,
                .descent = m.descent,
                .font_size = style.font_size,
                .color = style.color,
                .vertical_align = style.vertical_align,
            });
        } else {
            while (i < text.len and text[i] != ' ' and text[i] != '\t' and text[i] != '\n' and text[i] != '\r') : (i += 1) {}
            const word = text[start..i];
            const m = measurer.measure(word, style.font_size);
            try items.append(allocator, .{
                .node_id = node_id,
                .is_text = true,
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

fn isWhitespaceRun(item: InlineItem) bool {
    return item.is_text and item.text.len == 1 and item.text[0] == ' ';
}

fn flushInlineLine(
    tree: *LayoutTree,
    parent_style: box.LayoutStyle,
    start_x: f32,
    start_y: f32,
    max_width: f32,
    items: *std.ArrayList(InlineItem),
) LayoutError!f32 {
    defer items.clearRetainingCapacity();
    if (items.items.len == 0) return 0;

    var cur_y: f32 = start_y;
    var idx: usize = 0;
    const min_lh = parent_style.effectiveLineHeight();

    while (idx < items.items.len) {
        // Trim leading spaces at start of line.
        while (idx < items.items.len and isWhitespaceRun(items.items[idx])) : (idx += 1) {}
        if (idx >= items.items.len) break;

        const line_start = idx;
        var line_w: f32 = 0;
        var line_end = idx;
        while (line_end < items.items.len) {
            const it = items.items[line_end];
            if (line_end > line_start and max_width > 0 and line_w + it.width > max_width) {
                break;
            }
            line_w += it.width;
            line_end += 1;
        }
        // Trim trailing whitespace from line width.
        var trimmed_end = line_end;
        while (trimmed_end > line_start and isWhitespaceRun(items.items[trimmed_end - 1])) {
            trimmed_end -= 1;
            line_w -= items.items[trimmed_end].width;
        }

        const line_slice = items.items[line_start..trimmed_end];
        var max_ascent: f32 = 0;
        var max_descent: f32 = 0;
        var line_h: f32 = min_lh;
        for (line_slice) |it| {
            max_ascent = @max(max_ascent, it.ascent);
            max_descent = @max(max_descent, it.descent);
            line_h = @max(line_h, it.height);
        }
        const half_leading = @max(0.0, (line_h - (max_ascent + max_descent)) * 0.5);
        const baseline_y = cur_y + half_leading + max_ascent;

        const align_dx: f32 = switch (parent_style.text_align) {
            .left => 0,
            .center => @max(0.0, (max_width - line_w) * 0.5),
            .right => @max(0.0, max_width - line_w),
        };

        var cur_x = start_x + align_dx;
        for (line_slice) |it| {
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
                const prev_geom = tree.nodes.items[it.node_id].geom.content;
                if (prev_geom.w == 0 and prev_geom.h == 0) {
                    tree.syncBoxes(it.node_id, .{ .x = cur_x, .y = item_y, .w = it.width, .h = it.height });
                } else {
                    const x0 = @min(prev_geom.x, cur_x);
                    const y0 = @min(prev_geom.y, item_y);
                    const x1 = @max(prev_geom.right(), cur_x + it.width);
                    const y1 = @max(prev_geom.bottom(), item_y + it.height);
                    tree.syncBoxes(it.node_id, .{ .x = x0, .y = y0, .w = x1 - x0, .h = y1 - y0 });
                }
            } else {
                const cur_m = tree.nodes.items[it.node_id].geom.margin;
                tree.shiftSubtree(it.node_id, cur_x - cur_m.x, item_y - cur_m.y, 0);
            }
            cur_x += it.width;
        }

        cur_y += line_h;
        idx = line_end;
    }

    return @max(0.0, cur_y - start_y);
}
