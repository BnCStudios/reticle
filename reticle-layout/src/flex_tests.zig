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

    // The line starts at the right end.
    try std.testing.expectApproxEqAbs(@as(f32, 160), tree.nodes.items[r1].geom.border.x, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 100), tree.nodes.items[r2].geom.border.x, 0.01);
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

/// The border box of each node, in order: left, top, width, height.
fn expectBoxes(tree: *const layout.LayoutTree, ids: []const layout.NodeId, expected: []const [4]f32) !void {
    for (ids, expected) |id, want| {
        const b = tree.nodes.items[id].geom.border;
        try std.testing.expectEqual(want, [4]f32{ b.x, b.y, b.w, b.h });
    }
}

fn child(tree: *layout.LayoutTree, parent: layout.NodeId, style: layout.LayoutStyle) !layout.NodeId {
    const id = try tree.addNode(.element, style);
    try tree.appendChild(parent, id);
    return id;
}

test "flex items are as wide as their text and lay it out at their final width" {
    const fb = makeFallback();
    var tree = layout.LayoutTree.init(std.testing.allocator, 400, 300);
    defer tree.deinit();
    const root = try tree.addNode(.document, .{});
    const row = try child(&tree, root, .{ .display = .flex, .width = .{ .px = 200 } });
    const label = try child(&tree, row, .{ .font_size = 10, .line_height = 16 });
    const rest = try child(&tree, row, .{ .flex_grow = 1, .flex_basis = .{ .px = 0 } });
    try tree.appendChild(label, try tree.addText("label", .{ .font_size = 10, .line_height = 16 }));
    // Two flexible boxes of 40 px each, so the text needs two lines.
    const narrow = try child(&tree, root, .{ .display = .flex, .width = .{ .px = 80 } });
    const words = try child(&tree, narrow, .{ .flex_grow = 1, .flex_basis = .{ .px = 0 }, .font_size = 10, .line_height = 16 });
    const beside = try child(&tree, narrow, .{ .flex_grow = 1, .flex_basis = .{ .px = 0 } });
    try tree.appendChild(words, try tree.addText("four word", .{ .font_size = 10, .line_height = 16 }));
    try layout.layoutTree(&tree, fb.measurer());

    try expectBoxes(&tree, &.{ label, rest, words, beside }, &.{ .{ 0, 0, 25, 16 }, .{ 25, 0, 175, 16 }, .{ 0, 16, 40, 32 }, .{ 40, 16, 40, 32 } });
}

test "a word is as wide as the whole units between its ends in the text" {
    const fb = makeFallback();
    var tree = layout.LayoutTree.init(std.testing.allocator, 400, 300);
    defer tree.deinit();
    const root = try tree.addNode(.document, .{});
    const row = try child(&tree, root, .{ .display = .flex, .width = .{ .px = 1 } });
    const item = try child(&tree, row, .{});
    // Letters of 323.84 units: the second word is from 1619.2 to 3238.4.
    try tree.appendChild(item, try tree.addText("abcd efghi", .{ .font_size = 10.12 }));
    try layout.layoutTree(&tree, fb.measurer());
    try std.testing.expectEqual(@as(f32, 1619.0 / 64.0), tree.nodes.items[item].geom.border.w);
}

test "flex items do not shrink below their content unless they clip it" {
    const fb = makeFallback();
    var tree = layout.LayoutTree.init(std.testing.allocator, 400, 300);
    defer tree.deinit();
    const root = try tree.addNode(.document, .{});
    const row = try child(&tree, root, .{ .display = .flex, .width = .{ .px = 100 } });
    const keeps = try child(&tree, row, .{ .flex_basis = .{ .px = 90 } });
    const clips = try child(&tree, row, .{ .flex_basis = .{ .px = 90 }, .overflow_x = .hidden, .overflow_y = .hidden });
    for ([_]layout.NodeId{ keeps, clips }) |id| _ = try child(&tree, id, .{ .width = .{ .px = 80 }, .height = .{ .px = 10 } });
    // Factors below one leave the rest of the space free.
    const few = try child(&tree, root, .{ .display = .flex, .width = .{ .px = 100 } });
    const part = try child(&tree, few, .{ .flex_grow = 0.25, .flex_basis = .{ .px = 0 }, .height = .{ .px = 5 } });
    try layout.layoutTree(&tree, fb.measurer());
    try expectBoxes(&tree, &.{ keeps, clips, part }, &.{ .{ 0, 0, 80, 10 }, .{ 80, 0, 20, 10 }, .{ 0, 10, 25, 5 } });
}

test "a flex column fills its minimum height and passes heights on to nested boxes" {
    const fb = makeFallback();
    var tree = layout.LayoutTree.init(std.testing.allocator, 400, 300);
    defer tree.deinit();
    const root = try tree.addNode(.document, .{});
    const page = try child(&tree, root, .{ .display = .flex, .flex_direction = .column, .min_height = .{ .px = 200 } });
    const head = try child(&tree, page, .{ .height = .{ .px = 20 } });
    const main = try child(&tree, page, .{ .display = .flex, .flex_grow = 1, .flex_basis = .{ .px = 0 } });
    const side = try child(&tree, main, .{ .display = .flex, .flex_direction = .column, .justify_content = .space_between, .width = .{ .px = 60 } });
    const top = try child(&tree, side, .{ .height = .{ .px = 12 } });
    const bottom = try child(&tree, side, .{ .height = .{ .px = 12 } });
    try layout.layoutTree(&tree, fb.measurer());
    try expectBoxes(&tree, &.{ head, main, side, top, bottom }, &.{
        .{ 0, 0, 400, 20 }, .{ 0, 20, 400, 180 }, .{ 0, 20, 60, 180 }, .{ 0, 20, 60, 12 }, .{ 0, 188, 60, 12 },
    });
}

test "flex lines share, center and turn around the free space across them" {
    const fb = makeFallback();
    var tree = layout.LayoutTree.init(std.testing.allocator, 400, 300);
    defer tree.deinit();
    const root = try tree.addNode(.document, .{});
    var items: [3][2]layout.NodeId = undefined;
    for ([_]layout.LayoutStyle{
        .{ .display = .flex, .flex_wrap = .wrap, .width = .{ .px = 50 }, .height = .{ .px = 60 } },
        .{ .display = .flex, .flex_wrap = .wrap, .align_content = .center, .width = .{ .px = 50 }, .height = .{ .px = 60 } },
        .{ .display = .flex, .flex_wrap = .wrap_reverse, .width = .{ .px = 50 } },
    }, &items, 0..) |style, *pair, i| {
        const container = try child(&tree, root, style);
        for (pair) |*id| id.* = try child(&tree, container, .{
            .width = .{ .px = 40 },
            .height = if (i == 0) .auto else .{ .px = 10 },
        });
    }
    try layout.layoutTree(&tree, fb.measurer());
    try expectBoxes(&tree, &items[0], &.{ .{ 0, 0, 40, 30 }, .{ 0, 30, 40, 30 } });
    try expectBoxes(&tree, &items[1], &.{ .{ 0, 80, 40, 10 }, .{ 0, 90, 40, 10 } });
    try expectBoxes(&tree, &items[2], &.{ .{ 0, 130, 40, 10 }, .{ 0, 120, 40, 10 } });
}

test "free space goes to flex items in the units and the order that Chrome uses" {
    const fb = makeFallback();
    // The width of the row and of its items in units, as measured in Chrome.
    for ([_]struct { layout.JustifyContent, f32, []const f32, []const f32 }{
        .{ .normal, 0, &.{ 1, 1, 1 }, &.{ 2133, 2134, 2133 } },
        .{ .normal, 0, &.{ 1, 1, 1, 1, 1, 1, 1 }, &.{ 914, 915, 914, 915, 914, 914, 914 } },
        .{ .normal, 0, &.{ 1, 2, 4 }, &.{ 914, 1829, 3657 } },
        .{ .normal, 0, &.{ 1.5, 1, 1 }, &.{ 2743, 1828, 1829 } },
        .{ .space_between, 1001, &.{ 0, 0, 0 }, &.{ 0, 2700, 5399 } },
        .{ .space_around, 1001, &.{ 0, 0 }, &.{ 1099, 4299 } },
        .{ .space_evenly, 1001, &.{ 0, 0, 0 }, &.{ 849, 2699, 4550 } },
    }) |case| {
        const mode, const width, const factors, const expected = case;
        var tree = layout.LayoutTree.init(std.testing.allocator, 400, 300);
        defer tree.deinit();
        const root = try tree.addNode(.document, .{});
        const row = try child(&tree, root, .{ .display = .flex, .justify_content = mode, .width = .{ .px = 100 } });
        for (factors) |factor| _ = try child(&tree, row, .{ .flex_grow = factor, .flex_basis = .{ .px = width / 64 } });
        try layout.layoutTree(&tree, fb.measurer());
        for (tree.nodes.items[row].children.items, expected) |id, want| {
            const b = tree.nodes.items[id].geom.border;
            try std.testing.expectEqual(want, 64 * if (width == 0) b.w else b.x);
        }
    }
}

test "the tallest item of a flex row gives the others a height that their content refers to" {
    const fb = makeFallback();
    var tree = layout.LayoutTree.init(std.testing.allocator, 400, 300);
    defer tree.deinit();
    const root = try tree.addNode(.document, .{});
    const row = try child(&tree, root, .{ .display = .flex, .width = .{ .px = 100 } });
    _ = try child(&tree, row, .{ .width = .{ .px = 20 }, .height = .{ .px = 50 } });
    const side = try child(&tree, row, .{ .display = .flex, .flex_direction = .column, .justify_content = .space_between, .width = .{ .px = 30 } });
    const top = try child(&tree, side, .{ .height = .{ .px = 5 } });
    const bottom = try child(&tree, side, .{ .height = .{ .px = 5 } });
    const beside = try child(&tree, row, .{ .width = .{ .px = 10 } });
    const half = try child(&tree, beside, .{ .height = .{ .pct = 50 } });
    try layout.layoutTree(&tree, fb.measurer());
    try expectBoxes(&tree, &.{ side, top, bottom, beside, half }, &.{
        .{ 20, 0, 30, 50 }, .{ 20, 0, 30, 5 }, .{ 20, 45, 30, 5 }, .{ 50, 0, 10, 50 }, .{ 50, 0, 10, 25 },
    });
}

test "a flex item with a ratio takes its width from the height that a column gives it" {
    var tree = layout.LayoutTree.init(std.testing.allocator, 400, 1000);
    defer tree.deinit();
    const root = try tree.addNode(.document, .{});
    const column: layout.LayoutStyle = .{ .display = .flex, .flex_direction = .column, .align_items = .flex_start, .height = .{ .px = 200 } };
    const grown = try child(&tree, try child(&tree, root, column), .{ .aspect_ratio = 2, .flex_grow = 1 });
    const limited = try child(&tree, try child(&tree, root, column), .{ .aspect_ratio = 2, .flex_grow = 1, .max_width = .{ .px = 150 } });
    const image = try tree.addImage(1, 40, 20, .{ .flex_grow = 1 });
    try tree.appendChild(try child(&tree, root, column), image);
    const fb = makeFallback();
    const filled = try child(&tree, try child(&tree, root, column), .{ .aspect_ratio = 2 });
    _ = try child(&tree, filled, .{ .width = .{ .px = 50 }, .height = .{ .px = 60 } });
    const short: layout.LayoutStyle = .{ .display = .flex, .flex_direction = .column, .align_items = .flex_start, .height = .{ .px = 50 } };
    const shrunk = try child(&tree, try child(&tree, root, short), .{ .aspect_ratio = 2, .height = .{ .px = 80 } });
    try layout.layoutTree(&tree, fb.measurer());
    try expectBoxes(&tree, &.{ grown, limited, image, filled, shrunk }, &.{
        .{ 0, 0, 400, 200 }, .{ 0, 200, 150, 200 }, .{ 0, 400, 400, 200 }, .{ 0, 600, 120, 60 }, .{ 0, 800, 100, 50 },
    });
}
