const std = @import("std");
const media_mod = @import("media");
const svg_mod = @import("svg");
const html_mod = @import("html");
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
    if (page.images.items.len >= options.max_images) return null;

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
        if (surf_opt) |surf| {
            const next_id: u32 = @intCast(page.images.items.len + 1);
            errdefer page.allocator.free(surf.pixels);
            const rec = DecodedImage{
                .id = next_id,
                .width = surf.width,
                .height = surf.height,
                .pixels = surf.pixels,
            };
            try page.images.append(page.allocator, rec);
            return rec;
        }
        return null;
    }

    // Look up in preloaded resource map.
    for (options.resources) |entry| {
        if (!std.mem.eql(u8, entry.url, trimmed)) continue;
        if (isSvg(entry.bytes)) return addSvg(page, entry.bytes, opt_w, opt_h);
        const surf = media_mod.decodeImage(page.allocator, entry.bytes, .{}) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return null,
        };
        errdefer page.allocator.free(surf.pixels);
        return try add(page, .{ .id = 0, .width = surf.width, .height = surf.height, .pixels = surf.pixels });
    }
    return null;
}

/// What an `<img>` shows whose picture the caller has.
pub fn addPicture(page: *PageContext, options: RenderOptions, picture: page_mod.Picture, hint_w: ?f32, hint_h: ?f32) RenderError!?DecodedImage {
    if (page.images.items.len >= options.max_images) return null;
    return switch (picture) {
        .pixels => |p| try add(page, .{ .id = 0, .width = p.width, .height = p.height, .pixels = p.bytes, .is_borrowed = true }),
        .svg => |text| try addSvg(page, text, sizeHint(hint_w), sizeHint(hint_h)),
    };
}

fn sizeHint(hint: ?f32) ?u32 {
    const px = hint orelse return null;
    return if (px >= 1 and px <= 4096) @intFromFloat(@round(px)) else null;
}

fn add(page: *PageContext, image: DecodedImage) RenderError!DecodedImage {
    var own = image;
    own.id = @intCast(page.images.items.len + 1);
    try page.images.append(page.allocator, own);
    return own;
}

fn addSvg(page: *PageContext, text: []const u8, width: ?u32, height: ?u32) RenderError!?DecodedImage {
    const image = svg_mod.renderSvg(page.allocator, text, width, height, .{}) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return null,
    };
    errdefer page.allocator.free(image.pixels);
    return try add(page, .{ .id = 0, .width = image.width, .height = image.height, .pixels = image.pixels });
}

pub fn isSvg(bytes: []const u8) bool {
    const text = std.mem.trimStart(u8, bytes, "\xef\xbb\xbf \t\r\n");
    return for ([_][]const u8{ "<svg", "<?xml", "<!--", "<!DOCTYPE svg" }) |start| {
        if (std.ascii.startsWithIgnoreCase(text, start)) break true;
    } else false;
}

/// The size that an SVG image says it has, or null when it is none.
pub fn svgSize(allocator: std.mem.Allocator, text: []const u8) error{OutOfMemory}!?[2]u32 {
    const image = svg_mod.renderSvg(allocator, text, null, null, .{}) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return null,
    };
    defer allocator.free(image.pixels);
    return .{ image.width, image.height };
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
