const std = @import("std");
const box = @import("box.zig");
const flex = @import("flex.zig");
const grid = @import("grid.zig");
const table = @import("table.zig");
const tree_mod = @import("tree.zig");
const text_measure = @import("text_measure.zig");
const float_context = @import("float_context.zig");
const sizing = @import("sizing.zig");
const content_width = @import("content_width.zig");
const scroll_extents = @import("scroll_extents.zig");
const inline_flow = @import("inline_flow.zig");

const LayoutTree = tree_mod.LayoutTree;
const NodeId = box.NodeId;
const TextMeasurer = text_measure.TextMeasurer;
const LayoutError = box.LayoutError;
const FloatContext = float_context.FloatContext;
const resolveNodeContentWidth = content_width.resolveNodeContentWidth;
const finalizeScrollBounds = scroll_extents.finalizeScrollBounds;
const layoutSingleTextBlock = inline_flow.layoutSingleTextBlock;
const InlineItem = inline_flow.InlineItem;
const flushInlineLine = inline_flow.flushInlineLine;
const collectInlineItem = inline_flow.collectInlineItem;
const resolveBlockContentWidthWithHeight = content_width.resolveBlockContentWidthWithHeight;
const resolveShrinkToFitWidth = content_width.resolveShrinkToFitWidth;
const FloatSide = float_context.FloatSide;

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
    return layoutNodeWithFloats(tree, id, containing_x, containing_y, containing_w, containing_h, measurer, depth, null);
}

pub fn layoutNodeWithFloats(
    tree: *LayoutTree,
    id: NodeId,
    containing_x: f32,
    containing_y: f32,
    containing_w: f32,
    containing_h: f32,
    measurer: TextMeasurer,
    depth: usize,
    inherited_floats: ?*FloatContext,
) LayoutError!void {
    if (depth > box.max_depth) return error.MaxDepthExceeded;
    if (id >= tree.nodes.items.len) return error.InvalidNode;

    tree.nodes.items[id].geom.sticky_dx = 0;
    tree.nodes.items[id].geom.sticky_dy = 0;
    tree.nodes.items[id].geom.baseline = 0;

    const style = tree.nodes.items[id].style;
    const kind = tree.nodes.items[id].kind;
    if (style.display == .none) {
        tree.syncBoxes(id, .{ .x = containing_x, .y = containing_y, .w = 0, .h = 0 });
        return;
    }

    if (kind == .image) {
        const img_size = sizing.resolveImageSize(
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

    const cw = resolveNodeContentWidth(tree, id, containing_w, containing_h, measurer, depth);
    const cx = containing_x + style.margin.left + style.border.left + style.padding.left;
    const cy = containing_y + style.margin.top + style.border.top + style.padding.top;

    // Position the node before laying out children so children see the resolved origin.
    tree.syncBoxes(id, .{ .x = cx, .y = cy, .w = cw, .h = 0 });

    const is_root = tree.root == id;
    const is_bfc = style.establishesBfc(is_root);

    var local_floats: FloatContext = .{};
    defer local_floats.deinit(tree.allocator);
    const active_floats: *FloatContext = if (is_bfc or inherited_floats == null) &local_floats else inherited_floats.?;

    var auto_h: f32 = switch (style.display) {
        .flex => try flex.layoutFlex(tree, id, cx, cy, cw, containing_h, measurer, depth + 1),
        .grid => try grid.layoutGrid(tree, id, cx, cy, cw, containing_h, measurer, depth + 1),
        .table => try table.layoutTable(tree, id, cx, cy, cw, containing_h, measurer, depth + 1),
        else => try layoutBlockChildren(tree, id, cx, cy, cw, containing_h, measurer, depth + 1, active_floats),
    };

    // BFCs always expand their auto height to enclose their own floats.
    if (is_bfc) {
        if (local_floats.maxBottom()) |fb_bottom| {
            auto_h = @max(auto_h, fb_bottom - cy);
        }
    }

    const specified_h = sizing.contentSizeFromSpecified(style, null, style.height.resolve(containing_h)).h;
    // CSS Containment Level 3: `container-type: size` applies size containment on both axes,
    // so an auto height must not depend on descendants (preventing container query cycles).
    const effective_auto_h: f32 = if (style.container_type == .size) 0.0 else auto_h;
    var ch: f32 = if (specified_h) |sh|
        sh
    else if (sizing.resolveAspectRatioHeight(style, cw)) |ratio_h|
        (if (style.overflow_y.clips() or style.container_type == .size) ratio_h else @max(effective_auto_h, ratio_h))
    else
        effective_auto_h;

    ch = sizing.clampAxis(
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

fn layoutBlockChildren(
    tree: *LayoutTree,
    parent_id: NodeId,
    content_x: f32,
    content_y: f32,
    content_w: f32,
    containing_h: f32,
    measurer: TextMeasurer,
    depth: usize,
    float_ctx: *FloatContext,
) LayoutError!f32 {
    const parent_style = tree.nodes.items[parent_id].style;
    const is_root = tree.root == parent_id;
    const parent_bfc = parent_style.establishesBfc(is_root);
    const parent_blocks_top_collapse = parent_bfc or parent_style.padding.top != 0 or parent_style.border.top != 0;
    const parent_blocks_bot_collapse = parent_bfc or parent_style.padding.bottom != 0 or parent_style.border.bottom != 0;

    const child_count = tree.nodes.items[parent_id].children.items.len;
    if (child_count == 0) {
        if (tree.nodes.items[parent_id].kind == .text) {
            return layoutSingleTextBlock(tree, parent_id, content_x, content_y, content_w, measurer, float_ctx);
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

        // Floated child: out-of-normal-flow within this BFC.
        if (cs.float != .none) {
            if (inline_items.items.len > 0) {
                const lh = try flushInlineLine(tree, parent_id, parent_style, content_x, content_y + cursor_y, content_w, measurer, float_ctx, &inline_items);
                cursor_y += lh;
                prev_margin_bottom = null;
                first_block_seen = true;
            }
            try placeFloatChild(tree, cid, content_x, content_y + cursor_y, content_w, containing_h, measurer, depth, float_ctx);
            continue;
        }

        const is_inline = (ck == .text) or (cs.display == .inline_flow) or (cs.display == .inline_block);
        if (is_inline) {
            try collectInlineItem(
                tree,
                cid,
                content_w,
                containing_h,
                measurer,
                depth,
                parent_style.white_space,
                parent_style.word_break,
                parent_style.overflow_wrap,
                &inline_items,
            );
            continue;
        }

        // Flush any accumulated inline run before laying out a block child.
        if (inline_items.items.len > 0) {
            const lh = try flushInlineLine(tree, parent_id, parent_style, content_x, content_y + cursor_y, content_w, measurer, float_ctx, &inline_items);
            cursor_y += lh;
            prev_margin_bottom = null;
            first_block_seen = true;
        }

        // Apply CSS `clear` before laying out this block child.
        var cleared = false;
        if (cs.clear != .none) {
            const cur_abs_y = content_y + cursor_y;
            const target_clear_y = float_ctx.clearY(cs.clear, cur_abs_y);
            if (target_clear_y > cur_abs_y) {
                cursor_y = target_clear_y - content_y;
                prev_margin_bottom = null;
                cleared = true;
            }
        }

        // BFC sibling avoidance: a child that establishes a BFC must not overlap active floats.
        const child_is_bfc = cs.establishesBfc(false);
        var layout_x = content_x;
        var layout_w = content_w;
        var forced_slot_y: ?f32 = null;

        if (child_is_bfc and float_ctx.floats.items.len > 0) {
            const probe_y = content_y + cursor_y + (if (!cleared and prev_margin_bottom != null) 0.0 else cs.margin.top);
            if (cs.width == .auto) {
                var span = float_ctx.availableSpan(probe_y, 1.0, content_x, content_w);
                if (span.right_x - span.left_x <= 0 and span.next_y != null) {
                    const ny = span.next_y.?;
                    span = float_ctx.availableSpan(ny, 1.0, content_x, content_w);
                    forced_slot_y = ny;
                }
                layout_x = span.left_x;
                layout_w = span.right_x - span.left_x;
            } else {
                const est_cw = resolveBlockContentWidthWithHeight(cs, content_w, containing_h);
                const est_mw = est_cw + cs.margin.horiz() + cs.border.horiz() + cs.padding.horiz();
                const slot = float_ctx.findSlot(probe_y, est_mw, 1.0, content_x, content_w);
                layout_x = slot.left_x;
                layout_w = slot.right_x - slot.left_x;
                if (slot.y > probe_y) {
                    forced_slot_y = slot.y;
                }
            }
        }

        if (forced_slot_y) |sy| {
            cursor_y = @max(cursor_y, sy - content_y);
            prev_margin_bottom = null;
            cleared = true;
        }

        try layoutNodeWithFloats(tree, cid, layout_x, content_y + cursor_y, layout_w, containing_h, measurer, depth, float_ctx);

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
        if (cleared) {
            desired_border_y = content_y + cursor_y;
        } else if (!first_block_seen and !parent_blocks_top_collapse) {
            collapsed_parent_top = sizing.collapseVerticalMargins(parent_style.margin.top, c_top_raw);
            desired_border_y = content_y + cursor_y;
        } else if (prev_margin_bottom) |pmb| {
            const collapsed = sizing.collapseVerticalMargins(pmb, c_top_raw);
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
        const lh = try flushInlineLine(tree, parent_id, parent_style, content_x, content_y + cursor_y, content_w, measurer, float_ctx, &inline_items);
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
            tree.nodes.items[parent_id].collapsed_bottom = sizing.collapseVerticalMargins(parent_style.margin.bottom, pmb);
        } else {
            tree.nodes.items[parent_id].collapsed_bottom = parent_style.margin.bottom;
        }
    } else {
        tree.nodes.items[parent_id].collapsed_bottom = parent_style.margin.bottom;
    }

    return @max(0.0, cursor_y);
}

fn placeFloatChild(
    tree: *LayoutTree,
    cid: NodeId,
    content_x: f32,
    start_y: f32,
    content_w: f32,
    containing_h: f32,
    measurer: TextMeasurer,
    depth: usize,
    float_ctx: *FloatContext,
) LayoutError!void {
    const cs = tree.nodes.items[cid].style;
    const ck = tree.nodes.items[cid].kind;

    const float_containing_w: f32 = if (ck == .image)
        content_w
    else if (cs.width != .auto)
        content_w
    else blk: {
        const stf_cw = resolveShrinkToFitWidth(tree, cid, content_w, containing_h, measurer, depth);
        break :blk stf_cw + cs.margin.horiz() + cs.border.horiz() + cs.padding.horiz();
    };

    // Floats always establish a new BFC (isolated from outer float_ctx).
    try layoutNodeWithFloats(tree, cid, content_x, start_y, float_containing_w, containing_h, measurer, depth, null);

    const cur_margin = tree.nodes.items[cid].geom.margin;
    const mw = cur_margin.w;
    const mh = cur_margin.h;

    // CSS 2.1 §9.5.1 Rule 5: float top >= top of any earlier float in this BFC.
    var fy = @max(start_y, float_ctx.last_float_y);
    fy = float_ctx.clearY(cs.clear, fy);

    const slot = float_ctx.findSlot(fy, mw, @max(mh, 1.0), content_x, content_w);
    const target_margin_y = slot.y;
    const target_margin_x: f32 = if (cs.float == .left)
        slot.left_x
    else
        @max(slot.left_x, slot.right_x - mw);

    const dx = target_margin_x - cur_margin.x;
    const dy = target_margin_y - cur_margin.y;
    if (dx != 0 or dy != 0) {
        tree.shiftSubtree(cid, dx, dy, depth);
    }

    const side: FloatSide = if (cs.float == .left) .left else .right;
    try float_ctx.add(tree.allocator, side, tree.nodes.items[cid].geom.margin);
}
