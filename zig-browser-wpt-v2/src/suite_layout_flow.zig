const std = @import("std");
const layout = @import("layout_v2");
const runner = @import("runner.zig");

const expectApprox = runner.expectApprox;
const expect = runner.expect;

pub fn makeMeasurer() layout.FallbackMeasurer {
    return .{ .advance_ratio = 0.5 };
}

pub fn testBlockBoxSizingAndClamping(allocator: std.mem.Allocator) !void {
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

pub fn testMarginCollapse(allocator: std.mem.Allocator) !void {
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

pub fn testCssTableSectionsColspanRowspan(allocator: std.mem.Allocator) !void {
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

pub fn testCssFloatsAndBfcClearance(allocator: std.mem.Allocator) !void {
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

pub fn testIfcInlineWrapAndInlineBlock(allocator: std.mem.Allocator) !void {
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
