//! What items ask of the tracks of a grid, and how they line up in them.

const std = @import("std");
const layout = @import("root.zig");
const makeFallback = @import("block_tests.zig").makeFallback;

const LayoutStyle = layout.LayoutStyle;
const NodeId = layout.NodeId;

const fallback = makeFallback();

fn px(v: f32) layout.Length {
    return .{ .px = v };
}

/// A grid of 400 px width at the start of the page.
const Page = struct {
    tree: layout.LayoutTree,
    grid: NodeId,

    fn init(columns: []const u8, rows: []const u8, style: LayoutStyle) !Page {
        var tree: layout.LayoutTree = .init(std.testing.allocator, 400, 300);
        errdefer tree.deinit();
        const root = try tree.addNode(.document, .{});
        var grid_style = style;
        grid_style.display = .grid;
        grid_style.grid_template_columns_spec = columns;
        grid_style.grid_template_rows_spec = rows;
        const grid = try tree.addNode(.element, grid_style);
        try tree.appendChild(root, grid);
        return .{ .tree = tree, .grid = grid };
    }

    fn add(self: *Page, parent: NodeId, style: LayoutStyle) !NodeId {
        const id = try self.tree.addNode(.element, style);
        try self.tree.appendChild(parent, id);
        return id;
    }

    /// An item with content of this size.
    fn filled(self: *Page, style: LayoutStyle, w: f32, h: f32) !NodeId {
        const id = try self.add(self.grid, style);
        _ = try self.add(id, .{ .width = px(w), .height = px(h) });
        return id;
    }

    fn layOut(self: *Page) !void {
        try layout.layoutTree(&self.tree, fallback.measurer());
    }

    fn expectTracks(self: *Page, columns: []const f32, rows: []const f32) !void {
        const used = self.tree.used_tracks.get(self.grid).?;
        try std.testing.expectEqualSlices(f32, columns, used.columns);
        try std.testing.expectEqualSlices(f32, rows, used.rows);
    }

    fn expect(self: *const Page, id: NodeId, expected: [4]f32) !void {
        const b = self.tree.nodes.items[id].geom.border;
        try std.testing.expectEqual(expected, [4]f32{ b.x, b.y, b.w, b.h });
    }
};

test "items below each other share the baselines of their vertical lines" {
    for ([_][]const u8{ "auto", "min-content" }) |columns| {
        var page: Page = try .init(columns, "", .{ .justify_items = .baseline, .justify_content = .start });
        defer page.tree.deinit();
        const vertical: LayoutStyle = .{ .writing = .{ .mode = .vertical_lr }, .font_size = 20, .line_height = 20 };
        var padded = vertical;
        padded.padding = .{ .left = 30 };
        var last = vertical;
        last.justify_self = .last_baseline;
        // Wide after its baseline, where the padded one is wide before. Its least width leaves its text out.
        var tailed = vertical;
        tailed.min_width = px(0);
        tailed.padding = .{ .right = 40 };
        const first = try page.add(page.grid, tailed);
        const second = try page.add(page.grid, padded);
        const plain = try page.add(page.grid, .{ .width = px(10), .height = px(5) });
        const other = try page.add(page.grid, last);
        for ([_]NodeId{ first, second, other }) |id| try page.tree.appendChild(id, try page.tree.addText("ab", .{ .writing = .{ .mode = .vertical_lr }, .font_size = 20, .line_height = 20 }));
        try page.layOut();
        const x = struct {
            fn of(p: *const Page, id: NodeId) f32 {
                return p.tree.nodes.items[id].geom.border.x;
            }
        }.of;
        try std.testing.expectEqual(0, x(&page, second));
        try std.testing.expectEqual(30, x(&page, first));
        // One whose lines lie across the others has its start for a baseline, which is that of the vertical lines.
        try std.testing.expect(x(&page, plain) > 30 and x(&page, plain) < 50);
        // The column has room for the shifted ones, and the last baseline counts from its end.
        const width = page.tree.used_tracks.get(page.grid).?.columns[0];
        try std.testing.expectEqual(90, width);
        try std.testing.expectEqual(width - 20, x(&page, other));
    }
}

test "items share the edges of boxes without lines, which their grid passes on" {
    const cases = [_]struct { LayoutStyle, LayoutStyle, f32 }{
        // The letters of the grid stand on the lower edge of its boxes, whatever these would do.
        .{ .{}, .{ .writing = .{ .mode = .vertical_rl } }, 30 },
        // Those of a vertical one have their middle on a line.
        .{ .{ .writing = .{ .mode = .vertical_rl } }, .{ .writing = .{ .mode = .vertical_rl } }, 15 },
    };
    for (cases) |case| {
        var style = case[0];
        style.justify_items = .baseline;
        style.align_items = .baseline;
        var page: Page = try .init("", "", style);
        defer page.tree.deinit();
        const across = case[0].writing.mode == .vertical_rl;
        var large = case[1];
        large.width = px(if (across) 40 else 10);
        large.height = px(if (across) 10 else 40);
        var small = large;
        small.width = px(10);
        small.height = px(10);
        small.grid_column_start = 2;
        small.grid_row_start = 1;
        _ = try page.add(page.grid, large);
        const id = try page.add(page.grid, small);
        try page.layOut();
        const b = page.tree.nodes.items[id].geom.border;
        const end = page.tree.nodes.items[page.grid].geom.border.right();
        try std.testing.expectEqual(case[2], if (across) end - b.right() else b.y);
    }
}

test "a box at the lower edge of a line has that for its baseline" {
    var page: Page = try .init("50px 50px", "", .{ .align_items = .baseline });
    defer page.tree.deinit();
    var ids: [2]NodeId = undefined;
    for (&ids, [_]@FieldType(LayoutStyle, "vertical_align"){ .bottom, .top }) |*id, edge| {
        id.* = try page.add(page.grid, .{ .font_size = 0, .line_height = 0 });
        _ = try page.add(id.*, .{ .display = .inline_block, .width = px(25), .height = px(25), .vertical_align = edge });
    }
    try page.layOut();
    try page.expect(ids[0], .{ 0, 0, 50, 25 });
    try page.expect(ids[1], .{ 50, 25, 50, 25 });
}

test "all content sized tracks below an item share what it needs" {
    var page: Page = try .init("minmax(min-content, 50px) minmax(max-content, 140px)", "", .{ .width = px(0) });
    defer page.tree.deinit();
    const item = try page.add(page.grid, .{ .grid_column_span = 2 });
    for (0..3) |_| _ = try page.add(item, .{ .display = .inline_block, .width = px(30), .height = px(10) });
    try page.layOut();
    try page.expectTracks(&.{ 15, 75 }, &.{20});
}

test "a share of an unknown length adds nothing to a gap" {
    const Calc = layout.Calc;
    const gap: Calc = .{ .eval = struct {
        fn eval(_: *const Calc, basis: f32) ?f32 {
            return if (std.math.isFinite(basis)) 20 + basis / 20 else null;
        }
    }.eval };
    var page: Page = try .init("90px 90px", "90px 90px", .{ .justify_self = .flex_start, .relative_row_gap = .{ .calc = &gap } });
    defer page.tree.deinit();
    const last = try page.add(page.grid, .{ .grid_row_start = 2, .grid_column_start = 2 });
    try page.layOut();
    try page.expect(page.grid, .{ 0, 0, 400, 200 });
    try page.expect(last, .{ 90, 120, 90, 90 });
}

test "items take their places by their order" {
    var page: Page = try .init("50px 50px 50px", "20px", .{});
    defer page.tree.deinit();
    const ids = [_]NodeId{
        try page.add(page.grid, .{ .order = 1 }),
        try page.add(page.grid, .{}),
        try page.add(page.grid, .{ .order = -1 }),
    };
    try page.layOut();
    for (ids, [_]f32{ 100, 50, 0 }) |id, x| try page.expect(id, .{ x, 0, 50, 20 });
}

test "only the content of an item gives way to the limits of its tracks" {
    const cases = [_]struct { LayoutStyle, f32, f32 }{
        .{ .{}, 10, 10 },
        .{ .{ .width = .stretch }, 10, 10 },
        .{ .{ .width = px(60), .height = px(40) }, 60, 40 },
        .{ .{ .min_width = px(60), .min_height = px(40) }, 60, 40 },
        .{ .{ .min_width = px(0), .min_height = px(0) }, 0, 0 },
        // Its edges do not.
        .{ .{ .padding = .{ .top = 6, .right = 6, .bottom = 6, .left = 6 }, .margin = .{ .top = 2, .right = 2, .bottom = 2, .left = 2 } }, 16, 16 },
        .{ .{ .overflow_x = .hidden, .overflow_y = .hidden }, 0, 0 },
    };
    for (cases) |case| {
        var page: Page = try .init("minmax(auto, 10px)", "minmax(auto, 10px)", .{ .width = px(0), .height = px(0) });
        defer page.tree.deinit();
        _ = try page.filled(case[0], 100, 100);
        try page.layOut();
        try page.expectTracks(&.{case[1]}, &.{case[2]});
    }
}

test "items over flexible tracks are dealt with together, and only one track sees their content" {
    var page: Page = try .init("1fr 1fr 1fr 1fr", "0fr 0fr", .{ .width = px(50), .height = px(0) });
    defer page.tree.deinit();
    _ = try page.add(page.grid, .{ .width = px(60), .height = px(1), .grid_column_start = 1, .grid_column_span = 2, .grid_row_start = 1 });
    _ = try page.add(page.grid, .{ .width = px(150), .height = px(1), .grid_column_start = 2, .grid_column_span = 3, .grid_row_start = 1 });
    _ = try page.filled(.{ .grid_column_start = 1, .grid_column_span = 2, .grid_row_start = 1, .grid_row_span = 2 }, 300, 80);
    try page.layOut();
    try page.expectTracks(&.{ 30, 50, 50, 50 }, &.{ 1, 0 });
}

test "tracks of less than one share take it of the height that they make" {
    var page: Page = try .init("100px", "minmax(0px, 0.4fr) minmax(0px, 0.4fr)", .{ .row_gap = 10 });
    defer page.tree.deinit();
    _ = try page.add(page.grid, .{ .height = px(100), .grid_row_start = 2 });
    try page.layOut();
    try page.expect(page.grid, .{ 0, 0, 400, 90 });
    try page.expectTracks(&.{100}, &.{ 32, 32 });
}

test "an image fills its area only if its alignment says so" {
    const cases = [_]struct { LayoutStyle, [2]f32 }{
        .{ .{}, .{ 100, 50 } },
        .{ .{ .align_items = .stretch }, .{ 160, 80 } },
        .{ .{ .justify_items = .stretch }, .{ 200, 100 } },
        .{ .{ .justify_items = .stretch, .align_items = .stretch }, .{ 200, 80 } },
    };
    for (cases) |case| {
        var page: Page = try .init("200px", "80px", case[0]);
        defer page.tree.deinit();
        const image = try page.tree.addReplaced(1, .of(100, 50), .{});
        try page.tree.appendChild(page.grid, image);
        try page.layOut();
        try page.expect(image, .{ 0, 0, case[1][0], case[1][1] });
    }
}

test "an item with lines across those of the grid is as wide as the height of the grid leaves it" {
    const columns = [_][]const u8{ "", "minmax(100px, 200px)", "minmax(auto, 100px)", "minmax(min-content, max-content)" };
    for (columns, [_]f32{ 150, 150, 100, 150 }) |rows, height| {
        var page: Page = try .init("auto", rows, .{ .height = px(150), .justify_content = .start });
        defer page.tree.deinit();
        const item = try page.add(page.grid, .{ .writing = .{ .mode = .vertical_lr }, .font_size = 20, .line_height = 20 });
        try page.tree.appendChild(item, try page.tree.addText("abcd abcd abcd abcd", .{ .writing = .{ .mode = .vertical_lr }, .font_size = 20, .line_height = 20 }));
        try page.layOut();
        // Two words of 40 px and the space between them need 90 px.
        try page.expect(item, .{ 0, 0, 40, height });
    }
}

test "an item with lines across those of the grid fills its columns, however its height is found" {
    var page: Page = try .init("", "", .{});
    defer page.tree.deinit();
    const flex = try page.add(0, .{ .display = .flex, .flex_direction = .column, .width = px(100), .height = px(100) });
    const grid = try page.add(flex, .{ .display = .grid });
    const vertical: LayoutStyle = .{ .writing = .{ .mode = .vertical_lr }, .font_size = 20, .line_height = 20 };
    var style = vertical;
    style.height = px(100);
    const sized = try page.add(grid, style);
    const other = try page.add(0, .{ .display = .grid, .width = px(250), .height = px(250) });
    style = vertical;
    style.margin = .{ .right = 10 };
    style.align_self = .flex_start;
    const lines = try page.add(other, style);
    try page.tree.appendChild(lines, try page.tree.addText("ab c", vertical));
    try page.layOut();
    try page.expect(sized, .{ 0, 0, 100, 100 });
    try page.expect(lines, .{ 0, 100, 240, 40 });
}

test "a span counts lines with a name" {
    var page: Page = try .init("10px [a] 10px 10px [a] 10px [a]", "10px", .{});
    defer page.tree.deinit();
    const names = [_]layout.GridLineNames{ .{ .column_span = "a" }, .{ .column_span = "a" }, .{ .column_span = "a" } };
    const items = [_]struct { LayoutStyle, f32, f32 }{
        .{ .{ .grid_column_start = 1, .grid_column_span = 2 }, 0, 30 },
        .{ .{ .grid_column_end = 5, .grid_column_span = 1 }, 30, 10 },
        // Without a line to count from it is one track.
        .{ .{ .grid_column_span = 2, .grid_row_start = 2 }, 0, 10 },
    };
    var ids: [items.len]NodeId = undefined;
    for (&ids, items, &names) |*id, item, *line_names| {
        var style = item[0];
        style.grid_line_names = line_names;
        id.* = try page.add(page.grid, style);
    }
    try page.layOut();
    for (ids, items) |id, item| {
        const b = page.tree.nodes.items[id].geom.border;
        try std.testing.expectEqual([2]f32{ item[1], item[2] }, [2]f32{ b.x, b.w });
    }
}
