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
