const std = @import("std");
const block_tests = @import("block_tests.zig");
const layout = @import("root.zig");

const makeFallback = block_tests.makeFallback;

test "independent overflow-x and overflow-y clip rects, hit testing, and scroll bounds" {
    const allocator = std.testing.allocator;
    const fb = makeFallback();

    var tree = layout.LayoutTree.init(allocator, 400, 300);
    defer tree.deinit();

    const doc = try tree.addNode(.document, .{});
    // Clips X only (hidden), leaves Y visible.
    const x_clip = try tree.addNode(.element, .{
        .width = .{ .px = 100 },
        .height = .{ .px = 80 },
        .overflow_x = .hidden,
        .overflow_y = .visible,
    });
    const tall_wide = try tree.addNode(.element, .{
        .width = .{ .px = 220 },
        .height = .{ .px = 180 },
        .background_color = .{ .r = 50, .g = 100, .b = 150, .a = 255 },
    });

    // Clips Y only (scroll), leaves X visible.
    const y_scroll = try tree.addNode(.element, .{
        .width = .{ .px = 100 },
        .height = .{ .px = 80 },
        .overflow_x = .visible,
        .overflow_y = .scroll,
    });
    const tall_wide_2 = try tree.addNode(.element, .{
        .width = .{ .px = 220 },
        .height = .{ .px = 200 },
    });

    try tree.appendChild(doc, x_clip);
    try tree.appendChild(x_clip, tall_wide);
    try tree.appendChild(doc, y_scroll);
    try tree.appendChild(y_scroll, tall_wide_2);

    try layout.layoutTree(&tree, fb.measurer());

    // x_clip's child has a clip rect bounded in X [0..100] and unbounded in Y.
    const clip_x = tree.nodes.items[tall_wide].geom.clip orelse return error.TestUnexpectedResult;
    try std.testing.expectApproxEqAbs(@as(f32, 0), clip_x.x, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 100), clip_x.w, 0.01);
    try std.testing.expect(clip_x.y <= -1.0e5);
    try std.testing.expect(clip_x.h >= 1.0e6);

    // Hit test on tall_wide: x=150 (clipped out horizontally) misses, while x=50, y=150 (overflowing vertically) hits!
    const miss_x = layout.hitTest(&tree, 150, 40);
    try std.testing.expect(miss_x == null or miss_x.?.node_id != tall_wide);
    const hit_vis_y = layout.hitTest(&tree, 50, 150);
    try std.testing.expect(hit_vis_y != null);
    try std.testing.expectEqual(tall_wide, hit_vis_y.?.node_id);

    // y_scroll only scrolls vertically; horizontal delta is ignored (overflow_x is visible).
    try std.testing.expect(layout.scrollBy(&tree, y_scroll, 80, 60));
    try std.testing.expectApproxEqAbs(@as(f32, 0), tree.nodes.items[y_scroll].scroll_x, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 60), tree.nodes.items[y_scroll].scroll_y, 0.01);
    // Max scroll_y = 200 - 80 = 120.
    try std.testing.expect(layout.scrollBy(&tree, y_scroll, 50, 500));
    try std.testing.expectApproxEqAbs(@as(f32, 0), tree.nodes.items[y_scroll].scroll_x, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 120), tree.nodes.items[y_scroll].scroll_y, 0.01);

    // x_clip is hidden on X and visible on Y, so scrollBy cannot scroll either axis.
    try std.testing.expect(!layout.scrollBy(&tree, x_clip, 40, 40));

    // Nested orthogonal clips (outer X-hidden, inner Y-hidden) intersect to a bounded 2D clip rect.
    var ntree = layout.LayoutTree.init(allocator, 400, 300);
    defer ntree.deinit();
    const ndoc = try ntree.addNode(.document, .{});
    const outer_x = try ntree.addNode(.element, .{
        .width = .{ .px = 120 },
        .height = .{ .px = 200 },
        .overflow_x = .hidden,
        .overflow_y = .visible,
    });
    const inner_y = try ntree.addNode(.element, .{
        .width = .{ .px = 200 },
        .height = .{ .px = 90 },
        .overflow_x = .visible,
        .overflow_y = .hidden,
    });
    const leaf = try ntree.addNode(.element, .{ .width = .{ .px = 250 }, .height = .{ .px = 250 } });
    try ntree.appendChild(ndoc, outer_x);
    try ntree.appendChild(outer_x, inner_y);
    try ntree.appendChild(inner_y, leaf);
    try layout.layoutTree(&ntree, fb.measurer());

    const leaf_clip = ntree.nodes.items[leaf].geom.clip orelse return error.TestUnexpectedResult;
    try std.testing.expectApproxEqAbs(@as(f32, 0), leaf_clip.x, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 120), leaf_clip.w, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 0), leaf_clip.y, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 90), leaf_clip.h, 0.01);
}

test "absolutely positioned boxes extend the scroll container that holds their containing block" {
    const Case = struct {
        scroller: layout.LayoutStyle = .{},
        middle: layout.LayoutStyle = .{},
        leaf: layout.LayoutStyle,
        /// Content size of the 100x80 scroller.
        w: f32 = 100,
        h: f32 = 80,
    };
    const abs = layout.LayoutStyle{
        .position = .absolute,
        .top = .{ .px = 300 },
        .left = .{ .px = 150 },
        .width = .{ .px = 20 },
        .height = .{ .px = 50 },
    };
    const with = struct {
        fn f(base: layout.LayoutStyle, comptime field: []const u8, value: anytype) layout.LayoutStyle {
            var s = base;
            @field(s, field) = value;
            return s;
        }
    }.f;
    const relative = layout.LayoutStyle{ .position = .relative };
    const cases = [_]Case{
        .{ .scroller = relative, .leaf = abs, .w = 170, .h = 350 },
        .{ .middle = relative, .leaf = abs, .w = 170, .h = 350 },
        // The containing block is outside the scroller.
        .{ .leaf = abs },
        // A clip between the box and its containing block does not apply to it.
        .{ .scroller = relative, .middle = .{ .overflow_x = .hidden, .overflow_y = .hidden }, .leaf = abs, .w = 170, .h = 350 },
        .{ .scroller = relative, .middle = .{ .position = .relative, .overflow_x = .hidden, .overflow_y = .hidden }, .leaf = abs },
        // An empty box, one before the start edges, and one fixed to the viewport do not count.
        .{ .scroller = relative, .leaf = with(abs, "width", layout.Length{ .px = 0 }) },
        .{ .scroller = relative, .leaf = with(abs, "left", layout.Length{ .px = -50 }) },
        .{ .scroller = relative, .leaf = with(abs, "position", .fixed) },
    };
    const fb = makeFallback();
    for (cases, 0..) |case, i| {
        errdefer std.debug.print("case {d}\n", .{i});
        var tree = layout.LayoutTree.init(std.testing.allocator, 400, 300);
        defer tree.deinit();
        const doc = try tree.addNode(.document, .{});
        var scroller_style = case.scroller;
        scroller_style.width = .{ .px = 100 };
        scroller_style.height = .{ .px = 80 };
        scroller_style.overflow_x = .auto;
        scroller_style.overflow_y = .auto;
        const scroller = try tree.addNode(.element, scroller_style);
        const middle = try tree.addNode(.element, case.middle);
        const leaf = try tree.addNode(.element, case.leaf);
        try tree.appendChild(doc, scroller);
        try tree.appendChild(scroller, middle);
        try tree.appendChild(middle, leaf);
        try layout.layoutTree(&tree, fb.measurer());
        const size = tree.nodes.items[scroller].geom.scroll_size;
        try std.testing.expectApproxEqAbs(case.w, size.w, 0.01);
        try std.testing.expectApproxEqAbs(case.h, size.h, 0.01);
    }
}
