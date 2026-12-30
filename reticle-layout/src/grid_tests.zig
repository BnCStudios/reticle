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

/// Lays out empty items in a grid that is 100 px wide and compares their boxes, in units.
fn expectGrid(grid: layout.LayoutStyle, items: []const layout.LayoutStyle, expected: []const [4]f32) !void {
    const fb = makeFallback();
    var tree = layout.LayoutTree.init(std.testing.allocator, 100, 300);
    defer tree.deinit();
    const root = try tree.addNode(.document, grid);
    for (items) |style| try tree.appendChild(root, try tree.addNode(.element, style));
    try layout.layoutTree(&tree, fb.measurer());
    for (tree.nodes.items[root].children.items, expected) |id, want| {
        const b = tree.nodes.items[id].geom.border;
        try std.testing.expectEqual(want, [4]f32{ 64 * b.x, 64 * b.y, 64 * b.w, 64 * b.h });
    }
}

test "grid tracks share space in the units that Chrome uses" {
    const low: layout.LayoutStyle = .{ .height = .{ .px = 1 } };
    for ([_]struct { []const u8, layout.JustifyContent, []const f32, []const f32 }{
        .{ "repeat(3, 1fr)", .normal, &.{ 0, 2133, 4266 }, &.{ 2133, 2133, 2133 } },
        .{ "1fr 2fr 4fr", .normal, &.{ 0, 914, 2742 }, &.{ 914, 1828, 3658 } },
        .{ "3fr 1fr 1fr", .normal, &.{ 0, 3840, 5120 }, &.{ 3840, 1280, 1280 } },
        .{ "auto auto auto", .normal, &.{ 0, 2133, 4266 }, &.{ 2133, 2133, 2134 } },
        .{ "repeat(3, 15.640625px)", .space_between, &.{ 0, 2699, 5398 }, &.{ 1001, 1001, 1001 } },
        .{ "repeat(3, 15.640625px)", .space_evenly, &.{ 849, 2699, 4549 }, &.{ 1001, 1001, 1001 } },
    }) |case| {
        const tracks, const mode, const x, const w = case;
        try expectGrid(.{ .display = .grid, .justify_content = mode, .grid_template_columns_spec = tracks }, &.{ low, low, low }, &.{
            .{ x[0], 0, w[0], 64 }, .{ x[1], 0, w[1], 64 }, .{ x[2], 0, w[2], 64 },
        });
    }
}

test "grid makes tracks around the explicit ones, by column too, and fills gaps when dense" {
    const auto: layout.Grid = .{ .columns = .{ .tracks = &.{.{ .px = 40 }} }, .auto_columns = &.{.{ .px = 15 }}, .auto_rows = &.{.{ .px = 1 }} };
    try expectGrid(.{ .display = .grid, .grid = &auto }, &.{ .{ .grid_column_start = -4 }, .{ .grid_column_start = 3 } }, &.{
        .{ 0, 0, 960, 64 }, .{ 30 * 64 + 55 * 64, 0, 960, 64 },
    });
    const columns: layout.Grid = .{ .rows = .{ .tracks = &.{ .{ .px = 1 }, .{ .px = 1 } } }, .auto_columns = &.{ .{ .px = 20 }, .{ .px = 30 } } };
    try expectGrid(.{ .display = .grid, .grid = &columns, .grid_flow = .{ .by_column = true } }, &.{ .{}, .{}, .{} }, &.{
        .{ 0, 0, 1280, 64 }, .{ 0, 64, 1280, 64 }, .{ 1280, 0, 1920, 64 },
    });
    const three: layout.Grid = .{ .columns = .{ .tracks = &.{ .{ .px = 10 }, .{ .px = 10 }, .{ .px = 10 } } }, .auto_rows = &.{.{ .px = 1 }} };
    for ([_]bool{ false, true }) |dense| try expectGrid(.{ .display = .grid, .grid = &three, .grid_flow = .{ .dense = dense } }, &.{
        .{ .grid_column_span = 2 }, .{ .grid_column_span = 2 }, .{},
    }, &.{ .{ 0, 0, 1280, 64 }, .{ 0, 64, 1280, 64 }, .{ 1280, if (dense) 0 else 64, 640, 64 } });
}

test "grid items go to named lines and areas, and wide ones widen the tracks below them" {
    var named: layout.Grid = .{};
    const a = std.testing.allocator;
    try std.testing.expect(try layout.parseAreas(a, "\"head head\" \"nav main\"", &named));
    defer a.free(named.areas);
    named.columns = try layout.parseTemplate(a, "20px [middle] 1fr [end]", .{});
    defer named.columns.deinit(a);
    named.auto_rows = &.{.{ .px = 1 }};
    const at = struct {
        const main: layout.GridLineNames = .{ .column_start = "main", .column_end = "main", .row_start = "main", .row_end = "main" };
        const head: layout.GridLineNames = .{ .column_start = "head", .column_end = "head", .row_start = "head", .row_end = "head" };
        const lines: layout.GridLineNames = .{ .column_start = "middle", .column_end = "end" };
    };
    try expectGrid(.{ .display = .grid, .grid = &named }, &.{
        .{ .grid_line_names = &at.main }, .{ .grid_line_names = &at.head }, .{ .grid_line_names = &at.lines, .grid_row_start = 3 },
    }, &.{ .{ 1280, 64, 5120, 64 }, .{ 0, 0, 6400, 64 }, .{ 1280, 128, 5120, 64 } });
    try std.testing.expect(!try layout.parseAreas(a, "\"a b\" \"b a\"", &named));
    try std.testing.expect(!try layout.parseAreas(a, "\"a . a\"", &named));

    // An empty item keeps the first column empty, so that the second one takes all 90 px.
    try expectGrid(.{ .display = .grid, .grid_template_columns_spec = "auto auto 1fr" }, &.{
        .{ .grid_column_span = 2, .width = .{ .px = 90 }, .height = .{ .px = 1 } }, .{ .height = .{ .px = 1 } }, .{ .height = .{ .px = 1 } },
    }, &.{ .{ 0, 0, 5760, 64 }, .{ 5760, 0, 640, 64 }, .{ 0, 64, 0, 64 } });
}

test "a grid without items in flow has no implicit tracks" {
    const auto: layout.Grid = .{ .columns = .{ .tracks = &.{.{ .px = 40 }} }, .auto_rows = &.{.{ .px = 40 }} };
    var tree = layout.LayoutTree.init(std.testing.allocator, 100, 300);
    defer tree.deinit();
    const root = try tree.addNode(.document, .{});
    const grid = try tree.addNode(.element, .{ .display = .grid, .grid = &auto });
    try tree.appendChild(root, grid);
    try tree.appendChild(grid, try tree.addNode(.element, .{ .position = .absolute, .width = .{ .px = 5 }, .height = .{ .px = 5 } }));
    const fb = makeFallback();
    try layout.layoutTree(&tree, fb.measurer());
    try std.testing.expectEqual(0, tree.nodes.items[grid].geom.border.h);
}

test "names in repeat(auto-fill) appear with each repetition" {
    const a = std.testing.allocator;
    var named: layout.Grid = .{ .auto_rows = &.{.{ .px = 1 }}, .auto_columns = &.{.{ .px = 7 }} };
    named.columns = try layout.parseTemplate(a, "[x slot] 10px repeat(auto-fill, [slot] 20px [mid] 10px [slot]) [slot y] 5px [slot]", .{});
    defer named.columns.deinit(a);
    for ([_]struct { []const u8, i16, f32 }{
        .{ "slot", 1, 0 }, .{ "slot", 2, 10 }, .{ "slot", 3, 40 }, .{ "slot", 4, 70 },  .{ "slot", 5, 75 },  .{ "slot", 6, 82 },
        .{ "mid", 2, 60 }, .{ "mid", -1, 60 }, .{ "mid", -2, 30 }, .{ "slot", -2, 70 }, .{ "slot", -4, 10 }, .{ "y", 1, 70 },
    }) |case| {
        const name, const number, const x = case;
        errdefer std.debug.print("{s} {d}\n", .{ name, number });
        const names: layout.GridLineNames = .{ .column_start = name };
        // The width of the item is that of its track.
        const w: f32 = if (x == 70) 5 else if (x >= 75) 7 else if (x == 10 or x == 40) 20 else 10;
        try expectGrid(.{ .display = .grid, .grid = &named }, &.{.{ .grid_line_names = &names, .grid_column_start = number }}, &.{.{ 64 * x, 0, 64 * w, 64 }});
    }
}

test "items of a large grid do not share cells" {
    const thousand: layout.Grid = .{ .columns = .{ .tracks = &@as([1000]layout.TrackSize, @splat(.{ .px = 1 })) }, .auto_rows = &.{.{ .px = 1 }} };
    const Case = struct { count: usize, dense: bool = false, column: i16 = 1, span: [2]u16 };
    for ([_]Case{
        .{ .count = 264, .span = .{ 1, 1 } },
        .{ .count = 264, .span = .{ 1, 1 }, .dense = true },
        // These reach past the rows whose cells are remembered.
        .{ .count = 12, .span = .{ 1000, 999 } },
        .{ .count = 12, .span = .{ 999, 1000 }, .dense = true, .column = 0 },
    }) |case| {
        var tree = layout.LayoutTree.init(std.testing.allocator, 1000, 300);
        defer tree.deinit();
        const root = try tree.addNode(.document, .{ .display = .grid, .grid = &thousand, .grid_flow = .{ .dense = case.dense } });
        for (0..case.count) |i| try tree.appendChild(root, try tree.addNode(.element, .{ .grid_column_start = case.column, .grid_row_span = case.span[i % 2] }));
        const fb = makeFallback();
        try layout.layoutTree(&tree, fb.measurer());
        const items = tree.nodes.items[root].children.items;
        for (items, 0..) |id, i| for (items[0..i]) |other| {
            const p = tree.nodes.items[id].geom.border;
            const q = tree.nodes.items[other].geom.border;
            const apart = p.x >= q.x + q.w or q.x >= p.x + p.w or p.y >= q.y + q.h or q.y >= p.y + p.h;
            try std.testing.expect(apart);
        };
    }
}

test "automatic repetitions distinguish a limit from a minimum and intrinsic room" {
    const a = std.testing.allocator;
    const template = try layout.parseTemplate(a, "repeat(auto-fill, 100px)", .{});
    defer template.deinit(a);
    try std.testing.expectEqual(2, template.repeats(.{ .most = 250 }, 0));
    try std.testing.expectEqual(3, template.repeats(.{ .least = 250 }, 0));
    try std.testing.expectEqual(1, template.repeats(.{}, 0));
}

test "implicit tracks are bounded on both axes" {
    for ([_]bool{ false, true }) |turned| {
        var tree = layout.LayoutTree.init(std.testing.allocator, 300, 300);
        defer tree.deinit();
        const root = try tree.addNode(.document, .{ .display = .grid, .grid_flow = .{ .by_column = turned } });
        for (0..70) |_| try tree.appendChild(root, try tree.addNode(.element, .{
            .grid_row_span = if (turned) 1 else 1000,
            .grid_column_span = if (turned) 1000 else 1,
        }));
        const fb = makeFallback();
        try layout.layoutTree(&tree, fb.measurer());
        const last = tree.nodes.items[70].geom.border;
        try std.testing.expectEqual(tree.nodes.items[69].geom.border, last);
    }
}

test "rounding a grid item's margins cannot invert its baseline limits" {
    const baseline = @import("baseline.zig");
    var tree = layout.LayoutTree.init(std.testing.allocator, 100, 100);
    defer tree.deinit();
    const item = try tree.addNode(.element, .{ .overflow_x = .hidden });
    tree.nodes.items[item].geom.has_baseline = true;
    tree.nodes.items[item].geom.baseline = 1;
    const extent: f32 = @as(f32, 0.5) - 0.3 - 0.2;
    try std.testing.expect(extent < 0);
    const line = baseline.ofItem(&tree, item, &.{}, .y, false, extent);
    try std.testing.expectEqual(0, line.ascent);
}
