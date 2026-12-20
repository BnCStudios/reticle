const std = @import("std");
const box = @import("box.zig");

const NodeId = box.NodeId;
const Rect = box.Rect;
const Edges = box.Edges;
const LayoutTree = box.LayoutTree;
const LayoutError = box.LayoutError;
const ScrollBoxMetrics = box.ScrollBoxMetrics;

pub const OffsetMetrics = struct {
    offset_parent: NodeId = box.invalid_node,
    offset_left: f32 = 0,
    offset_top: f32 = 0,
    offset_width: f32 = 0,
    offset_height: f32 = 0,
};

pub const IntersectionOptions = struct {
    /// Scroll/clipping root node; `box.invalid_node` uses the layout viewport.
    root: NodeId = box.invalid_node,
    /// Margins added to each side of the root bounds (positive expands, negative shrinks).
    root_margin: Edges = .{},
    /// Sorted or unsorted intersection ratio thresholds in `[0.0, 1.0]`.
    thresholds: []const f32 = &.{0.0},
};

pub const IntersectionEntry = struct {
    target: NodeId = box.invalid_node,
    bounding_client_rect: Rect = .{},
    root_bounds: Rect = .{},
    intersection_rect: Rect = .{},
    intersection_ratio: f32 = 0.0,
    is_intersecting: bool = false,
    crossed_threshold: ?f32 = null,
};

/// Returns CSSOM View scroll-box metrics (`clientWidth`/`clientHeight`,
/// `scrollWidth`/`scrollHeight`, `scrollLeft`/`scrollTop`, and max scroll extents).
pub fn getScrollBoxMetrics(tree: *const LayoutTree, node_id: NodeId) ?ScrollBoxMetrics {
    if (node_id >= tree.nodes.items.len) return null;
    const n = tree.nodes.items[node_id];
    if (n.style.display == .none) return .{};

    const pad = n.geom.padding;
    const client_w = box.sanitizeNonNeg(pad.w);
    const client_h = box.sanitizeNonNeg(pad.h);

    var scroll_w = @max(client_w, box.sanitizeNonNeg(n.geom.scroll_size.w));
    var scroll_h = @max(client_h, box.sanitizeNonNeg(n.geom.scroll_size.h));

    // For non-clipping containers, compute extent from direct/descendant in-flow children.
    if (!n.style.overflow_x.clips() and !n.style.overflow_y.clips()) {
        var max_r: f32 = pad.x + pad.w;
        var max_b: f32 = pad.y + pad.h;
        collectUnclippedExtents(tree, node_id, &max_r, &max_b, 0);
        scroll_w = @max(scroll_w, max_r - pad.x);
        scroll_h = @max(scroll_h, max_b - pad.y);
    }

    const max_sx: f32 = if (n.style.overflow_x.scrolls()) @max(0.0, scroll_w - client_w) else 0.0;
    const max_sy: f32 = if (n.style.overflow_y.scrolls()) @max(0.0, scroll_h - client_h) else 0.0;

    return .{
        .client_width = client_w,
        .client_height = client_h,
        .scroll_width = scroll_w,
        .scroll_height = scroll_h,
        .scroll_left = box.sanitizeNonNeg(n.scroll_x),
        .scroll_top = box.sanitizeNonNeg(n.scroll_y),
        .max_scroll_x = max_sx,
        .max_scroll_y = max_sy,
    };
}

fn collectUnclippedExtents(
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
            collectUnclippedExtents(tree, cid, &sub_r, &sub_b, depth + 1);
            if (!cn.style.overflow_x.clips()) max_r.* = @max(max_r.*, sub_r);
            if (!cn.style.overflow_y.clips()) max_b.* = @max(max_b.*, sub_b);
        }
    }
}

/// Computes `Element.getBoundingClientRect()` — the node's border-box in viewport
/// coordinates, accounting for ancestor scroll offsets and CSS transforms.
pub fn getBoundingClientRect(tree: *const LayoutTree, node_id: NodeId) ?Rect {
    if (node_id >= tree.nodes.items.len) return null;
    const n = tree.nodes.items[node_id];
    if (n.style.display == .none) return .{};

    return projectRectToViewport(tree, node_id, n.geom.border);
}

/// Computes `Element.getClientRects()` — one viewport-space `Rect` per line run for
/// text/inline elements, or a single border-box rect for block/replaced elements.
/// Caller owns the returned slice and must free it with `allocator`.
pub fn getClientRects(
    tree: *const LayoutTree,
    node_id: NodeId,
    allocator: std.mem.Allocator,
) LayoutError![]Rect {
    if (node_id >= tree.nodes.items.len) return error.InvalidNode;
    const n = tree.nodes.items[node_id];
    if (n.style.display == .none) {
        return try allocator.alloc(Rect, 0);
    }

    var rects: std.ArrayList(Rect) = .empty;
    errdefer rects.deinit(allocator);

    if (n.kind == .text or n.style.display == .inline_flow) {
        for (tree.line_runs.items) |run| {
            if (run.node_id == node_id or (n.style.display == .inline_flow and isStrictDescendant(tree, run.node_id, node_id))) {
                const raw: Rect = .{ .x = run.x, .y = run.y, .w = run.width, .h = run.height };
                const vp_rect = projectRectToViewport(tree, run.node_id, raw);
                try rects.append(allocator, vp_rect);
                if (rects.items.len >= box.max_line_runs) break;
            }
        }
        if (rects.items.len > 0) {
            return try rects.toOwnedSlice(allocator);
        }
    }

    const bcr = projectRectToViewport(tree, node_id, n.geom.border);
    try rects.append(allocator, bcr);
    return try rects.toOwnedSlice(allocator);
}

/// Computes CSSOM View `offsetParent`, `offsetLeft`, `offsetTop`, `offsetWidth`,
/// and `offsetHeight` for `node_id`.
pub fn getOffsetMetrics(tree: *const LayoutTree, node_id: NodeId) ?OffsetMetrics {
    if (node_id >= tree.nodes.items.len) return null;
    const n = tree.nodes.items[node_id];
    if (n.style.display == .none) return .{};

    const br = n.geom.border;
    const offset_parent = findOffsetParent(tree, node_id);
    if (offset_parent == box.invalid_node or offset_parent >= tree.nodes.items.len) {
        return .{
            .offset_parent = box.invalid_node,
            .offset_left = br.x,
            .offset_top = br.y,
            .offset_width = br.w,
            .offset_height = br.h,
        };
    }

    const op = tree.nodes.items[offset_parent];
    // Per CSSOM View, offsetLeft/offsetTop are relative to the offsetParent's padding edge.
    const origin_x = op.geom.padding.x;
    const origin_y = op.geom.padding.y;
    return .{
        .offset_parent = offset_parent,
        .offset_left = br.x - origin_x,
        .offset_top = br.y - origin_y,
        .offset_width = br.w,
        .offset_height = br.h,
    };
}

fn findOffsetParent(tree: *const LayoutTree, node_id: NodeId) NodeId {
    if (node_id == tree.root) return box.invalid_node;
    const n = tree.nodes.items[node_id];
    const is_fixed = n.style.position == .fixed;

    var cur = n.parent;
    var steps: usize = 0;
    while (cur != box.invalid_node and cur < tree.nodes.items.len and steps < box.max_depth) : (steps += 1) {
        const anc = tree.nodes.items[cur];
        if (is_fixed) {
            if (anc.style.establishesFixedContainingBlock()) return cur;
        } else {
            if (anc.style.position != .static or
                anc.style.has_transform or
                anc.style.display == .table or
                anc.style.display == .table_cell or
                cur == tree.root)
            {
                return cur;
            }
        }
        cur = anc.parent;
    }
    return box.invalid_node;
}

/// Deterministic W3C `IntersectionObserver` calculation for `target` against `options.root`
/// (or the layout viewport when `options.root == box.invalid_node`), honoring `root_margin`,
/// ancestor overflow clipping, scroll offsets, transforms, and `thresholds`.
pub fn computeIntersection(
    tree: *const LayoutTree,
    target: NodeId,
    options: IntersectionOptions,
) IntersectionEntry {
    if (target >= tree.nodes.items.len) return .{};
    const tn = tree.nodes.items[target];
    if (tn.style.display == .none) return .{ .target = target };

    const using_viewport = (options.root == box.invalid_node);
    if (!using_viewport) {
        if (options.root >= tree.nodes.items.len) return .{ .target = target };
        if (tree.nodes.items[options.root].style.display == .none) return .{ .target = target };
        if (target != options.root and !isStrictDescendant(tree, target, options.root)) {
            return .{ .target = target };
        }
    }

    const base_root: Rect = if (using_viewport)
        .{ .x = 0, .y = 0, .w = tree.viewport_width, .h = tree.viewport_height }
    else
        projectRectToViewport(tree, options.root, tree.nodes.items[options.root].geom.padding);

    const root_bounds = applyRootMargin(base_root, options.root_margin);
    const target_rect = projectRectToViewport(tree, target, tn.geom.border);

    // Walk intermediate ancestors between `target` and `root`, intersecting any overflow clips.
    var clipped = target_rect;
    var clipped_empty = false;

    const fixed_trapped_by = if (tn.style.position == .fixed) findFixedContainingAncestor(tree, target) else box.invalid_node;
    const escapes_all_ancestors = (tn.style.position == .fixed and fixed_trapped_by == box.invalid_node);

    if (!escapes_all_ancestors) {
        var cur = tn.parent;
        var steps: usize = 0;
        var passed_fixed_cb = (tn.style.position != .fixed);

        while (cur != box.invalid_node and cur < tree.nodes.items.len and steps < box.max_depth) : (steps += 1) {
            if (!using_viewport and cur == options.root) break;
            if (!passed_fixed_cb and cur == fixed_trapped_by) {
                passed_fixed_cb = true;
            }
            if (passed_fixed_cb) {
                const anc = tree.nodes.items[cur];
                const cx = anc.style.overflow_x.clips();
                const cy = anc.style.overflow_y.clips();
                if (cx or cy) {
                    const anc_pad = projectRectToViewport(tree, cur, anc.geom.padding);
                    const anc_clip = box.buildAxisClipRect(anc_pad, cx, cy);
                    const next = intersectRectStrict(clipped, anc_clip);
                    clipped = next.rect;
                    if (!next.intersects) {
                        clipped_empty = true;
                        break;
                    }
                }
            }
            cur = tree.nodes.items[cur].parent;
        }
    }

    if (clipped_empty) {
        return .{
            .target = target,
            .bounding_client_rect = target_rect,
            .root_bounds = root_bounds,
            .intersection_rect = .{},
            .intersection_ratio = 0.0,
            .is_intersecting = false,
            .crossed_threshold = null,
        };
    }

    const hit = intersectRectStrict(clipped, root_bounds);
    const target_area = target_rect.w * target_rect.h;
    const inter_area = hit.rect.w * hit.rect.h;

    const is_intersecting: bool = if (target_area > 0.0)
        (hit.rect.w > 0.0 and hit.rect.h > 0.0)
    else
        hit.edge_touch;

    const ratio: f32 = if (!is_intersecting)
        0.0
    else if (target_area > 0.0)
        std.math.clamp(inter_area / target_area, 0.0, 1.0)
    else
        1.0;

    var crossed: ?f32 = null;
    if (is_intersecting) {
        for (options.thresholds) |raw_th| {
            const th = std.math.clamp(box.sanitizeNonNeg(raw_th), 0.0, 1.0);
            const passes = if (th == 0.0) is_intersecting else (ratio + 1.0e-5 >= th);
            if (passes) {
                crossed = if (crossed) |prev| @max(prev, th) else th;
            }
        }
    }

    return .{
        .target = target,
        .bounding_client_rect = target_rect,
        .root_bounds = root_bounds,
        .intersection_rect = if (is_intersecting) hit.rect else .{},
        .intersection_ratio = ratio,
        .is_intersecting = is_intersecting,
        .crossed_threshold = crossed,
    };
}

/// Returns true when the transition from `(prev_intersecting, prev_ratio)` to `next`
/// crosses any configured threshold in `thresholds`.
pub fn hasCrossedThreshold(
    prev_intersecting: bool,
    prev_ratio: f32,
    next: IntersectionEntry,
    thresholds: []const f32,
) bool {
    if (prev_intersecting != next.is_intersecting) return true;
    for (thresholds) |raw_th| {
        const th = std.math.clamp(box.sanitizeNonNeg(raw_th), 0.0, 1.0);
        const was_above = if (th == 0.0) prev_intersecting else (prev_ratio + 1.0e-5 >= th);
        const now_above = if (th == 0.0) next.is_intersecting else (next.intersection_ratio + 1.0e-5 >= th);
        if (was_above != now_above) return true;
    }
    return false;
}

fn applyRootMargin(r: Rect, m: Edges) Rect {
    const ml = box.sanitizeFinite(m.left);
    const mr = box.sanitizeFinite(m.right);
    const mt = box.sanitizeFinite(m.top);
    const mb = box.sanitizeFinite(m.bottom);
    return .{
        .x = r.x - ml,
        .y = r.y - mt,
        .w = @max(0.0, r.w + ml + mr),
        .h = @max(0.0, r.h + mt + mb),
    };
}

fn intersectRectStrict(a: Rect, b: Rect) struct { rect: Rect, intersects: bool, edge_touch: bool } {
    const x0 = @max(a.x, b.x);
    const y0 = @max(a.y, b.y);
    const x1 = @min(a.x + a.w, b.x + b.w);
    const y1 = @min(a.y + a.h, b.y + b.h);
    const edge_touch = (x1 >= x0 and y1 >= y0);
    const positive = (x1 > x0 and y1 > y0);
    return .{
        .rect = if (positive) .{ .x = x0, .y = y0, .w = x1 - x0, .h = y1 - y0 } else .{ .x = x0, .y = y0, .w = 0, .h = 0 },
        .intersects = positive or edge_touch,
        .edge_touch = edge_touch,
    };
}

fn projectRectToViewport(tree: *const LayoutTree, node_id: NodeId, local_rect: Rect) Rect {
    if (node_id >= tree.nodes.items.len) return local_rect;

    var r = local_rect;
    const self_node = tree.nodes.items[node_id];

    // Apply the node's own CSS transform around its border-box center.
    if (self_node.style.has_transform) {
        r = applyNodeTransform(r, self_node.geom.border, self_node.style);
    }

    const is_fixed = self_node.style.position == .fixed;
    const fixed_cb = if (is_fixed) findFixedContainingAncestor(tree, node_id) else box.invalid_node;
    if (is_fixed and fixed_cb == box.invalid_node) {
        // Viewport-fixed element is unaffected by ancestor scroll offsets or transforms.
        return r;
    }

    // Walk ancestors up to root, applying scroll offsets and ancestor transforms.
    var cur = self_node.parent;
    var steps: usize = 0;
    var apply_scroll = !is_fixed;
    while (cur != box.invalid_node and cur < tree.nodes.items.len and steps < box.max_depth) : (steps += 1) {
        const anc = tree.nodes.items[cur];
        if (!apply_scroll and cur == fixed_cb) {
            apply_scroll = true;
        }
        if (apply_scroll) {
            r.x -= anc.scroll_x;
            r.y -= anc.scroll_y;
            if (anc.style.has_transform) {
                r = applyNodeTransform(r, anc.geom.border, anc.style);
            }
        }
        cur = anc.parent;
    }
    return r;
}

fn applyNodeTransform(r: Rect, origin_box: Rect, style: box.LayoutStyle) Rect {
    const sx = @abs(box.sanitizePos(style.transform_scale_x, 1.0));
    const sy = @abs(box.sanitizePos(style.transform_scale_y, 1.0));
    const dx = box.sanitizeFinite(style.transform_dx);
    const dy = box.sanitizeFinite(style.transform_dy);

    const cx = origin_box.x + origin_box.w * 0.5;
    const cy = origin_box.y + origin_box.h * 0.5;

    return .{
        .x = cx + (r.x - cx) * sx + dx,
        .y = cy + (r.y - cy) * sy + dy,
        .w = r.w * sx,
        .h = r.h * sy,
    };
}

fn findFixedContainingAncestor(tree: *const LayoutTree, node_id: NodeId) NodeId {
    var cur = tree.nodes.items[node_id].parent;
    var steps: usize = 0;
    while (cur != box.invalid_node and cur < tree.nodes.items.len and steps < box.max_depth) : (steps += 1) {
        if (tree.nodes.items[cur].style.establishesFixedContainingBlock()) return cur;
        cur = tree.nodes.items[cur].parent;
    }
    return box.invalid_node;
}

fn isStrictDescendant(tree: *const LayoutTree, candidate: NodeId, ancestor: NodeId) bool {
    if (candidate >= tree.nodes.items.len or ancestor >= tree.nodes.items.len) return false;
    var cur = tree.nodes.items[candidate].parent;
    var steps: usize = 0;
    while (cur != box.invalid_node and cur < tree.nodes.items.len and steps < box.max_depth) : (steps += 1) {
        if (cur == ancestor) return true;
        cur = tree.nodes.items[cur].parent;
    }
    return false;
}
