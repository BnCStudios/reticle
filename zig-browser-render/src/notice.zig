//! The bubble beside an invalid form control that says what is wrong with it. It belongs to the
//! browser and not to the page: it is above everything, and nothing in the page can find it. Its
//! looks are Chrome's on Linux.

const std = @import("std");
const layout_mod = @import("layout");
const page_mod = @import("page.zig");
const stacking = @import("stacking.zig");
const text_field = @import("text_field.zig");

const Color = layout_mod.Color;
const LayoutError = layout_mod.LayoutError;
const NodeId = layout_mod.NodeId;
const PageContext = page_mod.PageContext;
const Rect = layout_mod.Rect;

const Text = struct {
    text: []const u8 = "",
    font: layout_mod.TextFont = .{},
    line_height: f32,
    color: Color,
    lines: []const text_field.Line = &.{},

    fn height(self: Text) f32 {
        return self.line_height * @as(f32, @floatFromInt(self.lines.len));
    }
};

pub const Notice = struct {
    control: NodeId,
    viewport: [2]f32,
    message: Text,
    /// What the page adds with the `title` of the control, unless that is blank.
    detail: Text,
    /// The width that the lines are broken for.
    room: ?f32 = null,

    /// Copies the texts, so that they live as long as the page.
    pub fn init(page: *PageContext, control: NodeId, viewport: [2]f32, message: []const u8, detail: []const u8) std.mem.Allocator.Error!Notice {
        const arena = page.text_arena.allocator();
        const font: u32 = if (page.fonts) |fonts| try fonts.select("system-ui", 400, false) else 0;
        return .{
            .control = control,
            .viewport = viewport,
            .message = .{ .text = try arena.dupe(u8, message), .font = .{ .size = 14, .id = font }, .line_height = 16, .color = .black },
            .detail = .{ .text = try arena.dupe(u8, std.mem.trim(u8, detail, " \t\r\n\x0c")), .font = .{ .size = 13, .id = font }, .line_height = 15, .color = .{ .r = 0x44, .g = 0x44, .b = 0x44 } },
        };
    }
};

const least_width: f32 = 80;
const pointer_size: f32 = 8;
/// From the outside of the box to its text.
const text_left: f32 = 40;
const text_top: f32 = 12;
const text_right: f32 = 9;
const text_bottom: f32 = 13;
/// It takes from the room below the text: the box is only as much higher as the lines of the detail.
const detail_gap: f32 = 4;
const icon_inset: f32 = 9;
const icon_size: f32 = 23;
const corner: f32 = 5;

const border_color: Color = .{ .r = 0x80, .g = 0x80, .b = 0x80 };
const pointer_color: Color = .{ .r = 0xc0, .g = 0xc0, .b = 0xc0 };
const icon_color: Color = .{ .r = 0xed, .g = 0x5e, .b = 0x03 };
const shadow_offset: f32 = 4;
/// How dark the shadow is from its outer edge inwards, pixel by pixel.
const shadow_alphas = [_]f32{ 2, 6, 12, 21, 30, 38, 44, 48 };

/// Paints the notice of a page, above all the rest.
pub fn paint(page: *PageContext) LayoutError!void {
    const notice = &(page.notice orelse return);
    if (!page.tree.nodes.items[notice.control].style.visible) return;
    const anchor = layout_mod.getBoundingClientRect(&page.tree, notice.control) orelse return;
    const seen = anchor.intersect(.{ .x = 0, .y = 0, .w = notice.viewport[0], .h = notice.viewport[1] });
    if (seen.w <= 0 or seen.h <= 0) return;

    const list = &page.render_list;
    const width = widthFor(notice.viewport[0], anchor.x + anchor.w / 2);
    const room = width - text_left - text_right;
    if (notice.room != room) for ([_]*Text{ &notice.message, &notice.detail }) |part| {
        if (part.text.len > 0) part.lines = try linesOf(page, part.*, room);
    };
    notice.room = room;

    var box: Rect = .{ .x = anchor.x + (anchor.w - width) / 2, .y = anchor.bottom() + pointer_size, .w = width, .h = 0 };
    box.x = @round(std.math.clamp(box.x, 0, @max(0, notice.viewport[0] - width)));
    box.h = text_top + notice.message.height() + notice.detail.height() + text_bottom;
    const below = notice.viewport[1] - anchor.bottom();
    const is_above = box.h + pointer_size > below and anchor.y > below;
    if (is_above) box.y = @max(0, anchor.y - pointer_size - box.h);
    box.y = @round(box.y);

    try paintBox(list, box);
    const point = std.math.clamp(anchor.x + @min(anchor.w / 2, pointer_size), box.x + 18, box.right() - 18);
    try paintPointer(list, box, @round(point), is_above);
    try paintIcon(list, box.x + icon_inset, box.y + icon_inset);
    const text_y = box.y + text_top;
    const bottom = notice.viewport[1];
    try paintText(page, list, notice.message, box.x + text_left, text_y, bottom);
    try paintText(page, list, notice.detail, box.x + text_left, text_y + notice.message.height() + detail_gap, bottom);
}

/// It is at most half as wide as the viewport, and narrower where its middle is near the right edge.
fn widthFor(viewport: f32, middle: f32) f32 {
    return @max(least_width, @min(@floor(viewport / 2), @round(2 * (viewport - middle))));
}

fn rulerOf(page: *const PageContext, text: Text) text_field.Ruler {
    return .init(page.textMeasurer(), text.font, text.line_height);
}

fn linesOf(page: *PageContext, text: Text, room: f32) std.mem.Allocator.Error![]const text_field.Line {
    return text_field.breakLines(page.text_arena.allocator(), text.text, rulerOf(page, text), @max(1, room));
}

fn paintText(page: *const PageContext, list: *stacking.RenderDisplayList, text: Text, x: f32, y: f32, bottom: f32) LayoutError!void {
    const baseline = rulerOf(page, text).vertical().baseline;
    for (text.lines, 0..) |line, i| {
        const top = y + text.line_height * @as(f32, @floatFromInt(i));
        if (top >= bottom) return;
        try list.push(.{
            .kind = .draw_text,
            .rect = .{ .x = x, .y = top, .w = line.width, .h = text.line_height },
            .color = text.color,
            .text = text.text[line.start..line.end],
            .font = text.font,
            .baseline = top + baseline,
        });
    }
}

fn fill(list: *stacking.RenderDisplayList, rect: Rect, color: Color) LayoutError!void {
    try list.push(.{ .kind = .fill_rect, .rect = rect, .color = color });
}

fn fillRounded(list: *stacking.RenderDisplayList, rect: Rect, radius: f32, color: Color) LayoutError!void {
    try list.push(.{ .kind = .rounded_rect, .rect = rect, .radius = radius, .color = color });
}

fn grown(rect: Rect, by: f32) Rect {
    return .{ .x = rect.x - by, .y = rect.y - by, .w = rect.w + 2 * by, .h = rect.h + 2 * by };
}

fn paintBox(list: *stacking.RenderDisplayList, box: Rect) LayoutError!void {
    var under = box;
    under.x += shadow_offset;
    under.y += shadow_offset;
    var before: f32 = 0;
    for (shadow_alphas, 0..) |alpha, i| {
        const by = 4 - @as(f32, @floatFromInt(i));
        // Each layer adds what the ones below it leave to be darkened.
        const added = (alpha - before) / (255 - before) * 255;
        before = alpha;
        try fillRounded(list, grown(under, by), corner + @max(0, by), .{ .r = 0, .g = 0, .b = 0, .a = @intFromFloat(@round(added)) });
    }
    try fillRounded(list, box, corner, border_color);
    try fillRounded(list, grown(box, -1), corner - 1, .white);
}

/// A triangle whose point touches the control. It has the border on two sides and is open to the box.
fn paintPointer(list: *stacking.RenderDisplayList, box: Rect, x: f32, is_above: bool) LayoutError!void {
    const rows: usize = @intFromFloat(pointer_size + 1);
    for (0..rows) |row| {
        const reach: f32 = @floatFromInt(row);
        const y = if (is_above) box.bottom() + pointer_size - 1 - reach else box.y - pointer_size + reach;
        if (reach > 1) try fill(list, .{ .x = x + 1 - reach, .y = y, .w = 2 * reach - 2, .h = 1 }, .white);
        const side: f32 = if (reach == pointer_size) 1 else @min(2, reach + 1);
        try fill(list, .{ .x = x - 1 - @min(reach, pointer_size - 1), .y = y, .w = side, .h = 1 }, pointer_color);
        try fill(list, .{ .x = x + 1 + @min(reach, pointer_size - 1) - side, .y = y, .w = side, .h = 1 }, pointer_color);
    }
}

fn paintIcon(list: *stacking.RenderDisplayList, x: f32, y: f32) LayoutError!void {
    try fillRounded(list, .{ .x = x, .y = y, .w = icon_size, .h = icon_size }, 2, icon_color);
    try fill(list, .{ .x = x + 10, .y = y + 5, .w = 3, .h = 7 }, .white);
    try fill(list, .{ .x = x + 10, .y = y + 15, .w = 3, .h = 3 }, .white);
}
