//! Where an absolutely positioned box lies: at the side that its alignment names, either of the place
//! that it would have in the flow or of what its insets leave.

const box = @import("box.zig");
const style = @import("style.zig");
const tree_mod = @import("tree.zig");

const LayoutTree = tree_mod.LayoutTree;
const NodeId = box.NodeId;
const Rect = box.Rect;

pub const Edge = enum {
    start,
    center,
    end,

    fn of(mode: style.AlignItems) Edge {
        return switch (mode) {
            .stretch, .start, .flex_start, .baseline => .start,
            .center => .center,
            .end, .flex_end, .last_baseline => .end,
        };
    }

    fn opposite(self: Edge) Edge {
        return switch (self) {
            .start => .end,
            .center => .center,
            .end => .start,
        };
    }
};

pub const Place = struct {
    edge: Edge = .start,
    /// A box that does not fit starts at the start.
    safe: bool = false,

    /// From the start of the space to that of the box, given what the box leaves free.
    pub fn offset(self: Place, free: f32) f32 {
        if (self.safe and free < 0) return 0;
        return switch (self.edge) {
            .start => 0,
            .center => style.snap(free / 2),
            .end => free,
        };
    }

    /// The same for a box between two insets, which rather leaves them than the containing block
    /// unless its alignment is safe.
    /// `before` and `after` are the insets.
    pub fn offsetBetween(self: Place, free: f32, before: f32, after: f32) f32 {
        const at = self.offset(free);
        if (free >= 0 or self.safe or self.edge == .start) return at;
        return @max(-before, @min(at, free + after));
    }

    /// The part of a containing block from `from` to `to` that a box can take which lies like this at
    /// a place from `at` on that is `len` long: its start and its size, which is less than zero where
    /// the place is outside.
    pub fn span(self: Place, at: f32, len: f32, from: f32, to: f32) [2]f32 {
        switch (self.edge) {
            .start => return .{ at, to - at },
            .center => {
                const middle = at + len / 2;
                const half = @max(0, @min(middle - from, to - middle));
                return .{ middle - half, 2 * half };
            },
            .end => return .{ from, at + len - from },
        }
    }
};

pub const Places = struct { x: Place = .{}, y: Place = .{} };

/// How a box without insets lies in the place that it has in the flow of its parent.
pub fn inFlow(tree: *const LayoutTree, id: NodeId) Places {
    const parent = tree.nodes.items[id].parent;
    if (parent == box.invalid_node) return .{};
    const cs = &tree.nodes.items[parent].style;
    const s = &tree.nodes.items[id].style;
    switch (cs.display) {
        .grid => return .{
            .x = .{ .edge = .of(s.effectiveJustify(cs.justify_items)), .safe = s.hasSafeJustify(cs) },
            .y = .{ .edge = .of(s.effectiveAlign(cs.align_items)), .safe = s.hasSafeAlign(cs) },
        },
        .flex => {
            const main: Place = .{ .edge = mainEdge(cs), .safe = cs.safe.justify_content };
            const cross: Place = .{ .edge = crossEdge(cs, s.effectiveAlign(cs.align_items)), .safe = s.hasSafeAlign(cs) };
            return if (cs.flex_direction.isRow()) .{ .x = main, .y = cross } else .{ .x = cross, .y = main };
        },
        else => return .{},
    }
}

fn mainEdge(cs: *const style.LayoutStyle) Edge {
    const edge: Edge = switch (cs.justify_content) {
        .start => return .start,
        .end => return .end,
        .center, .space_around, .space_evenly => .center,
        .normal, .flex_start, .space_between => .start,
        .flex_end => .end,
    };
    return if (cs.flex_direction.isReverse()) edge.opposite() else edge;
}

fn crossEdge(cs: *const style.LayoutStyle, mode: style.AlignItems) Edge {
    const edge: Edge = .of(mode);
    return switch (mode) {
        .stretch, .flex_start, .flex_end => if (cs.flex_wrap == .wrap_reverse) edge.opposite() else edge,
        else => edge,
    };
}

/// How a box between two insets lies there, or null if it fills the space where its size is `auto`.
pub fn betweenInsets(s: *const style.LayoutStyle) struct { x: ?Place, y: ?Place } {
    return .{ .x = own(s.justify_self, s.safe.justify_self), .y = own(s.align_self, s.safe.align_self) };
}

fn own(mode: style.AlignSelf, safe: bool) ?Place {
    return switch (mode) {
        .auto, .normal, .stretch => null,
        inline else => |m| .{ .edge = .of(@field(style.AlignItems, @tagName(m))), .safe = safe },
    };
}

/// The containing block of an absolutely positioned box if that is an area of a grid.
pub fn outerArea(tree: *const LayoutTree, id: NodeId) ?Rect {
    if (!tree.outer_areas.contains(id)) return null;
    const is_fixed = tree.nodes.items[id].style.position == .fixed;
    var around = tree.nodes.items[id].parent;
    while (around != box.invalid_node) : (around = tree.nodes.items[around].parent) {
        const s = &tree.nodes.items[around].style;
        if (if (is_fixed) s.establishesFixedContainingBlock() else s.establishesAbsoluteContainingBlock(tree.root == around)) return containingBlock(tree, around, id);
    }
    return null;
}

/// The containing block that `around` gives to the absolutely positioned box `id` in it. In a grid it
/// is the area that the box asks for.
pub fn containingBlock(tree: *const LayoutTree, around: NodeId, id: NodeId) Rect {
    const g = &tree.nodes.items[around].geom;
    const area = tree.outer_areas.get(id) orelse return g.padding;
    const left = if (area.left) |v| g.content.x + v else g.padding.x;
    const right = if (area.right) |v| g.content.x + v else g.padding.right();
    const top = if (area.top) |v| g.content.y + v else g.padding.y;
    const bottom = if (area.bottom) |v| g.content.y + v else g.padding.bottom();
    return .{ .x = left, .y = top, .w = @max(0, right - left), .h = @max(0, bottom - top) };
}
