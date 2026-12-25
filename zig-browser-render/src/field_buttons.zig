//! The buttons that number and search fields have at their right end. They look as in Chrome on
//! Linux, and like there show only while the field has the focus or the pointer.

const std = @import("std");
const layout_mod = @import("layout");
const stacking = @import("stacking.zig");

const Color = layout_mod.Color;
const LayoutError = layout_mod.LayoutError;
const NodeId = layout_mod.NodeId;
const Rect = layout_mod.Rect;

pub const Button = enum { up, down, clear };

pub const Kind = enum {
    none,
    arrows,
    clear,

    pub fn ofInput(type_attribute: []const u8) Kind {
        const name = std.mem.trim(u8, type_attribute, " \t\r\n\x0c");
        if (std.ascii.eqlIgnoreCase(name, "number")) return .arrows;
        return if (std.ascii.eqlIgnoreCase(name, "search")) .clear else .none;
    }
};

const arrows_width: f32 = 15;
const arrows_background: Color = .{ .r = 0xfc, .g = 0xfc, .b = 0xfc };
const arrow_color: Color = .{ .r = 0x8b, .g = 0x8b, .b = 0x8b };
/// The space between the text and the cross, and after the cross.
const clear_gap = [2]f32{ 1, 3 };

fn crossSize(font_size: f32) f32 {
    return std.math.clamp(@round(font_size * 11 / 16), 5, 21);
}

/// How much of the width of a field its text does not get.
pub fn roomFor(kind: Kind, font_size: f32) f32 {
    return switch (kind) {
        .none => 0,
        .arrows => arrows_width,
        .clear => crossSize(font_size) + clear_gap[0] + clear_gap[1],
    };
}

/// Where the buttons are in the content box of the field. `text_height` is that of a line of the font.
pub fn area(kind: Kind, content: Rect, font_size: f32, text_height: f32) ?Rect {
    switch (kind) {
        .none => return null,
        .arrows => {
            const width = @min(arrows_width, content.w);
            var top = content.y + (content.h - text_height) / 2;
            var bottom = top + text_height;
            // Small ones shrink to whole pixels, larger ones grow.
            if (text_height <= 15) {
                top = @ceil(top);
                bottom = @floor(bottom);
            } else {
                top = @floor(top);
                bottom = @ceil(bottom);
            }
            return .{ .x = @round(content.right() - width), .y = top, .w = width, .h = @max(0, bottom - top) };
        },
        .clear => {
            const size = crossSize(font_size);
            const left = @max(content.x + clear_gap[0], content.right() - clear_gap[1] - size);
            return .{ .x = @round(left), .y = @round(content.y + (content.h - size) / 2), .w = size, .h = size };
        },
    }
}

pub fn at(kind: Kind, box: Rect, x: f32, y: f32) ?Button {
    if (x < box.x or x >= box.right() or y < box.y or y >= box.bottom()) return null;
    return switch (kind) {
        .none => null,
        .arrows => if (y < box.y + box.h / 2) .up else .down,
        .clear => .clear,
    };
}

pub fn paint(kind: Kind, box: Rect, node: NodeId, list: *stacking.RenderDisplayList) LayoutError!void {
    switch (kind) {
        .none => {},
        .arrows => try paintArrows(box, node, list),
        .clear => try paintCross(box, node, list),
    }
}

fn fill(list: *stacking.RenderDisplayList, node: NodeId, rect: Rect, color: Color) LayoutError!void {
    try list.push(.{ .kind = .fill_rect, .node_id = node, .rect = rect, .color = color });
}

fn paintArrows(box: Rect, node: NodeId, list: *stacking.RenderDisplayList) LayoutError!void {
    if (box.w <= 0 or box.h <= 0) return;
    try fill(list, node, box, arrows_background);
    const half = if (box.h <= 15) @floor(box.h / 2) else @ceil(box.h / 2);
    const even = @mod(half, 2) == 0;
    const base = @min(box.w, if (!even) @min(half, 11) else if (half <= 4) @as(f32, 6) else 8);
    const rows = @floor((base + 1) / 2);
    const above = @max(0, @floor((half - rows) / 2));
    const left = box.x + @floor((box.w - base) / 2);
    var row: f32 = 0;
    while (row < rows) : (row += 1) {
        const inset = rows - 1 - row;
        const strip: Rect = .{ .x = left + inset, .y = box.y + above + row, .w = base - 2 * inset, .h = 1 };
        if (strip.w <= 0) continue;
        try fill(list, node, strip, arrow_color);
        var mirrored = strip;
        mirrored.y = box.bottom() - 1 - above - row;
        try fill(list, node, mirrored, arrow_color);
    }
}

const cross_colors = [3]struct { f32, [3]f32 }{
    .{ 0, .{ 0x42, 0x7b, 0xbd } },
    .{ 0.32, .{ 0x3e, 0x6a, 0xb1 } },
    .{ 1, .{ 0x24, 0x42, 0x74 } },
};

fn crossColor(y: f32, alpha: f32) Color {
    const part: usize = if (y < cross_colors[1][0]) 0 else 1;
    const from = cross_colors[part];
    const to = cross_colors[part + 1];
    const t = (y - from[0]) / (to[0] - from[0]);
    var rgb: [3]u8 = undefined;
    for (&rgb, from[1], to[1]) |*out, a, b| out.* = @intFromFloat(@round(a + (b - a) * t));
    return .{ .r = rgb[0], .g = rgb[1], .b = rgb[2], .a = @intFromFloat(@round(alpha * 255)) };
}

/// Two strokes along the diagonals, each pixel as much as they cover of it.
fn paintCross(box: Rect, node: NodeId, list: *stacking.RenderDisplayList) LayoutError!void {
    const samples = 4;
    const reach = 0.575;
    const half_width = 0.114;
    const size: usize = @intFromFloat(box.w);
    for (0..size) |row| for (0..size) |column| {
        var covered: f32 = 0;
        for (0..samples) |i| for (0..samples) |j| {
            const x = (@as(f32, @floatFromInt(column)) + (@as(f32, @floatFromInt(i)) + 0.5) / samples) / box.w - 0.5;
            const y = (@as(f32, @floatFromInt(row)) + (@as(f32, @floatFromInt(j)) + 0.5) / samples) / box.w - 0.5;
            const down = @abs(x + y) / std.math.sqrt2;
            const across = @abs(x - y) / std.math.sqrt2;
            if ((down <= reach and across <= half_width) or (across <= reach and down <= half_width)) covered += 1;
        };
        if (covered == 0) continue;
        const color = crossColor((@as(f32, @floatFromInt(row)) + 0.5) / box.w, covered / (samples * samples));
        try fill(list, node, .{ .x = box.x + @as(f32, @floatFromInt(column)), .y = box.y + @as(f32, @floatFromInt(row)), .w = 1, .h = 1 }, color);
    };
}
