//! Experimental staged formatting tree using the real grid placement solver
//! and bounded subgrid lineage. Leaves provide an independently formatted
//! block contribution at the allocated inline width. Publish only on success.
const std = @import("std");
const grid = @import("grid_tracks.zig");
const subgrid = @import("grid_subgrid.zig");

const max_nodes = 64;
pub const Error = grid.Error || subgrid.Error || error{ InvalidScene, MissingContribution, UnsupportedStretch };
pub const Leaf = struct {
    ctx: *const anyopaque,
    measure: *const fn (*const anyopaque, u32) ?u32,
};
pub const Template = struct {
    columns: union(enum) { independent: []const grid.Track, subgrid },
    rows: []const grid.Track,
    /// null inherits only for subgrid; it is zero for an ordinary grid.
    column_gap: ?u32 = null,
    row_gap: u32 = 0,
    /// Established by the grid box model; the floor excludes padding.
    /// Inline padding and cyclic percentage dependencies belong to the caller.
    min_content_block: u32 = 0,
    block_start_padding: u32 = 0,
    block_end_padding: u32 = 0,
};
pub const Node = struct {
    parent: ?usize,
    placement: grid.Item = .{},
    content: union(enum) { container: Template, leaf: Leaf },
};

const Width = struct {
    amount: u32,
    inheritance: ?subgrid.Columns = null,
};

fn add(a: u32, b: u32) Error!u32 {
    return std.math.add(u32, a, b) catch error.ExtentLimit;
}

pub fn format(nodes: []const Node, width: u32, out: []grid.Rect) Error!grid.Extent {
    if (nodes.len == 0 or nodes.len > max_nodes or out.len != nodes.len or width == 0 or
        nodes[0].parent != null or nodes[0].content != .container or nodes[0].content.container.columns != .independent)
        return error.InvalidScene;
    var links: [max_nodes]?usize = undefined;
    var containers: [max_nodes]bool = undefined;
    for (nodes, 0..) |node, i| {
        if (i != 0 and node.parent == null) return error.InvalidScene;
        links[i] = node.parent;
        containers[i] = node.content == .container;
    }
    const ownership = try subgrid.Ownership.build(links[0..nodes.len], containers[0..nodes.len]);
    var stage: [max_nodes]grid.Rect = undefined;
    const height = try visit(nodes, &ownership, 0, .{ .amount = width }, stage[0..nodes.len]);
    stage[0] = .{ .x = 0, .y = 0, .width = width, .height = height };
    // Descendants were only measured relative to their nearest grid. Once
    // all rows are solved, rebase in a single forward preorder walk.
    for (nodes[1..], stage[1..nodes.len]) |node, *rect| {
        const parent = stage[node.parent.?];
        rect.x = try add(rect.x, parent.x);
        rect.y = try add(rect.y, parent.y);
    }
    @memcpy(out, stage[0..nodes.len]);
    return .{ .width = width, .height = height };
}

fn visit(nodes: []const Node, owners: *const subgrid.Ownership, i: usize, width: Width, place: []grid.Rect) Error!u32 {
    const tpl = switch (nodes[i].content) {
        .leaf => |leaf| return leaf.measure(leaf.ctx, width.amount) orelse error.MissingContribution,
        .container => |template| template,
    };
    const inline_axis = switch (tpl.columns) {
        .independent => |tracks| grid.Axis{ .tracks = tracks, .available = width.amount, .gap = .{ .px_64 = tpl.column_gap orelse 0 } },
        .subgrid => if (width.inheritance) |*inherited| inherited.axis() else return error.UnprovedSubgridAxis,
    };
    var x_slots: [grid.max_tracks]grid.Slice = undefined;
    const inline_extent = try grid.sizeTracks(inline_axis, &x_slots);
    if (inline_extent > width.amount or tpl.rows.len == 0) return error.InvalidScene;

    var children: [max_nodes]usize = undefined;
    var items: [max_nodes]grid.Item = undefined;
    var n: usize = 0;
    var next = owners.first(i);
    while (next) |child| : (next = owners.sibling(child)) {
        const item = nodes[child].placement;
        // The browser-side caller owns CSS line resolution, including
        // negative and named lines. No silent coercions at this stage.
        if (item.authored != null) return error.InvalidScene;
        children[n] = child;
        items[n] = item;
        n += 1;
    }
    const selected = items[0..n];
    const cells = try grid.locate(tpl.rows.len, inline_axis.tracks.len, selected);

    var measurements: [max_nodes]subgrid.RowContribution = undefined;
    for (children[0..n], selected, cells[0..n], measurements[0..n]) |child, item, cell, *contribution| {
        const start = x_slots[cell.column].offset;
        const last = x_slots[cell.column + item.column_span - 1];
        const area_width = (try add(last.offset, last.size)) - start;
        const child_subgrid: ?subgrid.Columns = if (nodes[child].content == .container and nodes[child].content.container.columns == .subgrid)
            try subgrid.inheritColumns(inline_axis.tracks, x_slots[0..inline_axis.tracks.len], cell.column, item.column_span, .{
                .parent_has_definite_inline_size = true,
                .columns_in_authored_line_order = true,
                .same_horizontal_ltr_axis = true,
                .child_inline_inset = .{ .start = 0, .end = 0 },
                .child_border_box_stretches_to_span = true,
                .child_gap = nodes[child].content.container.column_gap,
            })
        else
            null;
        contribution.* = .{
            .start = cell.row,
            .span = item.row_span,
            .maximum = try visit(nodes, owners, child, .{ .amount = area_width, .inheritance = child_subgrid }, place),
        };
    }

    const has_fr = for (tpl.rows) |row| {
        if (row == .flex) break true;
    } else false;
    var fixed_or_intrinsic: subgrid.ResolvedRows = .{ .len = tpl.rows.len };
    const rows = if (has_fr) rows: {
        fixed_or_intrinsic = try subgrid.resolveIndefiniteSingleFlexRowsWithMinimum(
            tpl.rows,tpl.row_gap,measurements[0..n],tpl.min_content_block,
        );
        break :rows fixed_or_intrinsic.tracks[0..fixed_or_intrinsic.len];
    } else rows: {
        if (tpl.rows.len > grid.max_tracks) return error.InvalidScene;
        for (tpl.rows, 0..) |track, k| {
            const amount = switch (track) {
                .fixed => |length| if (length == .px_64) length.px_64 else return error.InvalidScene,
                .auto => 0,
                .auto_above => |size| size,
                else => return error.InvalidScene,
            };
            fixed_or_intrinsic.tracks[k] = .{ .fixed = .{ .px_64 = amount } };
        }
        for (measurements[0..n]) |contribution| {
            for (tpl.rows[contribution.start..][0..contribution.span]) |track| if (track != .fixed) {
                if (contribution.span != 1) return error.InvalidScene;
                const size = &fixed_or_intrinsic.tracks[contribution.start].fixed.px_64;
                size.* = @max(size.*, contribution.maximum.?);
            };
        }
        break :rows fixed_or_intrinsic.tracks[0..fixed_or_intrinsic.len];
    };
    const axes: grid.Options = .{
        .columns = inline_axis,
        .rows = .{ .tracks = rows, .gap = .{ .px_64 = tpl.row_gap } },
    };
    var local: [max_nodes]grid.Placed = undefined;
    const extent = if (n == 0) empty: {
        var y_slots: [grid.max_tracks]grid.Slice = undefined;
        break :empty grid.Extent{ .width = inline_extent, .height = try grid.sizeTracks(axes.rows, &y_slots) };
    } else try grid.placeResolved(axes, selected, cells[0..n], local[0..n]);
    // When no supported flex track owns additional minimum block space,
    // the stage cannot infer which auto rows would stretch.
    if (extent.height < tpl.min_content_block) return error.UnsupportedStretch;
    for (children[0..n], measurements[0..n], local[0..n]) |child, measurement, slot| {
        if (slot.area.height < measurement.maximum.? or
            (nodes[child].content == .container and slot.area.height != measurement.maximum.?))
            return error.UnsupportedStretch;
        place[child] = slot.area;
        place[child].y = try add(place[child].y,tpl.block_start_padding);
    }
    return try add(try add(extent.height,tpl.block_start_padding),tpl.block_end_padding);
}

const px: u32 = 64;
const Fixed = struct {
    expected_width: u32,
    height: u32,
    fn measure(ctx: *const anyopaque, width: u32) ?u32 {
        const self: *const Fixed = @ptrCast(@alignCast(ctx));
        if (width != self.expected_width) return null;
        return self.height;
    }
    fn leaf(self: *const Fixed) @FieldType(Node, "content") {
        return .{ .leaf = .{ .ctx = self, .measure = measure } };
    }
};

test "recursive subgrid scene computes grandchildren at inherited line positions" {
    const columns = [_]grid.Track{
        .{ .fixed = .{ .px_64 = 41 * px } },
        .{ .fixed = .{ .px_64 = 73 * px + 16 } },
        .{ .flex = .{ .minimum = .{ .px_64 = 0 }, .factor = grid.scale } },
        .{ .fixed = .{ .px_64 = 29 * px } },
    };
    const row = [_]grid.Track{.auto};
    const alpha: Fixed = .{ .expected_width = 73 * px + 16, .height = 25 * px };
    const beta: Fixed = .{ .expected_width = 191 * px + 16, .height = 10 * px };
    const nodes = [_]Node{
        .{ .parent = null, .content = .{ .container = .{ .columns = .{ .independent = &columns }, .rows = &row, .column_gap = 8 * px + 32 } } },
        .{ .parent = 0, .placement = .{ .column_start = 1, .column_span = 2 }, .content = .{ .container = .{ .columns = .subgrid, .rows = &row } } },
        .{ .parent = 1, .placement = .{ .column_start = 0, .column_span = 2 }, .content = .{ .container = .{ .columns = .subgrid, .rows = &row } } },
        .{ .parent = 2, .placement = .{ .column_start = 0 }, .content = alpha.leaf() },
        .{ .parent = 2, .placement = .{ .column_start = 1 }, .content = beta.leaf() },
    };
    var rects: [nodes.len]grid.Rect = undefined;
    try std.testing.expectEqualDeep(grid.Extent{ .width = 360 * px, .height = 25 * px }, try format(&nodes, 360 * px, &rects));
    try std.testing.expectEqualDeep([nodes.len]grid.Rect{
        .{ .x = 0, .y = 0, .width = 360 * px, .height = 25 * px },
        .{ .x = 49 * px + 32, .y = 0, .width = 273 * px, .height = 25 * px },
        .{ .x = 49 * px + 32, .y = 0, .width = 273 * px, .height = 25 * px },
        .{ .x = 49 * px + 32, .y = 0, .width = 73 * px + 16, .height = 25 * px },
        .{ .x = 131 * px + 16, .y = 0, .width = 191 * px + 16, .height = 25 * px },
    }, rects);
    const before = rects;
    try std.testing.expectError(error.MissingContribution, format(&nodes, 350 * px, &rects));
    try std.testing.expectEqualDeep(before, rects);
}

test "parent row measurement comes from actual nested subgrid and the bound is not a forced height" {
    const columns = [_]grid.Track{
        .{.fixed=.{.px_64=288*px}}, .{.fixed=.{.px_64=40*px}},
        .{.flex=.{.minimum=.{.px_64=0},.factor=grid.scale}}, .{.fixed=.{.px_64=40*px}},
    };
    const root_rows = [_]grid.Track{
        .{.flex=.{.minimum=.{.px_64=0},.factor=grid.scale,.minimum_is_auto=true}},
        .{.fixed=.{.px_64=px}},.auto,.{.fixed=.{.px_64=px}},.auto,
    };
    const local_rows = [_]grid.Track{.auto};
    const main: Fixed = .{ .expected_width=912*px,.height=2034*px };
    const footer: Fixed = .{ .expected_width=912*px,.height=170*px };
    const badges: Fixed = .{ .expected_width=912*px,.height=284*px };
    var nodes = [_]Node{
        .{.parent=null,.content=.{.container=.{.columns=.{.independent=&columns},.rows=&root_rows,.min_content_block=743*px,.block_start_padding=57*px}}},
        .{.parent=0,.placement=.{.column_start=2,.row_start=0},.content=.{.container=.{.columns=.subgrid,.rows=&local_rows}}},
        .{.parent=1,.placement=.{.column_start=0,.row_start=0},.content=main.leaf()},
        .{.parent=0,.placement=.{.column_start=2,.row_start=2},.content=badges.leaf()},
        .{.parent=0,.placement=.{.column_start=2,.row_start=4},.content=footer.leaf()},
    };
    var rects:[nodes.len]grid.Rect = undefined;
    const extent=try format(&nodes,1280*px,&rects);
    try std.testing.expectEqual(@as(u32,2547*px),extent.height);
    try std.testing.expectEqualDeep(grid.Rect{.x=328*px,.y=57*px,.width=912*px,.height=2034*px},rects[2]);
    try std.testing.expectEqualDeep(grid.Rect{.x=328*px,.y=2092*px,.width=912*px,.height=284*px},rects[3]);
    try std.testing.expectEqualDeep(grid.Rect{.x=328*px,.y=2377*px,.width=912*px,.height=170*px},rects[4]);
    const before=rects;
    // A larger parent floor requires real remeasurement/placement of the
    // nested stretching container, not stretching its published rectangle.
    nodes[0].content.container.min_content_block=2550*px;
    try std.testing.expectError(error.UnsupportedStretch,format(&nodes,1280*px,&rects));
    try std.testing.expectEqualDeep(before,rects);
}
