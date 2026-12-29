const std = @import("std");
const layout = @import("root.zig");
const testing = std.testing;

const Frame = layout.Frame;
const LayoutStyle = layout.LayoutStyle;
const NodeId = layout.NodeId;
const Rect = layout.Rect;

/// Every letter is 10 wide, 16 above and 4 below the baseline, in lines that are 25 apart.
const letters: layout.FallbackMeasurer = .{ .advance_ratio = 0.5 };

const vertical_rl: Frame = .{ .mode = .vertical_rl };
const vertical_lr: Frame = .{ .mode = .vertical_lr };
const rtl: Frame = .{ .rtl = true };

const Page = struct {
    tree: layout.LayoutTree,

    /// A viewport of 400 by 300 with a page that fills it.
    fn init(root: LayoutStyle) !Page {
        var self: Page = .{ .tree = .init(testing.allocator, 400, 300) };
        errdefer self.tree.deinit();
        var style = root;
        style.width = .{ .px = 400 };
        style.height = .{ .px = 300 };
        _ = try self.tree.addNode(.document, style);
        return self;
    }

    fn deinit(self: *Page) void {
        self.tree.deinit();
    }

    fn add(self: *Page, parent: NodeId, style: LayoutStyle) !NodeId {
        const id = try self.tree.addNode(.element, style);
        try self.tree.appendChild(parent, id);
        return id;
    }

    fn sized(self: *Page, parent: NodeId, w: f32, h: f32, style: LayoutStyle) !NodeId {
        var s = style;
        s.width = .{ .px = w };
        s.height = .{ .px = h };
        return self.add(parent, s);
    }

    fn text(self: *Page, parent: NodeId, bytes: []const u8) !NodeId {
        const s = &self.tree.nodes.items[parent].style;
        const id = try self.tree.addText(bytes, .{ .font_size = 20, .writing = s.writing, .text_align = s.text_align, .text_orientation = s.text_orientation });
        try self.tree.appendChild(parent, id);
        return id;
    }

    fn layOut(self: *Page) !void {
        try layout.layoutTree(&self.tree, letters.measurer());
        // Afterwards everything is described as it is on the page again.
        for (self.tree.nodes.items) |*n| try testing.expectEqual(Frame.page, n.style.frame);
    }

    fn expect(self: *const Page, id: NodeId, x: f32, y: f32, w: f32, h: f32) !void {
        try testing.expectEqual(Rect{ .x = x, .y = y, .w = w, .h = h }, self.tree.nodes.items[id].geom.border);
    }
};

test "blocks follow each other from the side where the first line is" {
    inline for (.{ .{ vertical_rl, 380, 350 }, .{ vertical_lr, 0, 20 }, .{ Frame{ .mode = .sideways_lr }, 0, 20 } }) |case| {
        var page: Page = try .init(.{ .writing = case[0] });
        defer page.deinit();
        const a = try page.sized(0, 20, 50, .{ .writing = case[0] });
        const b = try page.add(0, .{ .writing = case[0], .width = .{ .px = 30 } });
        try page.layOut();
        try page.expect(a, case[1], if (case[0].mode == .sideways_lr) 250 else 0, 20, 50);
        // Without a height it is as long as a line.
        try page.expect(b, case[2], 0, 30, 300);
    }
}

test "margins between blocks collapse where lines follow each other" {
    var page: Page = try .init(.{ .writing = vertical_rl });
    defer page.deinit();
    const a = try page.sized(0, 20, 50, .{ .writing = vertical_rl, .margin = .{ .left = 10, .top = 7 } });
    const b = try page.sized(0, 20, 50, .{ .writing = vertical_rl, .margin = .{ .right = 15 }, .border = .{ .left = 3 } });
    try page.layOut();
    try page.expect(a, 380, 7, 20, 50);
    try page.expect(b, 380 - 15 - 23, 0, 23, 50);
    try testing.expectEqual(@as(f32, 3), page.tree.nodes.items[b].style.border.left);
}

test "a box from right to left starts at the right side" {
    var page: Page = try .init(.{});
    defer page.deinit();
    const outer = try page.sized(0, 200, 100, .{ .writing = rtl, .padding = .{ .left = 5, .right = 9 } });
    const inner = try page.sized(outer, 50, 10, .{ .writing = rtl });
    const kept = try page.sized(outer, 50, 10, .{});
    try page.layOut();
    // It lies itself where its parent has it.
    try page.expect(outer, 0, 0, 214, 100);
    try page.expect(inner, 155, 0, 50, 10);
    try page.expect(kept, 155, 10, 50, 10);
}

test "a box from right to left finds the floats around it" {
    var page: Page = try .init(.{});
    defer page.deinit();
    const float = try page.sized(0, 30, 40, .{ .float = .left });
    const block = try page.sized(0, 200, 60, .{ .writing = rtl, .margin = .{ .left = 10 } });
    const right = try page.sized(block, 25, 60, .{ .float = .right, .writing = rtl });
    const left = try page.sized(block, 25, 10, .{ .float = .left, .writing = rtl });
    const words = try page.text(block, "ab");
    page.tree.nodes.items[words].style.text_align = .right;
    page.tree.nodes.items[block].style.text_align = .right;
    const cleared = try page.sized(0, 10, 10, .{ .clear = .right });
    try page.layOut();
    try page.expect(float, 0, 0, 30, 40);
    try page.expect(block, 10, 0, 200, 60);
    try page.expect(right, 185, 0, 25, 60);
    try page.expect(left, 30, 0, 25, 10);
    try testing.expectEqual(@as(f32, 165), page.tree.line_runs.items[0].x);
    // Floats of the box still count for what comes after it.
    try page.expect(cleared, 0, 60, 10, 10);
}

test "text in vertical lines" {
    inline for (.{ .{ vertical_rl, 378, 353, 0 }, .{ vertical_lr, 3, 28, 0 }, .{ Frame{ .mode = .vertical_rl, .rtl = true }, 378, 353, 1 } }) |case| {
        var page: Page = try .init(.{ .writing = case[0], .font_size = 20, .text_align = if (case[0].rtl) .right else .left });
        defer page.deinit();
        const id = try page.text(0, "abcdefghijklmnopqrstuvwxyz abcd");
        try page.layOut();
        var runs = page.tree.runsOf(id);
        const first = runs.next().?;
        const second = runs.next().?;
        try testing.expect(first.stands and first.mode == case[0].mode);
        try testing.expectEqual(Rect{ .x = case[1], .y = 40 * case[3], .w = 20, .h = 260 }, Rect{ .x = first.x, .y = first.y, .w = first.width, .h = first.height });
        try testing.expectEqual(Rect{ .x = case[2], .y = 260 * case[3], .w = 20, .h = 40 }, Rect{ .x = second.x, .y = second.y, .w = second.width, .h = second.height });
        // The baseline is in the middle.
        try testing.expectEqual(first.x + 10, first.baseline);
    }
}

test "upright letters are as far apart as they are high" {
    var page: Page = try .init(.{ .writing = vertical_rl, .font_size = 20 });
    defer page.deinit();
    const id = try page.text(0, "a\u{4E00}\u{3042}");
    try page.layOut();
    try testing.expectEqual(@as(f32, 50), page.tree.line_runs.items[page.tree.nodes.items[id].first_run.?].height);
    try testing.expect(layout.isUprightLetter(0x4E00) and !layout.isUprightLetter('a') and !layout.isUprightLetter(0x300C));
}

test "a box whose lines run across those around it is as wide as they need" {
    var page: Page = try .init(.{});
    defer page.deinit();
    const box = try page.add(0, .{ .writing = vertical_rl, .font_size = 20 });
    _ = try page.text(box, "abcdefghijklmnopqrstuvwxyz abcd");
    const after = try page.sized(0, 10, 10, .{});
    const fitting = try page.add(0, .{ .float = .left });
    const inner = try page.add(fitting, .{ .writing = vertical_lr, .height = .{ .px = 100 } });
    _ = try page.sized(inner, 30, 10, .{ .writing = vertical_lr });
    _ = try page.sized(inner, 40, 10, .{ .writing = vertical_lr });
    try page.layOut();
    try page.expect(box, 0, 0, 50, 300);
    try page.expect(after, 0, 300, 10, 10);
    try page.expect(fitting, 0, 310, 70, 100);
}

/// Three items of 20 by 10 in a container of 100 by 80 at the corner of the page.
fn expectItems(style: LayoutStyle, places: [3][2]f32) !void {
    var page: Page = try .init(.{});
    defer page.deinit();
    var container = style;
    container.display = .flex;
    const flex = try page.sized(0, 100, 80, container);
    var items: [3]NodeId = undefined;
    for (&items) |*it| it.* = try page.sized(flex, 20, 10, .{ .writing = style.writing, .flex_shrink = 0 });
    page.tree.nodes.items[items[2]].style.order = -1;
    try page.layOut();
    errdefer for (items) |id| std.debug.print("{any}\n", .{page.tree.nodes.items[id].geom.border});
    for (items, places) |id, at| try page.expect(id, at[0], at[1], 20, 10);
}

test "flex items in every direction" {
    try expectItems(.{ .writing = rtl, .column_gap = 5 }, .{ .{ 55, 0 }, .{ 30, 0 }, .{ 80, 0 } });
    try expectItems(.{ .writing = rtl, .flex_direction = .row_reverse }, .{ .{ 20, 0 }, .{ 40, 0 }, .{ 0, 0 } });
    try expectItems(.{ .writing = rtl, .flex_direction = .column, .align_items = .flex_end }, .{ .{ 0, 10 }, .{ 0, 20 }, .{ 0, 0 } });
    try expectItems(.{ .writing = vertical_rl, .column_gap = 5 }, .{ .{ 80, 15 }, .{ 80, 30 }, .{ 80, 0 } });
    try expectItems(.{ .writing = vertical_rl, .flex_direction = .column, .row_gap = 5 }, .{ .{ 55, 0 }, .{ 30, 0 }, .{ 80, 0 } });
    try expectItems(.{ .writing = vertical_lr, .flex_direction = .column, .align_items = .center }, .{ .{ 20, 35 }, .{ 40, 35 }, .{ 0, 35 } });
    try expectItems(.{ .writing = vertical_lr, .flex_wrap = .wrap_reverse, .justify_content = .flex_end }, .{ .{ 80, 60 }, .{ 80, 70 }, .{ 80, 50 } });
    try expectItems(.{ .writing = .{ .mode = .sideways_lr } }, .{ .{ 0, 60 }, .{ 0, 50 }, .{ 0, 70 } });
    try expectItems(.{ .writing = .{ .mode = .vertical_rl, .rtl = true }, .flex_direction = .column_reverse }, .{ .{ 20, 70 }, .{ 40, 70 }, .{ 0, 70 } });
}

test "auto margins and self-start in containers of other directions" {
    var page: Page = try .init(.{});
    defer page.deinit();
    const flex = try page.sized(0, 100, 80, .{ .display = .flex, .writing = vertical_rl });
    const margin: layout.RelativeEdges = .{ .margin = .{ .auto, .{ .px = 0 }, .{ .px = 0 }, .{ .px = 0 } } };
    const pushed = try page.sized(flex, 20, 10, .{ .writing = vertical_rl, .relative_edges = &margin });
    // Its own lines start at the left, where those of the container end.
    const own = try page.sized(flex, 20, 10, .{ .align_self = .self_start });
    try page.layOut();
    try page.expect(pushed, 80, 60, 20, 10);
    try page.expect(own, 0, 70, 20, 10);
}

test "an item with lines across those of the container fills it" {
    var page: Page = try .init(.{});
    defer page.deinit();
    const flex = try page.add(0, .{ .display = .flex, .width = .{ .px = 200 } });
    _ = try page.sized(flex, 20, 90, .{});
    const item = try page.add(flex, .{ .writing = vertical_rl });
    const first = try page.sized(item, 30, 10, .{ .writing = vertical_rl });
    const second = try page.add(item, .{ .writing = vertical_rl, .width = .{ .px = 40 } });
    try page.layOut();
    try page.expect(item, 20, 0, 70, 90);
    try page.expect(first, 60, 0, 30, 10);
    try page.expect(second, 20, 0, 40, 90);
}

test "grid columns follow the lines" {
    const columns = [_]layout.TrackSize{ .{ .px = 30 }, .{ .px = 50 } };
    const rows = [_]layout.TrackSize{ .{ .px = 20 }, .{ .px = 40 } };
    inline for (.{ .{ rtl, Rect{ .x = 120, .y = 0, .w = 50, .h = 20 }, Rect{ .x = 170, .y = 20, .w = 30, .h = 40 } }, .{ vertical_rl, Rect{ .x = 180, .y = 30, .w = 20, .h = 50 }, Rect{ .x = 140, .y = 0, .w = 40, .h = 30 } } }) |case| {
        var page: Page = try .init(.{});
        defer page.deinit();
        const grid = try page.sized(0, 200, 200, .{ .display = .grid, .writing = case[0], .grid_template_columns = &columns, .grid_template_rows = &rows });
        _ = try page.add(grid, .{ .writing = case[0] });
        const second = try page.add(grid, .{ .writing = case[0] });
        const third = try page.add(grid, .{ .writing = case[0] });
        const outside = try page.add(grid, .{ .position = .absolute, .grid_column_start = 2, .grid_row_start = 1, .grid_row_end = 2, .left = .{ .px = 0 }, .right = .{ .px = 0 }, .top = .{ .px = 0 }, .bottom = .{ .px = 0 } });
        page.tree.nodes.items[grid].style.position = .relative;
        try page.layOut();
        try testing.expectEqual(case[1], page.tree.nodes.items[second].geom.border);
        try testing.expectEqual(case[2], page.tree.nodes.items[third].geom.border);
        // It reaches from the second column line to the end of the grid.
        const area = page.tree.nodes.items[outside].geom.border;
        try testing.expectEqual(if (case[0].rtl) Rect{ .x = 0, .y = 0, .w = 170, .h = 20 } else Rect{ .x = 180, .y = 30, .w = 20, .h = 170 }, area);
    }
}

test "positioned boxes start where the lines do" {
    inline for (.{ .{ rtl, 380, 0 }, .{ vertical_rl, 380, 0 }, .{ Frame{ .mode = .vertical_lr, .rtl = true }, 0, 290 } }) |case| {
        var page: Page = try .init(.{ .writing = case[0] });
        defer page.deinit();
        const still = try page.sized(0, 20, 10, .{ .position = .absolute, .writing = case[0] });
        const between = try page.sized(0, 20, 10, .{ .position = .absolute, .left = .{ .px = 5 }, .right = .{ .px = 5 }, .writing = case[0] });
        try page.layOut();
        try page.expect(still, case[1], case[2], 20, 10);
        try page.expect(between, if (case[1] == 0) 5 else 375, case[2], 20, 10);
    }
}

test "the inset at the start counts for a relative box" {
    var page: Page = try .init(.{ .writing = rtl });
    defer page.deinit();
    const box = try page.sized(0, 20, 10, .{ .position = .relative, .writing = rtl, .left = .{ .px = 5 }, .right = .{ .px = 30 } });
    try page.layOut();
    try page.expect(box, 350, 0, 20, 10);
}

test "content that goes on to the left scrolls below zero" {
    var page: Page = try .init(.{});
    defer page.deinit();
    const scroller = try page.sized(0, 100, 50, .{ .writing = rtl, .overflow_x = .scroll, .overflow_y = .scroll });
    const wide = try page.sized(scroller, 250, 20, .{ .writing = rtl });
    try page.layOut();
    try page.expect(wide, -150, 0, 250, 20);
    try testing.expectEqual(@as(f32, 250), page.tree.nodes.items[scroller].geom.scroll_size.w);
    try testing.expect(!layout.scrollTo(&page.tree, scroller, .{ 40, null }));
    try testing.expect(layout.scrollTo(&page.tree, scroller, .{ -400, null }));
    try testing.expectEqual(@as(f32, -150), page.tree.nodes.items[scroller].scroll_x);
    try testing.expectEqual(@as(f32, -150), layout.getScrollBoxMetrics(&page.tree, scroller).?.scroll_left);
}

test "a second layout gives the same" {
    var page: Page = try .init(.{ .writing = rtl });
    defer page.deinit();
    const outer = try page.add(0, .{ .writing = vertical_rl, .font_size = 20, .padding = .{ .left = 3 } });
    _ = try page.text(outer, "abc def");
    const image = try page.tree.addImage(1, 30, 60, .{ .display = .inline_block, .width = .{ .px = 15 }, .writing = vertical_rl });
    try page.tree.appendChild(outer, image);
    try page.layOut();
    const before = page.tree.nodes.items[outer].geom;
    try page.expect(image, page.tree.nodes.items[image].geom.border.x, 70, 15, 30);
    try page.layOut();
    try testing.expectEqualDeep(before, page.tree.nodes.items[outer].geom);
}

test "a box with other lines is as wide as its lines leave it in the height that it gets" {
    // Two boxes of 100 by 30 along vertical lines, which only fit below each other up to a height of 200.
    const rows = [_]layout.TrackSize{.{ .px = 100 }};
    inline for (.{
        .{ LayoutStyle{ .display = .grid, .grid_template_rows = &rows, .float = .left }, 60 },
        .{ LayoutStyle{ .display = .flex, .height = .{ .px = 100 }, .float = .left }, 60 },
        .{ LayoutStyle{ .display = .flex, .height = .{ .px = 200 }, .float = .left }, 30 },
    }) |case| {
        var page: Page = try .init(.{});
        defer page.deinit();
        const outer = try page.add(0, case[0]);
        const item = try page.add(outer, .{ .writing = vertical_lr });
        for (0..2) |_| _ = try page.sized(item, 30, 100, .{ .display = .inline_block, .writing = vertical_lr });
        try page.layOut();
        try testing.expectEqual(@as(f32, case[1]), page.tree.nodes.items[outer].geom.border.w);
        try testing.expectEqual(@as(f32, case[1]), page.tree.nodes.items[item].geom.border.w);
    }
}

test "the content height of an item with vertical lines is the length that they want" {
    var page: Page = try .init(.{});
    defer page.deinit();
    const flex = try page.sized(0, 100, 300, .{ .display = .flex, .flex_direction = .column });
    const item = try page.add(flex, .{ .writing = vertical_lr, .flex_basis = .min_content, .font_size = 20 });
    _ = try page.text(item, "abc defg");
    const other = try page.add(flex, .{ .writing = vertical_lr, .flex_basis = .max_content, .font_size = 20 });
    _ = try page.text(other, "abc defg");
    try page.layOut();
    try testing.expectEqual(@as(f32, 40), page.tree.nodes.items[item].geom.border.h);
    try testing.expectEqual(@as(f32, 80), page.tree.nodes.items[other].geom.border.h);
}

test "items below each other share the baselines of their vertical lines" {
    inline for (.{ .{ vertical_lr, layout.AlignItems.baseline }, .{ vertical_rl, layout.AlignItems.baseline }, .{ vertical_lr, layout.AlignItems.last_baseline } }) |case| {
        var page: Page = try .init(.{});
        defer page.deinit();
        const flex = try page.sized(0, 200, 200, .{ .display = .flex, .flex_direction = .column, .align_items = case[1] });
        const small = try page.add(flex, .{ .writing = case[0], .font_size = 20, .text_orientation = .sideways, .padding = .{ .left = 7, .right = 7 } });
        const words = try page.text(small, "ab");
        const large = try page.add(flex, .{ .writing = case[0], .font_size = 20, .text_orientation = .sideways, .margin = .{ .left = 30, .right = 30 } });
        const others = try page.text(large, "ab");
        const plain = try page.sized(flex, 10, 10, .{});
        try page.layOut();
        const a = page.tree.runsOf(words);
        const b = page.tree.runsOf(others);
        try testing.expectEqual(page.tree.line_runs.items[a.at.?].baseline, page.tree.line_runs.items[b.at.?].baseline);
        // Those from the right line up at the right, and last ones at the end.
        const at_right = (case[0].mode == .vertical_rl) != (case[1] == .last_baseline);
        try testing.expectEqual(@as(f32, if (at_right) 170 - 25 else 30), page.tree.nodes.items[large].geom.border.x);
        // A box without vertical lines has its left edge on the baseline of those from the left.
        const at = if (case[0].mode == .vertical_lr) page.tree.line_runs.items[a.at.?].baseline else 0;
        try testing.expectEqual(at, page.tree.nodes.items[plain].geom.border.x);
    }
}

test "baselines in lines that follow each other upwards" {
    var page: Page = try .init(.{});
    defer page.deinit();
    const flex = try page.sized(0, 100, 50, .{ .display = .flex, .flex_wrap = .wrap_reverse, .align_items = .baseline });
    const small = try page.sized(flex, 10, 10, .{});
    const large = try page.sized(flex, 10, 30, .{ .margin = .{ .top = 2, .bottom = 5 } });
    try page.layOut();
    try page.expect(small, 0, 35, 10, 10);
    try page.expect(large, 10, 15, 10, 30);
}

test "last baselines line up at the end" {
    const rows = [_]layout.TrackSize{.{ .px = 100 }};
    inline for (.{ LayoutStyle{ .display = .flex }, LayoutStyle{ .display = .grid, .grid_template_rows = &rows, .grid_flow = .{ .by_column = true } } }) |kind| {
        var page: Page = try .init(.{});
        defer page.deinit();
        var style = kind;
        style.align_items = .last_baseline;
        const outer = try page.sized(0, 200, 100, style);
        const high = try page.add(outer, .{ .font_size = 20, .padding = .{ .bottom = 11 } });
        _ = try page.text(high, "ab");
        const two = try page.add(outer, .{ .font_size = 20, .width = .{ .px = 30 } });
        _ = try page.text(two, "ab cd");
        try page.layOut();
        try testing.expectEqual(@as(f32, 100 - 36), page.tree.nodes.items[high].geom.border.y);
        try testing.expectEqual(@as(f32, 100 - 11 - 50), page.tree.nodes.items[two].geom.border.y);
    }
}

test "a line height of zero is one" {
    var page: Page = try .init(.{ .font_size = 20, .line_height = 0 });
    defer page.deinit();
    const block = try page.add(0, .{ .font_size = 20, .line_height = 0 });
    const words = try page.text(block, "ab");
    page.tree.nodes.items[words].style.line_height = 0;
    try page.layOut();
    try testing.expectEqual(@as(f32, 0), page.tree.nodes.items[block].geom.border.h);
}

test "the baselines of a table are those of its first and last row" {
    var page: Page = try .init(.{});
    defer page.deinit();
    const table = try page.add(0, .{ .display = .table });
    var texts: [2]NodeId = undefined;
    for (&texts) |*id| {
        const row = try page.add(table, .{ .display = .table_row });
        const cell = try page.add(row, .{ .display = .table_cell, .font_size = 20, .padding = .{ .top = 7 } });
        id.* = try page.text(cell, "ab");
        _ = try page.sized(cell, 10, 30, .{});
    }
    try page.layOut();
    const g = page.tree.nodes.items[table].geom;
    const lines = page.tree.line_runs.items;
    try testing.expectEqual(lines[page.tree.nodes.items[texts[0]].first_run.?].baseline, g.content.y + g.baseline);
    try testing.expectEqual(lines[page.tree.nodes.items[texts[1]].first_run.?].baseline, g.content.y + g.last_baseline);
}

test "the least width of an item with vertical lines is that of its content" {
    inline for (.{ LayoutStyle{ .display = .table, .flex_shrink = 0, .min_width = .{ .px = 0 } }, LayoutStyle{ .display = .block } }) |kind| {
        for ([_][2]f32{ .{ 10, 100 }, .{ 130, 130 } }) |case| {
            var page: Page = try .init(.{});
            defer page.deinit();
            const flex = try page.sized(0, 0, 100, .{ .display = .flex });
            var style = kind;
            style.writing = vertical_rl;
            style.width = .{ .px = 500 };
            style.flex_basis = .{ .px = 100 };
            if (kind.display == .block) style.flex_shrink = if (case[0] == 10) 0 else 1;
            const item = try page.add(flex, style);
            const inner = if (kind.display == .table) try page.add(item, .{ .display = .table_cell, .writing = vertical_rl }) else item;
            _ = try page.sized(inner, case[0], 10, .{ .writing = vertical_rl });
            try page.layOut();
            try testing.expectEqual(case[1], page.tree.nodes.items[item].geom.border.w);
        }
    }
}
