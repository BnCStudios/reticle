const std = @import("std");
const layout = @import("layout_v2");
const suite_layout_flow = @import("suite_layout_flow.zig");
const runner = @import("runner.zig");

const makeMeasurer = suite_layout_flow.makeMeasurer;
const expectApprox = runner.expectApprox;
const expect = runner.expect;

pub fn testFlexGrowShrinkWrapAndAlignment(allocator: std.mem.Allocator) !void {
    const fb = makeMeasurer();
    var tree = layout.LayoutTree.init(allocator, 600, 400);
    defer tree.deinit();

    const root = try tree.addNode(.document, .{ .width = .{ .px = 600 } });
    const row = try tree.addNode(.element, .{
        .display = .flex,
        .width = .{ .px = 320 },
        .height = .{ .px = 100 },
        .column_gap = 20,
        .align_items = .center,
    });
    const item1 = try tree.addNode(.element, .{ .flex_grow = 1, .flex_basis = .{ .px = 0 }, .height = .{ .px = 40 } });
    const item2 = try tree.addNode(.element, .{ .flex_grow = 2, .flex_basis = .{ .px = 0 }, .height = .{ .px = 60 } });
    try tree.appendChild(row, item1);
    try tree.appendChild(row, item2);
    try tree.appendChild(root, row);

    const wrap_row = try tree.addNode(.element, .{
        .display = .flex,
        .flex_wrap = .wrap,
        .width = .{ .px = 260 },
        .row_gap = 10,
    });
    const w1 = try tree.addNode(.element, .{ .width = .{ .px = 120 }, .height = .{ .px = 30 } });
    const w2 = try tree.addNode(.element, .{ .width = .{ .px = 120 }, .height = .{ .px = 30 } });
    const w3 = try tree.addNode(.element, .{ .width = .{ .px = 120 }, .height = .{ .px = 30 } });
    try tree.appendChild(wrap_row, w1);
    try tree.appendChild(wrap_row, w2);
    try tree.appendChild(wrap_row, w3);
    try tree.appendChild(root, wrap_row);

    try layout.layoutTree(&tree, fb.measurer());

    try expectApprox(100.0, tree.nodes.items[item1].geom.border.w, 0.5);
    try expectApprox(200.0, tree.nodes.items[item2].geom.border.w, 0.5);
    try expectApprox(30.0, tree.nodes.items[item1].geom.border.y, 0.5);
    try expectApprox(20.0, tree.nodes.items[item2].geom.border.y, 0.5);
    try expect(tree.nodes.items[w3].geom.border.y >= tree.nodes.items[w1].geom.border.bottom() + 9.0);
}

pub fn testGridTracksAndAutoPlacement(allocator: std.mem.Allocator) !void {
    const fb = makeMeasurer();
    var tree = layout.LayoutTree.init(allocator, 600, 400);
    defer tree.deinit();

    const cols = try layout.parseTrackList(allocator, "100px 1fr 2fr");
    defer allocator.free(cols);

    const root = try tree.addNode(.document, .{ .width = .{ .px = 600 } });
    const grid = try tree.addNode(.element, .{
        .display = .grid,
        .width = .{ .px = 420 },
        .column_gap = 10,
        .row_gap = 10,
        .grid_template_columns = cols,
    });
    const c1 = try tree.addNode(.element, .{ .height = .{ .px = 40 } });
    const c2 = try tree.addNode(.element, .{ .height = .{ .px = 40 } });
    const c3 = try tree.addNode(.element, .{ .height = .{ .px = 40 } });
    const c4 = try tree.addNode(.element, .{ .height = .{ .px = 40 } });
    try tree.appendChild(grid, c1);
    try tree.appendChild(grid, c2);
    try tree.appendChild(grid, c3);
    try tree.appendChild(grid, c4);
    try tree.appendChild(root, grid);

    try layout.layoutTree(&tree, fb.measurer());

    try expectApprox(100.0, tree.nodes.items[c1].geom.border.w, 0.5);
    try expectApprox(100.0, tree.nodes.items[c2].geom.border.w, 0.5);
    try expectApprox(200.0, tree.nodes.items[c3].geom.border.w, 0.5);
    try expectApprox(tree.nodes.items[c1].geom.border.x, tree.nodes.items[c4].geom.border.x, 0.5);
    try expectApprox(50.0, tree.nodes.items[c4].geom.border.y, 0.5);
}

pub fn testMinMaxClampingAndJustifySpaceBetween(allocator: std.mem.Allocator) !void {
    const fb = makeMeasurer();
    var tree = layout.LayoutTree.init(allocator, 500, 400);
    defer tree.deinit();

    const root = try tree.addNode(.document, .{ .width = .{ .px = 500 } });
    const clamped = try tree.addNode(.element, .{
        .width = .{ .px = 450 },
        .max_width = .{ .px = 300 },
        .height = .{ .px = 20 },
        .min_height = .{ .px = 60 },
    });
    const bar = try tree.addNode(.element, .{
        .display = .flex,
        .width = .{ .px = 300 },
        .height = .{ .px = 40 },
        .justify_content = .space_between,
    });
    const left_item = try tree.addNode(.element, .{ .width = .{ .px = 50 }, .height = .{ .px = 40 } });
    const right_item = try tree.addNode(.element, .{ .width = .{ .px = 50 }, .height = .{ .px = 40 } });
    try tree.appendChild(bar, left_item);
    try tree.appendChild(bar, right_item);
    try tree.appendChild(root, clamped);
    try tree.appendChild(root, bar);

    try layout.layoutTree(&tree, fb.measurer());

    try expectApprox(300.0, tree.nodes.items[clamped].geom.border.w, 0.01);
    try expectApprox(60.0, tree.nodes.items[clamped].geom.border.h, 0.01);
    try expectApprox(0.0, tree.nodes.items[left_item].geom.border.x, 0.5);
    try expectApprox(250.0, tree.nodes.items[right_item].geom.border.x, 0.5);
}

pub fn testFlexColumnOrderAndShrink(allocator: std.mem.Allocator) !void {
    const fb = makeMeasurer();
    var tree = layout.LayoutTree.init(allocator, 400, 400);
    defer tree.deinit();

    const root = try tree.addNode(.document, .{ .width = .{ .px = 400 } });
    const col = try tree.addNode(.element, .{
        .display = .flex,
        .flex_direction = .column,
        .width = .{ .px = 200 },
        .row_gap = 10,
    });
    const second_visual = try tree.addNode(.element, .{ .height = .{ .px = 40 }, .order = 2 });
    const first_visual = try tree.addNode(.element, .{ .height = .{ .px = 30 }, .order = 1 });
    try tree.appendChild(col, second_visual);
    try tree.appendChild(col, first_visual);
    try tree.appendChild(root, col);

    const shrink_row = try tree.addNode(.element, .{
        .display = .flex,
        .width = .{ .px = 200 },
        .height = .{ .px = 40 },
    });
    const s1 = try tree.addNode(.element, .{ .width = .{ .px = 150 }, .height = .{ .px = 40 }, .flex_shrink = 1.0 });
    const s2 = try tree.addNode(.element, .{ .width = .{ .px = 150 }, .height = .{ .px = 40 }, .flex_shrink = 1.0 });
    try tree.appendChild(shrink_row, s1);
    try tree.appendChild(shrink_row, s2);
    try tree.appendChild(root, shrink_row);

    try layout.layoutTree(&tree, fb.measurer());

    try expectApprox(0.0, tree.nodes.items[first_visual].geom.border.y, 0.5);
    try expectApprox(40.0, tree.nodes.items[second_visual].geom.border.y, 0.5);
    try expectApprox(100.0, tree.nodes.items[s1].geom.border.w, 0.5);
    try expectApprox(100.0, tree.nodes.items[s2].geom.border.w, 0.5);
}

pub fn testGridRepeatAndColumnSpan(allocator: std.mem.Allocator) !void {
    const fb = makeMeasurer();
    var tree = layout.LayoutTree.init(allocator, 500, 400);
    defer tree.deinit();

    const cols = try layout.parseTrackList(allocator, "repeat(3, 1fr)");
    defer allocator.free(cols);

    const root = try tree.addNode(.document, .{ .width = .{ .px = 500 } });
    const grid = try tree.addNode(.element, .{
        .display = .grid,
        .width = .{ .px = 320 },
        .column_gap = 10,
        .row_gap = 10,
        .grid_template_columns = cols,
    });
    const header = try tree.addNode(.element, .{ .height = .{ .px = 30 }, .grid_column_span = 2 });
    const side = try tree.addNode(.element, .{ .height = .{ .px = 30 } });
    try tree.appendChild(grid, header);
    try tree.appendChild(grid, side);
    try tree.appendChild(root, grid);

    try layout.layoutTree(&tree, fb.measurer());

    try expectApprox(210.0, tree.nodes.items[header].geom.border.w, 0.5);
    try expectApprox(100.0, tree.nodes.items[side].geom.border.w, 0.5);
    try expectApprox(220.0, tree.nodes.items[side].geom.border.x, 0.5);
}

pub fn testAspectRatioAndFlexBasisPercent(allocator: std.mem.Allocator) !void {
    const fb = makeMeasurer();
    var tree = layout.LayoutTree.init(allocator, 500, 400);
    defer tree.deinit();

    const root = try tree.addNode(.document, .{ .width = .{ .px = 500 } });
    const card = try tree.addNode(.element, .{
        .width = .{ .px = 200 },
        .aspect_ratio = 2.0,
    });
    const row = try tree.addNode(.element, .{
        .display = .flex,
        .width = .{ .px = 400 },
        .height = .{ .px = 50 },
    });
    const half = try tree.addNode(.element, .{
        .flex_basis = .{ .pct = 50.0 },
        .height = .{ .px = 50 },
    });
    try tree.appendChild(row, half);
    try tree.appendChild(root, card);
    try tree.appendChild(root, row);

    try layout.layoutTree(&tree, fb.measurer());

    try expectApprox(200.0, tree.nodes.items[card].geom.border.w, 0.5);
    try expectApprox(100.0, tree.nodes.items[card].geom.border.h, 0.5);
    try expectApprox(200.0, tree.nodes.items[half].geom.border.w, 0.5);
}

pub fn testGridAutoFitAutoFillMinmax(allocator: std.mem.Allocator) !void {
    const fm = layout.FallbackMeasurer{};
    var tree = layout.LayoutTree.init(allocator, 800, 600);
    defer tree.deinit();

    const root = try tree.addNode(.document, .{ .width = .{ .px = 460 } });
    const g_fill = try tree.addNode(.element, .{
        .display = .grid,
        .width = .{ .px = 460 },
        .column_gap = 20,
        .row_gap = 10,
        .grid_template_columns_spec = "repeat(auto-fill, minmax(100px, 1fr))",
    });
    const fill_a = try tree.addNode(.element, .{ .height = .{ .px = 30 } });
    const fill_b = try tree.addNode(.element, .{ .height = .{ .px = 30 } });
    try tree.appendChild(g_fill, fill_a);
    try tree.appendChild(g_fill, fill_b);

    const g_fit = try tree.addNode(.element, .{
        .display = .grid,
        .width = .{ .px = 460 },
        .column_gap = 20,
        .grid_template_columns_spec = "repeat(auto-fit, minmax(100px, 1fr))",
    });
    const fit_a = try tree.addNode(.element, .{ .height = .{ .px = 30 } });
    const fit_b = try tree.addNode(.element, .{ .height = .{ .px = 30 } });
    try tree.appendChild(g_fit, fit_a);
    try tree.appendChild(g_fit, fit_b);

    const g_align = try tree.addNode(.element, .{
        .display = .grid,
        .width = .{ .px = 400 },
        .column_gap = 10,
        .row_gap = 10,
        .align_items = .baseline,
        .grid_template_columns_spec = "min-content max-content minmax(80px, 1fr)",
    });
    const col0 = try tree.addNode(.element, .{ .padding = .{ .top = 20 }, .height = .{ .px = 20 } });
    const col0_txt = try tree.addText("hi world", .{ .font_size = 10 });
    try tree.appendChild(col0, col0_txt);
    const col1 = try tree.addNode(.element, .{ .height = .{ .px = 20 } });
    const col1_txt = try tree.addText("hello world", .{ .font_size = 10 });
    try tree.appendChild(col1, col1_txt);
    const col2 = try tree.addNode(.element, .{
        .width = .{ .px = 50 },
        .height = .{ .px = 20 },
        .justify_self = .flex_end,
        .align_self = .center,
    });
    try tree.appendChild(g_align, col0);
    try tree.appendChild(g_align, col1);
    try tree.appendChild(g_align, col2);

    try tree.appendChild(root, g_fill);
    try tree.appendChild(root, g_fit);
    try tree.appendChild(root, g_align);

    try layout.layoutTree(&tree, fm.measurer());

    // auto-fill keeps 4 tracks of 100px
    try expectApprox(100.0, tree.nodes.items[fill_a].geom.border.w, 0.5);
    try expectApprox(120.0, tree.nodes.items[fill_b].geom.border.x, 0.5);

    // auto-fit collapses 2 empty tracks -> 220px each, gap 20 -> x = 240
    try expectApprox(220.0, tree.nodes.items[fit_a].geom.border.w, 0.5);
    try expectApprox(240.0, tree.nodes.items[fit_b].geom.border.x, 0.5);

    // Intrinsic tracks + baseline + justify-self
    try expectApprox(30.0, tree.nodes.items[col0].geom.border.w, 0.5);
    try expectApprox(66.0, tree.nodes.items[col1].geom.border.w, 0.5);
    try expect(tree.nodes.items[col1].geom.border.y > tree.nodes.items[col0].geom.border.y);
    try expectApprox(350.0, tree.nodes.items[col2].geom.border.x, 0.5);

    // Invalid minmax(1fr, 100px) rejected
    try expect(std.meta.isError(layout.parseTrackList(allocator, "minmax(1fr, 100px)")));
}
