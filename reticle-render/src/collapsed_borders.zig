//! `border-collapse: collapse`: which border wins between two cells or around a table, and how all of
//! them are painted (CSS 2, 17.6.2).

const std = @import("std");
const layout_mod = @import("layout");
const border_shade = @import("border_shade.zig");
const border_style = @import("border_style.zig");
const page_mod = @import("page.zig");
const stacking = @import("stacking.zig");
const table_backgrounds = @import("table_backgrounds.zig");

const Allocator = std.mem.Allocator;
const Frame = layout_mod.Frame;
const LayoutError = layout_mod.LayoutError;
const LayoutTree = layout_mod.LayoutTree;
const NodeId = layout_mod.NodeId;
const PageContext = page_mod.PageContext;
const Rect = layout_mod.Rect;
const RenderDisplayList = stacking.RenderDisplayList;

/// How many edges all tables of a page can have. The borders of further ones do not collapse.
pub const max_edges: usize = 1 << 20;

/// The border at one side of one row or column.
const Edge = struct {
    width: f32 = 0,
    style: border_style.BorderLineStyle = .none,
    color: layout_mod.Color = .transparent,

    /// Whether the edge replaces one from the same or a more important box.
    fn beats(self: Edge, other: Edge) bool {
        if (other.style == .hidden or self.style == .none) return false;
        if (self.style == .hidden or other.style == .none) return true;
        if (self.width != other.width) return self.width > other.width;
        return self.rank() > other.rank();
    }

    fn rank(self: Edge) u8 {
        return switch (self.style) {
            .none, .hidden => 0,
            .inset => 1,
            .groove => 2,
            .outset => 3,
            .ridge => 4,
            .dotted => 5,
            .dashed => 6,
            .solid => 7,
            .double => 8,
        };
    }

    fn eql(self: Edge, other: Edge) bool {
        return self.width == other.width and self.style == other.style and std.meta.eql(self.color, other.color);
    }
};

/// The edges of a table, by the sides of its frame.
pub const Borders = struct {
    rows: usize,
    columns: usize,
    /// By row, those before each column and the one after the last.
    standing: []Edge,
    /// By the row that they are above, and those below the last. In each, by column.
    lying: []Edge,

    fn stand(self: *const Borders, row: usize, line: usize) *Edge {
        return &self.standing[row * (self.columns + 1) + line];
    }

    fn lie(self: *const Borders, line: usize, column: usize) *Edge {
        return &self.lying[line * self.columns + column];
    }

    /// Puts the sides of a box, from the top on, around so many rows and columns.
    fn put(self: *const Borders, sides: [4]Edge, row: usize, rows: usize, column: usize, columns: usize) void {
        if (rows == 0 or columns == 0) return;
        for (column..column + columns) |c| {
            take(self.lie(row, c), sides[0]);
            take(self.lie(row + rows, c), sides[2]);
        }
        for (row..row + rows) |r| {
            take(self.stand(r, column + columns), sides[1]);
            take(self.stand(r, column), sides[3]);
        }
    }

    fn take(edge: *Edge, other: Edge) void {
        if (other.beats(edge.*)) edge.* = other;
    }
};

/// Decides on the borders of a table and leaves the space for them in its cells and around it.
pub fn collapse(page: *PageContext, arena: Allocator, id: NodeId, edges_left: *usize) error{OutOfMemory}!void {
    const tree = &page.tree;
    tree.nodes.items[id].style.padding = .{};
    const grid = try layout_mod.table_grid.of(arena, tree, id);
    const rows, const columns = .{ grid.rows.len, grid.columns };
    if (rows == 0 or columns == 0) return;
    const count = std.math.mul(usize, rows + 1, columns + 1) catch return;
    if (2 * count > edges_left.*) return;
    edges_left.* -= 2 * count;

    const kept = page.text_arena.allocator();
    const borders = try kept.create(Borders);
    borders.* = .{
        .rows = rows,
        .columns = columns,
        .standing = try kept.alloc(Edge, rows * (columns + 1)),
        .lying = try kept.alloc(Edge, (rows + 1) * columns),
    };
    @memset(borders.standing, .{});
    @memset(borders.lying, .{});

    const frame = tree.nodes.items[id].style.writing;
    // Nothing goes through a cell. What later ones take from earlier ones is more than there are edges
    // only if cells lie on each other.
    var steps_left: usize = 16 * count;
    for (grid.cells) |*cell| {
        const size = cell.row_span * cell.col_span;
        if (size > steps_left) break;
        steps_left -= size;
        for (cell.row..cell.row + cell.row_span) |r| {
            for (cell.col + 1..cell.col + cell.col_span) |line| borders.stand(r, line).* = .{ .style = .hidden };
        }
        for (cell.row + 1..cell.row + cell.row_span) |line| {
            for (cell.col..cell.col + cell.col_span) |c| borders.lie(line, c).* = .{ .style = .hidden };
        }
    }

    // The more important boxes come first, as the others have to be better.
    for (grid.cells) |*cell| {
        const size = cell.row_span + cell.col_span;
        if (size > steps_left) break;
        steps_left -= size;
        borders.put(sidesOf(page, cell.node_id, frame), cell.row, cell.row_span, cell.col, cell.col_span);
    }
    for (grid.rows, 0..) |*row, r| {
        if (row.node_id != layout_mod.invalid_node) borders.put(sidesOf(page, row.node_id, frame), r, 1, 0, columns);
    }
    try putGroups(page, arena, &grid, borders, frame);
    for ([_]layout_mod.Display{ .table_column, .table_column_group }) |display| for (grid.column_boxes) |*box| {
        if (tree.nodes.items[box.node_id].style.display == display) borders.put(sidesOf(page, box.node_id, frame), 0, rows, box.first, box.span);
    };
    borders.put(sidesOf(page, id, frame), 0, rows, 0, columns);

    for (grid.cells) |*cell| {
        var widest: [4]f32 = @splat(0);
        const size = cell.row_span + cell.col_span;
        if (size > steps_left) break;
        steps_left -= size;
        for (cell.col..cell.col + cell.col_span) |c| {
            widest[0] = @max(widest[0], borders.lie(cell.row, c).width);
            widest[2] = @max(widest[2], borders.lie(cell.row + cell.row_span, c).width);
        }
        for (cell.row..cell.row + cell.row_span) |r| {
            widest[1] = @max(widest[1], borders.stand(r, cell.col + cell.col_span).width);
            widest[3] = @max(widest[3], borders.stand(r, cell.col).width);
        }
        leaveHalf(page, cell.node_id, frame, widest);
    }
    // Like in Chrome, all of the borders are inside of the table.
    var widest: [4]f32 = @splat(0);
    for (0..rows) |r| {
        widest[1] = @max(widest[1], borders.stand(r, columns).width);
        widest[3] = @max(widest[3], borders.stand(r, 0).width);
    }
    for (0..columns) |c| {
        widest[0] = @max(widest[0], borders.lie(0, c).width);
        widest[2] = @max(widest[2], borders.lie(rows, c).width);
    }
    leaveHalf(page, id, frame, widest);
    page.node_extras.items[id].collapsed_borders = borders;
}

fn putGroups(page: *const PageContext, arena: Allocator, grid: *const layout_mod.table_grid.Grid, borders: *const Borders, frame: Frame) error{OutOfMemory}!void {
    if (grid.groups.len == 0) return;
    var count: usize = 0;
    for (grid.rows) |*row| count = @max(count, @as(usize, row.group) + 1);
    const Extent = struct { first: usize = 0, rows: usize = 0 };
    // The rows of a group are next to each other.
    const extents = try arena.alloc(Extent, count);
    @memset(extents, .{});
    for (grid.rows, 0..) |*row, r| {
        const extent = &extents[row.group];
        if (extent.rows == 0) extent.first = r;
        extent.rows += 1;
    }
    for (grid.groups) |group| {
        if (group.group >= count) continue;
        const extent = extents[group.group];
        borders.put(sidesOf(page, group.node_id, frame), extent.first, extent.rows, 0, borders.columns);
    }
}

/// The borders that a box asks for, by the sides of the frame.
fn sidesOf(page: *const PageContext, id: NodeId, frame: Frame) [4]Edge {
    const s = &page.tree.nodes.items[id].style;
    const extra = &page.node_extras.items[id];
    var out: [4]Edge = undefined;
    inline for (&out, .{ "top", "right", "bottom", "left" }) |*edge, side| {
        const style = @field(extra.border_styles, side);
        edge.* = .{
            .width = if (style.isVisible()) @field(extra.border_widths, side) else 0,
            .style = style,
            .color = if (s.visible) @field(extra.border_colors, side) orelse s.color else .transparent,
        };
    }
    return frame.fromSides(Edge, out);
}

/// The other half of the borders belongs to the next cell, or lies outside of the table.
fn leaveHalf(page: *PageContext, id: NodeId, frame: Frame, widths: [4]f32) void {
    const s = &page.tree.nodes.items[id].style;
    const extra = &page.node_extras.items[id];
    const on_page = frame.toSides(f32, widths);
    inline for (.{ "top", "right", "bottom", "left" }, on_page) |side, width| {
        @field(s.border, side) = width / 2;
        @field(extra.border_widths, side) = width / 2;
        @field(extra.border_styles, side) = .none;
    }
    s.border_color = .transparent;
}

/// Edges in a line that look the same.
const Run = struct {
    edge: Edge,
    lies: bool,
    line: u32,
    from: u32,
    to: u32,

    fn isBelow(_: void, a: Run, b: Run) bool {
        if (a.edge.width != b.edge.width) return a.edge.width < b.edge.width;
        if (a.edge.rank() != b.edge.rank()) return a.edge.rank() < b.edge.rank();
        // Of the same kind, the one that starts farther up, or farther to the start, wins.
        const at, const other = .{ a.start(), b.start() };
        return if (at[0] != other[0]) at[0] > other[0] else at[1] > other[1];
    }

    /// The row and the column.
    fn start(self: Run) [2]u32 {
        return if (self.lies) .{ self.line, self.from } else .{ self.from, self.line };
    }
};

/// Paints the borders. Where they meet, the winner is on top.
pub fn emit(borders: *const Borders, tree: *const LayoutTree, id: NodeId, dx: f32, dy: f32, list: *RenderDisplayList) LayoutError!void {
    const tracks = tree.used_tracks.get(id) orelse return;
    const rows, const columns = .{ borders.rows, borders.columns };
    if (tracks.rows.len != rows or tracks.columns.len != columns) return;
    const a = list.allocator;
    const s = &tree.nodes.items[id].style;
    const frame = s.writing;
    const outer = table_backgrounds.withoutCaptions(tree, id);
    const inner = frame.from(.{ .x = outer.x + s.border.left, .y = outer.y + s.border.top, .w = outer.w - s.border.horiz(), .h = outer.h - s.border.vert() });
    const xs = try linesOf(a, inner.x, tracks.columns);
    defer a.free(xs);
    const ys = try linesOf(a, inner.y, tracks.rows);
    defer a.free(ys);

    var runs: std.ArrayList(Run) = .empty;
    defer runs.deinit(a);
    for (0..columns + 1) |line| {
        for (0..rows) |r| try extend(a, &runs, false, line, r, borders.stand(r, line).*);
    }
    for (0..rows + 1) |line| {
        for (0..columns) |c| try extend(a, &runs, true, line, c, borders.lie(line, c).*);
    }
    std.mem.sort(Run, runs.items, {}, Run.isBelow);

    for (runs.items) |*run| {
        const lines, const across = if (run.lies) .{ xs, ys } else .{ ys, xs };
        const from = lines[run.from] - widthAt(borders, run, run.from) / 2;
        const to = lines[run.to] + widthAt(borders, run, run.to) / 2;
        const width = run.edge.width;
        const start = across[run.line] - width / 2;
        const rect: Rect = if (run.lies) .{ .x = from, .y = start, .w = to - from, .h = width } else .{ .x = start, .y = from, .w = width, .h = to - from };
        var on_page = frame.toPage(rect);
        if (on_page.w <= 0 or on_page.h <= 0) continue;
        on_page.x += dx;
        on_page.y += dy;
        const lies = run.lies != frame.isVertical();
        if (run.edge.style.isUnbroken()) {
            const style: border_style.BorderLineStyle = switch (run.edge.style) {
                .inset => .ridge,
                .outset => .groove,
                else => |style| style,
            };
            const parts = border_shade.linesOf(style, .top, width, run.edge.color);
            for (parts.slice()) |part| {
                const line: Rect = if (lies)
                    .{ .x = on_page.x, .y = on_page.y + part.from, .w = on_page.w, .h = part.to - part.from }
                else
                    .{ .x = on_page.x + part.from, .y = on_page.y, .w = part.to - part.from, .h = on_page.h };
                try list.push(.{ .kind = .fill_rect, .rect = line, .color = part.color });
            }
            continue;
        }
        var edges: border_style.BorderEdgeStyles = .{ .top = .none, .right = .none, .bottom = .none, .left = .none };
        if (lies) edges.top = run.edge.style else edges.left = run.edge.style;
        try list.push(.{ .kind = .stroke_rect, .rect = on_page, .color = run.edge.color, .stroke_width = width, .edges = edges });
    }
}

/// Where the lines between so many tracks are.
fn linesOf(a: Allocator, start: f32, tracks: []const f32) error{OutOfMemory}![]f32 {
    const out = try a.alloc(f32, tracks.len + 1);
    var at: f64 = start;
    out[0] = start;
    for (out[1..], tracks) |*line, size| {
        at += size;
        line.* = @floatCast(at);
    }
    return out;
}

fn extend(a: Allocator, runs: *std.ArrayList(Run), lies: bool, line: usize, at: usize, edge: Edge) error{OutOfMemory}!void {
    if (edge.width <= 0 or !edge.color.isVisible()) return;
    if (runs.items.len > 0) {
        const last = &runs.items[runs.items.len - 1];
        if (last.lies == lies and last.line == line and last.to == at and last.edge.eql(edge)) {
            last.to += 1;
            return;
        }
    }
    try runs.append(a, .{ .edge = edge, .lies = lies, .line = @intCast(line), .from = @intCast(at), .to = @intCast(at + 1) });
}

/// The width of the widest border that crosses a line, or starts there, at one of its ends.
fn widthAt(borders: *const Borders, run: *const Run, at: usize) f32 {
    var out: f32 = 0;
    const limit = if (run.lies) borders.rows else borders.columns;
    for ([_]bool{ false, true }) |is_after| {
        if (if (is_after) run.line == limit else run.line == 0) continue;
        const beside = if (is_after) run.line else run.line - 1;
        out = @max(out, (if (run.lies) borders.stand(beside, at) else borders.lie(at, beside)).width);
    }
    return out;
}
