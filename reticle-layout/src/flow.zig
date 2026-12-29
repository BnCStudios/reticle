const baseline = @import("baseline.zig");
const box = @import("box.zig");
const flex = @import("flex.zig");
const frames = @import("frames.zig");
const grid = @import("grid.zig");
const table = @import("table.zig");
const tree_mod = @import("tree.zig");
const text_measure = @import("text_measure.zig");
const float_context = @import("float_context.zig");
const replaced_size = @import("replaced_size.zig");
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
    if (id >= tree.nodes.items.len) return error.InvalidNode;
    // Deeper boxes are left out.
    if (depth > box.max_depth) return tree.syncBoxes(id, .{ .x = containing_x, .y = containing_y });

    if (tree.has_frames) {
        const n = &tree.nodes.items[id];
        const own = frames.ownFrame(n, n.style.frame);
        if (!own.same(n.style.frame)) {
            return frames.layoutTurned(tree, id, own, .{ .x = containing_x, .y = containing_y, .w = containing_w, .h = containing_h }, measurer, depth, inherited_floats);
        }
    }

    tree.nodes.items[id].geom.sticky_dx = 0;
    tree.nodes.items[id].geom.sticky_dy = 0;
    tree.nodes.items[id].geom.baseline = 0;
    tree.nodes.items[id].geom.has_baseline = false;

    const style = &tree.nodes.items[id].style;
    const kind = tree.nodes.items[id].kind;
    const given_height = tree.nodes.items[id].definite_height;
    const given_width = tree.nodes.items[id].definite_width;
    tree.nodes.items[id].definite_height = null;
    tree.nodes.items[id].has_given_height = given_height != null;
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
            replaced_size.resolveAtWidth(style, n.natural, w, given_height, containing_h)
        else
            replaced_size.resolve(style, n.natural, containing_w, containing_h);
        const cx = containing_x + style.margin.left + style.border.left + style.padding.left;
        const cy = containing_y + style.margin.top + style.border.top + style.padding.top;
        tree.syncBoxes(id, .{ .x = cx, .y = cy, .w = img_size.w, .h = img_size.h });
        tree.nodes.items[id].geom.baseline = img_size.h;
        return;
    }

    var cw = given_width orelse try resolveNodeContentWidth(tree, id, containing_w, .{ .basis = containing_h, .given = given_height }, measurer, depth);
    const cx = containing_x + style.margin.left + style.border.left + style.padding.left;
    const cy = containing_y + style.margin.top + style.border.top + style.padding.top;

    // Position the node before laying out children so children see the resolved origin.
    tree.syncBoxes(id, .{ .x = cx, .y = cy, .w = cw, .h = 0 });

    const is_root = tree.root == id;
    const is_bfc = style.establishesBfc(is_root);

    var local_floats: FloatContext = .{ .checks_left = &tree.float_checks_left };
    defer local_floats.deinit(tree.allocator);
    const active_floats: *FloatContext = if (is_bfc or inherited_floats == null) &local_floats else inherited_floats.?;

    const pad_border_v = style.padding.vert() + style.border.vert();
    const specified_h: ?f32 = if (sizing.contentSizeFromSpecified(style.*, null, style.height.resolve(containing_h)).h) |h|
        sizing.clampAxis(h, style.min_height, style.max_height, containing_h, style.box_sizing, pad_border_v)
    else
        null;
    const definite_h = given_height orelse specified_h;
    const children_h = definite_h orelse if (is_root) tree.viewportHeight(style.frame) else indefinite;

    const ratio_h: ?f32 = if (sizing.resolveAspectRatioHeight(style.*, cw)) |h|
        sizing.clampAxis(h, style.min_height, style.max_height, containing_h, style.box_sizing, pad_border_v)
    else
        null;

    var table_h: ?f32 = null;
    var auto_h: f32 = switch (style.display) {
        .flex => try flex.layoutFlex(tree, id, cx, cy, cw, definite_h, containing_h, measurer, depth + 1),
        .grid => try grid.layoutGrid(tree, id, cx, cy, cw, definite_h orelse ratio_h, definite_h == null and style.keepsContentHeight(), containing_h, measurer, depth + 1),
        .table => blk: {
            const least_h = sizing.clampAxis(definite_h orelse ratio_h orelse 0, style.min_height, .auto, containing_h, style.box_sizing, pad_border_v);
            const laid_out = try table.layoutTable(tree, id, cx, cy, cw, given_width != null, least_h, containing_h, measurer, depth + 1);
            cw = laid_out.w;
            baseline.setOfTable(tree, id);
            table_h = laid_out.needed_h;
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

    // A flex container whose ratio makes it higher than its content has that height for its items too.
    if (style.display == .flex and definite_h == null and tree.relayouts_left > 0) if (ratio_h) |h| {
        if (h > auto_h or !style.keepsContentHeight()) {
            tree.relayouts_left -= 1;
            _ = try flex.layoutFlex(tree, id, cx, cy, cw, h, containing_h, measurer, depth + 1);
        }
    };

    tree.nodes.items[id].content_height = table_h orelse auto_h;

    // CSS Containment Level 3: `container-type: size` applies size containment on both axes,
    // so an auto height must not depend on descendants (preventing container query cycles).
    const effective_auto_h: f32 = if (style.container_type == .size) 0.0 else auto_h;
    var ch: f32 = if (specified_h) |sh|
        sh
    else if (ratio_h) |h|
        (if (style.keepsContentHeight()) @max(effective_auto_h, h) else h)
    else
        effective_auto_h;

    // The height of a table is a least one, which its rows already share.
    ch = if (style.display == .table) auto_h else sizing.clampAxis(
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
    if (n.geom.baseline > 0) n.geom.has_baseline = true;
    if (!n.geom.has_baseline) n.geom.baseline = n.style.baselineWithout(ch);

    // Track scroll_size and clamp scroll offsets independently for overflow-x / overflow-y.
    finalizeScrollBounds(tree, id, depth);
}
