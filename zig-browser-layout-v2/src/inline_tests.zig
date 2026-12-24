const std = @import("std");
const block_tests = @import("block_tests.zig");
const layout = @import("root.zig");

const makeFallback = block_tests.makeFallback;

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
