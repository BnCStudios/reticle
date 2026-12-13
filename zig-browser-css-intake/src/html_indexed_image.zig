//! Literal IMG bridge for the existing authenticated indexed-PNG observer.
const std = @import("std");
const cascade = @import("cascade");
const layout = @import("layout");
const indexed = cascade.StaticBackground.IndexedPng;

// Share the existing bounded RGBA emitter's pixel ceiling, not its
// caller's CSS Grid semantics. No new PNG profile or resampler.
const max_tile_pixels = 4096;
pub const Image = indexed.Image;

pub noinline fn stage(allocator: std.mem.Allocator, bytes: []const u8) !*const Image {
    const pixels = try indexed.decode(bytes, allocator);
    errdefer pixels.free(allocator);
    if (pixels.pixels.len == 0 or pixels.pixels.len > max_tile_pixels)
        return error.UnprovedIndexedHtmlImage;
    const value = try allocator.create(Image);
    value.* = pixels;
    return value;
}

pub fn unscaledRect(box: layout.Box, options: layout.Options, image: *const Image) !layout.Rect {
    const rect = box.rect;
    const vertical = box.precise orelse layout.VerticalGeometry.fromRect(rect);
    const unit = layout.subpixels_per_px;
    if (options.scroll_y != 0 or box.actionable or box.continuations != null or
        box.line_count != 0 or box.visible_text_overflow or box.visible_precise != null or
        box.visible == null or !std.meta.eql(box.visible.?, rect) or
        rect.width != image.width or rect.height != image.height or
        @as(u64, rect.x) + rect.width > options.width or @as(u64, rect.y) + rect.height > options.height or
        vertical.y_64 != rect.y * unit or vertical.height_64 != rect.height * unit)
        return error.UnprovedIndexedHtmlImage;
    if (box.horizontal) |horizontal| {
        if (horizontal.x_px64 != rect.x * unit or horizontal.width_px64 != rect.width * unit or
            horizontal.content_px64 != horizontal.width_px64)
            return error.UnprovedIndexedHtmlImage;
    }
    return rect;
}

test "literal indexed image retains its actual integral visible owner rectangle" {
    var pixels: [6]indexed.Rgba = @splat(.{ 92, 18, 180, 255 });
    const image: Image = .{ .width = 3, .height = 2, .pixels = &pixels };
    const rect: layout.Rect = .{ .x = 6, .y = 4, .width = 3, .height = 2 };
    const box: layout.Box = .{
        .id = 9,
        .rect = rect,
        .visible = rect,
        .first_line = 0,
        .line_count = 0,
        .actionable = false,
        .horizontal = .{ .x_px64 = 6 * 64, .width_px64 = 3 * 64, .content_px64 = 3 * 64 },
    };
    const options: layout.Options = .{ .width = 80, .height = 52 };
    try std.testing.expectEqualDeep(rect, try unscaledRect(box, options, &image));
}
