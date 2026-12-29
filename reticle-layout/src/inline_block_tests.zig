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
