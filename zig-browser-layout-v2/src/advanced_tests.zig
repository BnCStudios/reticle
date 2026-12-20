const std = @import("std");
const layout = @import("root.zig");

const LayoutTree = layout.LayoutTree;
const LayoutStyle = layout.LayoutStyle;
const Edges = layout.Edges;
const FallbackMeasurer = layout.FallbackMeasurer;

fn expectApprox(actual: f32, expected: f32, eps: f32) !void {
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

    // Row 0 natural = 30, Row 1 natural = 40, total = 70. cell_a needs 90 => +10 deficit per row => 40 and 50.
    try expectApprox(tree.getNode(r0).?.geom.border.h, 40, 0.01);
    try expectApprox(tree.getNode(r1).?.geom.border.h, 50, 0.01);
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

test "table: hostile colspan exceeds max_table_cols fails closed" {
    const allocator = std.testing.allocator;
    var tree = LayoutTree.init(allocator, 400, 400);
    defer tree.deinit();

    const root = try tree.addNode(.document, .{ .width = .{ .px = 400 } });
    const tbl = try tree.addNode(.element, .{ .display = .table, .width = .{ .px = 400 } });
    const row = try tree.addNode(.element, .{ .display = .table_row });
    const cell = try tree.addNode(.element, .{ .display = .table_cell, .colspan = 128 });
    try tree.appendChild(row, cell);
    try tree.appendChild(tbl, row);
    try tree.appendChild(root, tbl);

    const fm = FallbackMeasurer{};
    try std.testing.expectError(error.TooManyTracks, layout.layoutTree(&tree, fm.measurer()));
}

test "floats: left/right stacking and wrapping when row fills" {
    const allocator = std.testing.allocator;
    var tree = LayoutTree.init(allocator, 300, 400);
    defer tree.deinit();

    const root = try tree.addNode(.document, .{ .width = .{ .px = 300 } });
    const f1 = try tree.addNode(.element, .{ .float = .left, .width = .{ .px = 120 }, .height = .{ .px = 50 } });
    const f2 = try tree.addNode(.element, .{ .float = .left, .width = .{ .px = 120 }, .height = .{ .px = 30 } });
    // f3 doesn't fit in remaining 60px beside f1+f2; drops below f2 (y=30) where 180px is free beside f1!
    const f3 = try tree.addNode(.element, .{ .float = .left, .width = .{ .px = 120 }, .height = .{ .px = 40 } });
    const fr = try tree.addNode(.element, .{ .float = .right, .width = .{ .px = 50 }, .height = .{ .px = 20 } });

    try tree.appendChild(root, f1);
    try tree.appendChild(root, f2);
    try tree.appendChild(root, f3);
    try tree.appendChild(root, fr);

    const fm = FallbackMeasurer{};
    try layout.layoutTree(&tree, fm.measurer());

    try expectApprox(tree.getNode(f1).?.geom.border.x, 0, 0.01);
    try expectApprox(tree.getNode(f1).?.geom.border.y, 0, 0.01);
    try expectApprox(tree.getNode(f2).?.geom.border.x, 120, 0.01);
    try expectApprox(tree.getNode(f2).?.geom.border.y, 0, 0.01);
    try expectApprox(tree.getNode(f3).?.geom.border.x, 120, 0.01);
    try expectApprox(tree.getNode(f3).?.geom.border.y, 30, 0.01);
    // Rule 5: fr.y >= last_float_y (30), right-aligned at x = 300 - 50 = 250.
    try expectApprox(tree.getNode(fr).?.geom.border.x, 250, 0.01);
    try expectApprox(tree.getNode(fr).?.geom.border.y, 30, 0.01);
    // Root BFC auto height encloses all floats (f3 bottom = 70).
    try expectApprox(tree.getNode(root).?.geom.content.h, 70, 0.01);
}

test "floats: clear left, right, and both" {
    const allocator = std.testing.allocator;
    var tree = LayoutTree.init(allocator, 400, 400);
    defer tree.deinit();

    const root = try tree.addNode(.document, .{ .width = .{ .px = 400 } });
    const fl = try tree.addNode(.element, .{ .float = .left, .width = .{ .px = 100 }, .height = .{ .px = 60 } });
    const fr = try tree.addNode(.element, .{ .float = .right, .width = .{ .px = 100 }, .height = .{ .px = 100 } });

    const b_left = try tree.addNode(.element, .{ .display = .block, .clear = .left, .height = .{ .px = 10 } });
    const b_right = try tree.addNode(.element, .{ .display = .block, .clear = .right, .height = .{ .px = 10 } });
    const b_both = try tree.addNode(.element, .{ .display = .block, .clear = .both, .height = .{ .px = 10 } });

    try tree.appendChild(root, fl);
    try tree.appendChild(root, fr);
    try tree.appendChild(root, b_left);
    try tree.appendChild(root, b_right);
    try tree.appendChild(root, b_both);

    const fm = FallbackMeasurer{};
    try layout.layoutTree(&tree, fm.measurer());

    try expectApprox(tree.getNode(b_left).?.geom.border.y, 60, 0.01);
    try expectApprox(tree.getNode(b_right).?.geom.border.y, 100, 0.01);
    try expectApprox(tree.getNode(b_both).?.geom.border.y, 110, 0.01);
}

test "floats: BFC containment and isolation vs non-BFC propagation" {
    const allocator = std.testing.allocator;
    var tree = LayoutTree.init(allocator, 400, 400);
    defer tree.deinit();

    const root = try tree.addNode(.document, .{ .width = .{ .px = 400 } });

    // BFC wrapper (overflow: hidden) contains its float and does not leak it outside.
    const bfc_box = try tree.addNode(.element, .{
        .display = .block,
        .overflow_y = .hidden,
    });
    const inner_f = try tree.addNode(.element, .{ .float = .left, .width = .{ .px = 80 }, .height = .{ .px = 75 } });
    try tree.appendChild(bfc_box, inner_f);
    try tree.appendChild(root, bfc_box);

    // Non-BFC wrapper does not expand for its float, and its float propagates to root BFC.
    const plain_box = try tree.addNode(.element, .{ .display = .block });
    const leaked_f = try tree.addNode(.element, .{ .float = .left, .width = .{ .px = 80 }, .height = .{ .px = 50 } });
    try tree.appendChild(plain_box, leaked_f);
    try tree.appendChild(root, plain_box);

    // Sibling with clear: left clears leaked_f (starts at 75 + 50 = 125).
    const after = try tree.addNode(.element, .{ .display = .block, .clear = .left, .height = .{ .px = 10 } });
    try tree.appendChild(root, after);

    const fm = FallbackMeasurer{};
    try layout.layoutTree(&tree, fm.measurer());

    try expectApprox(tree.getNode(bfc_box).?.geom.content.h, 75, 0.01);
    try expectApprox(tree.getNode(plain_box).?.geom.content.y, 75, 0.01);
    try expectApprox(tree.getNode(plain_box).?.geom.content.h, 0, 0.01);
    try expectApprox(tree.getNode(after).?.geom.border.y, 125, 0.01);
}

test "floats: BFC sibling avoids active float and inline line-boxes shorten around floats" {
    const allocator = std.testing.allocator;
    var tree = LayoutTree.init(allocator, 300, 400);
    defer tree.deinit();

    const root = try tree.addNode(.document, .{ .width = .{ .px = 300 } });
    const fl = try tree.addNode(.element, .{
        .float = .left,
        .width = .{ .px = 100 },
        .height = .{ .px = 40 },
    });
    try tree.appendChild(root, fl);

    // BFC sibling (overflow: hidden, width: auto) fits beside the 100px float in remaining 200px.
    const bfc_sib = try tree.addNode(.element, .{
        .display = .block,
        .overflow_x = .hidden,
        .height = .{ .px = 20 },
    });
    try tree.appendChild(root, bfc_sib);

    // Inline text starts at y=20 (still beside the 40px tall float!) and wraps around it.
    const txt = try tree.addText("alpha beta gamma delta epsilon zeta eta theta", .{ .font_size = 10, .line_height = 20 });
    try tree.appendChild(root, txt);

    const fm = FallbackMeasurer{};
    try layout.layoutTree(&tree, fm.measurer());

    try expectApprox(tree.getNode(bfc_sib).?.geom.border.x, 100, 0.01);
    try expectApprox(tree.getNode(bfc_sib).?.geom.border.w, 200, 0.01);
    try expectApprox(tree.getNode(bfc_sib).?.geom.border.y, 0, 0.01);

    // Line at y=20 starts at x=100 (shortened by float); line at y=40 starts at x=0 (below float).
    var saw_shortened = false;
    var saw_full_width = false;
    for (tree.line_runs.items) |run| {
        if (run.y < 39.0 and run.x >= 99.9) saw_shortened = true;
        if (run.y >= 39.9 and run.x < 1.0) saw_full_width = true;
    }
    try std.testing.expect(saw_shortened);
    try std.testing.expect(saw_full_width);
}

test "ifc: inline-block shrink-to-fit sizing and vertical-align modes" {
    const allocator = std.testing.allocator;
    var tree = LayoutTree.init(allocator, 400, 300);
    defer tree.deinit();

    const root = try tree.addNode(.document, .{ .width = .{ .px = 400 } });

    // Shrink-to-fit inline-block with auto width: "hello" at font_size 10 => 5 * 6 = 30px + padding 10 = 40px.
    const ib_stf = try tree.addNode(.element, .{
        .display = .inline_block,
        .padding = Edges.symmetric(0, 5),
        .vertical_align = .top,
    });
    const ib_txt = try tree.addText("hello", .{ .font_size = 10, .line_height = 20 });
    try tree.appendChild(ib_stf, ib_txt);

    // Tall inline-block establishes 60px line height.
    const ib_tall = try tree.addNode(.element, .{
        .display = .inline_block,
        .width = .{ .px = 40 },
        .height = .{ .px = 60 },
        .vertical_align = .top,
    });
    const ib_mid = try tree.addNode(.element, .{
        .display = .inline_block,
        .width = .{ .px = 40 },
        .height = .{ .px = 20 },
        .vertical_align = .middle,
    });
    const ib_bot = try tree.addNode(.element, .{
        .display = .inline_block,
        .width = .{ .px = 40 },
        .height = .{ .px = 20 },
        .vertical_align = .bottom,
    });

    try tree.appendChild(root, ib_stf);
    try tree.appendChild(root, ib_tall);
    try tree.appendChild(root, ib_mid);
    try tree.appendChild(root, ib_bot);

    const fm = FallbackMeasurer{};
    try layout.layoutTree(&tree, fm.measurer());

    try expectApprox(tree.getNode(ib_stf).?.geom.content.w, 30, 0.01);
    try expectApprox(tree.getNode(ib_stf).?.geom.border.w, 40, 0.01);
    try expectApprox(tree.getNode(ib_stf).?.geom.border.y, 0, 0.01);
    try expectApprox(tree.getNode(ib_tall).?.geom.border.y, 0, 0.01);
    try expectApprox(tree.getNode(ib_mid).?.geom.border.y, 20, 0.01);
    try expectApprox(tree.getNode(ib_bot).?.geom.border.y, 40, 0.01);
}

test "ifc: white-space normal, nowrap, pre, and pre_wrap" {
    const allocator = std.testing.allocator;
    const fm = FallbackMeasurer{};

    // nowrap: stays on a single line even when exceeding container width.
    {
        var tree = LayoutTree.init(allocator, 50, 200);
        defer tree.deinit();
        const root = try tree.addNode(.document, .{ .width = .{ .px = 50 }, .white_space = .nowrap });
        const txt = try tree.addText("one two three four five", .{ .font_size = 10, .line_height = 20 });
        try tree.appendChild(root, txt);
        try layout.layoutTree(&tree, fm.measurer());

        try expectApprox(tree.getNode(root).?.geom.content.h, 20, 0.01);
        for (tree.line_runs.items) |run| {
            try expectApprox(run.y, 5, 0.01);
        }
    }

    // pre: preserves spaces and explicit newlines without soft-wrapping.
    {
        var tree = LayoutTree.init(allocator, 50, 200);
        defer tree.deinit();
        const root = try tree.addNode(.document, .{ .width = .{ .px = 50 }, .white_space = .pre });
        const txt = try tree.addText("  a  b\n\nc d e f g", .{ .font_size = 10, .line_height = 20 });
        try tree.appendChild(root, txt);
        try layout.layoutTree(&tree, fm.measurer());

        // 3 explicit lines => height = 60.
        try expectApprox(tree.getNode(root).?.geom.content.h, 60, 0.01);
        // First run is a preserved leading space at x=0, y=0.
        try std.testing.expect(tree.line_runs.items.len > 0);
        try std.testing.expectEqualStrings(" ", tree.line_runs.items[0].text);
        try expectApprox(tree.line_runs.items[0].x, 0, 0.01);
    }

    // pre_wrap: preserves newlines AND soft-wraps long lines.
    {
        var tree = LayoutTree.init(allocator, 50, 200);
        defer tree.deinit();
        const root = try tree.addNode(.document, .{ .width = .{ .px = 50 }, .white_space = .pre_wrap });
        const txt = try tree.addText("ab cd ef gh\nij", .{ .font_size = 10, .line_height = 20 });
        try tree.appendChild(root, txt);
        try layout.layoutTree(&tree, fm.measurer());

        // First paragraph wraps into >= 2 lines, plus explicit newline for "ij" => >= 3 lines (60px).
        try std.testing.expect(tree.getNode(root).?.geom.content.h >= 60.0);
    }
}

test "ifc: word-break break_all and overflow-wrap break_word with UTF-8" {
    const allocator = std.testing.allocator;
    const fm = FallbackMeasurer{};

    // word-break: break_all breaks long word across multiple lines.
    {
        var tree = LayoutTree.init(allocator, 30, 200);
        defer tree.deinit();
        const root = try tree.addNode(.document, .{ .width = .{ .px = 30 }, .word_break = .break_all });
        // 10 chars * 6px = 60px => 2 lines of 5 chars (30px each).
        const txt = try tree.addText("abcdefghij", .{ .font_size = 10, .line_height = 20 });
        try tree.appendChild(root, txt);
        try layout.layoutTree(&tree, fm.measurer());

        try expectApprox(tree.getNode(root).?.geom.content.h, 40, 0.01);
    }

    // overflow-wrap: break_word splits an unbreakable UTF-8 word cleanly at codepoint boundaries.
    {
        var tree = LayoutTree.init(allocator, 24, 200);
        defer tree.deinit();
        const root = try tree.addNode(.document, .{ .width = .{ .px = 24 }, .overflow_wrap = .break_word });
        // 8 UTF-8 codepoints (each 6px at font_size 10 => 48px) in 24px => 2 lines of 4 codepoints.
        const txt = try tree.addText("αβγδεζηθ", .{ .font_size = 10, .line_height = 20 });
        try tree.appendChild(root, txt);
        try layout.layoutTree(&tree, fm.measurer());

        try expectApprox(tree.getNode(root).?.geom.content.h, 40, 0.01);
        try std.testing.expectEqual(@as(usize, 2), tree.line_runs.items.len);
        try std.testing.expect(std.unicode.utf8ValidateSlice(tree.line_runs.items[0].text));
        try std.testing.expect(std.unicode.utf8ValidateSlice(tree.line_runs.items[1].text));
    }
}

test "ifc: multi-line inline_flow wrapper bounding box and clean re-layout" {
    const allocator = std.testing.allocator;
    var tree = LayoutTree.init(allocator, 80, 200);
    defer tree.deinit();

    const root = try tree.addNode(.document, .{ .width = .{ .px = 80 } });
    const span = try tree.addNode(.element, .{ .display = .inline_flow });
    const t = try tree.addText("alpha beta gamma delta", .{ .font_size = 10, .line_height = 20 });
    try tree.appendChild(span, t);
    try tree.appendChild(root, span);

    const fm = FallbackMeasurer{};
    try layout.layoutTree(&tree, fm.measurer());

    const g1 = tree.getNode(span).?.geom.content;
    try std.testing.expect(g1.w > 0 and g1.w <= 80.01);
    try std.testing.expect(g1.h >= 40.0);

    // Re-layout at wider width must reset stale bounds cleanly to single-line height.
    tree.getNodeMut(root).?.style.width = .{ .px = 400 };
    try layout.layoutTree(&tree, fm.measurer());
    const g2 = tree.getNode(span).?.geom.content;
    try expectApprox(g2.h, 20, 0.01);
}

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
