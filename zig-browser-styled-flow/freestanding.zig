const styled_flow = @import("styled_flow");

export fn styled_flow_probe(width: u32, height: u32, hit_x: u32, hit_y: u32) u32 {
    const nodes = [_]styled_flow.Node{
        .{
            .id = 1,
            .element = .{ .tag = "button", .classes = &.{"cta"} },
            .text = "Go",
            .kind = .control,
        },
    };
    var boxes: [1]styled_flow.StyledBox = undefined;
    var lines: [4]styled_flow.Line = undefined;
    const frame = styled_flow.buildFromSource(
        ".cta { display: block; width: 64px; padding: 4px; }",
        &nodes,
        .{ .width = width, .height = height },
        &boxes,
        &lines,
    ) catch return 0;
    return styled_flow.hitAction(boxes[0..frame.boxes_written], hit_x, hit_y) orelse 0;
}
