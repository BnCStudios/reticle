//! The buttons that number and search fields have at their right end. They look as in Chrome on
//! Linux, and like there show only while the field has the focus or the pointer.

const std = @import("std");
const layout_mod = @import("layout");
const browser_picture = @import("browser_picture.zig");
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
const held_arrow_color: Color = .{ .r = 0x63, .g = 0x63, .b = 0x63 };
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

pub fn paint(allocator: std.mem.Allocator, kind: Kind, box: Rect, pressed: ?Button, node: NodeId, list: *stacking.RenderDisplayList) LayoutError!void {
    switch (kind) {
        .none => {},
        .arrows => try paintArrows(box, pressed, node, list),
        .clear => try browser_picture.paintCross(allocator, list, node, box.x, box.y, @intFromFloat(box.w)),
    }
}

fn fill(list: *stacking.RenderDisplayList, node: NodeId, rect: Rect, color: Color) LayoutError!void {
    try list.push(.{ .kind = .fill_rect, .node_id = node, .rect = rect, .color = color });
}

fn paintArrows(box: Rect, pressed: ?Button, node: NodeId, list: *stacking.RenderDisplayList) LayoutError!void {
    if (box.w <= 0 or box.h <= 0) return;
    try fill(list, node, box, arrows_background);
    const half = if (box.h <= 15) @floor(box.h / 2) else @ceil(box.h / 2);
    for ([_]Button{ .up, .down }) |button| {
        const held = pressed == button;
        const arrow: Arrow = .of(box.w, half, held);
        // The size of the text decides how many rows there are.
        if (!(arrow.rows <= most_rows)) return;
        var row: f32 = 0;
        while (row < arrow.rows) : (row += 1) {
            const y = arrow.y + row;
            const ends = arrow.ends(row);
            if (y < 0 or ends[1] <= ends[0]) continue;
            try fill(list, node, .{
                .x = box.x + ends[0],
                .y = if (button == .up) box.y + y else box.bottom() - 1 - y,
                .w = ends[1] - ends[0],
                .h = 1,
            }, if (held) held_arrow_color else arrow_color);
        }
    }
}

/// No viewport shows more of an arrow.
const most_rows = @import("page.zig").max_viewport_dim;

/// The triangle that Chrome draws on a button, by its rows of whole pixels from the tip on.
const Arrow = struct {
    center: f32,
    y: f32,
    width: f32,
    rows: f32,

    fn of(width: f32, height: f32, held: bool) Arrow {
        const scale = @max(width, height) / arrows_width;
        var side = @ceil(@as(f32, if (held) 7 else 9) * scale);
        const smaller = @min(width, height);
        // So that it is in the middle.
        if (@mod(smaller - side, 2) == 1) side -= 1;
        if (height <= 5 and @mod(height, 2) == 1) side = @min(side, 7);
        const w = @min(width, side);
        const h = @min(height, side);
        const rows = @floor(h / 2) + 1;
        const top = @floor((height - h) / 2) - @round(scale);
        return .{
            .center = @floor((width - w) / 2) + w / 2,
            .y = top + h - @floor(rows / 2) + 1 - rows,
            .width = w,
            .rows = rows,
        };
    }

    fn ends(self: Arrow, row: f32) [2]f32 {
        const reach = (row + 0.5) / self.rows * self.width / 2;
        return .{ @floor(self.center - reach + 0.5), @floor(self.center + reach + 0.5) };
    }
};
