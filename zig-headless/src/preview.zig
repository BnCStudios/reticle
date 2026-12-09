//! Intentionally tiny ASCII-only article preview. This is not CSS layout.
const std = @import("std");
const burin = @import("burin");
const dom = @import("dom");
const Instance = burin.instance.Instance;

const width: u16 = 800;
const height: u16 = 600;
const padding: u16 = 24;
const advance_y: u16 = 26;
const glyphs_max: u16 = 2048;

pub fn write(allocator: std.mem.Allocator, doc: dom.Document, writer: *std.Io.Writer) !void {
    var instances: std.ArrayList(Instance) = .empty;
    defer instances.deinit(allocator);
    var x: u16 = padding;
    var y: u16 = padding;
    var pending_space = false;
    for (doc.nodes, 0..) |node, id| {
        if (hidden(doc, node.parent)) continue;
        if (node.kind == .element) {
            if (isBlock(node.value)) {
                if (x > padding) {
                    y += advance_y;
                    x = padding;
                }
                pending_space = false;
            }
            continue;
        }
        for (node.value) |byte| {
            if (std.ascii.isWhitespace(byte)) {
                pending_space = x > padding;
                continue;
            }
            // An explicit refusal avoids silently corrupting non-ASCII copy.
            if (byte < 0x20 or byte > 0x7e or byte == '&') return error.UnsupportedPreviewText;
            if (pending_space and x > padding) x += 9;
            pending_space = false;
            if (x + 14 >= width - padding) {
                y += advance_y;
                x = padding;
            }
            if (y + advance_y > height - padding or instances.items.len >= glyphs_max) return error.PreviewLimit;
            const inst: Instance = .{
                .kind = @backingInt(burin.instance.Kind.glyph),
                .flags = Instance.packGlyphCodepoint(byte),
                .rect = .{ @floatFromInt(x), @floatFromInt(y), 14, 20 },
                .fill_rgba = .{ 0.12, 0.15, 0.20, 1.0 },
                .node_id = @intCast(id),
                .z_order = @intCast(instances.items.len),
            };
            inst.assertValid();
            try instances.append(allocator, inst);
            x += 14;
        }
    }
    try burin.svg_export.writeSvg(writer, width, height, .{ 1, 1, 1, 1 }, instances.items);
}

fn hidden(doc: dom.Document, start: ?u16) bool {
    var next = start;
    while (next) |idx| {
        const node = doc.nodes[idx];
        for ([_][]const u8{ "head", "title", "style", "script", "template", "noscript" }) |name| {
            if (dom.eq(name, node.value)) return true;
        }
        next = node.parent;
    }
    return false;
}

fn isBlock(name: []const u8) bool {
    for ([_][]const u8{ "h1", "h2", "h3", "h4", "h5", "h6", "div", "p", "li", "br", "pre", "section", "article", "ul", "ol" }) |tag| {
        if (dom.eq(name, tag)) return true;
    }
    return false;
}
