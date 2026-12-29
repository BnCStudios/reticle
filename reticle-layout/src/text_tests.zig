const std = @import("std");
const layout = @import("root.zig");

/// Letters of 10 pixels. "V" and a space stand closer to an "A", "fi" is one
/// letter, "xyz" stand 4 further apart, and lines have a gap.
const TestFont = struct {
    fn measurer() layout.TextMeasurer {
        return .{ .ctx = &unused, .measure_fn = measure, .cluster_fn = cluster };
    }

    const unused: u8 = 0;

    fn measure(ctx: *const anyopaque, text: []const u8, font: layout.TextFont) layout.TextMetrics {
        return .{
            .width = cluster(ctx, text, font, .{ .index = text.len }).x,
            .ascent = 15,
            .descent = 4,
            .line_height = 21,
        };
    }

    fn cluster(_: *const anyopaque, text: []const u8, font: layout.TextFont, query: layout.ClusterQuery) layout.ClusterPosition {
        var at: usize = 0;
        var x: f32 = 0;
        while (at < text.len) {
            const len: usize = if (std.mem.startsWith(u8, text[at..], "fi")) 2 else 1;
            var end = x + 10 + @as(f32, @floatFromInt(font.id));
            if (at > 0 and text[at - 1] == 'A' and (text[at] == 'V' or text[at] == ' ')) end -= 3.01;
            if (at > 0 and (text[at] == 'y' or text[at] == 'z') and text[at] == text[at - 1] + 1) end += 4;
            if (switch (query) {
                .index => |index| at + len > index,
                .x => |limit| end > limit,
            }) break;
            at += len;
            x = end;
        }
        return .{ .index = at, .x = x };
    }
};

const Page = struct {
    tree: layout.LayoutTree,
    root: layout.NodeId,

    fn init(width: f32, style: layout.LayoutStyle, texts: []const []const u8) !Page {
        var tree = layout.LayoutTree.init(std.testing.allocator, width, 400);
        errdefer tree.deinit();
        const root = try tree.addNode(.document, style);
        for (texts) |text| {
            const span = try tree.addNode(.element, .{ .display = .inline_flow });
            try tree.appendChild(root, span);
            try tree.appendChild(span, try tree.addText(text, style));
        }
        try layout.layoutTree(&tree, TestFont.measurer());
        return .{ .tree = tree, .root = root };
    }

    fn deinit(self: *Page) void {
        self.tree.deinit();
    }

    fn expectRuns(self: *Page, expected: []const []const u8) !void {
        const runs = self.tree.line_runs.items;
        errdefer for (runs) |run| std.debug.print("run \"{s}\" at {d},{d}\n", .{ run.text, run.x, run.y });
        try std.testing.expectEqual(expected.len, runs.len);
        for (expected, runs) |text, run| try std.testing.expectEqualStrings(text, run.text);
    }
};

test "the words of a line are one run, as wide as the text is painted" {
    var page: Page = try .init(400, .{}, &.{ "to AV fi", "end" });
    defer page.deinit();
    try page.expectRuns(&.{ "to AV fi", "end" });
    const runs = page.tree.line_runs.items;
    // Seven letters, 3.01 closer; the next text starts at a whole 64th.
    try std.testing.expectEqual(@ceil(66.99 * 64.0) / 64.0, runs[0].width);
    try std.testing.expectEqual(runs[0].width, runs[1].x);
}

test "a line has room for text that only fits as a whole" {
    // Measured one by one, the first two words would take 30.
    var page: Page = try .init(28, .{}, &.{"A x y"});
    defer page.deinit();
    try page.expectRuns(&.{ "A x", "y" });
}

test "a line wraps text that does not fit as a whole" {
    // Letters of 10 that take 24 together, and 38 all three.
    var letters: Page = try .init(22, .{ .word_break = .break_all }, &.{"xyzxa"});
    defer letters.deinit();
    try letters.expectRuns(&.{ "x", "y", "zx", "a" });
    var wider: Page = try .init(37, .{ .word_break = .break_all }, &.{"xyz"});
    defer wider.deinit();
    try wider.expectRuns(&.{ "xy", "z" });
    // A line that must not wrap stays whole.
    var whole: Page = try .init(22, .{ .white_space = .nowrap, .word_break = .break_all }, &.{"xyz"});
    defer whole.deinit();
    try whole.expectRuns(&.{"xyz"});
}

test "collapsed white space does not join separate words" {
    var page: Page = try .init(400, .{}, &.{"a\n   b\t\tc"});
    defer page.deinit();
    try page.expectRuns(&.{ "a", " b", " ", "c" });
    try std.testing.expectEqual(40, page.tree.line_runs.items[3].x);
}

test "the half leading is rounded down and text boxes do not contain it" {
    const cases = [_]struct { line_height: ?f32, y: f32, height: f32 }{
        .{ .line_height = null, .y = 1, .height = 21 },
        .{ .line_height = 0, .y = -10, .height = 0 },
        .{ .line_height = 24, .y = 2, .height = 24 },
        .{ .line_height = 18, .y = -1, .height = 18 },
        .{ .line_height = 10, .y = -5, .height = 10 },
    };
    for (cases) |case| {
        errdefer std.debug.print("line height {?d}\n", .{case.line_height});
        var page: Page = try .init(400, .{ .line_height = case.line_height }, &.{"text"});
        defer page.deinit();
        const run = page.tree.line_runs.items[0];
        try std.testing.expectEqual(case.y, run.y);
        try std.testing.expectEqual(19, run.height);
        try std.testing.expectEqual(case.y + 15, run.baseline);
        try std.testing.expectEqual(case.height, page.tree.nodes.items[page.root].geom.content.h);
        const span = page.tree.nodes.items[page.root].children.items[0];
        try std.testing.expectEqual(layout.Rect{ .x = 0, .y = case.y, .w = 40, .h = 19 }, page.tree.nodes.items[span].geom.content);
    }
}

test "a broken word keeps its clusters whole" {
    var page: Page = try .init(25, .{ .overflow_wrap = .break_word }, &.{"afifixfi"});
    defer page.deinit();
    try page.expectRuns(&.{ "afi", "fix", "fi" });
    var narrow: Page = try .init(5, .{ .overflow_wrap = .break_word }, &.{"fix"});
    defer narrow.deinit();
    try narrow.expectRuns(&.{ "fi", "x" });
}

test "every style is measured with its own font" {
    var tree = layout.LayoutTree.init(std.testing.allocator, 400, 400);
    defer tree.deinit();
    const root = try tree.addNode(.document, .{});
    try tree.appendChild(root, try tree.addText("ab", .{ .font = 7 }));
    const box = try tree.addNode(.element, .{ .display = .inline_block, .font = 2 });
    try tree.appendChild(root, box);
    try tree.appendChild(box, try tree.addText("ab ab", .{ .font = 2 }));
    try layout.layoutTree(&tree, TestFont.measurer());
    const runs = tree.line_runs.items;
    try std.testing.expectEqual(2, runs.len);
    // The box inside is laid out first.
    try std.testing.expectEqual(7, runs[1].font.id);
    try std.testing.expectEqual(34, runs[1].width);
    try std.testing.expectEqual(34, runs[0].x);
    try std.testing.expectEqual(60, tree.nodes.items[box].geom.content.w);
}

test "a box in a line stands on its last line of text" {
    var tree = layout.LayoutTree.init(std.testing.allocator, 400, 400);
    defer tree.deinit();
    const root = try tree.addNode(.document, .{});
    try tree.appendChild(root, try tree.addText("x", .{}));
    const box = try tree.addNode(.element, .{ .display = .inline_block, .width = .{ .px = 15 }, .padding = .all(3) });
    try tree.appendChild(root, box);
    const inner = try tree.addNode(.element, .{});
    try tree.appendChild(box, inner);
    try tree.appendChild(inner, try tree.addText("a b", .{}));
    const aside = try tree.addNode(.element, .{ .position = .absolute, .top = .{ .px = 100 } });
    try tree.appendChild(box, aside);
    try tree.appendChild(aside, try tree.addText("c", .{}));
    try layout.layoutTree(&tree, TestFont.measurer());
    // The first line of the box is 21 above.
    var outer: f32 = 0;
    var last: f32 = 0;
    for (tree.line_runs.items) |run| {
        if (std.mem.eql(u8, run.text, "x")) outer = run.baseline;
        if (std.mem.eql(u8, run.text, "b")) last = run.baseline;
    }
    try std.testing.expectEqual(3 + 21 + 16, outer);
    try std.testing.expectEqual(outer, last);
}

test "cluster positions without a font" {
    const fallback: layout.FallbackMeasurer = .{ .advance_ratio = 0.5 };
    const m = fallback.measurer();
    const font: layout.TextFont = .{ .size = 20 };
    try std.testing.expectEqual(10, m.clusterX("a\u{e9}b", 2, font));
    try std.testing.expectEqual(20, m.clusterX("a\u{e9}b", 3, font));
    try std.testing.expectEqual(30, m.clusterX("a\u{e9}b", 4, font));
    try std.testing.expectEqual(3, m.clusterBefore("a\u{e9}b", 29, font));
    try std.testing.expectEqual(4, m.clusterBefore("a\u{e9}b", 99, font));
    try std.testing.expectEqual(0, m.clusterBefore("a", -1, font));
}
