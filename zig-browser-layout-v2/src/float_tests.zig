const std = @import("std");
const layout = @import("root.zig");
const table_tests = @import("table_tests.zig");

const LayoutTree = layout.LayoutTree;
const FallbackMeasurer = layout.FallbackMeasurer;
const expectApprox = table_tests.expectApprox;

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
