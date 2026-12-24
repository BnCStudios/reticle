const std = @import("std");
const layout = @import("root.zig");

const FallbackMeasurer = layout.FallbackMeasurer;
const LayoutTree = layout.LayoutTree;

test "grid sizing polish: repeat(auto-fill|auto-fit), minmax intrinsic tracks, justify-self, and baseline" {
    const allocator = std.testing.allocator;
    const fm = FallbackMeasurer{};

    // 1. auto-fill vs auto-fit with 2 items in a 460px container with 20px column-gap:
    //    pattern minmax(100px, 1fr) fits 4 tracks: 4*100 + 3*20 = 460.
    //    - auto-fill keeps all 4 tracks (each 100px).
    //    - auto-fit collapses the 2 empty tracks -> remaining 2 items stretch to (460 - 20) / 2 = 220px each!
    var tree = LayoutTree.init(allocator, 800, 600);
    defer tree.deinit();

    const root = try tree.addNode(.document, .{ .width = .{ .px = 460 } });
    const g_fill = try tree.addNode(.element, .{
        .display = .grid,
        .width = .{ .px = 460 },
        .column_gap = 20,
        .row_gap = 10,
        .grid_template_columns_spec = "repeat(auto-fill, minmax(100px, 1fr))",
    });
    const fill_a = try tree.addNode(.element, .{ .height = .{ .px = 30 } });
    const fill_b = try tree.addNode(.element, .{ .height = .{ .px = 30 } });
    try tree.appendChild(g_fill, fill_a);
    try tree.appendChild(g_fill, fill_b);

    const g_fit = try tree.addNode(.element, .{
        .display = .grid,
        .width = .{ .px = 460 },
        .column_gap = 20,
        .grid_template_columns_spec = "repeat(auto-fit, minmax(100px, 1fr))",
    });
    const fit_a = try tree.addNode(.element, .{ .height = .{ .px = 30 } });
    const fit_b = try tree.addNode(.element, .{ .height = .{ .px = 30 } });
    try tree.appendChild(g_fit, fit_a);
    try tree.appendChild(g_fit, fit_b);

    // 2. Intrinsic tracks (`min-content`, `max-content`, `fit-content(60px)`, `minmax(min-content, 1fr)`)
    //    + `justify-self` + `align-self` + `baseline`.
    const g_align = try tree.addNode(.element, .{
        .display = .grid,
        .width = .{ .px = 400 },
        .column_gap = 10,
        .row_gap = 10,
        .align_items = .baseline,
        .grid_template_columns_spec = "min-content max-content minmax(80px, 1fr)",
    });
    const col0 = try tree.addNode(.element, .{ .padding = .{ .top = 20 }, .height = .{ .px = 20 } });
    const col0_txt = try tree.addText("hi world", .{ .font_size = 10 });
    try tree.appendChild(col0, col0_txt);

    const col1 = try tree.addNode(.element, .{ .height = .{ .px = 20 } });
    const col1_txt = try tree.addText("hello world", .{ .font_size = 10 });
    try tree.appendChild(col1, col1_txt);

    const col2 = try tree.addNode(.element, .{
        .width = .{ .px = 50 },
        .height = .{ .px = 20 },
        .justify_self = .flex_end,
        .align_self = .center,
    });
    try tree.appendChild(g_align, col0);
    try tree.appendChild(g_align, col1);
    try tree.appendChild(g_align, col2);

    try tree.appendChild(root, g_fill);
    try tree.appendChild(root, g_fit);
    try tree.appendChild(root, g_align);

    try layout.layoutTree(&tree, fm.measurer());

    // auto-fill: 4 tracks of 100px each.
    try std.testing.expectApproxEqAbs(@as(f32, 100), tree.nodes.items[fill_a].geom.border.w, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 120), tree.nodes.items[fill_b].geom.border.x, 0.01);

    // auto-fit: 2 empty tracks collapsed -> 220px each, gap 20px -> x = 240.
    try std.testing.expectApproxEqAbs(@as(f32, 220), tree.nodes.items[fit_a].geom.border.w, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 240), tree.nodes.items[fit_b].geom.border.x, 0.01);

    // Intrinsic columns: col0 is min-content ("world" = 5 chars * 6px = 30px),
    // col1 is max-content ("hello world" = 11 chars * 6px = 66px), col2 takes remaining space.
    try std.testing.expectApproxEqAbs(@as(f32, 30), tree.nodes.items[col0].geom.border.w, 0.5);
    try std.testing.expectApproxEqAbs(@as(f32, 66), tree.nodes.items[col1].geom.border.w, 0.5);

    // Baseline alignment shifts col1 down to match col0's deeper baseline (due to padding.top = 20).
    try std.testing.expect(tree.nodes.items[col1].geom.border.y > tree.nodes.items[col0].geom.border.y);

    // justify-self: flex_end pushes 50px col2 to the right edge of the 400px grid (x = 350).
    try std.testing.expectApproxEqAbs(@as(f32, 350), tree.nodes.items[col2].geom.border.x, 0.5);

    // Invalid minmax(1fr, 100px) rejected per CSS Grid spec.
    try std.testing.expectError(error.InvalidTrackSpec, layout.parseTrackList(allocator, "minmax(1fr, 100px)"));
}

test "flex & block intrinsic sizing (min-content, max-content, fit-content) and baseline cross expansion" {
    const allocator = std.testing.allocator;
    const fm = FallbackMeasurer{};

    var tree = LayoutTree.init(allocator, 500, 400);
    defer tree.deinit();

    const root = try tree.addNode(.document, .{ .width = .{ .px = 500 } });

    const b_min = try tree.addNode(.element, .{ .width = .min_content });
    const t_min = try tree.addText("alpha beta", .{ .font_size = 10 }); // "alpha"=30px, "alpha beta"=60px
    try tree.appendChild(b_min, t_min);

    const b_max = try tree.addNode(.element, .{ .width = .max_content });
    const t_max = try tree.addText("alpha beta", .{ .font_size = 10 });
    try tree.appendChild(b_max, t_max);

    const b_fit = try tree.addNode(.element, .{ .width = .{ .fit_content = 45 } });
    const t_fit = try tree.addText("alpha beta", .{ .font_size = 10 });
    try tree.appendChild(b_fit, t_fit);

    // Flex container with baseline alignment and differing padding-top so max_ascent + max_descent > max item height.
    const row = try tree.addNode(.element, .{
        .display = .flex,
        .flex_direction = .row,
        .align_items = .baseline,
        .column_gap = 12,
    });
    const f1 = try tree.addNode(.element, .{
        .flex_basis = .max_content,
        .padding = .{ .top = 20 },
        .height = .{ .px = 20 },
    });
    const f1_t = try tree.addText("one", .{ .font_size = 10 });
    try tree.appendChild(f1, f1_t);

    const f2 = try tree.addNode(.element, .{
        .flex_basis = .min_content,
        .padding = .{ .bottom = 25 },
        .height = .{ .px = 20 },
    });
    const f2_t = try tree.addText("two", .{ .font_size = 10 });
    try tree.appendChild(f2, f2_t);

    try tree.appendChild(row, f1);
    try tree.appendChild(row, f2);

    try tree.appendChild(root, b_min);
    try tree.appendChild(root, b_max);
    try tree.appendChild(root, b_fit);
    try tree.appendChild(root, row);

    try layout.layoutTree(&tree, fm.measurer());

    try std.testing.expectApproxEqAbs(@as(f32, 30), tree.nodes.items[b_min].geom.content.w, 0.5);
    try std.testing.expectApproxEqAbs(@as(f32, 60), tree.nodes.items[b_max].geom.content.w, 0.5);
    try std.testing.expectApproxEqAbs(@as(f32, 45), tree.nodes.items[b_fit].geom.content.w, 0.5);

    // f2 shifted down to align baselines; row height accommodates full ascent + descent.
    try std.testing.expect(tree.nodes.items[f2].geom.border.y > tree.nodes.items[f1].geom.border.y);
    try std.testing.expect(tree.nodes.items[row].geom.content.h >= tree.nodes.items[f2].geom.border.bottom() - tree.nodes.items[row].geom.content.y - 0.1);
}
