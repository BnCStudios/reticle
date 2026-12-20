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

test "container queries: inline-size, size, named ancestors, ranges, aspect-ratio, and cycle prevention" {
    const allocator = std.testing.allocator;
    const fm = FallbackMeasurer{};

    var tree = LayoutTree.init(allocator, 800, 600);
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

    // Nearest ancestor for `child` is `card` (420px wide, inline-size only).
    try std.testing.expect(try layout.evaluateContainerQuery(&tree, child, "(min-width: 400px)"));
    try std.testing.expect(!(try layout.evaluateContainerQuery(&tree, child, "(min-width: 500px)")));
    try std.testing.expect(try layout.evaluateContainerQuery(&tree, child, "(300px <= width <= 450px)"));
    try std.testing.expect(try layout.evaluateContainerQuery(&tree, child, "(inline-size > 400px) and (width < 500px)"));
    try std.testing.expect(try layout.evaluateContainerQuery(&tree, child, "not (max-width: 300px)"));

    // `inline-size` container cannot answer block-size / aspect-ratio queries -> false.
    try std.testing.expect(!(try layout.evaluateContainerQuery(&tree, child, "(min-height: 100px)")));
    try std.testing.expect(!(try layout.evaluateContainerQuery(&tree, child, "card (aspect-ratio >= 1/1)")));

    // Named query targeting `shell` (size container 640x360, aspect ratio 16/9).
    try std.testing.expect(try layout.evaluateContainerQuery(&tree, child, "shell (width >= 600px) and (height >= 300px)"));
    try std.testing.expect(try layout.evaluateContainerQuery(&tree, child, "page (aspect-ratio >= 16/9)"));
    try std.testing.expect(try layout.evaluateContainerQuery(&tree, child, "shell (orientation: landscape)"));
    try std.testing.expect(!(try layout.evaluateContainerQuery(&tree, child, "shell (orientation: portrait)")));

    // Strict self-query rejection: `outer` cannot match itself.
    try std.testing.expect(layout.findQueryContainer(&tree, outer, "", false) == null);
    try std.testing.expect(!(try layout.evaluateContainerQuery(&tree, outer, "(width >= 100px)")));

    // Conditional style rule application via `layoutTreeWithContainerQueries`.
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
    try std.testing.expect(report.converged);
    try std.testing.expect(!report.cycle_prevented);
    try std.testing.expectEqual(@as(usize, 1), report.matched_rules);
    try std.testing.expectEqual(layout.FlexDirection.row, tree.nodes.items[child].style.flex_direction);
    try std.testing.expectApproxEqAbs(@as(f32, 300), tree.nodes.items[child].geom.content.w, 0.01);

    // Cycle prevention: size containment keeps `outer`'s auto height at 0 independent of children,
    // and malformed / deeply nested / oversized queries return clean errors.
    try std.testing.expectError(error.InvalidContainerQuery, layout.evaluateContainerQuery(&tree, child, ""));
    try std.testing.expectError(error.InvalidContainerQuery, layout.evaluateContainerQuery(&tree, child, "(width >= 100px"));
    try std.testing.expectError(error.InvalidContainerQuery, layout.evaluateContainerQuery(&tree, child, "(bogus: 10px)"));
    const too_long: [layout.container.max_container_query_len + 1]u8 = @splat('a');
    try std.testing.expectError(error.QueryTooLong, layout.evaluateContainerQuery(&tree, child, &too_long));
    const deep_parens = "((((((((((((((((((((width > 0px))))))))))))))))))))";
    try std.testing.expectError(error.MaxDepthExceeded, layout.evaluateContainerQuery(&tree, child, deep_parens));
}

test "grid sizing polish: repeat(auto-fill|auto-fit), minmax intrinsic tracks, justify-self, and baseline" {
    const allocator = std.testing.allocator;
    const fm = FallbackMeasurer{};

    // 1. auto-fill vs auto-fit with 2 items in a 460px container with 20px column-gap:
    //    pattern minmax(100px, 1fr) fits 4 tracks: 4*100 + 3*20 = 460.
    //    - auto-fill keeps all 4 tracks (each 100px).
    //    - auto-fit collapses the 2 empty tracks -> remaining 2 items stretch to (460 - 20) / 2 = 220px each!
    var tree = LayoutTree.init(allocator, 800, 600);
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

    // 2. Intrinsic tracks (`min-content`, `max-content`, `fit-content(60px)`, `minmax(min-content, 1fr)`)
    //    + `justify-self` + `align-self` + `baseline`.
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

    // auto-fill: 4 tracks of 100px each.
    try std.testing.expectApproxEqAbs(@as(f32, 100), tree.nodes.items[fill_a].geom.border.w, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 120), tree.nodes.items[fill_b].geom.border.x, 0.01);

    // auto-fit: 2 empty tracks collapsed -> 220px each, gap 20px -> x = 240.
    try std.testing.expectApproxEqAbs(@as(f32, 220), tree.nodes.items[fit_a].geom.border.w, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 240), tree.nodes.items[fit_b].geom.border.x, 0.01);

    // Intrinsic columns: col0 is min-content ("world" = 5 chars * 6px = 30px),
    // col1 is max-content ("hello world" = 11 chars * 6px = 66px), col2 takes remaining space.
    try std.testing.expectApproxEqAbs(@as(f32, 30), tree.nodes.items[col0].geom.border.w, 0.5);
    try std.testing.expectApproxEqAbs(@as(f32, 66), tree.nodes.items[col1].geom.border.w, 0.5);

    // Baseline alignment shifts col1 down to match col0's deeper baseline (due to padding.top = 20).
    try std.testing.expect(tree.nodes.items[col1].geom.border.y > tree.nodes.items[col0].geom.border.y);

    // justify-self: flex_end pushes 50px col2 to the right edge of the 400px grid (x = 350).
    try std.testing.expectApproxEqAbs(@as(f32, 350), tree.nodes.items[col2].geom.border.x, 0.5);

    // Invalid minmax(1fr, 100px) rejected per CSS Grid spec.
    try std.testing.expectError(error.InvalidTrackSpec, layout.parseTrackList(allocator, "minmax(1fr, 100px)"));
}

test "flex & block intrinsic sizing (min-content, max-content, fit-content) and baseline cross expansion" {
    const allocator = std.testing.allocator;
    const fm = FallbackMeasurer{};

    var tree = LayoutTree.init(allocator, 500, 400);
    defer tree.deinit();

    const root = try tree.addNode(.document, .{ .width = .{ .px = 500 } });

    const b_min = try tree.addNode(.element, .{ .width = .min_content });
    const t_min = try tree.addText("alpha beta", .{ .font_size = 10 }); // "alpha"=30px, "alpha beta"=60px
    try tree.appendChild(b_min, t_min);

    const b_max = try tree.addNode(.element, .{ .width = .max_content });
    const t_max = try tree.addText("alpha beta", .{ .font_size = 10 });
    try tree.appendChild(b_max, t_max);

    const b_fit = try tree.addNode(.element, .{ .width = .{ .fit_content = 45 } });
    const t_fit = try tree.addText("alpha beta", .{ .font_size = 10 });
    try tree.appendChild(b_fit, t_fit);

    // Flex container with baseline alignment and differing padding-top so max_ascent + max_descent > max item height.
    const row = try tree.addNode(.element, .{
        .display = .flex,
        .flex_direction = .row,
        .align_items = .baseline,
        .column_gap = 12,
    });
    const f1 = try tree.addNode(.element, .{
        .flex_basis = .max_content,
        .padding = .{ .top = 20 },
        .height = .{ .px = 20 },
    });
    const f1_t = try tree.addText("one", .{ .font_size = 10 });
    try tree.appendChild(f1, f1_t);

    const f2 = try tree.addNode(.element, .{
        .flex_basis = .min_content,
        .padding = .{ .bottom = 25 },
        .height = .{ .px = 20 },
    });
    const f2_t = try tree.addText("two", .{ .font_size = 10 });
    try tree.appendChild(f2, f2_t);

    try tree.appendChild(row, f1);
    try tree.appendChild(row, f2);

    try tree.appendChild(root, b_min);
    try tree.appendChild(root, b_max);
    try tree.appendChild(root, b_fit);
    try tree.appendChild(root, row);

    try layout.layoutTree(&tree, fm.measurer());

    try std.testing.expectApproxEqAbs(@as(f32, 30), tree.nodes.items[b_min].geom.content.w, 0.5);
    try std.testing.expectApproxEqAbs(@as(f32, 60), tree.nodes.items[b_max].geom.content.w, 0.5);
    try std.testing.expectApproxEqAbs(@as(f32, 45), tree.nodes.items[b_fit].geom.content.w, 0.5);

    // f2 shifted down to align baselines; row height accommodates full ascent + descent.
    try std.testing.expect(tree.nodes.items[f2].geom.border.y > tree.nodes.items[f1].geom.border.y);
    try std.testing.expect(tree.nodes.items[row].geom.content.h >= tree.nodes.items[f2].geom.border.bottom() - tree.nodes.items[row].geom.content.y - 0.1);
}

test "containing blocks: fixed viewport anchoring, transformed fixed/absolute CB, and scroll-box metrics" {
    const allocator = std.testing.allocator;
    const fm = FallbackMeasurer{};

    var tree = LayoutTree.init(allocator, 800, 600);
    defer tree.deinit();

    const root = try tree.addNode(.document, .{ .width = .{ .px = 800 }, .height = .{ .px = 1200 }, .overflow_y = .scroll });

    // Scrollable container with overflow: auto (client 200x100, child 350x300).
    const scroller = try tree.addNode(.element, .{
        .width = .{ .px = 200 },
        .height = .{ .px = 100 },
        .overflow_x = .auto,
        .overflow_y = .scroll,
        .margin = .{ .top = 50, .left = 40 },
    });
    const big_child = try tree.addNode(.element, .{ .width = .{ .px = 350 }, .height = .{ .px = 300 } });
    try tree.appendChild(scroller, big_child);

    // Overflow: hidden container still reports full scrollWidth/scrollHeight while max_scroll is 0.
    const hidden_box = try tree.addNode(.element, .{
        .width = .{ .px = 120 },
        .height = .{ .px = 80 },
        .overflow_x = .hidden,
        .overflow_y = .hidden,
    });
    const hidden_inner = try tree.addNode(.element, .{ .width = .{ .px = 260 }, .height = .{ .px = 190 } });
    try tree.appendChild(hidden_box, hidden_inner);

    // Viewport-anchored fixed box (no transformed ancestor).
    const vp_fixed = try tree.addNode(.element, .{
        .position = .fixed,
        .right = .{ .px = 20 },
        .bottom = .{ .px = 15 },
        .width = .{ .px = 100 },
        .height = .{ .px = 40 },
    });

    // Transformed ancestor traps BOTH `position: absolute` AND `position: fixed` descendants.
    const transformed = try tree.addNode(.element, .{
        .width = .{ .px = 300 },
        .height = .{ .px = 200 },
        .margin = .{ .left = 100, .top = 30 },
        .has_transform = true,
        .transform_dx = 10,
        .transform_dy = 20,
    });
    const trapped_fixed = try tree.addNode(.element, .{
        .position = .fixed,
        .left = .{ .px = 15 },
        .top = .{ .px = 25 },
        .width = .{ .px = 80 },
        .height = .{ .px = 30 },
    });
    const trapped_abs = try tree.addNode(.element, .{
        .position = .absolute,
        .left = .{ .px = 10 },
        .right = .{ .px = 10 },
        .top = .{ .px = 5 },
        .bottom = .{ .px = 5 },
    });
    try tree.appendChild(transformed, trapped_fixed);
    try tree.appendChild(transformed, trapped_abs);

    try tree.appendChild(root, scroller);
    try tree.appendChild(root, hidden_box);
    try tree.appendChild(root, vp_fixed);
    try tree.appendChild(root, transformed);

    try layout.layoutTree(&tree, fm.measurer());

    // Viewport-fixed anchored to (800 - 20 - 100, 600 - 15 - 40) = (680, 545).
    try std.testing.expectApproxEqAbs(@as(f32, 680), tree.nodes.items[vp_fixed].geom.border.x, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 545), tree.nodes.items[vp_fixed].geom.border.y, 0.01);

    // Transformed ancestor anchors `trapped_fixed` to transformed's padding box + (15, 25).
    const tr_pad = tree.nodes.items[transformed].geom.padding;
    try std.testing.expectApproxEqAbs(tr_pad.x + 15, tree.nodes.items[trapped_fixed].geom.border.x, 0.01);
    try std.testing.expectApproxEqAbs(tr_pad.y + 25, tree.nodes.items[trapped_fixed].geom.border.y, 0.01);

    // Inset-stretched `trapped_abs` spans 300 - 20 = 280 wide, 200 - 10 = 190 tall.
    try std.testing.expectApproxEqAbs(@as(f32, 280), tree.nodes.items[trapped_abs].geom.border.w, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 190), tree.nodes.items[trapped_abs].geom.border.h, 0.01);

    // Scroll-box metrics for scrollable vs hidden boxes.
    const sm = layout.getScrollBoxMetrics(&tree, scroller).?;
    try std.testing.expectApproxEqAbs(@as(f32, 200), sm.client_width, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 100), sm.client_height, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 350), sm.scroll_width, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 300), sm.scroll_height, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 150), sm.max_scroll_x, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 200), sm.max_scroll_y, 0.01);

    const hm = layout.getScrollBoxMetrics(&tree, hidden_box).?;
    try std.testing.expectApproxEqAbs(@as(f32, 120), hm.client_width, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 260), hm.scroll_width, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 190), hm.scroll_height, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 0), hm.max_scroll_x, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 0), hm.max_scroll_y, 0.01);
}

test "geometry & IntersectionObserver: DOMRect, clientRects, offset metrics, rootMargin, and scroll clipping" {
    const allocator = std.testing.allocator;
    const fm = FallbackMeasurer{};

    var tree = LayoutTree.init(allocator, 400, 300);
    defer tree.deinit();

    const root = try tree.addNode(.document, .{ .width = .{ .px = 400 }, .height = .{ .px = 300 } });

    // Scrollable container (200x100) at (20, 30).
    const scroller = try tree.addNode(.element, .{
        .position = .relative,
        .width = .{ .px = 200 },
        .height = .{ .px = 100 },
        .margin = .{ .left = 20, .top = 30 },
        .padding = .{ .left = 10, .top = 5 },
        .overflow_y = .scroll,
    });
    const spacer = try tree.addNode(.element, .{ .width = .{ .px = 100 }, .height = .{ .px = 150 } });
    // Target is 100x100 starting at y = 150 inside scroller (initially completely below the 100px scrollport).
    const target = try tree.addNode(.element, .{ .width = .{ .px = 100 }, .height = .{ .px = 100 } });
    // Multi-line wrapped text inside a 60px box for getClientRects.
    const text_box = try tree.addNode(.element, .{ .width = .{ .px = 60 } });
    const text_node = try tree.addText("alpha beta gamma delta", .{ .font_size = 10 });
    try tree.appendChild(text_box, text_node);

    try tree.appendChild(scroller, spacer);
    try tree.appendChild(scroller, target);
    try tree.appendChild(root, scroller);
    try tree.appendChild(root, text_box);

    try layout.layoutTree(&tree, fm.measurer());

    // Offset metrics: target's offsetParent is `scroller` (position: relative).
    const om = layout.getOffsetMetrics(&tree, target).?;
    try std.testing.expectEqual(scroller, om.offset_parent);
    try std.testing.expectApproxEqAbs(@as(f32, 10), om.offset_left, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 155), om.offset_top, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 100), om.offset_width, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 100), om.offset_height, 0.01);

    // Multi-line getClientRects returns > 1 rect for wrapped text.
    const rects = try layout.getClientRects(&tree, text_node, allocator);
    defer allocator.free(rects);
    try std.testing.expect(rects.len >= 2);

    // Before scrolling: target is clipped out by `scroller` -> ratio 0, not intersecting.
    const thresholds = [_]f32{ 0.0, 0.5, 1.0 };
    const before = layout.computeIntersection(&tree, target, .{
        .root = scroller,
        .thresholds = &thresholds,
    });
    try std.testing.expect(!before.is_intersecting);
    try std.testing.expectApproxEqAbs(@as(f32, 0.0), before.intersection_ratio, 0.001);
    try std.testing.expect(before.crossed_threshold == null);

    // With root_margin bottom = 100px: target starts 50px below scroller bottom -> 50% visible!
    const with_margin = layout.computeIntersection(&tree, target, .{
        .root = scroller,
        .root_margin = .{ .bottom = 100 },
        .thresholds = &thresholds,
    });
    try std.testing.expect(with_margin.is_intersecting);
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), with_margin.intersection_ratio, 0.02);
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), with_margin.crossed_threshold.?, 0.001);

    // Scroll `scroller` down by 100px -> target moves up 100px into scroller's padding box (50% visible).
    try std.testing.expect(layout.scrollBy(&tree, scroller, 0, 100));
    const bcr = layout.getBoundingClientRect(&tree, target).?;
    try std.testing.expectApproxEqAbs(@as(f32, 30), bcr.x, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 85), bcr.y, 0.01);

    const after = layout.computeIntersection(&tree, target, .{
        .root = scroller,
        .thresholds = &thresholds,
    });
    try std.testing.expect(after.is_intersecting);
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), after.intersection_ratio, 0.05);
    try std.testing.expect(layout.hasCrossedThreshold(before.is_intersecting, before.intersection_ratio, after, &thresholds));

    // Non-descendant of `root` never intersects.
    const unrelated = layout.computeIntersection(&tree, text_box, .{ .root = scroller });
    try std.testing.expect(!unrelated.is_intersecting);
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
