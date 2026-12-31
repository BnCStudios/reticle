//! Where things are in the window, in its pixels, in units of the screen and in pixels of CSS. Pure.
//!
//! The scale of the screen and the zoom of a page both make its CSS pixels larger. The page is laid out
//! for fewer of them and painted larger, so text stays sharp and media queries see what fits.
const std = @import("std");
const keys = @import("keys.zig");

/// Tabs and the bar under them, in units of the screen.
pub const bar_height = 78;
/// What finds text, over the page at its right end.
pub const finder_width = 400;
pub const finder_height = 44;
/// Of the scroll bar over the page.
pub const thumb_width = 12;
pub const min_thumb = 28;

pub const Size = struct { width: u32, height: u32 };
pub const Box = struct {
    x: u32,
    y: u32,
    width: u32,
    height: u32,

    pub fn holds(self: Box, at: keys.Point) bool {
        return at.x >= self.x and at.y >= self.y and at.x < self.x + self.width and at.y < self.y + self.height;
    }
};

pub const View = struct {
    size: Size,
    /// Pixels of the window per unit of the screen.
    scale: f32 = 1,
    /// The largest page, in pixels.
    max: u32,

    fn pixels(self: View, count: u32) u32 {
        return @intFromFloat(@round(@as(f32, @floatFromInt(count)) * self.scale));
    }

    /// At least one row is left for the page.
    pub fn bar(self: View) Box {
        return .{ .x = 0, .y = 0, .width = @min(self.size.width, self.max), .height = @min(self.pixels(bar_height), self.size.height -| 1, self.max) };
    }

    pub fn page(self: View) Box {
        const top = self.bar().height;
        return .{ .x = 0, .y = top, .width = @min(self.size.width, self.max), .height = @min(self.size.height - top, self.max) };
    }

    pub fn finder(self: View) Box {
        const page_box = self.page();
        const width = @min(self.pixels(finder_width), page_box.width);
        return .{ .x = page_box.width - width, .y = page_box.y, .width = width, .height = @min(self.pixels(finder_height), page_box.height) };
    }

    /// Pixels per CSS pixel of a page.
    pub fn factor(self: View, zoom: f32) f32 {
        return self.scale * zoom;
    }

    /// What CSS thinks the size of a box is. The last pixel may stick out.
    pub fn layoutSize(self: View, box: Box, zoom: f32) Size {
        return .{ .width = self.units(box.width, zoom), .height = self.units(box.height, zoom) };
    }

    fn units(self: View, count: u32, zoom: f32) u32 {
        const exact = @as(f32, @floatFromInt(count)) / self.factor(zoom);
        return std.math.clamp(@as(u32, @intFromFloat(@ceil(exact - 0.01))), 1, self.max);
    }

    /// A point of the window as a place in the page.
    pub fn toPage(self: View, at: keys.Point, zoom: f32) keys.Point {
        return into(at, self.page(), self.factor(zoom));
    }

    pub fn toBar(self: View, at: keys.Point) keys.Point {
        return into(at, .{ .x = 0, .y = 0, .width = 0, .height = 0 }, self.scale);
    }

    fn into(at: keys.Point, box: Box, by: f32) keys.Point {
        return .{ .x = divided(at.x - @as(i32, @intCast(box.x)), by), .y = divided(at.y - @as(i32, @intCast(box.y)), by) };
    }

    fn divided(distance: i32, by: f32) i32 {
        return @intFromFloat(@floor(@as(f32, @floatFromInt(distance)) / by));
    }

    /// The part of the scroll bar that moves, for a page of `whole` CSS pixels of which `shown` are to be
    /// seen from `from` on. Null when all of it is there.
    pub fn thumb(self: View, whole: f32, shown: f32, from: f32) ?Box {
        if (shown <= 0 or whole <= shown + 0.5) return null;
        const box = self.page();
        const width = @min(self.pixels(thumb_width), box.width);
        const room: f32 = @floatFromInt(box.height);
        const height = std.math.clamp(room * shown / whole, @min(@as(f32, @floatFromInt(self.pixels(min_thumb))), room), room);
        const top = (room - height) * std.math.clamp(from / (whole - shown), 0, 1);
        return .{ .x = box.x + box.width - width, .y = box.y + @as(u32, @intFromFloat(top)), .width = width, .height = @max(1, @as(u32, @intFromFloat(height))) };
    }

    /// How many CSS pixels the page scrolls when the thumb is dragged `by` pixels.
    pub fn dragged(self: View, whole: f32, shown: f32, by: i32) f32 {
        const part = self.thumb(whole, shown, 0) orelse return 0;
        const free: f32 = @floatFromInt(self.page().height - part.height);
        return if (free <= 0) 0 else @as(f32, @floatFromInt(by)) * (whole - shown) / free;
    }
};

/// The steps that Chrome has.
const zooms = [_]f32{ 0.25, 0.33, 0.5, 0.67, 0.75, 0.8, 0.9, 1, 1.1, 1.25, 1.5, 1.75, 2, 2.5, 3, 4, 5 };
pub const min_zoom = zooms[0];
pub const max_zoom = zooms[zooms.len - 1];

/// The next larger or smaller zoom, as far as there is one.
pub fn zoomed(zoom: f32, is_in: bool) f32 {
    if (is_in) {
        for (zooms) |step| if (step > zoom + 0.001) return step;
        return max_zoom;
    }
    var i = zooms.len;
    while (i > 0) : (i -= 1) if (zooms[i - 1] < zoom - 0.001) return zooms[i - 1];
    return min_zoom;
}
