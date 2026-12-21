//! WPT-style Layout Geometry conformance suite (BFC/IFC, margin collapse, flex, grid, tables, floats, sticky, aspect-ratio).

const std = @import("std");
const layout = @import("layout_v2");
const runner = @import("runner.zig");

const TestCase = runner.TestCase;
const expect = runner.expect;
const expectEq = runner.expectEq;
const expectApprox = runner.expectApprox;

fn makeMeasurer() layout.FallbackMeasurer {
    return .{ .advance_ratio = 0.5 };
}

fn testBlockBoxSizingAndClamping(allocator: std.mem.Allocator) !void {
    const fb = makeMeasurer();
    var tree = layout.LayoutTree.init(allocator, 800, 600);
    defer tree.deinit();

    const root = try tree.addNode(.document, .{ .width = .{ .px = 800 } });
    const cbox = try tree.addNode(.element, .{
        .box_sizing = .content_box,
        .width = .{ .px = 200 },
        .height = .{ .px = 100 },
        .padding = layout.Edges.all(10),
        .border = layout.Edges.all(5),
    });
    const bbox = try tree.addNode(.element, .{
        .box_sizing = .border_box,
        .width = .{ .px = 200 },
        .height = .{ .px = 100 },
        .padding = layout.Edges.all(10),
        .border = layout.Edges.all(5),
    });
    try tree.appendChild(root, cbox);
    try tree.appendChild(root, bbox);

    try layout.layoutTree(&tree, fb.measurer());

    try expectApprox(230.0, tree.nodes.items[cbox].geom.border.w, 0.01);
    try expectApprox(130.0, tree.nodes.items[cbox].geom.border.h, 0.01);
    try expectApprox(200.0, tree.nodes.items[bbox].geom.border.w, 0.01);
    try expectApprox(170.0, tree.nodes.items[bbox].geom.content.w, 0.01);
}

fn testMarginCollapse(allocator: std.mem.Allocator) !void {
    const fb = makeMeasurer();
    var tree = layout.LayoutTree.init(allocator, 400, 400);
    defer tree.deinit();

    const root = try tree.addNode(.document, .{});
    const a = try tree.addNode(.element, .{ .height = .{ .px = 40 }, .margin = .{ .bottom = 25 } });
    const b = try tree.addNode(.element, .{ .height = .{ .px = 40 }, .margin = .{ .top = 15, .bottom = 20 } });
    const c = try tree.addNode(.element, .{ .height = .{ .px = 40 }, .margin = .{ .top = -10 } });
    try tree.appendChild(root, a);
    try tree.appendChild(root, b);
    try tree.appendChild(root, c);

    try layout.layoutTree(&tree, fb.measurer());

    const gap_ab = tree.nodes.items[b].geom.border.y - tree.nodes.items[a].geom.border.bottom();
    const gap_bc = tree.nodes.items[c].geom.border.y - tree.nodes.items[b].geom.border.bottom();
    try expectApprox(25.0, gap_ab, 0.01);
    try expectApprox(10.0, gap_bc, 0.01);
}

fn testFlexGrowShrinkWrapAndAlignment(allocator: std.mem.Allocator) !void {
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

fn testGridTracksAndAutoPlacement(allocator: std.mem.Allocator) !void {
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

fn testPositioningAndZIndexHitTest(allocator: std.mem.Allocator) !void {
    const fb = makeMeasurer();
    var tree = layout.LayoutTree.init(allocator, 400, 300);
    defer tree.deinit();

    const root = try tree.addNode(.document, .{ .width = .{ .px = 400 }, .height = .{ .px = 300 } });
    const container = try tree.addNode(.element, .{
        .position = .relative,
        .width = .{ .px = 200 },
        .height = .{ .px = 200 },
    });
    const low = try tree.addNode(.element, .{
        .position = .absolute,
        .left = .{ .px = 20 },
        .top = .{ .px = 20 },
        .width = .{ .px = 100 },
        .height = .{ .px = 100 },
        .z_index = 1,
        .background_color = .{ .r = 220, .g = 38, .b = 38, .a = 255 },
    });
    const high = try tree.addNode(.element, .{
        .position = .absolute,
        .left = .{ .px = 40 },
        .top = .{ .px = 40 },
        .width = .{ .px = 100 },
        .height = .{ .px = 100 },
        .z_index = 10,
        .background_color = .{ .r = 37, .g = 99, .b = 235, .a = 255 },
    });
    const fixed_bar = try tree.addNode(.element, .{
        .position = .fixed,
        .left = .{ .px = 0 },
        .top = .{ .px = 0 },
        .width = .{ .px = 400 },
        .height = .{ .px = 16 },
        .z_index = 20,
        .background_color = .{ .r = 15, .g = 23, .b = 42, .a = 255 },
    });
    try tree.appendChild(container, high);
    try tree.appendChild(container, low);
    try tree.appendChild(root, container);
    try tree.appendChild(root, fixed_bar);

    try layout.layoutTree(&tree, fb.measurer());

    const hit_overlap = layout.hitTest(&tree, 60, 60) orelse return error.MissingHit;
    try expectEq(layout.NodeId, high, hit_overlap.node_id);

    const hit_bar = layout.hitTest(&tree, 200, 8) orelse return error.MissingHitBar;
    try expectEq(layout.NodeId, fixed_bar, hit_bar.node_id);
}

fn testOverflowScrollAndDisplayListClip(allocator: std.mem.Allocator) !void {
    const fb = makeMeasurer();
    var tree = layout.LayoutTree.init(allocator, 400, 300);
    defer tree.deinit();

    const root = try tree.addNode(.document, .{ .width = .{ .px = 400 } });
    const scroller = try tree.addNode(.element, .{
        .width = .{ .px = 200 },
        .height = .{ .px = 80 },
        .overflow_y = .scroll,
    });
    const tall = try tree.addNode(.element, .{ .height = .{ .px = 240 } });
    try tree.appendChild(scroller, tall);
    try tree.appendChild(root, scroller);

    try layout.layoutTree(&tree, fb.measurer());
    try expect(layout.scrollBy(&tree, scroller, 0, 50));
    try expectApprox(50.0, tree.nodes.items[scroller].scroll_y, 0.01);

    var dl = layout.DisplayList.init(allocator);
    defer dl.deinit();
    try layout.buildDisplayList(&tree, &dl);

    var saw_push_clip = false;
    for (dl.commands.items) |cmd| {
        if (cmd.kind == .push_clip) saw_push_clip = true;
    }
    try expect(saw_push_clip);
}

fn testMinMaxClampingAndJustifySpaceBetween(allocator: std.mem.Allocator) !void {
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

fn testFlexColumnOrderAndShrink(allocator: std.mem.Allocator) !void {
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

fn testGridRepeatAndColumnSpan(allocator: std.mem.Allocator) !void {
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

fn testDisplayNoneAndPointerEventsBypass(allocator: std.mem.Allocator) !void {
    const fb = makeMeasurer();
    var tree = layout.LayoutTree.init(allocator, 400, 300);
    defer tree.deinit();

    const root = try tree.addNode(.document, .{ .width = .{ .px = 400 }, .height = .{ .px = 300 } });
    const hidden = try tree.addNode(.element, .{
        .display = .none,
        .width = .{ .px = 200 },
        .height = .{ .px = 100 },
        .background_color = .{ .r = 220, .g = 38, .b = 38, .a = 255 },
    });
    const under = try tree.addNode(.element, .{
        .position = .absolute,
        .left = .{ .px = 0 },
        .top = .{ .px = 0 },
        .width = .{ .px = 120 },
        .height = .{ .px = 80 },
        .z_index = 1,
        .background_color = .{ .r = 37, .g = 99, .b = 235, .a = 255 },
    });
    const overlay = try tree.addNode(.element, .{
        .position = .absolute,
        .left = .{ .px = 0 },
        .top = .{ .px = 0 },
        .width = .{ .px = 120 },
        .height = .{ .px = 80 },
        .z_index = 10,
        .pointer_events = false,
        .background_color = .{ .r = 15, .g = 23, .b = 42, .a = 180 },
    });
    try tree.appendChild(root, hidden);
    try tree.appendChild(root, under);
    try tree.appendChild(root, overlay);

    try layout.layoutTree(&tree, fb.measurer());

    try expectApprox(0.0, tree.nodes.items[hidden].geom.border.w, 0.01);
    try expectApprox(0.0, tree.nodes.items[hidden].geom.border.h, 0.01);

    const hit = layout.hitTest(&tree, 50, 40) orelse return error.MissingHit;
    try expectEq(layout.NodeId, under, hit.node_id);
}

fn testCssTableSectionsColspanRowspan(allocator: std.mem.Allocator) !void {
    const fb = makeMeasurer();
    var tree = layout.LayoutTree.init(allocator, 600, 400);
    defer tree.deinit();

    const root = try tree.addNode(.document, .{ .width = .{ .px = 600 } });
    const tbl = try tree.addNode(.element, .{
        .display = .table,
        .width = .{ .px = 300 },
        .border_collapse = .collapse,
    });
    // Put tfoot before thead in DOM order to verify CSS table section visual reordering.
    const tfoot = try tree.addNode(.element, .{ .display = .table_footer_group });
    const frow = try tree.addNode(.element, .{ .display = .table_row });
    const fcell = try tree.addNode(.element, .{ .display = .table_cell, .colspan = 2, .height = .{ .px = 24 } });
    try tree.appendChild(frow, fcell);
    try tree.appendChild(tfoot, frow);

    const thead = try tree.addNode(.element, .{ .display = .table_header_group });
    const hrow = try tree.addNode(.element, .{ .display = .table_row });
    const h1 = try tree.addNode(.element, .{ .display = .table_cell, .width = .{ .px = 100 }, .height = .{ .px = 30 } });
    const h2 = try tree.addNode(.element, .{ .display = .table_cell, .width = .{ .px = 200 }, .height = .{ .px = 30 } });
    try tree.appendChild(hrow, h1);
    try tree.appendChild(hrow, h2);
    try tree.appendChild(thead, hrow);

    const tbody = try tree.addNode(.element, .{ .display = .table_row_group });
    const brow1 = try tree.addNode(.element, .{ .display = .table_row });
    const b1 = try tree.addNode(.element, .{ .display = .table_cell, .rowspan = 2, .height = .{ .px = 40 } });
    const b2 = try tree.addNode(.element, .{ .display = .table_cell, .height = .{ .px = 20 } });
    try tree.appendChild(brow1, b1);
    try tree.appendChild(brow1, b2);
    const brow2 = try tree.addNode(.element, .{ .display = .table_row });
    const b3 = try tree.addNode(.element, .{ .display = .table_cell, .height = .{ .px = 20 } });
    try tree.appendChild(brow2, b3);
    try tree.appendChild(tbody, brow1);
    try tree.appendChild(tbody, brow2);

    try tree.appendChild(tbl, tfoot);
    try tree.appendChild(tbl, thead);
    try tree.appendChild(tbl, tbody);
    try tree.appendChild(root, tbl);

    try layout.layoutTree(&tree, fb.measurer());

    // Header row sits above body; footer row sits below body and spans full 300px width.
    try expect(tree.nodes.items[h1].geom.border.y < tree.nodes.items[b1].geom.border.y);
    try expect(tree.nodes.items[b1].geom.border.y < tree.nodes.items[fcell].geom.border.y);
    try expectApprox(300.0, tree.nodes.items[fcell].geom.border.w, 1.0);
    // Rowspan cell spans both body rows (>= 40px) and b3 shifts into column 2.
    try expect(tree.nodes.items[b1].geom.border.h >= 39.5);
    try expect(tree.nodes.items[b3].geom.border.x > tree.nodes.items[b1].geom.border.x);
}

fn testCssFloatsAndBfcClearance(allocator: std.mem.Allocator) !void {
    const fb = makeMeasurer();
    var tree = layout.LayoutTree.init(allocator, 400, 400);
    defer tree.deinit();

    const root = try tree.addNode(.document, .{ .width = .{ .px = 400 } });
    const fl_left = try tree.addNode(.element, .{
        .float = .left,
        .width = .{ .px = 100 },
        .height = .{ .px = 60 },
    });
    const fl_right = try tree.addNode(.element, .{
        .float = .right,
        .width = .{ .px = 80 },
        .height = .{ .px = 40 },
    });
    const cleared = try tree.addNode(.element, .{
        .clear = .both,
        .height = .{ .px = 30 },
    });
    try tree.appendChild(root, fl_left);
    try tree.appendChild(root, fl_right);
    try tree.appendChild(root, cleared);

    try layout.layoutTree(&tree, fb.measurer());

    try expectApprox(0.0, tree.nodes.items[fl_left].geom.border.x, 0.5);
    try expectApprox(320.0, tree.nodes.items[fl_right].geom.border.x, 0.5);
    // `clear: both` must be placed at or below the taller float (y >= 60).
    try expect(tree.nodes.items[cleared].geom.border.y >= 59.5);
}

fn testIfcInlineWrapAndInlineBlock(allocator: std.mem.Allocator) !void {
    const fb = makeMeasurer();
    var tree = layout.LayoutTree.init(allocator, 180, 300);
    defer tree.deinit();

    const root = try tree.addNode(.document, .{ .width = .{ .px = 180 } });
    const para = try tree.addNode(.element, .{ .width = .{ .px = 180 } });
    const ib1 = try tree.addNode(.element, .{ .display = .inline_block, .width = .{ .px = 80 }, .height = .{ .px = 20 } });
    const ib2 = try tree.addNode(.element, .{ .display = .inline_block, .width = .{ .px = 80 }, .height = .{ .px = 20 } });
    const ib3 = try tree.addNode(.element, .{ .display = .inline_block, .width = .{ .px = 80 }, .height = .{ .px = 20 } });
    try tree.appendChild(para, ib1);
    try tree.appendChild(para, ib2);
    try tree.appendChild(para, ib3);
    try tree.appendChild(root, para);

    try layout.layoutTree(&tree, fb.measurer());

    // First two inline-blocks fit on line 1 (160 <= 180); third wraps to line 2.
    try expectApprox(tree.nodes.items[ib1].geom.border.y, tree.nodes.items[ib2].geom.border.y, 0.5);
    try expect(tree.nodes.items[ib2].geom.border.x >= 79.5);
    try expect(tree.nodes.items[ib3].geom.border.y >= tree.nodes.items[ib1].geom.border.bottom() - 0.5);
}

fn testPositionStickyScrollClamp(allocator: std.mem.Allocator) !void {
    const fb = makeMeasurer();
    var tree = layout.LayoutTree.init(allocator, 400, 300);
    defer tree.deinit();

    const root = try tree.addNode(.document, .{ .width = .{ .px = 400 }, .height = .{ .px = 300 } });
    const scroller = try tree.addNode(.element, .{
        .width = .{ .px = 300 },
        .height = .{ .px = 100 },
        .overflow_y = .scroll,
    });
    const spacer = try tree.addNode(.element, .{ .height = .{ .px = 40 } });
    const sticky = try tree.addNode(.element, .{
        .position = .sticky,
        .top = .{ .px = 10 },
        .height = .{ .px = 20 },
    });
    const tail = try tree.addNode(.element, .{ .height = .{ .px = 260 } });
    try tree.appendChild(scroller, spacer);
    try tree.appendChild(scroller, sticky);
    try tree.appendChild(scroller, tail);
    try tree.appendChild(root, scroller);

    try layout.layoutTree(&tree, fb.measurer());
    try expect(layout.scrollBy(&tree, scroller, 0, 80));

    var dl = layout.DisplayList.init(allocator);
    defer dl.deinit();
    try layout.buildDisplayList(&tree, &dl);

    // Scrolled 80px past y=40 spacer -> sticky node shifts down so its visual y clamps at top=10.
    try expect(tree.nodes.items[sticky].geom.sticky_dy > 45.0);
}

fn testAspectRatioAndFlexBasisPercent(allocator: std.mem.Allocator) !void {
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

fn testContainerQueriesSizeAndNamed(allocator: std.mem.Allocator) !void {
    const fm = layout.FallbackMeasurer{};
    var tree = layout.LayoutTree.init(allocator, 800, 600);
    defer tree.deinit();

    const root = try tree.addNode(.document, .{ .width = .{ .px = 800 }, .height = .{ .px = 600 } });
    const outer = try tree.addNode(.element, .{
        .width = .{ .px = 640 },
        .height = .{ .px = 360 },
        .container_type = .size,
        .container_name = "shell page",
    });
    const card = try tree.addNode(.element, .{
        .width = .{ .px = 420 },
        .height = .{ .px = 200 },
        .container_type = .inline_size,
        .container_name = "card",
    });
    const child = try tree.addNode(.element, .{
        .display = .flex,
        .flex_direction = .column,
        .width = .{ .px = 100 },
        .height = .{ .px = 40 },
    });

    try tree.appendChild(root, outer);
    try tree.appendChild(outer, card);
    try tree.appendChild(card, child);

    try layout.layoutTree(&tree, fm.measurer());

    try expect(try layout.evaluateContainerQuery(&tree, child, "(min-width: 400px)"));
    try expect(!(try layout.evaluateContainerQuery(&tree, child, "(min-width: 500px)")));
    try expect(try layout.evaluateContainerQuery(&tree, child, "(300px <= width <= 450px)"));
    try expect(try layout.evaluateContainerQuery(&tree, child, "(inline-size > 400px) and (width < 500px)"));
    try expect(try layout.evaluateContainerQuery(&tree, child, "not (max-width: 300px)"));

    // inline-size container cannot answer block-size / aspect-ratio queries
    try expect(!(try layout.evaluateContainerQuery(&tree, child, "(min-height: 100px)")));
    try expect(!(try layout.evaluateContainerQuery(&tree, child, "card (aspect-ratio >= 1/1)")));

    // Named size container queries
    try expect(try layout.evaluateContainerQuery(&tree, child, "shell (width >= 600px) and (height >= 300px)"));
    try expect(try layout.evaluateContainerQuery(&tree, child, "page (aspect-ratio >= 16/9)"));
    try expect(try layout.evaluateContainerQuery(&tree, child, "shell (orientation: landscape)"));
    try expect(!(try layout.evaluateContainerQuery(&tree, child, "shell (orientation: portrait)")));

    // Self-query rejection
    try expect(layout.findQueryContainer(&tree, outer, "", false) == null);
    try expect(!(try layout.evaluateContainerQuery(&tree, outer, "(width >= 100px)")));

    const rules = [_]layout.ContainerRule{
        .{
            .target_node = child,
            .query = "card (width >= 400px)",
            .when_matched = .{
                .flex_direction = .row,
                .width = .{ .px = 300 },
                .column_gap = 12,
            },
        },
    };
    const report = try layout.layoutTreeWithContainerQueries(&tree, &rules, fm.measurer());
    try expect(report.converged);
    try expect(!report.cycle_prevented);
    try expectEq(usize, 1, report.matched_rules);
    try expectEq(layout.FlexDirection, .row, tree.nodes.items[child].style.flex_direction);
    try expectApprox(300.0, tree.nodes.items[child].geom.content.w, 0.5);

    // Malformed & excessive nesting queries fail closed
    try expect(std.meta.isError(layout.evaluateContainerQuery(&tree, child, "")));
    try expect(std.meta.isError(layout.evaluateContainerQuery(&tree, child, "(width >= 100px")));
    try expect(std.meta.isError(layout.evaluateContainerQuery(&tree, child, "((((((((((((((((((((width > 0px))))))))))))))))))))")));
}

fn testGridAutoFitAutoFillMinmax(allocator: std.mem.Allocator) !void {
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

fn testGeometryBoundingClientRectsAndOffsets(allocator: std.mem.Allocator) !void {
    const fm = layout.FallbackMeasurer{};
    var tree = layout.LayoutTree.init(allocator, 400, 300);
    defer tree.deinit();

    const root = try tree.addNode(.document, .{ .width = .{ .px = 400 }, .height = .{ .px = 300 } });
    const scroller = try tree.addNode(.element, .{
        .position = .relative,
        .width = .{ .px = 200 },
        .height = .{ .px = 100 },
        .margin = .{ .left = 20, .top = 30 },
        .padding = .{ .left = 10, .top = 5 },
        .overflow_y = .scroll,
    });
    const spacer = try tree.addNode(.element, .{ .width = .{ .px = 100 }, .height = .{ .px = 150 } });
    const target = try tree.addNode(.element, .{ .width = .{ .px = 100 }, .height = .{ .px = 100 } });
    const text_box = try tree.addNode(.element, .{ .width = .{ .px = 60 } });
    const text_node = try tree.addText("alpha beta gamma delta", .{ .font_size = 10 });
    try tree.appendChild(text_box, text_node);

    try tree.appendChild(scroller, spacer);
    try tree.appendChild(scroller, target);
    try tree.appendChild(root, scroller);
    try tree.appendChild(root, text_box);

    try layout.layoutTree(&tree, fm.measurer());

    const om = layout.getOffsetMetrics(&tree, target) orelse return error.MissingOffsetMetrics;
    try expectEq(?u32, scroller, om.offset_parent);
    try expectApprox(10.0, om.offset_left, 0.5);
    try expectApprox(155.0, om.offset_top, 0.5);
    try expectApprox(100.0, om.offset_width, 0.5);
    try expectApprox(100.0, om.offset_height, 0.5);

    const rects = try layout.getClientRects(&tree, text_node, allocator);
    defer allocator.free(rects);
    try expect(rects.len >= 2);

    const sm = layout.getScrollBoxMetrics(&tree, scroller) orelse return error.MissingScrollMetrics;
    try expectApprox(210.0, sm.client_width, 0.5);
    try expectApprox(105.0, sm.client_height, 0.5);
    try expect(sm.scroll_height >= 250.0);
    try expect(sm.max_scroll_y >= 150.0);

    try expect(layout.scrollBy(&tree, scroller, 0, 100));
    const bcr = layout.getBoundingClientRect(&tree, target) orelse return error.MissingBoundingRect;
    try expectApprox(30.0, bcr.x, 0.5);
    try expectApprox(85.0, bcr.y, 0.5);
    try expectApprox(100.0, bcr.w, 0.5);
    try expectApprox(100.0, bcr.h, 0.5);
}

fn testIntersectionObserverThresholdsAndMargin(allocator: std.mem.Allocator) !void {
    const fm = layout.FallbackMeasurer{};
    var tree = layout.LayoutTree.init(allocator, 400, 300);
    defer tree.deinit();

    const root = try tree.addNode(.document, .{ .width = .{ .px = 400 }, .height = .{ .px = 300 } });
    const scroller = try tree.addNode(.element, .{
        .position = .relative,
        .width = .{ .px = 200 },
        .height = .{ .px = 100 },
        .margin = .{ .left = 20, .top = 30 },
        .padding = .{ .left = 10, .top = 5 },
        .overflow_y = .scroll,
    });
    const spacer = try tree.addNode(.element, .{ .width = .{ .px = 100 }, .height = .{ .px = 150 } });
    const target = try tree.addNode(.element, .{ .width = .{ .px = 100 }, .height = .{ .px = 100 } });
    const sibling = try tree.addNode(.element, .{ .width = .{ .px = 60 }, .height = .{ .px = 40 } });

    try tree.appendChild(scroller, spacer);
    try tree.appendChild(scroller, target);
    try tree.appendChild(root, scroller);
    try tree.appendChild(root, sibling);

    try layout.layoutTree(&tree, fm.measurer());

    const thresholds = [_]f32{ 0.0, 0.5, 1.0 };
    const before = layout.computeIntersection(&tree, target, .{
        .root = scroller,
        .thresholds = &thresholds,
    });
    try expect(!before.is_intersecting);
    try expectApprox(0.0, before.intersection_ratio, 0.001);
    try expect(before.crossed_threshold == null);

    const with_margin = layout.computeIntersection(&tree, target, .{
        .root = scroller,
        .root_margin = .{ .bottom = 100 },
        .thresholds = &thresholds,
    });
    try expect(with_margin.is_intersecting);
    try expectApprox(0.5, with_margin.intersection_ratio, 0.02);
    try expect(with_margin.crossed_threshold != null);
    try expectApprox(0.5, with_margin.crossed_threshold.?, 0.001);

    try expect(layout.scrollBy(&tree, scroller, 0, 100));
    const after = layout.computeIntersection(&tree, target, .{
        .root = scroller,
        .thresholds = &thresholds,
    });
    try expect(after.is_intersecting);
    try expectApprox(0.5, after.intersection_ratio, 0.05);
    try expect(layout.hasCrossedThreshold(before.is_intersecting, before.intersection_ratio, after, &thresholds));

    // Non-descendant never intersects
    const unrelated = layout.computeIntersection(&tree, sibling, .{ .root = scroller });
    try expect(!unrelated.is_intersecting);
}

pub const cases = [_]TestCase{
    .{
        .subsystem = .layout,
        .id = "layout/box-sizing-and-clamping",
        .name = "content-box vs border-box sizing",
        .upstream_path = "wpt/css/css-ui/box-sizing-001.html",
        .source_suite = .wpt,
        .run_fn = testBlockBoxSizingAndClamping,
    },
    .{
        .subsystem = .layout,
        .id = "layout/margin-collapse",
        .name = "Vertical margin collapse (positive and mixed-sign)",
        .upstream_path = "wpt/css/CSS2/margin-padding-clear/margin-collapse-001.xht",
        .source_suite = .wpt,
        .run_fn = testMarginCollapse,
    },
    .{
        .subsystem = .layout,
        .id = "layout/flex-grow-wrap-align",
        .name = "Flexbox flex-grow, flex-wrap, gap, and align-items",
        .upstream_path = "wpt/css/css-flexbox/flex-grow-001.html",
        .source_suite = .wpt,
        .run_fn = testFlexGrowShrinkWrapAndAlignment,
    },
    .{
        .subsystem = .layout,
        .id = "layout/grid-tracks-autoplace",
        .name = "CSS Grid fixed/fr tracks, gaps, and multi-row auto-placement",
        .upstream_path = "wpt/css/css-grid/grid-definition/grid-template-columns-001.html",
        .source_suite = .wpt,
        .run_fn = testGridTracksAndAutoPlacement,
    },
    .{
        .subsystem = .layout,
        .id = "layout/position-zindex-hittest",
        .name = "position: relative/absolute/fixed and z-index stacking hit-test",
        .upstream_path = "wpt/css/CSS2/positioning/absolute-non-replaced-width-001.xht",
        .source_suite = .wpt,
        .run_fn = testPositioningAndZIndexHitTest,
    },
    .{
        .subsystem = .layout,
        .id = "layout/overflow-scroll-clip",
        .name = "overflow: scroll clamping and display-list clip commands",
        .upstream_path = "wpt/css/css-overflow/overflow-clip-001.html",
        .source_suite = .wpt,
        .run_fn = testOverflowScrollAndDisplayListClip,
    },
    .{
        .subsystem = .layout,
        .id = "layout/min-max-clamping-and-justify",
        .name = "min-height/max-width clamping and flex justify-content: space-between",
        .upstream_path = "wpt/css/css-flexbox/justify-content-space-between-001.html",
        .source_suite = .wpt,
        .run_fn = testMinMaxClampingAndJustifySpaceBetween,
    },
    .{
        .subsystem = .layout,
        .id = "layout/flex-column-order-and-shrink",
        .name = "Flexbox column direction, order sorting, and proportional flex-shrink",
        .upstream_path = "wpt/css/css-flexbox/flex-shrink-001.html",
        .source_suite = .wpt,
        .run_fn = testFlexColumnOrderAndShrink,
    },
    .{
        .subsystem = .layout,
        .id = "layout/grid-repeat-and-span",
        .name = "CSS Grid repeat(3, 1fr) track expansion and grid-column span",
        .upstream_path = "wpt/css/css-grid/grid-definition/grid-repeat-001.html",
        .source_suite = .wpt,
        .run_fn = testGridRepeatAndColumnSpan,
    },
    .{
        .subsystem = .layout,
        .id = "layout/display-none-and-pointer-events",
        .name = "display: none zero-box exclusion and pointer-events: none hit-test pass-through",
        .upstream_path = "wpt/css/css-ui/pointer-events-none-001.html",
        .source_suite = .wpt,
        .run_fn = testDisplayNoneAndPointerEventsBypass,
    },
    .{
        .subsystem = .layout,
        .id = "layout/css-table-sections-colspan-rowspan",
        .name = "CSS table layout with thead/tbody/tfoot reordering, colspan, and rowspan",
        .upstream_path = "wpt/css/css-tables/table-model-fixup-2.html",
        .source_suite = .wpt,
        .run_fn = testCssTableSectionsColspanRowspan,
    },
    .{
        .subsystem = .layout,
        .id = "layout/css-floats-and-bfc-clearance",
        .name = "CSS float: left/right placement and clear: both BFC clearance",
        .upstream_path = "wpt/css/CSS2/floats/floats-clear-001.xht",
        .source_suite = .wpt,
        .run_fn = testCssFloatsAndBfcClearance,
    },
    .{
        .subsystem = .layout,
        .id = "layout/ifc-inline-wrap-and-inline-block",
        .name = "Inline Formatting Context line wrapping with inline-block boxes",
        .upstream_path = "wpt/css/CSS2/normal-flow/inline-block-001.xht",
        .source_suite = .wpt,
        .run_fn = testIfcInlineWrapAndInlineBlock,
    },
    .{
        .subsystem = .layout,
        .id = "layout/position-sticky-scroll-clamp",
        .name = "position: sticky viewport scroll clamping inside scroll container",
        .upstream_path = "wpt/css/css-position/sticky/position-sticky-top.html",
        .source_suite = .wpt,
        .run_fn = testPositionStickyScrollClamp,
    },
    .{
        .subsystem = .layout,
        .id = "layout/aspect-ratio-and-flex-basis-pct",
        .name = "CSS aspect-ratio intrinsic sizing and percentage flex-basis resolution",
        .upstream_path = "wpt/css/css-sizing/aspect-ratio/block-aspect-ratio-001.html",
        .source_suite = .wpt,
        .run_fn = testAspectRatioAndFlexBasisPercent,
    },
    .{
        .subsystem = .layout,
        .id = "layout/container-queries-size-and-named",
        .name = "CSS @container inline-size/size queries, named ancestors, ranges, and cycle-safe patching",
        .upstream_path = "wpt/css/css-contain/container-queries/container-units-basic.html",
        .source_suite = .wpt,
        .run_fn = testContainerQueriesSizeAndNamed,
    },
    .{
        .subsystem = .layout,
        .id = "layout/grid-auto-fit-auto-fill-minmax",
        .name = "CSS Grid repeat(auto-fill|auto-fit, minmax()), intrinsic tracks, baseline, and justify-self",
        .upstream_path = "wpt/css/css-grid/grid-definition/grid-auto-repeat-001.html",
        .source_suite = .wpt,
        .run_fn = testGridAutoFitAutoFillMinmax,
    },
    .{
        .subsystem = .layout,
        .id = "layout/geometry-bounding-client-rects-and-offsets",
        .name = "CSSOM View getBoundingClientRect, multi-line getClientRects, offsetParent, and scroll metrics",
        .upstream_path = "wpt/css/cssom-view/getBoundingClientRect-001.html",
        .source_suite = .wpt,
        .run_fn = testGeometryBoundingClientRectsAndOffsets,
    },
    .{
        .subsystem = .layout,
        .id = "layout/intersection-observer-thresholds-and-margin",
        .name = "IntersectionObserver rootMargin expansion, scroll clipping, and threshold crossing transitions",
        .upstream_path = "wpt/intersection-observer/observer-attributes.html",
        .source_suite = .wpt,
        .run_fn = testIntersectionObserverThresholdsAndMargin,
    },
};
