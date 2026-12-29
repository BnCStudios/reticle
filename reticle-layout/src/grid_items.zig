//! The items of a grid: how each lies in its area, and the size that it has there (CSS Grid 6.2).

const std = @import("std");
const box = @import("box.zig");
const content_width = @import("content_width.zig");
const Baseline = @import("baseline.zig").Baseline;
const edges = @import("edges.zig");
const frames = @import("frames.zig");
const grid_placement = @import("grid_placement.zig");
const sizing = @import("sizing.zig");
const style = @import("style.zig");
const text_measure = @import("text_measure.zig");
const tree_mod = @import("tree.zig");

const Heights = content_width.Heights;
const LayoutTree = tree_mod.LayoutTree;
const NodeId = box.NodeId;
const Placement = @import("alignment.zig").Placement;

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
    baseline: Baseline = .{ .ascent = 0 },
    scroll_x: f32,
    scroll_y: f32,

    pub fn init(tree: *const LayoutTree, id: NodeId, cell: grid_placement.Cell, gs: *const style.LayoutStyle) Item {
        const n = &tree.nodes.items[id];
        const s = &n.style;
        const has_ratio = s.effectiveAspectRatio() != null;
        const justify = s.effectiveJustify(gs.justify_items, s.frame);
        const alignment = s.effectiveAlign(gs.align_items, s.frame, .y);
        // Images keep their size, and other boxes the ratio of their height, unless told otherwise.
        const keeps_width = n.kind == .image and s.justify_self != .stretch;
        const keeps_height = (n.kind == .image or has_ratio) and s.align_self != .stretch;
        const margins = edges.autoMargins(s);
        return .{
            .id = id,
            .cell = cell,
            .justify = if (keeps_width and justify == .stretch) .flex_start else .of(justify, false),
            .alignment = if (keeps_height and alignment == .stretch) .flex_start else .of(alignment, false),
            .must_fill_width = s.justify_self == .stretch or !has_ratio and n.kind != .image,
            .keeps_ratio = n.kind != .image and keeps_height and alignment == .stretch and s.height == .auto and !margins[0] and !margins[2],
            .safe_justify = s.hasSafeJustify(gs),
            .safe_align = s.hasSafeAlign(gs),
            .auto_margins = margins,
            .scroll_x = n.scroll_x,
            .scroll_y = n.scroll_y,
        };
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
