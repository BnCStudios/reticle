//! Elements whose content is not made of boxes: what they say of their size (HTML, 15.4).

const std = @import("std");
const css_mod = @import("css");
const html_mod = @import("html");
const layout_mod = @import("layout");
const svg_mod = @import("svg");

const Length = layout_mod.Length;
const Natural = layout_mod.Natural;

const Kind = enum { canvas, video, iframe, embed };

const kinds = std.StaticStringMap(Kind).initComptime(.{
    .{ "canvas", Kind.canvas },
    .{ "video", Kind.video },
    .{ "iframe", Kind.iframe },
    .{ "embed", Kind.embed },
});

/// The size that the content of `id` comes with, or null if boxes are made of its children.
pub fn naturalSize(doc: *const html_mod.Document, id: html_mod.tree.NodeId) ?Natural {
    return switch (kinds.get(doc.get(id).htmlTag()) orelse return null) {
        .canvas => .of(side(doc.getAttr(id, "width"), 300), side(doc.getAttr(id, "height"), 150)),
        .video, .iframe, .embed => .{},
    };
}

/// Whether `id` is an `<embed>` that says nothing of what it embeds, which has no box.
pub fn isEmptyEmbed(doc: *const html_mod.Document, id: html_mod.tree.NodeId) bool {
    return kinds.get(doc.get(id).htmlTag()) == .embed and !doc.hasAttr(id, "src") and !doc.hasAttr(id, "type");
}

/// Gives the style the sizes of the `width` and `height` attributes, which `computed` overrides.
pub fn applySizeAttributes(style: *layout_mod.LayoutStyle, computed: *const css_mod.ComputedStyle, doc: *const html_mod.Document, id: html_mod.tree.NodeId) void {
    const kind = kinds.get(doc.get(id).htmlTag());
    // Those of a canvas say how many pixels it has.
    if (kind == .canvas) return;
    const w = dimension(doc.getAttr(id, "width"));
    const h = dimension(doc.getAttr(id, "height"));
    if (computed.get("width") == null) style.width = w orelse .auto;
    if (computed.get("height") == null) style.height = h orelse .auto;
    if (kind != .video or style.aspect_ratio != null) return;
    const both: [2]Length = .{ w orelse return, h orelse return };
    if (both[0] != .px or both[1] != .px or both[0].px == 0 or both[1].px == 0) return;
    style.aspect_ratio = both[0].px / both[1].px;
    style.prefers_natural_ratio = true;
}

/// The `width` or `height` attribute of an `<svg>`, which is a length of CSS.
pub fn svgLength(raw: ?[]const u8, font_size: f32) ?Length {
    const s = std.mem.trim(u8, raw orelse return null, " \t\n\r\x0c");
    const Unit = struct { []const u8, f32 };
    for ([_]Unit{ .{ "rem", 16 }, .{ "em", font_size }, .{ "ex", font_size / 2 }, .{ "%", 0 } }) |unit| {
        if (!std.ascii.endsWithIgnoreCase(s, unit[0])) continue;
        const v = std.fmt.parseFloat(f32, s[0 .. s.len - unit[0].len]) catch return null;
        if (!std.math.isFinite(v) or v < 0) return null;
        return if (unit[0][0] == '%') .{ .pct = v } else .{ .px = v * unit[1] };
    }
    const v = svg_mod.svg.parseLength(s) orelse return null;
    return if (std.math.isFinite(v) and v >= 0) .{ .px = v } else null;
}

/// The rules for parsing dimension values.
pub fn dimension(raw: ?[]const u8) ?Length {
    const s = std.mem.trimStart(u8, raw orelse return null, " \t\n\r\x0c");
    var end: usize = 0;
    while (end < s.len and std.ascii.isDigit(s[end])) end += 1;
    if (end == 0) return null;
    if (end + 1 < s.len and s[end] == '.' and std.ascii.isDigit(s[end + 1])) {
        end += 1;
        while (end < s.len and std.ascii.isDigit(s[end])) end += 1;
    }
    const v = std.fmt.parseFloat(f32, s[0..end]) catch return null;
    if (!std.math.isFinite(v)) return null;
    return if (end < s.len and s[end] == '%') .{ .pct = v } else .{ .px = v };
}

/// The rules for parsing non-negative integers.
fn side(raw: ?[]const u8, default: f32) f32 {
    const s = std.mem.trimStart(u8, raw orelse return default, " \t\n\r\x0c");
    const digits = if (s.len > 0 and s[0] == '+') s[1..] else s;
    var end: usize = 0;
    while (end < digits.len and std.ascii.isDigit(digits[end])) end += 1;
    const v = std.fmt.parseInt(u31, digits[0..end], 10) catch return default;
    return @floatFromInt(v);
}
