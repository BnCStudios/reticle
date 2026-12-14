//! Conservative source/winner qualification for an ordinary assigned Flex row.
//! The intake and layout callers still own lifecycle and actual slot binding.
const std = @import("std");
const cascade = @import("cascade");
const dom = @import("dom");

pub fn row(style: cascade.Style, outer: bool) bool {
    const wrapping = style.flex_wrap orelse .nowrap;
    const item_align = style.align_items orelse .normal;
    const justify = style.justify_content orelse .normal;
    return style.display == .flex and (style.flex_direction orelse .row) == .row and wrapping != .wrap_reverse and
        (!outer or wrapping == .nowrap) and style.align_content == null and
        (item_align == .start or item_align == .flex_start) and
        (justify == .normal or justify == .start or justify == .flex_start or justify == .left) and
        style.height == null and style.min_height == null and style.max_height == null and
        style.aspect_ratio == null and style.scale == null and style.isolation == null and
        style.mix_blend_mode == null and style.content_visibility == null and
        (style.background_clip orelse .border_box) == .border_box and
        (if (style.background_color) |fill| fill.a == 255 else true);
}

pub fn item(style: cascade.Style) bool {
    if (!row(style, false) or style.width != null or style.max_width != null or
        style.min_width == null or style.min_width.? != .px or style.min_width.?.px != 0 or
        style.flex_basis == null or style.flex_basis.? != .px or
        (style.align_self != null and style.align_self.? != .auto) or (style.order orelse 0) != 0)
        return false;
    return (style.box_sizing orelse .content_box) == .content_box;
}

pub fn leaf(style: cascade.Style) bool {
    if ((style.display orelse .block) != .block or style.width != null or style.min_width != null or style.max_width != null or
        style.height == null or style.height.? != .px or style.height.?.px == 0 or
        style.min_height != null or style.max_height != null or style.aspect_ratio != null or
        style.scale != null or style.isolation != null or style.mix_blend_mode != null or style.content_visibility != null or
        (style.background_clip orelse .border_box) != .border_box or
        (style.align_self != null and style.align_self.? != .auto) or (style.order orelse 0) != 0 or
        (style.flex_grow orelse 0) != 0 or (style.flex_shrink orelse 1) != 0)
        return false;
    if (style.background_color) |fill| if (fill.a != 255) return false;
    return switch (style.flex_basis orelse return false) {
        .px => |n| n != 0,
        .percent => |n| n != 0 and n <= 100,
        else => false,
    };
}

pub fn neutralTag(name: []const u8) bool {
    for ([_][]const u8{ "div", "main", "section", "article", "header", "footer", "nav", "aside" }) |one|
        if (std.ascii.eqlIgnoreCase(name, one)) return true;
    return false;
}

pub fn saneAttrs(element: cascade.Element) bool {
    for (element.attributes) |attr| {
        if (!std.ascii.eqlIgnoreCase(attr.name, "id") and !std.ascii.eqlIgnoreCase(attr.name, "class") and
            !std.ascii.eqlIgnoreCase(attr.name, "style")) return false;
    }
    return true;
}

fn whitespace(node: dom.Node) bool {
    return node.kind == .text and std.mem.trim(u8, node.value, " \t\r\n\x0c").len == 0;
}

pub fn closedLeaves(doc: dom.Document, owner: usize) bool {
    if (owner >= doc.nodes.len or doc.nodes[owner].kind != .element) return false;
    const parent = std.math.cast(u16, owner) orelse return false;
    var saw = false;
    for (doc.nodes[owner + 1 ..], owner + 1 ..) |node, source| {
        if (node.parent != parent) continue;
        if (whitespace(node)) continue;
        if (node.kind != .element or !neutralTag(node.value)) return false;
        const child = std.math.cast(u16, source) orelse return false;
        // Source parser preorder puts the first actual child immediately
        // after each direct leaf, if any. No nested actor enters this lane.
        if (source + 1 < doc.nodes.len and doc.nodes[source + 1].parent == child) return false;
        saw = true;
    }
    return saw;
}

// An ordinary Flex item's win on display ends its own Flex formatting.
// Inert flex-container declarations left in the cascade are irrelevant here.
pub fn blockItem(style: cascade.Style) bool {
    return (style.display orelse .block) == .block and
        style.width == null and style.height == null and style.max_width == null and
        style.min_height == null and style.max_height == null and style.min_width != null and
        style.min_width.? == .px and style.min_width.?.px == 0 and style.flex_basis != null and
        style.flex_basis.? == .px and style.flex_basis.?.px == 0 and (style.flex_grow orelse 0) > 0 and
        (style.align_self == null or style.align_self.? == .auto) and (style.order orelse 0) == 0 and
        (style.box_sizing orelse .content_box) == .content_box and passiveBlockPaint(style);
}

pub fn blockLeaf(style: cascade.Style) bool {
    if ((style.display orelse .block) != .block or style.width == null or
        style.height == null or style.height.? != .px or style.height.?.px == 0 or
        style.min_width != null or style.max_width != null or style.min_height != null or style.max_height != null or
        !passiveBlockPaint(style)) return false;
    return switch (style.width.?) {
        .px => |v| v != 0,
        .percent => |v| v != 0 and v <= 100,
        else => false,
    };
}

fn passiveBlockPaint(style: cascade.Style) bool {
    return style.aspect_ratio == null and style.scale == null and style.isolation == null and
        style.mix_blend_mode == null and style.content_visibility == null and
        (style.background_clip orelse .border_box) == .border_box and
        (if (style.background_color) |fill| fill.a == 255 else true);
}

/// Count the complete direct principal set, so a style-skipped DOM child
/// cannot silently become a different, smaller owned layout.
pub fn closedBlockLeafCount(doc: dom.Document, owner: usize, limit: usize) ?u8 {
    if (!closedLeaves(doc, owner)) return null;
    const parent = std.math.cast(u16, owner) orelse return null;
    var count: usize = 0;
    for (doc.nodes[owner + 1 ..]) |child| if (child.parent == parent and child.kind == .element) {
        if (count == limit) return null;
        count += 1;
    };
    return std.math.cast(u8, count);
}
