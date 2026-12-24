//! Margins, percentages, tracks and tables. The expected boxes are those of Chrome.

const std = @import("std");
const layout = @import("root.zig");
const block_tests = @import("block_tests.zig");

const testing = std.testing;
const NodeId = layout.NodeId;
const Style = layout.LayoutStyle;

const Page = struct {
    tree: layout.LayoutTree,
    root: NodeId,

    fn init(width: f32, height: f32) !Page {
        var tree = layout.LayoutTree.init(testing.allocator, width, height);
        errdefer tree.deinit();
        const root = try tree.addNode(.document, .{ .width = .{ .px = width } });
        return .{ .tree = tree, .root = root };
    }

    fn add(self: *Page, parent: NodeId, style: Style) !NodeId {
        const id = try self.tree.addNode(.element, style);
        try self.tree.appendChild(parent, id);
        return id;
    }

    fn run(self: *Page) !void {
        const fb = block_tests.makeFallback();
        try layout.layoutTree(&self.tree, fb.measurer());
    }

    /// Compares a border box.
    fn expect(self: *const Page, id: NodeId, expected: [4]f32) !void {
        const b = self.tree.nodes.items[id].geom.border;
        try testing.expectEqual(expected, [4]f32{ b.x, b.y, b.w, b.h });
    }
};

fn px(v: f32) layout.Length {
    return .{ .px = v };
}

test "margins collapse between blocks, through parents and through empty boxes" {
    var page = try Page.init(320, 240);
    defer page.tree.deinit();
    const a = try page.add(page.root, .{ .margin = .{ .top = 10, .bottom = 20 } });
    const b = try page.add(a, .{ .height = px(20), .margin = .{ .top = 15, .bottom = 30 } });
    const empty = try page.add(page.root, .{ .margin = .{ .top = 25, .bottom = 35 } });
    const d = try page.add(page.root, .{ .height = px(20), .margin = .{ .top = -10 } });
    try page.run();
    try page.expect(a, .{ 0, 15, 320, 20 });
    try page.expect(b, .{ 0, 15, 320, 20 });
    // The own bottom margin of an empty box moves only what follows.
    try page.expect(empty, .{ 0, 65, 320, 0 });
    try page.expect(d, .{ 0, 60, 320, 20 });
}

test "padding, a height and a formatting context keep margins inside" {
    const cases = [_]struct { style: Style, parent: [4]f32, child_y: f32, next_y: f32 }{
        .{ .style = .{}, .parent = .{ 0, 8, 320, 12 }, .child_y = 8, .next_y = 29 },
        .{ .style = .{ .padding = .{ .top = 1 } }, .parent = .{ 0, 0, 320, 21 }, .child_y = 9, .next_y = 30 },
        .{ .style = .{ .flow_root = true }, .parent = .{ 0, 0, 320, 29 }, .child_y = 8, .next_y = 29 },
        .{ .style = .{ .height = px(40) }, .parent = .{ 0, 8, 320, 40 }, .child_y = 8, .next_y = 48 },
    };
    for (cases) |case| {
        var page = try Page.init(320, 240);
        defer page.tree.deinit();
        const parent = try page.add(page.root, case.style);
        const child = try page.add(parent, .{ .height = px(12), .margin = .{ .top = 8, .bottom = 9 } });
        const next = try page.add(page.root, .{ .height = px(5) });
        try page.run();
        try page.expect(parent, case.parent);
        try page.expect(child, .{ 0, case.child_y, 320, 12 });
        try page.expect(next, .{ 0, case.next_y, 320, 5 });
    }
}

test "relative insets are shares of the content box around, and need its height" {
    for ([_]layout.Length{ px(100), .auto }, [_]f32{ 25, 5 }) |height, y| {
        var page = try Page.init(320, 240);
        defer page.tree.deinit();
        const outer = try page.add(page.root, .{ .position = .relative, .width = px(200), .height = height, .padding = layout.Edges.all(5) });
        const inner = try page.add(outer, .{ .position = .relative, .left = .{ .pct = -10 }, .top = .{ .pct = 20 }, .height = px(10) });
        try page.run();
        try page.expect(inner, .{ -15, y, 200, 10 });
    }
}

test "flexible tracks are whole layout units and fill the grid" {
    const tracks = try layout.parseTrackList(testing.allocator, "60px 1fr 2fr 40px");
    defer testing.allocator.free(tracks);
    var page = try Page.init(300, 240);
    defer page.tree.deinit();
    const grid = try page.add(page.root, .{ .display = .grid, .grid_template_columns = tracks, .relative_column_gap = .{ .pct = 4 } });
    const wide = try page.add(grid, .{ .grid_column_start = 2, .grid_column_span = 2, .height = px(10) });
    const last = try page.add(grid, .{ .grid_column_start = -2, .height = px(10) });
    try page.run();
    try testing.expectEqualSlices(f32, &.{ 60, 54.65625, 109.34375, 40 }, page.tree.used_tracks.get(grid).?.columns);
    try page.expect(wide, .{ 72, 0, 176, 10 });
    try page.expect(last, .{ 260, 0, 40, 10 });
}

test "a table without a width is as wide as its columns, and never narrower than they need" {
    for ([_]layout.Length{ .auto, px(200), px(20) }, [_]f32{ 136, 200, 70 }) |width, expected| {
        var page = try Page.init(320, 240);
        defer page.tree.deinit();
        const table = try page.add(page.root, .{ .display = .table, .width = width, .border_spacing_x = 2, .border_spacing_y = 2 });
        const row = try page.add(table, .{ .display = .table_row });
        const a = try page.add(row, .{ .display = .table_cell, .width = px(50) });
        const b = try page.add(row, .{ .display = .table_cell, .width = px(80) });
        _ = try page.add(a, .{ .width = px(20), .height = px(9) });
        _ = try page.add(b, .{ .width = px(44), .height = px(9) });
        const second = try page.add(table, .{ .display = .table_row });
        const both = try page.add(second, .{ .display = .table_cell, .colspan = 2, .height = px(7) });
        try page.run();
        try page.expect(table, .{ 0, 0, expected, 22 });
        try page.expect(both, .{ 2, 13, expected - 4, 7 });
        if (width == .auto) try page.expect(b, .{ 54, 2, 80, 9 });
    }
}

test "a box around a table shrinks to its columns" {
    var page = try Page.init(320, 240);
    defer page.tree.deinit();
    const around = try page.add(page.root, .{ .float = .left });
    const table = try page.add(around, .{ .display = .table, .border_spacing_x = 2, .border_spacing_y = 2 });
    for ([_][2]f32{ .{ 50, 10 }, .{ 20, 70 } }) |widths| {
        const row = try page.add(table, .{ .display = .table_row });
        for (widths) |w| _ = try page.add(row, .{ .display = .table_cell, .width = px(w), .height = px(5) });
    }
    try page.run();
    try page.expect(around, .{ 0, 0, 126, 16 });
    try page.expect(table, .{ 0, 0, 126, 16 });
}

test "a text that is laid out again keeps one set of lines" {
    var page = try Page.init(320, 240);
    defer page.tree.deinit();
    const grid = try page.add(page.root, .{ .display = .grid });
    const item = try page.add(grid, .{ .height = .{ .pct = 50 } });
    const text = try page.tree.addText("one two", .{ .font_size = 10, .white_space = .nowrap });
    try page.tree.appendChild(item, text);
    try page.run();
    try page.run();
    var runs = page.tree.runsOf(text);
    var count: usize = 0;
    var x: f32 = 0;
    while (runs.next()) |run| : (count += 1) {
        try testing.expectEqual(x, run.x);
        x += run.width;
    }
    var live: usize = 0;
    for (page.tree.line_runs.items) |run| live += @intFromBool(run.node_id == text);
    try testing.expectEqual(live, count);
    try testing.expectEqual(35, x);
}

test "a box in a line that is laid out again still stands on its last line of text" {
    var page = try Page.init(320, 240);
    defer page.tree.deinit();
    const grid = try page.add(page.root, .{ .display = .grid });
    const item = try page.add(grid, .{ .height = .{ .pct = 50 } });
    const before = try page.tree.addText("a", .{ .font_size = 10 });
    try page.tree.appendChild(item, before);
    const inline_block = try page.add(item, .{ .display = .inline_block, .padding = .{ .bottom = 7 } });
    const upper = try page.add(inline_block, .{ .display = .block });
    const lower = try page.add(inline_block, .{ .display = .block });
    const first = try page.tree.addText("b", .{ .font_size = 10 });
    const second = try page.tree.addText("c", .{ .font_size = 10 });
    try page.tree.appendChild(upper, first);
    try page.tree.appendChild(lower, second);
    try page.run();
    var beside = page.tree.runsOf(before);
    var last = page.tree.runsOf(second);
    try testing.expectEqual(beside.next().?.baseline, last.next().?.baseline);
}

test "a line stands on text in the flow of a box and not on positioned or floating text" {
    for ([_]layout.LayoutStyle{ .{ .display = .block, .position = .absolute, .top = .{ .px = 40 } }, .{ .display = .block, .float = .left, .margin = .{ .top = 40 } } }) |other| {
        var page = try Page.init(320, 240);
        defer page.tree.deinit();
        const before = try page.tree.addText("a", .{ .font_size = 10 });
        try page.tree.appendChild(page.root, before);
        const inline_block = try page.add(page.root, .{ .display = .inline_block, .position = .relative });
        const inside = try page.tree.addText("b", .{ .font_size = 10 });
        try page.tree.appendChild(try page.add(inline_block, .{ .display = .block }), inside);
        const text = try page.tree.addText("c", .{ .font_size = 10 });
        try page.tree.appendChild(try page.add(inline_block, other), text);
        try page.run();
        var beside = page.tree.runsOf(before);
        var last = page.tree.runsOf(inside);
        try testing.expectEqual(beside.next().?.baseline, last.next().?.baseline);
    }
}
