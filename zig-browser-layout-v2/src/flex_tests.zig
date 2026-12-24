const std = @import("std");
const block_tests = @import("block_tests.zig");
const layout = @import("root.zig");

const makeFallback = block_tests.makeFallback;

test "flexbox row grow, shrink, wrap, space-between, reverse, gap, and order" {
    const allocator = std.testing.allocator;
    const fb = makeFallback();
    var tree = layout.LayoutTree.init(allocator, 400, 600);
    defer tree.deinit();

    const root = try tree.addNode(.document, .{});

    // 1. Flex grow + gap: 400 - 20 gap = 380 -> 1:2 split (126.67, 253.33)
    const row_grow = try tree.addNode(.element, .{
        .display = .flex,
        .width = .{ .px = 400 },
        .height = .{ .px = 60 },
        .column_gap = 20,
    });
    const g1 = try tree.addNode(.element, .{ .flex_grow = 1, .flex_basis = .{ .px = 0 } });
    const g2 = try tree.addNode(.element, .{ .flex_grow = 2, .flex_basis = .{ .px = 0 } });
    try tree.appendChild(row_grow, g1);
    try tree.appendChild(row_grow, g2);

    // 2. Flex shrink: two 300px items in 400px -> deficit 200 -> each shrinks by 100 to 200px.
    const row_shrink = try tree.addNode(.element, .{
        .display = .flex,
        .width = .{ .px = 400 },
        .height = .{ .px = 40 },
    });
    const s1 = try tree.addNode(.element, .{ .flex_basis = .{ .px = 300 }, .flex_shrink = 1 });
    const s2 = try tree.addNode(.element, .{ .flex_basis = .{ .px = 300 }, .flex_shrink = 1 });
    try tree.appendChild(row_shrink, s1);
    try tree.appendChild(row_shrink, s2);

    // 3. Flex wrap: three 180px items in 400px -> 2 on line 1, 1 on line 2.
    const row_wrap = try tree.addNode(.element, .{
        .display = .flex,
        .flex_wrap = .wrap,
        .width = .{ .px = 400 },
        .row_gap = 10,
    });
    const w1 = try tree.addNode(.element, .{ .flex_basis = .{ .px = 180 }, .height = .{ .px = 30 } });
    const w2 = try tree.addNode(.element, .{ .flex_basis = .{ .px = 180 }, .height = .{ .px = 30 } });
    const w3 = try tree.addNode(.element, .{ .flex_basis = .{ .px = 180 }, .height = .{ .px = 30 } });
    try tree.appendChild(row_wrap, w1);
    try tree.appendChild(row_wrap, w2);
    try tree.appendChild(row_wrap, w3);

    // 4. justify-content: space-between + order swap.
    const row_sb = try tree.addNode(.element, .{
        .display = .flex,
        .justify_content = .space_between,
        .width = .{ .px = 300 },
        .height = .{ .px = 40 },
    });
    const o1 = try tree.addNode(.element, .{ .flex_basis = .{ .px = 50 }, .order = 2 });
    const o2 = try tree.addNode(.element, .{ .flex_basis = .{ .px = 50 }, .order = 1 });
    try tree.appendChild(row_sb, o1);
    try tree.appendChild(row_sb, o2);

    // 5. row-reverse.
    const row_rev = try tree.addNode(.element, .{
        .display = .flex,
        .flex_direction = .row_reverse,
        .width = .{ .px = 200 },
        .height = .{ .px = 30 },
    });
    const r1 = try tree.addNode(.element, .{ .flex_basis = .{ .px = 40 } });
    const r2 = try tree.addNode(.element, .{ .flex_basis = .{ .px = 60 } });
    try tree.appendChild(row_rev, r1);
    try tree.appendChild(row_rev, r2);

    try tree.appendChild(root, row_grow);
    try tree.appendChild(root, row_shrink);
    try tree.appendChild(root, row_wrap);
    try tree.appendChild(root, row_sb);
    try tree.appendChild(root, row_rev);

    try layout.layoutTree(&tree, fb.measurer());

    try std.testing.expectApproxEqAbs(@as(f32, 380.0 / 3.0), tree.nodes.items[g1].geom.border.w, 0.1);
    try std.testing.expectApproxEqAbs(@as(f32, 760.0 / 3.0), tree.nodes.items[g2].geom.border.w, 0.1);
    try std.testing.expectApproxEqAbs(@as(f32, 60), tree.nodes.items[g1].geom.border.h, 0.01);

    try std.testing.expectApproxEqAbs(@as(f32, 200), tree.nodes.items[s1].geom.border.w, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 200), tree.nodes.items[s2].geom.border.w, 0.01);

    try std.testing.expect(tree.nodes.items[w3].geom.border.y > tree.nodes.items[w1].geom.border.y);
    try std.testing.expectApproxEqAbs(@as(f32, 70), tree.nodes.items[row_wrap].geom.content.h, 0.01);

    try std.testing.expectApproxEqAbs(@as(f32, 0), tree.nodes.items[o2].geom.border.x, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 250), tree.nodes.items[o1].geom.border.x, 0.01);

    try std.testing.expectApproxEqAbs(@as(f32, 0), tree.nodes.items[r2].geom.border.x, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 60), tree.nodes.items[r1].geom.border.x, 0.01);
}

test "flexbox percentage flex-basis and per-item align-self overrides" {
    const allocator = std.testing.allocator;
    const fb = makeFallback();

    var tree = layout.LayoutTree.init(allocator, 500, 600);
    defer tree.deinit();

    const doc = try tree.addNode(.document, .{});

    // 1. Row flex container with definite width 400px, height 120px, align-items: flex-start.
    const row_flex = try tree.addNode(.element, .{
        .display = .flex,
        .width = .{ .px = 400 },
        .height = .{ .px = 120 },
        .align_items = .flex_start,
    });
    // 25% flex-basis -> 100px width, align-self: center -> y = (120 - 40)/2 = 40.
    const f_pct_center = try tree.addNode(.element, .{
        .flex_basis = .{ .pct = 25 },
        .height = .{ .px = 40 },
        .align_self = .center,
    });
    // 50% flex-basis with border-box padding=10 -> border_box.w = 200px, align-self: flex_end -> y = 120 - 30 = 90.
    const f_pct_end = try tree.addNode(.element, .{
        .box_sizing = .border_box,
        .flex_basis = .{ .pct = 50 },
        .padding = .{ .left = 10, .right = 10 },
        .height = .{ .px = 30 },
        .align_self = .flex_end,
    });
    // align-self: stretch with max_height=80 -> stretched to 80px (not 120px).
    const f_stretch = try tree.addNode(.element, .{
        .flex_basis = .{ .pct = 25 },
        .max_height = .{ .px = 80 },
        .align_self = .stretch,
    });

    // 2. Column flex container with definite height 200px: 40% flex-basis -> 80px.
    const col_def = try tree.addNode(.element, .{
        .display = .flex,
        .flex_direction = .column,
        .width = .{ .px = 200 },
        .height = .{ .px = 200 },
    });
    const col_def_item = try tree.addNode(.element, .{
        .flex_basis = .{ .pct = 40 },
        .width = .{ .px = 60 },
    });

    // 3. Column flex container with indefinite height (auto): percentage flex-basis falls back to auto (uses content height 35px).
    const col_indef = try tree.addNode(.element, .{
        .display = .flex,
        .flex_direction = .column,
        .width = .{ .px = 200 },
    });
    const col_indef_item = try tree.addNode(.element, .{
        .flex_basis = .{ .pct = 50 },
        .width = .{ .px = 60 },
    });
    const inner_h = try tree.addNode(.element, .{ .width = .{ .px = 60 }, .height = .{ .px = 35 } });

    try tree.appendChild(doc, row_flex);
    try tree.appendChild(row_flex, f_pct_center);
    try tree.appendChild(row_flex, f_pct_end);
    try tree.appendChild(row_flex, f_stretch);

    try tree.appendChild(doc, col_def);
    try tree.appendChild(col_def, col_def_item);

    try tree.appendChild(doc, col_indef);
    try tree.appendChild(col_indef, col_indef_item);
    try tree.appendChild(col_indef_item, inner_h);

    try layout.layoutTree(&tree, fb.measurer());

    try std.testing.expectApproxEqAbs(@as(f32, 100), tree.nodes.items[f_pct_center].geom.border.w, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 40), tree.nodes.items[f_pct_center].geom.border.y, 0.01);

    try std.testing.expectApproxEqAbs(@as(f32, 200), tree.nodes.items[f_pct_end].geom.border.w, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 90), tree.nodes.items[f_pct_end].geom.border.y, 0.01);

    try std.testing.expectApproxEqAbs(@as(f32, 100), tree.nodes.items[f_stretch].geom.border.w, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 80), tree.nodes.items[f_stretch].geom.border.h, 0.01);

    try std.testing.expectApproxEqAbs(@as(f32, 80), tree.nodes.items[col_def_item].geom.border.h, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 35), tree.nodes.items[col_indef_item].geom.border.h, 0.01);
}

test "hardening: flexbox iterative freeze-and-redistribute on grow and shrink constraints" {
    const allocator = std.testing.allocator;
    const fb = makeFallback();

    var tree = layout.LayoutTree.init(allocator, 500, 400);
    defer tree.deinit();
    const doc = try tree.addNode(.document, .{});

    // Grow: 300px container, two grow=1 items, item 1 max_width=80 -> 80px and 220px.
    const grow_row = try tree.addNode(.element, .{
        .display = .flex,
        .width = .{ .px = 300 },
        .height = .{ .px = 40 },
    });
    const g1 = try tree.addNode(.element, .{ .flex_grow = 1, .flex_basis = .{ .px = 0 }, .max_width = .{ .px = 80 } });
    const g2 = try tree.addNode(.element, .{ .flex_grow = 1, .flex_basis = .{ .px = 0 } });

    // Shrink: 200px container, two 150px shrink=1 items, item 1 min_width=120 -> 120px and 80px.
    const shrink_row = try tree.addNode(.element, .{
        .display = .flex,
        .width = .{ .px = 200 },
        .height = .{ .px = 40 },
    });
    const s1 = try tree.addNode(.element, .{ .flex_basis = .{ .px = 150 }, .flex_shrink = 1, .min_width = .{ .px = 120 } });
    const s2 = try tree.addNode(.element, .{ .flex_basis = .{ .px = 150 }, .flex_shrink = 1 });

    try tree.appendChild(doc, grow_row);
    try tree.appendChild(grow_row, g1);
    try tree.appendChild(grow_row, g2);
    try tree.appendChild(doc, shrink_row);
    try tree.appendChild(shrink_row, s1);
    try tree.appendChild(shrink_row, s2);

    try layout.layoutTree(&tree, fb.measurer());

    try std.testing.expectApproxEqAbs(@as(f32, 80), tree.nodes.items[g1].geom.border.w, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 220), tree.nodes.items[g2].geom.border.w, 0.01);

    try std.testing.expectApproxEqAbs(@as(f32, 120), tree.nodes.items[s1].geom.border.w, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 80), tree.nodes.items[s2].geom.border.w, 0.01);
}
