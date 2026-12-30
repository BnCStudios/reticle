//! The items of a grid: how each lies in its area, and the size that it has there (CSS Grid 6.2).

const std = @import("std");
const baseline = @import("baseline.zig");
const box = @import("box.zig");
const content_width = @import("content_width.zig");
const edges = @import("edges.zig");
const frames = @import("frames.zig");
const grid_placement = @import("grid_placement.zig");
const sizing = @import("sizing.zig");
const style = @import("style.zig");
const text_measure = @import("text_measure.zig");
const tree_mod = @import("tree.zig");
const writing_mode = @import("writing_mode.zig");

const Axis = writing_mode.Axis;
const Contribution = @import("grid_tracks.zig").Contribution;
const Heights = content_width.Heights;
const LayoutTree = tree_mod.LayoutTree;
const NodeId = box.NodeId;
pub const Placement = @import("alignment.zig").Placement;

const Line = struct {
    baseline: baseline.Baseline = .{ .ascent = 0 },
    /// The size of the border box along the axis.
    extent: f32 = 0,
};

pub const Item = struct {
    id: NodeId,
    cell: grid_placement.Cell,
    /// How the item lies in its area.
    justify: Placement,
    alignment: Placement,
    /// The item is as wide as its area even if a ratio and its height ask for something else.
    must_fill_width: bool,
    /// The height follows from the width only because nothing is said of the alignment.
    keeps_ratio: bool,
    safe_justify: bool,
    safe_align: bool,
    auto_margins: [4]bool,
    /// What it shares with the items beside it in its column and in its row.
    lines: std.EnumArray(Axis, Line) = .initFill(.{}),
    /// The width of the content box in its columns.
    width: f32 = 0,
    scroll_x: f32,
    scroll_y: f32,

    pub fn init(tree: *const LayoutTree, id: NodeId, cell: grid_placement.Cell, gs: *const style.LayoutStyle) Item {
        const n = &tree.nodes.items[id];
        const s = &n.style;
        const has_ratio = s.effectiveAspectRatio() != null;
        const justify = s.effectiveJustify(gs.justify_items, s.frame);
        const alignment = s.effectiveAlign(gs.align_items, s.frame, .y);
        // Images keep their size, and other boxes the ratio of their height, unless told otherwise.
        const keeps_width = n.kind == .image and justify == .normal;
        const keeps_height = (n.kind == .image or has_ratio) and alignment == .normal;
        const margins = edges.autoMargins(s);
        return .{
            .id = id,
            .cell = cell,
            .justify = placementOf(justify, keeps_width, margins[1] or margins[3]),
            .alignment = placementOf(alignment, keeps_height, margins[0] or margins[2]),
            .must_fill_width = justify == .stretch or !has_ratio and n.kind != .image,
            .keeps_ratio = n.kind != .image and keeps_height and s.height == .auto and !margins[0] and !margins[2],
            .safe_justify = s.hasSafeJustify(gs),
            .safe_align = s.hasSafeAlign(gs),
            .auto_margins = margins,
            .scroll_x = n.scroll_x,
            .scroll_y = n.scroll_y,
        };
    }

    /// A box with `auto` margins leaves its alignment to them.
    fn placementOf(mode: style.AlignItems, keeps_size: bool, gives_way: bool) Placement {
        const placement: Placement = .of(mode, false);
        return if (keeps_size and placement == .stretch or gives_way and placement.sharesBaseline()) .flex_start else placement;
    }

    pub fn placementOn(self: *const Item, axis: Axis) Placement {
        return if (axis == .x) self.justify else self.alignment;
    }

    /// Finds the baseline that the item shares, now that it has this size along the axis.
    pub fn noteLine(self: *Item, tree: *const LayoutTree, axis: Axis, extent: f32) void {
        const placement = self.placementOn(axis);
        if (!placement.sharesBaseline()) return;
        const parent = &tree.nodes.items[tree.nodes.items[self.id].parent].style;
        self.lines.set(axis, .{ .extent = extent, .baseline = baseline.ofItem(tree, self.id, parent, axis, placement == .last_baseline, extent) });
    }

    /// Which of the tracks that it covers it shares its baseline in.
    fn sharedTrack(self: *const Item, axis: Axis) usize {
        const start, const span = if (axis == .x) .{ self.cell.col, self.cell.col_span } else .{ self.cell.row, self.cell.row_span };
        return if (self.lines.get(axis).baseline.from_end) start + span - 1 else start;
    }

    fn marginsOn(self: *const Item, tree: *const LayoutTree, axis: Axis) [2]f32 {
        const margin = tree.nodes.items[self.id].style.margin;
        return if (axis == .x) .{ margin.left, margin.right } else .{ margin.top, margin.bottom };
    }

    /// How far the item is from the side of its area that its baseline is counted from.
    pub fn shift(self: *const Item, tree: *const LayoutTree, axis: Axis, shared: []const baseline.Room) f32 {
        return shared[self.sharedTrack(axis)].shift(self.lines.get(axis).baseline, self.marginsOn(tree, axis));
    }

    pub fn fillsHeight(self: *const Item, tree: *const LayoutTree) bool {
        const s = &tree.nodes.items[self.id].style;
        return self.alignment == .stretch and s.height == .auto and !self.auto_margins[0] and !self.auto_margins[2];
    }

    /// The height of the content box of an item that fills an area of this height.
    pub fn heightIn(self: *const Item, tree: *const LayoutTree, area_h: f32) f32 {
        const s = &tree.nodes.items[self.id].style;
        const extra = s.padding.vert() + s.border.vert();
        return sizing.clampAxis(area_h - s.margin.vert() - extra, s.min_height, s.max_height, area_h, s.box_sizing, extra);
    }

    /// What an area of this height, which may be indefinite, says of the height of the item.
    pub fn heightsIn(self: *const Item, tree: *const LayoutTree, area_h: f32) Heights {
        const fills = std.math.isFinite(area_h) and self.fillsHeight(tree);
        return .{ .basis = area_h, .given = if (fills) self.heightIn(tree, area_h) else null };
    }

    /// The same for the width that the item wants from its columns. There a box with a ratio counts as
    /// if it filled the height of its area, unless its alignment says otherwise.
    pub fn wantedHeightsIn(self: *const Item, tree: *const LayoutTree, area_h: f32) Heights {
        const heights = self.heightsIn(tree, area_h);
        if (heights.given != null or !self.keeps_ratio or !std.math.isFinite(area_h)) return heights;
        return .{ .basis = area_h, .given = self.heightIn(tree, area_h) };
    }

    /// Whether the item can be wider or narrower for being higher.
    pub fn widthNeedsHeight(self: *const Item, tree: *const LayoutTree) bool {
        const n = &tree.nodes.items[self.id];
        if (n.style.width.resolve(style.indefinite) != null) return false;
        if (frames.isTurned(n)) return true;
        const by_ratio = n.style.effectiveAspectRatio() != null or n.natural.ratioNow() != null;
        if (by_ratio and (self.keeps_ratio or self.fillsHeight(tree) or n.style.height.isRelative())) return true;
        return tree.hasRelativeHeights(self.id, 0);
    }

    /// The width of the content box in an area, if the item's own style does not say it.
    pub fn widthIn(self: *const Item, tree: *const LayoutTree, area_w: f32, area_h: f32, measurer: text_measure.TextMeasurer, depth: usize) box.LayoutError!?f32 {
        const n = &tree.nodes.items[self.id];
        const s = &n.style;
        if (s.width != .auto) return null;
        const extra = s.padding.horiz() + s.border.horiz();
        const heights = self.heightsIn(tree, area_h);
        const fills = self.justify == .stretch and !self.auto_margins[1] and !self.auto_margins[3];
        if (fills and self.must_fill_width) {
            return sizing.clampAxis(area_w - s.margin.horiz() - extra, s.min_width, s.max_width, area_w, s.box_sizing, extra);
        }
        if (n.kind == .image) {
            const h = heights.given orelse return null;
            return sizing.clampAxis(n.natural.widthAt(s, h), s.min_width, s.max_width, area_w, s.box_sizing, extra);
        }
        if (fills) return try content_width.resolveNodeContentWidth(tree, self.id, area_w, heights, measurer, depth);
        return try content_width.resolveShrinkToFitWidth(tree, self.id, area_w, self.wantedHeightsIn(tree, area_h), measurer, depth);
    }
};

/// The boxes in flow in a grid, in the order in which they find their places.
pub fn inOrder(a: std.mem.Allocator, tree: *const LayoutTree, id: NodeId) box.LayoutError![]const NodeId {
    var ids: std.ArrayList(NodeId) = .empty;
    var ordered = true;
    for (tree.nodes.items[id].children.items) |child| {
        const s = &tree.nodes.items[child].style;
        if (s.display == .none or s.position == .absolute or s.position == .fixed) continue;
        ordered = ordered and s.order == 0;
        try ids.append(a, child);
    }
    if (!ordered) std.mem.sort(NodeId, ids.items, tree, struct {
        fn before(t: *const LayoutTree, x: NodeId, y: NodeId) bool {
            return t.nodes.items[x].style.order < t.nodes.items[y].style.order;
        }
    }.before);
    return ids.items;
}

/// What the items of each of some tracks share.
pub fn sharedLines(a: std.mem.Allocator, tree: *const LayoutTree, items: []const Item, axis: Axis, count: usize) box.LayoutError![]const baseline.Room {
    const shared = try a.alloc(baseline.Room, count);
    @memset(shared, .{});
    for (items) |*it| {
        if (!it.placementOn(axis).sharesBaseline()) continue;
        const line = it.lines.get(axis);
        shared[it.sharedTrack(axis)].add(line.baseline, line.extent, it.marginsOn(tree, axis));
    }
    return shared;
}

/// Items that share a baseline want as much room as they need after it and the longest of them
/// before it. In the columns they are taken to be as wide as they want.
pub fn shareBaselines(a: std.mem.Allocator, tree: *const LayoutTree, items: []Item, axis: Axis, wants: []Contribution, count: usize) box.LayoutError!void {
    for (items, wants) |*it, *want| {
        const margins = it.marginsOn(tree, axis);
        it.noteLine(tree, axis, if (axis == .x) want.max - margins[0] - margins[1] else tree.nodes.items[it.id].geom.border.h);
    }
    const shared = try sharedLines(a, tree, items, axis, count);
    for (items, wants) |*it, *want| {
        if (!it.placementOn(axis).sharesBaseline()) continue;
        const shift = it.shift(tree, axis, shared);
        want.automatic += shift;
        want.least += shift;
        want.min += shift;
        want.max += shift;
    }
}
