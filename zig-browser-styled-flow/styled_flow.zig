const std = @import("std");
const cascade = @import("cascade");
const layout_kernel = @import("layout");

pub const Options = layout_kernel.Options;
pub const Rect = layout_kernel.Rect;
pub const Line = layout_kernel.Line;
pub const Element = cascade.Element;
pub const Color = cascade.Color;
pub const StyleProgram = cascade.Program;

pub const Node = struct {
    id: u32,
    element: Element,
    text: []const u8,
    kind: layout_kernel.BlockKind = .text,
    disabled: bool = false,
};
pub const StyledBox = struct {
    geometry: layout_kernel.Box,
    color: ?Color,
};
pub const Frame = layout_kernel.Result;
pub const Error = layout_kernel.LayoutError || cascade.ParseError || error{
    ElementLimit,
    UnsupportedDisplay,
    UnsupportedWhiteSpace,
    UnnormalizedText,
};

pub fn buildFromSource(
    source: []const u8,
    nodes: []const Node,
    options: Options,
    styled_boxes: []StyledBox,
    lines: []Line,
) Error!Frame {
    const program = try cascade.parse(source);
    return build(&program, nodes, options, styled_boxes, lines);
}

/// The layout kernel is atomic on errors. Publish styled boxes only after
/// successful layout; the frame cannot have mismatched visual and hit state.
pub fn build(
    program: *const StyleProgram,
    nodes: []const Node,
    options: Options,
    styled_boxes: []StyledBox,
    lines: []Line,
) Error!Frame {
    if (nodes.len > layout_kernel.max_blocks) return error.InputLimit;
    var blocks: [layout_kernel.max_blocks]layout_kernel.Block = undefined;
    var colors: [layout_kernel.max_blocks]?Color = undefined;
    var boxes: [layout_kernel.max_blocks]layout_kernel.Box = undefined;
    var count: usize = 0;
    var input_bytes: usize = 0;
    for (nodes, 0..) |node, index| {
        if (node.id == 0 or (node.kind == .text and node.disabled)) return error.InvalidNode;
        for (nodes[0..index]) |previous| {
            if (previous.id == node.id) return error.DuplicateNode;
        }
        if (node.text.len > layout_kernel.max_text_bytes - input_bytes) return error.InputLimit;
        input_bytes += node.text.len;
        const style = try program.compute(node.element);
        if (style.display) |display| switch (display) {
            .none => continue,
            .block => {},
            .inline_box, .inline_block => return error.UnsupportedDisplay,
        };
        if (style.white_space) |white_space| switch (white_space) {
            .pre, .pre_wrap, .nowrap => return error.UnsupportedWhiteSpace,
            .normal => try requireNormalized(node.text),
        };
        blocks[count] = .{ .id = node.id, .text = node.text, .kind = node.kind, .disabled = node.disabled };
        colors[count] = style.color;
        count += 1;
    }
    if (styled_boxes.len < count) return error.BufferCapacity;
    const frame = try layout_kernel.layout(blocks[0..count], options, boxes[0..count], lines);
    for (boxes[0..count], colors[0..count], styled_boxes[0..count]) |geometry, color, *destination| {
        destination.* = .{ .geometry = geometry, .color = color };
    }
    return frame;
}

fn requireNormalized(text: []const u8) Error!void {
    if (text.len == 0) return;
    if (text[0] == ' ' or text[text.len - 1] == ' ') return error.UnnormalizedText;
    if (std.mem.indexOfAny(u8, text, "\t\r\n\x0c") != null or
        std.mem.indexOf(u8, text, "  ") != null) return error.UnnormalizedText;
}

/// Pass only the prefix published by build. Coordinates are viewport-local.
pub fn hitAction(boxes: []const StyledBox, x: u32, y: u32) ?u32 {
    for (boxes) |box| {
        const shared = box.geometry;
        if (!shared.actionable) continue;
        if (shared.visible) |visible| {
            if (visible.contains(x, y)) return shared.id;
        }
    }
    return null;
}

const test_options: Options = .{ .width = 128, .height = 72 };

test "specificity and source order pick geometry and color from same cascade" {
    const nodes = [_]Node{
        .{ .id = 1, .element = .{ .tag = "button", .id = "save", .classes = &.{"panel"} }, .text = "Save", .kind = .control },
        .{ .id = 2, .element = .{ .tag = "button", .classes = &.{"panel"} }, .text = "Cancel", .kind = .control },
        .{ .id = 3, .element = .{ .tag = "p", .classes = &.{"caption"} }, .text = "Status" },
    };
    const css =
        \\button { display: block; color: #abcdef; }
        \\.panel { display: none; color: #123456; }
        \\#save { display: block; }
        \\.caption { color: #102030; }
        \\.caption { color: #405060; }
    ;
    var boxes: [3]StyledBox = undefined;
    var lines: [3]Line = undefined;
    const out = try buildFromSource(css, &nodes, test_options, &boxes, &lines);
    try std.testing.expectEqual(@as(usize, 2), out.boxes_written);
    try std.testing.expectEqual(@as(usize, 2), out.lines_written);
    try std.testing.expectEqual(@as(u32, 1), boxes[0].geometry.id);
    try std.testing.expectEqual(@as(?Color, .{ .r = 0x12, .g = 0x34, .b = 0x56 }), boxes[0].color);
    try std.testing.expectEqual(@as(u32, 3), boxes[1].geometry.id);
    try std.testing.expectEqual(@as(u32, 3), lines[1].node_id);
    try std.testing.expectEqual(@as(?Color, .{ .r = 0x40, .g = 0x50, .b = 0x60 }), boxes[1].color);
    try std.testing.expectEqual(@as(?u32, 1), hitAction(boxes[0..out.boxes_written], 9, 9));
    try std.testing.expectEqual(@as(?u32, null), hitAction(boxes[0..out.boxes_written], 9, 39));
}

test "hidden controls emit no geometry; disabled retains geometry and no action" {
    const nodes = [_]Node{
        .{ .id = 1, .element = .{ .tag = "button", .classes = &.{"hidden"} }, .text = "Hidden", .kind = .control },
        .{ .id = 2, .element = .{ .tag = "button" }, .text = "Disabled", .kind = .control, .disabled = true },
        .{ .id = 3, .element = .{ .tag = "button" }, .text = "Open", .kind = .control },
    };
    var boxes: [2]StyledBox = undefined;
    var lines: [2]Line = undefined;
    const out = try buildFromSource(".hidden { display: none; white-space: pre; }", &nodes, test_options, &boxes, &lines);
    try std.testing.expectEqual(@as(usize, 2), out.boxes_written);
    try std.testing.expectEqual(@as(u32, 2), boxes[0].geometry.id);
    try std.testing.expect(boxes[0].geometry.visible != null);
    try std.testing.expect(!boxes[0].geometry.actionable);
    try std.testing.expectEqual(@as(?Color, null), boxes[0].color);
    try std.testing.expectEqual(@as(?u32, null), hitAction(&boxes, 10, 9));
    try std.testing.expectEqual(@as(?u32, 3), hitAction(&boxes, 10, 39));
    try std.testing.expectEqual(@as(?u32, null), hitAction(&boxes, 10, 72));
}

test "unsupported visible white space and inline modes reject explicitly" {
    const nodes = [_]Node{.{ .id = 1, .element = .{ .tag = "p" }, .text = "Two words" }};
    var boxes: [1]StyledBox = undefined;
    var lines: [1]Line = undefined;
    for ([_][]const u8{ "pre", "pre-wrap", "nowrap" }) |mode| {
        var buf: [64]u8 = undefined;
        const program = try std.fmt.bufPrint(&buf, "p {{ white-space: {s}; }}", .{mode});
        try std.testing.expectError(error.UnsupportedWhiteSpace, buildFromSource(program, &nodes, test_options, &boxes, &lines));
    }
    try std.testing.expectError(error.UnsupportedDisplay, buildFromSource("p { display: inline; }", &nodes, test_options, &boxes, &lines));
    try std.testing.expectError(error.UnsupportedProperty, buildFromSource("p { position: absolute; }", &nodes, test_options, &boxes, &lines));
    try std.testing.expectEqual(@as(usize, 1), (try buildFromSource("p { white-space: normal; }", &nodes, test_options, &boxes, &lines)).lines_written);
    const needs_normalization = [_]Node{.{ .id = 1, .element = .{ .tag = "p" }, .text = "Two  words" }};
    try std.testing.expectError(error.UnnormalizedText, buildFromSource("p { white-space: normal; }", &needs_normalization, test_options, &boxes, &lines));
}

test "late caps, invalid layout, and hidden duplicates do not commit either output" {
    const sentinel_geom: layout_kernel.Box = .{
        .id = 99,
        .rect = .{ .x = 0, .y = 1, .width = 2, .height = 3 },
        .visible = null,
        .first_line = 6,
        .line_count = 4,
        .actionable = false,
    };
    const one_box: StyledBox = .{ .geometry = sentinel_geom, .color = .{ .r = 1, .g = 2, .b = 3 } };
    const one_line: Line = .{ .node_id = 99, .byte_start = 3, .byte_end = 5, .rect = sentinel_geom.rect };
    const sentinel_boxes: [2]StyledBox = @splat(one_box);
    const sentinel_lines: [2]Line = @splat(one_line);
    var boxes = sentinel_boxes;
    var lines = sentinel_lines;
    const nodes = [_]Node{
        .{ .id = 1, .element = .{ .tag = "p" }, .text = "First" },
        .{ .id = 2, .element = .{ .tag = "p" }, .text = "Second" },
    };
    try std.testing.expectError(error.BufferCapacity, buildFromSource("", &nodes, test_options, boxes[0..1], &lines));
    try std.testing.expectError(error.BufferCapacity, buildFromSource("", &nodes, test_options, &boxes, lines[0..1]));
    try std.testing.expectError(error.InvalidViewport, buildFromSource("", &nodes, .{ .width = 0, .height = 20 }, &boxes, &lines));
    const same_id = [_]Node{ nodes[0], nodes[0] };
    try std.testing.expectError(error.DuplicateNode, buildFromSource("p { display: none; }", &same_id, test_options, &boxes, &lines));
    const too_many: [layout_kernel.max_blocks + 1]Node = @splat(nodes[0]);
    try std.testing.expectError(error.InputLimit, buildFromSource("", &too_many, test_options, &boxes, &lines));
    try std.testing.expectEqualDeep(sentinel_boxes, boxes);
    try std.testing.expectEqualDeep(sentinel_lines, lines);
}
