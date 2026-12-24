const std = @import("std");
const box = @import("box.zig");
const tree_mod = @import("tree.zig");

const NodeId = box.NodeId;
const Rect = box.Rect;
const Color = box.Color;
const LayoutError = box.LayoutError;
const LayoutTree = tree_mod.LayoutTree;
const TextFont = @import("text_measure.zig").TextFont;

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
    font: TextFont = .{},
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
            .font = run.font,
            .baseline = run.baseline + dy,
        });
    }
}
