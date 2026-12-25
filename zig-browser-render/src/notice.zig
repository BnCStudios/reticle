//! The bubble beside an invalid form control that says what is wrong with it. It belongs to the
//! browser and not to the page: it is above everything, and nothing in the page can find it. Its
//! looks are Chrome's on Linux.

const std = @import("std");
const layout_mod = @import("layout");
const page_mod = @import("page.zig");
const box_shadow = @import("box_shadow.zig");
const browser_picture = @import("browser_picture.zig");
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
    /// The width of its longest line if nothing but line feeds breaks it.
    longest: f32 = 0,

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

    /// Copies the texts, so that they live as long as the page. Null if the message is only white space.
    pub fn init(page: *PageContext, control: NodeId, viewport: [2]f32, message: []const u8, detail: []const u8) std.mem.Allocator.Error!?Notice {
        if (std.mem.trim(u8, message, white_space).len == 0) return null;
        try addLook(page);
        const arena = page.text_arena.allocator();
        const font: u32 = if (page.fonts) |fonts| try fonts.select("system-ui", 400, false) else 0;
        return .{
            .control = control,
            .viewport = viewport,
            .message = .{ .text = try collapsed(arena, message), .font = .{ .size = 14, .id = font }, .line_height = 16, .color = .black },
            .detail = .{ .text = try collapsed(arena, detail), .font = .{ .size = 13, .id = font }, .line_height = 15, .color = .{ .r = 0x44, .g = 0x44, .b = 0x44 } },
        };
    }
};

const white_space = " \t\n\r\x0c";

/// The text without white space at its ends and with single spaces, but with its line feeds.
fn collapsed(arena: std.mem.Allocator, text: []const u8) std.mem.Allocator.Error![]const u8 {
    const whole = std.mem.trim(u8, text, white_space);
    var out: std.ArrayList(u8) = try .initCapacity(arena, whole.len);
    var lines = std.mem.splitScalar(u8, whole, '\n');
    while (lines.next()) |line| {
        var words = std.mem.tokenizeAny(u8, line, " \t\r");
        var first = true;
        while (words.next()) |word| : (first = false) {
            if (!first) out.appendAssumeCapacity(' ');
            out.appendSliceAssumeCapacity(word);
        }
        if (lines.index != null) out.appendAssumeCapacity('\n');
    }
    return out.items;
}

const least_width: f32 = 80;
const pointer_size = 8;
/// From the outside of the box to its text.
const text_left: f32 = 40;
const text_top: f32 = 12;
const text_right: f32 = 9;
const text_bottom: f32 = 13;
/// It takes from the room below the text: the box is only as much higher as the lines of the detail.
const detail_gap: f32 = 4;
const icon_inset: f32 = 9;
/// How far Chrome's layer for the bubble reaches beyond the left and the top of the box.
const shadow_room = 10;
const border_color: Color = .{ .r = 0x80, .g = 0x80, .b = 0x80 };

/// How the box is painted, apart from the colours of its background and border.
const look: page_mod.NodePaintExtra = .{
    .corner_radii = .uniformPx(4),
    .border_widths = .{ .top = 1, .right = 1, .bottom = 1, .left = 1 },
    .border_colors = .{ .top = border_color, .right = border_color, .bottom = border_color, .left = border_color },
};
const shadow: box_shadow.BoxShadow = .{ .offset_x = 4, .offset_y = 4, .blur_radius = 4, .color = .{ .r = 0, .g = 0, .b = 0, .a = 51 } };

/// The number that the paint data of the box has, after those of the nodes of the page.
fn lookOf(page: *const PageContext) NodeId {
    return @intCast(page.tree.nodes.items.len);
}

fn addLook(page: *PageContext) std.mem.Allocator.Error!void {
    if (page.node_extras.items.len != lookOf(page)) return;
    try page.shadows.ensureUnusedCapacity(page.allocator, 1);
    try page.node_extras.ensureUnusedCapacity(page.allocator, 1);
    var extra = look;
    extra.shadows = .{ .start = @intCast(page.shadows.items.len), .len = 1 };
    page.shadows.appendAssumeCapacity(shadow);
    page.node_extras.appendAssumeCapacity(extra);
}

/// Paints the notice of a page, above all the rest.
pub fn paint(page: *PageContext) LayoutError!void {
    const notice = &(page.notice orelse return);
    if (!page.tree.nodes.items[notice.control].style.visible) return;
    const bounds = layout_mod.getBoundingClientRect(&page.tree, notice.control) orelse return;
    const anchor = snapped(bounds).intersect(.{ .x = 0, .y = 0, .w = notice.viewport[0], .h = notice.viewport[1] });
    if (anchor.w <= 0 or anchor.h <= 0) return;

    const list = &page.render_list;
    const middle = anchor.x + @floor(anchor.w / 2);
    const room = roomFor(notice.viewport[0], middle) - text_left - text_right;
    if (notice.room != room) for ([_]*Text{ &notice.message, &notice.detail }) |part| {
        if (part.text.len == 0) continue;
        if (notice.room == null) part.longest = try longestOf(page, part.*);
        part.lines = try linesOf(page, part.*, room);
    };
    notice.room = room;

    const longest = @max(notice.message.longest, notice.detail.longest);
    const width = @round(text_left + @min(room, longest) + text_right);
    var box: Rect = .{ .x = middle - @floor(width / 2), .y = anchor.bottom() + pointer_size, .w = width, .h = 0 };
    box.x = @max(0, @min(box.x, notice.viewport[0] - width));
    box.h = text_top + notice.message.height() + notice.detail.height() + text_bottom;
    const is_above = notice.viewport[1] - anchor.bottom() < box.h + pointer_size;
    if (is_above) box.y = anchor.y - pointer_size - box.h;

    // Chrome fades it in as a layer of its own, which rounds the colours in another way.
    try list.push(.{ .kind = .push_layer, .isolate = true });
    try list.push(.{ .kind = .rounded_rect, .node_id = lookOf(page), .rect = box, .color = .white, .radius = 4 });
    try list.push(.{ .kind = .stroke_rect, .node_id = lookOf(page), .rect = box, .color = border_color, .stroke_width = 1, .radius = 4 });
    const point = std.math.clamp(@min(middle, anchor.x + pointer_size), box.x + 18, box.right() - 18);
    try paintPointer(list, box, point, is_above);
    const layer_start = [2]f32{ @max(0, box.x - shadow_room), @max(0, box.y - @as(f32, if (is_above) shadow_room else pointer_size)) };
    try browser_picture.paintWarning(page.allocator, list, .{ box.x + icon_inset, box.y + icon_inset }, layer_start);
    const text_y = box.y + text_top;
    const bottom = notice.viewport[1];
    try paintText(page, list, notice.message, box.x + text_left, text_y, bottom);
    try paintText(page, list, notice.detail, box.x + text_left, text_y + notice.message.height() + detail_gap, bottom);
    try list.push(.{ .kind = .pop_layer });
}

fn snapped(r: Rect) Rect {
    const x = @round(r.x);
    const y = @round(r.y);
    return .{ .x = x, .y = y, .w = @round(r.right()) - x, .h = @round(r.bottom()) - y };
}

fn longestOf(page: *PageContext, text: Text) std.mem.Allocator.Error!f32 {
    var longest: f32 = 0;
    for (try text_field.breakLines(page.text_arena.allocator(), text.text, rulerOf(page, text), null)) |line| longest = @max(longest, line.width);
    return longest;
}

/// It is at most half as wide as the viewport, and narrower where its middle is near the right edge.
fn roomFor(viewport: f32, middle: f32) f32 {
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

/// A triangle whose point touches the control, and a white one a pixel further in, which opens it to
/// the box.
fn paintPointer(list: *stacking.RenderDisplayList, box: Rect, x: f32, is_above: bool) LayoutError!void {
    const down: f32 = if (is_above) -1 else 1;
    const tip = if (is_above) box.bottom() + pointer_size - 1 else box.y - pointer_size;
    try paintTriangle(list, x, tip, down, border_color);
    try paintTriangle(list, x, tip + down, down, .white);
}

/// Each row is two pixels wider than the one before. Its outer pixels are covered by half.
fn paintTriangle(list: *stacking.RenderDisplayList, x: f32, tip: f32, down: f32, color: Color) LayoutError!void {
    var half = color;
    half.a = 128;
    for (0..pointer_size) |row| {
        const reach: f32 = @floatFromInt(row);
        const y = tip + down * reach;
        if (row > 0) try fill(list, .{ .x = x - reach, .y = y, .w = 2 * reach, .h = 1 }, color);
        try fill(list, .{ .x = x - reach - 1, .y = y, .w = 1, .h = 1 }, half);
        try fill(list, .{ .x = x + reach, .y = y, .w = 1, .h = 1 }, half);
    }
}

fn fill(list: *stacking.RenderDisplayList, rect: Rect, color: Color) LayoutError!void {
    try list.push(.{ .kind = .fill_rect, .rect = rect, .color = color });
}
