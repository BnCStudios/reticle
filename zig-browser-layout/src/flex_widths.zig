//! How wide a flex container is if its items decide (CSS Flexbox 9.9).

const std = @import("std");
const box = @import("box.zig");
const content_width = @import("content_width.zig");
const sizing = @import("sizing.zig");
const style_mod = @import("style.zig");
const text_measure = @import("text_measure.zig");
const tree_mod = @import("tree.zig");

const Heights = content_width.Heights;
const LayoutStyle = style_mod.LayoutStyle;
const LayoutTree = tree_mod.LayoutTree;
const NodeId = box.NodeId;
const TextMeasurer = text_measure.TextMeasurer;
const Widths = content_width.Widths;

const none = style_mod.indefinite;

/// What an item adds to the length of a row, margins included. Where it can not grow or shrink, a
/// definite size that it starts from is a limit. That does not count for the narrowest row that
/// wraps, whose items can have a line each.
pub fn ofItem(tree: *const LayoutTree, id: NodeId, wraps: bool, heights: Heights, measurer: TextMeasurer, depth: usize) box.LayoutError!Widths {
    const n = &tree.nodes.items[id];
    const s = &n.style;
    // An image with such a width is no obstacle to a narrow row, unless it keeps the size that it starts from.
    const gives_way = n.kind == .image and (s.width.isRelative() or s.max_width.isRelative());
    const specified = sizing.contentSizeFromSpecified(s.*, s.width.resolve(none), null).w;
    const base = sizing.contentSizeFromSpecified(s.*, s.flex_basis.resolve(none), null).w orelse {
        var out = try usual(tree, id, heights, measurer, depth);
        if (gives_way and !wraps and s.flex_shrink <= 0 and s.flex_basis == .auto and specified != null) out.min_w = out.max_w;
        return out;
    };

    const own = s.padding.horiz() + s.border.horiz();
    const content = try content_width.contentWidths(tree, id, heights, measurer, depth);
    const widest = sizing.clampAxisWithIntrinsic(std.math.floatMax(f32), .auto, s.max_width, none, content.max_w, content.min_w, content.max_w, s.box_sizing, own);
    // What the content needs is a minimum unless the style says one.
    const least = if (s.min_width == .auto and !s.overflow_x.isScrollContainer()) @min(specified orelse content.min_w, content.min_w, widest) else 0;
    var sizes = [2]f32{ if (gives_way) 0 else specified orelse content.min_w, specified orelse content.max_w };
    for (&sizes, 0..) |*size, i| {
        const is_plain = i == 0 and (wraps or gives_way and s.flex_shrink > 0);
        if (!is_plain) {
            if (s.flex_grow <= 0) size.* = @min(size.*, base);
            if (s.flex_shrink <= 0) size.* = @max(size.*, base);
            size.* = @max(size.*, least);
        }
        size.* = own + s.margin.horiz() + sizing.clampAxisWithIntrinsic(size.*, s.min_width, s.max_width, none, content.max_w, content.min_w, content.max_w, s.box_sizing, own);
    }
    return .{ .min_w = sizes[0], .max_w = sizes[1] };
}

fn usual(tree: *const LayoutTree, id: NodeId, heights: Heights, measurer: TextMeasurer, depth: usize) box.LayoutError!Widths {
    const outer = try content_width.outerWidths(tree, id, heights, measurer, depth);
    return .{ .min_w = outer.min_w, .max_w = outer.max_w };
}

const ColumnItem = struct { id: NodeId, order: i32, height: f32 };

/// The width of a column that wraps at `limit`: that of its lines side by side, or at least that of
/// its widest item. Null if the height of some item is not known before it is laid out.
pub fn ofWrappedColumn(tree: *const LayoutTree, id: NodeId, height: ?f32, limit: f32, measurer: TextMeasurer, depth: usize) box.LayoutError!?Widths {
    const container = &tree.nodes.items[id].style;
    var arena_state: std.heap.ArenaAllocator = .init(tree.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    const basis = height orelse none;
    var items: std.ArrayList(ColumnItem) = .empty;
    for (tree.nodes.items[id].children.items) |cid| {
        const s = &tree.nodes.items[cid].style;
        if (s.display == .none or s.position == .absolute or s.position == .fixed) continue;
        // Nothing is measured before all heights are known: boxes in each other would be measured twice each.
        try items.append(a, .{ .id = cid, .order = s.order, .height = outerHeight(s, basis) orelse return null });
    }
    std.mem.sort(ColumnItem, items.items, {}, struct {
        fn less(_: void, x: ColumnItem, y: ColumnItem) bool {
            return x.order < y.order;
        }
    }.less);

    const row_gap = container.usedRowGap(basis);
    var out: Widths = .{};
    var line_width: f32 = 0;
    var line_height: f32 = 0;
    for (items.items, 0..) |it, i| {
        const with = line_height + row_gap + it.height;
        if (i > 0 and with > limit + 1.0 / 128.0) {
            out.max_w += line_width + container.usedColumnGap(none);
            line_width = 0;
            line_height = it.height;
        } else line_height = if (i == 0) it.height else with;
        const widths = try usual(tree, it.id, .{ .basis = basis }, measurer, depth);
        out.min_w = @max(out.min_w, widths.min_w);
        line_width = @max(line_width, widths.max_w);
    }
    out.max_w = @max(out.min_w, out.max_w + line_width);
    return out;
}

/// The height with which an item of a column takes its place in a line, margins included.
fn outerHeight(s: *const LayoutStyle, basis: f32) ?f32 {
    const own = s.padding.vert() + s.border.vert();
    const specified = sizing.contentSizeFromSpecified(s.*, null, s.height.resolve(basis)).h;
    // Its content is a minimum unless the style says one or a height of its own.
    if (s.min_height == .auto and specified == null and !s.overflow_y.isScrollContainer()) return null;
    const start = if (s.flex_basis == .auto) specified else sizing.contentSizeFromSpecified(s.*, null, s.flex_basis.resolve(basis)).h;
    return own + s.margin.vert() + sizing.clampAxis(start orelse return null, s.min_height, s.max_height, basis, s.box_sizing, own);
}
