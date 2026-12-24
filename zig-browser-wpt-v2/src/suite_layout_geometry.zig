const std = @import("std");
const layout = @import("layout_v2");
const suite_layout_flow = @import("suite_layout_flow.zig");
const runner = @import("runner.zig");

const makeMeasurer = suite_layout_flow.makeMeasurer;
const expectEq = runner.expectEq;
const expect = runner.expect;
const expectApprox = runner.expectApprox;

pub fn testPositioningAndZIndexHitTest(allocator: std.mem.Allocator) !void {
    const fb = makeMeasurer();
    var tree = layout.LayoutTree.init(allocator, 400, 300);
    defer tree.deinit();

    const root = try tree.addNode(.document, .{ .width = .{ .px = 400 }, .height = .{ .px = 300 } });
    const container = try tree.addNode(.element, .{
        .position = .relative,
        .width = .{ .px = 200 },
        .height = .{ .px = 200 },
    });
    const low = try tree.addNode(.element, .{
        .position = .absolute,
        .left = .{ .px = 20 },
        .top = .{ .px = 20 },
        .width = .{ .px = 100 },
        .height = .{ .px = 100 },
        .z_index = 1,
        .background_color = .{ .r = 220, .g = 38, .b = 38, .a = 255 },
    });
    const high = try tree.addNode(.element, .{
        .position = .absolute,
        .left = .{ .px = 40 },
        .top = .{ .px = 40 },
        .width = .{ .px = 100 },
        .height = .{ .px = 100 },
        .z_index = 10,
        .background_color = .{ .r = 37, .g = 99, .b = 235, .a = 255 },
    });
    const fixed_bar = try tree.addNode(.element, .{
        .position = .fixed,
        .left = .{ .px = 0 },
        .top = .{ .px = 0 },
        .width = .{ .px = 400 },
        .height = .{ .px = 16 },
        .z_index = 20,
        .background_color = .{ .r = 15, .g = 23, .b = 42, .a = 255 },
    });
    try tree.appendChild(container, high);
    try tree.appendChild(container, low);
    try tree.appendChild(root, container);
    try tree.appendChild(root, fixed_bar);

    try layout.layoutTree(&tree, fb.measurer());

    const hit_overlap = layout.hitTest(&tree, 60, 60) orelse return error.MissingHit;
    try expectEq(layout.NodeId, high, hit_overlap.node_id);

    const hit_bar = layout.hitTest(&tree, 200, 8) orelse return error.MissingHitBar;
    try expectEq(layout.NodeId, fixed_bar, hit_bar.node_id);
}

pub fn testOverflowScrollAndDisplayListClip(allocator: std.mem.Allocator) !void {
    const fb = makeMeasurer();
    var tree = layout.LayoutTree.init(allocator, 400, 300);
    defer tree.deinit();

    const root = try tree.addNode(.document, .{ .width = .{ .px = 400 } });
    const scroller = try tree.addNode(.element, .{
        .width = .{ .px = 200 },
        .height = .{ .px = 80 },
        .overflow_y = .scroll,
    });
    const tall = try tree.addNode(.element, .{ .height = .{ .px = 240 } });
    try tree.appendChild(scroller, tall);
    try tree.appendChild(root, scroller);

    try layout.layoutTree(&tree, fb.measurer());
    try expect(layout.scrollBy(&tree, scroller, 0, 50));
    try expectApprox(50.0, tree.nodes.items[scroller].scroll_y, 0.01);

    var dl = layout.DisplayList.init(allocator);
    defer dl.deinit();
    try layout.buildDisplayList(&tree, &dl);

    var saw_push_clip = false;
    for (dl.commands.items) |cmd| {
        if (cmd.kind == .push_clip) saw_push_clip = true;
    }
    try expect(saw_push_clip);
}

pub fn testDisplayNoneAndPointerEventsBypass(allocator: std.mem.Allocator) !void {
    const fb = makeMeasurer();
    var tree = layout.LayoutTree.init(allocator, 400, 300);
    defer tree.deinit();

    const root = try tree.addNode(.document, .{ .width = .{ .px = 400 }, .height = .{ .px = 300 } });
    const hidden = try tree.addNode(.element, .{
        .display = .none,
        .width = .{ .px = 200 },
        .height = .{ .px = 100 },
        .background_color = .{ .r = 220, .g = 38, .b = 38, .a = 255 },
    });
    const under = try tree.addNode(.element, .{
        .position = .absolute,
        .left = .{ .px = 0 },
        .top = .{ .px = 0 },
        .width = .{ .px = 120 },
        .height = .{ .px = 80 },
        .z_index = 1,
        .background_color = .{ .r = 37, .g = 99, .b = 235, .a = 255 },
    });
    const overlay = try tree.addNode(.element, .{
        .position = .absolute,
        .left = .{ .px = 0 },
        .top = .{ .px = 0 },
        .width = .{ .px = 120 },
        .height = .{ .px = 80 },
        .z_index = 10,
        .pointer_events = false,
        .background_color = .{ .r = 15, .g = 23, .b = 42, .a = 180 },
    });
    try tree.appendChild(root, hidden);
    try tree.appendChild(root, under);
    try tree.appendChild(root, overlay);

    try layout.layoutTree(&tree, fb.measurer());

    try expectApprox(0.0, tree.nodes.items[hidden].geom.border.w, 0.01);
    try expectApprox(0.0, tree.nodes.items[hidden].geom.border.h, 0.01);

    const hit = layout.hitTest(&tree, 50, 40) orelse return error.MissingHit;
    try expectEq(layout.NodeId, under, hit.node_id);
}

pub fn testPositionStickyScrollClamp(allocator: std.mem.Allocator) !void {
    const fb = makeMeasurer();
    var tree = layout.LayoutTree.init(allocator, 400, 300);
    defer tree.deinit();

    const root = try tree.addNode(.document, .{ .width = .{ .px = 400 }, .height = .{ .px = 300 } });
    const scroller = try tree.addNode(.element, .{
        .width = .{ .px = 300 },
        .height = .{ .px = 100 },
        .overflow_y = .scroll,
    });
    const spacer = try tree.addNode(.element, .{ .height = .{ .px = 40 } });
    const sticky = try tree.addNode(.element, .{
        .position = .sticky,
        .top = .{ .px = 10 },
        .height = .{ .px = 20 },
    });
    const tail = try tree.addNode(.element, .{ .height = .{ .px = 260 } });
    try tree.appendChild(scroller, spacer);
    try tree.appendChild(scroller, sticky);
    try tree.appendChild(scroller, tail);
    try tree.appendChild(root, scroller);

    try layout.layoutTree(&tree, fb.measurer());
    try expect(layout.scrollBy(&tree, scroller, 0, 80));

    var dl = layout.DisplayList.init(allocator);
    defer dl.deinit();
    try layout.buildDisplayList(&tree, &dl);

    // Scrolled 80px past y=40 spacer -> sticky node shifts down so its visual y clamps at top=10.
    try expect(tree.nodes.items[sticky].geom.sticky_dy > 45.0);
}

pub fn testContainerQueriesSizeAndNamed(allocator: std.mem.Allocator) !void {
    const fm = layout.FallbackMeasurer{};
    var tree = layout.LayoutTree.init(allocator, 800, 600);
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

    try expect(try layout.evaluateContainerQuery(&tree, child, "(min-width: 400px)"));
    try expect(!(try layout.evaluateContainerQuery(&tree, child, "(min-width: 500px)")));
    try expect(try layout.evaluateContainerQuery(&tree, child, "(300px <= width <= 450px)"));
    try expect(try layout.evaluateContainerQuery(&tree, child, "(inline-size > 400px) and (width < 500px)"));
    try expect(try layout.evaluateContainerQuery(&tree, child, "not (max-width: 300px)"));

    // inline-size container cannot answer block-size / aspect-ratio queries
    try expect(!(try layout.evaluateContainerQuery(&tree, child, "(min-height: 100px)")));
    try expect(!(try layout.evaluateContainerQuery(&tree, child, "card (aspect-ratio >= 1/1)")));

    // Named size container queries
    try expect(try layout.evaluateContainerQuery(&tree, child, "shell (width >= 600px) and (height >= 300px)"));
    try expect(try layout.evaluateContainerQuery(&tree, child, "page (aspect-ratio >= 16/9)"));
    try expect(try layout.evaluateContainerQuery(&tree, child, "shell (orientation: landscape)"));
    try expect(!(try layout.evaluateContainerQuery(&tree, child, "shell (orientation: portrait)")));

    // Self-query rejection
    try expect(layout.findQueryContainer(&tree, outer, "", false) == null);
    try expect(!(try layout.evaluateContainerQuery(&tree, outer, "(width >= 100px)")));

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
    try expect(report.converged);
    try expect(!report.cycle_prevented);
    try expectEq(usize, 1, report.matched_rules);
    try expectEq(layout.FlexDirection, .row, tree.nodes.items[child].style.flex_direction);
    try expectApprox(300.0, tree.nodes.items[child].geom.content.w, 0.5);

    // Malformed & excessive nesting queries fail closed
    try expect(std.meta.isError(layout.evaluateContainerQuery(&tree, child, "")));
    try expect(std.meta.isError(layout.evaluateContainerQuery(&tree, child, "(width >= 100px")));
    try expect(std.meta.isError(layout.evaluateContainerQuery(&tree, child, "((((((((((((((((((((width > 0px))))))))))))))))))))")));
}

pub fn testGeometryBoundingClientRectsAndOffsets(allocator: std.mem.Allocator) !void {
    const fm = layout.FallbackMeasurer{};
    var tree = layout.LayoutTree.init(allocator, 400, 300);
    defer tree.deinit();

    const root = try tree.addNode(.document, .{ .width = .{ .px = 400 }, .height = .{ .px = 300 } });
    const scroller = try tree.addNode(.element, .{
        .position = .relative,
        .width = .{ .px = 200 },
        .height = .{ .px = 100 },
        .margin = .{ .left = 20, .top = 30 },
        .padding = .{ .left = 10, .top = 5 },
        .overflow_y = .scroll,
    });
    const spacer = try tree.addNode(.element, .{ .width = .{ .px = 100 }, .height = .{ .px = 150 } });
    const target = try tree.addNode(.element, .{ .width = .{ .px = 100 }, .height = .{ .px = 100 } });
    const text_box = try tree.addNode(.element, .{ .width = .{ .px = 60 } });
    const text_node = try tree.addText("alpha beta gamma delta", .{ .font_size = 10 });
    try tree.appendChild(text_box, text_node);

    try tree.appendChild(scroller, spacer);
    try tree.appendChild(scroller, target);
    try tree.appendChild(root, scroller);
    try tree.appendChild(root, text_box);

    try layout.layoutTree(&tree, fm.measurer());

    const om = layout.getOffsetMetrics(&tree, target) orelse return error.MissingOffsetMetrics;
    try expectEq(?u32, scroller, om.offset_parent);
    try expectApprox(10.0, om.offset_left, 0.5);
    try expectApprox(155.0, om.offset_top, 0.5);
    try expectApprox(100.0, om.offset_width, 0.5);
    try expectApprox(100.0, om.offset_height, 0.5);

    const rects = try layout.getClientRects(&tree, text_node, allocator);
    defer allocator.free(rects);
    try expect(rects.len >= 2);

    const sm = layout.getScrollBoxMetrics(&tree, scroller) orelse return error.MissingScrollMetrics;
    try expectApprox(210.0, sm.client_width, 0.5);
    try expectApprox(105.0, sm.client_height, 0.5);
    try expect(sm.scroll_height >= 250.0);
    try expect(sm.max_scroll_y >= 150.0);

    try expect(layout.scrollBy(&tree, scroller, 0, 100));
    const bcr = layout.getBoundingClientRect(&tree, target) orelse return error.MissingBoundingRect;
    try expectApprox(30.0, bcr.x, 0.5);
    try expectApprox(85.0, bcr.y, 0.5);
    try expectApprox(100.0, bcr.w, 0.5);
    try expectApprox(100.0, bcr.h, 0.5);
}

pub fn testIntersectionObserverThresholdsAndMargin(allocator: std.mem.Allocator) !void {
    const fm = layout.FallbackMeasurer{};
    var tree = layout.LayoutTree.init(allocator, 400, 300);
    defer tree.deinit();

    const root = try tree.addNode(.document, .{ .width = .{ .px = 400 }, .height = .{ .px = 300 } });
    const scroller = try tree.addNode(.element, .{
        .position = .relative,
        .width = .{ .px = 200 },
        .height = .{ .px = 100 },
        .margin = .{ .left = 20, .top = 30 },
        .padding = .{ .left = 10, .top = 5 },
        .overflow_y = .scroll,
    });
    const spacer = try tree.addNode(.element, .{ .width = .{ .px = 100 }, .height = .{ .px = 150 } });
    const target = try tree.addNode(.element, .{ .width = .{ .px = 100 }, .height = .{ .px = 100 } });
    const sibling = try tree.addNode(.element, .{ .width = .{ .px = 60 }, .height = .{ .px = 40 } });

    try tree.appendChild(scroller, spacer);
    try tree.appendChild(scroller, target);
    try tree.appendChild(root, scroller);
    try tree.appendChild(root, sibling);

    try layout.layoutTree(&tree, fm.measurer());

    const thresholds = [_]f32{ 0.0, 0.5, 1.0 };
    const before = layout.computeIntersection(&tree, target, .{
        .root = scroller,
        .thresholds = &thresholds,
    });
    try expect(!before.is_intersecting);
    try expectApprox(0.0, before.intersection_ratio, 0.001);
    try expect(before.crossed_threshold == null);

    const with_margin = layout.computeIntersection(&tree, target, .{
        .root = scroller,
        .root_margin = .{ .bottom = 100 },
        .thresholds = &thresholds,
    });
    try expect(with_margin.is_intersecting);
    try expectApprox(0.5, with_margin.intersection_ratio, 0.02);
    try expect(with_margin.crossed_threshold != null);
    try expectApprox(0.5, with_margin.crossed_threshold.?, 0.001);

    try expect(layout.scrollBy(&tree, scroller, 0, 100));
    const after = layout.computeIntersection(&tree, target, .{
        .root = scroller,
        .thresholds = &thresholds,
    });
    try expect(after.is_intersecting);
    try expectApprox(0.5, after.intersection_ratio, 0.05);
    try expect(layout.hasCrossedThreshold(before.is_intersecting, before.intersection_ratio, after, &thresholds));

    // Non-descendant never intersects
    const unrelated = layout.computeIntersection(&tree, sibling, .{ .root = scroller });
    try expect(!unrelated.is_intersecting);
}
