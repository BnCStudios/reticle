//! Flexible boxes: `display: flex` in both directions.

const std = @import("std");
const baseline = @import("baseline.zig");
const box = @import("box.zig");
const content_width = @import("content_width.zig");
const edges = @import("edges.zig");
const flex_sizes = @import("flex_sizes.zig");
const flow = @import("flow.zig");
const scroll_extents = @import("scroll_extents.zig");
const sizing = @import("sizing.zig");
const style = @import("style.zig");
const text_measure = @import("text_measure.zig");
const tree_mod = @import("tree.zig");

const Item = flex_sizes.Item;
const LayoutError = box.LayoutError;
const LayoutTree = tree_mod.LayoutTree;
const NodeId = box.NodeId;
const alignment = @import("alignment.zig");
const Spread = alignment.Spread;
const TextMeasurer = text_measure.TextMeasurer;
const snap = style.snap;

const Line = struct {
    items: []Item,
    cross: f32 = 0,
    /// What the baselines need that items share.
    shared: baseline.Room = .{},
};

/// Lays out the items and returns the height of the content. `definite_h` is the height of the
/// content box if it does not depend on the items.
pub fn layoutFlex(
    tree: *LayoutTree,
    container_id: NodeId,
    content_x: f32,
    content_y: f32,
    content_w: f32,
    definite_h: ?f32,
    containing_h: f32,
    measurer: TextMeasurer,
    depth: usize,
) LayoutError!f32 {
    const cs = &tree.nodes.items[container_id].style;
    const is_row = cs.flex_direction.isRow();
    const wraps = cs.flex_wrap != .nowrap;
    var self: Flex = .{
        .tree = tree,
        .cs = cs,
        .is_row = is_row,
        .x = content_x,
        .y = content_y,
        .w = content_w,
        .h = definite_h,
        .measurer = measurer,
        .depth = depth,
    };

    var items: std.ArrayList(Item) = .empty;
    defer items.deinit(tree.allocator);
    for (tree.nodes.items[container_id].children.items, 0..) |cid, i| {
        edges.resolveEdges(tree, cid, content_w);
        const s = &tree.nodes.items[cid].style;
        if (s.position == .absolute or s.position == .fixed or s.display == .none) continue;
        s.flow_root = true;
        var item: Item = .init(tree, cid, i, cs);
        try self.measure(&item);
        try items.append(tree.allocator, item);
    }
    if (items.items.len == 0) return 0;
    std.mem.sort(Item, items.items, {}, struct {
        fn before(_: void, a: Item, b: Item) bool {
            return if (a.order != b.order) a.order < b.order else a.dom_index < b.dom_index;
        }
    }.before);

    const main_gap = if (is_row) cs.usedColumnGap(content_w) else cs.usedRowGap(definite_h orelse style.indefinite);
    const cross_gap = if (is_row) cs.usedRowGap(definite_h orelse style.indefinite) else cs.usedColumnGap(content_w);
    const own_v = cs.padding.vert() + cs.border.vert();

    // Where a line has to end.
    const limit = if (!wraps)
        style.indefinite
    else if (is_row)
        content_w
    else
        definite_h orelse sizing.clampAxis(std.math.floatMax(f32), .auto, cs.max_height, containing_h, cs.box_sizing, own_v);

    var lines: std.ArrayList(Line) = .empty;
    defer lines.deinit(tree.allocator);
    var longest: f32 = 0;
    var rest = items.items;
    while (rest.len > 0) {
        var length: f32 = 0;
        const count = for (rest, 0..) |*it, i| {
            const with = length + (if (i > 0) main_gap else 0) + it.hypothetical() + it.mainExtra();
            // Rounding errors of the sum must not end the line.
            if (i > 0 and with > limit + 1.0 / 128.0) break i;
            length = with;
        } else rest.len;
        try lines.append(tree.allocator, .{ .items = rest[0..count] });
        longest = @max(longest, length);
        rest = rest[count..];
    }

    const main_size = if (is_row)
        content_w
    else
        definite_h orelse sizing.clampAxis(longest, cs.min_height, cs.max_height, containing_h, cs.box_sizing, own_v);

    var lines_cross: f32 = gaps(cross_gap, lines.items.len);
    for (lines.items) |*line| {
        flex_sizes.resolveLine(line.items, main_size - gaps(main_gap, line.items.len));
        for (line.items) |*it| {
            try self.layoutAtMainSize(it);
            line.cross = @max(line.cross, it.cross + it.crossMargins());
            if (!sharesBaseline(it)) continue;
            line.shared.add(it.baseline, it.cross, it.margins[2..4].*);
        }
        line.cross = @max(line.cross, line.shared.total());
        lines_cross += line.cross;
    }

    const cross_size = if (!is_row)
        content_w
    else
        definite_h orelse sizing.clampAxis(lines_cross, cs.min_height, cs.max_height, containing_h, cs.box_sizing, own_v);
    const line_free = cross_size - lines_cross;
    const stretch_lines = !wraps or cs.align_content == .stretch and line_free > 0;
    if (stretch_lines) {
        const share: Spread = .{ .gap = line_free / @as(f32, @floatFromInt(lines.items.len)) };
        for (lines.items, 0..) |*line, i| line.cross = if (wraps) line.cross + share.at(i + 1) - share.at(i) else cross_size;
    }
    const between_lines: Spread = if (stretch_lines) .{} else .of(linesMode(cs, line_free), line_free, lines.items.len);

    var cross_at: f32 = 0;
    for (lines.items, 0..) |*line, i| {
        for (line.items) |*it| try self.stretch(it, line.cross);
        self.place(line, cross_at + between_lines.at(i), main_size, cross_size, main_gap);
        cross_at += line.cross + cross_gap;
        // The line that is seen first.
        const top = if (cs.flex_wrap == .wrap_reverse) lines.items.len - 1 else 0;
        const g = &tree.nodes.items[container_id].geom;
        if (i == top) g.baseline = self.baselineOf(line, false);
        if (i == lines.items.len - 1 - top) g.last_baseline = self.baselineOf(line, true);
    }
    return if (is_row) lines_cross else main_size;
}

/// How the lines are spread, counted from the side where the first one is.
fn linesMode(cs: *const style.LayoutStyle, free: f32) style.JustifyContent {
    const is_reversed = cs.flex_wrap == .wrap_reverse;
    const mode = if (cs.safe.align_content and free < 0) .start else cs.align_content.spread();
    return switch (mode) {
        .start => if (is_reversed) .end else .start,
        .end => if (is_reversed) .start else .end,
        else => mode,
    };
}

fn sharesBaseline(it: *const Item) bool {
    return it.alignment.sharesBaseline() and !it.auto_margins[2] and !it.auto_margins[3];
}

fn gaps(gap: f32, count: usize) f32 {
    return gap * @as(f32, @floatFromInt(count -| 1));
}

const Flex = struct {
    tree: *LayoutTree,
    cs: *const style.LayoutStyle,
    is_row: bool,
    /// The content box of the container.
    x: f32,
    y: f32,
    w: f32,
    h: ?f32,
    measurer: TextMeasurer,
    depth: usize,

    fn styleOf(self: *const Flex, it: *const Item) *style.LayoutStyle {
        return &self.tree.nodes.items[it.id].style;
    }

    /// The height of the content box of an item that fills a line of this height.
    fn stretchedHeight(self: *const Flex, it: *const Item, line_h: f32) f32 {
        const s = self.styleOf(it);
        const extra = s.padding.vert() + s.border.vert();
        return sizing.clampAxis(line_h - s.margin.vert() - extra, s.min_height, s.max_height, self.h orelse style.indefinite, s.box_sizing, extra);
    }

    fn stretchedWidth(self: *const Flex, it: *const Item, line_w: f32) f32 {
        const s = self.styleOf(it);
        const extra = s.padding.horiz() + s.border.horiz();
        return sizing.clampAxis(line_w - s.margin.horiz() - extra, s.min_width, s.max_width, self.w, s.box_sizing, extra);
    }

    /// Finds the size of an item before the free space is known.
    fn measure(self: *const Flex, it: *Item) LayoutError!void {
        if (self.is_row) return it.sizeInRow(self.tree, self.w, .{ .basis = self.h orelse style.indefinite, .given = flex_sizes.filledHeight(self.tree, it.id, self.cs, self.h) }, self.measurer, self.depth);
        const s = self.styleOf(it);
        const n = &self.tree.nodes.items[it.id];
        if (s.width == .auto) {
            if (self.cs.flex_wrap == .nowrap and it.stretches(s.width)) {
                n.definite_width = self.stretchedWidth(it, self.w);
            } else if (n.kind != .image) {
                n.definite_width = try content_width.resolveShrinkToFitWidth(self.tree, it.id, self.w, .{ .basis = self.h orelse style.indefinite }, self.measurer, self.depth);
            }
        }
        try self.layout(it);
        try it.sizeInColumn(self.tree, self.w, self.h orelse style.indefinite, self.measurer, self.depth);
    }

    fn layout(self: *const Flex, it: *const Item) LayoutError!void {
        try flow.layoutNode(self.tree, it.id, self.x, self.y, self.w, self.h orelse style.indefinite, self.measurer, self.depth);
    }

    /// Lays out the item again with sizes of its content box, unless too much was repeated already.
    fn layoutAgain(self: *const Flex, it: *const Item, width: f32, height: ?f32) LayoutError!void {
        if (self.tree.relayouts_left == 0) return;
        self.tree.relayouts_left -= 1;
        const n = &self.tree.nodes.items[it.id];
        n.definite_width = width;
        n.definite_height = height;
        try self.layout(it);
    }

    /// The width that an item of a column takes from its height by its ratio.
    fn widthFromHeight(self: *const Flex, it: *const Item) LayoutError!?f32 {
        const n = &self.tree.nodes.items[it.id];
        const s = &n.style;
        if (s.width != .auto or it.stretches(s.width) or n.kind != .image and s.effectiveAspectRatio() == null) return null;
        const width = (try content_width.contentWidths(self.tree, it.id, .{ .basis = self.h orelse style.indefinite, .given = it.main }, self.measurer, self.depth)).max_w;
        return sizing.clampAxis(width, s.min_width, s.max_width, self.w, s.box_sizing, s.padding.horiz() + s.border.horiz());
    }

    fn layoutAtMainSize(self: *const Flex, it: *Item) LayoutError!void {
        const n = &self.tree.nodes.items[it.id];
        if (self.is_row) {
            n.definite_width = it.main;
            n.definite_height = flex_sizes.filledHeight(self.tree, it.id, self.cs, self.h);
            try self.layout(it);
        } else {
            const width = try self.widthFromHeight(it) orelse n.geom.content.w;
            // The height is definite if that of the container is, and in Chrome also if the item starts from one.
            const start = if (n.style.flex_basis == .auto) n.style.height else n.style.flex_basis;
            const is_definite = self.h != null or start.resolve(style.indefinite) != null;
            if (@abs(width - n.geom.content.w) > 1.0 / 128.0 or self.tree.dependsOnHeight(it.id, it.main, is_definite)) try self.layoutAgain(it, width, it.main);
            n.has_given_height = is_definite;
        }
        const g = &n.geom;
        it.cross = if (self.is_row) g.border.h else g.border.w;
        it.baseline = baseline.ofItem(self.tree, it.id, self.cs, if (self.is_row) .y else .x, it.alignment == .last_baseline);
        if (self.cs.flex_wrap == .wrap_reverse) it.baseline.ascent = it.cross - it.baseline.ascent;
    }

    /// Makes an item that fills its line as large across as the line.
    fn stretch(self: *const Flex, it: *Item, line_cross: f32) LayoutError!void {
        const n = &self.tree.nodes.items[it.id];
        if (self.is_row) {
            if (!it.stretches(n.style.height)) return;
            const height = self.stretchedHeight(it, line_cross);
            it.cross = height + it.cross_edges;
            const known = self.cs.flex_wrap == .nowrap and self.h != null;
            n.has_given_height = true;
            if (!known and self.tree.dependsOnHeight(it.id, height, true)) try self.layoutAgain(it, it.main, height);
        } else {
            if (!it.stretches(n.style.width)) return;
            const width = self.stretchedWidth(it, line_cross);
            it.cross = width + it.cross_edges;
            if (@abs(width - n.geom.content.w) > 1.0 / 128.0) try self.layoutAgain(it, width, it.main);
        }
    }

    fn place(self: *const Flex, line: *Line, line_at: f32, main_size: f32, cross_size: f32, main_gap: f32) void {
        const tree = self.tree;
        var free = main_size - gaps(main_gap, line.items.len);
        var autos: f32 = 0;
        for (line.items) |*it| {
            free -= it.main + it.mainExtra();
            for (it.auto_margins[0..2]) |auto| autos += @floatFromInt(@intFromBool(auto));
        }
        // `auto` margins take the free space before `justify-content` does.
        const share: Spread = .{ .gap = if (autos > 0 and free > 0) free / autos else 0 };
        const spread: Spread = if (share.gap > 0) .{} else .of(self.justification(free), free, line.items.len);

        var main_at: f32 = 0;
        var passed: usize = 0;
        for (line.items, 0..) |*it, i| {
            for (it.auto_margins[0..2], it.margins[0..2]) |auto, *margin| {
                if (!auto) continue;
                margin.* = share.at(passed + 1) - share.at(passed);
                passed += 1;
            }
            const cross_at = line_at + self.crossPosition(it, line);
            const main_border = it.main + it.main_edges;
            const start = main_at + spread.at(i) + it.margins[0];
            const main_pos = if (self.cs.flex_direction.isReverse()) main_size - start - main_border else start;
            const cross_pos = if (self.cs.flex_wrap == .wrap_reverse) cross_size - cross_at - it.cross else cross_at;
            main_at += it.margins[0] + main_border + it.margins[1] + main_gap;

            const n = &tree.nodes.items[it.id];
            const s = &n.style;
            if (std.mem.findScalar(bool, &it.auto_margins, true) != null) s.margin = it.usedMargins(self.cs);

            const x = self.x + snap(if (self.is_row) main_pos else cross_pos);
            const y = self.y + snap(if (self.is_row) cross_pos else main_pos);
            tree.shiftSubtree(it.id, x - n.geom.border.x, y - n.geom.border.y, self.depth);
            const cross_inner = @max(0, it.cross - it.cross_edges);
            tree.syncBoxes(it.id, .{
                .x = n.geom.content.x,
                .y = n.geom.content.y,
                .w = if (self.is_row) it.main else cross_inner,
                .h = if (self.is_row) cross_inner else it.main,
            });
            if (s.overflow_x.clips() or s.overflow_y.clips()) {
                n.scroll_x = it.scroll_x;
                n.scroll_y = it.scroll_y;
                scroll_extents.finalizeScrollBounds(tree, it.id, self.depth);
            }
        }
    }

    /// `start` and `end` do not turn around with the line.
    fn justification(self: *const Flex, free: f32) style.JustifyContent {
        const wanted = if (self.cs.safe.justify_content and free < 0) .start else self.cs.justify_content;
        if (!self.cs.flex_direction.isReverse()) return wanted;
        return switch (wanted) {
            .start => .flex_end,
            .end => .flex_start,
            else => |mode| mode,
        };
    }

    /// From the start of the line to the border box of the item.
    fn crossPosition(self: *const Flex, it: *Item, line: *const Line) f32 {
        const free = line.cross - it.cross - it.crossMargins();
        if (it.auto_margins[2] or it.auto_margins[3]) {
            const room = @max(0, free);
            const before = if (!it.auto_margins[2]) 0 else if (it.auto_margins[3]) snap(room / 2) else room;
            if (it.auto_margins[2]) it.margins[2] = before;
            if (it.auto_margins[3]) it.margins[3] = room - before;
            return it.margins[2];
        }
        // Where items that do not fit start if they are `safe`.
        const start: alignment.Placement = if (self.cs.flex_wrap == .wrap_reverse) .flex_end else .flex_start;
        return it.margins[2] + switch (if (it.safe and free < 0) start else it.alignment) {
            .stretch, .flex_start => 0,
            .center => snap(free / 2),
            .flex_end => free,
            .baseline, .last_baseline => blk: {
                const shift = line.shared.shift(it.baseline, it.margins[2..4].*);
                break :blk if (it.baseline.from_end) free - shift else shift;
            },
        };
    }

    /// The first or the last baseline of the container, from the top of its content box.
    fn baselineOf(self: *const Flex, line: *const Line, last: bool) f32 {
        var it: ?*const Item = null;
        for (0..line.items.len) |i| {
            const seen = &line.items[if (self.cs.flex_direction.isReverse() != last) line.items.len - 1 - i else i];
            if (it == null) it = seen;
            if (!self.is_row or !sharesBaseline(seen)) continue;
            it = seen;
            break;
        }
        const g = &self.tree.nodes.items[it.?.id].geom;
        return (if (last) baseline.lastOf(g) else g.content.y + g.baseline) - self.y;
    }
};
