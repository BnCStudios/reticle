//! The backgrounds of the parts of a table, which show behind cells only (CSS 2, 17.5.1).

const std = @import("std");
const layout_mod = @import("layout");
const page_mod = @import("page.zig");
const stacking = @import("stacking.zig");

const LayoutError = layout_mod.LayoutError;
const LayoutStyle = layout_mod.LayoutStyle;
const LayoutTree = layout_mod.LayoutTree;
const NodeId = layout_mod.NodeId;
const NodePaintExtra = page_mod.NodePaintExtra;
const Rect = layout_mod.Rect;
const RenderDisplayList = stacking.RenderDisplayList;

pub fn isPainted(s: *const LayoutStyle, extra: ?*const NodePaintExtra) bool {
    if (s.background_color.isVisible()) return true;
    const ex = extra orelse return false;
    return ex.gradient_index != null or ex.shadows.len > 0 or ex.bg_image.image_id > 0;
}

/// The border box of a table, which its captions are outside of.
pub fn withoutCaptions(tree: *const LayoutTree, id: NodeId) Rect {
    const n = &tree.nodes.items[id];
    const frame = n.style.writing;
    var out = frame.from(n.geom.border);
    for (n.children.items) |child| {
        const c = &tree.nodes.items[child];
        if (c.style.display != .table_caption or c.style.position == .absolute or c.style.position == .fixed) continue;
        const height = frame.from(c.geom.margin).h;
        out.h -= height;
        if (c.style.caption_side == .top) out.y += height;
    }
    out.h = @max(0, out.h);
    return frame.toPage(out);
}

/// Paints the background of a row, or of a group of rows, behind each of its cells.
pub fn emitRows(tree: *const LayoutTree, extra: ?*const NodePaintExtra, id: NodeId, dx: f32, dy: f32, list: *RenderDisplayList) LayoutError!void {
    var behind: Behind = .{ .tree = tree, .extra = extra, .id = id, .dx = dx, .dy = dy, .list = list };
    var cells: Cells = .{ .tree = tree, .root = id };
    while (cells.next()) |cell| try behind.add(tree.nodes.items[cell].geom.border);
    try behind.end();
}

/// Paints the backgrounds of the column groups of a table, and above them those of its columns,
/// behind each cell that starts in them.
pub fn emitColumns(tree: *const LayoutTree, node_extras: []const NodePaintExtra, table_id: NodeId, dx: f32, dy: f32, list: *RenderDisplayList) LayoutError!void {
    const a = list.allocator;
    var groups: std.ArrayList(Column) = .empty;
    defer groups.deinit(a);
    var columns: std.ArrayList(Column) = .empty;
    defer columns.deinit(a);
    const frame = tree.nodes.items[table_id].style.writing;
    for (tree.nodes.items[table_id].children.items) |id| switch (tree.nodes.items[id].style.display) {
        .table_column => try note(a, &columns, tree, node_extras, id, frame),
        .table_column_group => {
            try note(a, &groups, tree, node_extras, id, frame);
            for (tree.nodes.items[id].children.items) |column| {
                if (tree.nodes.items[column].style.display == .table_column) try note(a, &columns, tree, node_extras, column, frame);
            }
        },
        else => {},
    };
    for ([_][]Column{ groups.items, columns.items }) |some| {
        if (some.len == 0) continue;
        std.mem.sort(Column, some, {}, Column.isBefore);
        var cells: Cells = .{ .tree = tree, .root = table_id };
        while (cells.next()) |cell| {
            const at = tree.nodes.items[cell].geom.border;
            const x = frame.from(at).x;
            const after = std.sort.upperBound(Column, some, x, Column.compare);
            if (after == 0 or x >= some[after - 1].to) continue;
            const id = some[after - 1].id;
            var behind: Behind = .{ .tree = tree, .extra = if (id < node_extras.len) &node_extras[id] else null, .id = id, .dx = dx, .dy = dy, .list = list };
            try behind.add(at);
            try behind.end();
        }
    }
}

const Column = struct {
    id: NodeId,
    /// Along the lines of the table.
    from: f32,
    to: f32,

    fn isBefore(_: void, a: Column, b: Column) bool {
        return a.from < b.from;
    }

    fn compare(x: f32, column: Column) std.math.Order {
        return std.math.order(x, column.from);
    }
};

fn note(a: std.mem.Allocator, out: *std.ArrayList(Column), tree: *const LayoutTree, node_extras: []const NodePaintExtra, id: NodeId, frame: layout_mod.Frame) error{OutOfMemory}!void {
    const n = &tree.nodes.items[id];
    // `visibility: hidden` does nothing to it.
    if (!isPainted(&n.style, if (id < node_extras.len) &node_extras[id] else null)) return;
    const r = frame.from(n.geom.border);
    if (r.w > 0) try out.append(a, .{ .id = id, .from = r.x, .to = r.x + r.w });
}

/// The cells of a table, or of a part of it, without those of tables in it.
const Cells = struct {
    tree: *const LayoutTree,
    root: NodeId,
    /// The next child of `root`, and of the boxes in it that are being looked at.
    at: [3]usize = @splat(0),
    within: [3]NodeId = undefined,
    depth: usize = 0,

    fn next(self: *Cells) ?NodeId {
        const nodes = self.tree.nodes.items;
        self.within[0] = self.root;
        while (true) {
            const children = nodes[self.within[self.depth]].children.items;
            if (self.at[self.depth] >= children.len) {
                if (self.depth == 0) return null;
                self.depth -= 1;
                continue;
            }
            const id = children[self.at[self.depth]];
            self.at[self.depth] += 1;
            const s = &nodes[id].style;
            if (s.position == .absolute or s.position == .fixed) continue;
            if (s.display == .table_cell) return id;
            if (!s.display.isTrack() or s.display.isColumn() or self.depth + 1 == self.at.len) continue;
            self.depth += 1;
            self.at[self.depth] = 0;
            self.within[self.depth] = id;
        }
    }
};

/// One background, painted where cells are. Those that touch are one area.
const Behind = struct {
    tree: *const LayoutTree,
    extra: ?*const NodePaintExtra,
    id: NodeId,
    dx: f32,
    dy: f32,
    list: *RenderDisplayList,
    area: ?Rect = null,

    fn add(self: *Behind, cell: Rect) LayoutError!void {
        if (cell.w <= 0 or cell.h <= 0) return;
        if (self.area) |*area| {
            if (area.y == cell.y and area.h == cell.h and area.x + area.w == cell.x) {
                area.w += cell.w;
                return;
            }
            try self.end();
        }
        self.area = cell;
    }

    fn end(self: *Behind) LayoutError!void {
        const area = self.area orelse return;
        self.area = null;
        const color = self.tree.nodes.items[self.id].style.background_color;
        const behind = self.moved(area);
        const has_image = if (self.extra) |ex| ex.gradient_index != null or ex.bg_image.image_id > 0 else false;
        if (!has_image) return self.list.push(.{ .kind = .fill_rect, .node_id = self.id, .rect = behind, .color = color });
        try self.list.push(.{ .kind = .push_clip, .node_id = self.id, .rect = behind });
        try self.list.push(.{ .kind = .fill_rect, .node_id = self.id, .rect = self.moved(self.tree.nodes.items[self.id].geom.border), .color = color });
        try self.list.push(.{ .kind = .pop_clip, .node_id = self.id });
    }

    fn moved(self: *const Behind, r: Rect) Rect {
        return .{ .x = r.x + self.dx, .y = r.y + self.dy, .w = r.w, .h = r.h };
    }
};
