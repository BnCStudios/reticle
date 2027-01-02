const std = @import("std");
const layout_mod = @import("layout");
const border_style = @import("border_style.zig");
const collapsed_borders = @import("collapsed_borders.zig");
const table_backgrounds = @import("table_backgrounds.zig");
const transform = @import("transform.zig");
const blend_mode_mod = @import("blend_mode.zig");
const filters_mod = @import("filters.zig");
const page = @import("page.zig");

const NodeId = layout_mod.NodeId;
const Rect = layout_mod.Rect;
const Color = layout_mod.Color;

/// What would be painted after these is left out.
pub const max_render_commands: usize = layout_mod.box.max_display_commands * 2;

pub const RenderCommandKind = enum {
    fill_rect,
    stroke_rect,
    stroke_outline,
    rounded_rect,
    draw_text,
    draw_image,
    /// Paints nothing: the area of a box that has neither background nor border, for hit testing.
    hit_box,
    push_clip,
    pop_clip,
    push_transform,
    pop_transform,
    push_layer,
    pop_layer,
};

pub const RenderCommand = struct {
    kind: RenderCommandKind,
    node_id: NodeId = layout_mod.box.invalid_node,
    rect: Rect = .{},
    color: Color = Color.transparent,
    square_clip: bool = false,
    radius: f32 = 0,
    stroke_width: f32 = 0,
    /// Of a border that belongs to no single box.
    edges: border_style.BorderEdgeStyles = .{},
    opacity: f32 = 1.0,
    blend_mode: blend_mode_mod.MixBlendMode = .normal,
    filters: filters_mod.FilterList = .{},
    isolate: bool = false,
    matrix: transform.Affine2D = transform.Affine2D.identity,
    text: []const u8 = "",
    font: layout_mod.TextFont = .{},
    /// Of the line that a text is in, which `rect` is around.
    line: layout_mod.WritingMode = .horizontal_tb,
    baseline: f32 = 0,
    /// How far below that the baseline is that lines through and beside the text go by.
    decoration_drop: f32 = 0,
    image_id: u32 = 0,
    ellipsis_max_x: ?f32 = null,
};

pub const RenderDisplayList = struct {
    allocator: std.mem.Allocator,
    commands: std.ArrayList(RenderCommand) = .empty,

    pub fn init(allocator: std.mem.Allocator) RenderDisplayList {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *RenderDisplayList) void {
        self.commands.deinit(self.allocator);
        self.* = undefined;
    }

    pub fn clear(self: *RenderDisplayList) void {
        self.commands.clearRetainingCapacity();
    }

    pub fn push(self: *RenderDisplayList, cmd: RenderCommand) layout_mod.LayoutError!void {
        if (self.commands.items.len >= max_render_commands) switch (cmd.kind) {
            // Each of these has another one that belongs to it.
            .push_clip, .pop_clip, .push_transform, .pop_transform, .push_layer, .pop_layer => {},
            else => return,
        };
        try self.commands.append(self.allocator, cmd);
    }
};

/// Returns true if `node_id` creates a CSS stacking context (CSS 2.1 Appendix E +
/// CSS Compositing 1 + CSS Transforms 1 + CSS Filter Effects 1 + CSS Flexbox/Grid).
pub fn createsStackingContext(
    tree: *const layout_mod.LayoutTree,
    node_extras: []const page.NodePaintExtra,
    node_id: NodeId,
    is_root: bool,
) bool {
    if (is_root) return true;
    if (node_id >= tree.nodes.items.len) return false;
    const n = &tree.nodes.items[node_id];
    const s = &n.style;
    // Nothing applies to columns but their background, border, width and visibility.
    if (s.display.isColumn()) return false;

    if (s.position == .fixed or s.position == .sticky or s.establishesFixedContainingBlock()) return true;
    if (s.position != .static and s.z_index != null) return true;
    if (s.opacity < 1.0) return true;

    if (s.z_index != null and isFlexOrGrid(tree, n.parent)) return true;

    if (node_id < node_extras.len) {
        const ex = node_extras[node_id];
        if (!ex.transforms.isEmpty()) return true;
        if (ex.mix_blend_mode != .normal) return true;
        if (!ex.filters.isEmpty()) return true;
        if (ex.isolation_isolate) return true;
    }

    return false;
}

/// Builds a CSS 2.1 Appendix E compliant `RenderDisplayList` with stacking contexts,
/// 7-phase `z-index` paint order, 2D affine transforms, blend modes, filters, and
/// `text-overflow: ellipsis` bounds.
pub fn buildRenderDisplayList(
    tree: *const layout_mod.LayoutTree,
    node_extras: []const page.NodePaintExtra,
    list: *RenderDisplayList,
) layout_mod.LayoutError!void {
    list.clear();
    if (tree.root == layout_mod.box.invalid_node or tree.root >= tree.nodes.items.len) return;
    try emitStackingContext(tree, node_extras, tree.root, 0, 0, list, 0, true);
}

const StackingItem = struct {
    id: NodeId,
    z_index: i32,
    dom_order: usize,
    scroll_dx: f32,
    scroll_dy: f32,
    clip: ?Rect,
};

const FlowEntry = struct {
    id: NodeId,
    scroll_dx: f32,
    scroll_dy: f32,
    is_stacking_context: bool = false,
    clip: ?Rect,
};

fn cssClip(tree: *const layout_mod.LayoutTree, extras: []const page.NodePaintExtra, id: NodeId, dx: f32, dy: f32) ?Rect {
    if (id >= extras.len) return null;
    const edges = extras[id].clip_rect orelse return null;
    const b = tree.nodes.items[id].geom.border;
    const x = edges[3] orelse 0;
    const y = edges[0] orelse 0;
    return .{ .x = b.x + dx + x, .y = b.y + dy + y, .w = @max(0, (edges[1] orelse b.w) - x), .h = @max(0, (edges[2] orelse b.h) - y) };
}

// Positioned descendants escape z-index:auto ancestors, but still inherit
// their clips. Between stacking contexts these rectangles share one space.
fn combined(outer: ?Rect, inner: ?Rect) ?Rect {
    const a = outer orelse return inner;
    const b = inner orelse return outer;
    const x = @max(a.x, b.x);
    const y = @max(a.y, b.y);
    return .{ .x = x, .y = y, .w = @max(0, @min(a.right(), b.right()) - x), .h = @max(0, @min(a.bottom(), b.bottom()) - y) };
}

fn pushRect(list: *RenderDisplayList, id: NodeId, clip: ?Rect) !void {
    if (clip) |rect| try list.push(.{ .kind = .push_clip, .node_id = id, .rect = rect, .square_clip = true });
}

fn emitStackingContext(
    tree: *const layout_mod.LayoutTree,
    node_extras: []const page.NodePaintExtra,
    root_id: NodeId,
    scroll_dx: f32,
    scroll_dy: f32,
    list: *RenderDisplayList,
    depth: usize,
    is_root: bool,
) layout_mod.LayoutError!void {
    if (depth > layout_mod.box.max_depth or root_id >= tree.nodes.items.len) return;
    const rn = &tree.nodes.items[root_id];
    if (rn.style.display == .none) return;

    const extra: ?*const page.NodePaintExtra = if (root_id < node_extras.len) &node_extras[root_id] else null;

    // Resolve CSS 2D transform around border-box transform-origin.
    var pushed_transform = false;
    if (extra) |ex| {
        if (!ex.transforms.isEmpty()) {
            const br: Rect = .{
                .x = rn.geom.border.x + scroll_dx,
                .y = rn.geom.border.y + scroll_dy,
                .w = rn.geom.border.w,
                .h = rn.geom.border.h,
            };
            const mat = ex.transforms.resolve(br, ex.transform_origin);
            try list.push(.{
                .kind = .push_transform,
                .node_id = root_id,
                .matrix = mat,
            });
            pushed_transform = true;
        }
    }

    const clip_rect = cssClip(tree, node_extras, root_id, scroll_dx, scroll_dy);
    try pushRect(list, root_id, clip_rect);

    // Push offscreen compositing layer if opacity < 1, blend mode != normal, filters non-empty, or isolation: isolate.
    const op = std.math.clamp(rn.style.opacity, 0.0, 1.0);
    const blend: blend_mode_mod.MixBlendMode = if (extra) |ex| ex.mix_blend_mode else .normal;
    const filters: filters_mod.FilterList = if (extra) |ex| ex.filters else .{};
    const isolate: bool = if (extra) |ex| ex.isolation_isolate else false;
    const needs_layer = op < 1.0 or blend != .normal or !filters.isEmpty() or isolate;
    if (needs_layer) {
        try list.push(.{
            .kind = .push_layer,
            .node_id = root_id,
            .opacity = op,
            .blend_mode = blend,
            .filters = filters,
            .isolate = isolate,
        });
    }

    // Phase 1: Element's own background and borders.
    if (rn.style.visible) {
        try emitBoxBackgroundAndBorder(tree, node_extras, root_id, scroll_dx, scroll_dy, list);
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
            .rect = layout_mod.box.buildAxisClipRect(shifted_pad, clip_x, clip_y),
        });
    }

    // Own replaced/text content (if stacking context is an image or text node).
    if (rn.style.visible) {
        try emitBoxForegroundContent(tree, node_extras, root_id, scroll_dx, scroll_dy, list);
    }

    const child_dx = scroll_dx - rn.scroll_x;
    const child_dy = scroll_dy - rn.scroll_y;

    var neg: std.ArrayList(StackingItem) = .empty;
    defer neg.deinit(list.allocator);
    var pos: std.ArrayList(StackingItem) = .empty;
    defer pos.deinit(list.allocator);
    var zero_or_positioned: std.ArrayList(FlowEntry) = .empty;
    defer zero_or_positioned.deinit(list.allocator);

    var dom_order: usize = 0;
    try collectPositionedAndStacking(
        tree,
        node_extras,
        root_id,
        child_dx,
        child_dy,
        null,
        &neg,
        &zero_or_positioned,
        &pos,
        &dom_order,
        list.allocator,
        depth + 1,
    );

    const sortFn = struct {
        fn less(_: void, a: StackingItem, b: StackingItem) bool {
            if (a.z_index != b.z_index) return a.z_index < b.z_index;
            return a.dom_order < b.dom_order;
        }
    }.less;

    std.mem.sort(StackingItem, neg.items, {}, sortFn);
    std.mem.sort(StackingItem, pos.items, {}, sortFn);

    // Phase 2: Child stacking contexts with negative z-index (most negative first).
    for (neg.items) |it| {
        const dx, const dy = scrolledBy(tree, it.id, .{ it.scroll_dx, it.scroll_dy });
        try pushRect(list, it.id, it.clip);
        try emitStackingContext(
            tree,
            node_extras,
            it.id,
            dx,
            dy,
            list,
            depth + 1,
            false,
        );
        if (it.clip != null) try list.push(.{ .kind = .pop_clip, .node_id = it.id });
    }

    // Phase 3: In-flow, non-inline-level, non-positioned descendants (block backgrounds & borders).
    try emitFlowPhase(tree, node_extras, root_id, child_dx, child_dy, .blocks, list, depth + 1);

    // Phase 4: Non-positioned floats (painted atomically).
    try emitFlowPhase(tree, node_extras, root_id, child_dx, child_dy, .floats, list, depth + 1);

    // Phase 5: In-flow, inline-level, non-positioned descendants (inline boxes, text, images, atomic inline-blocks).
    try emitFlowPhase(tree, node_extras, root_id, child_dx, child_dy, .inlines, list, depth + 1);

    // Phase 6: Positioned descendants with z-index: auto / 0, and stacking contexts with z-index: 0 (or auto).
    for (zero_or_positioned.items) |entry| {
        const dx, const dy = scrolledBy(tree, entry.id, .{ entry.scroll_dx, entry.scroll_dy });
        try pushRect(list, entry.id, entry.clip);
        if (entry.is_stacking_context) {
            try emitStackingContext(tree, node_extras, entry.id, dx, dy, list, depth + 1, false);
        } else {
            // Positioned with z-index: auto paints as a pseudo-stacking context (phases 1,3,4,5).
            try emitPseudoStackingSubtree(tree, node_extras, entry.id, dx, dy, list, depth + 1);
        }
        if (entry.clip != null) try list.push(.{ .kind = .pop_clip, .node_id = entry.id });
    }

    // Phase 7: Child stacking contexts with positive z-index (ascending).
    for (pos.items) |it| {
        const dx, const dy = scrolledBy(tree, it.id, .{ it.scroll_dx, it.scroll_dy });
        try pushRect(list, it.id, it.clip);
        try emitStackingContext(
            tree,
            node_extras,
            it.id,
            dx,
            dy,
            list,
            depth + 1,
            false,
        );
        if (it.clip != null) try list.push(.{ .kind = .pop_clip, .node_id = it.id });
    }

    if (pushed_clip) {
        try list.push(.{ .kind = .pop_clip, .node_id = root_id });
    }
    if (needs_layer) {
        try list.push(.{ .kind = .pop_layer, .node_id = root_id });
    }
    if (clip_rect != null) try list.push(.{ .kind = .pop_clip, .node_id = root_id });
    if (pushed_transform) {
        try list.push(.{ .kind = .pop_transform, .node_id = root_id });
    }
    _ = is_root;
}

/// How far scrolling moves a box in a box that is moved by `around`. What is fixed only moves with
/// its containing block.
fn scrolledBy(tree: *const layout_mod.LayoutTree, id: NodeId, around: [2]f32) [2]f32 {
    const nodes = tree.nodes.items;
    if (nodes[id].style.position != .fixed) return around;
    var out: [2]f32 = .{ 0, 0 };
    var is_fixed = true;
    var cur = nodes[id].parent;
    while (cur < nodes.len) : (cur = nodes[cur].parent) {
        const n = &nodes[cur];
        if (is_fixed and !n.style.establishesFixedContainingBlock()) continue;
        out[0] -= n.scroll_x;
        out[1] -= n.scroll_y;
        is_fixed = n.style.position == .fixed;
    }
    return out;
}

fn collectPositionedAndStacking(
    tree: *const layout_mod.LayoutTree,
    node_extras: []const page.NodePaintExtra,
    parent_id: NodeId,
    scroll_dx: f32,
    scroll_dy: f32,
    clip: ?Rect,
    neg: *std.ArrayList(StackingItem),
    zero_or_pos: *std.ArrayList(FlowEntry),
    pos: *std.ArrayList(StackingItem),
    dom_order: *usize,
    allocator: std.mem.Allocator,
    depth: usize,
) layout_mod.LayoutError!void {
    if (depth > layout_mod.box.max_depth or parent_id >= tree.nodes.items.len) return;
    const children = try paintOrder(tree, parent_id, allocator);
    defer children.deinit(allocator);
    for (children.ids) |cid| {
        const cn = &tree.nodes.items[cid];
        if (cn.style.display == .none or cn.style.display.isColumn()) continue;

        const is_ctx = createsStackingContext(tree, node_extras, cid, false);
        const is_clip = cn.style.overflow_x.clips() or cn.style.overflow_y.clips();

        if (is_ctx) {
            const zv = cn.style.z_index orelse 0;
            const ord = dom_order.*;
            dom_order.* += 1;
            if (zv < 0) {
                try neg.append(allocator, .{
                    .id = cid,
                    .z_index = zv,
                    .dom_order = ord,
                    .scroll_dx = scroll_dx,
                    .scroll_dy = scroll_dy,
                    .clip = clip,
                });
            } else if (zv > 0) {
                try pos.append(allocator, .{
                    .id = cid,
                    .z_index = zv,
                    .dom_order = ord,
                    .scroll_dx = scroll_dx,
                    .scroll_dy = scroll_dy,
                    .clip = clip,
                });
            } else {
                try zero_or_pos.append(allocator, .{
                    .id = cid,
                    .scroll_dx = scroll_dx,
                    .scroll_dy = scroll_dy,
                    .clip = clip,
                    .is_stacking_context = true,
                });
            }
            continue;
        }

        if (cn.style.position != .static) {
            // Positioned with z-index: auto participates in Phase 6 in DOM order,
            // while its own stacking-context descendants still bubble up to this stacking context.
            dom_order.* += 1;
            try zero_or_pos.append(allocator, .{
                .id = cid,
                .scroll_dx = scroll_dx,
                .scroll_dy = scroll_dy,
                .clip = clip,
                .is_stacking_context = false,
            });
            if (!is_clip) {
                const next_dx = scroll_dx - cn.scroll_x;
                const next_dy = scroll_dy - cn.scroll_y;
                try collectPositionedAndStacking(
                    tree,
                    node_extras,
                    cid,
                    next_dx,
                    next_dy,
                    combined(clip, cssClip(tree, node_extras, cid, scroll_dx, scroll_dy)),
                    neg,
                    zero_or_pos,
                    pos,
                    dom_order,
                    allocator,
                    depth + 1,
                );
            }
            continue;
        }

        // Non-positioned, non-stacking-context node: if it clips, we handle it as a
        // self-contained flow subtree so its clip wraps its children cleanly.
        if (is_clip) {
            continue;
        }

        const next_dx = scroll_dx - cn.scroll_x;
        const next_dy = scroll_dy - cn.scroll_y;
        try collectPositionedAndStacking(
            tree,
            node_extras,
            cid,
            next_dx,
            next_dy,
            clip,
            neg,
            zero_or_pos,
            pos,
            dom_order,
            allocator,
            depth + 1,
        );
    }
}

fn isFlexOrGrid(tree: *const layout_mod.LayoutTree, id: NodeId) bool {
    if (id == layout_mod.box.invalid_node or id >= tree.nodes.items.len) return false;
    const display = tree.nodes.items[id].style.display;
    return display == .flex or display == .grid;
}

const Children = struct {
    ids: []const NodeId,
    /// Null when `ids` are those of the tree.
    owned: ?[]NodeId = null,

    fn deinit(self: Children, allocator: std.mem.Allocator) void {
        if (self.owned) |ids| allocator.free(ids);
    }
};

/// The children in the order in which they are painted, which `order` changes for items.
fn paintOrder(tree: *const layout_mod.LayoutTree, parent_id: NodeId, allocator: std.mem.Allocator) error{OutOfMemory}!Children {
    const ids = tree.nodes.items[parent_id].logicalChildren();
    if (!isFlexOrGrid(tree, parent_id)) return .{ .ids = ids };
    for (ids) |id| {
        if (orderOf(tree, id) != 0) break;
    } else return .{ .ids = ids };
    const sorted = try allocator.dupe(NodeId, ids);
    std.mem.sort(NodeId, sorted, tree, struct {
        fn less(of: *const layout_mod.LayoutTree, a: NodeId, b: NodeId) bool {
            return orderOf(of, a) < orderOf(of, b);
        }
    }.less);
    return .{ .ids = sorted, .owned = sorted };
}

/// A box out of flow is no item, and counts as one of `order: 0`.
fn orderOf(tree: *const layout_mod.LayoutTree, id: NodeId) i32 {
    const s = &tree.nodes.items[id].style;
    return if (s.position == .absolute or s.position == .fixed) 0 else s.order;
}

const FlowPhase = enum {
    blocks,
    floats,
    inlines,
};

fn emitFlowPhase(
    tree: *const layout_mod.LayoutTree,
    node_extras: []const page.NodePaintExtra,
    parent_id: NodeId,
    scroll_dx: f32,
    scroll_dy: f32,
    phase: FlowPhase,
    list: *RenderDisplayList,
    depth: usize,
) layout_mod.LayoutError!void {
    if (depth > layout_mod.box.max_depth or parent_id >= tree.nodes.items.len) return;

    const has_items = isFlexOrGrid(tree, parent_id);
    if (has_items and phase != .inlines) return;
    const children = try paintOrder(tree, parent_id, list.allocator);
    defer children.deinit(list.allocator);
    for (children.ids) |cid| {
        const cn = &tree.nodes.items[cid];
        // The table paints the columns.
        if (cn.style.display == .none or cn.style.display.isColumn()) continue;
        if (createsStackingContext(tree, node_extras, cid, false)) continue;
        if (cn.style.position != .static) continue;

        const is_float = cn.style.float != .none and !has_items;
        const is_inline_atomic = cn.style.isInlineAtomic() or cn.kind == .image or (has_items and cn.kind != .text);
        const is_inline_flow = cn.style.display == .inline_flow or cn.kind == .text;
        const is_clip = cn.style.overflow_x.clips() or cn.style.overflow_y.clips();

        if (is_float) {
            if (phase == .floats) {
                try emitPseudoStackingSubtree(tree, node_extras, cid, scroll_dx, scroll_dy, list, depth + 1);
            }
            continue;
        }

        if (is_inline_atomic) {
            if (phase == .inlines) {
                try emitPseudoStackingSubtree(tree, node_extras, cid, scroll_dx, scroll_dy, list, depth + 1);
            }
            continue;
        }

        if (is_inline_flow) {
            if (phase == .inlines) {
                if (cn.style.visible) {
                    try emitBoxBackgroundAndBorder(tree, node_extras, cid, scroll_dx, scroll_dy, list);
                    try emitBoxForegroundContent(tree, node_extras, cid, scroll_dx, scroll_dy, list);
                }
            }
            if (phase == .inlines or cn.next_fragment != layout_mod.invalid_node)
                try emitFlowPhase(tree, node_extras, cid, scroll_dx - cn.scroll_x, scroll_dy - cn.scroll_y, phase, list, depth + 1);
            continue;
        }

        // In-flow block-level element.
        if (is_clip) {
            // Clipped block container paints as a self-contained stacking context so its clip
            // properly wraps all of its clipped descendants.
            if (phase == .blocks) {
                try emitStackingContext(tree, node_extras, cid, scroll_dx, scroll_dy, list, depth + 1, false);
            }
            continue;
        }

        if (phase == .blocks and cn.style.visible) {
            try emitBoxBackgroundAndBorder(tree, node_extras, cid, scroll_dx, scroll_dy, list);
        }
        const next_dx = scroll_dx - cn.scroll_x;
        const next_dy = scroll_dy - cn.scroll_y;
        try emitFlowPhase(tree, node_extras, cid, next_dx, next_dy, phase, list, depth + 1);
    }
    if (phase == .blocks and parent_id < node_extras.len) if (node_extras[parent_id].collapsed_borders) |borders| {
        try collapsed_borders.emit(borders, tree, parent_id, scroll_dx, scroll_dy, list);
    };
}

/// Paints an atomic inline-block, float, or `z-index: auto` positioned box
/// (its background/borders, then its in-flow blocks, floats, and inlines, while
/// skipping child stacking contexts which are hoisted to the enclosing stacking context).
fn emitPseudoStackingSubtree(
    tree: *const layout_mod.LayoutTree,
    node_extras: []const page.NodePaintExtra,
    node_id: NodeId,
    scroll_dx: f32,
    scroll_dy: f32,
    list: *RenderDisplayList,
    depth: usize,
) layout_mod.LayoutError!void {
    if (depth > layout_mod.box.max_depth or node_id >= tree.nodes.items.len) return;
    const n = &tree.nodes.items[node_id];
    if (n.style.display == .none) return;

    const clip_x = n.style.overflow_x.clips();
    const clip_y = n.style.overflow_y.clips();
    if (clip_x or clip_y) {
        // Clipped pseudo-stacking box traps all clipped descendants (including child stacking contexts) inside its clip.
        try emitStackingContext(tree, node_extras, node_id, scroll_dx, scroll_dy, list, depth, false);
        return;
    }

    const clip = cssClip(tree, node_extras, node_id, scroll_dx, scroll_dy);
    try pushRect(list, node_id, clip);
    if (n.style.visible) {
        try emitBoxBackgroundAndBorder(tree, node_extras, node_id, scroll_dx, scroll_dy, list);
        try emitBoxForegroundContent(tree, node_extras, node_id, scroll_dx, scroll_dy, list);
    }

    const child_dx = scroll_dx - n.scroll_x;
    const child_dy = scroll_dy - n.scroll_y;

    try emitFlowPhase(tree, node_extras, node_id, child_dx, child_dy, .blocks, list, depth + 1);
    try emitFlowPhase(tree, node_extras, node_id, child_dx, child_dy, .floats, list, depth + 1);
    try emitFlowPhase(tree, node_extras, node_id, child_dx, child_dy, .inlines, list, depth + 1);
    if (clip != null) try list.push(.{ .kind = .pop_clip, .node_id = node_id });
}

/// Whether the box can be hit where its contents are not. An inline box is as large as its text,
/// and one that wraps would also cover text beside it.
fn takesHits(n: *const layout_mod.LayoutNode) bool {
    return n.geom.border.w > 0 and n.geom.border.h > 0 and
        n.kind != .text and n.kind != .image and n.style.display != .inline_flow;
}

fn emitBoxBackgroundAndBorder(
    tree: *const layout_mod.LayoutTree,
    node_extras: []const page.NodePaintExtra,
    id: NodeId,
    dx: f32,
    dy: f32,
    list: *RenderDisplayList,
) layout_mod.LayoutError!void {
    var part = id;
    while (part != layout_mod.invalid_node) : (part = tree.nodes.items[part].next_fragment)
        try emitFragment(tree, node_extras, part, dx, dy, list);
}

fn emitFragment(tree: *const layout_mod.LayoutTree, node_extras: []const page.NodePaintExtra, id: NodeId, dx: f32, dy: f32, list: *RenderDisplayList) layout_mod.LayoutError!void {
    const n = &tree.nodes.items[id];
    const s = &n.style;
    const border = if (s.display == .table) table_backgrounds.withoutCaptions(tree, id) else n.geom.border;
    const br: Rect = .{ .x = border.x + dx, .y = border.y + dy, .w = border.w, .h = border.h };
    const extra: ?*const page.NodePaintExtra = if (id < node_extras.len) &node_extras[id] else null;

    const by_cells = s.display.isTrack() and (if (extra) |ex| ex.shadows.len == 0 else true);
    const has_bg_paint = !by_cells and table_backgrounds.isPainted(s, extra);

    const has_border_paint = s.border_color.isVisible() and s.border.any();
    if (!has_bg_paint and !has_border_paint and takesHits(n)) {
        try list.push(.{ .kind = .hit_box, .node_id = id, .rect = br, .radius = s.border_radius });
    }

    if (has_bg_paint and br.w > 0 and br.h > 0) {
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

    if (has_border_paint and br.w > 0 and br.h > 0) {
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

    if (by_cells and table_backgrounds.isPainted(s, extra)) try table_backgrounds.emitRows(tree, extra, id, dx, dy, list);
    if (s.display == .table) try table_backgrounds.emitColumns(tree, node_extras, id, dx, dy, list);

    if (extra) |ex| {
        if (ex.outline.isVisible() and br.w > 0 and br.h > 0) {
            const ol_color = ex.outline.resolvedColor(s.color);
            if (ol_color.isVisible()) {
                try list.push(.{
                    .kind = .stroke_outline,
                    .node_id = id,
                    .rect = br,
                    .color = ol_color,
                    .stroke_width = ex.outline.width,
                    .radius = s.border_radius,
                });
            }
        }
    }
}

fn emitBoxForegroundContent(
    tree: *const layout_mod.LayoutTree,
    node_extras: []const page.NodePaintExtra,
    id: NodeId,
    dx: f32,
    dy: f32,
    list: *RenderDisplayList,
) layout_mod.LayoutError!void {
    const n = &tree.nodes.items[id];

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

    const ellipsis_max_x = if (n.style.writing.isVertical()) null else resolveEllipsisBound(tree, node_extras, id, dx);
    const decorated_at = raisedDecoration(tree, node_extras, id);
    var runs = tree.runsOf(id);
    while (runs.next()) |run| {
        try list.push(.{
            .kind = .draw_text,
            .node_id = id,
            .rect = .{ .x = run.x + dx, .y = run.y + dy, .w = run.width, .h = run.height },
            .color = run.color,
            .text = run.text,
            .font = run.font,
            .line = run.mode,
            .baseline = run.baseline + if (run.stands) dx else dy,
            .decoration_drop = if (decorated_at) |raised| run.raised - raised else 0,
            .ellipsis_max_x = ellipsis_max_x,
        });
    }
}

/// How far the box that a text has its decoration from stands above the baseline of the line. Null without decoration.
fn raisedDecoration(tree: *const layout_mod.LayoutTree, node_extras: []const page.NodePaintExtra, text: NodeId) ?f32 {
    if (text >= node_extras.len or !node_extras[text].text_decoration.any()) return null;
    var cur = tree.nodes.items[text].parent;
    while (cur < node_extras.len and cur < tree.nodes.items.len) : (cur = tree.nodes.items[cur].parent) {
        const n = &tree.nodes.items[cur];
        if (n.style.display != .inline_flow) break;
        if (node_extras[cur].text_decoration.is_own) return n.geom.raised;
    }
    return 0;
}

/// Checks if `node_id` or an immediate clipping block ancestor has `text-overflow: ellipsis`
/// with horizontal clipping (`overflow-x: hidden/clip/scroll/auto`), returning its right content edge.
fn resolveEllipsisBound(
    tree: *const layout_mod.LayoutTree,
    node_extras: []const page.NodePaintExtra,
    node_id: NodeId,
    dx: f32,
) ?f32 {
    var cur = node_id;
    var steps: usize = 0;
    while (cur != layout_mod.box.invalid_node and cur < tree.nodes.items.len and steps < 8) : (steps += 1) {
        const cn = &tree.nodes.items[cur];
        if (cur < node_extras.len and node_extras[cur].text_overflow == .ellipsis) {
            if (cn.style.overflow_x.clips()) {
                return cn.geom.content.x + cn.geom.content.w + dx;
            }
        }
        if (cur != node_id and cn.style.display != .inline_flow and cn.kind != .text) break;
        cur = cn.parent;
    }
    return null;
}
