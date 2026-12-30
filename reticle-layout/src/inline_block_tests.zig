const std = @import("std");
const layout = @import("root.zig");
const table_tests = @import("table_tests.zig");

const LayoutTree = layout.LayoutTree;
const Edges = layout.Edges;
const FallbackMeasurer = layout.FallbackMeasurer;
const expectApprox = table_tests.expectApprox;

test "ifc: inline-block shrink-to-fit sizing and vertical-align modes" {
    const allocator = std.testing.allocator;
    var tree = LayoutTree.init(allocator, 400, 300);
    defer tree.deinit();

    const root = try tree.addNode(.document, .{ .width = .{ .px = 400 } });

    // Shrink-to-fit inline-block with auto width: "hello" at font_size 10 => 5 * 6 = 30px + padding 10 = 40px.
    const ib_stf = try tree.addNode(.element, .{
        .display = .inline_block,
        .padding = Edges.symmetric(0, 5),
        .vertical_align = .top,
    });
    const ib_txt = try tree.addText("hello", .{ .font_size = 10, .line_height = 20 });
    try tree.appendChild(ib_stf, ib_txt);

    // Tall inline-block establishes 60px line height.
    const ib_tall = try tree.addNode(.element, .{
        .display = .inline_block,
        .width = .{ .px = 40 },
        .height = .{ .px = 60 },
        .vertical_align = .top,
    });
    const ib_mid = try tree.addNode(.element, .{
        .display = .inline_block,
        .width = .{ .px = 40 },
        .height = .{ .px = 20 },
        .vertical_align = .middle,
    });
    const ib_bot = try tree.addNode(.element, .{
        .display = .inline_block,
        .width = .{ .px = 40 },
        .height = .{ .px = 20 },
        .vertical_align = .bottom,
    });

    try tree.appendChild(root, ib_stf);
    try tree.appendChild(root, ib_tall);
    try tree.appendChild(root, ib_mid);
    try tree.appendChild(root, ib_bot);

    const fm = FallbackMeasurer{};
    try layout.layoutTree(&tree, fm.measurer());

    try expectApprox(tree.getNode(ib_stf).?.geom.content.w, 30, 0.01);
    try expectApprox(tree.getNode(ib_stf).?.geom.border.w, 40, 0.01);
    try expectApprox(tree.getNode(ib_stf).?.geom.border.y, 0, 0.01);
    try expectApprox(tree.getNode(ib_tall).?.geom.border.y, 0, 0.01);
    try expectApprox(tree.getNode(ib_mid).?.geom.border.y, 20, 0.01);
    try expectApprox(tree.getNode(ib_bot).?.geom.border.y, 40, 0.01);
}

test "ifc: white-space normal, nowrap, pre, and pre_wrap" {
    const allocator = std.testing.allocator;
    const fm = FallbackMeasurer{};

    // nowrap: stays on a single line even when exceeding container width.
    {
        var tree = LayoutTree.init(allocator, 50, 200);
        defer tree.deinit();
        const root = try tree.addNode(.document, .{ .width = .{ .px = 50 }, .font_size = 10, .line_height = 20, .white_space = .nowrap });
        const txt = try tree.addText("one two three four five", .{ .font_size = 10, .line_height = 20, .white_space = .nowrap });
        try tree.appendChild(root, txt);
        try layout.layoutTree(&tree, fm.measurer());

        try expectApprox(tree.getNode(root).?.geom.content.h, 20, 0.01);
        for (tree.line_runs.items) |run| {
            try expectApprox(run.y, 5, 0.01);
        }
    }

    // pre: preserves spaces and explicit newlines without soft-wrapping.
    {
        var tree = LayoutTree.init(allocator, 50, 200);
        defer tree.deinit();
        const root = try tree.addNode(.document, .{ .width = .{ .px = 50 }, .font_size = 10, .line_height = 20, .white_space = .pre });
        const txt = try tree.addText("  a  b\n\nc d e f g", .{ .font_size = 10, .line_height = 20, .white_space = .pre });
        try tree.appendChild(root, txt);
        try layout.layoutTree(&tree, fm.measurer());

        // 3 explicit lines => height = 60.
        try expectApprox(tree.getNode(root).?.geom.content.h, 60, 0.01);
        // The leading and the double spaces are kept.
        try std.testing.expect(tree.line_runs.items.len > 0);
        try std.testing.expectEqualStrings("  a  b", tree.line_runs.items[0].text);
        try expectApprox(tree.line_runs.items[0].x, 0, 0.01);
    }

    // pre_wrap: preserves newlines AND soft-wraps long lines.
    {
        var tree = LayoutTree.init(allocator, 50, 200);
        defer tree.deinit();
        const root = try tree.addNode(.document, .{ .width = .{ .px = 50 }, .font_size = 10, .line_height = 20, .white_space = .pre_wrap });
        const txt = try tree.addText("ab cd ef gh\nij", .{ .font_size = 10, .line_height = 20, .white_space = .pre_wrap });
        try tree.appendChild(root, txt);
        try layout.layoutTree(&tree, fm.measurer());

        // First paragraph wraps into >= 2 lines, plus explicit newline for "ij" => >= 3 lines (60px).
        try std.testing.expect(tree.getNode(root).?.geom.content.h >= 60.0);
    }
}

test "ifc: word-break break_all and overflow-wrap break_word with UTF-8" {
    const allocator = std.testing.allocator;
    const fm = FallbackMeasurer{};

    // word-break: break_all breaks long word across multiple lines.
    {
        var tree = LayoutTree.init(allocator, 30, 200);
        defer tree.deinit();
        const root = try tree.addNode(.document, .{ .width = .{ .px = 30 }, .font_size = 10, .line_height = 20, .word_break = .break_all });
        // 10 chars * 6px = 60px => 2 lines of 5 chars (30px each).
        const txt = try tree.addText("abcdefghij", .{ .font_size = 10, .line_height = 20, .word_break = .break_all });
        try tree.appendChild(root, txt);
        try layout.layoutTree(&tree, fm.measurer());

        try expectApprox(tree.getNode(root).?.geom.content.h, 40, 0.01);
    }

    // overflow-wrap: break_word splits an unbreakable UTF-8 word cleanly at codepoint boundaries.
    {
        var tree = LayoutTree.init(allocator, 24, 200);
        defer tree.deinit();
        const root = try tree.addNode(.document, .{ .width = .{ .px = 24 }, .font_size = 10, .line_height = 20, .overflow_wrap = .break_word });
        // 8 UTF-8 codepoints (each 6px at font_size 10 => 48px) in 24px => 2 lines of 4 codepoints.
        const txt = try tree.addText("αβγδεζηθ", .{ .font_size = 10, .line_height = 20, .overflow_wrap = .break_word });
        try tree.appendChild(root, txt);
        try layout.layoutTree(&tree, fm.measurer());

        try expectApprox(tree.getNode(root).?.geom.content.h, 40, 0.01);
        try std.testing.expectEqual(@as(usize, 2), tree.line_runs.items.len);
        try std.testing.expect(std.unicode.utf8ValidateSlice(tree.line_runs.items[0].text));
        try std.testing.expect(std.unicode.utf8ValidateSlice(tree.line_runs.items[1].text));
    }
}

test "ifc: multi-line inline_flow wrapper bounding box and clean re-layout" {
    const allocator = std.testing.allocator;
    var tree = LayoutTree.init(allocator, 80, 200);
    defer tree.deinit();

    const root = try tree.addNode(.document, .{ .width = .{ .px = 80 }, .font_size = 10, .line_height = 20 });
    const span = try tree.addNode(.element, .{ .display = .inline_flow });
    const t = try tree.addText("alpha beta gamma delta", .{ .font_size = 10, .line_height = 20, .overflow_wrap = .break_word });
    try tree.appendChild(span, t);
    try tree.appendChild(root, span);

    const fm = FallbackMeasurer{};
    try layout.layoutTree(&tree, fm.measurer());

    const g1 = tree.getNode(span).?.geom.content;
    try std.testing.expect(g1.w > 0 and g1.w <= 80.01);
    try std.testing.expect(g1.h >= 30.0);

    // Re-layout at wider width must reset stale bounds cleanly to one line of 10px text.
    tree.getNodeMut(root).?.style.width = .{ .px = 400 };
    try layout.layoutTree(&tree, fm.measurer());
    const g2 = tree.getNode(span).?.geom.content;
    try expectApprox(g2.h, 10, 0.01);
}

test "a box without lines stands on its margin, and a check box on its border" {
    const fm: FallbackMeasurer = .{};
    for ([_]bool{ false, true }, [_]f32{ 0, 5 }) |on_border, above| {
        var tree: LayoutTree = .init(std.testing.allocator, 400, 300);
        defer tree.deinit();
        const root = try tree.addNode(.document, .{ .font_size = 0, .line_height = 0 });
        const style: layout.LayoutStyle = .{ .display = .inline_block, .width = .{ .px = 10 }, .height = .{ .px = 10 }, .border = .all(3), .margin = .{ .bottom = 5 }, .stands_on_border = on_border };
        var other = style;
        other.margin = .{};
        other.stands_on_border = false;
        const box = try tree.addNode(.element, style);
        const beside = try tree.addNode(.element, other);
        try tree.appendChild(root, box);
        try tree.appendChild(root, beside);
        try layout.layoutTree(&tree, fm.measurer());
        try std.testing.expectEqual(5 - above, tree.nodes.items[beside].geom.border.y);
        try std.testing.expectEqual(0, tree.nodes.items[box].geom.border.y);
    }
}

test "boxes and text stand above the baseline as far as they say" {
    const fm: FallbackMeasurer = .{};
    const small: layout.LayoutStyle = .{ .display = .inline_block, .width = .{ .px = 10 }, .height = .{ .px = 10 } };
    for ([_]layout.Raise{ .{ .by = .{ .px = 4 } }, .{ .by = .{ .pct = -50 } }, .super, .sub }, [_]f32{ 4, -10, 4, -2.796875 }) |raise, up| {
        var tree: LayoutTree = .init(std.testing.allocator, 400, 300);
        defer tree.deinit();
        const root = try tree.addNode(.document, .{ .font_size = 9, .line_height = 20 });
        const span = try tree.addNode(.element, .{ .display = .inline_flow, .font_size = 9, .line_height = 20, .raise = raise });
        const inner = try tree.addNode(.element, small);
        const text = try tree.addText("a", .{ .font_size = 9, .line_height = 20 });
        const beside = try tree.addNode(.element, small);
        try tree.appendChild(root, span);
        try tree.appendChild(span, inner);
        try tree.appendChild(span, text);
        try tree.appendChild(root, beside);
        try layout.layoutTree(&tree, fm.measurer());
        const line = tree.nodes.items[beside].geom.border.bottom();
        try expectApprox(line - up, tree.nodes.items[inner].geom.border.bottom(), 0.02);
        try expectApprox(line - up, tree.line_runs.items[0].baseline, 0.02);
    }
}

test "a box whose last block scrolls stands on the margin of that" {
    const fm: FallbackMeasurer = .{};
    for ([_]layout.Overflow{ .hidden, .hidden, .visible, .visible }, [_][]const u8{ "", "a", "", "a" }, [_]f32{ 34, 34, 54, 0 }) |overflow, letters, bottom| {
        var tree: LayoutTree = .init(std.testing.allocator, 400, 300);
        defer tree.deinit();
        const root = try tree.addNode(.document, .{ .font_size = 0, .line_height = 0 });
        const beside = try tree.addNode(.element, .{ .display = .inline_block, .width = .{ .px = 10 } });
        const outer = try tree.addNode(.element, .{ .display = .inline_block, .padding = .{ .bottom = 20 }, .border = .{ .bottom = 0 } });
        const inner = try tree.addNode(.element, .{ .overflow_x = overflow, .overflow_y = overflow, .width = .{ .px = 30 }, .height = .{ .px = 30 }, .margin = .{ .bottom = 4 }, .font_size = 0, .line_height = 0 });
        try tree.appendChild(root, beside);
        try tree.appendChild(root, outer);
        try tree.appendChild(outer, inner);
        try tree.appendChild(inner, try tree.addText(letters, .{ .font_size = 0, .line_height = 0 }));
        try layout.layoutTree(&tree, fm.measurer());
        try expectApprox(bottom, tree.nodes.items[beside].geom.border.bottom() - tree.nodes.items[outer].geom.border.y, 0.01);
    }
}
