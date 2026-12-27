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
const block_flow = @import("block_flow.zig");
const indefinite = @import("style.zig").indefinite;

const LayoutTree = tree_mod.LayoutTree;
const NodeId = box.NodeId;
const TextMeasurer = text_measure.TextMeasurer;
const LayoutError = box.LayoutError;
const FloatContext = float_context.FloatContext;
const resolveNodeContentWidth = content_width.resolveNodeContentWidth;
const finalizeScrollBounds = scroll_extents.finalizeScrollBounds;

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
    tree.nodes.items[id].geom.has_baseline = false;

    const style = tree.nodes.items[id].style;
    const kind = tree.nodes.items[id].kind;
    const given_height = tree.nodes.items[id].definite_height;
    const given_width = tree.nodes.items[id].definite_width;
    tree.nodes.items[id].definite_height = null;
    tree.nodes.items[id].definite_width = null;
    tree.nodes.items[id].margin_top = .of(style.margin.top);
    tree.nodes.items[id].margin_bottom = .of(style.margin.bottom);
    tree.nodes.items[id].collapses_through = false;
    if (style.display == .none) {
        tree.syncBoxes(id, .{ .x = containing_x, .y = containing_y, .w = 0, .h = 0 });
        return;
    }

    if (kind == .image) {
        const n = &tree.nodes.items[id];
        const img_size = if (given_width) |w|
            sizing.resolveImageSizeAtWidth(style, n.intrinsic_width, n.intrinsic_height, w, given_height, containing_h)
        else
            sizing.resolveImageSize(style, n.intrinsic_width, n.intrinsic_height, containing_w, containing_h);
        const cx = containing_x + style.margin.left + style.border.left + style.padding.left;
        const cy = containing_y + style.margin.top + style.border.top + style.padding.top;
        tree.syncBoxes(id, .{ .x = cx, .y = cy, .w = img_size.w, .h = img_size.h });
        tree.nodes.items[id].geom.baseline = img_size.h;
        return;
    }

    var cw = given_width orelse try resolveNodeContentWidth(tree, id, containing_w, containing_h, measurer, depth);
    const cx = containing_x + style.margin.left + style.border.left + style.padding.left;
    const cy = containing_y + style.margin.top + style.border.top + style.padding.top;

    // Position the node before laying out children so children see the resolved origin.
    tree.syncBoxes(id, .{ .x = cx, .y = cy, .w = cw, .h = 0 });

    const is_root = tree.root == id;
    const is_bfc = style.establishesBfc(is_root);

    var local_floats: FloatContext = .{};
    defer local_floats.deinit(tree.allocator);
    const active_floats: *FloatContext = if (is_bfc or inherited_floats == null) &local_floats else inherited_floats.?;

    const pad_border_v = style.padding.vert() + style.border.vert();
    const specified_h: ?f32 = if (sizing.contentSizeFromSpecified(style, null, style.height.resolve(containing_h)).h) |h|
        sizing.clampAxis(h, style.min_height, style.max_height, containing_h, style.box_sizing, pad_border_v)
    else
        null;
    const definite_h = given_height orelse specified_h;
    const children_h = definite_h orelse if (is_root) tree.viewport_height else indefinite;

    var auto_h: f32 = switch (style.display) {
        .flex => try flex.layoutFlex(tree, id, cx, cy, cw, definite_h, containing_h, measurer, depth + 1),
        .grid => try grid.layoutGrid(tree, id, cx, cy, cw, definite_h, containing_h, measurer, depth + 1),
        .table => blk: {
            const laid_out = try table.layoutTable(tree, id, cx, cy, cw, given_width != null, containing_h, measurer, depth + 1);
            cw = laid_out.w;
            break :blk laid_out.h;
        },
        else => try block_flow.layoutBlockChildren(
            tree,
            id,
            cx,
            cy,
            cw,
            children_h,
            (specified_h orelse 0) > 0,
            measurer,
            depth + 1,
            active_floats,
        ),
    };

    // BFCs always expand their auto height to enclose their own floats.
    if (is_bfc) {
        if (local_floats.maxBottom()) |fb_bottom| {
            auto_h = @max(auto_h, fb_bottom - cy);
        }
    }

    // A flex or grid container whose ratio makes it higher than its content has that height for its
    // items too.
    if ((style.display == .flex or style.display == .grid) and definite_h == null and style.container_type != .size and tree.relayouts_left > 0) {
        if (sizing.resolveAspectRatioHeight(style, cw)) |ratio_h| {
            const h = sizing.clampAxis(ratio_h, style.min_height, style.max_height, containing_h, style.box_sizing, pad_border_v);
            if (h > auto_h) {
                tree.relayouts_left -= 1;
                const content_h = auto_h;
                _ = if (style.display == .flex)
                    try flex.layoutFlex(tree, id, cx, cy, cw, h, containing_h, measurer, depth + 1)
                else
                    try grid.layoutGrid(tree, id, cx, cy, cw, h, containing_h, measurer, depth + 1);
                auto_h = content_h;
            }
        }
    }

    tree.nodes.items[id].content_height = auto_h;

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
        pad_border_v,
    );

    tree.syncBoxes(id, .{ .x = cx, .y = cy, .w = cw, .h = ch });
    const n = &tree.nodes.items[id];
    if (ch > 0) n.collapses_through = false;
    if (n.collapses_through) {
        n.margin_bottom = n.margin_top.join(n.margin_bottom);
    }
    n.geom.has_baseline = n.geom.baseline > 0;
    if (!n.geom.has_baseline) n.geom.baseline = ch;

    // Track scroll_size and clamp scroll offsets independently for overflow-x / overflow-y.
    finalizeScrollBounds(tree, id, depth);
}
