const std = @import("std");
const media_mod = @import("media");
const svg_mod = @import("svg");
const html_mod = @import("html");
const layout_mod = @import("layout");
const page_mod = @import("page.zig");

const Allocator = std.mem.Allocator;
const PageContext = page_mod.PageContext;
const RenderOptions = page_mod.RenderOptions;
const RenderError = page_mod.RenderError;
const DecodedImage = page_mod.DecodedImage;
const max_svg_xml_bytes = page_mod.max_svg_xml_bytes;

pub fn loadImageFromSrc(
    page: *PageContext,
    options: RenderOptions,
    src: []const u8,
    hint_w: ?f32,
    hint_h: ?f32,
) RenderError!?DecodedImage {
    const trimmed = std.mem.trim(u8, src, " \t\r\n");
    if (trimmed.len == 0) return null;

    const opt_w = sizeHint(hint_w);
    const opt_h = sizeHint(hint_h);

    if (std.ascii.startsWithIgnoreCase(trimmed, "data:")) {
        if (page.data_images.get(trimmed)) |id| return if (id == 0) null else page.images.items[id - 1];
        if (!page.mayDecode(&options)) return null;
        const arena = page.text_arena.allocator();
        const key = try arena.dupe(u8, trimmed);
        const cached = try page.data_images.getOrPutValue(arena, key, 0);
        const image = try addRaster(page, &options, trimmed, media_mod.decodeDataUri) orelse return null;
        cached.value_ptr.* = image.id;
        return image;
    }

    // Look up in preloaded resource map.
    if (!page.mayDecode(&options)) return null;
    for (options.resources) |entry| {
        if (!std.mem.eql(u8, entry.url, trimmed)) continue;
        if (isSvg(entry.bytes)) return addSvg(page, &options, entry.bytes, opt_w, opt_h);
        return addRaster(page, &options, entry.bytes, media_mod.decodeImage);
    }
    return null;
}

/// What a `url()` in a style shows. All that name the same address share one image.
pub fn styleImage(page: *PageContext, options: *const RenderOptions, url: []const u8) RenderError!?DecodedImage {
    const arena = page.text_arena.allocator();
    const known = try page.style_images.getOrPut(arena, url);
    if (!known.found_existing) {
        errdefer page.style_images.removeByPtr(known.key_ptr);
        known.key_ptr.* = try arena.dupe(u8, url);
        const image = if (options.style_pictures) |pictures| found: {
            const picture = try pictures.find(pictures.ctx, url) orelse break :found null;
            break :found try addPicture(page, options.*, picture, null, null);
        } else try loadImageFromSrc(page, options.*, url, null, null);
        known.value_ptr.* = if (image) |shown| shown.id else 0;
    }
    return if (page.findImage(known.value_ptr.*)) |image| image.* else null;
}

/// The size that an image has where nothing else gives it one.
pub fn naturalSize(image: *const DecodedImage) layout_mod.Natural {
    return image.natural orelse .of(@floatFromInt(image.width), @floatFromInt(image.height));
}

/// Limit the whole decode, including the buffers that unpack a data URL.
/// The page allocator owns the pixels that survive it.
const DecodeMemory = struct {
    backing: Allocator,
    left: usize,

    fn allocator(self: *DecodeMemory) Allocator {
        return .{ .ptr = self, .vtable = &.{ .alloc = alloc, .free = free, .resize = Allocator.noResize, .remap = Allocator.noRemap } };
    }

    fn alloc(ctx: *anyopaque, len: usize, alignment: std.mem.Alignment, ret: usize) ?[*]u8 {
        const self: *DecodeMemory = @ptrCast(@alignCast(ctx));
        if (len > self.left) return null;
        const ptr = self.backing.rawAlloc(len, alignment, ret) orelse return null;
        self.left -= len;
        return ptr;
    }

    fn free(ctx: *anyopaque, buf: []u8, alignment: std.mem.Alignment, ret: usize) void {
        const self: *DecodeMemory = @ptrCast(@alignCast(ctx));
        self.left += buf.len;
        self.backing.rawFree(buf, alignment, ret);
    }
};

fn addRaster(page: *PageContext, options: *const RenderOptions, bytes: []const u8, comptime decode: anytype) RenderError!?DecodedImage {
    var memory: DecodeMemory = .{ .backing = page.allocator, .left = options.max_image_bytes - page.image_bytes };
    var limits: media_mod.Limits = .{};
    limits.max_pixels = @min(limits.max_pixels, memory.left / 4);
    const surf = decode(memory.allocator(), bytes, limits) catch {
        page.failed_images += 1;
        return null;
    };
    return page.addDecoded(options, surf.width, surf.height, surf.pixels);
}

/// What an `<img>` shows whose picture the caller has.
pub fn addPicture(page: *PageContext, options: RenderOptions, picture: page_mod.Picture, hint_w: ?f32, hint_h: ?f32) RenderError!?DecodedImage {
    if (page.images.items.len >= options.max_images) return null;
    return switch (picture) {
        .pixels => |p| try page.addImage(.{ .id = 0, .width = p.width, .height = p.height, .pixels = p.bytes, .is_borrowed = true }),
        .later => |p| try page.addImage(.{ .id = 0, .width = p.width, .height = p.height, .pixels = &.{}, .is_borrowed = true, .later = p.picture }),
        .svg => |text| if (!page.mayDecode(&options)) null else try addSvg(page, &options, text, sizeHint(hint_w), sizeHint(hint_h)),
    };
}

/// Whole pixels for the size of a picture, if that is a sensible one.
pub fn sizeHint(hint: ?f32) ?u32 {
    const px = hint orelse return null;
    return if (px >= 1 and px <= 4096) @intFromFloat(@round(px)) else null;
}

/// The page owns the work of loading its vector pictures. Keep that
/// allowance separate from pixel storage and delegate deferred requests
/// to the caller's loader. The context lives as long as the page.
const PageLoader = struct {
    deferred: ?page_mod.Loader,
    svg_left: u64 = (svg_mod.svg.Limits{}).max_raster_work,

    fn of(page: *PageContext) error{OutOfMemory}!*PageLoader {
        if (page.loader) |loader| {
            if (loader.load == load) return @ptrCast(@alignCast(loader.ctx));
        }
        const self = try page.text_arena.allocator().create(PageLoader);
        self.* = .{ .deferred = page.loader };
        page.loader = .{ .ctx = self, .load = load, .loadSized = loadSized };
        return self;
    }

    fn load(ctx: *anyopaque, handle: *anyopaque) error{OutOfMemory}!?page_mod.Pixels {
        const self: *const PageLoader = @ptrCast(@alignCast(ctx));
        const deferred = self.deferred orelse return null;
        return deferred.load(deferred.ctx, handle);
    }

    fn loadSized(ctx: *anyopaque, handle: *anyopaque, size: page_mod.Loader.Size) error{OutOfMemory}!?page_mod.Pixels {
        const self: *const PageLoader = @ptrCast(@alignCast(ctx));
        const deferred = self.deferred orelse return null;
        return deferred.loadFor(handle, size);
    }
};

/// Adds a picture of an SVG image for a box of this size, as far as that is known.
pub fn addSvg(page: *PageContext, options: *const RenderOptions, text: []const u8, width: ?u32, height: ?u32) RenderError!?DecodedImage {
    if (!page.mayDecode(options)) return null;
    const loader = try PageLoader.of(page);
    if (text.len > loader.svg_left) return null;
    loader.svg_left -= text.len;
    const before = page.images.items.len;
    defer if (page.images.items.len == before) {
        page.failed_images += 1;
    };
    var doc = svg_mod.svg.parseDocument(page.allocator, text, .{}) catch |err| return orNull(err);
    defer doc.deinit();
    const natural = naturalOf(&doc);
    const ratio = natural.ratio;
    // Without room for its pixels, or when it is too much work to draw, it still takes its place.
    var out: DecodedImage = .{ .id = 0, .width = 0, .height = 0, .pixels = &.{}, .natural = natural };
    // An image without a size of its own is often stretched, so it gets enough pixels for that.
    const fallback: [2]f32 = if (natural.w == null and natural.h == null) .{ 300, if (ratio) |r| 300 / r else 150 } else .{ doc.width, doc.height };
    var size: [2]f32 = fallback;
    if (width) |w| size = .{ @floatFromInt(w), if (ratio) |r| @as(f32, @floatFromInt(w)) / r else fallback[1] };
    if (height) |h| {
        size[1] = @floatFromInt(h);
        if (width == null) if (ratio) |r| {
            size[0] = size[1] * r;
        };
    }
    const w = pixels(size[0]);
    const h = pixels(size[1]);
    const bytes = @as(u64, w) * h * 4;
    if (bytes > options.max_image_bytes - page.image_bytes) return out;

    // The rasterizer returns pixels, not the unused part of a work grant.
    // Start small and charge the whole grant, including failed attempts.
    // Doubling on exhaustion bounds the number of passes over complex art.
    var limits: svg_mod.svg.Limits = .{};
    // At the default limits a quarter pays for per-image work and
    // three quarters for twelve units per output pixel.
    var grant = limits.max_raster_work / 4 / options.max_images + 3 * bytes;
    const image = while (loader.svg_left > 0) {
        limits.max_raster_work = @min(grant, loader.svg_left);
        loader.svg_left -= limits.max_raster_work;
        break svg_mod.raster.render(page.allocator, &doc, w, h, limits) catch |err| switch (err) {
            error.RenderWorkLimitExceeded => {
                grant *= 2;
                continue;
            },
            error.OutOfMemory => return error.OutOfMemory,
            else => return out,
        };
    } else return out;
    if (try page.addDecoded(options, image.width, image.height, image.pixels)) |added| {
        out.id = added.id;
        page.images.items[added.id - 1].natural = natural;
    }
    return out;
}

fn naturalOf(doc: *const svg_mod.svg.Document) layout_mod.Natural {
    const ratio: ?f32 = if (doc.view_box) |vb| vb.width / vb.height else if (doc.natural_width) |w| (if (doc.natural_height) |h| w / h else null) else null;
    return .{ .w = doc.natural_width, .h = doc.natural_height, .ratio = ratio };
}

fn pixels(size: f32) u32 {
    return @max(1, @min(2048, std.math.lossyCast(u32, @ceil(size))));
}

fn orNull(err: anyerror) RenderError!?DecodedImage {
    return if (err == error.OutOfMemory) error.OutOfMemory else null;
}

pub fn isSvg(bytes: []const u8) bool {
    const text = std.mem.trimStart(u8, bytes, "\xef\xbb\xbf \t\r\n");
    return for ([_][]const u8{ "<svg", "<?xml", "<!--", "<!DOCTYPE svg" }) |start| {
        if (std.ascii.startsWithIgnoreCase(text, start)) break true;
    } else false;
}

/// The size of an SVG image where nothing else gives it one, or null when it is none. What it does
/// not say comes from its ratio, or else from the 300 by 150 that it has to fit (CSS Images 3, 5.3).
pub fn svgSize(allocator: std.mem.Allocator, text: []const u8) error{OutOfMemory}!?[2]u32 {
    var doc = svg_mod.svg.parseDocument(allocator, text, .{}) catch |err| return if (err == error.OutOfMemory) error.OutOfMemory else null;
    defer doc.deinit();
    const natural = naturalOf(&doc);
    const ratio = natural.ratio orelse return .{ whole(natural.w orelse 300), whole(natural.h orelse 150) };
    const w = natural.w orelse if (natural.h) |h| h * ratio else @min(300, 150 * ratio);
    return .{ whole(w), whole(natural.h orelse w / ratio) };
}

fn whole(size: f32) u32 {
    return @max(1, std.math.lossyCast(u32, @ceil(size)));
}

pub fn serializeDomToXml(
    allocator: std.mem.Allocator,
    doc: *const html_mod.Document,
    options: *const RenderOptions,
    id: html_mod.tree.NodeId,
    out: *std.ArrayList(u8),
    depth: usize,
) RenderError!void {
    if (depth > 64 or out.items.len >= max_svg_xml_bytes) return;
    const n = doc.get(id);
    if (n.kind == .text) {
        try appendEscapedXml(allocator, out, n.text);
        return;
    }
    if (n.kind != .element) return;

    try out.append(allocator, '<');
    try out.appendSlice(allocator, n.tag);
    for (n.attrs) |attr| {
        if (options.style_override) |name| if (std.mem.eql(u8, attr.name, name)) continue;
        try out.append(allocator, ' ');
        // Restore camelCase SVG attributes if HTML5 lowercased them.
        if (std.mem.eql(u8, attr.name, "viewbox")) {
            try out.appendSlice(allocator, "viewBox");
        } else if (std.mem.eql(u8, attr.name, "preserveaspectratio")) {
            try out.appendSlice(allocator, "preserveAspectRatio");
        } else if (std.mem.eql(u8, attr.name, "gradientunits")) {
            try out.appendSlice(allocator, "gradientUnits");
        } else if (std.mem.eql(u8, attr.name, "spreadmethod")) {
            try out.appendSlice(allocator, "spreadMethod");
        } else if (std.mem.eql(u8, attr.name, "gradienttransform")) {
            try out.appendSlice(allocator, "gradientTransform");
        } else if (std.mem.eql(u8, attr.name, "clippathunits")) {
            try out.appendSlice(allocator, "clipPathUnits");
        } else {
            try out.appendSlice(allocator, attr.name);
        }
        try out.appendSlice(allocator, "=\"");
        try appendEscapedXml(allocator, out, if (std.mem.eql(u8, attr.name, "style")) options.styleOf(doc, id).? else attr.value);
        try out.append(allocator, '"');
    }
    if (n.first_child == html_mod.tree.none) {
        try out.appendSlice(allocator, "/>");
        return;
    }
    try out.append(allocator, '>');
    var child = n.first_child;
    while (child != html_mod.tree.none) {
        try serializeDomToXml(allocator, doc, options, child, out, depth + 1);
        child = doc.get(child).next_sibling;
    }
    try out.appendSlice(allocator, "</");
    try out.appendSlice(allocator, n.tag);
    try out.append(allocator, '>');
}

fn appendEscapedXml(allocator: std.mem.Allocator, out: *std.ArrayList(u8), text: []const u8) RenderError!void {
    for (text) |c| {
        if (out.items.len >= max_svg_xml_bytes) return;
        switch (c) {
            '&' => try out.appendSlice(allocator, "&amp;"),
            '<' => try out.appendSlice(allocator, "&lt;"),
            '>' => try out.appendSlice(allocator, "&gt;"),
            '"' => try out.appendSlice(allocator, "&quot;"),
            else => try out.append(allocator, c),
        }
    }
}
