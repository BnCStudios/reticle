//! What tables settle between the styles of their parts and layout.

const std = @import("std");
const layout_mod = @import("layout");
const collapsed_borders = @import("collapsed_borders.zig");
const page_mod = @import("page.zig");

/// Call this once all boxes are there. `arena` can go afterwards.
pub fn prepare(page: *page_mod.PageContext, arena: std.mem.Allocator) error{OutOfMemory}!void {
    const nodes = page.tree.nodes.items;
    var edges_left: usize = collapsed_borders.max_edges;
    for (nodes, 0..) |*n, id| {
        if (n.style.display == .table and n.style.border_collapse == .collapse) try collapsed_borders.collapse(page, arena, @intCast(id), &edges_left);
    }
    var with_gone_columns: std.AutoHashMapUnmanaged(layout_mod.NodeId, void) = .empty;
    for (nodes, 0..) |*n, id| {
        if (!n.style.collapses or !n.style.display.isTrack()) continue;
        if (!n.style.display.isColumn()) {
            // What is in a group is hidden with its rows.
            if (n.style.display == .table_row) hide(page, @intCast(id), 0);
            continue;
        }
        const table = tableOf(&page.tree, @intCast(id));
        if (table >= nodes.len or nodes[table].style.display != .table) continue;
        if (!(try with_gone_columns.getOrPut(arena, table)).found_existing) try hideColumns(page, arena, table);
    }
    for (nodes, page.node_extras.items) |*n, *extra| {
        const s = &n.style;
        if (s.display.isTrack()) {
            // Only collapsed borders of these count, which the table has by now.
            s.border = .{};
            s.padding = .{};
            s.margin = .{};
            s.border_radius = 0;
            extra.border_widths = .{};
            extra.corner_radii = .{};
        } else if (extra.hides_if_empty and s.display == .table_cell and n.children.items.len == 0) {
            s.background_color = .transparent;
            s.border_color = .transparent;
            extra.border_styles = .{ .top = .none, .right = .none, .bottom = .none, .left = .none };
            extra.gradient_index = null;
            extra.bg_image = .{};
            extra.lower_backgrounds = .{};
            extra.shadows = .{};
        }
    }
}

/// The table that a column is in.
fn tableOf(tree: *const layout_mod.LayoutTree, column: layout_mod.NodeId) layout_mod.NodeId {
    const nodes = tree.nodes.items;
    var id = nodes[column].parent;
    while (id < nodes.len and nodes[id].style.display == .table_column_group) id = nodes[id].parent;
    return id;
}

/// Hides what is in the cells that lie only in columns that collapse.
fn hideColumns(page: *page_mod.PageContext, arena: std.mem.Allocator, table: layout_mod.NodeId) error{OutOfMemory}!void {
    const grid = try layout_mod.table_grid.of(arena, &page.tree, table);
    const collapsing = grid.collapsing orelse return;
    for (grid.cells) |*cell| {
        if (std.mem.indexOfScalar(bool, collapsing[cell.col..][0..cell.col_span], false) == null) hide(page, cell.node_id, 0);
    }
}

fn hide(page: *page_mod.PageContext, id: layout_mod.NodeId, depth: usize) void {
    if (depth > layout_mod.box.max_depth) return;
    const n = &page.tree.nodes.items[id];
    n.style.visible = false;
    for (n.children.items) |child| hide(page, child, depth + 1);
}
