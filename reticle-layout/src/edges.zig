//! Margins and paddings that depend on the containing block.

const std = @import("std");
const box = @import("box.zig");
const style_mod = @import("style.zig");
const tree_mod = @import("tree.zig");

const Length = style_mod.Length;
const LayoutTree = tree_mod.LayoutTree;
const NodeId = box.NodeId;

/// The specified lengths behind `LayoutStyle.margin` and `LayoutStyle.padding`, which hold the
/// used values. Order: top, right, bottom, left.
pub const RelativeEdges = struct {
    margin: [4]Length = @splat(.{ .px = 0 }),
    padding: [4]Length = @splat(.{ .px = 0 }),

    pub fn usedMargin(self: *const RelativeEdges, basis: f32) box.Edges {
        return used(self.margin, basis);
    }

    pub fn usedPadding(self: *const RelativeEdges, basis: f32) box.Edges {
        const p = used(self.padding, basis);
        return .{ .top = @max(0, p.top), .right = @max(0, p.right), .bottom = @max(0, p.bottom), .left = @max(0, p.left) };
    }

    fn used(lengths: [4]Length, basis: f32) box.Edges {
        const b = if (std.math.isFinite(basis)) basis else 0;
        var out: [4]f32 = undefined;
        for (&out, lengths) |*o, l| o.* = l.resolveSigned(b) orelse 0;
        return .{ .top = out[0], .right = out[1], .bottom = out[2], .left = out[3] };
    }
};

/// Gives `id` the margins and paddings it uses in a containing block that is `basis` wide. An
/// `auto` margin is zero until the formatting context hands out the free space.
pub fn resolveEdges(tree: *LayoutTree, id: NodeId, basis: f32) void {
    const s = &tree.nodes.items[id].style;
    const relative = s.relative_edges orelse return;
    s.margin = inFrame(s, relative.usedMargin(basis));
    s.padding = inFrame(s, relative.usedPadding(basis));
}

/// `RelativeEdges` are always as on the page.
fn inFrame(s: *const style_mod.LayoutStyle, e: box.Edges) box.Edges {
    const v = s.frame.fromSides(f32, .{ e.top, e.right, e.bottom, e.left });
    return .{ .top = v[0], .right = v[1], .bottom = v[2], .left = v[3] };
}

/// Whether the top, right, bottom and left margins are `auto`.
pub fn autoMargins(s: *const style_mod.LayoutStyle) [4]bool {
    const relative = s.relative_edges orelse return @splat(false);
    var out: [4]bool = undefined;
    for (&out, relative.margin) |*o, l| o.* = l == .auto;
    return s.frame.fromSides(bool, out);
}

/// Hands the free horizontal space of a block to its `auto` margins and moves it there.
pub fn applyAutoInlineMargins(tree: *LayoutTree, id: NodeId, available: f32, depth: usize) void {
    const n = &tree.nodes.items[id];
    const auto = autoMargins(&n.style);
    if (!auto[1] and !auto[3]) return;
    const free = available - n.geom.border.w - n.style.margin.horiz();
    if (free > 0) setInlineMargins(tree, id, auto, free, depth);
}

/// The same for an absolutely positioned box between two insets, whose margins make up for what it
/// is too wide, the left one only where the right one is not `auto`.
pub fn applyAutoInlineMarginsBetweenInsets(tree: *LayoutTree, id: NodeId, available: f32, depth: usize) void {
    const n = &tree.nodes.items[id];
    const auto = autoMargins(&n.style);
    if (auto[1] or auto[3]) setInlineMargins(tree, id, auto, available - n.geom.border.w - n.style.margin.horiz(), depth);
}

fn setInlineMargins(tree: *LayoutTree, id: NodeId, auto: [4]bool, free: f32, depth: usize) void {
    const n = &tree.nodes.items[id];
    const left = if (!auto[3]) 0 else if (!auto[1]) free else if (free < 0) 0 else style_mod.snap(free / 2);
    if (auto[3]) n.style.margin.left = left;
    if (auto[1]) n.style.margin.right = free - left;
    tree.syncBoxes(id, n.geom.content);
    tree.shiftSubtree(id, left, 0, depth);
}

/// The same for the vertical margins of an absolutely positioned box between two insets, which are
/// equal even where the box does not fit.
pub fn applyAutoBlockMargins(tree: *LayoutTree, id: NodeId, available: f32, depth: usize) void {
    const n = &tree.nodes.items[id];
    const auto = autoMargins(&n.style);
    if (!auto[0] and !auto[2]) return;
    const free = available - n.geom.border.h - n.style.margin.vert();
    const top = if (!auto[0]) 0 else if (auto[2]) style_mod.snap(free / 2) else free;
    if (auto[0]) n.style.margin.top = top;
    if (auto[2]) n.style.margin.bottom = free - top;
    tree.syncBoxes(id, n.geom.content);
    tree.shiftSubtree(id, 0, top, depth);
}
