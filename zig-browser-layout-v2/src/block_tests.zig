const std = @import("std");
const layout = @import("root.zig");

pub fn makeFallback() layout.FallbackMeasurer {
    return .{ .advance_ratio = 0.5 };
}

test "box model content-box vs border-box, min/max clamping, and img aspect ratio" {
    const allocator = std.testing.allocator;
    const fb = makeFallback();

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
    const clamped = try tree.addNode(.element, .{
        .width = .{ .px = 500 },
        .max_width = .{ .px = 180 },
        .height = .{ .px = 10 },
        .min_height = .{ .px = 40 },
    });
    const img = try tree.addImage(7, 400, 200, .{
        .width = .{ .px = 100 },
    });
    const img_h = try tree.addImage(8, 400, 200, .{
        .height = .{ .px = 60 },
    });

    try tree.appendChild(root, cbox);
    try tree.appendChild(root, bbox);
    try tree.appendChild(root, clamped);
    try tree.appendChild(root, img);
    try tree.appendChild(root, img_h);

    try layout.layoutTree(&tree, fb.measurer());

    try std.testing.expectApproxEqAbs(@as(f32, 200), tree.nodes.items[cbox].geom.content.w, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 230), tree.nodes.items[cbox].geom.border.w, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 130), tree.nodes.items[cbox].geom.border.h, 0.01);

    try std.testing.expectApproxEqAbs(@as(f32, 170), tree.nodes.items[bbox].geom.content.w, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 200), tree.nodes.items[bbox].geom.border.w, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 100), tree.nodes.items[bbox].geom.border.h, 0.01);

    try std.testing.expectApproxEqAbs(@as(f32, 180), tree.nodes.items[clamped].geom.content.w, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 40), tree.nodes.items[clamped].geom.content.h, 0.01);

    try std.testing.expectApproxEqAbs(@as(f32, 100), tree.nodes.items[img].geom.content.w, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 50), tree.nodes.items[img].geom.content.h, 0.01);

    try std.testing.expectApproxEqAbs(@as(f32, 120), tree.nodes.items[img_h].geom.content.w, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 60), tree.nodes.items[img_h].geom.content.h, 0.01);
}

test "vertical margin collapsing rules for siblings and parent-child" {
    try std.testing.expectApproxEqAbs(@as(f32, 30), layout.collapseVerticalMargins(20, 30), 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, -25), layout.collapseVerticalMargins(-10, -25), 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 15), layout.collapseVerticalMargins(25, -10), 0.01);

    const allocator = std.testing.allocator;
    const fb = makeFallback();
    var tree = layout.LayoutTree.init(allocator, 400, 400);
    defer tree.deinit();

    const root = try tree.addNode(.document, .{});
    const a = try tree.addNode(.element, .{
        .height = .{ .px = 40 },
        .margin = .{ .top = 10, .bottom = 30 },
    });
    const b = try tree.addNode(.element, .{
        .height = .{ .px = 50 },
        .margin = .{ .top = 20, .bottom = 10 },
    });
    // Mixed sign margin collapse: 10 + (-15) = -5
    const c = try tree.addNode(.element, .{
        .height = .{ .px = 30 },
        .margin = .{ .top = -15 },
    });

    try tree.appendChild(root, a);
    try tree.appendChild(root, b);
    try tree.appendChild(root, c);
    try layout.layoutTree(&tree, fb.measurer());

    const a_bot = tree.nodes.items[a].geom.border.bottom();
    const b_top = tree.nodes.items[b].geom.border.y;
    const b_bot = tree.nodes.items[b].geom.border.bottom();
    const c_top = tree.nodes.items[c].geom.border.y;

    try std.testing.expectApproxEqAbs(@as(f32, 30), b_top - a_bot, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, -5), c_top - b_bot, 0.01);
}

test "aspect-ratio width-driven, height-driven, box-sizing, min/max clamping, inline-block, and image" {
    const allocator = std.testing.allocator;
    const fb = makeFallback();

    var tree = layout.LayoutTree.init(allocator, 500, 600);
    defer tree.deinit();

    const doc = try tree.addNode(.document, .{});

    // 1. Width-driven content-box: width=200, ratio=2.0 -> height=100.
    const w_content = try tree.addNode(.element, .{
        .width = .{ .px = 200 },
        .aspect_ratio = 2.0,
    });

    // 2. Width-driven border-box with padding=10 on all sides: border_w=200, ratio=2.0 -> border_h=100, content_h=80.
    const w_border = try tree.addNode(.element, .{
        .box_sizing = .border_box,
        .width = .{ .px = 200 },
        .padding = .{ .top = 10, .bottom = 10, .left = 10, .right = 10 },
        .aspect_ratio = 2.0,
    });

    // 3. Height-driven with width: auto: height=100, ratio=1.5 -> width=150.
    const h_driven = try tree.addNode(.element, .{
        .height = .{ .px = 100 },
        .aspect_ratio = 1.5,
    });

    // 4. Min/max clamping on width-driven aspect-ratio: width=200, ratio=2.0 -> 100, clamped by max_height=60.
    const clamped = try tree.addNode(.element, .{
        .width = .{ .px = 200 },
        .max_height = .{ .px = 60 },
        .aspect_ratio = 2.0,
    });

    // 5. Inline-block height-driven aspect-ratio.
    const ib_row = try tree.addNode(.element, .{});
    const ib = try tree.addNode(.element, .{
        .display = .inline_block,
        .height = .{ .px = 50 },
        .aspect_ratio = 2.0,
    });

    // 6. Image with explicit CSS aspect_ratio overriding intrinsic 100x100 ratio.
    const img = try tree.addNode(.image, .{
        .width = .{ .px = 160 },
        .aspect_ratio = 4.0,
    });
    tree.nodes.items[img].intrinsic_width = 100;
    tree.nodes.items[img].intrinsic_height = 100;

    // 7. Invalid aspect-ratio (0, negative, NaN) safely ignored.
    const invalid_ar = try tree.addNode(.element, .{
        .width = .{ .px = 100 },
        .aspect_ratio = std.math.nan(f32),
    });

    try tree.appendChild(doc, w_content);
    try tree.appendChild(doc, w_border);
    try tree.appendChild(doc, h_driven);
    try tree.appendChild(doc, clamped);
    try tree.appendChild(doc, ib_row);
    try tree.appendChild(ib_row, ib);
    try tree.appendChild(doc, img);
    try tree.appendChild(doc, invalid_ar);

    try layout.layoutTree(&tree, fb.measurer());

    try std.testing.expectApproxEqAbs(@as(f32, 200), tree.nodes.items[w_content].geom.border.w, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 100), tree.nodes.items[w_content].geom.border.h, 0.01);

    try std.testing.expectApproxEqAbs(@as(f32, 200), tree.nodes.items[w_border].geom.border.w, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 100), tree.nodes.items[w_border].geom.border.h, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 80), tree.nodes.items[w_border].geom.content.h, 0.01);

    try std.testing.expectApproxEqAbs(@as(f32, 150), tree.nodes.items[h_driven].geom.border.w, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 100), tree.nodes.items[h_driven].geom.border.h, 0.01);

    try std.testing.expectApproxEqAbs(@as(f32, 60), tree.nodes.items[clamped].geom.border.h, 0.01);

    try std.testing.expectApproxEqAbs(@as(f32, 100), tree.nodes.items[ib].geom.border.w, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 50), tree.nodes.items[ib].geom.border.h, 0.01);

    try std.testing.expectApproxEqAbs(@as(f32, 160), tree.nodes.items[img].geom.border.w, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 40), tree.nodes.items[img].geom.border.h, 0.01);

    try std.testing.expectApproxEqAbs(@as(f32, 0), tree.nodes.items[invalid_ar].geom.border.h, 0.01);
}

test "hardening: resolveImageSize clamps driving axis first and overflow-clipping aspect-ratio containers clip" {
    const allocator = std.testing.allocator;
    const fb = makeFallback();

    // Finding #4: width: 200; max_width: 100; aspect_ratio: 2.0 -> 100 x 50 (not 100 x 100).
    const sz_w = layout.resolveImageSize(.{
        .width = .{ .px = 200 },
        .max_width = .{ .px = 100 },
        .aspect_ratio = 2.0,
    }, 400, 400, 500, 500);
    try std.testing.expectApproxEqAbs(@as(f32, 100), sz_w.w, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 50), sz_w.h, 0.01);

    // Height-driven: height: 200; max_height: 80; aspect_ratio: 2.0 -> 160 x 80.
    const sz_h = layout.resolveImageSize(.{
        .height = .{ .px = 200 },
        .max_height = .{ .px = 80 },
        .aspect_ratio = 2.0,
    }, 400, 400, 500, 500);
    try std.testing.expectApproxEqAbs(@as(f32, 160), sz_h.w, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 80), sz_h.h, 0.01);

    // Finding #11: aspect-ratio container with overflow_y: .scroll stays at ratio_h and scrolls.
    var tree = layout.LayoutTree.init(allocator, 400, 400);
    defer tree.deinit();
    const doc = try tree.addNode(.document, .{});
    const ar_scroll = try tree.addNode(.element, .{
        .width = .{ .px = 200 },
        .aspect_ratio = 2.0,
        .overflow_y = .scroll,
    });
    const tall_child = try tree.addNode(.element, .{ .width = .{ .px = 200 }, .height = .{ .px = 250 } });
    const ar_vis = try tree.addNode(.element, .{
        .width = .{ .px = 200 },
        .aspect_ratio = 2.0,
        .overflow_y = .visible,
    });
    const tall_child_2 = try tree.addNode(.element, .{ .width = .{ .px = 200 }, .height = .{ .px = 250 } });

    try tree.appendChild(doc, ar_scroll);
    try tree.appendChild(ar_scroll, tall_child);
    try tree.appendChild(doc, ar_vis);
    try tree.appendChild(ar_vis, tall_child_2);

    try layout.layoutTree(&tree, fb.measurer());

    try std.testing.expectApproxEqAbs(@as(f32, 100), tree.nodes.items[ar_scroll].geom.border.h, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 250), tree.nodes.items[ar_scroll].geom.scroll_size.h, 0.01);
    try std.testing.expect(layout.scrollBy(&tree, ar_scroll, 0, 200));
    try std.testing.expectApproxEqAbs(@as(f32, 150), tree.nodes.items[ar_scroll].scroll_y, 0.01);

    // Visible overflow still expands to fit tall content.
    try std.testing.expectApproxEqAbs(@as(f32, 250), tree.nodes.items[ar_vis].geom.border.h, 0.01);
}
