//! Puts floats beside the lines of a block, or between its other children (CSS 2.2, 9.5.1).

const std = @import("std");
const box = @import("box.zig");
const content_width = @import("content_width.zig");
const float_context = @import("float_context.zig");
const flow = @import("flow.zig");
const text_measure = @import("text_measure.zig");
const tree_mod = @import("tree.zig");

const FloatContext = float_context.FloatContext;
const LayoutError = box.LayoutError;
const LayoutTree = tree_mod.LayoutTree;
const NodeId = box.NodeId;

/// The floats of one block that stand among its lines. Each of them is laid out once and placed in
/// the order of the document.
pub const FloatRun = struct {
    tree: *LayoutTree,
    ctx: *FloatContext,
    ids: std.ArrayList(NodeId) = .empty,
    done: usize = 0,
    /// Whether the next float has its size already.
    is_sized: bool = false,
    /// The content box of the block.
    x: f32,
    w: f32,
    h: f32,
    measurer: text_measure.TextMeasurer,
    depth: usize,

    pub fn deinit(self: *FloatRun) void {
        self.ids.deinit(self.tree.allocator);
    }

    pub fn append(self: *FloatRun, id: NodeId) LayoutError!void {
        try self.ids.append(self.tree.allocator, id);
    }

    /// Forgets floats that all have their place.
    pub fn clear(self: *FloatRun) void {
        std.debug.assert(self.done == self.ids.items.len);
        self.ids.clearRetainingCapacity();
        self.done = 0;
    }

    /// Places those before number `end` at `y` or as little below it as they can be.
    pub fn placeUntil(self: *FloatRun, end: usize, y: f32) LayoutError!void {
        while (self.done < end) {
            try self.size();
            try self.put(self.slotFrom(y));
        }
    }

    /// Places those before number `end` beside a line at `y` that has text already, as long as they
    /// have room. The first without room and all after it go below the line. Says whether any was placed.
    pub fn placeBeside(self: *FloatRun, end: usize, y: f32, line_h: f32, taken: f32) LayoutError!bool {
        const before = self.done;
        while (self.done < end) {
            try self.size();
            const slot = self.slotFrom(y);
            if (slot.y > y) break;
            const span = self.ctx.availableSpan(y, line_h, self.x, self.w);
            if (taken + self.marginBox().w > span.right_x - span.left_x + 0.001) break;
            try self.put(slot);
        }
        return self.done > before;
    }

    fn next(self: *const FloatRun) NodeId {
        return self.ids.items[self.done];
    }

    fn marginBox(self: *const FloatRun) box.Rect {
        return self.tree.nodes.items[self.next()].geom.margin;
    }

    /// A float is a formatting context of its own, so its size does not depend on its place.
    fn size(self: *FloatRun) LayoutError!void {
        if (self.is_sized) return;
        const id = self.next();
        const n = &self.tree.nodes.items[id];
        const s = &n.style;
        const available: f32 = if (n.kind == .image or s.width != .auto)
            self.w
        else
            try content_width.resolveShrinkToFitWidth(self.tree, id, self.w, .{ .basis = self.h }, self.measurer, self.depth) +
                s.margin.horiz() + s.border.horiz() + s.padding.horiz();
        try flow.layoutNodeWithFloats(self.tree, id, self.x, 0, available, self.h, self.measurer, self.depth, null);
        self.is_sized = true;
    }

    fn slotFrom(self: *const FloatRun, y: f32) float_context.FloatSlot {
        const margin_box = self.marginBox();
        // Not above an earlier float (rule 5).
        const top = self.ctx.clearY(self.tree.nodes.items[self.next()].style.clear, @max(y, self.ctx.last_float_y));
        return self.ctx.findSlot(top, margin_box.w, @max(margin_box.h, 1.0), self.x, self.w);
    }

    fn put(self: *FloatRun, slot: float_context.FloatSlot) LayoutError!void {
        const id = self.next();
        const margin_box = self.marginBox();
        const is_left = self.tree.nodes.items[id].style.float == .left;
        const x = if (is_left) slot.left_x else @max(slot.left_x, slot.right_x - margin_box.w);
        self.tree.shiftSubtree(id, x - margin_box.x, slot.y - margin_box.y, self.depth);
        try self.ctx.add(self.tree.allocator, if (is_left) .left else .right, self.marginBox());
        self.done += 1;
        self.is_sized = false;
    }
};
