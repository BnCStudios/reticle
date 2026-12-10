//! Measured static author-painted controls in one inline-flex row.
//! This module doesn't invent text widths: each supplied width belongs to a
//! verified glyph run. Incoming rectangles are border boxes at 1/64 CSS px.
const std = @import("std");
pub const unit: u32 = 64;
pub const max_buttons: usize = 8;
const max_axis_64 = 4096 * unit;
pub const Corner = struct { x_64: u32 = 0, y_64: u32 = 0 };
pub const Radii = [4]Corner; // TL, TR, BR, BL in CSS physical order.
pub const Insets = struct { top: u32, right: u32, bottom: u32, left: u32 };
pub const Button = struct {
    label_width_64: u32,
    line_height_64: u32,
    /// Ink baseline relative to the top of the used line, from the font host.
    label_baseline_64: u32,
    padding: Insets,
    /// Existing proof binds an identical solid opaque 1x CSS border on all sides.
    border_px: u32,
    margin_left_px: i32,
    radii: Radii,
};
pub const Box = struct {
    x_64: u32,
    y_64: u32,
    width_64: u32,
    height_64: u32,
    label_x_64: u32,
    label_top_64: u32,
    label_baseline_64: u32,
};
pub const Row = struct {
    width_64: u32,
    height_64: u32,
    buttons: [max_buttons]Box,
    len: u8,
    pub fn items(self: *const Row) []const Box {
        return self.buttons[0..self.len];
    }
    /// CSS paint order is DOM order for equal auto-z positioned siblings.
    /// Never give the shared border pixel to a lower painted item.
    pub fn hit(self: *const Row, x_64: u32, y_64: u32) ?usize {
        for (0..self.len) |i| {
            const at = self.len - 1 - i;
            const child = self.buttons[at];
            if (x_64 >= child.x_64 and x_64 < child.x_64 + child.width_64 and
                y_64 >= child.y_64 and y_64 < child.y_64 + child.height_64) return at;
        }
        return null;
    }
};

fn square(c: Corner) bool {
    return c.x_64 == 0 and c.y_64 == 0;
}
pub fn measure(children: []const Button) !Row {
    if (children.len < 2 or children.len > max_buttons) return error.UnsupportedControlGroup;
    var measured: Row = .{ .width_64 = 0, .height_64 = 0, .buttons = undefined, .len = @intCast(children.len) };
    const seam = children[0].border_px;
    if (seam == 0 or seam > 4) return error.UnsupportedControlGroup;
    for (children, 0..) |child, i| {
        if (child.border_px != seam or child.label_width_64 == 0 or child.label_width_64 > max_axis_64 or
            child.line_height_64 == 0 or child.line_height_64 > max_axis_64 or child.label_baseline_64 > child.line_height_64 or
            (i > 0 and (!square(child.radii[0]) or !square(child.radii[3]))) or
            (i + 1 < children.len and (!square(child.radii[1]) or !square(child.radii[2]))))
            return error.UnsupportedControlGroup;
        const p = child.padding;
        if (p.top > 32 or p.right > 32 or p.bottom > 32 or p.left > 32) return error.UnsupportedControlGroup;
        const height = child.line_height_64 + (p.top + p.bottom + 2 * seam) * unit;
        const width = child.label_width_64 + (p.left + p.right + 2 * seam) * unit;
        if (width > max_axis_64 or height > max_axis_64 or (i != 0 and height != measured.height_64))
            return error.UnsupportedControlGroup;
        const overlap = if (i == 0) @as(u32, 0) else seam;
        if (child.margin_left_px != -@as(i32, @intCast(overlap))) return error.UnsupportedControlGroup;
        const x = measured.width_64 - overlap * unit;
        const top = (p.top + seam) * unit;
        if (x > max_axis_64 or width > max_axis_64 - x) return error.UnsupportedControlGroup;
        measured.buttons[i] = .{
            .x_64 = x,
            .y_64 = 0,
            .width_64 = width,
            .height_64 = height,
            .label_x_64 = x + (p.left + seam) * unit,
            .label_top_64 = top,
            .label_baseline_64 = top + child.label_baseline_64,
        };
        measured.width_64 = x + width;
        measured.height_64 = height;
    }
    return measured;
}

fn authored(adv: u32, left: i32, i: usize) Button {
    const radius: Corner = .{ .x_64 = 4 * unit, .y_64 = 4 * unit };
    return .{
        .label_width_64 = adv,
        .line_height_64 = 21 * unit,
        .label_baseline_64 = 15 * unit,
        .border_px = 1,
        .padding = .{ .left = 8, .right = 8, .top = 4, .bottom = 4 },
        .margin_left_px = left,
        .radii = if (i == 0) .{ radius, .{}, .{}, radius } else .{ .{}, radius, radius, .{} },
    };
}
test "physical shared border, spacing and last-painted hit use exact trusted advances" {
    const row = try measure(&.{ authored(2406, 0, 0), authored(2759, -1, 1) });
    try std.testing.expectEqual(@as(u32, 7405), row.width_64);
    try std.testing.expectEqual(@as(u32, 1984), row.height_64);
    try std.testing.expectEqual(@as(u32, 3494), row.items()[1].x_64);
    try std.testing.expectEqual(@as(u32, 4070), row.items()[1].label_x_64);
    try std.testing.expectEqual(@as(?usize, 0), row.hit(3493, 100));
    try std.testing.expectEqual(@as(?usize, 1), row.hit(3494, 100));
}
test "alignment, negative overlap, and inner rounding remain separate conditions" {
    const left = authored(2200, 0, 0);
    var right = authored(4000, -2, 1);
    try std.testing.expectError(error.UnsupportedControlGroup, measure(&.{ left, right }));
    right.margin_left_px = -1;
    right.radii[0] = .{ .x_64 = 128 };
    try std.testing.expectError(error.UnsupportedControlGroup, measure(&.{ left, right }));
    right.radii[0] = .{};
    right.line_height_64 += 1;
    try std.testing.expectError(error.UnsupportedControlGroup, measure(&.{ left, right }));
}
