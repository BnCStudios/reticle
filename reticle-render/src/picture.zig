//! Pictures of a part of a document, also of what the window does not show.

const std = @import("std");
const layout_mod = @import("layout");
const framebuffer = @import("framebuffer.zig");
const page_mod = @import("page.zig");
const png_encode = @import("png_encode.zig");
const raster = @import("raster.zig");

const Framebuffer = framebuffer.Framebuffer;
const PageContext = page_mod.PageContext;

/// A picture is painted in tiles, as a picture of the size of a window is the largest that can be.
const tile_size = page_mod.max_viewport_dim;

pub const Part = struct { x: i32, y: i32, width: u32, height: u32 };

pub const encodeStored = png_encode.encodeStored;
pub const max_dim = png_encode.max_png_dim;
pub const max_pixels = png_encode.max_png_pixels;

/// The pixels, four bytes each. `part` counts from the top left corner of what the window shows.
pub fn paint(allocator: std.mem.Allocator, page: *const PageContext, part: Part, background: layout_mod.Color) ![]u8 {
    if (part.width == 0 or part.height == 0 or part.width > max_dim or part.height > max_dim) return error.InvalidDimensions;
    if (@as(u64, part.width) * part.height > max_pixels) return error.InvalidDimensions;
    const row_bytes = @as(usize, part.width) * 4;
    const out = try allocator.alloc(u8, row_bytes * part.height);
    errdefer allocator.free(out);

    // A complete raster pass clears every pixel before reading it.
    if (part.width <= tile_size and part.height <= tile_size) {
        var fb: Framebuffer = .{ .allocator = allocator, .width = part.width, .height = part.height, .pixels = out };
        try raster.rasterizeFrom(page, &fb, background, .{ @floatFromInt(part.x), @floatFromInt(part.y) });
        return out;
    }

    var top: u32 = 0;
    while (top < part.height) : (top += tile_size) {
        var left: u32 = 0;
        while (left < part.width) : (left += tile_size) {
            var tile: Framebuffer = try .uninitialized(allocator, @min(tile_size, part.width - left), @min(tile_size, part.height - top));
            defer tile.deinit();
            try raster.rasterizeFrom(page, &tile, background, .{
                @floatFromInt(@as(i64, part.x) + left),
                @floatFromInt(@as(i64, part.y) + top),
            });
            const tile_bytes = @as(usize, tile.width) * 4;
            for (0..tile.height) |y| @memcpy(out[(top + y) * row_bytes + @as(usize, left) * 4 ..][0..tile_bytes], tile.pixels[y * tile_bytes ..][0..tile_bytes]);
        }
    }
    return out;
}

/// `paint` as if the window were large enough to show the whole document. `part` counts from the
/// start of the document. The layout stays as it is.
///
/// After an error the page has to be made again.
pub fn paintDocument(allocator: std.mem.Allocator, page: *PageContext, part: Part, background: layout_mod.Color) ![]u8 {
    const whole: Whole = try .show(page);
    const pixels = try paint(allocator, page, part, background);
    errdefer allocator.free(pixels);
    try whole.restore();
    return pixels;
}

/// The render list as if the window were as large as the document. After an error the page has to be
/// made again.
pub const Whole = struct {
    page: *PageContext,
    root: layout_mod.LayoutNode,

    pub fn show(page: *PageContext) !Whole {
        const root = &page.tree.nodes.items[page.tree.root];
        const self: Whole = .{ .page = page, .root = root.* };
        _ = layout_mod.scrollTo(&page.tree, page.tree.root, .{ 0, 0 });
        const geom = self.root.geom;
        root.geom.border.w = @max(geom.border.w, geom.scroll_size.w);
        root.geom.border.h = @max(geom.border.h, geom.scroll_size.h);
        root.geom.padding.w = @max(geom.padding.w, geom.scroll_size.w);
        root.geom.padding.h = @max(geom.padding.h, geom.scroll_size.h);
        try page.rebuildRenderList();
        return self;
    }

    pub fn restore(self: *const Whole) !void {
        const tree = &self.page.tree;
        tree.nodes.items[tree.root].geom = self.root.geom;
        _ = layout_mod.scrollTo(tree, tree.root, .{ self.root.scroll_x, self.root.scroll_y });
        try self.page.rebuildRenderList();
    }
};
