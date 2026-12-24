const std = @import("std");
const block_tests = @import("block_tests.zig");
const layout = @import("root.zig");

const makeFallback = block_tests.makeFallback;

test "CSS grid repeat(), fr, px, spans, gaps, and table layout" {
    const allocator = std.testing.allocator;
    const fb = makeFallback();

    const cols = try layout.parseTrackList(allocator, "100px repeat(2, 1fr)");
    defer allocator.free(cols);
    try std.testing.expectEqual(@as(usize, 3), cols.len);

    var tree = layout.LayoutTree.init(allocator, 520, 600);
    defer tree.deinit();
    const root = try tree.addNode(.document, .{});

    // 520px - 2*10px gaps = 500px; col0=100px, col1=200px, col2=200px.
    const grid_node = try tree.addNode(.element, .{
        .display = .grid,
        .width = .{ .px = 520 },
        .grid_template_columns = cols,
        .column_gap = 10,
        .row_gap = 10,
    });
    const c1 = try tree.addNode(.element, .{ .height = .{ .px = 40 } });
    const c2 = try tree.addNode(.element, .{ .height = .{ .px = 50 }, .grid_column_span = 2 });
    try tree.appendChild(grid_node, c1);
    try tree.appendChild(grid_node, c2);

    // Table with 2 rows x 2 cols; row 1 cell 1 taller than cell 2.
    const tbl = try tree.addNode(.element, .{ .display = .table, .width = .{ .px = 400 } });
    const tr = try tree.addNode(.element, .{ .display = .table_row });
    const td1 = try tree.addNode(.element, .{ .display = .table_cell, .width = .{ .px = 120 }, .height = .{ .px = 60 } });
    const td2 = try tree.addNode(.element, .{ .display = .table_cell, .height = .{ .px = 20 } });
    try tree.appendChild(tr, td1);
    try tree.appendChild(tr, td2);
    try tree.appendChild(tbl, tr);

    try tree.appendChild(root, grid_node);
    try tree.appendChild(root, tbl);

    try layout.layoutTree(&tree, fb.measurer());

    try std.testing.expectApproxEqAbs(@as(f32, 100), tree.nodes.items[c1].geom.border.w, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 110), tree.nodes.items[c2].geom.border.x, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 410), tree.nodes.items[c2].geom.border.w, 0.01);

    try std.testing.expectApproxEqAbs(@as(f32, 120), tree.nodes.items[td1].geom.border.w, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 280), tree.nodes.items[td2].geom.border.w, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 60), tree.nodes.items[td2].geom.border.h, 0.01);
}

test "css grid grid-template-rows track sizing and explicit grid-row placement with spans" {
    const allocator = std.testing.allocator;
    const fb = makeFallback();

    var tree = layout.LayoutTree.init(allocator, 500, 600);
    defer tree.deinit();

    const doc = try tree.addNode(.document, .{});
    const col_tracks = try layout.parseTrackList(allocator, "100px 1fr");
    defer allocator.free(col_tracks);
    // Container height = 220, row_gap = 10 -> 2 gaps = 20, available = 200.
    // Row 0: 40px, Row 1: 25% of 220 = 55px, Row 2: 1fr -> 200 - 40 - 55 = 105px.
    const row_tracks = try layout.parseTrackList(allocator, "40px 25% 1fr");
    defer allocator.free(row_tracks);

    const grid = try tree.addNode(.element, .{
        .display = .grid,
        .width = .{ .px = 300 },
        .height = .{ .px = 220 },
        .column_gap = 10,
        .row_gap = 10,
        .grid_template_columns = col_tracks,
        .grid_template_rows = row_tracks,
    });

    // Explicit row+col: placed in col 0, row 1..2 (span 2) -> height stretches to 55 + 10 + 105 = 170px.
    const sidebar = try tree.addNode(.element, .{
        .grid_column_start = 1,
        .grid_row_start = 2,
        .grid_row_span = 2,
    });
    // Explicit row-only: placed in row 0, auto-picks col 0.
    const header = try tree.addNode(.element, .{
        .grid_row_start = 1,
        .grid_column_span = 2,
    });
    // Auto-placed item 1: row 0 is occupied by header, col 0 of row 1 is occupied by sidebar -> lands at (col 1, row 1).
    const main_top = try tree.addNode(.element, .{
        .height = .{ .px = 30 },
        .align_self = .center,
    });
    // Auto-placed item 2: lands at (col 1, row 2), height: auto stretches to 105px.
    const main_bottom = try tree.addNode(.element, .{});

    try tree.appendChild(doc, grid);
    try tree.appendChild(grid, sidebar);
    try tree.appendChild(grid, header);
    try tree.appendChild(grid, main_top);
    try tree.appendChild(grid, main_bottom);

    try layout.layoutTree(&tree, fb.measurer());

    // Header spans both cols in row 0: y=0, h=40, w=300.
    try std.testing.expectApproxEqAbs(@as(f32, 0), tree.nodes.items[header].geom.border.x, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 0), tree.nodes.items[header].geom.border.y, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 300), tree.nodes.items[header].geom.border.w, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 40), tree.nodes.items[header].geom.border.h, 0.01);

    // Sidebar in col 0, row 1..2: x=0, y=50 (40+10), w=100, h=170 (55+10+105).
    try std.testing.expectApproxEqAbs(@as(f32, 0), tree.nodes.items[sidebar].geom.border.x, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 50), tree.nodes.items[sidebar].geom.border.y, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 100), tree.nodes.items[sidebar].geom.border.w, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 170), tree.nodes.items[sidebar].geom.border.h, 0.01);

    // main_top in col 1 (x=110), row 1 (y=50, row_h=55), align-self: center -> y = 50 + (55-30)/2 = 62.5.
    try std.testing.expectApproxEqAbs(@as(f32, 110), tree.nodes.items[main_top].geom.border.x, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 62.5), tree.nodes.items[main_top].geom.border.y, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 190), tree.nodes.items[main_top].geom.border.w, 0.01);

    // main_bottom in col 1 (x=110), row 2 (y=115 = 50+55+10), stretches to 105px.
    try std.testing.expectApproxEqAbs(@as(f32, 110), tree.nodes.items[main_bottom].geom.border.x, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 115), tree.nodes.items[main_bottom].geom.border.y, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 105), tree.nodes.items[main_bottom].geom.border.h, 0.01);
}

test "hardening: grid implicit col expansion, fr freeze, pct height, scroll preservation, and image non-stretch" {
    const allocator = std.testing.allocator;
    const fb = makeFallback();

    // Findings #6, #7, #8, #9, #10 combined in targeted grids.
    var tree = layout.LayoutTree.init(allocator, 500, 600);
    defer tree.deinit();
    const doc = try tree.addNode(.document, .{});

    // 1. Finding #6: Phase 2 row-only placement extends implicit column instead of overlapping col 0.
    const col2 = try layout.parseTrackList(allocator, "100px 100px");
    defer allocator.free(col2);
    const g_p2 = try tree.addNode(.element, .{
        .display = .grid,
        .width = .{ .px = 300 },
        .grid_template_columns = col2,
    });
    const occ1 = try tree.addNode(.element, .{ .grid_row_start = 1, .grid_column_start = 1, .height = .{ .px = 20 } });
    const occ2 = try tree.addNode(.element, .{ .grid_row_start = 1, .grid_column_start = 2, .height = .{ .px = 20 } });
    const row_only = try tree.addNode(.element, .{ .grid_row_start = 1, .height = .{ .px = 20 } });
    try tree.appendChild(doc, g_p2);
    try tree.appendChild(g_p2, occ1);
    try tree.appendChild(g_p2, occ2);
    try tree.appendChild(g_p2, row_only);

    // 2. Finding #7: Definite-height fr row freeze when intrinsic min exceeds share (200px total, 1fr 1fr, row0 min 120 -> 120 + 80).
    const rows_fr = try layout.parseTrackList(allocator, "1fr 1fr");
    defer allocator.free(rows_fr);
    const col1 = try layout.parseTrackList(allocator, "200px");
    defer allocator.free(col1);
    const g_fr = try tree.addNode(.element, .{
        .display = .grid,
        .width = .{ .px = 200 },
        .height = .{ .px = 200 },
        .grid_template_columns = col1,
        .grid_template_rows = rows_fr,
    });
    const fr_tall = try tree.addNode(.element, .{ .height = .{ .px = 120 } });
    const fr_short = try tree.addNode(.element, .{});
    try tree.appendChild(doc, g_fr);
    try tree.appendChild(g_fr, fr_tall);
    try tree.appendChild(g_fr, fr_short);

    // 3. Findings #8, #9, #10: percentage height against span_h, scroll preservation, and image non-stretch.
    const rows_fixed = try layout.parseTrackList(allocator, "100px 200px");
    defer allocator.free(rows_fixed);
    const cols_3 = try layout.parseTrackList(allocator, "100px 100px 100px");
    defer allocator.free(cols_3);
    const g_cells = try tree.addNode(.element, .{
        .display = .grid,
        .width = .{ .px = 300 },
        .height = .{ .px = 300 },
        .grid_template_columns = cols_3,
        .grid_template_rows = rows_fixed,
    });
    // Row 0 (100px): height: 50% -> 50px (NOT 50% of 300 = 150px).
    const pct_item = try tree.addNode(.element, .{
        .grid_row_start = 1,
        .grid_column_start = 1,
        .height = .{ .pct = 50 },
    });
    // Row 0 (100px): scrollable height: auto grid item with 240px child.
    const scroll_cell = try tree.addNode(.element, .{
        .grid_row_start = 1,
        .grid_column_start = 2,
        .overflow_y = .scroll,
    });
    const scroll_inner = try tree.addNode(.element, .{ .width = .{ .px = 100 }, .height = .{ .px = 240 } });
    try tree.appendChild(scroll_cell, scroll_inner);
    // Row 1 (200px): image with intrinsic 200x100, width 100 -> stays 100x50 (not stretched to 200).
    const img_cell = try tree.addImage(99, 200, 100, .{
        .grid_row_start = 2,
        .grid_column_start = 1,
        .width = .{ .px = 100 },
    });

    try tree.appendChild(doc, g_cells);
    try tree.appendChild(g_cells, pct_item);
    try tree.appendChild(g_cells, scroll_cell);
    try tree.appendChild(g_cells, img_cell);

    try layout.layoutTree(&tree, fb.measurer());

    // Finding #6: row_only placed in implicit col 2 (x = 200), not overlapping col 0.
    try std.testing.expectApproxEqAbs(@as(f32, 200), tree.nodes.items[row_only].geom.border.x, 0.01);

    // Finding #7: fr_short gets 80px (y = g_fr.y + 120), total height = 200px.
    try std.testing.expectApproxEqAbs(tree.nodes.items[g_fr].geom.border.y + 120.0, tree.nodes.items[fr_short].geom.border.y, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 80), tree.nodes.items[fr_short].geom.border.h, 0.01);

    // Finding #8: pct_item resolves 50% against row 0 (100px) -> 50px.
    try std.testing.expectApproxEqAbs(@as(f32, 50), tree.nodes.items[pct_item].geom.border.h, 0.01);

    // Finding #9: scroll_cell stretched/shrunk to 100px, scrollable to 60px, and relayout preserves scroll_y == 60.
    try std.testing.expectApproxEqAbs(@as(f32, 100), tree.nodes.items[scroll_cell].geom.border.h, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 240), tree.nodes.items[scroll_cell].geom.scroll_size.h, 0.01);
    try std.testing.expect(layout.scrollBy(&tree, scroll_cell, 0, 60));
    try std.testing.expectApproxEqAbs(@as(f32, 60), tree.nodes.items[scroll_cell].scroll_y, 0.01);
    try layout.layoutTree(&tree, fb.measurer());
    try std.testing.expectApproxEqAbs(@as(f32, 60), tree.nodes.items[scroll_cell].scroll_y, 0.01);

    // Finding #10: image in grid cell keeps intrinsic aspect ratio 100x50 instead of stretching to 200px.
    try std.testing.expectApproxEqAbs(@as(f32, 100), tree.nodes.items[img_cell].geom.border.w, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 50), tree.nodes.items[img_cell].geom.border.h, 0.01);
}
