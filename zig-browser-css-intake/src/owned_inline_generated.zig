//! Source-owned inline generated graphic pair. This publishes glyph-input
//! fragments, never DOM nodes, action IDs, line breaks, styles, or paint.
const std = @import("std");
const dom = @import("dom");
const css = @import("cascade");

pub const Tag = enum { before, authored, after };
pub const Fragment = struct {
    origin: u16,
    part: union(Tag) { before: u8, authored: struct { node: u16, bytes: []const u8 }, after: u8 },
};
const p = 64;
pub const Placed = struct { piece: Fragment, x64: u32, width64: u32 };
pub const Run = struct {
    pieces: [3]Fragment,

    // The existing line owner must prove the exact advance of each graphic
    // and authored fragment at its actual prefix. We never assume that CSS
    // text/inlines share a rounding group or duplicate text into the DOM.
    pub fn heldLine(self: Run, first64: u32, max_inline64: u32, advances: [3]u32) ![3]Placed {
        if (max_inline64 > 32768 * p or first64 >= max_inline64) return error.UnprovedLine;
        var result: [3]Placed = undefined;
        var x = first64;
        for (self.pieces, advances, &result) |piece, w, *r| {
            if (w == 0 or w > max_inline64 - x) return error.UnprovedLine;
            r.* = .{ .piece = piece, .x64 = x, .width64 = w };
            x += w;
        }
        return result;
    }
};

fn inheritedOnly(origin: css.Style, generated: css.Style) bool {
    // Sparse cascade stores inherited foreground/font-size outside the
    // pseudo's authored Style. The actual used font size is checked by
    // graphic(); different explicit paint is held for another cohort.
    if (generated.color != null and !std.meta.eql(generated.color, origin.color)) return false;
    // The generated selector participates in a universal reset. Check
    // neutral used edges one by one; never strip nonzero paint/geometry.
    inline for (.{ "top", "right", "bottom", "left" }) |side| {
        if (@field(generated, "padding_" ++ side)) |edge| if (edge != .px or edge.px != 0) return false;
        if (!css.MarginLength.isZero(@field(generated, "margin_" ++ side))) return false;
    }
    if (generated.borders) |b| {
        for (b.edges) |edge| if (edge.width != 0) return false;
        if (b.css_computed_widths) |ws| for (ws) |w| if (w != 0) return false;
    }
    const passive: css.Style = .{
        .borders = generated.borders,
        .padding_top = generated.padding_top,
        .padding_right = generated.padding_right,
        .padding_bottom = generated.padding_bottom,
        .padding_left = generated.padding_left,
        .margin_top = generated.margin_top,
        .margin_right = generated.margin_right,
        .margin_bottom = generated.margin_bottom,
        .margin_left = generated.margin_left,
        .box_sizing = generated.box_sizing,
        .tab_size = generated.tab_size, // Runs contain no tabs.
        .display = generated.display,
        .content = generated.content,
        .font_family = origin.font_family,
        .font_size = generated.font_size,
        .font_weight = origin.font_weight,
        .font_variant_ligatures = origin.font_variant_ligatures,
        .font_variant_numeric = origin.font_variant_numeric,
        .font_feature_settings = origin.font_feature_settings,
        .font_variation_settings = origin.font_variation_settings,
        .line_height = origin.line_height,
        .white_space = origin.white_space,
        .color = generated.color,
        .color_scheme = origin.color_scheme,
        .direction = origin.direction,
        .text_align = origin.text_align,
        .text_transform = origin.text_transform,
        .letter_spacing = origin.letter_spacing,
    };
    return std.meta.eql(passive, generated);
}

fn graphic(origin: css.Computed, fragment: css.Computed) !u8 {
    const style = fragment.style;
    if ((style.display orelse .inline_box) != .inline_box or fragment.font_px != origin.font_px or
        !inheritedOnly(origin.style, style))
        return error.UnprovedGeneratedStyle;
    return (style.content orelse return error.UnprovedGeneratedStyle).graphic() orelse error.UnprovedGeneratedContent;
}

pub fn collect(doc: dom.Document, parent: u16, owner: u16, origin: css.Computed, before: css.Computed, after: css.Computed) !Run {
    const text_idx = std.math.add(u16, owner, 1) catch return error.UnprovedGeneratedOwner;
    if (parent >= owner or text_idx >= doc.nodes.len) return error.UnprovedGeneratedOwner;
    const node = doc.nodes[owner];
    const child = doc.nodes[text_idx];
    if (node.kind != .element or !dom.eq(node.value, "code") or node.parent != parent or
        doc.nodes[parent].kind != .element or !dom.eq(doc.nodes[parent].value, "p") or
        child.parent != owner or child.kind != .text or child.value.len == 0 or child.value.len > 64 or
        (doc.nodes.len > @as(usize, text_idx) + 1 and doc.nodes[@as(usize, text_idx) + 1].parent == owner))
        return error.UnprovedGeneratedOwner;
    if ((origin.style.display orelse .inline_box) != .inline_box or
        (origin.style.white_space orelse .normal) != .normal or
        (origin.style.direction orelse .ltr) != .ltr or
        (origin.style.text_transform orelse .none) != .none or
        child.value[0] == ' ' or child.value[child.value.len - 1] == ' ')
        return error.UnprovedGeneratedStyle;
    var last_space = false;
    for (child.value) |c| {
        if (c < ' ' or c > '~' or (c == ' ' and last_space)) return error.UnprovedGeneratedContent;
        last_space = c == ' ';
    }
    return .{ .pieces = .{
        .{ .origin = owner, .part = .{ .before = try graphic(origin, before) } },
        .{ .origin = owner, .part = .{ .authored = .{ .node = text_idx, .bytes = child.value } } },
        .{ .origin = owner, .part = .{ .after = try graphic(origin, after) } },
    } };
}

test "before/after are one origin's typed fragments, not fabricated DOM children" {
    const a = std.testing.allocator;
    const doc = try dom.parse(a, "<p>alpha <code>ome ga</code> delta</p>", .{});
    defer doc.deinit(a);
    const css_program = try css.parse("p code::before{content:'[';display:inline}p code::after{content:']';display:inline}");
    const origin = try css_program.computeResolved(.{ .tag = "code" }, &.{.{ .tag = "p" }}, null, .{}, a);
    var arena: std.heap.ArenaAllocator = .init(a);
    defer arena.deinit();
    const storage = arena.allocator();
    const before = try css_program.computeGeneratedWithScratch(.before, .{ .tag = "code" }, &.{.{ .tag = "p" }}, origin, storage, a);
    const after = try css_program.computeGeneratedWithScratch(.after, .{ .tag = "code" }, &.{.{ .tag = "p" }}, origin, storage, a);
    const got = try collect(doc, 0, 2, origin, before, after);
    try std.testing.expectEqual(@as(u8, '['), got.pieces[0].part.before);
    try std.testing.expectEqual(@as(u8, ']'), got.pieces[2].part.after);
    try std.testing.expectEqualStrings("ome ga", got.pieces[1].part.authored.bytes);
    try std.testing.expectEqual(@as(u16, 3), got.pieces[1].part.authored.node);
    const pieces = try got.heldLine(5, 192, .{ 10, 110, 10 });
    try std.testing.expectEqual(@as(u32, 125), pieces[2].x64);
    try std.testing.expectError(error.UnprovedLine, got.heldLine(5, 130, .{ 10, 110, 10 }));
    try std.testing.expectError(error.UnprovedGeneratedOwner, collect(doc, 1, 2, origin, before, after));
    var changed = before;
    changed.style.font_weight = 900;
    try std.testing.expectError(error.UnprovedGeneratedStyle, collect(doc, 0, 2, origin, changed, after));
}
