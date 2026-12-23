const std = @import("std");
const layout = @import("root.zig");

fn makeFallback() layout.FallbackMeasurer {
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

test "inline word wrapping, text-align center/right, and fontV1Measurer adapter" {
    const allocator = std.testing.allocator;
    const fb = makeFallback();
    var tree = layout.LayoutTree.init(allocator, 200, 400);
    defer tree.deinit();

    const root = try tree.addNode(.document, .{});
    // With advance_ratio=0.5 and font_size=16, each char is 8px.
    // "hello world again" -> 5*8 + 8 + 5*8 + 8 + 5*8 = 136px; inside 100px wraps to 2 lines.
    const p_wrap = try tree.addNode(.element, .{
        .width = .{ .px = 100 },
        .line_height = 20,
    });
    const t_wrap = try tree.addText("hello world again", .{ .font_size = 16, .line_height = 20 });
    try tree.appendChild(p_wrap, t_wrap);

    const p_right = try tree.addNode(.element, .{
        .width = .{ .px = 200 },
        .text_align = .right,
    });
    const t_right = try tree.addText("hi", .{ .font_size = 16 });
    try tree.appendChild(p_right, t_right);

    const p_center = try tree.addNode(.element, .{
        .width = .{ .px = 200 },
        .text_align = .center,
    });
    const t_center = try tree.addText("abcd", .{ .font_size = 16 });
    try tree.appendChild(p_center, t_center);

    try tree.appendChild(root, p_wrap);
    try tree.appendChild(root, p_right);
    try tree.appendChild(root, p_center);

    try layout.layoutTree(&tree, fb.measurer());

    try std.testing.expectApproxEqAbs(@as(f32, 40), tree.nodes.items[p_wrap].geom.content.h, 0.01);

    // Find "hi" (width 16px) right-aligned in 200px -> x = 184.
    var found_hi = false;
    var found_abcd = false;
    for (tree.line_runs.items) |run| {
        if (std.mem.eql(u8, run.text, "hi")) {
            found_hi = true;
            try std.testing.expectApproxEqAbs(@as(f32, 184), run.x, 0.01);
        }
        if (std.mem.eql(u8, run.text, "abcd")) {
            found_abcd = true;
            // width 32px centered in 200px -> x = 84.
            try std.testing.expectApproxEqAbs(@as(f32, 84), run.x, 0.01);
        }
    }
    try std.testing.expect(found_hi);
    try std.testing.expect(found_abcd);

    // Verify comptime fontV1Measurer adapter compiles and returns positive width.
    const FakeFont = struct { scale: f32 = 0.5 };
    const fake_fn = struct {
        fn measure(f: FakeFont, text: []const u8, qp: u16) struct { width: f32, ascent: f32, descent: f32, line_height: f32 } {
            const px = @as(f32, @floatFromInt(qp)) * 0.25;
            return .{
                .width = @as(f32, @floatFromInt(text.len)) * px * f.scale,
                .ascent = px * 0.8,
                .descent = -px * 0.2,
                .line_height = px * 1.2,
            };
        }
    }.measure;
    const ff: FakeFont = .{};
    const m_adapter = layout.fontV1Measurer(FakeFont, fake_fn, &ff);
    const metrics = m_adapter.measure("test", 16.0);
    try std.testing.expectApproxEqAbs(@as(f32, 32.0), metrics.width, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 3.2), metrics.descent, 0.01);
}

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

test "CSS grid repeat(), fr, px, spans, gaps, and table layout" {
    const allocator = std.testing.allocator;
    const fb = makeFallback();

    const cols = try layout.parseTrackList(allocator, "100px repeat(2, 1fr)");
    defer allocator.free(cols);
    try std.testing.expectEqual(@as(usize, 3), cols.len);

    var tree = layout.LayoutTree.init(allocator, 520, 600);
    defer tree.deinit();
    const root = try tree.addNode(.document, .{});

    // 520px - 2*10px gaps = 500px; col0=100px, col1=200px, col2=200px.
    const grid_node = try tree.addNode(.element, .{
        .display = .grid,
        .width = .{ .px = 520 },
        .grid_template_columns = cols,
        .column_gap = 10,
        .row_gap = 10,
    });
    const c1 = try tree.addNode(.element, .{ .height = .{ .px = 40 } });
    const c2 = try tree.addNode(.element, .{ .height = .{ .px = 50 }, .grid_column_span = 2 });
    try tree.appendChild(grid_node, c1);
    try tree.appendChild(grid_node, c2);

    // Table with 2 rows x 2 cols; row 1 cell 1 taller than cell 2.
    const tbl = try tree.addNode(.element, .{ .display = .table, .width = .{ .px = 400 } });
    const tr = try tree.addNode(.element, .{ .display = .table_row });
    const td1 = try tree.addNode(.element, .{ .display = .table_cell, .width = .{ .px = 120 }, .height = .{ .px = 60 } });
    const td2 = try tree.addNode(.element, .{ .display = .table_cell, .height = .{ .px = 20 } });
    try tree.appendChild(tr, td1);
    try tree.appendChild(tr, td2);
    try tree.appendChild(tbl, tr);

    try tree.appendChild(root, grid_node);
    try tree.appendChild(root, tbl);

    try layout.layoutTree(&tree, fb.measurer());

    try std.testing.expectApproxEqAbs(@as(f32, 100), tree.nodes.items[c1].geom.border.w, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 110), tree.nodes.items[c2].geom.border.x, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 410), tree.nodes.items[c2].geom.border.w, 0.01);

    try std.testing.expectApproxEqAbs(@as(f32, 120), tree.nodes.items[td1].geom.border.w, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 280), tree.nodes.items[td2].geom.border.w, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 60), tree.nodes.items[td2].geom.border.h, 0.01);
}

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

test "cycle prevention, invalid track specs, and OOM sweep leave zero leaks" {
    const base = std.testing.allocator;
    const fb = makeFallback();

    try std.testing.expectError(error.InvalidTrackSpec, layout.parseTrackList(base, "repeat(0, 1fr)"));
    try std.testing.expectError(error.InvalidTrackSpec, layout.parseTrackList(base, "10em"));

    var cycle_tree = layout.LayoutTree.init(base, 400, 300);
    defer cycle_tree.deinit();
    const a = try cycle_tree.addNode(.document, .{});
    const b = try cycle_tree.addNode(.element, .{});
    try cycle_tree.appendChild(a, b);
    try std.testing.expectError(error.InvalidNode, cycle_tree.appendChild(b, a));
    try std.testing.expectError(error.InvalidNode, cycle_tree.appendChild(a, a));

    // FailingAllocator sweep across layout + DisplayList emission.
    var fail_idx: usize = 0;
    while (fail_idx < 48) : (fail_idx += 1) {
        var failing = std.testing.FailingAllocator.init(base, .{ .fail_index = fail_idx });
        const alloc = failing.allocator();
        var t = layout.LayoutTree.init(alloc, 400, 300);
        defer t.deinit();

        const r = t.addNode(.document, .{ .display = .flex, .column_gap = 8 }) catch |err| {
            try std.testing.expectEqual(error.OutOfMemory, err);
            continue;
        };
        const c1 = t.addNode(.element, .{ .flex_grow = 1, .height = .{ .px = 30 } }) catch |err| {
            try std.testing.expectEqual(error.OutOfMemory, err);
            continue;
        };
        t.appendChild(r, c1) catch |err| {
            try std.testing.expectEqual(error.OutOfMemory, err);
            continue;
        };
        layout.layoutTree(&t, fb.measurer()) catch |err| {
            try std.testing.expectEqual(error.OutOfMemory, err);
            continue;
        };
        var dl = layout.DisplayList.init(alloc);
        defer dl.deinit();
        layout.buildDisplayList(&t, &dl) catch |err| {
            try std.testing.expectEqual(error.OutOfMemory, err);
            continue;
        };
        break;
    }
    try std.testing.expect(fail_idx < 48);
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

test "css grid grid-template-rows track sizing and explicit grid-row placement with spans" {
    const allocator = std.testing.allocator;
    const fb = makeFallback();

    var tree = layout.LayoutTree.init(allocator, 500, 600);
    defer tree.deinit();

    const doc = try tree.addNode(.document, .{});
    const col_tracks = try layout.parseTrackList(allocator, "100px 1fr");
    defer allocator.free(col_tracks);
    // Container height = 220, row_gap = 10 -> 2 gaps = 20, available = 200.
    // Row 0: 40px, Row 1: 25% of 220 = 55px, Row 2: 1fr -> 200 - 40 - 55 = 105px.
    const row_tracks = try layout.parseTrackList(allocator, "40px 25% 1fr");
    defer allocator.free(row_tracks);

    const grid = try tree.addNode(.element, .{
        .display = .grid,
        .width = .{ .px = 300 },
        .height = .{ .px = 220 },
        .column_gap = 10,
        .row_gap = 10,
        .grid_template_columns = col_tracks,
        .grid_template_rows = row_tracks,
    });

    // Explicit row+col: placed in col 0, row 1..2 (span 2) -> height stretches to 55 + 10 + 105 = 170px.
    const sidebar = try tree.addNode(.element, .{
        .grid_column_start = 1,
        .grid_row_start = 2,
        .grid_row_span = 2,
    });
    // Explicit row-only: placed in row 0, auto-picks col 0.
    const header = try tree.addNode(.element, .{
        .grid_row_start = 1,
        .grid_column_span = 2,
    });
    // Auto-placed item 1: row 0 is occupied by header, col 0 of row 1 is occupied by sidebar -> lands at (col 1, row 1).
    const main_top = try tree.addNode(.element, .{
        .height = .{ .px = 30 },
        .align_self = .center,
    });
    // Auto-placed item 2: lands at (col 1, row 2), height: auto stretches to 105px.
    const main_bottom = try tree.addNode(.element, .{});

    try tree.appendChild(doc, grid);
    try tree.appendChild(grid, sidebar);
    try tree.appendChild(grid, header);
    try tree.appendChild(grid, main_top);
    try tree.appendChild(grid, main_bottom);

    try layout.layoutTree(&tree, fb.measurer());

    // Header spans both cols in row 0: y=0, h=40, w=300.
    try std.testing.expectApproxEqAbs(@as(f32, 0), tree.nodes.items[header].geom.border.x, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 0), tree.nodes.items[header].geom.border.y, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 300), tree.nodes.items[header].geom.border.w, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 40), tree.nodes.items[header].geom.border.h, 0.01);

    // Sidebar in col 0, row 1..2: x=0, y=50 (40+10), w=100, h=170 (55+10+105).
    try std.testing.expectApproxEqAbs(@as(f32, 0), tree.nodes.items[sidebar].geom.border.x, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 50), tree.nodes.items[sidebar].geom.border.y, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 100), tree.nodes.items[sidebar].geom.border.w, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 170), tree.nodes.items[sidebar].geom.border.h, 0.01);

    // main_top in col 1 (x=110), row 1 (y=50, row_h=55), align-self: center -> y = 50 + (55-30)/2 = 62.5.
    try std.testing.expectApproxEqAbs(@as(f32, 110), tree.nodes.items[main_top].geom.border.x, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 62.5), tree.nodes.items[main_top].geom.border.y, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 190), tree.nodes.items[main_top].geom.border.w, 0.01);

    // main_bottom in col 1 (x=110), row 2 (y=115 = 50+55+10), stretches to 105px.
    try std.testing.expectApproxEqAbs(@as(f32, 110), tree.nodes.items[main_bottom].geom.border.x, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 115), tree.nodes.items[main_bottom].geom.border.y, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 105), tree.nodes.items[main_bottom].geom.border.h, 0.01);
}

test "OOM sweep across sticky, overflow-x/y, aspect-ratio, flex, and grid leaves zero leaks" {
    const base = std.testing.allocator;
    const fb = makeFallback();
    const col_tracks = try layout.parseTrackList(base, "80px 1fr");
    defer base.free(col_tracks);
    const row_tracks = try layout.parseTrackList(base, "auto 1fr");
    defer base.free(row_tracks);

    var fail_idx: usize = 0;
    while (fail_idx < 128) : (fail_idx += 1) {
        var failing = std.testing.FailingAllocator.init(base, .{ .fail_index = fail_idx });
        const alloc = failing.allocator();

        var t = layout.LayoutTree.init(alloc, 400, 300);
        defer t.deinit();

        const doc = t.addNode(.document, .{}) catch |err| {
            try std.testing.expectEqual(error.OutOfMemory, err);
            continue;
        };
        const scroller = t.addNode(.element, .{
            .width = .{ .px = 300 },
            .height = .{ .px = 120 },
            .overflow_x = .hidden,
            .overflow_y = .scroll,
        }) catch |err| {
            try std.testing.expectEqual(error.OutOfMemory, err);
            continue;
        };
        const sticky = t.addNode(.element, .{
            .position = .sticky,
            .top = .{ .px = 5 },
            .width = .{ .px = 200 },
            .aspect_ratio = 4.0,
        }) catch |err| {
            try std.testing.expectEqual(error.OutOfMemory, err);
            continue;
        };
        const flex_box = t.addNode(.element, .{
            .display = .flex,
            .width = .{ .px = 280 },
            .height = .{ .px = 80 },
        }) catch |err| {
            try std.testing.expectEqual(error.OutOfMemory, err);
            continue;
        };
        const flex_item = t.addNode(.element, .{
            .flex_basis = .{ .pct = 50 },
            .height = .{ .px = 30 },
            .align_self = .center,
        }) catch |err| {
            try std.testing.expectEqual(error.OutOfMemory, err);
            continue;
        };
        const grid_box = t.addNode(.element, .{
            .display = .grid,
            .width = .{ .px = 280 },
            .height = .{ .px = 140 },
            .grid_template_columns = col_tracks,
            .grid_template_rows = row_tracks,
        }) catch |err| {
            try std.testing.expectEqual(error.OutOfMemory, err);
            continue;
        };
        const grid_item = t.addNode(.element, .{
            .grid_row_start = 1,
            .grid_row_span = 2,
            .grid_column_start = 1,
        }) catch |err| {
            try std.testing.expectEqual(error.OutOfMemory, err);
            continue;
        };

        t.appendChild(doc, scroller) catch |err| {
            try std.testing.expectEqual(error.OutOfMemory, err);
            continue;
        };
        t.appendChild(scroller, sticky) catch |err| {
            try std.testing.expectEqual(error.OutOfMemory, err);
            continue;
        };
        t.appendChild(scroller, flex_box) catch |err| {
            try std.testing.expectEqual(error.OutOfMemory, err);
            continue;
        };
        t.appendChild(flex_box, flex_item) catch |err| {
            try std.testing.expectEqual(error.OutOfMemory, err);
            continue;
        };
        t.appendChild(scroller, grid_box) catch |err| {
            try std.testing.expectEqual(error.OutOfMemory, err);
            continue;
        };
        t.appendChild(grid_box, grid_item) catch |err| {
            try std.testing.expectEqual(error.OutOfMemory, err);
            continue;
        };

        layout.layoutTree(&t, fb.measurer()) catch |err| {
            try std.testing.expectEqual(error.OutOfMemory, err);
            continue;
        };
        _ = layout.scrollBy(&t, scroller, 0, 40);
        _ = layout.hitTest(&t, 20, 20);

        var dl = layout.DisplayList.init(alloc);
        defer dl.deinit();
        layout.buildDisplayList(&t, &dl) catch |err| {
            try std.testing.expectEqual(error.OutOfMemory, err);
            continue;
        };
        break;
    }
    try std.testing.expect(fail_idx < 128);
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

test "hardening: grid implicit col expansion, fr freeze, pct height, scroll preservation, and image non-stretch" {
    const allocator = std.testing.allocator;
    const fb = makeFallback();

    // Findings #6, #7, #8, #9, #10 combined in targeted grids.
    var tree = layout.LayoutTree.init(allocator, 500, 600);
    defer tree.deinit();
    const doc = try tree.addNode(.document, .{});

    // 1. Finding #6: Phase 2 row-only placement extends implicit column instead of overlapping col 0.
    const col2 = try layout.parseTrackList(allocator, "100px 100px");
    defer allocator.free(col2);
    const g_p2 = try tree.addNode(.element, .{
        .display = .grid,
        .width = .{ .px = 300 },
        .grid_template_columns = col2,
    });
    const occ1 = try tree.addNode(.element, .{ .grid_row_start = 1, .grid_column_start = 1, .height = .{ .px = 20 } });
    const occ2 = try tree.addNode(.element, .{ .grid_row_start = 1, .grid_column_start = 2, .height = .{ .px = 20 } });
    const row_only = try tree.addNode(.element, .{ .grid_row_start = 1, .height = .{ .px = 20 } });
    try tree.appendChild(doc, g_p2);
    try tree.appendChild(g_p2, occ1);
    try tree.appendChild(g_p2, occ2);
    try tree.appendChild(g_p2, row_only);

    // 2. Finding #7: Definite-height fr row freeze when intrinsic min exceeds share (200px total, 1fr 1fr, row0 min 120 -> 120 + 80).
    const rows_fr = try layout.parseTrackList(allocator, "1fr 1fr");
    defer allocator.free(rows_fr);
    const col1 = try layout.parseTrackList(allocator, "200px");
    defer allocator.free(col1);
    const g_fr = try tree.addNode(.element, .{
        .display = .grid,
        .width = .{ .px = 200 },
        .height = .{ .px = 200 },
        .grid_template_columns = col1,
        .grid_template_rows = rows_fr,
    });
    const fr_tall = try tree.addNode(.element, .{ .height = .{ .px = 120 } });
    const fr_short = try tree.addNode(.element, .{});
    try tree.appendChild(doc, g_fr);
    try tree.appendChild(g_fr, fr_tall);
    try tree.appendChild(g_fr, fr_short);

    // 3. Findings #8, #9, #10: percentage height against span_h, scroll preservation, and image non-stretch.
    const rows_fixed = try layout.parseTrackList(allocator, "100px 200px");
    defer allocator.free(rows_fixed);
    const cols_3 = try layout.parseTrackList(allocator, "100px 100px 100px");
    defer allocator.free(cols_3);
    const g_cells = try tree.addNode(.element, .{
        .display = .grid,
        .width = .{ .px = 300 },
        .height = .{ .px = 300 },
        .grid_template_columns = cols_3,
        .grid_template_rows = rows_fixed,
    });
    // Row 0 (100px): height: 50% -> 50px (NOT 50% of 300 = 150px).
    const pct_item = try tree.addNode(.element, .{
        .grid_row_start = 1,
        .grid_column_start = 1,
        .height = .{ .pct = 50 },
    });
    // Row 0 (100px): scrollable height: auto grid item with 240px child.
    const scroll_cell = try tree.addNode(.element, .{
        .grid_row_start = 1,
        .grid_column_start = 2,
        .overflow_y = .scroll,
    });
    const scroll_inner = try tree.addNode(.element, .{ .width = .{ .px = 100 }, .height = .{ .px = 240 } });
    try tree.appendChild(scroll_cell, scroll_inner);
    // Row 1 (200px): image with intrinsic 200x100, width 100 -> stays 100x50 (not stretched to 200).
    const img_cell = try tree.addImage(99, 200, 100, .{
        .grid_row_start = 2,
        .grid_column_start = 1,
        .width = .{ .px = 100 },
    });

    try tree.appendChild(doc, g_cells);
    try tree.appendChild(g_cells, pct_item);
    try tree.appendChild(g_cells, scroll_cell);
    try tree.appendChild(g_cells, img_cell);

    try layout.layoutTree(&tree, fb.measurer());

    // Finding #6: row_only placed in implicit col 2 (x = 200), not overlapping col 0.
    try std.testing.expectApproxEqAbs(@as(f32, 200), tree.nodes.items[row_only].geom.border.x, 0.01);

    // Finding #7: fr_short gets 80px (y = g_fr.y + 120), total height = 200px.
    try std.testing.expectApproxEqAbs(tree.nodes.items[g_fr].geom.border.y + 120.0, tree.nodes.items[fr_short].geom.border.y, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 80), tree.nodes.items[fr_short].geom.border.h, 0.01);

    // Finding #8: pct_item resolves 50% against row 0 (100px) -> 50px.
    try std.testing.expectApproxEqAbs(@as(f32, 50), tree.nodes.items[pct_item].geom.border.h, 0.01);

    // Finding #9: scroll_cell stretched/shrunk to 100px, scrollable to 60px, and relayout preserves scroll_y == 60.
    try std.testing.expectApproxEqAbs(@as(f32, 100), tree.nodes.items[scroll_cell].geom.border.h, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 240), tree.nodes.items[scroll_cell].geom.scroll_size.h, 0.01);
    try std.testing.expect(layout.scrollBy(&tree, scroll_cell, 0, 60));
    try std.testing.expectApproxEqAbs(@as(f32, 60), tree.nodes.items[scroll_cell].scroll_y, 0.01);
    try layout.layoutTree(&tree, fb.measurer());
    try std.testing.expectApproxEqAbs(@as(f32, 60), tree.nodes.items[scroll_cell].scroll_y, 0.01);

    // Finding #10: image in grid cell keeps intrinsic aspect ratio 100x50 instead of stretching to 200px.
    try std.testing.expectApproxEqAbs(@as(f32, 100), tree.nodes.items[img_cell].geom.border.w, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 50), tree.nodes.items[img_cell].geom.border.h, 0.01);
}

test "hardening: checkAllAllocationFailures OOM coverage for flex freeze and grid fr/pct paths" {
    const Run = struct {
        fn run(allocator: std.mem.Allocator) !void {
            const fb = makeFallback();
            const cols = try layout.parseTrackList(allocator, "100px 1fr");
            defer allocator.free(cols);
            const rows = try layout.parseTrackList(allocator, "1fr 1fr");
            defer allocator.free(rows);

            var tree = layout.LayoutTree.init(allocator, 400, 300);
            defer tree.deinit();

            const doc = try tree.addNode(.document, .{});
            const flex_row = try tree.addNode(.element, .{
                .display = .flex,
                .width = .{ .px = 300 },
                .height = .{ .px = 40 },
            });
            const f1 = try tree.addNode(.element, .{ .flex_grow = 1, .flex_basis = .{ .px = 0 }, .max_width = .{ .px = 80 } });
            const f2 = try tree.addNode(.element, .{ .flex_grow = 1, .flex_basis = .{ .px = 0 } });
            try tree.appendChild(doc, flex_row);
            try tree.appendChild(flex_row, f1);
            try tree.appendChild(flex_row, f2);

            const grid = try tree.addNode(.element, .{
                .display = .grid,
                .width = .{ .px = 300 },
                .height = .{ .px = 200 },
                .grid_template_columns = cols,
                .grid_template_rows = rows,
            });
            const g1 = try tree.addNode(.element, .{ .height = .{ .px = 120 } });
            const g2 = try tree.addNode(.element, .{ .height = .{ .pct = 50 } });
            try tree.appendChild(doc, grid);
            try tree.appendChild(grid, g1);
            try tree.appendChild(grid, g2);

            try layout.layoutTree(&tree, fb.measurer());

            var dl = layout.DisplayList.init(allocator);
            defer dl.deinit();
            try layout.buildDisplayList(&tree, &dl);
        }
    };

    try std.testing.checkAllAllocationFailures(std.testing.allocator, Run.run, .{});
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

test "text keeps its baseline when its box is moved" {
    const Case = struct { parent: layout.LayoutStyle, child: layout.LayoutStyle = .{} };
    const cases = [_]Case{
        .{ .parent = .{ .position = .relative }, .child = .{ .position = .absolute, .top = .{ .px = 20 } } },
        .{ .parent = .{}, .child = .{ .position = .relative, .top = .{ .px = 20 } } },
        .{ .parent = .{}, .child = .{ .position = .fixed, .top = .{ .px = 20 } } },
        .{ .parent = .{ .display = .flex, .align_items = .center, .height = .{ .px = 100 } } },
        .{ .parent = .{ .display = .grid, .align_items = .center, .grid_template_rows_spec = "100px" } },
        .{ .parent = .{ .padding = layout.Edges.all(20) }, .child = .{ .display = .inline_block } },
    };
    const fb = makeFallback();
    for (cases, 0..) |case, i| {
        errdefer std.debug.print("case {d}\n", .{i});
        var tree = layout.LayoutTree.init(std.testing.allocator, 400, 300);
        defer tree.deinit();
        const doc = try tree.addNode(.document, .{});
        const parent = try tree.addNode(.element, case.parent);
        const child = try tree.addNode(.element, case.child);
        try tree.appendChild(doc, parent);
        try tree.appendChild(parent, child);
        try tree.appendChild(child, try tree.addText("text", .{ .font_size = 16 }));
        try layout.layoutTree(&tree, fb.measurer());
        try std.testing.expectEqual(1, tree.line_runs.items.len);
        const run = tree.line_runs.items[0];
        try std.testing.expect(run.y >= 20);
        try std.testing.expectApproxEqAbs(run.y + 16 * 0.8, run.baseline, 0.01);
    }
}
