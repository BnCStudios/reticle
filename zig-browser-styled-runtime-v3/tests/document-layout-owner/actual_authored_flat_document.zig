const std = @import("std");
const dom = @import("dom");
const cascade = @import("cascade");
const attrs = @import("source_attributes");
const layout = @import("layout");

// Test adapter only: genuine parsed IDs, exact tests' linked drawing/text
// inputs, the first raw attribute values and actual selector winners. This
// does not widen normal Browser CSS intake or create a Frame or certificate.
fn authoredBlocks(a: std.mem.Allocator, source: []const u8) ![]layout.Block {
    const document = try dom.parse(a, source, .{});
    defer document.deinit(a);
    const head = std.mem.indexOf(u8, source, "<style>") orelse return error.MissingStyle;
    const css_start = head + "<style>".len;
    const css_end = std.mem.indexOfPos(u8, source, css_start, "</style>") orelse return error.MissingStyle;
    const sheet = try a.create(cascade.Program);
    defer a.destroy(sheet);
    try cascade.parseInto(source[css_start..css_end], .inline_only, sheet);
    const body_style = try sheet.compute(.{ .tag = "body" });
    const body_margin = body_style.margin_top orelse return error.MissingAuthorStyle;
    if (body_margin != .px or body_margin.px != 0) return error.UnsupportedFixture;
    var blocks: std.ArrayList(layout.Block) = .empty;
    errdefer blocks.deinit(a);
    var body_seen: ?usize = null;
    var controls: usize = 0;
    for (document.nodes, 0..) |node, source_slot| {
        if (node.kind != .element) continue;
        if (dom.eq(node.value, "body")) {
            if (body_seen != null) return error.UnsupportedFixture;
            body_seen = source_slot;
            continue;
        }
        const body = body_seen orelse continue;
        const parent = node.parent orelse return error.UnsupportedFixture;
        if (@as(usize, parent) != body) return error.UnsupportedFixture;
        const raw = (try attrs.opening(source, node.value, null)).attrs;
        const classes: [1][]const u8 = .{raw.classes orelse ""};
        const picked = try sheet.compute(.{ .tag = node.value, .id = raw.id, .classes = if (raw.classes != null) &classes else &.{} });
        const height = picked.height orelse return error.MissingAuthorStyle;
        if (height != .px or (picked.display != null and picked.display != .block)) return error.UnsupportedFixture;
        var block: layout.Block = .{ .id = @intCast(source_slot + 1), .text = "", .content_height = height.px, .padding = .{} };
        if (picked.width) |width| switch (width) {
            .px => |px| block.content_width = px,
            .percent => |percent| block.relative_width = percent,
            else => return error.UnsupportedFixture,
        };
        if (dom.eq(node.value, "button")) {
            if (raw.id == null or !std.mem.eql(u8, raw.id.?, "tail") or source_slot + 1 >= document.nodes.len) return error.UnsupportedFixture;
            const label = document.nodes[source_slot + 1];
            const label_parent = label.parent orelse return error.UnsupportedFixture;
            if (label.kind != .text or @as(usize, label_parent) != source_slot or raw.disabled) return error.UnsupportedFixture;
            controls += 1;
            block.kind = .control;
            block.text = label.value;
        } else if (!dom.eq(node.value, "div")) return error.UnsupportedFixture;
        try blocks.append(a, block);
    }
    if (controls != 1) return error.UnsupportedFixture;
    return blocks.toOwnedSlice(a);
}

test "full ordinary geometry keeps authored 262-row dependency without relaxing the stock renderer" {
    const a = std.testing.allocator;
    const cases = .{
        .{ @embedFile("rows-7-earlier-60.html"), @as(usize, 7), @as(u32, 26) },
        .{ @embedFile("rows-7-earlier-84.html"), @as(usize, 7), @as(u32, 50) },
        .{ @embedFile("rows-262-earlier-60.html"), @as(usize, 262), @as(u32, 26) },
        .{ @embedFile("rows-262-earlier-84.html"), @as(usize, 262), @as(u32, 50) },
    };
    inline for (cases) |case| {
        const source, const rows, const y = case;
        const blocks = try authoredBlocks(a, source);
        defer a.free(blocks);
        try std.testing.expectEqual(rows + 3, blocks.len);
        const boxes = try a.alloc(layout.Box, blocks.len);
        defer a.free(boxes);
        var lines: [4]layout.Line = undefined;
        const opt: layout.Options = .{ .width = 360, .height = 120, .scroll_y = @intCast(rows * 4 + 34), .outer = 0, .gap = 0, .padding = 0, .cell_width = 6, .margin_collapse = .{ .before = true, .after = true } };
        const budget: layout.FlatDocumentBudget = .{ .owners = blocks.len, .prepared_bytes = 512 * 1024, .work = 1024 * 1024 };
        const solved = try layout.layoutFlatDocument(a, blocks, opt, boxes, &lines, budget);
        try std.testing.expectEqual(blocks.len, solved.boxes_written);
        for (blocks, boxes) |*block, *box| try std.testing.expectEqual(block.id, box.id);
        const tail = boxes[boxes.len - 2];
        try std.testing.expectEqual(opt.scroll_y + y, tail.rect.y);
        try std.testing.expect(tail.actionable);
        try std.testing.expectEqual(y, tail.visible.?.y);
        try std.testing.expectEqual(@as(?u32, tail.id), layout.hitAction(boxes, tail.visible.?.x + 5, y + 5));
        try std.testing.expectEqual(@as(?u32, null), layout.hitAction(boxes, tail.visible.?.x + 5, y - 1));
        var stock_lines: [lines.len]layout.Line = undefined;
        if (rows <= 7) {
            var stock_boxes: [10]layout.Box = undefined;
            const stock = try layout.layout(blocks, opt, &stock_boxes, &stock_lines);
            try std.testing.expectEqualDeep(solved, stock);
            try std.testing.expectEqualDeep(@as([]const layout.Box, &stock_boxes), boxes);
            try std.testing.expectEqualDeep(lines[0..solved.lines_written], stock_lines[0..stock.lines_written]);
        } else {
            var empty: [0]layout.Box = .{};
            try std.testing.expectError(error.InputLimit, layout.layout(blocks, opt, &empty, &stock_lines));
        }
    }
}
