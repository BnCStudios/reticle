const std = @import("std");
const layout = @import("root.zig");
const table_tests = @import("table_tests.zig");

const LayoutTree = layout.LayoutTree;
const FallbackMeasurer = layout.FallbackMeasurer;
const expectApprox = table_tests.expectApprox;

test "floats: left/right stacking and wrapping when row fills" {
    const allocator = std.testing.allocator;
    var tree = LayoutTree.init(allocator, 300, 400);
    defer tree.deinit();

    const root = try tree.addNode(.document, .{ .width = .{ .px = 300 } });
    const f1 = try tree.addNode(.element, .{ .float = .left, .width = .{ .px = 120 }, .height = .{ .px = 50 } });
    const f2 = try tree.addNode(.element, .{ .float = .left, .width = .{ .px = 120 }, .height = .{ .px = 30 } });
    // f3 doesn't fit in remaining 60px beside f1+f2; drops below f2 (y=30) where 180px is free beside f1!
    const f3 = try tree.addNode(.element, .{ .float = .left, .width = .{ .px = 120 }, .height = .{ .px = 40 } });
    const fr = try tree.addNode(.element, .{ .float = .right, .width = .{ .px = 50 }, .height = .{ .px = 20 } });

    try tree.appendChild(root, f1);
    try tree.appendChild(root, f2);
    try tree.appendChild(root, f3);
    try tree.appendChild(root, fr);

    const fm = FallbackMeasurer{};
    try layout.layoutTree(&tree, fm.measurer());

    try expectApprox(tree.getNode(f1).?.geom.border.x, 0, 0.01);
    try expectApprox(tree.getNode(f1).?.geom.border.y, 0, 0.01);
    try expectApprox(tree.getNode(f2).?.geom.border.x, 120, 0.01);
    try expectApprox(tree.getNode(f2).?.geom.border.y, 0, 0.01);
    try expectApprox(tree.getNode(f3).?.geom.border.x, 120, 0.01);
    try expectApprox(tree.getNode(f3).?.geom.border.y, 30, 0.01);
    // Rule 5: fr.y >= last_float_y (30), right-aligned at x = 300 - 50 = 250.
    try expectApprox(tree.getNode(fr).?.geom.border.x, 250, 0.01);
    try expectApprox(tree.getNode(fr).?.geom.border.y, 30, 0.01);
    // Root BFC auto height encloses all floats (f3 bottom = 70).
    try expectApprox(tree.getNode(root).?.geom.content.h, 70, 0.01);
}

test "floats: clear left, right, and both" {
    const allocator = std.testing.allocator;
    var tree = LayoutTree.init(allocator, 400, 400);
    defer tree.deinit();

    const root = try tree.addNode(.document, .{ .width = .{ .px = 400 } });
    const fl = try tree.addNode(.element, .{ .float = .left, .width = .{ .px = 100 }, .height = .{ .px = 60 } });
    const fr = try tree.addNode(.element, .{ .float = .right, .width = .{ .px = 100 }, .height = .{ .px = 100 } });

    const b_left = try tree.addNode(.element, .{ .display = .block, .clear = .left, .height = .{ .px = 10 } });
    const b_right = try tree.addNode(.element, .{ .display = .block, .clear = .right, .height = .{ .px = 10 } });
    const b_both = try tree.addNode(.element, .{ .display = .block, .clear = .both, .height = .{ .px = 10 } });

    try tree.appendChild(root, fl);
    try tree.appendChild(root, fr);
    try tree.appendChild(root, b_left);
    try tree.appendChild(root, b_right);
    try tree.appendChild(root, b_both);

    const fm = FallbackMeasurer{};
    try layout.layoutTree(&tree, fm.measurer());

    try expectApprox(tree.getNode(b_left).?.geom.border.y, 60, 0.01);
    try expectApprox(tree.getNode(b_right).?.geom.border.y, 100, 0.01);
    try expectApprox(tree.getNode(b_both).?.geom.border.y, 110, 0.01);
}

test "floats: BFC containment and isolation vs non-BFC propagation" {
    const allocator = std.testing.allocator;
    var tree = LayoutTree.init(allocator, 400, 400);
    defer tree.deinit();

    const root = try tree.addNode(.document, .{ .width = .{ .px = 400 } });

    // BFC wrapper (overflow: hidden) contains its float and does not leak it outside.
    const bfc_box = try tree.addNode(.element, .{
        .display = .block,
        .overflow_y = .hidden,
    });
    const inner_f = try tree.addNode(.element, .{ .float = .left, .width = .{ .px = 80 }, .height = .{ .px = 75 } });
    try tree.appendChild(bfc_box, inner_f);
    try tree.appendChild(root, bfc_box);

    // Non-BFC wrapper does not expand for its float, and its float propagates to root BFC.
    const plain_box = try tree.addNode(.element, .{ .display = .block });
    const leaked_f = try tree.addNode(.element, .{ .float = .left, .width = .{ .px = 80 }, .height = .{ .px = 50 } });
    try tree.appendChild(plain_box, leaked_f);
    try tree.appendChild(root, plain_box);

    // Sibling with clear: left clears leaked_f (starts at 75 + 50 = 125).
    const after = try tree.addNode(.element, .{ .display = .block, .clear = .left, .height = .{ .px = 10 } });
    try tree.appendChild(root, after);

    const fm = FallbackMeasurer{};
    try layout.layoutTree(&tree, fm.measurer());

    try expectApprox(tree.getNode(bfc_box).?.geom.content.h, 75, 0.01);
    try expectApprox(tree.getNode(plain_box).?.geom.content.y, 75, 0.01);
    try expectApprox(tree.getNode(plain_box).?.geom.content.h, 0, 0.01);
    try expectApprox(tree.getNode(after).?.geom.border.y, 125, 0.01);
}

test "floats: BFC sibling avoids active float and inline line-boxes shorten around floats" {
    const allocator = std.testing.allocator;
    var tree = LayoutTree.init(allocator, 300, 400);
    defer tree.deinit();

    const root = try tree.addNode(.document, .{ .width = .{ .px = 300 } });
    const fl = try tree.addNode(.element, .{
        .float = .left,
        .width = .{ .px = 100 },
        .height = .{ .px = 40 },
    });
    try tree.appendChild(root, fl);

    // BFC sibling (overflow: hidden, width: auto) fits beside the 100px float in remaining 200px.
    const bfc_sib = try tree.addNode(.element, .{
        .display = .block,
        .overflow_x = .hidden,
        .height = .{ .px = 20 },
    });
    try tree.appendChild(root, bfc_sib);

    // Inline text starts at y=20 (still beside the 40px tall float!) and wraps around it.
    const txt = try tree.addText("alpha beta gamma delta epsilon zeta eta theta", .{ .font_size = 10, .line_height = 20 });
    try tree.appendChild(root, txt);

    const fm = FallbackMeasurer{};
    try layout.layoutTree(&tree, fm.measurer());

    try expectApprox(tree.getNode(bfc_sib).?.geom.border.x, 100, 0.01);
    try expectApprox(tree.getNode(bfc_sib).?.geom.border.w, 200, 0.01);
    try expectApprox(tree.getNode(bfc_sib).?.geom.border.y, 0, 0.01);

    // Line at y=20 starts at x=100 (shortened by float); line at y=40 starts at x=0 (below float).
    var saw_shortened = false;
    var saw_full_width = false;
    for (tree.line_runs.items) |run| {
        if (run.y < 39.0 and run.x >= 99.9) saw_shortened = true;
        if (run.y >= 39.9 and run.x < 1.0) saw_full_width = true;
    }
    try std.testing.expect(saw_shortened);
    try std.testing.expect(saw_full_width);
}

const letters: FallbackMeasurer = .{ .advance_ratio = 1 };

/// Lays out children of a block that is 100 wide and compares where they are. A digit in `flow`
/// stands for the float of that number, and letters are text that is 10 wide and 20 high each.
fn expectBeside(comptime flow: []const u8, floats: []const layout.LayoutStyle, in_span: bool, places: []const [2]f32, comptime lines: []const u8) !void {
    const allocator = std.testing.allocator;
    var tree = LayoutTree.init(allocator, 100, 400);
    defer tree.deinit();
    const root = try tree.addNode(.document, .{ .line_height = 20, .font_size = 10 });
    const parent = if (in_span) try tree.addNode(.element, .{ .display = .inline_flow, .line_height = 20, .font_size = 10 }) else root;
    if (in_span) try tree.appendChild(root, parent);
    var ids: [4]layout.NodeId = undefined;
    var rest: []const u8 = flow;
    while (rest.len > 0) {
        const len = std.mem.indexOfAny(u8, rest, "0123") orelse rest.len;
        if (len > 0) try tree.appendChild(parent, try tree.addText(rest[0..len], .{ .line_height = 20, .font_size = 10 }));
        if (len == rest.len) break;
        const i = rest[len] - '0';
        ids[i] = try tree.addNode(.element, floats[i]);
        try tree.appendChild(parent, ids[i]);
        rest = rest[len + 1 ..];
    }
    try layout.layoutTree(&tree, letters.measurer());

    for (places, 0..) |place, i| {
        const at = tree.getNode(ids[i]).?.geom.margin;
        try std.testing.expectEqual(place, .{ at.x, at.y });
    }
    var got: std.ArrayList(u8) = .empty;
    defer got.deinit(allocator);
    for (tree.line_runs.items) |run| try got.print(allocator, "{s}@{d},{d} ", .{ run.text, run.x, run.y - @mod(run.y, 20) });
    try std.testing.expectEqualStrings(lines, got.items);
}

fn floating(side: @FieldType(layout.LayoutStyle, "float"), width: f32, height: f32) layout.LayoutStyle {
    return .{ .float = side, .width = .{ .px = width }, .height = .{ .px = height } };
}

test "a float after text stands beside its line" {
    const right = floating(.right, 30, 20);
    const left = floating(.left, 30, 20);
    for ([_]bool{ false, true }) |in_span| {
        try expectBeside("aa 0", &.{right}, in_span, &.{.{ 70, 0 }}, "aa@0,0 ");
        try expectBeside("aa 0bb", &.{right}, in_span, &.{.{ 70, 0 }}, "aa @0,0 bb@30,0 ");
        // The text before one at the left makes room.
        try expectBeside("aa 0bb", &.{left}, in_span, &.{.{ 0, 0 }}, "aa @30,0 bb@60,0 ");
        try expectBeside("aa0 bb1 cc", &.{ right, left }, in_span, &.{ .{ 70, 0 }, .{ 0, 20 } }, "aa@0,0  bb@20,0 cc@30,20 ");
    }
}

test "a float without room beside its line goes below it" {
    const wide = floating(.right, 80, 20);
    try expectBeside("aaa 0bbb", &.{wide}, false, &.{.{ 20, 20 }}, "aaa @0,0 bbb@40,0 ");
    // Those after it are not above it.
    try expectBeside("aaa 01bbb", &.{ wide, floating(.right, 10, 20) }, false, &.{ .{ 20, 20 }, .{ 10, 20 } }, "aaa @0,0 bbb@40,0 ");
    // White space at the end of the line does not count, and neither does clearing nothing.
    try expectBeside("aa 0", &.{wide}, false, &.{.{ 20, 0 }}, "aa@0,0 ");
    var clearing = floating(.right, 10, 20);
    clearing.clear = .right;
    try expectBeside("aa01 bb", &.{ floating(.right, 10, 30), clearing }, false, &.{ .{ 90, 0 }, .{ 90, 30 } }, "aa@0,0  bb@20,0 ");
}

test "a blocked float measures a nowrap line only a bounded number of times" {
    const Meter = struct {
        bytes: usize = 0,

        fn measure(ctx: *const anyopaque, text: []const u8, font: layout.TextFont) layout.TextMetrics {
            const self: *@This() = @ptrCast(@alignCast(@constCast(ctx)));
            self.bytes += text.len;
            return letters.measurer().measure(text, font);
        }

        fn cluster(_: *const anyopaque, text: []const u8, font: layout.TextFont, query: layout.ClusterQuery) layout.ClusterPosition {
            const m = letters.measurer();
            return m.cluster_fn(m.ctx, text, font, query);
        }
    };
    var tree = LayoutTree.init(std.testing.allocator, 100, 400);
    defer tree.deinit();
    const style: layout.LayoutStyle = .{ .white_space = .nowrap, .line_height = 20, .font_size = 10 };
    const root = try tree.addNode(.document, style);
    try tree.appendChild(root, try tree.addText("a", style));
    const wide = try tree.addNode(.element, floating(.left, 200, 20));
    try tree.appendChild(root, wide);
    var tail: [1024]u8 = undefined;
    for (&tail, 0..) |*byte, i| byte.* = if (i % 2 == 0) ' ' else 'a';
    try tree.appendChild(root, try tree.addText(&tail, style));
    var meter: Meter = .{};
    try layout.layoutTree(&tree, .{ .ctx = &meter, .measure_fn = Meter.measure, .cluster_fn = Meter.cluster });
    try std.testing.expectEqual(@as(f32, 20), tree.getNode(wide).?.geom.margin.y);
    try std.testing.expect(meter.bytes < 10 * tail.len);
}

test "a word around a float is not parted" {
    try expectBeside("aaaa bb0bb", &.{floating(.right, 20, 20)}, false, &.{.{ 80, 20 }}, "aaaa bb@0,0 bb@70,0 ");
    try expectBeside("aaaaa0bbbb", &.{floating(.right, 40, 20)}, false, &.{.{ 60, 0 }}, "aaaaa@0,0 bbbb@50,0 ");
}
