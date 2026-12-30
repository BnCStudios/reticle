const std = @import("std");
const replaced_size = @import("replaced_size.zig");
const content_width = @import("content_width.zig");
const grid_columns = @import("grid_columns.zig");
const tree_mod = @import("tree.zig");
const box = @import("box.zig");
const text_measure = @import("text_measure.zig");
const table_columns = @import("table_columns.zig");
const flex_sizes = @import("flex_sizes.zig");
const frames = @import("frames.zig");
const flex_widths = @import("flex_widths.zig");
const sizing = @import("sizing.zig");
const style_mod = @import("style.zig");

const LayoutTree = tree_mod.LayoutTree;
const NodeId = box.NodeId;
const TextMeasurer = text_measure.TextMeasurer;
const Widths = content_width.Widths;
const Heights = content_width.Heights;

/// The narrowest and the widest that a box can be if its content decides, or its height by a ratio.
/// Cells of tables and boxes that shrink to fit want to know.
pub fn measure(tree: *const LayoutTree, id: NodeId, heights: Heights, measurer: TextMeasurer, depth: usize) box.LayoutError!Widths {
    if (depth > box.max_depth or id >= tree.nodes.items.len) return .{};
    const n = &tree.nodes.items[id];
    const s = &n.style;
    if (s.display == .none) return .{};
    if (n.kind == .image) {
        const w = replaced_size.automaticWidth(s, n.natural, heights.own(s), if (s.width.isRelative()) style_mod.indefinite else 0, heights.basis);
        return .{ .min_w = w, .max_w = w };
    }
    if (s.effectiveAspectRatio() == null) return ofContent(tree, id, heights, measurer, depth);

    if (heights.own(s)) |h| {
        const w = sizing.resolveAspectRatioWidth(s.*, h).?;
        const least = if (s.keepsContentWidth()) (try ofContent(tree, id, heights, measurer, depth)).min_w else 0;
        return .{ .min_w = @max(w, least), .max_w = @max(w, least) };
    }
    const inner = try ofContent(tree, id, heights, measurer, depth);
    const least, const most = sizing.widthLimitsFromHeights(s.*, heights.basis);
    return .{ .min_w = @max(least, @min(most, inner.min_w)), .max_w = @max(least, @min(most, inner.max_w)) };
}

/// The same for a box that is not replaced, without its ratio.
pub fn ofContent(tree: *const LayoutTree, id: NodeId, heights: Heights, measurer: TextMeasurer, depth: usize) box.LayoutError!Widths {
    if (depth > box.max_depth) return .{};
    const n = &tree.nodes.items[id];
    const s = &n.style;
    if (s.container_type != .normal) return .{};
    if (frames.isTurned(n)) {
        const w = try frames.turnedWidth(tree, id, heights, measurer, depth);
        return .{ .min_w = w, .max_w = w };
    }
    if (s.display == .table) return table_columns.measureTable(tree, id, measurer, depth);
    const own_h = heights.own(s);
    if (s.display == .grid) return grid_columns.contentWidths(tree, id, heights, measurer, depth);

    const indent = s.text_indent.resolveSigned(style_mod.indefinite) orelse 0;
    var lines: Lines = .{ .measurer = measurer, .block_font = s.textFont(), .height = own_h, .done = indent, .word = indent };
    if (s.display == .flex and !s.flex_direction.isRow() and s.flex_wrap != .nowrap) {
        const own_v = s.padding.vert() + s.border.vert();
        const limit = own_h orelse sizing.clampAxis(std.math.floatMax(f32), .auto, s.max_height, heights.basis, s.box_sizing, own_v);
        if (limit < std.math.floatMax(f32)) if (try flex_widths.ofWrappedColumn(tree, id, own_h, limit, measurer, depth + 1)) |widths| return widths;
    }
    if (n.kind == .text)
        lines.addText(n.text, s)
    else if (s.display == .flex)
        try lines.addFlexItems(tree, id, depth)
    else
        try lines.addChildren(tree, id, depth);
    lines.end();
    return .{ .min_w = lines.widest_word, .max_w = @max(lines.widest_word, lines.widest_line) };
}

/// Adds up the text and the boxes of lines that end only where they must, and
/// what no line may part.
const Lines = struct {
    measurer: TextMeasurer,
    /// Tab stops depend on it.
    block_font: text_measure.TextFont,
    /// Of the content box, if it is known.
    height: ?f32 = null,
    widest_line: f32 = 0,
    widest_word: f32 = 0,
    /// The width of the line but for the text in `open`.
    done: f32 = 0,
    open: ?text_measure.Extent = null,
    /// The sum of the widths of its pieces.
    open_width: f32 = 0,
    /// White space that counts only if more follows on the line.
    space: ?struct { text: []const u8, node: usize, font: text_measure.TextFont, wraps: bool } = null,
    is_empty: bool = true,
    /// The widths of the floats at each side of the line, which it stands between, and the most
    /// that floats took of it before one had to go below them.
    left: f32 = 0,
    right: f32 = 0,
    beside: f32 = 0,
    /// The tabs of a line that touch are rounded together.
    after_tab: bool = false,
    word: f32 = 0,
    /// Whether the line may end somewhere before its end.
    has_parts: bool = false,
    has_boxes: bool = false,
    /// Counts the texts. Each one is measured on its own.
    node: usize = 0,
    open_node: usize = 0,

    fn addChildren(self: *Lines, tree: *const LayoutTree, id: NodeId, depth: usize) box.LayoutError!void {
        for (tree.nodes.items[id].children.items) |cid| {
            const cn = &tree.nodes.items[cid];
            const cs = &cn.style;
            if (cs.display == .none or cs.position == .absolute or cs.position == .fixed) continue;
            if (cn.kind == .text) {
                self.addText(cn.text, cs);
                continue;
            }
            if (cs.display == .inline_flow and cn.kind != .image and depth < box.max_depth) {
                const extra = cs.margin.horiz() + cs.border.horiz() + cs.padding.horiz();
                self.done += extra;
                self.word += extra;
                try self.addChildren(tree, cid, depth + 1);
                continue;
            }

            const widths = try self.outerWidths(tree, cid, depth);
            if (cs.float != .none) {
                self.clear(cs.clear);
                const side = if (cs.float == .left) &self.left else &self.right;
                side.* += widths.max_w;
                self.beside = @max(self.beside, self.left + self.right);
                self.widest_word = @max(self.widest_word, widths.min_w);
            } else if (cs.isInlineAtomic() or cs.display == .inline_flow) {
                self.addBox(widths, tree.nodes.items[id].style.white_space.wraps());
            } else {
                if (!self.is_empty) self.end();
                self.clear(cs.clear);
                // It is as wide as if it was alone, but does not go below floats if it is a context of its own.
                var width = widths.max_w;
                if (cs.establishesBfc(false) or cn.kind == .image) width += @max(self.left - cs.margin.left, 0) + @max(self.right - cs.margin.right, 0);
                self.end();
                self.widest_word = @max(self.widest_word, widths.min_w);
                self.widest_line = @max(self.widest_line, width);
            }
        }
    }

    /// What comes next goes below the floats at these sides.
    fn clear(self: *Lines, sides: style_mod.Clear) void {
        if (sides == .none) return;
        if (sides != .right) self.left = 0;
        if (sides != .left) self.right = 0;
    }

    /// The items of a row, which is one line, or parts where the row may wrap. Those of a column are
    /// lines of their own.
    fn addFlexItems(self: *Lines, tree: *const LayoutTree, id: NodeId, depth: usize) box.LayoutError!void {
        const container = &tree.nodes.items[id].style;
        const gap = container.usedColumnGap(style_mod.indefinite);
        for (tree.nodes.items[id].children.items) |cid| {
            const cs = &tree.nodes.items[cid].style;
            if (cs.display == .none or cs.position == .absolute or cs.position == .fixed) continue;
            if (!container.flex_direction.isRow()) {
                const widths = try self.outerWidths(tree, cid, depth);
                self.widest_word = @max(self.widest_word, widths.min_w);
                self.widest_line = @max(self.widest_line, widths.max_w);
                continue;
            }
            const heights: Heights = .{ .basis = self.height orelse style_mod.indefinite, .given = flex_sizes.filledHeight(tree, cid, container, self.height) };
            const wraps = container.flex_wrap != .nowrap;
            const widths = try flex_widths.ofItem(tree, cid, wraps, heights, self.measurer, depth + 1);
            if (!self.is_empty) {
                self.done += gap;
                if (!wraps) self.word += gap;
            }
            self.addBox(widths, wraps);
        }
    }

    fn outerWidths(self: *Lines, tree: *const LayoutTree, id: NodeId, depth: usize) box.LayoutError!Widths {
        const heights: Heights = .{ .basis = self.height orelse style_mod.indefinite };
        const outer = try content_width.outerWidths(tree, id, heights, self.measurer, depth + 1);
        return .{ .min_w = outer.min_w, .max_w = outer.max_w };
    }

    fn addText(self: *Lines, text: []const u8, style: *const style_mod.LayoutStyle) void {
        const font = style.textFont();
        const ws = style.white_space;
        self.node += 1;
        var pieces: text_measure.Pieces = .init(text, ws);
        while (pieces.next()) |piece| switch (piece.kind) {
            .newline => self.end(),
            .space => if (!ws.keepsSpaces()) {
                if (self.is_empty or self.space != null) continue;
                self.space = .{ .text = piece.text, .node = self.node, .font = font, .wraps = ws.wraps() };
                if (ws.wraps()) self.part();
            } else {
                self.addSpace();
                const width = if (piece.text[0] == '\t') blk: {
                    if (self.open != null) self.close();
                    const width = text_measure.tabWidth(style.tab_size, self.block_font, self.done, self.measurer);
                    self.done += width;
                    self.is_empty = false;
                    self.after_tab = true;
                    break :blk width;
                } else self.addLetters(piece.text, self.node, font);
                if (ws != .pre_wrap) self.word += width;
                if (ws.wraps()) self.part();
            },
            .word => {
                if (ws.wraps() and std.mem.eql(u8, piece.text, text_measure.zero_width_space)) if (self.space) |*space| {
                    space.wraps = true;
                    self.part();
                    continue;
                };
                self.addSpace();
                const width = self.addLetters(piece.text, self.node, font);
                const ends_part = ws.wraps() and std.mem.endsWith(u8, piece.text, text_measure.zero_width_space);
                if (style.word_break == .break_all and ws.wraps() and width > 0) {
                    self.part();
                    // Close to the widest character, without measuring each.
                    self.word = self.measurer.measure("M", font).width;
                    self.part();
                } else self.word += width;
                if (ends_part) self.part();
            },
        };
    }

    /// Returns the width of the text alone, between whole 64ths of a pixel of the line.
    fn addLetters(self: *Lines, text: []const u8, node: usize, font: text_measure.TextFont) f32 {
        if (self.open_node != node) self.close();
        self.open_node = node;
        if (self.open == null) {
            self.open = .{ .measurer = self.measurer, .font = font };
            self.open_width = 0;
        }
        self.open.?.add(text);
        self.is_empty = false;
        const start = self.open_width;
        self.open_width += self.measurer.measure(text, font).width;
        return text_measure.ceilUnit(self.open_width) - text_measure.ceilUnit(start);
    }

    fn addSpace(self: *Lines) void {
        const space = self.space orelse return;
        self.space = null;
        const width = self.addLetters(space.text, space.node, space.font);
        if (!space.wraps) self.word += width;
    }

    fn addBox(self: *Lines, widths: Widths, wraps: bool) void {
        self.addSpace();
        self.close();
        self.is_empty = false;
        self.done += widths.max_w;
        self.has_boxes = true;
        if (wraps) self.part();
        self.word += widths.min_w;
        if (wraps) self.part();
    }

    fn close(self: *Lines) void {
        if (self.after_tab) self.done = text_measure.ceilUnit(self.done);
        self.after_tab = false;
        if (self.open) |*open| self.done += text_measure.ceilUnit(open.width());
        self.open = null;
    }

    fn part(self: *Lines) void {
        self.widest_word = @max(self.widest_word, text_measure.ceilUnit(self.word));
        self.word = 0;
        self.has_parts = true;
    }

    fn end(self: *Lines) void {
        self.close();
        if (!self.has_parts and !self.has_boxes) self.word = self.done;
        self.has_boxes = false;
        self.part();
        self.has_parts = false;
        self.clear(.both);
        self.widest_line = @max(self.widest_line, self.done + self.beside);
        self.beside = 0;
        self.done = 0;
        self.space = null;
        self.is_empty = true;
    }
};
