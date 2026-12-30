const std = @import("std");
const media_mod = @import("media");
const svg_mod = @import("svg");
const html_mod = @import("html");
const layout_mod = @import("layout");
const page_mod = @import("page.zig");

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
    if (!page.mayDecode(&options)) return null;

    const trimmed = std.mem.trim(u8, src, " \t\r\n");
    if (trimmed.len == 0) return null;

    const opt_w = sizeHint(hint_w);
    const opt_h = sizeHint(hint_h);

    if (std.ascii.startsWithIgnoreCase(trimmed, "data:")) {
        // Support data:image/svg+xml and data:image/png|jpeg|... via svg_mod / media_mod.
        const surf_opt = media_mod.decodeDataUri(page.allocator, trimmed, .{}) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => null,
        };
        const surf = surf_opt orelse return null;
        return try page.addDecoded(&options, surf.width, surf.height, surf.pixels);
    }

    // Look up in preloaded resource map.
    for (options.resources) |entry| {
        if (!std.mem.eql(u8, entry.url, trimmed)) continue;
        if (isSvg(entry.bytes)) return addSvg(page, &options, entry.bytes, opt_w, opt_h);
        const surf = media_mod.decodeImage(page.allocator, entry.bytes, .{}) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return null,
        };
        return try page.addDecoded(&options, surf.width, surf.height, surf.pixels);
    }
    return null;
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

/// Adds a picture of an SVG image for a box of this size, as far as that is known.
pub fn addSvg(page: *PageContext, options: *const RenderOptions, text: []const u8, width: ?u32, height: ?u32) RenderError!?DecodedImage {
    var doc = svg_mod.svg.parseDocument(page.allocator, text, .{}) catch |err| return orNull(err);
    defer doc.deinit();
    const natural = naturalOf(&doc);
    const ratio = natural.ratio;
    // Without room for its pixels, or when it is too much work to draw, it still takes its place.
    var out: DecodedImage = .{ .id = 0, .width = 0, .height = 0, .pixels = &.{}, .natural = natural };
    if (!page.mayDecode(options)) return out;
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

    // Reserve one page's work in two parts. Small icons get a share per
    // image for paths and attributes, large drawings a share per pixel.
    // Both counters belong to the page and include unsuccessful renders.
    var limits: svg_mod.svg.Limits = .{};
    const half = limits.max_raster_work / 2;
    limits.max_raster_work = half / options.max_images + half * bytes / options.max_image_bytes;
    // When the first share runs out, borrow from the unused byte budget.
    // Charge every attempt, including the one that just ran out of work.
    // Doubling the next reservation keeps the number of retries bounded.
    const image = while (true) {
        break svg_mod.raster.render(page.allocator, &doc, w, h, limits) catch |err| {
            if (err == error.OutOfMemory) return error.OutOfMemory;
            if (err == error.RenderWorkLimitExceeded) {
                const next = @max(1, limits.max_raster_work * 2);
                const cost = (@as(u128, next) * options.max_image_bytes + half - 1) / half;
                if (cost <= options.max_image_bytes - page.image_bytes - bytes) {
                    page.image_bytes += @intCast(cost);
                    limits.max_raster_work = next;
                    continue;
                }
            }
            page.image_bytes += @intCast(bytes);
            _ = try page.addImage(.{ .id = 0, .width = 0, .height = 0, .pixels = &.{}, .is_borrowed = true });
            return out;
        };
    };
    if (try page.addDecoded(options, image.width, image.height, image.pixels)) |added| out.id = added.id;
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
