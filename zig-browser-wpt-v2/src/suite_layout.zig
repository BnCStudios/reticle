//! WPT-style Layout Geometry conformance suite (BFC/IFC, margin collapse, flex, grid, position, z-index, overflow).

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

    // max(25, 15) = 25 between a and b; 20 + (-10) = 10 between b and c.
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

    // Wrapping row: 3 items of 120px inside 260px container -> 2 lines.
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

    // Available = 320 - 20 = 300 -> item1 = 100, item2 = 200.
    try expectApprox(100.0, tree.nodes.items[item1].geom.border.w, 0.5);
    try expectApprox(200.0, tree.nodes.items[item2].geom.border.w, 0.5);
    // Centered vertically in 100px row: item1 y = 30, item2 y = 20.
    try expectApprox(30.0, tree.nodes.items[item1].geom.border.y, 0.5);
    try expectApprox(20.0, tree.nodes.items[item2].geom.border.y, 0.5);
    // w3 wraps onto second line below w1.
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

    // 420 - 20(gaps) - 100 = 300 -> 1fr = 100, 2fr = 200.
    try expectApprox(100.0, tree.nodes.items[c1].geom.border.w, 0.5);
    try expectApprox(100.0, tree.nodes.items[c2].geom.border.w, 0.5);
    try expectApprox(200.0, tree.nodes.items[c3].geom.border.w, 0.5);
    // 4th cell auto-places on row 2, column 1.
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

    // Even though `low` is later in DOM order, `high` has z-index 10 > 1 and wins hit-testing at (60, 60).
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

    // Flex shrink: two 150px items in 200px row with equal flex-shrink -> 100px each.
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
    // 320 - 20(gaps) = 300 -> 100px per column. Span-2 header = 210px wide.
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

    // Hit-test passes through pointer-events: none overlay to `under`.
    const hit = layout.hitTest(&tree, 50, 40) orelse return error.MissingHit;
    try expectEq(layout.NodeId, under, hit.node_id);
}

pub const cases = [_]TestCase{
    .{
        .subsystem = .layout,
        .id = "layout/box-sizing-and-clamping",
        .name = "content-box vs border-box sizing",
        .run_fn = testBlockBoxSizingAndClamping,
    },
    .{
        .subsystem = .layout,
        .id = "layout/margin-collapse",
        .name = "Vertical margin collapse (positive and mixed-sign)",
        .run_fn = testMarginCollapse,
    },
    .{
        .subsystem = .layout,
        .id = "layout/flex-grow-wrap-align",
        .name = "Flexbox flex-grow, flex-wrap, gap, and align-items",
        .run_fn = testFlexGrowShrinkWrapAndAlignment,
    },
    .{
        .subsystem = .layout,
        .id = "layout/grid-tracks-autoplace",
        .name = "CSS Grid fixed/fr tracks, gaps, and multi-row auto-placement",
        .run_fn = testGridTracksAndAutoPlacement,
    },
    .{
        .subsystem = .layout,
        .id = "layout/position-zindex-hittest",
        .name = "position: relative/absolute/fixed and z-index stacking hit-test",
        .run_fn = testPositioningAndZIndexHitTest,
    },
    .{
        .subsystem = .layout,
        .id = "layout/overflow-scroll-clip",
        .name = "overflow: scroll clamping and display-list clip commands",
        .run_fn = testOverflowScrollAndDisplayListClip,
    },
    .{
        .subsystem = .layout,
        .id = "layout/min-max-clamping-and-justify",
        .name = "min-height/max-width clamping and flex justify-content: space-between",
        .run_fn = testMinMaxClampingAndJustifySpaceBetween,
    },
    .{
        .subsystem = .layout,
        .id = "layout/flex-column-order-and-shrink",
        .name = "Flexbox column direction, order sorting, and proportional flex-shrink",
        .run_fn = testFlexColumnOrderAndShrink,
    },
    .{
        .subsystem = .layout,
        .id = "layout/grid-repeat-and-span",
        .name = "CSS Grid repeat(3, 1fr) track expansion and grid-column span",
        .run_fn = testGridRepeatAndColumnSpan,
    },
    .{
        .subsystem = .layout,
        .id = "layout/display-none-and-pointer-events",
        .name = "display: none zero-box exclusion and pointer-events: none hit-test pass-through",
        .run_fn = testDisplayNoneAndPointerEventsBypass,
    },
};
