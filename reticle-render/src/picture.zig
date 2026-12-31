//! Pictures of a part of a document, also of what the window does not show.

const std = @import("std");
const layout_mod = @import("layout");
const framebuffer = @import("framebuffer.zig");
const page_mod = @import("page.zig");
const Placement = @import("paint_image.zig").Placement;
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

pub const Request = struct { handle: *anyopaque, size: page_mod.Loader.Size };

/// Two distinct deferred images whose pixels the next viewport paint will
/// request. Only predict visibility for a single tile and simple clips.
/// Transforms and opacity groups stay on the ordinary demand path.
pub fn visiblePair(page: *const PageContext, part: Part, min_pixels: usize) ?[2]Request {
    if (page.images.items.len < 2 or part.x != 0 or part.y != 0 or part.width > tile_size or part.height > tile_size) return null;
    const Clip = @import("clip_state.zig").IntClip;
    const snap = @import("paint_fill.zig").snapToPixels;
    var clips: [raster.max_clip_depth]Clip = undefined;
    clips[0] = .full(part.width, part.height);
    var depth: usize = 1;
    var first: ?Request = null;
    for (page.render_list.commands.items) |cmd| switch (cmd.kind) {
        .push_layer, .push_transform => return null,
        .push_clip => {
            if (depth == clips.len) return null;
            clips[depth] = clips[depth - 1].intersect(.fromRect(snap(cmd.rect)));
            depth += 1;
        },
        .pop_clip => if (depth > 1) {
            depth -= 1;
        },
        .draw_image => {
            const box = snap(cmd.rect);
            if (box.w <= 0 or box.h <= 0 or clips[depth - 1].intersect(.fromRect(box)).isEmpty()) continue;
            const image = page.findImage(cmd.image_id) orelse continue;
            const later = image.later orelse continue;
            if (@as(usize, image.width) *| image.height < min_pixels) continue;
            // Warm exactly the first draw of each picture. A repeated
            // handle at another scale will request its own pixels later.
            if (first != null and first.?.handle == later.handle) continue;
            const placement = Placement.of(image, box, page.nodeExtra(cmd.node_id));
            if (placement.content.w <= 1e-4 or placement.content.h <= 1e-4) continue;
            const next: Request = .{ .handle = later.handle, .size = placement.size(image, .identity) };
            if (first) |one| return .{ one, next };
            first = next;
        },
        else => {},
    };
    return null;
}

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
