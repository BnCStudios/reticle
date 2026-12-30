//! The main sizes of the items of a flex container (CSS Flexbox 9.2 and 9.7).

const std = @import("std");
const box = @import("box.zig");
const content_width = @import("content_width.zig");
const edges = @import("edges.zig");
const frames = @import("frames.zig");
const replaced_size = @import("replaced_size.zig");
const sizing = @import("sizing.zig");
const style_mod = @import("style.zig");
const text_measure = @import("text_measure.zig");
const tree_mod = @import("tree.zig");

const LayoutStyle = style_mod.LayoutStyle;
const LayoutTree = tree_mod.LayoutTree;
const Length = style_mod.Length;
const Baseline = @import("baseline.zig").Baseline;
const NodeId = box.NodeId;
const Placement = @import("alignment.zig").Placement;
const TextMeasurer = text_measure.TextMeasurer;

pub const Item = struct {
    id: NodeId,
    dom_index: usize,
    order: i32,
    grow: f32,
    shrink: f32,
    /// How the item lies across the line.
    alignment: Placement,
    safe: bool,
    /// Border and padding in the direction of the line, and across it.
    main_edges: f32,
    cross_edges: f32,
    /// Before and after the item in the direction in which the line goes on, then in the one in
    /// which lines follow each other.
    margins: [4]f32,
    auto_margins: [4]bool,

    /// Of the content box: the size to start from, its limits, and the size it gets.
    base: f32 = 0,
    min: f32 = 0,
    max: f32 = std.math.inf(f32),
    main: f32 = 0,
    /// The size of the border box across the line.
    cross: f32 = 0,
    baseline: Baseline = .{ .ascent = 0 },

    frozen: bool = false,
    violation: f32 = 0,
    scroll_x: f32,
    scroll_y: f32,

    pub fn init(tree: *const LayoutTree, id: NodeId, dom_index: usize, container: *const LayoutStyle) Item {
        const n = &tree.nodes.items[id];
        const s = &n.style;
        const all: [4]f32 = .{ s.margin.top, s.margin.right, s.margin.bottom, s.margin.left };
        const auto = edges.autoMargins(s);
        const horiz = s.padding.horiz() + s.border.horiz();
        const vert = s.padding.vert() + s.border.vert();
        const is_row = container.flex_direction.isRow();
        const from = sides(container);
        return .{
            .id = id,
            .dom_index = dom_index,
            .order = s.order,
            .grow = sizing.sanitizeNonNeg(s.flex_grow),
            .shrink = sizing.sanitizeNonNeg(s.flex_shrink),
            .alignment = .of(s.effectiveAlign(container.align_items, s.frame, if (is_row) .y else .x), container.flex_wrap == .wrap_reverse),
            .safe = s.hasSafeAlign(container),
            .main_edges = if (is_row) horiz else vert,
            .cross_edges = if (is_row) vert else horiz,
            .margins = .{ all[from[0]], all[from[1]], all[from[2]], all[from[3]] },
            .auto_margins = .{ auto[from[0]], auto[from[1]], auto[from[2]], auto[from[3]] },
            .scroll_x = n.scroll_x,
            .scroll_y = n.scroll_y,
        };
    }

    /// The margins with what the `auto` ones got.
    pub fn usedMargins(self: *const Item, container: *const LayoutStyle) box.Edges {
        var out: [4]f32 = undefined;
        for (sides(container), self.margins) |side, margin| out[side] = margin;
        return .{ .top = out[0], .right = out[1], .bottom = out[2], .left = out[3] };
    }

    /// The size before the free space of the line is handed out.
    pub fn hypothetical(self: *const Item) f32 {
        return self.clamp(self.base);
    }

    /// What the item takes from the line besides its content box.
    pub fn mainExtra(self: *const Item) f32 {
        return self.main_edges + self.margins[0] + self.margins[1];
    }

    pub fn crossMargins(self: *const Item) f32 {
        return self.margins[2] + self.margins[3];
    }

    /// Whether the item fills the line across, given that its size there is `auto`.
    pub fn stretches(self: *const Item, cross_size: Length) bool {
        return self.alignment == .stretch and cross_size == .auto and !self.auto_margins[2] and !self.auto_margins[3];
    }

    fn clamp(self: *const Item, size: f32) f32 {
        return @max(self.min, @min(self.max, size));
    }

    /// Sets the size to start from and its limits in a row. `heights` is what
    /// is known of its height already.
    pub fn sizeInRow(self: *Item, tree: *const LayoutTree, content_w: f32, heights: content_width.Heights, measurer: TextMeasurer, depth: usize) box.LayoutError!void {
        const s = &tree.nodes.items[self.id].style;
        const n = &tree.nodes.items[self.id];
        const available = @max(0, content_w - self.mainExtra());
        const widths: content_width.Widths = if (n.kind == .image) blk: {
            const w = replaced_size.automaticWidth(s, n.natural, heights.own(s), available, heights.basis);
            break :blk .{ .min_w = w, .max_w = w };
        } else if (frames.isTurned(n) and s.width != .auto)
            // What it was laid out with follows from its own width.
            .{ .min_w = tree.turnedOf(self.id).least, .max_w = tree.turnedOf(self.id).least }
        else
            try content_width.contentWidths(tree, self.id, heights, measurer, depth);
        const specified = inner(s, s.width, content_w, available, widths, self.main_edges);
        const content = @max(widths.min_w, widths.max_w);
        self.base = if (s.flex_basis == .auto)
            specified orelse content
        else
            inner(s, s.flex_basis, content_w, available, widths, self.main_edges) orelse content;
        self.max = inner(s, s.max_width, content_w, available, widths, self.main_edges) orelse std.math.inf(f32);
        self.min = inner(s, s.min_width, content_w, available, widths, self.main_edges) orelse
            if (s.min_width == .auto and !s.overflow_x.isScrollContainer()) @min(@min(specified orelse widths.min_w, widths.min_w), self.max) else 0;
        // No table is narrower than its columns.
        if (s.display == .table) self.min = @max(self.min, widths.min_w);
    }

    /// The same in a column, once the item was laid out with its width.
    pub fn sizeInColumn(self: *Item, tree: *LayoutTree, content_w: f32, content_h: f32, measurer: TextMeasurer, depth: usize) box.LayoutError!void {
        const n = &tree.nodes.items[self.id];
        const s = &n.style;
        const lengths: ?content_width.Widths = if (frames.isTurned(n)) try frames.lineLengths(tree, self.id, measurer, depth) else null;
        const content = if (lengths) |known|
            known.max_w
        else if (n.kind != .image)
            (if (s.effectiveAspectRatio() != null) n.geom.content.h else n.content_height)
        else if (self.stretches(s.width))
            n.natural.heightAt(s, n.geom.content.w)
        else
            replaced_size.automaticHeight(s, n.natural, content_w);
        const widths: content_width.Widths = lengths orelse .{ .min_w = content, .max_w = content };
        const specified = inner(s, s.height, content_h, content, widths, self.main_edges);
        self.base = (if (s.flex_basis == .auto) specified else inner(s, s.flex_basis, content_h, content, widths, self.main_edges)) orelse content;
        self.max = inner(s, s.max_height, content_h, content, widths, self.main_edges) orelse std.math.inf(f32);
        // A height that a ratio gives to a box is one of its content only if nothing else sets it.
        const least = if (lengths) |known| known.min_w else if (n.kind == .image) content else if (specified != null) n.content_height else @max(content, n.content_height);
        self.min = inner(s, s.min_height, content_h, content, widths, self.main_edges) orelse
            if (s.min_height == .auto and !s.overflow_y.isScrollContainer()) @min(@min(specified orelse least, least), self.max) else 0;
    }
};

/// The height of the content box of an item that fills the only line of a row, which is as high as
/// the container.
pub fn filledHeight(tree: *const LayoutTree, id: NodeId, container: *const LayoutStyle, container_h: ?f32) ?f32 {
    const h = container_h orelse return null;
    const s = &tree.nodes.items[id].style;
    const auto = edges.autoMargins(s);
    if (!container.flex_direction.isRow() or container.flex_wrap != .nowrap) return null;
    const placement: Placement = .of(s.effectiveAlign(container.align_items, s.frame, .y), false);
    if (placement != .stretch or s.height != .auto or auto[0] or auto[2]) return null;
    const extra = s.padding.vert() + s.border.vert();
    return sizing.clampAxis(h - s.margin.vert() - extra, s.min_height, s.max_height, h, s.box_sizing, extra);
}

/// Which side each entry of `Item.margins` is on: top, right, bottom or left, counted from 0.
fn sides(container: *const LayoutStyle) [4]u2 {
    var main: [2]u2 = if (container.flex_direction.isRow()) .{ 3, 1 } else .{ 0, 2 };
    var cross: [2]u2 = if (container.flex_direction.isRow()) .{ 0, 2 } else .{ 3, 1 };
    if (container.flex_direction.isReverse()) std.mem.swap(u2, &main[0], &main[1]);
    if (container.flex_wrap == .wrap_reverse) std.mem.swap(u2, &cross[0], &cross[1]);
    return main ++ cross;
}

/// The size of the content box that a length stands for.
fn inner(s: *const LayoutStyle, length: Length, basis: f32, available: f32, content: content_width.Widths, own_edges: f32) ?f32 {
    const v = length.resolveIntrinsic(basis, available, content.min_w, content.max_w) orelse return null;
    return if (s.box_sizing == .border_box and !length.isIntrinsic()) @max(0, v - own_edges) else v;
}

/// Hands the free space of a line to its items, or takes what is missing from them. `available`
/// is the length of the line without gaps.
pub fn resolveLine(items: []Item, available: f32) void {
    var wanted: f32 = 0;
    for (items) |*it| wanted += it.hypothetical() + it.mainExtra();
    const growing = wanted < available;

    var initial_free = available;
    for (items) |*it| {
        it.main = it.hypothetical();
        const factor = if (growing) it.grow else it.shrink;
        it.frozen = factor == 0 or (if (growing) it.base > it.main else it.base < it.main);
        initial_free -= it.mainExtra() + if (it.frozen) it.main else it.base;
    }

    // Each round settles at least one item.
    for (0..items.len) |_| {
        var free = available;
        var factors: f32 = 0;
        var weights: f32 = 0;
        for (items) |*it| {
            free -= it.mainExtra() + if (it.frozen) it.main else it.base;
            if (it.frozen) continue;
            factors += if (growing) it.grow else it.shrink;
            weights += if (growing) it.grow else it.shrink * it.base;
        }
        if (factors == 0) return;
        if (factors < 1) {
            const part = initial_free * factors;
            if (@abs(part) < @abs(free)) free = part;
        }
        free = if (growing) @max(0, free) else @min(0, free);

        var total: f32 = 0;
        // From the last item to the first, each takes its part of what is left in whole units.
        var i = items.len;
        while (i > 0) {
            i -= 1;
            const it = &items[i];
            if (it.frozen) continue;
            const weight = if (growing) it.grow else it.shrink * it.base;
            const share = if (weights > 0) style_mod.roundUnit(free * weight / weights) else 0;
            free -= share;
            weights -= weight;
            const target = it.base + share;
            it.main = it.clamp(target);
            it.violation = it.main - target;
            total += it.violation;
        }
        for (items) |*it| {
            if (it.frozen) continue;
            it.frozen = total == 0 or (total > 0) == (it.violation > 0) and it.violation != 0;
        }
    }
}
