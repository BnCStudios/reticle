const std = @import("std");
const layout = @import("root.zig");

const LayoutTree = layout.LayoutTree;
const FallbackMeasurer = layout.FallbackMeasurer;

pub fn expectApprox(actual: f32, expected: f32, eps: f32) !void {
    if (@abs(actual - expected) > eps) {
        std.debug.print("expected {d:.3}, got {d:.3} (eps={d:.3})\n", .{ expected, actual, eps });
        return error.TestExpectedEqual;
    }
}

test "table: header/body/footer ordering and top/bottom captions" {
    const allocator = std.testing.allocator;
    var tree = LayoutTree.init(allocator, 500, 600);
    defer tree.deinit();

    const root = try tree.addNode(.document, .{ .width = .{ .px = 400 } });
    const tbl = try tree.addNode(.element, .{
        .display = .table,
        .width = .{ .px = 400 },
    });
    try tree.appendChild(root, tbl);

    // Intentionally append in scrambled DOM order: bottom caption, footer, body, header, top caption.
    const cap_bot = try tree.addNode(.element, .{
        .display = .table_caption,
        .caption_side = .bottom,
        .height = .{ .px = 20 },
    });
    try tree.appendChild(tbl, cap_bot);

    const tfoot = try tree.addNode(.element, .{ .display = .table_footer_group });
    const f_row = try tree.addNode(.element, .{ .display = .table_row });
    const f_cell = try tree.addNode(.element, .{ .display = .table_cell, .height = .{ .px = 25 } });
    try tree.appendChild(f_row, f_cell);
    try tree.appendChild(tfoot, f_row);
    try tree.appendChild(tbl, tfoot);

    const tbody = try tree.addNode(.element, .{ .display = .table_row_group });
    const b_row = try tree.addNode(.element, .{ .display = .table_row });
    const b_cell = try tree.addNode(.element, .{ .display = .table_cell, .height = .{ .px = 50 } });
    try tree.appendChild(b_row, b_cell);
    try tree.appendChild(tbody, b_row);
    try tree.appendChild(tbl, tbody);

    const thead = try tree.addNode(.element, .{ .display = .table_header_group });
    const h_row = try tree.addNode(.element, .{ .display = .table_row });
    const h_cell = try tree.addNode(.element, .{ .display = .table_cell, .height = .{ .px = 30 } });
    try tree.appendChild(h_row, h_cell);
    try tree.appendChild(thead, h_row);
    try tree.appendChild(tbl, thead);

    const cap_top = try tree.addNode(.element, .{
        .display = .table_caption,
        .caption_side = .top,
        .height = .{ .px = 15 },
    });
    try tree.appendChild(tbl, cap_top);

    const fm = FallbackMeasurer{};
    try layout.layoutTree(&tree, fm.measurer());

    // Visual order: cap_top (0..15), thead (15..45), tbody (45..95), tfoot (95..120), cap_bot (120..140).
    try expectApprox(tree.getNode(cap_top).?.geom.border.y, 0, 0.01);
    try expectApprox(tree.getNode(thead).?.geom.border.y, 15, 0.01);
    try expectApprox(tree.getNode(thead).?.geom.border.h, 30, 0.01);
    try expectApprox(tree.getNode(tbody).?.geom.border.y, 45, 0.01);
    try expectApprox(tree.getNode(tbody).?.geom.border.h, 50, 0.01);
    try expectApprox(tree.getNode(tfoot).?.geom.border.y, 95, 0.01);
    try expectApprox(tree.getNode(tfoot).?.geom.border.h, 25, 0.01);
    try expectApprox(tree.getNode(cap_bot).?.geom.border.y, 120, 0.01);
    try expectApprox(tree.getNode(tbl).?.geom.content.h, 140, 0.01);
}

test "table: auto vs fixed column sizing" {
    const allocator = std.testing.allocator;
    const fm = FallbackMeasurer{};

    // Fixed table layout: only row 0 determines widths; row 1 explicit widths are ignored.
    {
        var tree = LayoutTree.init(allocator, 500, 400);
        defer tree.deinit();

        const root = try tree.addNode(.document, .{ .width = .{ .px = 400 } });
        const tbl = try tree.addNode(.element, .{
            .display = .table,
            .table_layout = .fixed,
            .width = .{ .px = 400 },
        });
        try tree.appendChild(root, tbl);

        const r0 = try tree.addNode(.element, .{ .display = .table_row });
        const c00 = try tree.addNode(.element, .{ .display = .table_cell, .width = .{ .px = 100 }, .height = .{ .px = 20 } });
        const c01 = try tree.addNode(.element, .{ .display = .table_cell, .height = .{ .px = 20 } });
        try tree.appendChild(r0, c00);
        try tree.appendChild(r0, c01);
        try tree.appendChild(tbl, r0);

        const r1 = try tree.addNode(.element, .{ .display = .table_row });
        const c10 = try tree.addNode(.element, .{ .display = .table_cell, .width = .{ .px = 300 }, .height = .{ .px = 20 } });
        const c11 = try tree.addNode(.element, .{ .display = .table_cell, .height = .{ .px = 20 } });
        try tree.appendChild(r1, c10);
        try tree.appendChild(r1, c11);
        try tree.appendChild(tbl, r1);

        try layout.layoutTree(&tree, fm.measurer());

        try expectApprox(tree.getNode(c00).?.geom.border.w, 100, 0.01);
        try expectApprox(tree.getNode(c01).?.geom.border.w, 300, 0.01);
        try expectApprox(tree.getNode(c10).?.geom.border.w, 100, 0.01);
        try expectApprox(tree.getNode(c11).?.geom.border.w, 300, 0.01);
    }

    // Auto table layout: sizes columns proportionally to intrinsic content.
    {
        var tree = LayoutTree.init(allocator, 500, 400);
        defer tree.deinit();

        const root = try tree.addNode(.document, .{ .width = .{ .px = 400 } });
        const tbl = try tree.addNode(.element, .{
            .display = .table,
            .table_layout = .auto,
            .width = .{ .px = 400 },
        });
        try tree.appendChild(root, tbl);

        const r0 = try tree.addNode(.element, .{ .display = .table_row });
        const c0 = try tree.addNode(.element, .{ .display = .table_cell });
        const t0 = try tree.addText("Hi", .{ .font_size = 10 });
        try tree.appendChild(c0, t0);
        const c1 = try tree.addNode(.element, .{ .display = .table_cell });
        const t1 = try tree.addText("Much longer column content here", .{ .font_size = 10 });
        try tree.appendChild(c1, t1);
        try tree.appendChild(r0, c0);
        try tree.appendChild(r0, c1);
        try tree.appendChild(tbl, r0);

        try layout.layoutTree(&tree, fm.measurer());

        const w0 = tree.getNode(c0).?.geom.border.w;
        const w1 = tree.getNode(c1).?.geom.border.w;
        try expectApprox(w0 + w1, 400, 0.01);
        try std.testing.expect(w1 > w0 * 3.0);
    }
}

test "table: border-spacing separate vs border-collapse" {
    const allocator = std.testing.allocator;
    const fm = FallbackMeasurer{};

    // Separate with border-spacing: outer and inner spacing apply.
    {
        var tree = LayoutTree.init(allocator, 500, 400);
        defer tree.deinit();

        const root = try tree.addNode(.document, .{ .width = .{ .px = 330 } });
        const tbl = try tree.addNode(.element, .{
            .display = .table,
            .width = .{ .px = 330 },
            .border_collapse = .separate,
            .border_spacing_x = 10,
            .border_spacing_y = 8,
        });
        try tree.appendChild(root, tbl);

        const r0 = try tree.addNode(.element, .{ .display = .table_row });
        const c0 = try tree.addNode(.element, .{ .display = .table_cell, .height = .{ .px = 20 } });
        const c1 = try tree.addNode(.element, .{ .display = .table_cell, .height = .{ .px = 20 } });
        try tree.appendChild(r0, c0);
        try tree.appendChild(r0, c1);
        try tree.appendChild(tbl, r0);

        const r1 = try tree.addNode(.element, .{ .display = .table_row });
        const c2 = try tree.addNode(.element, .{ .display = .table_cell, .height = .{ .px = 30 } });
        const c3 = try tree.addNode(.element, .{ .display = .table_cell, .height = .{ .px = 30 } });
        try tree.appendChild(r1, c2);
        try tree.appendChild(r1, c3);
        try tree.appendChild(tbl, r1);

        try layout.layoutTree(&tree, fm.measurer());

        // 330 - 3*10 = 300 => 150 each.
        try expectApprox(tree.getNode(c0).?.geom.border.x, 10, 0.01);
        try expectApprox(tree.getNode(c0).?.geom.border.w, 150, 0.01);
        try expectApprox(tree.getNode(c1).?.geom.border.x, 170, 0.01);
        try expectApprox(tree.getNode(c1).?.geom.border.w, 150, 0.01);
        try expectApprox(tree.getNode(c0).?.geom.border.y, 8, 0.01);
        try expectApprox(tree.getNode(c2).?.geom.border.y, 36, 0.01);
        // Total height = 8 + 20 + 8 + 30 + 8 = 74.
        try expectApprox(tree.getNode(tbl).?.geom.content.h, 74, 0.01);
    }

    // Collapse ignores border-spacing.
    {
        var tree = LayoutTree.init(allocator, 500, 400);
        defer tree.deinit();

        const root = try tree.addNode(.document, .{ .width = .{ .px = 300 } });
        const tbl = try tree.addNode(.element, .{
            .display = .table,
            .width = .{ .px = 300 },
            .border_collapse = .collapse,
            .border_spacing_x = 10,
            .border_spacing_y = 8,
        });
        try tree.appendChild(root, tbl);

        const r0 = try tree.addNode(.element, .{ .display = .table_row });
        const c0 = try tree.addNode(.element, .{ .display = .table_cell, .height = .{ .px = 20 } });
        const c1 = try tree.addNode(.element, .{ .display = .table_cell, .height = .{ .px = 20 } });
        try tree.appendChild(r0, c0);
        try tree.appendChild(r0, c1);
        try tree.appendChild(tbl, r0);

        const r1 = try tree.addNode(.element, .{ .display = .table_row });
        const c2 = try tree.addNode(.element, .{ .display = .table_cell, .height = .{ .px = 30 } });
        try tree.appendChild(r1, c2);
        try tree.appendChild(tbl, r1);

        try layout.layoutTree(&tree, fm.measurer());

        try expectApprox(tree.getNode(c0).?.geom.border.x, 0, 0.01);
        try expectApprox(tree.getNode(c0).?.geom.border.w, 150, 0.01);
        try expectApprox(tree.getNode(c1).?.geom.border.x, 150, 0.01);
        try expectApprox(tree.getNode(c2).?.geom.border.y, 20, 0.01);
        try expectApprox(tree.getNode(tbl).?.geom.content.h, 50, 0.01);
    }
}

test "table: colspan, rowspan, rowspan=0, and row-group boundary clamping" {
    const allocator = std.testing.allocator;
    var tree = LayoutTree.init(allocator, 500, 500);
    defer tree.deinit();

    const root = try tree.addNode(.document, .{ .width = .{ .px = 300 } });
    const tbl = try tree.addNode(.element, .{
        .display = .table,
        .table_layout = .fixed,
        .width = .{ .px = 300 },
    });
    try tree.appendChild(root, tbl);

    // Group 1 (2 rows): cell A has rowspan=5 (clamped to 2 rows in this group), cell B has colspan=2.
    const g1 = try tree.addNode(.element, .{ .display = .table_row_group });
    try tree.appendChild(tbl, g1);

    const r0 = try tree.addNode(.element, .{ .display = .table_row });
    const cell_a = try tree.addNode(.element, .{
        .display = .table_cell,
        .width = .{ .px = 100 },
        .height = .{ .px = 90 },
        .rowspan = 5, // must clamp to g1's 2 rows, never bleed into g2
    });
    const cell_b = try tree.addNode(.element, .{
        .display = .table_cell,
        .width = .{ .px = 200 },
        .height = .{ .px = 30 },
        .colspan = 2,
    });
    try tree.appendChild(r0, cell_a);
    try tree.appendChild(r0, cell_b);
    try tree.appendChild(g1, r0);

    const r1 = try tree.addNode(.element, .{ .display = .table_row });
    // Column 0 is occupied by cell_a, so cell_c must land at column 1, cell_d at column 2.
    const cell_c = try tree.addNode(.element, .{ .display = .table_cell, .height = .{ .px = 40 } });
    const cell_d = try tree.addNode(.element, .{ .display = .table_cell, .height = .{ .px = 40 } });
    try tree.appendChild(r1, cell_c);
    try tree.appendChild(r1, cell_d);
    try tree.appendChild(g1, r1);

    // Group 2 (1 row): cell_e must land at column 0 (because cell_a's rowspan was clamped at g1 boundary).
    const g2 = try tree.addNode(.element, .{ .display = .table_row_group });
    try tree.appendChild(tbl, g2);
    const r2 = try tree.addNode(.element, .{ .display = .table_row });
    const cell_e = try tree.addNode(.element, .{ .display = .table_cell, .height = .{ .px = 20 }, .rowspan = 0 });
    try tree.appendChild(r2, cell_e);
    try tree.appendChild(g2, r2);

    const fm = FallbackMeasurer{};
    try layout.layoutTree(&tree, fm.measurer());

    // Column widths: 100, 100, 100.
    try expectApprox(tree.getNode(cell_a).?.geom.border.x, 0, 0.01);
    try expectApprox(tree.getNode(cell_a).?.geom.border.w, 100, 0.01);
    try expectApprox(tree.getNode(cell_b).?.geom.border.x, 100, 0.01);
    try expectApprox(tree.getNode(cell_b).?.geom.border.w, 200, 0.01);
    try expectApprox(tree.getNode(cell_c).?.geom.border.x, 100, 0.01);
    try expectApprox(tree.getNode(cell_d).?.geom.border.x, 200, 0.01);

    // The rows are 30 and 40 high, and share the 20 that cell_a needs besides by that, as in Chrome.
    try std.testing.expectEqual(38.5625, tree.getNode(r0).?.geom.border.h);
    try std.testing.expectEqual(51.4375, tree.getNode(r1).?.geom.border.h);
    try expectApprox(tree.getNode(cell_a).?.geom.border.h, 90, 0.01);

    // cell_e in g2 lands at col 0, y = 90.
    try expectApprox(tree.getNode(cell_e).?.geom.border.x, 0, 0.01);
    try expectApprox(tree.getNode(cell_e).?.geom.border.y, 90, 0.01);
}

test "table: cell vertical-align top, middle, and bottom" {
    const allocator = std.testing.allocator;
    var tree = LayoutTree.init(allocator, 400, 400);
    defer tree.deinit();

    const root = try tree.addNode(.document, .{ .width = .{ .px = 300 } });
    const tbl = try tree.addNode(.element, .{ .display = .table, .width = .{ .px = 300 } });
    try tree.appendChild(root, tbl);

    const row = try tree.addNode(.element, .{ .display = .table_row });
    try tree.appendChild(tbl, row);

    const c_tall = try tree.addNode(.element, .{ .display = .table_cell, .height = .{ .px = 100 } });
    const c_mid = try tree.addNode(.element, .{ .display = .table_cell, .vertical_align = .middle });
    const child_mid = try tree.addNode(.element, .{ .display = .block, .height = .{ .px = 20 } });
    try tree.appendChild(c_mid, child_mid);

    const c_bot = try tree.addNode(.element, .{ .display = .table_cell, .vertical_align = .bottom });
    const child_bot = try tree.addNode(.element, .{ .display = .block, .height = .{ .px = 20 } });
    try tree.appendChild(c_bot, child_bot);

    try tree.appendChild(row, c_tall);
    try tree.appendChild(row, c_mid);
    try tree.appendChild(row, c_bot);

    const fm = FallbackMeasurer{};
    try layout.layoutTree(&tree, fm.measurer());

    // extra_v = 100 - 20 = 80 => middle child at y=40, bottom child at y=80.
    try expectApprox(tree.getNode(child_mid).?.geom.border.y, 40, 0.01);
    try expectApprox(tree.getNode(child_bot).?.geom.border.y, 80, 0.01);
}

test "cells of several rows or columns no longer count once that took too long" {
    for ([_]struct { u64, f32, f32 }{ .{ 90, 90, 70 }, .{ 89, 90, 20 }, .{ 40, 50, 20 }, .{ 0, 5, 20 } }) |case| {
        const steps, const width, const height = case;
        var tree = LayoutTree.init(std.testing.allocator, 400, 400);
        defer tree.deinit();
        tree.max_span_steps = steps;
        const root = try tree.addNode(.document, .{ .width = .{ .px = 400 } });
        const table = try tree.addNode(.element, .{ .display = .table });
        try tree.appendChild(root, table);
        for (0..2) |r| {
            const row = try tree.addNode(.element, .{ .display = .table_row });
            try tree.appendChild(table, row);
            for (0..5) |_| try tree.appendChild(row, try tree.addNode(.element, .{ .display = .table_cell, .width = .{ .px = 1 }, .height = .{ .px = 10 } }));
            if (r == 0) try tree.appendChild(row, try tree.addNode(.element, .{ .display = .table_cell, .rowspan = 2, .height = .{ .px = 70 } }));
        }
        for ([_]struct { u16, f32 }{ .{ 5, 50 }, .{ 6, 90 } }) |span| {
            const row = try tree.addNode(.element, .{ .display = .table_row });
            try tree.appendChild(table, row);
            try tree.appendChild(row, try tree.addNode(.element, .{ .display = .table_cell, .colspan = span[0], .width = .{ .px = span[1] } }));
        }
        try layout.layoutTree(&tree, (FallbackMeasurer{}).measurer());
        const b = tree.getNode(table).?.geom.border;
        try std.testing.expectEqual([2]f32{ width, height }, [2]f32{ b.w, b.h });
        try std.testing.expectEqual(null, tree.span_steps_left);
    }
}
