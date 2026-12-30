//! Which boxes beside each other in a flex line or a grid track share a baseline, and where it is.

const std = @import("std");
const box = @import("box.zig");
const frames = @import("frames.zig");
const style_mod = @import("style.zig");
const tree_mod = @import("tree.zig");
const writing_mode = @import("writing_mode.zig");

const LayoutStyle = style_mod.LayoutStyle;
const LayoutTree = tree_mod.LayoutTree;

/// A baseline of a box that others share, counted from one side of the container.
pub const Baseline = struct {
    /// From the edge of the border box on that side.
    ascent: f32,
    from_end: bool = false,

    fn opposite(self: Baseline, extent: f32) Baseline {
        return .{ .ascent = extent - self.ascent, .from_end = !self.from_end };
    }
};

/// What the item `id` shares along an axis of its container: `y` if the items stand beside each other,
/// `x` if they are below each other. `extent` is the size of its border box along it.
pub fn ofItem(tree: *const LayoutTree, id: box.NodeId, container: *const LayoutStyle, axis: writing_mode.Axis, last: bool, extent: f32) Baseline {
    const n = &tree.nodes.items[id];
    const around = n.style.frame;
    const own = frames.ownFrame(n, around);
    const first: Baseline = if (own.isTurnedFrom(around) == (axis == .x)) blk: {
        // The lines of the box go along with those of the others.
        const from_end = !around.agrees(own, axis);
        if (inItself(tree, id, last)) |ascent| {
            const scrolls = n.style.overflow_x.isScrollContainer() or n.style.overflow_y.isScrollContainer();
            return .{ .ascent = if (scrolls) std.math.clamp(ascent, 0, @max(0, extent)) else ascent, .from_end = from_end != last };
        }
        // Without lines the container says which baseline is meant, and the box which side is above it.
        const middle = container.hasMiddleBaseline();
        break :blk .{ .ascent = if (middle) style_mod.snap(extent / 2) else if (n.style.flipsLines()) 0 else extent, .from_end = from_end };
    } else if (axis == .y)
        .{ .ascent = container.baselineWithout(extent) }
    else if (container.writing.isVertical())
        // Lines that cross those of the container lie as on a page without vertical text.
        .{ .ascent = if (container.hasMiddleBaseline()) style_mod.snap(extent / 2) else extent, .from_end = around.lineStart() == .bottom }
    else
        .{ .ascent = if (around.lineStart() == .left) 0 else extent };
    return if (last) first.opposite(extent) else first;
}

/// From the edge of the border box where the lines start, or from the other one, to the first or the
/// last line in the box.
fn inItself(tree: *const LayoutTree, id: box.NodeId, last: bool) ?f32 {
    const n = &tree.nodes.items[id];
    const g = &n.geom;
    if (n.style.frame.same(frames.ownFrame(n, n.style.frame))) return between(g, last);
    const turned = tree.turned.get(id) orelse return null;
    return if (last) turned.descent else turned.ascent;
}

pub fn between(g: *const tree_mod.BoxGeom, last: bool) ?f32 {
    if (!g.has_baseline) return null;
    return if (last)
        g.border.y + g.border.h - g.content.y - g.last_baseline
    else
        g.content.y - g.border.y + g.baseline;
}

/// Where a container has the first or the last baseline of its item `id`, on the y axis.
pub fn throughItem(tree: *const LayoutTree, id: box.NodeId, container: *const LayoutStyle, last: bool) f32 {
    const outer = tree.nodes.items[id].geom.border;
    const shared = ofItem(tree, id, container, .y, last, outer.h);
    return if (shared.from_end) outer.bottom() - shared.ascent else outer.y + shared.ascent;
}

/// Where the baseline of the last line of a box is on the y axis.
pub fn lastOf(g: *const tree_mod.BoxGeom) f32 {
    return if (g.has_baseline) g.content.y + g.last_baseline else g.border.y + g.border.h;
}

/// Gives a table whose rows are in place the baselines of its first and its last row.
pub fn setOfTable(tree: *LayoutTree, id: box.NodeId) void {
    var rows: [2]?box.NodeId = .{ null, null };
    noteRows(tree, id, &rows);
    const g = &tree.nodes.items[id].geom;
    const first = ofRow(tree, rows[0] orelse return) orelse return;
    g.baseline = first - g.content.y;
    g.last_baseline = (ofRow(tree, rows[1].?) orelse first) - g.content.y;
    g.has_baseline = true;
}

fn noteRows(tree: *const LayoutTree, id: box.NodeId, rows: *[2]?box.NodeId) void {
    for (tree.nodes.items[id].children.items) |child| {
        const n = &tree.nodes.items[child];
        switch (n.style.display) {
            .table_row_group, .table_header_group, .table_footer_group => noteRows(tree, child, rows),
            .table_row => {
                const y = n.geom.border.y;
                if (rows[0] == null or y < tree.nodes.items[rows[0].?].geom.border.y) rows[0] = child;
                if (rows[1] == null or y >= tree.nodes.items[rows[1].?].geom.border.y) rows[1] = child;
            },
            // Cells without a row are one.
            .table_cell => if (rows[0] == null) {
                rows.* = .{ id, id };
            },
            else => {},
        }
    }
}

/// The lowest of the baselines of the cells of a row that share theirs, or else the lowest edge of their content.
fn ofRow(tree: *const LayoutTree, id: box.NodeId) ?f32 {
    var shared: ?f32 = null;
    var lowest: ?f32 = null;
    for (tree.nodes.items[id].children.items) |child| {
        const n = &tree.nodes.items[child];
        if (n.style.display != .table_cell) continue;
        const g = &n.geom;
        lowest = @max(lowest orelse -std.math.inf(f32), g.content.y + g.content.h);
        if (n.style.vertical_align == .baseline and g.has_baseline) shared = @max(shared orelse -std.math.inf(f32), g.content.y + g.baseline);
    }
    return shared orelse lowest;
}

/// The most room that boxes in a line or track need on either side of the baselines that they share.
pub const Room = struct {
    /// Less than nothing where a baseline is outside of its box.
    before: [2]f32 = @splat(-std.math.inf(f32)),
    after: [2]f32 = @splat(-std.math.inf(f32)),

    /// `margins` are those at the start and the end.
    pub fn add(self: *Room, b: Baseline, extent: f32, margins: [2]f32) void {
        const side = @intFromBool(b.from_end);
        self.before[side] = @max(self.before[side], margins[side] + b.ascent);
        self.after[side] = @max(self.after[side], extent - b.ascent + margins[1 - side]);
    }

    pub fn total(self: *const Room) f32 {
        return @max(0, self.before[0] + self.after[0], self.before[1] + self.after[1]);
    }

    /// How far the margin box is from the side that its baseline is counted from.
    pub fn shift(self: *const Room, b: Baseline, margins: [2]f32) f32 {
        const side = @intFromBool(b.from_end);
        return self.before[side] - margins[side] - b.ascent;
    }
};
