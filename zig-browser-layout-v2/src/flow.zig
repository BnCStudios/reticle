const std = @import("std");
const box = @import("box.zig");
const flex = @import("flex.zig");
const grid = @import("grid.zig");
const table = @import("table.zig");

const NodeId = box.NodeId;
const LayoutTree = box.LayoutTree;
const LayoutError = box.LayoutError;
const TextMeasurer = box.TextMeasurer;

const FloatSide = enum {
    left,
    right,
};

const FloatBox = struct {
    side: FloatSide,
    rect: box.Rect,
};

const AvailableSpan = struct {
    left_x: f32,
    right_x: f32,
    next_y: ?f32,
};

const FloatSlot = struct {
    y: f32,
    left_x: f32,
    right_x: f32,
};

const FloatContext = struct {
    floats: std.ArrayList(FloatBox) = .empty,
    last_float_y: f32 = -std.math.inf(f32),

    fn deinit(self: *FloatContext, allocator: std.mem.Allocator) void {
        self.floats.deinit(allocator);
    }

    fn add(self: *FloatContext, allocator: std.mem.Allocator, side: FloatSide, margin_rect: box.Rect) LayoutError!void {
        if (self.floats.items.len >= box.max_floats_per_bfc) return error.TooManyCommands;
        try self.floats.append(allocator, .{
            .side = side,
            .rect = margin_rect,
        });
        self.last_float_y = @max(self.last_float_y, margin_rect.y);
    }

    fn clearY(self: *const FloatContext, clear: box.Clear, current_y: f32) f32 {
        if (clear == .none) return current_y;
        var y = current_y;
        for (self.floats.items) |fb| {
            const matches = switch (clear) {
                .none => false,
                .left => fb.side == .left,
                .right => fb.side == .right,
                .both => true,
            };
            if (matches) {
                y = @max(y, fb.rect.bottom());
            }
        }
        return y;
    }

    fn maxBottom(self: *const FloatContext) ?f32 {
        if (self.floats.items.len == 0) return null;
        var mb: f32 = self.floats.items[0].rect.bottom();
        for (self.floats.items[1..]) |fb| {
            mb = @max(mb, fb.rect.bottom());
        }
        return mb;
    }

    fn availableSpan(self: *const FloatContext, y: f32, band_h: f32, container_x: f32, container_w: f32) AvailableSpan {
        var left_x = container_x;
        var right_x = container_x + container_w;
        var next_y: ?f32 = null;
        const band_bottom = y + @max(band_h, 0.001);

        for (self.floats.items) |fb| {
            const fb_bottom = fb.rect.bottom();
            if (fb_bottom <= y or fb.rect.y >= band_bottom) continue;
            if (fb.side == .left) {
                left_x = @max(left_x, fb.rect.right());
            } else {
                right_x = @min(right_x, fb.rect.x);
            }
            if (fb_bottom > y) {
                next_y = if (next_y) |ny| @min(ny, fb_bottom) else fb_bottom;
            }
        }
        if (right_x < left_x) right_x = left_x;
        return .{ .left_x = left_x, .right_x = right_x, .next_y = next_y };
    }

    fn findSlot(self: *const FloatContext, start_y: f32, box_w: f32, box_h: f32, container_x: f32, container_w: f32) FloatSlot {
        var y = start_y;
        var iter: usize = 0;
        while (iter <= box.max_floats_per_bfc) : (iter += 1) {
            const span = self.availableSpan(y, box_h, container_x, container_w);
            const avail = span.right_x - span.left_x;
            if (avail + 0.001 >= box_w or span.next_y == null) {
                return .{ .y = y, .left_x = span.left_x, .right_x = span.right_x };
            }
            const ny = span.next_y.?;
            if (ny <= y) {
                return .{ .y = y, .left_x = span.left_x, .right_x = span.right_x };
            }
            y = ny;
        }
        return .{ .y = y, .left_x = container_x, .right_x = container_x + container_w };
    }
};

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

fn layoutNodeWithFloats(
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

    const specified_h = box.contentSizeFromSpecified(style, null, style.height.resolve(containing_h)).h;
    // CSS Containment Level 3: `container-type: size` applies size containment on both axes,
    // so an auto height must not depend on descendants (preventing container query cycles).
    const effective_auto_h: f32 = if (style.container_type == .size) 0.0 else auto_h;
    var ch: f32 = if (specified_h) |sh|
        sh
    else if (box.resolveAspectRatioHeight(style, cw)) |ratio_h|
        (if (style.overflow_y.clips() or style.container_type == .size) ratio_h else @max(effective_auto_h, ratio_h))
    else
        effective_auto_h;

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

pub fn finalizeScrollBoundsSubtree(tree: *LayoutTree, id: NodeId, depth: usize) void {
    if (depth > box.max_depth or id >= tree.nodes.items.len) return;
    if (tree.nodes.items[id].style.display == .none) return;
    for (tree.nodes.items[id].children.items) |cid| {
        finalizeScrollBoundsSubtree(tree, cid, depth + 1);
    }
    finalizeScrollBounds(tree, id, depth);
}

/// How boxes that share a containing block count towards one scroll container's content.
const ExtentScope = struct {
    /// The containing block is the container itself or lies inside it.
    inside: bool,
    /// An ancestor between them clips this axis.
    clip_x: bool = false,
    clip_y: bool = false,
};

const ExtentScopes = struct { flow: ExtentScope, absolute: ExtentScope, fixed: ExtentScope };

/// Grows `max_r` and `max_b` to the right and bottom edges of everything `id` can scroll to: its
/// in-flow content, and absolutely positioned boxes whose containing block it is or holds.
pub fn accumulateScrollExtents(tree: *const LayoutTree, id: NodeId, max_r: *f32, max_b: *f32, depth: usize) void {
    if (id >= tree.nodes.items.len) return;
    const n = tree.nodes.items[id];
    extendScrollExtents(tree, id, .{
        .flow = .{ .inside = true },
        .absolute = .{ .inside = n.style.establishesAbsoluteContainingBlock(tree.root == id) },
        .fixed = .{ .inside = n.style.establishesFixedContainingBlock() },
    }, .{ n.geom.padding.x, n.geom.padding.y }, max_r, max_b, depth);
}

fn extendScrollExtents(
    tree: *const LayoutTree,
    parent_id: NodeId,
    scopes: ExtentScopes,
    start: [2]f32,
    max_r: *f32,
    max_b: *f32,
    depth: usize,
) void {
    if (depth >= box.max_depth) return;
    for (tree.nodes.items[parent_id].children.items) |cid| {
        const cn = tree.nodes.items[cid];
        if (cn.style.display == .none) continue;
        const out_of_flow = cn.style.position == .absolute or cn.style.position == .fixed;
        const scope = switch (cn.style.position) {
            .absolute => scopes.absolute,
            .fixed => scopes.fixed,
            else => scopes.flow,
        };
        const area = if (out_of_flow) cn.geom.border else cn.geom.margin;
        // An empty box, or one wholly before the start edges, cannot be scrolled to.
        const reachable = !out_of_flow or (area.w > 0 and area.h > 0 and area.right() > start[0] and area.bottom() > start[1]);
        if (scope.inside and reachable) {
            if (!scope.clip_x) max_r.* = @max(max_r.*, area.right());
            if (!scope.clip_y) max_b.* = @max(max_b.*, area.bottom());
        }

        const within: ExtentScope = .{
            .inside = scope.inside,
            .clip_x = scope.clip_x or cn.style.overflow_x.clips(),
            .clip_y = scope.clip_y or cn.style.overflow_y.clips(),
        };
        extendScrollExtents(tree, cid, .{
            .flow = within,
            .absolute = if (cn.style.establishesAbsoluteContainingBlock(false)) within else scopes.absolute,
            .fixed = if (cn.style.establishesFixedContainingBlock()) within else scopes.fixed,
        }, start, max_r, max_b, depth + 1);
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

pub fn resolveNodeContentWidth(
    tree: *const LayoutTree,
    id: NodeId,
    containing_w: f32,
    containing_h: f32,
    measurer: TextMeasurer,
    depth: usize,
) f32 {
    const s = tree.nodes.items[id].style;
    const needs_intrinsic = s.width.isIntrinsic() or s.min_width.isIntrinsic() or s.max_width.isIntrinsic();
    if (!needs_intrinsic) {
        return resolveBlockContentWidthWithHeight(s, containing_w, containing_h);
    }

    const extra_h = s.margin.horiz() + s.border.horiz() + s.padding.horiz();
    const avail_inner = @max(0.0, containing_w - extra_h);
    const iw: struct { min_w: f32, max_w: f32 } = if (s.container_type != .normal)
        .{ .min_w = 0.0, .max_w = 0.0 }
    else blk: {
        const m = table.measureNodeIntrinsicWidths(tree, id, measurer, depth);
        break :blk .{ .min_w = m.min_w, .max_w = m.max_w };
    };

    const raw_w: f32 = if (s.width.isIntrinsic())
        s.width.resolveIntrinsic(containing_w, avail_inner, iw.min_w, iw.max_w) orelse avail_inner
    else if (s.width != .auto)
        box.contentSizeFromSpecified(s, s.width.resolve(containing_w), null).w orelse avail_inner
    else
        avail_inner;

    return box.clampAxisWithIntrinsic(
        raw_w,
        s.min_width,
        s.max_width,
        containing_w,
        avail_inner,
        iw.min_w,
        iw.max_w,
        s.box_sizing,
        s.padding.horiz() + s.border.horiz(),
    );
}

fn resolveShrinkToFitWidth(
    tree: *const LayoutTree,
    id: NodeId,
    containing_w: f32,
    containing_h: f32,
    measurer: TextMeasurer,
    depth: usize,
) f32 {
    const s = tree.nodes.items[id].style;
    if (s.width != .auto) {
        return resolveNodeContentWidth(tree, id, containing_w, containing_h, measurer, depth);
    }
    if (s.height != .auto and s.effectiveAspectRatio() != null) {
        return resolveBlockContentWidthWithHeight(s, containing_w, containing_h);
    }
    const iw: struct { min_w: f32, max_w: f32 } = if (s.container_type != .normal)
        .{ .min_w = 0.0, .max_w = 0.0 }
    else blk: {
        const m = table.measureNodeIntrinsicWidths(tree, id, measurer, depth);
        break :blk .{ .min_w = m.min_w, .max_w = m.max_w };
    };
    const extra_h = s.margin.horiz() + s.border.horiz() + s.padding.horiz();
    const avail_inner = @max(0.0, containing_w - extra_h);
    const stf = @min(@max(iw.min_w, avail_inner), iw.max_w);
    return box.clampAxisWithIntrinsic(
        stf,
        s.min_width,
        s.max_width,
        containing_w,
        avail_inner,
        iw.min_w,
        iw.max_w,
        s.box_sizing,
        s.padding.horiz() + s.border.horiz(),
    );
}

const InlineItem = struct {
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
            tree.nodes.items[parent_id].collapsed_bottom = box.collapseVerticalMargins(parent_style.margin.bottom, pmb);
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

fn layoutSingleTextBlock(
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

fn collectInlineItem(
    tree: *LayoutTree,
    cid: NodeId,
    content_w: f32,
    containing_h: f32,
    measurer: TextMeasurer,
    depth: usize,
    inherited_ws: box.WhiteSpace,
    inherited_wb: box.WordBreak,
    inherited_ow: box.OverflowWrap,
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
            box.resolveImageSize(cn.style, cn.intrinsic_width, cn.intrinsic_height, content_w, containing_h).w +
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
    style: box.LayoutStyle,
    ws: box.WhiteSpace,
    wb: box.WordBreak,
    ow: box.OverflowWrap,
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

fn flushInlineLine(
    tree: *LayoutTree,
    parent_id: NodeId,
    parent_style: box.LayoutStyle,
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
