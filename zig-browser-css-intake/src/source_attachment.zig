//! Geometry handoff for already-proven passive native source paint.
//! Does not admit source CSS, reserve a flow slot, create an action,
//! establish stacking order, or substitute for a component paint proof.
const std = @import("std");
const dom = @import("dom");
const layout = @import("layout");

const unit = layout.subpixels_per_px;
pub const Error = error{ AttachmentSourceMismatch, AttachmentUsedSizeMismatch, AttachmentOutsidePaintScope };

pub const Rect64 = struct {
    x: u32,
    y: u32,
    width: u32,
    height: u32,

    fn contains(outer: Rect64, inner: Rect64) bool {
        return inner.x >= outer.x and inner.y >= outer.y and
            @as(u64, inner.x) + inner.width <= @as(u64, outer.x) + outer.width and
            @as(u64, inner.y) + inner.height <= @as(u64, outer.y) + outer.height;
    }

    fn translate(rect: Rect64, origin: Rect64) Error!Rect64 {
        return .{
            .x = std.math.add(u32, origin.x, rect.x) catch return error.AttachmentOutsidePaintScope,
            .y = std.math.add(u32, origin.y, rect.y) catch return error.AttachmentOutsidePaintScope,
            .width = rect.width,
            .height = rect.height,
        };
    }
};

pub fn stableSource(actual_source: u32, box: layout.Box, expected: u32) bool {
    return expected != 0 and actual_source == expected and box.id == expected and box.continuations == null;
}

pub fn usedRect(box: layout.Box) Error!Rect64 {
    const h: layout.HorizontalGeometry = box.horizontal orelse .{
        .x_px64 = std.math.mul(u32, box.rect.x, unit) catch return error.AttachmentOutsidePaintScope,
        .width_px64 = std.math.mul(u32, box.rect.width, unit) catch return error.AttachmentOutsidePaintScope,
        .content_px64 = 0,
    };
    const v: layout.VerticalGeometry = box.precise orelse .{
        .y_64 = std.math.mul(u32, box.rect.y, unit) catch return error.AttachmentOutsidePaintScope,
        .height_64 = std.math.mul(u32, box.rect.height, unit) catch return error.AttachmentOutsidePaintScope,
    };
    return .{ .x = h.x_px64, .y = v.y_64, .width = h.width_px64, .height = v.height_64 };
}

pub const Anchor = struct {
    owner: u32,
    parent: u32,
    used: Rect64,
};

/// Match a separately measured owner with the actual normal-flow box and
/// exact DOM edge. This does not allow callers to replace the flowed size.
pub fn bind(doc: dom.Document, owner: u32, parent: u32, actual_source: u32, actual: layout.Box, inline_64: u32, block_64: u32) Error!Anchor {
    if (!stableSource(actual_source, actual, owner) or actual.actionable or owner > doc.nodes.len or parent == 0 or parent >= owner or
        doc.nodes[owner - 1].kind != .element or doc.nodes[parent - 1].kind != .element or
        doc.nodes[owner - 1].parent != @as(u16, @intCast(parent - 1))) return error.AttachmentSourceMismatch;
    const used = try usedRect(actual);
    if (inline_64 == 0 or block_64 == 0 or used.width != inline_64 or used.height != block_64)
        return error.AttachmentUsedSizeMismatch;
    return .{ .owner = owner, .parent = parent, .used = used };
}

pub const Member = struct {
    source: u32,
    parent: u32,
    used: Rect64,
};

/// Seal the original source relation for one already admitted descendant.
pub fn member(doc: dom.Document, anchor: Anchor, source: u32, parent: u32, local: Rect64) Error!Member {
    if (source <= anchor.owner or source > doc.nodes.len or parent < anchor.owner or parent >= source or
        doc.nodes[source - 1].kind != .element or doc.nodes[parent - 1].kind != .element or
        doc.nodes[source - 1].parent != @as(u16, @intCast(parent - 1))) return error.AttachmentSourceMismatch;
    var ancestor: u32 = parent;
    while (ancestor > anchor.owner) {
        const p = @as(u32, doc.nodes[ancestor - 1].parent orelse return error.AttachmentSourceMismatch) + 1;
        if (p >= ancestor) return error.AttachmentSourceMismatch;
        ancestor = p;
    }
    if (ancestor != anchor.owner) return error.AttachmentSourceMismatch;
    const used = try local.translate(anchor.used);
    if (!anchor.used.contains(used)) return error.AttachmentOutsidePaintScope;
    return .{ .source = source, .parent = parent, .used = used };
}

/// Project using exactly the existing passive box clipping convention.
/// A partially clipped line/independent clip needs its own material lane.
pub fn passiveBox(placed: Member, line_base: usize, view: layout.Options) Error!layout.Box {
    const x = placed.used.x;
    const y = placed.used.y;
    const w = placed.used.width;
    const h = placed.used.height;
    if (@as(u64, x) + w + unit > std.math.maxInt(u32) or @as(u64, y) + h + unit > std.math.maxInt(u32) or
        (@as(u64, view.scroll_y) + view.height) * unit > std.math.maxInt(u32)) return error.AttachmentOutsidePaintScope;
    const horizontal: layout.HorizontalGeometry = .{ .x_px64 = x, .width_px64 = w, .content_px64 = w };
    const vertical: layout.VerticalGeometry = .{ .y_64 = y, .height_64 = h };
    const rect = horizontal.project(vertical);
    const visible = layout.clipVertical(rect, vertical.optional(), view.height, view.scroll_y) orelse return error.AttachmentOutsidePaintScope;
    return .{
        .id = placed.source,
        .rect = rect,
        .visible = visible.rect,
        .visible_precise = visible.precise,
        .precise = vertical.optional(),
        .horizontal = horizontal,
        .first_line = line_base,
        .line_count = 0,
        .actionable = false,
    };
}

test "binding uses exact source edge and unrounded committed slot" {
    const alloc = std.testing.allocator;
    const html = "<main><div><span></span></div><p></p></main>";
    const doc = try dom.parse(alloc, html, .{});
    defer doc.deinit(alloc);
    const box: layout.Box = .{
        .id = 2,
        .rect = .{ .x = 5, .y = 10, .width = 60, .height = 30 },
        .visible = null,
        .first_line = 0,
        .line_count = 0,
        .actionable = false,
        .horizontal = .{ .x_px64 = 5 * 64 + 32, .width_px64 = 60 * 64 + 12, .content_px64 = 59 * 64 },
        .precise = .{ .y_64 = 10 * 64 + 16, .height_64 = 30 * 64 + 48 },
    };
    const anchor = try bind(doc, 2, 1, 2, box, 60 * 64 + 12, 30 * 64 + 48);
    try std.testing.expectError(error.AttachmentUsedSizeMismatch, bind(doc, 2, 1, 2, box, 60 * 64, 30 * 64));
    try std.testing.expectError(error.AttachmentSourceMismatch, bind(doc, 2, 1, 3, box, 60 * 64 + 12, 30 * 64 + 48));
    const local: Rect64 = .{ .x = 8 * 64, .y = 5 * 64, .width = 30 * 64, .height = 10 * 64 };
    const placed = try member(doc, anchor, 3, 2, local);
    try std.testing.expectEqual(@as(u32, 13 * 64 + 32), placed.used.x);
    try std.testing.expectError(error.AttachmentSourceMismatch, member(doc, anchor, 4, 2, local));
    try std.testing.expectError(error.AttachmentOutsidePaintScope, member(doc, anchor, 3, 2, .{ .x = 60 * 64, .y = 0, .width = 64, .height = 64 }));
    const clipped = try passiveBox(placed, 4, .{ .width = 100, .height = 20, .scroll_y = 20 });
    try std.testing.expectEqual(@as(u32, 3), clipped.id);
    try std.testing.expectEqual(@as(usize, 4), clipped.first_line);
    try std.testing.expectEqual(@as(u32, 0), clipped.visible.?.y);
    try std.testing.expectEqual(@as(u32, 5 * 64 + 16), clipped.visible_precise.?.height_64);
    try std.testing.expect(!clipped.actionable);
}

const cascade = @import("cascade");
const fonts = @import("browser_font_contract");

pub const Line = struct {
    label: []const u8,
    glyphs: []const fonts.PositionedAsciiGlyph,
    foreground: cascade.Color,
    /// Local physical metrics, relative to this member's own border box.
    font: layout.LineFont,
};

pub const Leaf = struct {
    local: Rect64,
    source: u32,
    parent: u32,
    background: ?cascade.Color = null,
    line: ?Line = null,
};

pub const Projected = struct {
    box: layout.Box,
    line: ?layout.Line = null,
    origin_64: u32 = 0,
};

/// Position one exact pre-shaped passive run. A separate paint authority
/// owns rounded/nested clipping and complex runs; never approximate either.
pub fn project(doc: dom.Document, anchor: Anchor, leaf: Leaf, first_line: usize, view: layout.Options) Error!Projected {
    const placed = try member(doc, anchor, leaf.source, leaf.parent, leaf.local);
    var out: Projected = .{ .box = try passiveBox(placed, first_line, view) };
    if (leaf.background) |bg| if (bg.a != 255) return error.AttachmentOutsidePaintScope;
    if (leaf.line) |text| {
        if (text.label.len == 0 or text.glyphs.len != text.label.len or !std.math.isFinite(text.font.font_px) or
            text.font.font_px <= 0 or text.font.font_px > 256 or text.font.face_id == 0 or text.font.line_height_64 == 0 or
            text.font.advance_64 == 0 or text.font.justification_64 != 0 or text.font.justification_slots != 0)
            return error.AttachmentOutsidePaintScope;
        const run: Rect64 = .{
            .x = text.font.x_64,
            .y = text.font.top_64,
            .width = text.font.advance_64,
            .height = text.font.line_height_64,
        };
        if (!(@as(Rect64, .{ .x = 0, .y = 0, .width = placed.used.width, .height = placed.used.height })).contains(run) or
            text.font.baseline_64 < text.font.top_64 or text.font.baseline_64 > @as(i64, text.font.top_64) + text.font.line_height_64)
            return error.AttachmentOutsidePaintScope;
        var glyph_sum: u64 = 0;
        for (text.label, text.glyphs) |ch, glyph| {
            if (ch < ' ' or ch >= 127 or glyph.draw_pen_65536 / 1024 > text.font.advance_64)
                return error.AttachmentOutsidePaintScope;
            glyph_sum += glyph.layout_advance_64;
        }
        if (glyph_sum != run.width) return error.AttachmentUsedSizeMismatch;
        const absolute = try run.translate(placed.used);
        const viewport: Rect64 = .{ .x = 0, .y = view.scroll_y * unit, .width = std.math.mul(u32, view.width, unit) catch return error.AttachmentOutsidePaintScope, .height = view.height * unit };
        if (!viewport.contains(absolute)) return error.AttachmentOutsidePaintScope;
        var font = text.font;
        font.x_64 = absolute.x;
        font.top_64 = absolute.y;
        font.baseline_64 += placed.used.y;
        out.origin_64 = absolute.x;
        out.line = .{
            .node_id = leaf.source,
            .byte_start = 0,
            .byte_end = text.label.len,
            .rect = .{ .x = absolute.x / unit, .y = absolute.y / unit, .width = layout.ceilPx(absolute.x % unit + absolute.width), .height = layout.ceilPx(absolute.height) },
            .font = font,
        };
        out.box.line_count = 1;
    }
    return out;
}

test "native line translates pens without inventing fit or clip" {
    const alloc = std.testing.allocator;
    const doc = try dom.parse(alloc, "<main><div><span>Ab</span></div></main>", .{});
    defer doc.deinit(alloc);
    const anchor: Anchor = .{ .owner = 2, .parent = 1, .used = .{ .x = 64, .y = 128, .width = 30 * 64, .height = 20 * 64 } };
    const clip: layout.Options = .{ .width = 80, .height = 100 };
    var leaf: Leaf = .{
        .source = 3,
        .parent = 2,
        .local = .{ .x = 128, .y = 64, .width = 24 * 64, .height = 16 * 64 },
        .line = .{
            .label = "Ab",
            .glyphs = &.{
                .{ .layout_advance_64 = 5 * 64, .draw_pen_65536 = 0 },
                .{ .layout_advance_64 = 5 * 64, .draw_pen_65536 = 5 * 65536 + 31, .substitute_glyph = 44 },
            },
            .foreground = .{ .r = 1, .g = 2, .b = 3 },
            .font = .{ .face_id = 8, .font_px = 16, .baseline_64 = 9 * 64, .top_64 = 64, .x_64 = 32, .advance_64 = 640, .line_height_64 = 12 * 64 },
        },
    };
    const projected = try project(doc, anchor, leaf, 3, clip);
    try std.testing.expectEqual(@as(u32, 3), projected.line.?.node_id);
    try std.testing.expectEqual(@as(u32, 224), projected.origin_64);
    try std.testing.expectEqual(@as(u32, 256), projected.line.?.font.?.top_64);
    try std.testing.expectEqual(@as(i64, 768), projected.line.?.font.?.baseline_64);
    var clipped = clip;
    clipped.scroll_y = 5;
    try std.testing.expectError(error.AttachmentOutsidePaintScope, project(doc, anchor, leaf, 3, clipped));
    leaf.line.?.font.advance_64 -= 1;
    try std.testing.expectError(error.AttachmentUsedSizeMismatch, project(doc, anchor, leaf, 3, clip));
}
