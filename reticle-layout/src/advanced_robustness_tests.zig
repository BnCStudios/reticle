const std = @import("std");
const layout = @import("root.zig");

const FallbackMeasurer = layout.FallbackMeasurer;
const LayoutTree = layout.LayoutTree;

test "oom sweep: FailingAllocator across tables, floats, and IFC has zero leaks" {
    const fm = FallbackMeasurer{};
    var fail_index: usize = 0;
    while (fail_index < 2000) : (fail_index += 1) {
        var failing = std.testing.FailingAllocator.init(std.testing.allocator, .{ .fail_index = fail_index });
        const alloc = failing.allocator();

        const res = runComplexLayoutScenario(alloc, fm.measurer());
        if (res) |_| {
            break;
        } else |err| {
            try std.testing.expectEqual(error.OutOfMemory, err);
        }
    }
    try std.testing.expect(fail_index > 0 and fail_index < 2000);
}

fn runComplexLayoutScenario(allocator: std.mem.Allocator, measurer: layout.TextMeasurer) layout.LayoutError!void {
    var tree = LayoutTree.init(allocator, 400, 600);
    defer tree.deinit();

    const root = try tree.addNode(.document, .{ .width = .{ .px = 400 } });

    // 1. Floats + clearance + IFC wrapping.
    const fl = try tree.addNode(.element, .{ .float = .left, .width = .{ .px = 80 }, .height = .{ .px = 40 } });
    const fr = try tree.addNode(.element, .{ .float = .right, .width = .{ .px = 60 }, .height = .{ .px = 30 } });
    const span = try tree.addNode(.element, .{ .display = .inline_flow, .overflow_wrap = .break_word });
    const txt = try tree.addText("supercalifragilisticexpialidocious wrapped beside floats", .{ .font_size = 10 });
    try tree.appendChild(span, txt);
    const clr = try tree.addNode(.element, .{ .display = .block, .clear = .both, .height = .{ .px = 10 } });
    try tree.appendChild(root, fl);
    try tree.appendChild(root, fr);
    try tree.appendChild(root, span);
    try tree.appendChild(root, clr);

    // 2. Table with caption, thead, tbody, colspan, rowspan.
    const tbl = try tree.addNode(.element, .{
        .display = .table,
        .width = .{ .px = 360 },
        .border_spacing_x = 6,
        .border_spacing_y = 4,
    });
    const cap = try tree.addNode(.element, .{ .display = .table_caption, .height = .{ .px = 16 } });
    const tbody = try tree.addNode(.element, .{ .display = .table_row_group });
    const r0 = try tree.addNode(.element, .{ .display = .table_row });
    const c0 = try tree.addNode(.element, .{ .display = .table_cell, .rowspan = 2, .height = .{ .px = 40 } });
    const c1 = try tree.addNode(.element, .{ .display = .table_cell, .colspan = 2, .height = .{ .px = 20 } });
    try tree.appendChild(r0, c0);
    try tree.appendChild(r0, c1);
    const r1 = try tree.addNode(.element, .{ .display = .table_row });
    const c2 = try tree.addNode(.element, .{ .display = .table_cell, .height = .{ .px = 20 } });
    const c3 = try tree.addNode(.element, .{ .display = .table_cell, .height = .{ .px = 20 } });
    try tree.appendChild(r1, c2);
    try tree.appendChild(r1, c3);
    try tree.appendChild(tbody, r0);
    try tree.appendChild(tbody, r1);
    try tree.appendChild(tbl, cap);
    try tree.appendChild(tbl, tbody);
    try tree.appendChild(root, tbl);

    try layout.layoutTree(&tree, measurer);
}

test "OOM sweep: container queries, auto-fit grid, and clientRects leave zero leaks" {
    const fm = FallbackMeasurer{};
    try std.testing.checkAllAllocationFailures(std.testing.allocator, runModernLayoutOomScenario, .{fm.measurer()});
}

fn runModernLayoutOomScenario(allocator: std.mem.Allocator, measurer: layout.TextMeasurer) !void {
    var tree = LayoutTree.init(allocator, 640, 480);
    defer tree.deinit();

    const root = try tree.addNode(.document, .{ .width = .{ .px = 640 }, .height = .{ .px = 480 } });
    const cq = try tree.addNode(.element, .{
        .width = .{ .px = 500 },
        .height = .{ .px = 300 },
        .container_type = .size,
        .container_name = "panel",
    });
    const grid_node = try tree.addNode(.element, .{
        .display = .grid,
        .width = .{ .px = 460 },
        .column_gap = 12,
        .row_gap = 8,
        .grid_template_columns_spec = "repeat(auto-fit, minmax(100px, 1fr))",
    });
    const item_a = try tree.addNode(.element, .{ .height = .{ .px = 40 }, .justify_self = .center });
    const item_b = try tree.addNode(.element, .{ .width = .{ .fit_content = 120 }, .height = .{ .px = 40 } });
    const txt = try tree.addText("responsive card layout text", .{ .font_size = 12 });
    try tree.appendChild(item_b, txt);
    try tree.appendChild(grid_node, item_a);
    try tree.appendChild(grid_node, item_b);
    try tree.appendChild(cq, grid_node);
    try tree.appendChild(root, cq);

    const rules = [_]layout.ContainerRule{
        .{
            .target_node = grid_node,
            .query = "panel (width >= 400px) and (height >= 200px)",
            .when_matched = .{ .column_gap = 20 },
        },
    };
    _ = try layout.layoutTreeWithContainerQueries(&tree, &rules, measurer);

    const rects = try layout.getClientRects(&tree, txt, allocator);
    defer allocator.free(rects);
    _ = layout.getBoundingClientRect(&tree, item_b);
    _ = layout.getOffsetMetrics(&tree, item_b);
    _ = layout.getScrollBoxMetrics(&tree, cq);
    _ = layout.computeIntersection(&tree, item_b, .{ .root = cq });
}
