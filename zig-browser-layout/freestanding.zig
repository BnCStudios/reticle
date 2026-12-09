const layout = @import("layout.zig");

export fn probe(width: u32, hit_x: u32) u32 {
    const blocks = [_]layout.Block{.{
        .id = 1,
        .text = "Local layout",
        .kind = .control,
        .padding = .{ .left = 2, .top = 3, .bottom = 1 },
        .margin = .{ .left = 5, .bottom = 4 },
        .border_width = 1,
        .box_sizing = .border_box,
        .white_space = .pre_wrap,
        .content_width = 56,
    }};
    var boxes: [1]layout.Box = undefined;
    var lines: [12]layout.Line = undefined;
    const result = layout.layout(&blocks, .{ .width = width, .height = 100 }, &boxes, &lines) catch return 0;
    return layout.hitAction(boxes[0..result.boxes_written], hit_x, 8) orelse 0;
}
