//! Where boxes out of flow start among lines and in grids.

const std = @import("std");
const layout = @import("root.zig");
const makeFallback = @import("block_tests.zig").makeFallback;

const fallback = makeFallback();

const LayoutStyle = layout.LayoutStyle;

const Lines = struct {
    tree: layout.LayoutTree,
    block: layout.NodeId,

    fn init(style: LayoutStyle) !Lines {
        var tree: layout.LayoutTree = .init(std.testing.allocator, 800, 600);
        errdefer tree.deinit();
        const root = try tree.addNode(.document, .{});
        const block = try tree.addNode(.element, style);
        try tree.appendChild(root, block);
        return .{ .tree = tree, .block = block };
    }

    fn text(self: *Lines, parent: layout.NodeId, content: []const u8) !void {
        try self.tree.appendChild(parent, try self.tree.addText(content, .{ .white_space = .pre_line }));
    }

    fn box(self: *Lines, parent: layout.NodeId, style: LayoutStyle) !layout.NodeId {
        const id = try self.tree.addNode(.element, style);
        try self.tree.appendChild(parent, id);
        return id;
    }

    fn expect(self: *Lines, id: layout.NodeId, x: f32, y: f32) !void {
        const g = &self.tree.nodes.items[id].geom.border;
        try std.testing.expectEqual([2]f32{ x, y }, [2]f32{ g.x, g.y });
    }
};

const inline_box: LayoutStyle = .{ .position = .absolute, .starts_in_line = true };
const block_box: LayoutStyle = .{ .position = .absolute };

test "a box out of flow starts where it stands in the text" {
    var page: Lines = try .init(.{ .width = .{ .px = 300 } });
    defer page.tree.deinit();
    const width = fallback.measurer().measure("abc", .{ .size = 16 }).width;
    const first = try page.box(page.block, inline_box);
    try page.text(page.block, "abc");
    const inside = try page.box(page.block, inline_box);
    const below = try page.box(page.block, block_box);
    try page.text(page.block, "abc\n");
    const next = try page.box(page.block, block_box);
    const wrapper = try page.box(page.block, .{ .display = .inline_flow });
    try page.text(wrapper, "abc");
    const last = try page.box(wrapper, inline_box);
    try layout.layoutTree(&page.tree, fallback.measurer());

    const line = page.tree.nodes.items[page.block].geom.content.h / 2;
    try page.expect(first, 0, 0);
    try page.expect(inside, width, 0);
    // A block starts below the line that it stands in.
    try page.expect(below, 0, line);
    try page.expect(next, 0, line);
    try page.expect(last, width, line);
}

test "a box out of flow without text beside it starts where a line would" {
    for ([_]@FieldType(LayoutStyle, "text_align"){ .left, .center, .right }, [_]f32{ 0, 150, 300 }) |text_align, x| {
        var page: Lines = try .init(.{ .width = .{ .px = 300 }, .text_align = text_align });
        defer page.tree.deinit();
        const with_line = try page.box(page.block, inline_box);
        const as_block = try page.box(page.block, block_box);
        try layout.layoutTree(&page.tree, fallback.measurer());
        try page.expect(with_line, x, 0);
        try page.expect(as_block, 0, 0);
    }
}

test "a box out of flow stays on the line that ends before it" {
    var page: Lines = try .init(.{ .width = .{ .px = 40 } });
    defer page.tree.deinit();
    const measurer = fallback.measurer();
    try page.text(page.block, "abc ");
    const between = try page.box(page.block, inline_box);
    try page.text(page.block, "abcd");
    try layout.layoutTree(&page.tree, measurer);
    try page.expect(between, measurer.measure("abc", .{ .size = 16 }).width, 0);
}
