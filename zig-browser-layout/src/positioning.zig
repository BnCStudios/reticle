const tree_mod = @import("tree.zig");
const text_measure = @import("text_measure.zig");
const box = @import("box.zig");
const flow = @import("flow.zig");
const scroll_extents = @import("scroll_extents.zig");
const sizing = @import("sizing.zig");
const edges = @import("edges.zig");
const static_position = @import("static_position.zig");
const content_width = @import("content_width.zig");
const indefinite = @import("style.zig").indefinite;

const LayoutTree = tree_mod.LayoutTree;
const TextMeasurer = text_measure.TextMeasurer;
const LayoutError = box.LayoutError;
const Rect = box.Rect;
const NodeId = box.NodeId;

const max_relayouts: u32 = 4096;
const max_float_checks: u64 = 1 << 28;

/// Runs full layout on `tree`: normal flow / flex / grid / table, then positioning
/// (`relative`, `absolute`, `fixed`, `sticky`), then independent clip rectangle propagation.
pub fn layoutTree(tree: *LayoutTree, measurer: TextMeasurer) LayoutError!void {
    tree.clearLineRuns();
    if (tree.root == box.invalid_node or tree.root >= tree.nodes.items.len) return;

    tree.clearUsedTracks();
    tree.relayouts_left = max_relayouts;
    tree.float_checks_left = max_float_checks;
    var span_steps = tree.max_span_steps;
    tree.span_steps_left = &span_steps;
    defer tree.span_steps_left = null;
    edges.resolveEdges(tree, tree.root, tree.viewport_width);
    try flow.layoutNode(tree, tree.root, 0, 0, tree.viewport_width, tree.viewport_height, measurer, 0);

    const vp: Rect = .{ .x = 0, .y = 0, .w = tree.viewport_width, .h = tree.viewport_height };
    try applyPositioning(tree, tree.root, vp, vp, vp, null, measurer, 0);
    scroll_extents.finalizeScrollBoundsSubtree(tree, tree.root, 0);
    updateStickyPositions(tree);
    applyClipsWithFixed(tree, tree.root, null, null, 0);
}

/// `flow_cb` is the content box of the block container around `id`. Its height is indefinite when
/// it depends on the content. `area` is what a parent gives to this box alone as its containing block.
fn applyPositioning(
    tree: *LayoutTree,
    id: NodeId,
    flow_cb: Rect,
    abs_cb: Rect,
    fixed_cb: Rect,
    area: ?Rect,
    measurer: TextMeasurer,
    depth: usize,
) LayoutError!void {
    if (depth > box.max_depth or id >= tree.nodes.items.len) return;
    const style = tree.nodes.items[id].style;
    if (style.display == .none) return;

    if (style.position == .relative) {
        const s = style;
        var dx: f32 = 0;
        var dy: f32 = 0;
        if (s.left.resolveSigned(flow_cb.w)) |l| {
            dx = l;
        } else if (s.right.resolveSigned(flow_cb.w)) |r| {
            dx = -r;
        }
        if (s.top.resolveSigned(flow_cb.h)) |t| {
            dy = t;
        } else if (s.bottom.resolveSigned(flow_cb.h)) |b| {
            dy = -b;
        }
        tree.nodes.items[id].geom.rel_dx = dx;
        tree.nodes.items[id].geom.rel_dy = dy;
        tree.nodes.items[id].geom.rel_right = s.right.resolveSigned(flow_cb.w) orelse 0 - dx;
        tree.nodes.items[id].geom.rel_bottom = s.bottom.resolveSigned(flow_cb.h) orelse 0 - dy;
        if (dx != 0 or dy != 0) {
            tree.shiftSubtree(id, dx, dy, depth);
        }
    } else if (style.position == .absolute or style.position == .fixed) {
        const cb = area orelse if (style.position == .fixed) fixed_cb else abs_cb;
        const left_opt = style.left.resolveSigned(cb.w);
        const right_opt = style.right.resolveSigned(cb.w);
        const top_opt = style.top.resolveSigned(cb.h);
        const bottom_opt = style.bottom.resolveSigned(cb.h);

        edges.resolveEdges(tree, id, cb.w);
        const s = tree.nodes.items[id].style;
        const static = tree.nodes.items[id].geom.margin;
        const place = static_position.inFlow(tree, id);
        const span_x = place.x.span(static.x, static.w, cb.x, cb.right());
        const span_y = place.y.span(static.y, static.h, cb.y, cb.bottom());
        const own = static_position.betweenInsets(&s);
        const is_image = tree.nodes.items[id].kind == .image;
        const between_x = left_opt != null and right_opt != null;
        const between_y = top_opt != null and bottom_opt != null;

        // Between its insets a box is as wide and as high as the space there. With a ratio only one of
        // the two follows from that.
        const keeps_size = is_image or s.display == .table;
        const fills_width = s.width == .auto and between_x and own.x == null and !keeps_size;
        const ratio_gives_height = s.effectiveAspectRatio() != null and (fills_width or s.width != .auto);
        const fills_height = s.height == .auto and between_y and own.y == null and !keeps_size and !ratio_gives_height;
        const pad_border_v = s.padding.vert() + s.border.vert();
        const between_h: ?f32 = if (fills_height)
            sizing.clampAxis(cb.h - top_opt.? - bottom_opt.? - s.margin.vert() - pad_border_v, s.min_height, s.max_height, cb.h, s.box_sizing, pad_border_v)
        else
            null;

        // The insets limit an auto width; without both of them it also shrinks to the content.
        const inner_w = if (left_opt == null and right_opt == null)
            @max(0, span_x[1])
        else
            @max(0.0, cb.w - (left_opt orelse 0) - (right_opt orelse 0));
        const layout_w: f32 = if (s.width != .auto or is_image)
            cb.w
        else if (fills_width)
            inner_w
        else
            try content_width.resolveShrinkToFitWidth(tree, id, inner_w, .{ .basis = cb.h, .given = between_h }, measurer, depth) +
                s.margin.horiz() + s.border.horiz() + s.padding.horiz();
        tree.nodes.items[id].definite_height = between_h;
        try flow.layoutNode(tree, id, cb.x, cb.y, layout_w, cb.h, measurer, depth);
        if (between_x) edges.applyAutoInlineMarginsBetweenInsets(tree, id, cb.w - left_opt.? - right_opt.?, depth);

        if (between_h) |h| {
            const cur_c = tree.nodes.items[id].geom.content;
            tree.syncBoxes(id, .{ .x = cur_c.x, .y = cur_c.y, .w = cur_c.w, .h = h });
        }

        if (between_y and !fills_height) edges.applyAutoBlockMargins(tree, id, cb.h - top_opt.? - bottom_opt.?, depth);

        const cur_border = tree.nodes.items[id].geom.border;

        const margin = tree.nodes.items[id].style.margin;
        var target_x = span_x[0] + margin.left + place.x.offset(span_x[1] - margin.horiz() - cur_border.w);
        if (left_opt) |l| {
            target_x = cb.x + l + margin.left;
            if (right_opt) |r| if (own.x) |p| {
                target_x += p.offsetBetween(cb.w - l - r - margin.horiz() - cur_border.w, l, r);
            };
        } else if (right_opt) |r| {
            target_x = cb.right() - r - margin.right - cur_border.w;
        }

        var target_y = span_y[0] + margin.top + place.y.offset(span_y[1] - margin.vert() - cur_border.h);
        if (top_opt) |t| {
            target_y = cb.y + t + margin.top;
            if (bottom_opt) |b| if (own.y) |p| {
                target_y += p.offsetBetween(cb.h - t - b - margin.vert() - cur_border.h, t, b);
            };
        } else if (bottom_opt) |b| {
            target_y = cb.bottom() - b - margin.bottom - cur_border.h;
        }

        tree.shiftSubtree(id, target_x - cur_border.x, target_y - cur_border.y, depth);
    }

    const next_abs_cb: Rect = if (style.establishesAbsoluteContainingBlock(tree.root == id))
        tree.nodes.items[id].geom.padding
    else
        abs_cb;
    const next_fixed_cb: Rect = if (style.establishesFixedContainingBlock())
        tree.nodes.items[id].geom.padding
    else
        fixed_cb;

    var next_flow_cb = flow_cb;
    if (style.display != .inline_flow) {
        next_flow_cb = tree.nodes.items[id].geom.content;
        if (style.height.resolve(flow_cb.h) == null and tree.root != id) next_flow_cb.h = indefinite;
    }

    for (tree.nodes.items[id].children.items) |cid| {
        var child_area: ?Rect = null;
        const position = tree.nodes.items[cid].style.position;
        if ((position == .absolute or position == .fixed) and (style.display == .flex or style.display == .grid)) {
            const contains = if (position == .fixed) style.establishesFixedContainingBlock() else style.establishesAbsoluteContainingBlock(tree.root == id);
            if (contains and style.display == .grid) child_area = static_position.containingBlock(tree, id, cid);
            tree.setStaticArea(cid, child_area orelse tree.nodes.items[id].geom.content);
        }
        try applyPositioning(tree, cid, next_flow_cb, next_abs_cb, next_fixed_cb, child_area, measurer, depth + 1);
    }
}

/// Recomputes `position: sticky` offsets across `tree` against each sticky element's
/// nearest scroll container (or viewport + root scroll) clamped within its containing block.
pub fn updateStickyPositions(tree: *LayoutTree) void {
    if (tree.root == box.invalid_node or tree.root >= tree.nodes.items.len) return;
    const root_node = tree.nodes.items[tree.root];
    const root_sp: Rect = .{
        .x = root_node.scroll_x,
        .y = root_node.scroll_y,
        .w = tree.viewport_width,
        .h = tree.viewport_height,
    };
    const root_cb: Rect = .{ .x = 0, .y = 0, .w = tree.viewport_width, .h = tree.viewport_height };
    updateStickySubtree(tree, tree.root, root_cb, root_sp, 0);
}

fn updateStickySubtree(
    tree: *LayoutTree,
    id: NodeId,
    parent_cb: Rect,
    scrollport: Rect,
    depth: usize,
) void {
    if (depth > box.max_depth or id >= tree.nodes.items.len) return;
    const s = tree.nodes.items[id].style;
    if (s.display == .none) return;

    if (s.position == .sticky) {
        const prev_dx = tree.nodes.items[id].geom.sticky_dx;
        const prev_dy = tree.nodes.items[id].geom.sticky_dy;
        if (prev_dx != 0 or prev_dy != 0) {
            tree.shiftSubtreeExcludingFixed(id, -prev_dx, -prev_dy, depth);
            tree.nodes.items[id].geom.sticky_dx = 0;
            tree.nodes.items[id].geom.sticky_dy = 0;
        }

        const orig = tree.nodes.items[id].geom.border;
        var target_x = orig.x;
        var target_y = orig.y;

        const cb_min_x = parent_cb.x;
        const cb_max_x = @max(parent_cb.x, parent_cb.right() - orig.w);
        const cb_min_y = parent_cb.y;
        const cb_max_y = @max(parent_cb.y, parent_cb.bottom() - orig.h);

        const left_limit: ?f32 = if (s.left.resolveSigned(scrollport.w)) |l| scrollport.x + l else null;
        const right_limit: ?f32 = if (s.right.resolveSigned(scrollport.w)) |r| scrollport.right() - r - orig.w else null;
        const overconstrained_x = (left_limit != null and right_limit != null and left_limit.? > right_limit.?);
        if (right_limit) |rl| {
            if (!overconstrained_x and target_x > rl) {
                target_x = @max(rl, @min(orig.x, cb_min_x));
            }
        }
        if (left_limit) |ll| {
            if (target_x < ll) {
                target_x = @min(ll, @max(orig.x, cb_max_x));
            }
        }

        const top_limit: ?f32 = if (s.top.resolveSigned(scrollport.h)) |t| scrollport.y + t else null;
        const bottom_limit: ?f32 = if (s.bottom.resolveSigned(scrollport.h)) |b| scrollport.bottom() - b - orig.h else null;
        const overconstrained_y = (top_limit != null and bottom_limit != null and top_limit.? > bottom_limit.?);
        if (bottom_limit) |bl| {
            if (!overconstrained_y and target_y > bl) {
                target_y = @max(bl, @min(orig.y, cb_min_y));
            }
        }
        if (top_limit) |tl| {
            if (target_y < tl) {
                target_y = @min(tl, @max(orig.y, cb_max_y));
            }
        }

        const dx = target_x - orig.x;
        const dy = target_y - orig.y;
        if (dx != 0 or dy != 0) {
            tree.shiftSubtreeExcludingFixed(id, dx, dy, depth);
            tree.nodes.items[id].geom.sticky_dx = dx;
            tree.nodes.items[id].geom.sticky_dy = dy;
        }
    }

    const n = tree.nodes.items[id];
    const is_scroller = s.overflow_x.scrolls() or s.overflow_y.scrolls();
    const next_cb: Rect = if (is_scroller)
        .{
            .x = n.geom.content.x,
            .y = n.geom.content.y,
            .w = if (s.overflow_x.scrolls()) @max(n.geom.content.w, n.geom.scroll_size.w - s.padding.horiz()) else n.geom.content.w,
            .h = if (s.overflow_y.scrolls()) @max(n.geom.content.h, n.geom.scroll_size.h - s.padding.vert()) else n.geom.content.h,
        }
    else
        n.geom.content;
    const next_sp: Rect = if (id != tree.root and is_scroller)
        .{
            .x = n.geom.padding.x + n.scroll_x,
            .y = n.geom.padding.y + n.scroll_y,
            .w = n.geom.padding.w,
            .h = n.geom.padding.h,
        }
    else
        scrollport;

    for (tree.nodes.items[id].children.items) |cid| {
        updateStickySubtree(tree, cid, next_cb, next_sp, depth + 1);
    }
}

pub fn applyClips(tree: *LayoutTree, id: NodeId, parent_clip: ?Rect, depth: usize) void {
    applyClipsWithFixed(tree, id, parent_clip, null, depth);
}

fn applyClipsWithFixed(
    tree: *LayoutTree,
    id: NodeId,
    parent_clip: ?Rect,
    fixed_clip: ?Rect,
    depth: usize,
) void {
    if (depth > box.max_depth or id >= tree.nodes.items.len) return;
    const n = &tree.nodes.items[id];
    if (n.style.display == .none) {
        n.geom.clip = .{ .x = 0, .y = 0, .w = 0, .h = 0 };
        return;
    }

    const is_fixed = n.style.position == .fixed;
    const effective_parent = if (is_fixed) fixed_clip else parent_clip;
    n.geom.clip = effective_parent;

    var child_clip = effective_parent;
    const clip_x = n.style.overflow_x.clips();
    const clip_y = n.style.overflow_y.clips();
    if (clip_x or clip_y) {
        const own = box.buildAxisClipRect(n.geom.padding, clip_x, clip_y);
        child_clip = if (effective_parent) |pc| pc.intersect(own) else own;
    }
    const next_fixed_clip = if (n.style.establishesFixedContainingBlock()) child_clip else fixed_clip;

    for (n.children.items) |cid| {
        applyClipsWithFixed(tree, cid, child_clip, next_fixed_clip, depth + 1);
    }
}
