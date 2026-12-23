//! An integral, passive overflow aperture over an already used box.
//! Distinct from a BFC, scrollport, action target or containment authority.
//! Coordinates are still signed until final viewport intersection.
const std = @import("std");
const cascade = @import("cascade");
const layout = @import("layout");

pub const Geometry = struct {
    source_node: u32,
    origin: layout.Rect,
    border: layout.Insets,
    padding: layout.Insets,
};

pub const Window = struct {
    x0: i64,
    y0: i64,
    x1: i64,
    y1: i64,

    pub fn fromRect(bounds: layout.Rect) Window {
        return .{ .x0 = bounds.x, .y0 = bounds.y, .x1 = @as(i64, bounds.x) + bounds.width, .y1 = @as(i64, bounds.y) + bounds.height };
    }

    fn shrink(self: Window, insets: layout.Insets) ?Window {
        const w = Window{
            .x0 = self.x0 + insets.left,
            .y0 = self.y0 + insets.top,
            .x1 = self.x1 - insets.right,
            .y1 = self.y1 - insets.bottom,
        };
        return if (w.x1 >= w.x0 and w.y1 >= w.y0) w else null;
    }

    fn expand(w: Window, px: u32) Window {
        return .{ .x0 = w.x0 - px, .y0 = w.y0 - px, .x1 = w.x1 + px, .y1 = w.y1 + px };
    }

    pub fn intersect(a: Window, b: Window) ?Window {
        const w = Window{ .x0 = @max(a.x0, b.x0), .y0 = @max(a.y0, b.y0), .x1 = @min(a.x1, b.x1), .y1 = @min(a.y1, b.y1) };
        return if (w.x1 > w.x0 and w.y1 > w.y0) w else null;
    }

    fn rect(w: Window) ?layout.Rect {
        return .{
            .x = std.math.cast(u32, w.x0) orelse return null,
            .y = std.math.cast(u32, w.y0) orelse return null,
            .width = std.math.cast(u32, w.x1 - w.x0) orelse return null,
            .height = std.math.cast(u32, w.y1 - w.y0) orelse return null,
        };
    }
};

pub const Aperture = struct {
    source_node: u32,
    window: Window,

    /// Inputs are final used owner/leaf measurements from one immutable
    /// scene, potentially after in-flow relative motion. Only the material
    /// rect changes; parent layout width/height, child line position and
    /// hit regions must not consult the clipped paint rect.
    pub fn paintOnly(ap: Aperture, origin: u32, leaf: layout.Rect, port: Window) error{UnprovedClipOwner}!?layout.Rect {
        if (ap.source_node != origin) return error.UnprovedClipOwner;
        const effective = ap.window.intersect(port) orelse return null;
        const visible = effective.intersect(Window.fromRect(leaf)) orelse return null;
        return visible.rect() orelse return error.UnprovedClipOwner;
    }
};

pub fn resolve(geometry: Geometry, value: cascade.PassiveClipMargin) ?Aperture {
    if (geometry.source_node == 0 or geometry.origin.width == 0 or geometry.origin.height == 0) return null;
    const border_box = Window.fromRect(geometry.origin);
    const padding_box = border_box.shrink(geometry.border) orelse return null;
    const content_box = padding_box.shrink(geometry.padding) orelse return null;
    const basis = switch (value.box) {
        .border_box => border_box,
        .padding_box => padding_box,
        .content_box => content_box,
    };
    // Do not clip to viewport before adding margin. In particular a
    // small origin may gain negative space after the expansion.
    return .{ .source_node = geometry.source_node, .window = basis.expand(value.pixels) };
}

test "ordinary clip aperture derives distinct physical boxes and applies the final viewport once" {
    const subject: Geometry = .{
        .source_node = 17,
        .origin = .{ .x = 1, .y = 2, .width = 50, .height = 60 },
        .border = .{ .top = 2, .right = 4, .bottom = 3, .left = 5 },
        .padding = .{ .top = 7, .right = 8, .bottom = 1, .left = 2 },
    };
    const border = resolve(subject, .{ .box = .border_box, .pixels = 5 }).?;
    try std.testing.expectEqual(Window{ .x0 = -4, .y0 = -3, .x1 = 56, .y1 = 67 }, border.window);
    const pad = resolve(subject, .{}).?;
    try std.testing.expectEqual(Window{ .x0 = 6, .y0 = 4, .x1 = 47, .y1 = 59 }, pad.window);
    const content = resolve(subject, .{ .box = .content_box, .pixels = 5 }).?;
    try std.testing.expectEqual(Window{ .x0 = 3, .y0 = 6, .x1 = 44, .y1 = 63 }, content.window);
    const port = Window.fromRect(.{ .x = 0, .y = 0, .width = 30, .height = 40 });
    const leaf: layout.Rect = .{ .x = 2, .y = 0, .width = 38, .height = 41 };
    try std.testing.expectEqual(@as(?layout.Rect, .{ .x = 3, .y = 6, .width = 27, .height = 34 }), try content.paintOnly(17, leaf, port));
    try std.testing.expectEqual(@as(?layout.Rect, .{ .x = 2, .y = 0, .width = 28, .height = 40 }), try border.paintOnly(17, leaf, port));
    try std.testing.expectError(error.UnprovedClipOwner, content.paintOnly(18, leaf, port));
    try std.testing.expectEqual(@as(?layout.Rect, null), try content.paintOnly(17, .{ .x = 200, .y = 5, .width = 1, .height = 1 }, port));
    var inverted = subject;
    inverted.padding.left = 100;
    try std.testing.expectEqual(@as(?Aperture, null), resolve(inverted, .{}));
}
