const std = @import("std");
const tree_mod = @import("tree.zig");
const box = @import("box.zig");
const frames = @import("frames.zig");

const LayoutTree = tree_mod.LayoutTree;
const NodeId = box.NodeId;

/// Whether the content of a box goes on to the left, and upwards, so that it scrolls to numbers below zero.
pub const Flips = struct {
    x: bool = false,
    y: bool = false,

    pub fn of(tree: *const LayoutTree, id: NodeId) Flips {
        if (!tree.has_frames) return .{};
        const own = frames.frameIn(tree, id);
        return .{ .x = own.lineStart() == .right or own.blockStart() == .right, .y = own.lineStart() == .bottom };
    }

    /// Mirrors a rectangle so that content goes on to the right and downwards.
    fn turn(self: Flips, r: box.Rect) box.Rect {
        return .{ .x = if (self.x) 0 - r.right() else r.x, .y = if (self.y) 0 - r.bottom() else r.y, .w = r.w, .h = r.h };
    }
};

/// How far a box can scroll that shows `most` less than all of its content.
pub fn clampScroll(to: f32, most: f32, flips: bool) f32 {
    const end = @max(0, most);
    return if (flips) std.math.clamp(to, 0 - end, 0) else std.math.clamp(to, 0, end);
}

/// The size of everything that `id` can scroll to.
pub fn scrollSize(tree: *const LayoutTree, id: NodeId, flips: Flips, depth: usize) box.Size {
    const pad = flips.turn(tree.nodes.items[id].geom.padding);
    var max_r = pad.right();
    var max_b = pad.bottom();
    accumulate(tree, id, flips, &max_r, &max_b, depth);
    return .{ .w = @max(pad.w, max_r - pad.x), .h = @max(pad.h, max_b - pad.y) };
}

pub fn finalizeScrollBounds(tree: *LayoutTree, id: NodeId, depth: usize) void {
    if (id >= tree.nodes.items.len) return;
    const n = &tree.nodes.items[id];
    if (!n.style.overflow_x.clips() and !n.style.overflow_y.clips()) return;
    // Only positions on the page tell how far it is scrolled.
    if (!n.style.frame.same(.page)) return;
    const flips: Flips = .of(tree, id);
    const size = scrollSize(tree, id, flips, depth);
    n.geom.scroll_size = size;
    n.scroll_x = clampScroll(n.scroll_x, if (n.style.overflow_x.scrolls()) size.w - n.geom.padding.w else 0, flips.x);
    n.scroll_y = clampScroll(n.scroll_y, if (n.style.overflow_y.scrolls()) size.h - n.geom.padding.h else 0, flips.y);
    n.geom.scroll_offset = .{ .w = n.scroll_x, .h = n.scroll_y };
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
    accumulate(tree, id, .{}, max_r, max_b, depth);
}

fn accumulate(tree: *const LayoutTree, id: NodeId, flips: Flips, max_r: *f32, max_b: *f32, depth: usize) void {
    if (id >= tree.nodes.items.len) return;
    const n = &tree.nodes.items[id];
    const pad = flips.turn(n.geom.padding);
    extendScrollExtents(tree, id, .{
        .flow = .{ .inside = true },
        .absolute = .{ .inside = n.style.establishesAbsoluteContainingBlock(tree.root == id) },
        .fixed = .{ .inside = n.style.establishesFixedContainingBlock() },
    }, flips, .{ pad.x, pad.y }, max_r, max_b, depth);
}

fn extendScrollExtents(
    tree: *const LayoutTree,
    parent_id: NodeId,
    scopes: ExtentScopes,
    flips: Flips,
    start: [2]f32,
    max_r: *f32,
    max_b: *f32,
    depth: usize,
) void {
    if (depth >= box.max_depth) return;
    for (tree.nodes.items[parent_id].children.items) |cid| {
        const cn = &tree.nodes.items[cid];
        if (cn.style.display == .none) continue;
        const out_of_flow = cn.style.position == .absolute or cn.style.position == .fixed;
        const scope = switch (cn.style.position) {
            .absolute => scopes.absolute,
            .fixed => scopes.fixed,
            else => scopes.flow,
        };
        const area = flips.turn(if (out_of_flow) cn.geom.border else cn.geom.margin);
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
        }, flips, start, max_r, max_b, depth + 1);
    }
}
