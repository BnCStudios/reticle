const std = @import("std");
const block_tests = @import("block_tests.zig");
const layout = @import("root.zig");

const makeFallback = block_tests.makeFallback;

test "positioning, z-index stacking contexts, DisplayList, hitTest, and scrollBy" {
    const allocator = std.testing.allocator;
    const fb = makeFallback();
    var tree = layout.LayoutTree.init(allocator, 400, 300);
    defer tree.deinit();

    const root = try tree.addNode(.document, .{ .height = .{ .px = 300 }, .background_color = layout.Color.white });

    const back = try tree.addNode(.element, .{
        .position = .absolute,
        .z_index = 1,
        .left = .{ .px = 20 },
        .top = .{ .px = 20 },
        .width = .{ .px = 100 },
        .height = .{ .px = 100 },
        .background_color = .{ .r = 255, .g = 0, .b = 0, .a = 255 },
        .border_radius = 8,
    });
    const front = try tree.addNode(.element, .{
        .position = .absolute,
        .z_index = 10,
        .left = .{ .px = 40 },
        .top = .{ .px = 40 },
        .width = .{ .px = 100 },
        .height = .{ .px = 100 },
        .opacity = 0.8,
        .background_color = .{ .r = 0, .g = 0, .b = 255, .a = 255 },
    });
    tree.nodes.items[front].interactive = true;

    const fixed_bar = try tree.addNode(.element, .{
        .position = .fixed,
        .z_index = 50,
        .bottom = .{ .px = 0 },
        .left = .{ .px = 0 },
        .width = .{ .px = 400 },
        .height = .{ .px = 30 },
        .background_color = .{ .r = 30, .g = 30, .b = 30, .a = 255 },
    });

    const scroller = try tree.addNode(.element, .{
        .overflow_y = .scroll,
        .position = .absolute,
        .left = .{ .px = 200 },
        .top = .{ .px = 10 },
        .width = .{ .px = 100 },
        .height = .{ .px = 80 },
    });
    const tall = try tree.addNode(.element, .{
        .height = .{ .px = 240 },
        .background_color = .{ .r = 0, .g = 200, .b = 0, .a = 255 },
    });
    try tree.appendChild(scroller, tall);

    try tree.appendChild(root, front);
    try tree.appendChild(root, back);
    try tree.appendChild(root, fixed_bar);
    try tree.appendChild(root, scroller);

    try layout.layoutTree(&tree, fb.measurer());

    try std.testing.expectApproxEqAbs(@as(f32, 270), tree.nodes.items[fixed_bar].geom.border.y, 0.01);

    // Hit-test inside overlapping region returns `front` (z=10) even though `front` was earlier in DOM.
    const hit_overlap = layout.hitTest(&tree, 60, 60) orelse return error.TestUnexpectedResult;
    try std.testing.expectEqual(front, hit_overlap.node_id);
    try std.testing.expect(hit_overlap.interactive);

    // Hit-test inside `back`-only corner returns `back`.
    const hit_back = layout.hitTest(&tree, 25, 25) orelse return error.TestUnexpectedResult;
    try std.testing.expectEqual(back, hit_back.node_id);

    // Hit-test clipped outside scroller does not return `tall`.
    const hit_outside = layout.hitTest(&tree, 250, 150) orelse return error.TestUnexpectedResult;
    try std.testing.expectEqual(root, hit_outside.node_id);

    // Scroll clamping on scroller: max_sy = 240 - 80 = 160.
    try std.testing.expect(layout.scrollBy(&tree, scroller, 0, 50));
    try std.testing.expectApproxEqAbs(@as(f32, 50), tree.nodes.items[scroller].scroll_y, 0.01);
    try std.testing.expect(layout.scrollBy(&tree, scroller, 0, 500));
    try std.testing.expectApproxEqAbs(@as(f32, 160), tree.nodes.items[scroller].scroll_y, 0.01);

    // Verify DisplayList contains balanced push/pop clip and opacity plus expected draw kinds.
    var list = layout.DisplayList.init(allocator);
    defer list.deinit();
    try layout.buildDisplayList(&tree, &list);

    var clip_balance: i32 = 0;
    var opacity_balance: i32 = 0;
    var saw_rounded = false;
    for (list.commands.items) |cmd| {
        switch (cmd.kind) {
            .push_clip => clip_balance += 1,
            .pop_clip => clip_balance -= 1,
            .push_opacity => opacity_balance += 1,
            .pop_opacity => opacity_balance -= 1,
            .rounded_rect => saw_rounded = true,
            else => {},
        }
    }
    try std.testing.expectEqual(@as(i32, 0), clip_balance);
    try std.testing.expectEqual(@as(i32, 0), opacity_balance);
    try std.testing.expect(saw_rounded);
}

test "position sticky clamps within scroll container and viewport without breaking other positions" {
    const allocator = std.testing.allocator;
    const fb = makeFallback();

    var tree = layout.LayoutTree.init(allocator, 400, 300);
    defer tree.deinit();

    const doc = try tree.addNode(.document, .{});
    const scroller = try tree.addNode(.element, .{
        .width = .{ .px = 200 },
        .height = .{ .px = 100 },
        .overflow_x = .auto,
        .overflow_y = .auto,
    });
    const top_spacer = try tree.addNode(.element, .{ .width = .{ .px = 200 }, .height = .{ .px = 40 } });
    // Containing block for sticky header: height 160 (y = 40..200 in scroll coords)
    const section = try tree.addNode(.element, .{ .width = .{ .px = 200 }, .height = .{ .px = 160 } });
    const sticky_top = try tree.addNode(.element, .{
        .position = .sticky,
        .top = .{ .px = 10 },
        .width = .{ .px = 180 },
        .height = .{ .px = 30 },
        .background_color = .{ .r = 10, .g = 20, .b = 30, .a = 255 },
    });
    const rel_child = try tree.addNode(.element, .{
        .position = .relative,
        .top = .{ .px = 5 },
        .left = .{ .px = 6 },
        .width = .{ .px = 100 },
        .height = .{ .px = 20 },
    });
    const abs_child = try tree.addNode(.element, .{
        .position = .absolute,
        .top = .{ .px = 12 },
        .left = .{ .px = 14 },
        .width = .{ .px = 40 },
        .height = .{ .px = 20 },
    });
    const fixed_child = try tree.addNode(.element, .{
        .position = .fixed,
        .top = .{ .px = 8 },
        .left = .{ .px = 250 },
        .width = .{ .px = 50 },
        .height = .{ .px = 20 },
    });
    const bottom_spacer = try tree.addNode(.element, .{ .width = .{ .px = 200 }, .height = .{ .px = 200 } });

    try tree.appendChild(doc, scroller);
    try tree.appendChild(doc, fixed_child);
    try tree.appendChild(scroller, top_spacer);
    try tree.appendChild(scroller, section);
    try tree.appendChild(scroller, bottom_spacer);
    try tree.appendChild(section, sticky_top);
    try tree.appendChild(section, rel_child);
    try tree.appendChild(section, abs_child);

    try layout.layoutTree(&tree, fb.measurer());

    // Before scrolling: sticky_top sits at its normal flow position y = 40.
    try std.testing.expectApproxEqAbs(@as(f32, 40), tree.nodes.items[sticky_top].geom.border.y, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 0), tree.nodes.items[sticky_top].geom.sticky_dy, 0.01);
    // Relative, absolute, and fixed siblings stay intact.
    try std.testing.expectApproxEqAbs(@as(f32, 75), tree.nodes.items[rel_child].geom.border.y, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 6), tree.nodes.items[rel_child].geom.border.x, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 12), tree.nodes.items[abs_child].geom.border.y, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 8), tree.nodes.items[fixed_child].geom.border.y, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 250), tree.nodes.items[fixed_child].geom.border.x, 0.01);

    // Scroll down by 80px: scroll port is [80..180], sticky wants y = 80 + 10 = 90 (visual y = 10).
    try std.testing.expect(layout.scrollBy(&tree, scroller, 0, 80));
    try std.testing.expectApproxEqAbs(@as(f32, 50), tree.nodes.items[sticky_top].geom.sticky_dy, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 90), tree.nodes.items[sticky_top].geom.border.y, 0.01);

    // Hit test at visual y = 20 (inside stuck box [10..40]) hits sticky_top.
    const hit_stuck = layout.hitTest(&tree, 50, 20);
    try std.testing.expect(hit_stuck != null);
    try std.testing.expectEqual(sticky_top, hit_stuck.?.node_id);

    // Scroll down further to scroll_y = 180: section bottom is 200, sticky height is 30 -> clamped at y = 170 (sticky_dy = 130).
    try std.testing.expect(layout.scrollBy(&tree, scroller, 0, 100));
    try std.testing.expectApproxEqAbs(@as(f32, 180), tree.nodes.items[scroller].scroll_y, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 130), tree.nodes.items[sticky_top].geom.sticky_dy, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 170), tree.nodes.items[sticky_top].geom.border.y, 0.01);

    // Scroll back to 0: sticky offset resets cleanly to 0.
    try std.testing.expect(layout.scrollBy(&tree, scroller, 0, -500));
    try std.testing.expectApproxEqAbs(@as(f32, 0), tree.nodes.items[sticky_top].geom.sticky_dy, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 40), tree.nodes.items[sticky_top].geom.border.y, 0.01);

    // Horizontal left/right and bottom sticky clamping inside a 2D scroll container.
    var htree = layout.LayoutTree.init(allocator, 400, 300);
    defer htree.deinit();
    const hdoc = try htree.addNode(.document, .{});
    const hscroll = try htree.addNode(.element, .{
        .width = .{ .px = 100 },
        .height = .{ .px = 100 },
        .overflow_x = .scroll,
        .overflow_y = .scroll,
    });
    const wide_cb = try htree.addNode(.element, .{
        .width = .{ .px = 300 },
        .height = .{ .px = 300 },
    });
    const hspacer = try htree.addNode(.element, .{
        .width = .{ .px = 300 },
        .height = .{ .px = 120 },
    });
    const sticky_left_bottom = try htree.addNode(.element, .{
        .position = .sticky,
        .left = .{ .px = 10 },
        .bottom = .{ .px = 15 },
        .margin = .{ .left = 20 },
        .width = .{ .px = 40 },
        .height = .{ .px = 20 },
    });
    try htree.appendChild(hdoc, hscroll);
    try htree.appendChild(hscroll, wide_cb);
    try htree.appendChild(wide_cb, hspacer);
    try htree.appendChild(wide_cb, sticky_left_bottom);

    try layout.layoutTree(&htree, fb.measurer());
    // At scroll (0, 0), normal flow y = 120, height = 20 (bottom = 140) > port_bottom - 15 (85) -> shifts up to y = 65 (sticky_dy = -55).
    try std.testing.expectApproxEqAbs(@as(f32, 65), htree.nodes.items[sticky_left_bottom].geom.border.y, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 20), htree.nodes.items[sticky_left_bottom].geom.border.x, 0.01);

    // Scroll right by 50px: port_left = 50 -> sticky_left clamps x to 50 + 10 = 60 (sticky_dx = 40).
    try std.testing.expect(layout.scrollBy(&htree, hscroll, 50, 0));
    try std.testing.expectApproxEqAbs(@as(f32, 40), htree.nodes.items[sticky_left_bottom].geom.sticky_dx, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 60), htree.nodes.items[sticky_left_bottom].geom.border.x, 0.01);
}

test "hardening: sticky direct scroller child, fixed descendant preservation, and opposing insets" {
    const allocator = std.testing.allocator;
    const fb = makeFallback();

    // 1. Direct sticky child of a scroll container sticks across full scroll_size,
    // while a sticky child of an intermediate section is still bounded by that section.
    var tree = layout.LayoutTree.init(allocator, 400, 300);
    defer tree.deinit();

    const doc = try tree.addNode(.document, .{});
    const scroller = try tree.addNode(.element, .{
        .width = .{ .px = 200 },
        .height = .{ .px = 100 },
        .overflow_y = .scroll,
    });
    const direct_sticky = try tree.addNode(.element, .{
        .position = .sticky,
        .top = .{ .px = 5 },
        .width = .{ .px = 200 },
        .height = .{ .px = 20 },
    });
    const fixed_inside_sticky = try tree.addNode(.element, .{
        .position = .fixed,
        .top = .{ .px = 12 },
        .left = .{ .px = 300 },
        .width = .{ .px = 40 },
        .height = .{ .px = 20 },
    });
    const tall_body = try tree.addNode(.element, .{
        .width = .{ .px = 200 },
        .height = .{ .px = 380 },
    });

    try tree.appendChild(doc, scroller);
    try tree.appendChild(scroller, direct_sticky);
    try tree.appendChild(direct_sticky, fixed_inside_sticky);
    try tree.appendChild(scroller, tall_body);

    try layout.layoutTree(&tree, fb.measurer());
    // At scroll_y = 0, orig.y = 0 < top_limit (5), so direct_sticky starts stuck at y = 5.
    try std.testing.expectApproxEqAbs(@as(f32, 5), tree.nodes.items[direct_sticky].geom.border.y, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 12), tree.nodes.items[fixed_inside_sticky].geom.border.y, 0.01);

    // Scroll down 200px (well past scroller's 100px viewport height): direct_sticky must stick at y = 205.
    try std.testing.expect(layout.scrollBy(&tree, scroller, 0, 200));
    try std.testing.expectApproxEqAbs(@as(f32, 205), tree.nodes.items[direct_sticky].geom.border.y, 0.01);
    // Fixed descendant inside sticky must NOT be displaced by sticky shift.
    try std.testing.expectApproxEqAbs(@as(f32, 12), tree.nodes.items[fixed_inside_sticky].geom.border.y, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 300), tree.nodes.items[fixed_inside_sticky].geom.border.x, 0.01);

    // Scroll back to 0: direct_sticky returns to y = 5, fixed descendant still stays at y = 12.
    try std.testing.expect(layout.scrollBy(&tree, scroller, 0, -200));
    try std.testing.expectApproxEqAbs(@as(f32, 5), tree.nodes.items[direct_sticky].geom.border.y, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 12), tree.nodes.items[fixed_inside_sticky].geom.border.y, 0.01);

    // 2. Opposing sticky insets (both top & bottom, and oversized element rule).
    var otree = layout.LayoutTree.init(allocator, 400, 300);
    defer otree.deinit();
    const odoc = try otree.addNode(.document, .{});
    const oscroll = try otree.addNode(.element, .{
        .width = .{ .px = 100 },
        .height = .{ .px = 100 },
        .overflow_y = .scroll,
    });
    const sp1 = try otree.addNode(.element, .{ .width = .{ .px = 100 }, .height = .{ .px = 150 } });
    const both_tb = try otree.addNode(.element, .{
        .position = .sticky,
        .top = .{ .px = 10 },
        .bottom = .{ .px = 10 },
        .width = .{ .px = 100 },
        .height = .{ .px = 20 },
    });
    const sp2 = try otree.addNode(.element, .{ .width = .{ .px = 100 }, .height = .{ .px = 200 } });
    try otree.appendChild(odoc, oscroll);
    try otree.appendChild(oscroll, sp1);
    try otree.appendChild(oscroll, both_tb);
    try otree.appendChild(oscroll, sp2);

    try layout.layoutTree(&otree, fb.measurer());
    // At scroll_y = 0, orig.y = 150 > bottom_limit (100 - 10 - 20 = 70): sticks to bottom at y = 70!
    try std.testing.expectApproxEqAbs(@as(f32, 70), otree.nodes.items[both_tb].geom.border.y, 0.01);

    // At scroll_y = 200, orig.y = 150 < top_limit (200 + 10 = 210): sticks to top at y = 210!
    try std.testing.expect(layout.scrollBy(&otree, oscroll, 0, 200));
    try std.testing.expectApproxEqAbs(@as(f32, 210), otree.nodes.items[both_tb].geom.border.y, 0.01);

    // Oversized sticky element (h=120 > scrollport.h=100 - top 10 - bottom 10): top takes precedence, bottom ignored.
    var big_tree = layout.LayoutTree.init(allocator, 400, 300);
    defer big_tree.deinit();
    const bdoc = try big_tree.addNode(.document, .{});
    const bscroll = try big_tree.addNode(.element, .{
        .width = .{ .px = 100 },
        .height = .{ .px = 100 },
        .overflow_y = .scroll,
    });
    const bsp = try big_tree.addNode(.element, .{ .width = .{ .px = 100 }, .height = .{ .px = 40 } });
    const big_sticky = try big_tree.addNode(.element, .{
        .position = .sticky,
        .top = .{ .px = 10 },
        .bottom = .{ .px = 10 },
        .width = .{ .px = 100 },
        .height = .{ .px = 120 },
    });
    const bsp2 = try big_tree.addNode(.element, .{ .width = .{ .px = 100 }, .height = .{ .px = 200 } });
    try big_tree.appendChild(bdoc, bscroll);
    try big_tree.appendChild(bscroll, bsp);
    try big_tree.appendChild(bscroll, big_sticky);
    try big_tree.appendChild(bscroll, bsp2);
    try layout.layoutTree(&big_tree, fb.measurer());
    // At scroll_y = 0, orig.y = 40 >= top_limit (10); bottom is ignored because oversized, so stays at y = 40.
    try std.testing.expectApproxEqAbs(@as(f32, 40), big_tree.nodes.items[big_sticky].geom.border.y, 0.01);
    // Scroll down 60: top_limit = 70 > orig.y (40) -> sticks to top at y = 70.
    try std.testing.expect(layout.scrollBy(&big_tree, bscroll, 0, 60));
    try std.testing.expectApproxEqAbs(@as(f32, 70), big_tree.nodes.items[big_sticky].geom.border.y, 0.01);
}

fn expectBorders(tree: *layout.LayoutTree, ids: []const layout.NodeId, expected: []const [4]f32) !void {
    const fb = makeFallback();
    try layout.layoutTree(tree, fb.measurer());
    for (ids, expected) |id, want| {
        const b = tree.nodes.items[id].geom.border;
        try std.testing.expectEqual(want, [4]f32{ b.x, b.y, b.w, b.h });
    }
}

test "an absolute image keeps its size between insets and is aligned there" {
    var tree = layout.LayoutTree.init(std.testing.allocator, 400, 300);
    defer tree.deinit();
    const root = try tree.addNode(.document, .{});
    const container = try tree.addNode(.element, .{ .position = .relative, .width = .{ .px = 100 }, .height = .{ .px = 60 } });
    try tree.appendChild(root, container);
    const zero: layout.Length = .{ .px = 0 };
    const plain: layout.LayoutStyle = .{ .position = .absolute, .left = zero, .right = zero, .top = zero, .bottom = zero };
    var centred = plain;
    centred.margin = .{ .left = 0, .right = 0, .top = 0, .bottom = 0 };
    centred.align_self = .center;
    centred.justify_self = .end;
    var ids: [2]layout.NodeId = undefined;
    for (&ids, [_]layout.LayoutStyle{ plain, centred }) |*id, style| {
        id.* = try tree.addImage(1, 40, 20, style);
        try tree.appendChild(container, id.*);
    }
    try expectBorders(&tree, &ids, &.{ .{ 0, 0, 40, 20 }, .{ 60, 20, 40, 20 } });
}

test "limits of the height decide how wide an image makes the container around it" {
    var tree = layout.LayoutTree.init(std.testing.allocator, 400, 300);
    defer tree.deinit();
    const root = try tree.addNode(.document, .{});
    const expected = [_]struct { layout.LayoutStyle, f32 }{
        .{ .{ .min_height = .{ .px = 30 } }, 60 },
        .{ .{ .max_height = .{ .px = 10 } }, 20 },
        .{ .{ .height = .{ .px = 15 }, .max_height = .{ .px = 5 } }, 10 },
        .{ .{ .max_height = .{ .px = 10 }, .min_width = .{ .px = 25 } }, 25 },
    };
    var ids: [expected.len]layout.NodeId = undefined;
    for (&ids, expected) |*id, case| {
        id.* = try tree.addNode(.element, .{ .display = .grid, .width = .min_content });
        try tree.appendChild(root, id.*);
        try tree.appendChild(id.*, try tree.addImage(1, 40, 20, case[0]));
    }
    const fb = makeFallback();
    try layout.layoutTree(&tree, fb.measurer());
    for (ids, expected) |id, case| try std.testing.expectEqual(case[1], tree.nodes.items[id].geom.border.w);
}

test "absolute children of a grid run out of memory without a trace" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, struct {
        fn run(allocator: std.mem.Allocator) !void {
            const fb = makeFallback();
            var tree = layout.LayoutTree.init(allocator, 400, 300);
            defer tree.deinit();
            const root = try tree.addNode(.document, .{});
            const grid = try tree.addNode(.element, .{ .display = .grid, .inline_level = true, .position = .relative });
            try tree.appendChild(root, grid);
            const zero: layout.Length = .{ .px = 0 };
            for (0..3) |i| {
                const id = try tree.addNode(.element, if (i == 0) .{ .width = .{ .px = 30 }, .height = .{ .px = 10 } } else .{ .position = .absolute, .left = zero, .right = zero, .grid_column_start = 1 });
                try tree.appendChild(grid, id);
            }
            try layout.layoutTree(&tree, fb.measurer());
            try layout.layoutTree(&tree, fb.measurer());
        }
    }.run, .{});
}
