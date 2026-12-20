const std = @import("std");
const box = @import("box.zig");
const flow = @import("flow.zig");

const NodeId = box.NodeId;
const Rect = box.Rect;
const Color = box.Color;
const LayoutTree = box.LayoutTree;
const LayoutError = box.LayoutError;
const TextMeasurer = box.TextMeasurer;

pub const CommandKind = enum {
    fill_rect,
    stroke_rect,
    rounded_rect,
    draw_text,
    draw_image,
    push_clip,
    pop_clip,
    push_opacity,
    pop_opacity,
};

pub const DisplayCommand = struct {
    kind: CommandKind,
    node_id: NodeId = box.invalid_node,
    rect: Rect = .{},
    color: Color = Color.transparent,
    radius: f32 = 0,
    stroke_width: f32 = 0,
    opacity: f32 = 1.0,
    text: []const u8 = "",
    font_size: f32 = 0,
    baseline: f32 = 0,
    image_id: u32 = 0,
};

pub const DisplayList = struct {
    allocator: std.mem.Allocator,
    commands: std.ArrayList(DisplayCommand) = .empty,

    pub fn init(allocator: std.mem.Allocator) DisplayList {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *DisplayList) void {
        self.commands.deinit(self.allocator);
        self.* = undefined;
    }

    pub fn clear(self: *DisplayList) void {
        self.commands.clearRetainingCapacity();
    }

    pub fn push(self: *DisplayList, cmd: DisplayCommand) LayoutError!void {
        if (self.commands.items.len >= box.max_display_commands) return error.TooManyCommands;
        try self.commands.append(self.allocator, cmd);
    }
};

/// Runs full layout on `tree`: normal flow / flex / grid / table, then positioning
/// (`relative`, `absolute`, `fixed`, `sticky`), then independent clip rectangle propagation.
pub fn layoutTree(tree: *LayoutTree, measurer: TextMeasurer) LayoutError!void {
    tree.line_runs.clearRetainingCapacity();
    if (tree.root == box.invalid_node or tree.root >= tree.nodes.items.len) return;

    try flow.layoutNode(tree, tree.root, 0, 0, tree.viewport_width, tree.viewport_height, measurer, 0);

    const vp: Rect = .{ .x = 0, .y = 0, .w = tree.viewport_width, .h = tree.viewport_height };
    try applyPositioning(tree, tree.root, vp, vp, measurer, 0);
    flow.finalizeScrollBoundsSubtree(tree, tree.root, 0);
    updateStickyPositions(tree);
    applyClipsWithFixed(tree, tree.root, null, null, 0);
}

fn applyPositioning(
    tree: *LayoutTree,
    id: NodeId,
    abs_cb: Rect,
    fixed_cb: Rect,
    measurer: TextMeasurer,
    depth: usize,
) LayoutError!void {
    if (depth > box.max_depth or id >= tree.nodes.items.len) return;
    const s = tree.nodes.items[id].style;
    if (s.display == .none) return;

    if (s.position == .relative) {
        var dx: f32 = 0;
        var dy: f32 = 0;
        if (s.left.resolveSigned(abs_cb.w)) |l| {
            dx = l;
        } else if (s.right.resolveSigned(abs_cb.w)) |r| {
            dx = -r;
        }
        if (s.top.resolveSigned(abs_cb.h)) |t| {
            dy = t;
        } else if (s.bottom.resolveSigned(abs_cb.h)) |b| {
            dy = -b;
        }
        tree.nodes.items[id].geom.rel_dx = dx;
        tree.nodes.items[id].geom.rel_dy = dy;
        if (dx != 0 or dy != 0) {
            tree.shiftSubtree(id, dx, dy, depth);
        }
    } else if (s.position == .absolute or s.position == .fixed) {
        const cb = if (s.position == .fixed) fixed_cb else abs_cb;
        const left_opt = s.left.resolveSigned(cb.w);
        const right_opt = s.right.resolveSigned(cb.w);
        const top_opt = s.top.resolveSigned(cb.h);
        const bottom_opt = s.bottom.resolveSigned(cb.h);

        // When `width: auto` with both `left` and `right` specified, constrain containing width.
        const layout_w: f32 = if (s.width == .auto and left_opt != null and right_opt != null)
            @max(0.0, cb.w - left_opt.? - right_opt.?)
        else
            cb.w;
        try flow.layoutNode(tree, id, cb.x, cb.y, layout_w, cb.h, measurer, depth);

        // When `height: auto` with both `top` and `bottom` specified, stretch border height cleanly.
        if (s.height == .auto and top_opt != null and bottom_opt != null) {
            const avail_h = @max(0.0, cb.h - top_opt.? - bottom_opt.? - s.margin.vert() - s.border.vert() - s.padding.vert());
            const clamped_h = box.clampAxis(
                avail_h,
                s.min_height,
                s.max_height,
                cb.h,
                s.box_sizing,
                s.padding.vert() + s.border.vert(),
            );
            const cur_c = tree.nodes.items[id].geom.content;
            tree.syncBoxes(id, .{ .x = cur_c.x, .y = cur_c.y, .w = cur_c.w, .h = clamped_h });
        }

        const cur_border = tree.nodes.items[id].geom.border;

        var target_x = cb.x + s.margin.left;
        if (left_opt) |l| {
            target_x = cb.x + l + s.margin.left;
        } else if (right_opt) |r| {
            target_x = cb.right() - r - s.margin.right - cur_border.w;
        }

        var target_y = cb.y + s.margin.top;
        if (top_opt) |t| {
            target_y = cb.y + t + s.margin.top;
        } else if (bottom_opt) |b| {
            target_y = cb.bottom() - b - s.margin.bottom - cur_border.h;
        }

        tree.shiftSubtree(id, target_x - cur_border.x, target_y - cur_border.y, depth);
    }

    const next_abs_cb: Rect = if (s.establishesAbsoluteContainingBlock(tree.root == id))
        tree.nodes.items[id].geom.padding
    else
        abs_cb;
    const next_fixed_cb: Rect = if (s.establishesFixedContainingBlock())
        tree.nodes.items[id].geom.padding
    else
        fixed_cb;

    for (tree.nodes.items[id].children.items) |cid| {
        try applyPositioning(tree, cid, next_abs_cb, next_fixed_cb, measurer, depth + 1);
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

const StackingItem = struct {
    id: NodeId,
    z_index: i32,
    dom_order: usize,
};

/// Emits a deterministic `DisplayList` ordered by CSS stacking contexts & `z-index`.
pub fn buildDisplayList(tree: *const LayoutTree, list: *DisplayList) LayoutError!void {
    list.clear();
    if (tree.root == box.invalid_node or tree.root >= tree.nodes.items.len) return;
    try emitStackingContext(tree, tree.root, 0, 0, list, 0);
}

fn emitStackingContext(
    tree: *const LayoutTree,
    root_id: NodeId,
    scroll_dx: f32,
    scroll_dy: f32,
    list: *DisplayList,
    depth: usize,
) LayoutError!void {
    if (depth > box.max_depth or root_id >= tree.nodes.items.len) return;
    const rn = tree.nodes.items[root_id];
    if (rn.style.display == .none) return;

    const pushed_opacity = rn.style.opacity < 1.0;
    if (pushed_opacity) {
        try list.push(.{
            .kind = .push_opacity,
            .node_id = root_id,
            .opacity = std.math.clamp(rn.style.opacity, 0.0, 1.0),
        });
    }

    if (rn.style.visible) {
        try emitNodeSelf(tree, root_id, scroll_dx, scroll_dy, list);
    }

    const clip_x = rn.style.overflow_x.clips();
    const clip_y = rn.style.overflow_y.clips();
    const pushed_clip = clip_x or clip_y;
    if (pushed_clip) {
        const pr = rn.geom.padding;
        const shifted_pad: Rect = .{ .x = pr.x + scroll_dx, .y = pr.y + scroll_dy, .w = pr.w, .h = pr.h };
        try list.push(.{
            .kind = .push_clip,
            .node_id = root_id,
            .rect = box.buildAxisClipRect(shifted_pad, clip_x, clip_y),
        });
    }

    const child_dx = scroll_dx - rn.scroll_x;
    const child_dy = scroll_dy - rn.scroll_y;

    var neg: std.ArrayList(StackingItem) = .empty;
    defer neg.deinit(list.allocator);
    var normal: std.ArrayList(NodeId) = .empty;
    defer normal.deinit(list.allocator);
    var pos: std.ArrayList(StackingItem) = .empty;
    defer pos.deinit(list.allocator);

    var dom_order: usize = 0;
    try collectStackingBuckets(tree, root_id, &neg, &normal, &pos, &dom_order, list.allocator, depth + 1);

    const sortFn = struct {
        fn less(_: void, a: StackingItem, b: StackingItem) bool {
            if (a.z_index != b.z_index) return a.z_index < b.z_index;
            return a.dom_order < b.dom_order;
        }
    }.less;

    std.mem.sort(StackingItem, neg.items, {}, sortFn);
    std.mem.sort(StackingItem, pos.items, {}, sortFn);

    for (neg.items) |it| {
        const is_fixed = tree.nodes.items[it.id].style.position == .fixed;
        try emitStackingContext(tree, it.id, if (is_fixed) 0 else child_dx, if (is_fixed) 0 else child_dy, list, depth + 1);
    }

    for (normal.items) |cid| {
        const cn = tree.nodes.items[cid];
        const is_fixed = cn.style.position == .fixed;
        const dx = if (is_fixed) 0 else child_dx;
        const dy = if (is_fixed) 0 else child_dy;
        if (cn.style.createsStackingContext(false) or cn.style.overflow_x.clips() or cn.style.overflow_y.clips()) {
            try emitStackingContext(tree, cid, dx, dy, list, depth + 1);
        } else if (cn.style.visible) {
            try emitNodeSelf(tree, cid, dx, dy, list);
        }
    }

    for (pos.items) |it| {
        const is_fixed = tree.nodes.items[it.id].style.position == .fixed;
        try emitStackingContext(tree, it.id, if (is_fixed) 0 else child_dx, if (is_fixed) 0 else child_dy, list, depth + 1);
    }

    if (pushed_clip) {
        try list.push(.{ .kind = .pop_clip, .node_id = root_id });
    }
    if (pushed_opacity) {
        try list.push(.{ .kind = .pop_opacity, .node_id = root_id });
    }
}

fn collectStackingBuckets(
    tree: *const LayoutTree,
    parent_id: NodeId,
    neg: *std.ArrayList(StackingItem),
    normal: *std.ArrayList(NodeId),
    pos: *std.ArrayList(StackingItem),
    dom_order: *usize,
    allocator: std.mem.Allocator,
    depth: usize,
) LayoutError!void {
    if (depth > box.max_depth or parent_id >= tree.nodes.items.len) return;
    for (tree.nodes.items[parent_id].children.items) |cid| {
        const cn = tree.nodes.items[cid];
        if (cn.style.display == .none) continue;

        const z = cn.style.z_index;
        const is_ctx = cn.style.createsStackingContext(false);
        const is_clip = cn.style.overflow_x.clips() or cn.style.overflow_y.clips();

        if (is_ctx) {
            const zv = z orelse 0;
            const item: StackingItem = .{ .id = cid, .z_index = zv, .dom_order = dom_order.* };
            dom_order.* += 1;
            if (zv < 0) {
                try neg.append(allocator, item);
            } else {
                try pos.append(allocator, item);
            }
            continue;
        }

        try normal.append(allocator, cid);
        dom_order.* += 1;

        if (!is_clip) {
            try collectStackingBuckets(tree, cid, neg, normal, pos, dom_order, allocator, depth + 1);
        }
    }
}

fn emitNodeSelf(
    tree: *const LayoutTree,
    id: NodeId,
    dx: f32,
    dy: f32,
    list: *DisplayList,
) LayoutError!void {
    const n = tree.nodes.items[id];
    const s = n.style;
    const br: Rect = .{ .x = n.geom.border.x + dx, .y = n.geom.border.y + dy, .w = n.geom.border.w, .h = n.geom.border.h };

    if (s.background_color.isVisible() and br.w > 0 and br.h > 0) {
        if (s.border_radius > 0) {
            try list.push(.{
                .kind = .rounded_rect,
                .node_id = id,
                .rect = br,
                .color = s.background_color,
                .radius = s.border_radius,
            });
        } else {
            try list.push(.{
                .kind = .fill_rect,
                .node_id = id,
                .rect = br,
                .color = s.background_color,
            });
        }
    }

    if (s.border_color.isVisible() and s.border.any() and br.w > 0 and br.h > 0) {
        const sw = @max(@max(s.border.top, s.border.bottom), @max(s.border.left, s.border.right));
        try list.push(.{
            .kind = .stroke_rect,
            .node_id = id,
            .rect = br,
            .color = s.border_color,
            .stroke_width = sw,
            .radius = s.border_radius,
        });
    }

    if (n.kind == .image) {
        const cr: Rect = .{ .x = n.geom.content.x + dx, .y = n.geom.content.y + dy, .w = n.geom.content.w, .h = n.geom.content.h };
        if (cr.w > 0 and cr.h > 0) {
            try list.push(.{
                .kind = .draw_image,
                .node_id = id,
                .rect = cr,
                .image_id = n.image_id,
            });
        }
    }

    for (tree.line_runs.items) |run| {
        if (run.node_id != id) continue;
        try list.push(.{
            .kind = .draw_text,
            .node_id = id,
            .rect = .{ .x = run.x + dx, .y = run.y + dy, .w = run.width, .h = run.height },
            .color = run.color,
            .text = run.text,
            .font_size = run.font_size,
            .baseline = run.baseline + dy,
        });
    }
}
