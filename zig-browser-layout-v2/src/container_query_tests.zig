const std = @import("std");
const layout = @import("root.zig");

const FallbackMeasurer = layout.FallbackMeasurer;
const LayoutTree = layout.LayoutTree;

test "container queries: inline-size, size, named ancestors, ranges, aspect-ratio, and cycle prevention" {
    const allocator = std.testing.allocator;
    const fm = FallbackMeasurer{};

    var tree = LayoutTree.init(allocator, 800, 600);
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

    // Nearest ancestor for `child` is `card` (420px wide, inline-size only).
    try std.testing.expect(try layout.evaluateContainerQuery(&tree, child, "(min-width: 400px)"));
    try std.testing.expect(!(try layout.evaluateContainerQuery(&tree, child, "(min-width: 500px)")));
    try std.testing.expect(try layout.evaluateContainerQuery(&tree, child, "(300px <= width <= 450px)"));
    try std.testing.expect(try layout.evaluateContainerQuery(&tree, child, "(inline-size > 400px) and (width < 500px)"));
    try std.testing.expect(try layout.evaluateContainerQuery(&tree, child, "not (max-width: 300px)"));

    // `inline-size` container cannot answer block-size / aspect-ratio queries -> false.
    try std.testing.expect(!(try layout.evaluateContainerQuery(&tree, child, "(min-height: 100px)")));
    try std.testing.expect(!(try layout.evaluateContainerQuery(&tree, child, "card (aspect-ratio >= 1/1)")));

    // Named query targeting `shell` (size container 640x360, aspect ratio 16/9).
    try std.testing.expect(try layout.evaluateContainerQuery(&tree, child, "shell (width >= 600px) and (height >= 300px)"));
    try std.testing.expect(try layout.evaluateContainerQuery(&tree, child, "page (aspect-ratio >= 16/9)"));
    try std.testing.expect(try layout.evaluateContainerQuery(&tree, child, "shell (orientation: landscape)"));
    try std.testing.expect(!(try layout.evaluateContainerQuery(&tree, child, "shell (orientation: portrait)")));

    // Strict self-query rejection: `outer` cannot match itself.
    try std.testing.expect(layout.findQueryContainer(&tree, outer, "", false) == null);
    try std.testing.expect(!(try layout.evaluateContainerQuery(&tree, outer, "(width >= 100px)")));

    // Conditional style rule application via `layoutTreeWithContainerQueries`.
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
    try std.testing.expect(report.converged);
    try std.testing.expect(!report.cycle_prevented);
    try std.testing.expectEqual(@as(usize, 1), report.matched_rules);
    try std.testing.expectEqual(layout.FlexDirection.row, tree.nodes.items[child].style.flex_direction);
    try std.testing.expectApproxEqAbs(@as(f32, 300), tree.nodes.items[child].geom.content.w, 0.01);

    // Cycle prevention: size containment keeps `outer`'s auto height at 0 independent of children,
    // and malformed / deeply nested / oversized queries return clean errors.
    try std.testing.expectError(error.InvalidContainerQuery, layout.evaluateContainerQuery(&tree, child, ""));
    try std.testing.expectError(error.InvalidContainerQuery, layout.evaluateContainerQuery(&tree, child, "(width >= 100px"));
    try std.testing.expectError(error.InvalidContainerQuery, layout.evaluateContainerQuery(&tree, child, "(bogus: 10px)"));
    const too_long: [layout.container.max_container_query_len + 1]u8 = @splat('a');
    try std.testing.expectError(error.QueryTooLong, layout.evaluateContainerQuery(&tree, child, &too_long));
    const deep_parens = "((((((((((((((((((((width > 0px))))))))))))))))))))";
    try std.testing.expectError(error.MaxDepthExceeded, layout.evaluateContainerQuery(&tree, child, deep_parens));
}
