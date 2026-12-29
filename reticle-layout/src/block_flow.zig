//! Block formatting: the children of a block container from top to bottom, with floats, `clear`
//! and collapsing margins.

const std = @import("std");
const baseline = @import("baseline.zig");
const box = @import("box.zig");
const content_width = @import("content_width.zig");
const edges = @import("edges.zig");
const float_context = @import("float_context.zig");
const flow = @import("flow.zig");
const inline_flow = @import("inline_flow.zig");
const inline_items = @import("inline_items.zig");
const text_measure = @import("text_measure.zig");
const tree_mod = @import("tree.zig");
const MarginStrut = @import("margin_strut.zig").MarginStrut;

const FloatContext = float_context.FloatContext;
const FloatSide = float_context.FloatSide;
const InlineItem = inline_items.InlineItem;
const LayoutError = box.LayoutError;
const LayoutTree = tree_mod.LayoutTree;
const NodeId = box.NodeId;
const TextMeasurer = text_measure.TextMeasurer;

/// Lays out the children of `parent_id` and returns the height of its content. Leaves in the node
/// which margins adjoin its edges. `children_h` is the height that percentages of the children
/// refer to; `definite_h` tells whether the parent has a height of its own.
pub fn layoutBlockChildren(
    tree: *LayoutTree,
    parent_id: NodeId,
    content_x: f32,
    content_y: f32,
    content_w: f32,
    children_h: f32,
    definite_h: bool,
    measurer: TextMeasurer,
    depth: usize,
    float_ctx: *FloatContext,
) LayoutError!f32 {
    const parent = &tree.nodes.items[parent_id];
    if (parent.children.items.len == 0 and parent.kind == .text) {
        return inline_flow.layoutSingleTextBlock(tree, parent_id, content_x, content_y, content_w, measurer, float_ctx);
    }
    const s = &parent.style;
    const isolated = s.establishesBfc(tree.root == parent_id);
    var run: BlockRun = .{
        .tree = tree,
        .parent_id = parent_id,
        .x = content_x,
        .y = content_y,
        .w = content_w,
        .h = children_h,
        .measurer = measurer,
        .depth = depth,
        .floats = float_ctx,
        .top_adjoins = !isolated and s.padding.top == 0 and s.border.top == 0,
    };
    defer run.inline_items.deinit(tree.allocator);

    var i: usize = 0;
    while (i < tree.nodes.items[parent_id].children.items.len) : (i += 1) {
        try run.child(tree.nodes.items[parent_id].children.items[i]);
    }
    try run.flushInline();

    const own_top: MarginStrut = .of(s.margin.top);
    const own_bottom: MarginStrut = .of(s.margin.bottom);
    const bottom_adjoins = !isolated and s.padding.bottom == 0 and s.border.bottom == 0 and !definite_h;
    const n = &tree.nodes.items[parent_id];
    n.margin_top = own_top.join(run.parent_top);
    n.margin_bottom = own_bottom;
    if (run.at_top and run.top_adjoins) {
        n.margin_top = own_top.join(run.pending);
        n.collapses_through = bottom_adjoins;
        return 0;
    }
    if (bottom_adjoins) {
        n.margin_bottom = own_bottom.join(run.pending);
        return @max(0, run.cursor);
    }
    return @max(0, run.cursor + run.pending.sum());
}

const BlockRun = struct {
    tree: *LayoutTree,
    parent_id: NodeId,
    /// The content box of the parent.
    x: f32,
    y: f32,
    w: f32,
    h: f32,
    measurer: TextMeasurer,
    depth: usize,
    floats: *FloatContext,
    /// Whether the first margins adjoin the parent's top margin, which then moves the parent instead.
    top_adjoins: bool,
    /// Nothing but margins so far.
    at_top: bool = true,
    /// Margins of the children that adjoin the parent's top margin.
    parent_top: MarginStrut = .{},
    /// Bottom border edge of the last box, relative to `y`.
    cursor: f32 = 0,
    /// Margins below `cursor` that the next box collapses with.
    pending: MarginStrut = .{},
    /// Whether a line is the first of the parent, which starts after the indent.
    first_line: bool = true,
    inline_items: std.ArrayList(InlineItem) = .empty,

    /// Where a box goes whose top margins, joined with those pending, are `margins`.
    fn place(self: *const BlockRun, margins: MarginStrut) f32 {
        return if (self.at_top and self.top_adjoins) self.cursor else self.cursor + margins.sum();
    }

    /// Something other than a margin follows the margins in `margins`.
    fn endTop(self: *BlockRun, margins: MarginStrut) void {
        if (self.at_top and self.top_adjoins) self.parent_top = margins;
        self.at_top = false;
    }

    fn flushInline(self: *BlockRun) LayoutError!void {
        if (self.inline_items.items.len == 0) return;
        const top = self.place(self.pending);
        const parent_style = &self.tree.nodes.items[self.parent_id].style;
        const height = try inline_flow.flushInlineLine(
            self.tree,
            self.parent_id,
            parent_style,
            self.x,
            self.y + top,
            self.w,
            self.first_line,
            self.measurer,
            self.floats,
            &self.inline_items,
        );
        if (height <= 0) return;
        self.first_line = false;
        self.endTop(self.pending);
        self.pending = .{};
        self.cursor = top + height;
    }

    fn child(self: *BlockRun, id: NodeId) LayoutError!void {
        const tree = self.tree;
        const position = tree.nodes.items[id].style.position;
        if (tree.nodes.items[id].style.display == .none) {
            tree.syncBoxes(id, .{ .x = self.x, .y = self.y + self.cursor });
            return;
        }
        edges.resolveEdges(tree, id, self.w);
        if (position == .absolute or position == .fixed) {
            // Laid out in the positioning pass.
            tree.setStaticPosition(id, self.x, self.y + self.place(self.pending));
            return;
        }

        const s = &tree.nodes.items[id].style;
        if (s.float != .none) {
            try self.flushInline();
            return self.placeFloat(id);
        }
        const is_inline = tree.nodes.items[id].kind == .text or s.display == .inline_flow or s.isInlineAtomic();
        if (is_inline) {
            self.setStaticPositions(id, 0);
            return inline_flow.collectInlineItem(
                tree,
                id,
                self.w,
                self.h,
                self.measurer,
                self.depth,
                &self.inline_items,
            );
        }
        try self.flushInline();
        self.first_line = false;
        try self.placeBlock(id);
    }

    /// Positioned boxes inside inline content start at its first line.
    fn setStaticPositions(self: *BlockRun, id: NodeId, depth: usize) void {
        if (depth > box.max_depth or self.tree.nodes.items[id].style.display != .inline_flow) return;
        for (self.tree.nodes.items[id].children.items) |cid| {
            switch (self.tree.nodes.items[cid].style.position) {
                .absolute, .fixed => self.tree.setStaticPosition(cid, self.x, self.y + self.place(self.pending)),
                else => self.setStaticPositions(cid, depth + 1),
            }
        }
    }

    fn placeBlock(self: *BlockRun, id: NodeId) LayoutError!void {
        const tree = self.tree;
        const s = &tree.nodes.items[id].style;

        // Where the box goes when none of its descendants add to its top margin.
        var top = self.place(self.pending.join(.of(s.margin.top)));
        var moved_down = false;
        const clear_y = self.floats.clearY(s.clear, self.y + top) - self.y;
        if (clear_y > top) {
            top = clear_y;
            moved_down = true;
        }

        // A box with its own formatting context must not overlap floats.
        var x = self.x;
        var w = self.w;
        if (s.establishesBfc(false) and self.floats.floats.items.len > 0) {
            const probe_y = self.y + top;
            var slot_y = probe_y;
            if (s.width == .auto) {
                var span = self.floats.availableSpan(probe_y, 1.0, self.x, self.w);
                if (span.right_x - span.left_x <= 0) if (span.next_y) |next_y| {
                    span = self.floats.availableSpan(next_y, 1.0, self.x, self.w);
                    slot_y = next_y;
                };
                x = span.left_x;
                w = span.right_x - span.left_x;
            } else {
                const est_w = content_width.guessBlockWidth(s.*, self.w, self.h) +
                    s.margin.horiz() + s.border.horiz() + s.padding.horiz();
                const slot = self.floats.findSlot(probe_y, est_w, 1.0, self.x, self.w);
                slot_y = slot.y;
                x = slot.left_x;
            }
            if (slot_y > probe_y) {
                top = slot_y - self.y;
                moved_down = true;
            }
        }

        const first_float = self.floats.floats.items.len;
        try flow.layoutNodeWithFloats(tree, id, x, self.y + top - s.margin.top, w, self.h, self.measurer, self.depth, self.floats);

        const margin_top = tree.nodes.items[id].margin_top;
        const through = tree.nodes.items[id].collapses_through and !moved_down;
        const margins = self.pending.join(margin_top);
        if (!moved_down) top = self.place(margins);

        const dy = self.y + top - tree.nodes.items[id].geom.border.y;
        if (dy != 0) {
            tree.shiftSubtree(id, 0, dy, self.depth);
            // Floats of the box that belong to the same formatting context moved with it.
            for (self.floats.floats.items[first_float..]) |*f| f.rect.y += dy;
        }
        edges.applyAutoInlineMargins(tree, id, w, self.depth);
        const inner = &tree.nodes.items[id].geom;
        const outer = &tree.nodes.items[self.parent_id].geom;
        if (inner.has_baseline) {
            if (!outer.has_baseline) outer.baseline = inner.content.y + inner.baseline - self.y;
            outer.has_baseline = true;
            outer.last_baseline = baseline.lastOf(inner) - self.y;
        }

        if (through) {
            self.pending = self.pending.join(tree.nodes.items[id].margin_bottom);
            return;
        }
        self.endTop(margins);
        self.cursor = top + tree.nodes.items[id].geom.border.h;
        self.pending = tree.nodes.items[id].margin_bottom;
    }

    fn placeFloat(self: *BlockRun, id: NodeId) LayoutError!void {
        const tree = self.tree;
        const s = &tree.nodes.items[id].style;
        const start_y = self.y + self.place(self.pending);

        const available: f32 = if (tree.nodes.items[id].kind == .image or s.width != .auto)
            self.w
        else
            try content_width.resolveShrinkToFitWidth(tree, id, self.w, .{ .basis = self.h }, self.measurer, self.depth) +
                s.margin.horiz() + s.border.horiz() + s.padding.horiz();

        // A float is a formatting context of its own.
        try flow.layoutNodeWithFloats(tree, id, self.x, start_y, available, self.h, self.measurer, self.depth, null);
        const margin_box = tree.nodes.items[id].geom.margin;

        // Not above an earlier float (CSS 2.2, 9.5.1, rule 5).
        const y = self.floats.clearY(s.clear, @max(start_y, self.floats.last_float_y));
        const slot = self.floats.findSlot(y, margin_box.w, @max(margin_box.h, 1.0), self.x, self.w);
        const x = if (s.float == .left) slot.left_x else @max(slot.left_x, slot.right_x - margin_box.w);
        tree.shiftSubtree(id, x - margin_box.x, slot.y - margin_box.y, self.depth);

        const side: FloatSide = if (s.float == .left) .left else .right;
        try self.floats.add(tree.allocator, side, tree.nodes.items[id].geom.margin);
    }
};
