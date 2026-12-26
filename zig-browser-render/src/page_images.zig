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

    const opt_w: ?u32 = if (hint_w) |w| if (w >= 1 and w <= 4096) @intFromFloat(@round(w)) else null else null;
    const opt_h: ?u32 = if (hint_h) |h| if (h >= 1 and h <= 4096) @intFromFloat(@round(h)) else null else null;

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
        const bytes = std.mem.trimStart(u8, entry.bytes, " \t\r\n");
        if (std.mem.startsWith(u8, bytes, "<svg") or std.mem.startsWith(u8, bytes, "<?xml")) {
            const svg_img_opt = svg_mod.renderSvg(page.allocator, entry.bytes, opt_w, opt_h, .{}) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                else => null,
            };
            if (svg_img_opt) |svg_img| {
                const next_id: u32 = @intCast(page.images.items.len + 1);
                errdefer page.allocator.free(svg_img.pixels);
                const rec = DecodedImage{
                    .id = next_id,
                    .width = svg_img.width,
                    .height = svg_img.height,
                    .pixels = svg_img.pixels,
                };
                try page.images.append(page.allocator, rec);
                return rec;
            }
        } else {
            const surf_opt = media_mod.decodeImage(page.allocator, entry.bytes, .{}) catch |err| switch (err) {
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
        }
        break;
    }
    return null;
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
