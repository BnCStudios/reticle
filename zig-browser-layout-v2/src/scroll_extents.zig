const std = @import("std");
const tree_mod = @import("tree.zig");
const box = @import("box.zig");

const LayoutTree = tree_mod.LayoutTree;
const NodeId = box.NodeId;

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
