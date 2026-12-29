const std = @import("std");
const layout = @import("root.zig");

const FallbackMeasurer = layout.FallbackMeasurer;
const LayoutTree = layout.LayoutTree;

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
