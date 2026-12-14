//! Integration through the ordinary public layout entry point.
const std = @import("std");

pub fn exercise(comptime api: type) !void {
    const Block = api.Block;
    const ParentAssignedBlockFlow = api.ParentAssignedBlockFlow;
    const Box = api.Box;
    const Options = api.Options;
    const Rect = api.Rect;
    const layout = api.layout;
    const t = std.testing;
    var blocks = [_]Block{
        .{ .id = 1, .text = "", .flex_row = .{ .alignment = .start, .column_gap = 9 } },
        .{ .id = 2, .text = "", .flex_item = true, .admitted_flex_owner = 0, .content_height = 13, .flex_sizing = .{ .basis = .{ .px = 41 }, .grow = 0, .shrink = 0 } },
        .{ .id = 3, .text = "", .flex_item = true, .admitted_flex_owner = 0, .parent_assigned_block = .{ .source = try ParentAssignedBlockFlow.Source.init(1, 3), .direct_children = 2 }, .padding = .{ .left = 5, .right = 5 }, .min_width = .{ .px = 0 }, .flex_sizing = .{ .basis = .{ .px = 0 }, .grow = 1, .shrink = 1 } },
        .{ .id = 4, .text = "", .flow_parent = 2, .content_width = 85, .content_height = 12 },
        .{ .id = 5, .text = "", .flow_parent = 2, .relative_width = 50, .content_height = 10 },
        .{ .id = 6, .text = "", .content_width = 29, .content_height = 5, .margin = .{ .top = 11 } },
    };
    var boxes: [6]Box = undefined;
    for ([_]struct { offer: u32, width: u32 }{
        .{ .offer = 237, .width = 88 * 64 + 32 }, .{ .offer = 365, .width = 152 * 64 + 32 },
    }) |one| {
        const opt: Options = .{ .width = one.offer, .height = 152, .outer = 0, .padding = 0, .gap = 0, .margin_collapse = .{} };
        _ = try layout(&blocks, opt, &boxes, &.{});
        const percentage = boxes[4].horizontal orelse return error.TestUnexpectedResult;
        try t.expectEqual(one.width, percentage.width_px64);
        try t.expectEqual(@as(u32, 55 * 64), percentage.x_px64);
        try t.expectEqual(Rect{ .x = 55, .y = 0, .width = 85, .height = 12 }, boxes[3].rect);
        try t.expectEqual(@as(u32, 12), boxes[4].rect.y);
        try t.expectEqual(@as(u32, 22), boxes[2].rect.height);
        try t.expectEqual(@as(u32, 33), boxes[5].rect.y);
    }
    const saved = boxes;
    blocks[2].parent_assigned_block.?.direct_children = 1;
    const same: Options = .{ .width = 365, .height = 152, .outer = 0, .padding = 0, .gap = 0, .margin_collapse = .{} };
    try t.expectError(error.UnsupportedFlexDescendantFlow, layout(&blocks, same, &boxes, &.{}));
    try t.expectEqualDeep(saved, boxes);
}
