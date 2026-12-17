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
    inline_style: ?[]const u8 = null,
};
pub const StyledBox = struct {
    geometry: layout_kernel.Box,
    color: ?Color,
    background_color: ?Color = null,
    border_color: ?Color = null,
    visible_paint: bool = true,
};
pub const Frame = layout_kernel.Result;
pub const Error = layout_kernel.LayoutError || cascade.ParseError || error{
    ElementLimit,
    UnsupportedDisplay,
    UnsupportedWhiteSpace,
    UnsupportedPosition,
    UnsupportedVisibility,
    UnsupportedBoxGeometry,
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
    var backgrounds: [layout_kernel.max_blocks]?Color = undefined;
    var border_colors: [layout_kernel.max_blocks]?Color = undefined;
    var visible_paints: [layout_kernel.max_blocks]bool = undefined;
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
        const style = try program.computeWithContext(node.element, &.{}, node.inline_style);
        if (style.display) |display| switch (display) {
            .none => continue,
            .block => {},
            else => return error.UnsupportedDisplay,
        };
        if (style.position) |position| switch (position) {
            .static => {},
            else => return error.UnsupportedPosition,
        };
        if (style.white_space) |white_space| switch (white_space) {
            .pre, .pre_wrap, .nowrap, .pre_line, .break_spaces => return error.UnsupportedWhiteSpace,
            .normal => try requireNormalized(node.text),
        };
        const visible_paint = if (style.visibility) |vis| switch (vis) {
            .visible => true,
            .hidden => false,
            .collapse => return error.UnsupportedVisibility,
        } else true;
        var block: layout_kernel.Block = .{
            .id = node.id,
            .text = node.text,
            .kind = node.kind,
            .disabled = node.disabled,
        };
        try applyBoxModel(style, &block);
        blocks[count] = block;
        colors[count] = style.color;
        backgrounds[count] = style.background_color;
        border_colors[count] = style.border_color;
        visible_paints[count] = visible_paint;
        count += 1;
    }
    if (styled_boxes.len < count) return error.BufferCapacity;
    const frame = try layout_kernel.layout(blocks[0..count], options, boxes[0..count], lines);
    for (boxes[0..count], 0..) |geometry, i| {
        styled_boxes[i] = .{
            .geometry = geometry,
            .color = colors[i],
            .background_color = backgrounds[i],
            .border_color = border_colors[i],
            .visible_paint = visible_paints[i],
        };
    }
    return frame;
}

fn applyBoxModel(style: cascade.Style, block: *layout_kernel.Block) Error!void {
    if (style.box_sizing) |box_sizing| {
        block.box_sizing = switch (box_sizing) {
            .content_box => .content_box,
            .border_box => .border_box,
        };
    }
    if (style.width) |width| switch (width) {
        .px => |px| block.content_width = px,
        .percent => |pct| block.relative_width = pct,
        else => return error.UnsupportedBoxGeometry,
    };
    if (style.min_width) |min_width| {
        block.min_width = try mapLayoutWidth(min_width);
    }
    if (style.max_width) |max_width| {
        block.max_width = try mapLayoutWidth(max_width);
    }
    if (style.height) |height| switch (height) {
        .px => |px| block.content_height = px,
        .percent => |pct| block.relative_height = pct,
        .auto => {},
        else => return error.UnsupportedBoxGeometry,
    };
    if (style.min_height) |min_height| {
        block.min_height = try mapLayoutHeightBound(min_height);
    }
    if (style.max_height) |max_height| {
        block.max_height = try mapLayoutHeightBound(max_height);
    }
    if (style.padding_top != null or style.padding_right != null or style.padding_bottom != null or style.padding_left != null) {
        block.padding = .{
            .top = try mapPaddingPx(style.padding_top),
            .right = try mapPaddingPx(style.padding_right),
            .bottom = try mapPaddingPx(style.padding_bottom),
            .left = try mapPaddingPx(style.padding_left),
        };
    }
    if (style.margin_top != null or style.margin_right != null or style.margin_bottom != null or style.margin_left != null) {
        block.margin = .{
            .top = try mapMarginTopBottom(style.margin_top),
            .right = try mapMarginSide(style.margin_right, &block.auto_margin.right),
            .bottom = try mapMarginTopBottom(style.margin_bottom),
            .left = try mapMarginSide(style.margin_left, &block.auto_margin.left),
        };
    }
    if (style.border_width) |border_width| {
        block.border_width = border_width;
    }
}

fn mapLayoutWidth(width: cascade.Width) Error!layout_kernel.Width {
    return switch (width) {
        .px => |px| .{ .px = px },
        .percent => |pct| .{ .percent = pct },
        else => error.UnsupportedBoxGeometry,
    };
}

fn mapLayoutHeightBound(height: cascade.Height) Error!?layout_kernel.Width {
    return switch (height) {
        .px => |px| .{ .px = px },
        .percent => |pct| .{ .percent = pct },
        .auto, .none => null,
        else => error.UnsupportedBoxGeometry,
    };
}

fn mapPaddingPx(length: ?cascade.PaddingLength) Error!u32 {
    const value = length orelse return 0;
    return switch (value) {
        .px => |px| px,
        else => error.UnsupportedBoxGeometry,
    };
}

fn mapMarginTopBottom(length: ?cascade.MarginLength) Error!i32 {
    const value = length orelse return 0;
    return switch (value) {
        .px => |px| px,
        .auto => 0,
        else => error.UnsupportedBoxGeometry,
    };
}

fn mapMarginSide(length: ?cascade.MarginLength, auto_flag: *bool) Error!i64 {
    const value = length orelse return 0;
    return switch (value) {
        .px => |px| px,
        .auto => {
            auto_flag.* = true;
            return 0;
        },
        else => error.UnsupportedBoxGeometry,
    };
}

fn requireNormalized(text: []const u8) Error!void {
    if (text.len == 0) return;
    if (text[0] == ' ' or text[text.len - 1] == ' ') return error.UnnormalizedText;
    if (std.mem.indexOfAny(u8, text, "\t\r\n\x0c") != null or
        std.mem.indexOf(u8, text, "  ") != null) return error.UnnormalizedText;
}

pub fn visibleActionRect(box: StyledBox) ?Rect {
    if (!box.visible_paint or !box.geometry.actionable) return null;
    return box.geometry.visible;
}

pub fn hitAction(boxes: []const StyledBox, x: u32, y: u32) ?u32 {
    for (boxes) |box| {
        if (!box.visible_paint or !box.geometry.actionable) continue;
        if (box.geometry.containsVisible(x, y)) return box.geometry.id;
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
    for ([_][]const u8{ "pre", "pre-wrap", "nowrap", "pre-line", "break-spaces" }) |mode| {
        var buf: [64]u8 = undefined;
        const program = try std.fmt.bufPrint(&buf, "p {{ white-space: {s}; }}", .{mode});
        try std.testing.expectError(error.UnsupportedWhiteSpace, buildFromSource(program, &nodes, test_options, &boxes, &lines));
    }
    try std.testing.expectError(error.UnsupportedDisplay, buildFromSource("p { display: inline; }", &nodes, test_options, &boxes, &lines));
    try std.testing.expectError(error.UnsupportedPosition, buildFromSource("p { position: absolute; }", &nodes, test_options, &boxes, &lines));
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

test "cascade box model, border-box sizing, colors, and inline overrides flow into layout geometry" {
    const nodes = [_]Node{
        .{
            .id = 1,
            .element = .{ .tag = "button", .classes = &.{"card"} },
            .text = "Apply",
            .kind = .control,
            .inline_style = "width: 96px; background-color: #112233;",
        },
        .{
            .id = 2,
            .element = .{ .tag = "div", .classes = &.{"content"} },
            .text = "Body",
        },
    };
    const css =
        \\.card { box-sizing: border-box; width: 60px; padding: 6px 10px; border-width: 2px; border-color: #445566; margin-left: 12px; color: #ffffff; }
        \\.content { width: 80px; min-width: 64px; max-width: 90px; height: 28px; padding: 4px; border-width: 1px; background-color: #eeeeee; }
    ;
    var boxes: [2]StyledBox = undefined;
    var lines: [4]Line = undefined;
    const out = try buildFromSource(css, &nodes, .{ .width = 200, .height = 140 }, &boxes, &lines);
    try std.testing.expectEqual(@as(usize, 2), out.boxes_written);
    try std.testing.expectEqual(@as(u32, 20), boxes[0].geometry.rect.x);
    try std.testing.expectEqual(@as(u32, 96), boxes[0].geometry.rect.width);
    try std.testing.expectEqual(@as(?Color, .{ .r = 0x11, .g = 0x22, .b = 0x33 }), boxes[0].background_color);
    try std.testing.expectEqual(@as(?Color, .{ .r = 0x44, .g = 0x55, .b = 0x66 }), boxes[0].border_color);
    try std.testing.expectEqual(@as(?Color, .{ .r = 0xff, .g = 0xff, .b = 0xff }), boxes[0].color);
    try std.testing.expectEqual(@as(u32, 90), boxes[1].geometry.rect.width);
    try std.testing.expectEqual(@as(u32, 38), boxes[1].geometry.rect.height);
    try std.testing.expectEqual(@as(?Color, .{ .r = 0xee, .g = 0xee, .b = 0xee }), boxes[1].background_color);
}

test "viewport scroll clipping, wrapping invariants, and human/agent hit-box parity" {
    const nodes = [_]Node{
        .{ .id = 1, .element = .{ .tag = "a", .classes = &.{"nav"} }, .text = "Alpha Beta Gamma Delta", .kind = .link },
        .{ .id = 2, .element = .{ .tag = "button", .classes = &.{"ghost"} }, .text = "Ghost", .kind = .control },
        .{ .id = 3, .element = .{ .tag = "button", .classes = &.{"cta"} }, .text = "Submit", .kind = .control },
        .{ .id = 4, .element = .{ .tag = "button", .classes = &.{"off"} }, .text = "Hidden", .kind = .control },
    };
    const css =
        \\.nav { width: 80px; }
        \\.ghost { visibility: hidden; }
        \\.cta { width: 72px; margin-left: 8px; }
        \\.off { display: none; }
    ;
    const viewport: Options = .{ .width = 120, .height = 84, .scroll_y = 20 };
    var boxes: [4]StyledBox = undefined;
    var lines: [12]Line = undefined;
    const out = try buildFromSource(css, &nodes, viewport, &boxes, &lines);
    try std.testing.expectEqual(@as(usize, 3), out.boxes_written);
    try std.testing.expect(boxes[0].geometry.line_count >= 2);
    for (lines[0..out.lines_written]) |line| {
        try std.testing.expect(line.byte_start <= line.byte_end);
    }
    try std.testing.expect(!boxes[1].visible_paint);
    try std.testing.expectEqual(@as(?Rect, null), visibleActionRect(boxes[1]));
    const cta_visible = visibleActionRect(boxes[2]) orelse return error.TestExpectedEqual;
    try std.testing.expect(cta_visible.x + cta_visible.width <= viewport.width);
    try std.testing.expect(cta_visible.y + cta_visible.height <= viewport.height);

    var raw_boxes: [3]layout_kernel.Box = undefined;
    for (boxes[0..out.boxes_written], 0..) |sb, i| {
        raw_boxes[i] = sb.geometry;
        if (!sb.visible_paint) raw_boxes[i].actionable = false;
    }
    var y: u32 = 0;
    while (y < viewport.height + 4) : (y += 1) {
        var x: u32 = 0;
        while (x < viewport.width + 4) : (x += 1) {
            const styled_hit = hitAction(boxes[0..out.boxes_written], x, y);
            const raw_hit = layout_kernel.hitAction(&raw_boxes, x, y);
            try std.testing.expectEqual(raw_hit, styled_hit);
        }
    }
    try std.testing.expectEqual(@as(?u32, 3), hitAction(boxes[0..out.boxes_written], cta_visible.x, cta_visible.y));
    try std.testing.expectEqual(@as(?u32, 3), hitAction(boxes[0..out.boxes_written], cta_visible.x + cta_visible.width - 1, cta_visible.y + cta_visible.height - 1));
    try std.testing.expectEqual(@as(?u32, null), hitAction(boxes[0..out.boxes_written], cta_visible.x + cta_visible.width, cta_visible.y));
}

test "visibility hidden preserves layout flow without exposing hit targets or leaking on collapse" {
    const nodes = [_]Node{
        .{ .id = 1, .element = .{ .tag = "button", .classes = &.{"hid"} }, .text = "One", .kind = .control },
        .{ .id = 2, .element = .{ .tag = "button" }, .text = "Two", .kind = .control },
    };
    var boxes: [2]StyledBox = undefined;
    var lines: [4]Line = undefined;
    const out = try buildFromSource(".hid { visibility: hidden; }", &nodes, test_options, &boxes, &lines);
    try std.testing.expectEqual(@as(usize, 2), out.boxes_written);
    try std.testing.expect(boxes[1].geometry.rect.y > boxes[0].geometry.rect.y);
    const hidden_rect = boxes[0].geometry.visible orelse return error.TestExpectedEqual;
    try std.testing.expectEqual(@as(?u32, null), hitAction(boxes[0..out.boxes_written], hidden_rect.x + 1, hidden_rect.y + 1));
    const second_rect = visibleActionRect(boxes[1]) orelse return error.TestExpectedEqual;
    try std.testing.expectEqual(@as(?u32, 2), hitAction(boxes[0..out.boxes_written], second_rect.x + 1, second_rect.y + 1));
    try std.testing.expectError(error.UnsupportedVisibility, buildFromSource(".hid { visibility: collapse; }", &nodes, test_options, &boxes, &lines));
}

test "white-space pre-line, break-spaces rejection, and auto horizontal centering" {
    const centered_nodes = [_]Node{
        .{ .id = 1, .element = .{ .tag = "button", .classes = &.{"centered"} }, .text = "Go", .kind = .control },
    };
    const css = ".centered { box-sizing: border-box; width: 80px; margin-left: auto; margin-right: auto; }";
    var boxes: [1]StyledBox = undefined;
    var lines: [4]Line = undefined;
    const out = try buildFromSource(css, &centered_nodes, .{ .width = 200, .height = 120 }, &boxes, &lines);
    try std.testing.expectEqual(@as(usize, 1), out.boxes_written);
    try std.testing.expectEqual(@as(u32, 80), boxes[0].geometry.rect.width);
    try std.testing.expectEqual(@as(u32, 60), boxes[0].geometry.rect.x);
    const centered_rect = visibleActionRect(boxes[0]) orelse return error.TestExpectedEqual;
    try std.testing.expectEqual(@as(?u32, 1), hitAction(boxes[0..out.boxes_written], centered_rect.x + 10, centered_rect.y + 4));

    const ws_nodes = [_]Node{
        .{ .id = 2, .element = .{ .tag = "p", .classes = &.{"ws"} }, .text = "Line one" },
    };
    try std.testing.expectError(error.UnsupportedWhiteSpace, buildFromSource(".ws { white-space: pre-line; }", &ws_nodes, test_options, &boxes, &lines));
    try std.testing.expectError(error.UnsupportedWhiteSpace, buildFromSource(".ws { white-space: break-spaces; }", &ws_nodes, test_options, &boxes, &lines));
}
