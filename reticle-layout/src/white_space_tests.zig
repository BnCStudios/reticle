const std = @import("std");
const layout = @import("root.zig");
const testing = std.testing;

const letters: layout.FallbackMeasurer = .{ .advance_ratio = 0.625 };

/// Text in a style of its own; an empty text stands for a box of 7 pixels.
const Part = struct { []const u8, layout.LayoutStyle };

const Page = struct {
    tree: layout.LayoutTree,
    root: layout.NodeId,

    /// Every character is 10 pixels wide and every line 20 high.
    fn init(style: layout.LayoutStyle, parts: []const Part) !Page {
        var tree: layout.LayoutTree = .init(testing.allocator, 1000, 400);
        errdefer tree.deinit();
        const document = try tree.addNode(.document, .{});
        const root = try tree.addNode(.element, style);
        try tree.appendChild(document, root);
        for (parts) |part| {
            const child = if (part[0].len == 0)
                try tree.addNode(.element, .{ .display = .inline_block, .width = .{ .px = 7 }, .height = .{ .px = 5 } })
            else
                try tree.addText(part[0], part[1]);
            try tree.appendChild(root, child);
        }
        try layout.layoutTree(&tree, letters.measurer());
        return .{ .tree = tree, .root = root };
    }

    fn deinit(self: *Page) void {
        self.tree.deinit();
    }

    /// Each line as its texts, after where the first one starts unless that is at the edge.
    fn expectLines(self: *Page, expected: []const u8) !void {
        var out: std.ArrayList(u8) = .empty;
        defer out.deinit(testing.allocator);
        var y: f32 = 0;
        for (self.tree.line_runs.items) |run| {
            const line = @floor(run.y / 20);
            while (y < line) : (y += 1) try out.append(testing.allocator, '\n');
            if (run.x > 0 and (out.items.len == 0 or out.items[out.items.len - 1] == '\n')) {
                try out.print(testing.allocator, "{d}:", .{run.x});
            }
            try out.appendSlice(testing.allocator, run.text);
        }
        try testing.expectEqualStrings(expected, out.items);
    }

    fn width(self: *const Page) f32 {
        return self.tree.nodes.items[self.root].geom.content.w;
    }
};

fn expectLines(width: f32, style: layout.LayoutStyle, text: []const u8, expected: []const u8) !void {
    var block = style;
    block.width = .{ .px = width };
    var page: Page = try .init(block, &.{.{ text, style }});
    defer page.deinit();
    try page.expectLines(expected);
}

test "which white space is kept and where lines end" {
    const text = "ab  cd \n ef";
    try expectLines(50, .{}, text, "ab cd\nef");
    try expectLines(50, .{ .white_space = .nowrap }, text, "ab cd ef");
    try expectLines(50, .{ .white_space = .pre }, text, "ab  cd \n ef");
    try expectLines(200, .{ .white_space = .pre_line }, text, "ab cd\nef");
    try expectLines(40, .{ .white_space = .pre_line }, text, "ab\ncd\nef");
    // Spaces hang at the end of a line, or take a place of their own.
    try expectLines(20, .{ .white_space = .pre_wrap }, text, "ab  \ncd \n \nef");
    try expectLines(30, .{ .white_space = .break_spaces }, text, "ab \n \ncd \n ef");
}

test "white space of neighbours is one space, and belongs to the first" {
    var page: Page = try .init(.{}, &.{ .{ " a ", .{} }, .{ " ", .{} }, .{ " b", .{} }, .{ " ", .{} } });
    defer page.deinit();
    try page.expectLines("a b");
    try testing.expectEqual(20, page.tree.line_runs.items[1].x);
}

test "a line ends only where a word ends" {
    const nowrap: layout.LayoutStyle = .{ .white_space = .nowrap };
    var glued: Page = try .init(.{ .width = .{ .px = 60 } }, &.{ .{ "aa b", .{} }, .{ "cc", .{} }, .{ "d ee", .{} } });
    defer glued.deinit();
    try glued.expectLines("aa\nbccd\nee");
    var whole: Page = try .init(.{ .width = .{ .px = 60 } }, &.{ .{ "aa ", .{} }, .{ "b c d", nowrap }, .{ " e", .{} } });
    defer whole.deinit();
    try whole.expectLines("aa\nb c d\ne");
    // Lines may end beside a box and after an invisible space.
    var boxes: Page = try .init(.{ .width = .{ .px = 27 } }, &.{ .{ "aa", .{} }, .{ "", .{} }, .{ "bb", .{} } });
    defer boxes.deinit();
    try boxes.expectLines("aa\nbb");
    try expectLines(45, .{}, "aa\u{200B}bbb", "aa\u{200B}\nbbb");
    try expectLines(25, .{}, "aaa \u{200B}", "aaa");
    try expectLines(25, .{ .white_space = .pre_wrap }, "aaa \u{200B}", "aaa ");
    const pre: layout.LayoutStyle = .{ .white_space = .pre };
    var kept: Page = try .init(.{ .width = .{ .px = 45 } }, &.{ .{ "aa", pre }, .{ "\u{200B}", .{} }, .{ " bbb", pre } });
    defer kept.deinit();
    try kept.expectLines("aa\u{200B}\n bbb");
}

test "lines end where the narrowest width of a box assumes" {
    const wbr: Part = .{ "\u{200B}", .{} };
    const box: Part = .{ "", .{} };
    for (std.enums.values(layout.box.WhiteSpace)) |white_space| {
        const style: layout.LayoutStyle = .{ .white_space = white_space };
        const word: Part = .{ "aaaa", style };
        const spaced: Part = .{ " aaaa", style };
        const all = [_][]const Part{
            &.{ word, wbr, box },             &.{ box, wbr, word },                  &.{ box, wbr, box },
            &.{ wbr, word, box },             &.{ word, box, wbr },                  &.{ word, wbr, wbr, word },
            &.{ word, wbr, spaced },          &.{ word, spaced, wbr, box },          &.{ word, .{ " ", style }, wbr, word },
            &.{ word, .{ " ", style }, wbr }, &.{ word, wbr, .{ " ", style }, box }, &.{ word, .{ " ", style }, wbr, spaced },
            &.{ box, box, wbr, box },
        };
        for (all, 0..) |parts, i| {
            errdefer std.debug.print("{t} {d}\n", .{ white_space, i });
            var narrow = style;
            narrow.width = .min_content;
            var page: Page = try .init(narrow, parts);
            defer page.deinit();
            for (page.tree.nodes.items[page.root].children.items) |id| {
                // Spaces may hang out of the box.
                if (white_space == .pre_wrap and std.mem.startsWith(u8, page.tree.nodes.items[id].text, " ")) continue;
                const content = page.tree.nodes.items[id].geom.content;
                try testing.expect(content.x + content.w <= page.width() + 0.01);
            }
        }
    }
    var nowrap: Page = try .init(.{ .width = .{ .px = 45 }, .white_space = .nowrap }, &.{ .{ "aaa", .{ .white_space = .nowrap } }, wbr, box });
    defer nowrap.deinit();
    try testing.expectEqual(0, nowrap.tree.nodes.items[nowrap.tree.nodes.items[nowrap.root].children.items[2]].geom.content.x);
}

test "a long word is cut only when it has the line for itself" {
    const cut: layout.LayoutStyle = .{ .overflow_wrap = .break_word };
    try expectLines(30, cut, "a bcdef", "a\nbcd\nef");
    var page: Page = try .init(.{ .width = .{ .px = 40 } }, &.{ .{ "ab", .{} }, .{ "cdefgh", cut } });
    defer page.deinit();
    try page.expectLines("abcd\nefgh");
}

test "tabs reach to the next stop" {
    const pre: layout.LayoutStyle = .{ .white_space = .pre, .tab_size = .{ .spaces = 4 } };
    var page: Page = try .init(pre, &.{.{ "a\tbcd\te\n\tf", pre }});
    defer page.deinit();
    const Run = struct { []const u8, f32, f32 };
    const expected = [_]Run{ .{ "a", 0, 10 }, .{ "\t", 10, 30 }, .{ "bcd", 40, 30 }, .{ "\t", 70, 10 }, .{ "e", 80, 10 }, .{ "\t", 0, 40 }, .{ "f", 40, 10 } };
    try testing.expectEqual(expected.len, page.tree.line_runs.items.len);
    for (expected, page.tree.line_runs.items) |want, run| {
        try testing.expectEqualStrings(want[0], run.text);
        try testing.expectEqual(want[1], run.x);
        try testing.expectEqual(want[2], run.width);
    }
    const m = letters.measurer();
    // A tab that could hardly be seen reaches one stop further.
    try testing.expectEqual(41, layout.tabWidth(.{ .px = 40 }, .{}, 39, m));
    try testing.expectEqual(35, layout.tabWidth(.{ .px = 40 }, .{}, 5, m));
    try testing.expectEqual(26, layout.tabWidth(.{ .spaces = 2 }, .{ .letter_spacing = 1, .word_spacing = 2 }, 0, m));
    try testing.expectEqual(0, layout.tabWidth(.{ .spaces = 0 }, .{}, 3, m));
}

test "the first line starts after the indent" {
    try expectLines(60, .{ .text_indent = .{ .px = 20 } }, "aa bb cc", "20:aa\nbb cc");
    try expectLines(60, .{ .text_indent = .{ .px = -10 } }, "aa bb c", "aa bb c");
    try expectLines(200, .{ .text_indent = .{ .pct = 10 }, .white_space = .pre }, "a\nb", "20:a\nb");
}

test "only the first line of a block starts after the indent" {
    // Blocks part the lines of a block, but a float stands beside the line that it is in.
    for ([_]struct { layout.LayoutStyle, []const u8, f32 }{
        .{ .{ .float = .right, .width = .{ .px = 10 }, .height = .{ .px = 5 } }, "a", 30 },
        .{ .{ .float = .right, .width = .{ .px = 10 }, .height = .{ .px = 5 } }, " ", 20 },
        .{ .{ .display = .block, .height = .{ .px = 5 } }, "a", 0 },
        .{ .{ .display = .block, .height = .{ .px = 5 } }, " ", 0 },
    }) |case| {
        const indented: layout.LayoutStyle = .{ .text_indent = .{ .px = 20 } };
        var tree: layout.LayoutTree = .init(testing.allocator, 100, 400);
        defer tree.deinit();
        const root = try tree.addNode(.document, indented);
        try tree.appendChild(root, try tree.addText(case[1], .{}));
        try tree.appendChild(root, try tree.addNode(.element, case[0]));
        try tree.appendChild(root, try tree.addText("b", .{}));
        try layout.layoutTree(&tree, letters.measurer());
        const runs = tree.line_runs.items;
        try testing.expectEqual(case[2], runs[runs.len - 1].x);
        if (runs.len == 2) try testing.expectEqual(20, runs[0].x);
    }
}

test "a line is as high as the text of the break that ends it" {
    const tall: layout.LayoutStyle = .{ .white_space = .pre_line, .line_height = 60 };
    var page: Page = try .init(.{}, &.{ .{ "a", .{} }, .{ "\n", tall }, .{ "b", .{} } });
    defer page.deinit();
    const runs = page.tree.line_runs.items;
    // The first line is 60 high and has its letter in the middle.
    try testing.expectApproxEqAbs(40, runs[1].y - runs[0].y, 0.001);
}

test "hanging spaces do not move text that is aligned to the right" {
    const style: layout.LayoutStyle = .{ .white_space = .pre_wrap, .text_align = .right };
    try expectLines(40, style, "aaa   bb", "10:aaa   \n20:bb");
    // At the end of the text they count as far as they have room.
    try expectLines(40, style, "aa ", "10:aa ");
    try expectLines(40, style, "aaa   ", "aaa   ");
}

test "spaces grow until the line is full" {
    var page: Page = try .init(.{ .width = .{ .px = 80 }, .justify = true }, &.{ .{ "a b ", .{} }, .{ "c d e f", .{} } });
    defer page.deinit();
    try page.expectLines("a b c d\ne f");
    const runs = page.tree.line_runs.items;
    const each: f32 = 10.0 / 3.0;
    try testing.expectApproxEqAbs(40 + 2 * each, runs[1].x, 0.02);
    try testing.expectApproxEqAbs(80, runs[1].x + runs[1].width, 0.02);
    try testing.expectEqual(0, runs[2].font.word_spacing);
    // A space that a line ends in stays as it is.
    const kept: layout.LayoutStyle = .{ .white_space = .break_spaces };
    var ended: Page = try .init(.{ .width = .{ .px = 50 }, .justify = true }, &.{.{ "a b cc", kept }});
    defer ended.deinit();
    try ended.expectLines("a b \ncc");
    try testing.expectApproxEqAbs(10, ended.tree.line_runs.items[0].font.word_spacing, 0.001);
}

test "a line break can clear floats" {
    for ([_]struct { layout.box.Clear, f32 }{ .{ .none, 20 }, .{ .right, 20 }, .{ .left, 50 }, .{ .both, 50 } }) |case| {
        var tree: layout.LayoutTree = .init(testing.allocator, 100, 400);
        defer tree.deinit();
        const root = try tree.addNode(.document, .{});
        const beside = try tree.addNode(.element, .{ .float = .left, .width = .{ .px = 10 }, .height = .{ .px = 50 } });
        try tree.appendChild(root, beside);
        try tree.appendChild(root, try tree.addText("a\nb", .{ .white_space = .pre_line, .clear = case[0] }));
        try layout.layoutTree(&tree, letters.measurer());
        const runs = tree.line_runs.items;
        try testing.expectApproxEqAbs(case[1], runs[1].y - runs[0].y, 0.001);
    }
}

test "a box is as wide as its longest line" {
    // The invisible space is as wide as any character here.
    const cases = [_]struct { style: layout.LayoutStyle, text: []const u8, least: f32, most: f32 }{
        .{ .style = .{}, .text = " aa  b\n ccc ", .least = 30, .most = 80 },
        .{ .style = .{ .white_space = .pre }, .text = "aa b \nc", .least = 50, .most = 50 },
        .{ .style = .{ .white_space = .pre_wrap }, .text = "aa b \nc", .least = 20, .most = 50 },
        .{ .style = .{ .white_space = .pre_line }, .text = " aa  b \nc", .least = 20, .most = 40 },
        .{ .style = .{ .white_space = .pre, .tab_size = .{ .spaces = 4 } }, .text = "a\tb", .least = 50, .most = 50 },
        .{ .style = .{ .text_indent = .{ .px = 15 } }, .text = "aa b", .least = 35, .most = 55 },
        .{ .style = .{}, .text = "aaa\u{200B}bbbb c", .least = 40, .most = 100 },
        .{ .style = .{ .white_space = .nowrap }, .text = "aaa\u{200B}bb", .least = 60, .most = 60 },
        .{ .style = .{}, .text = "aaa \u{200B}", .least = 30, .most = 30 },
        .{ .style = .{}, .text = "aaa \u{200B}bb", .least = 30, .most = 60 },
        .{ .style = .{ .letter_spacing = 1, .word_spacing = 2 }, .text = "aa b", .least = 22, .most = 46 },
    };
    for (cases) |case| {
        errdefer std.debug.print("\"{s}\"\n", .{case.text});
        var style = case.style;
        style.width = .min_content;
        var least: Page = try .init(style, &.{.{ case.text, case.style }});
        defer least.deinit();
        try testing.expectEqual(case.least, least.width());
        style.width = .max_content;
        var most: Page = try .init(style, &.{.{ case.text, case.style }});
        defer most.deinit();
        try testing.expectEqual(case.most, most.width());
    }
    // Words and white space go on from one text to the next.
    var page: Page = try .init(.{ .width = .max_content }, &.{ .{ "a ", .{} }, .{ " b", .{} }, .{ "c ", .{} } });
    defer page.deinit();
    try testing.expectEqual(40, page.width());
    var word: Page = try .init(.{ .width = .min_content }, &.{ .{ "a ", .{} }, .{ " b", .{} }, .{ "c ", .{} } });
    defer word.deinit();
    try testing.expectEqual(20, word.width());
}
