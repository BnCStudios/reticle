//! Passive recovered HTML witness for a single principal-box suppression.
//! Original computed styles, source parents, IDs, selectors and capacity
//! are never modified. The caller certifies the recovered document mode.
const std = @import("std");
const dom = @import("dom");
const cascade = @import("cascade");
pub const PreservedRun = @import("recovered_fragment_white_space.zig").Run;
const preserved_fragment = @import("recovered_fragment_white_space.zig");

pub const Witness = struct {
    body: u16,
    wrapper: u16,
    preserved: ?PreservedRun = null,

    pub fn owns(w: Witness, i: usize, body: ?usize) bool {
        return i == w.wrapper and body == @as(?usize, w.body);
    }

    /// Select an anonymous-body-line participant from *physical* parentage.
    /// The caller still inherits and matches selectors from the DOM parent.
    pub fn inlineBody(w: Witness, source_parent: ?u16, physical_parent: ?u16, body: ?usize, parent_has_no_box: bool) ?usize {
        if (!parent_has_no_box or source_parent != w.wrapper or physical_parent != w.body or body != @as(?usize, w.body)) return null;
        return w.body;
    }
};

fn nameIn(tag: []const u8, names: []const []const u8) bool {
    for (names) |name| if (dom.eq(tag, name)) return true;
    return false;
}

fn ordinary(attrs: []const cascade.Attribute) bool {
    for (attrs) |attr| if (!nameIn(attr.name, &.{ "class", "id", "style", "lang" })) return false;
    return true;
}

// Passive grammar only: HTML/HEAD/BODY, local STYLE and conventional
// title/meta/links in HEAD, paragraphs and one ordinary wrapper in BODY.
// A static projection must not infer an inactive action or fetch from HTML.
pub fn bind(doc: dom.Document, indexed: anytype) ?Witness {
    if (doc.nodes.len != indexed.len or doc.nodes.len == 0 or !dom.eq(doc.nodes[0].value, "html"))
        return null;
    var head: ?u16 = null;
    var body: ?u16 = null;
    var wrapper: ?u16 = null;
    var has_text = false;
    for (doc.nodes, 0..) |node, i| {
        const parent = node.parent;
        if (node.kind == .text) {
            if (dom.trim(node.value).len == 0) continue;
            const p = parent orelse return null;
            if (dom.eq(doc.nodes[p].value, "style") or dom.eq(doc.nodes[p].value, "title")) continue;
            if (wrapper != null and (p == wrapper.? or
                (dom.eq(doc.nodes[p].value, "span") and doc.nodes[p].parent == wrapper)))
            {
                has_text = true;
                continue;
            }
            if (dom.eq(doc.nodes[p].value, "p") and body != null and doc.nodes[p].parent == body) continue;
            return null;
        }
        const attrs = (indexed[i].element orelse return null).attributes;
        const tag = node.value;
        const source = std.math.cast(u16, i) orelse return null;
        if (i == 0) {
            if (parent != null or !ordinary(attrs)) return null;
        } else if (dom.eq(tag, "head")) {
            if (head != null or body != null or parent != 0 or attrs.len != 0) return null;
            head = source;
        } else if (dom.eq(tag, "body")) {
            if (body != null or head == null or parent != 0 or !ordinary(attrs)) return null;
            body = source;
        } else if (head != null and parent == head) {
            if (dom.eq(tag, "title") or dom.eq(tag, "style")) {
                if (attrs.len != 0) return null;
            } else if (dom.eq(tag, "meta")) {
                for (attrs) |attr| if (!nameIn(attr.name, &.{ "charset", "name", "content" })) return null;
            } else if (dom.eq(tag, "link")) {
                var rel = false;
                for (attrs) |attr| {
                    if (dom.eq(attr.name, "rel")) {
                        if (rel or !nameIn(attr.value, &.{ "author", "help", "match" })) return null;
                        rel = true;
                    } else if (!nameIn(attr.name, &.{ "href", "title" })) return null;
                }
                if (!rel) return null;
            } else return null;
        } else if (body != null and parent == body) {
            if (!ordinary(attrs)) return null;
            if (dom.eq(tag, "div")) {
                if (wrapper != null) return null;
                wrapper = source;
            } else if (!dom.eq(tag, "p")) return null;
        } else if (wrapper != null and parent == wrapper) {
            if (!dom.eq(tag, "span") or !ordinary(attrs)) return null;
        } else return null;
    }
    if (!has_text) return null;
    const carrier = wrapper orelse return null;
    return .{
        .body = body orelse return null,
        .wrapper = carrier,
        .preserved = preserved_fragment.bind(doc, carrier),
    };
}

fn inertInset(v: ?cascade.Offset) bool {
    const value = v orelse return true;
    return switch (value) {
        .auto => true,
        .px => |px| px == 0,
        else => false,
    };
}

/// Produce a *proof-copy* with only physically unobservable wrapper slots
/// removed. Other style is checked by the existing neutral boxless
/// predicate, and ALL original style remains available for inheritance.
pub fn carrierProofCopy(original: *const cascade.Style, normalized: *cascade.Style) bool {
    if (original.display != .contents) return false;
    switch (original.position orelse .static) {
        .static, .absolute, .fixed => {},
        .relative, .sticky => return false,
    }
    for ([_]?cascade.Offset{ original.top, original.right, original.bottom, original.left }) |value|
        if (!inertInset(value)) return false;
    if (original.background_color) |color| if (color.a != 0 and color.a != 255) return false;
    // The ordinary background shorthand computes its initial border-box
    // clip alongside solid color. A layer/image or an explicitly changed
    // attachment/clip is not part of this small no-paint proof.
    if ((original.background_clip orelse .border_box) != .border_box or
        original.background_attachment != null or original.background_image != null or
        original.background_position != null or original.background_repeat != null or
        original.background_size != null) return false;
    // CSS white-space sets both the used whitespace and a typed wrapping
    // slot. The supported used modes already carry this exact decision.
    // Ignore the duplicate on the no-principal-box proof copy only; the
    // original wrapped/nowrap value still cascades to actual descendants.
    if (original.text_wrap_mode) |wrap| {
        const represented: cascade.TextWrapMode = switch (original.white_space orelse return false) {
            .normal, .pre_line => .wrap,
            .pre => .nowrap,
            .nowrap, .pre_wrap, .break_spaces => return false,
        };
        if (represented != wrap) return false;
    }
    normalized.* = original.*;
    normalized.text_wrap_mode = null;
    normalized.position = null;
    normalized.float = null;
    normalized.top = null;
    normalized.right = null;
    normalized.bottom = null;
    normalized.left = null;
    normalized.background_color = null;
    normalized.background_clip = null;
    return true;
}

test "recovered boxless proof keeps original carrier style available for explicit inheritance" {
    const original: cascade.Style = .{
        .display = .contents,
        .position = .fixed,
        .right = .{ .px = 0 },
        .background_color = .{ .r = 221, .g = 3, .b = 17 },
        .background_clip = .border_box,
    };
    var normalized: cascade.Style = undefined;
    try std.testing.expect(carrierProofCopy(&original, &normalized));
    try std.testing.expectEqualDeep(cascade.Style{ .display = .contents }, normalized);
    try std.testing.expectEqual(cascade.Position.fixed, original.position.?);
    try std.testing.expectEqual(@as(u8, 221), original.background_color.?.r);
    var not_proved = original;
    not_proved.right = .{ .percent = 25 };
    try std.testing.expect(!carrierProofCopy(&not_proved, &normalized));
    not_proved.right = null;
    not_proved.position = .sticky;
    try std.testing.expect(!carrierProofCopy(&not_proved, &normalized));
    not_proved = original;
    not_proved.background_clip = .content_box;
    try std.testing.expect(!carrierProofCopy(&not_proved, &normalized));
    not_proved = original;
    not_proved.background_attachment = .fixed;
    try std.testing.expect(!carrierProofCopy(&not_proved, &normalized));
}

test "recovered boxless roster never enrolls controls or advisory resource URLs" {
    const Info = struct { element: ?cascade.Element = null };
    var nodes = [_]dom.Node{
        .{ .kind = .element, .parent = null, .value = "html" },
        .{ .kind = .element, .parent = 0, .value = "head" },
        .{ .kind = .element, .parent = 1, .value = "link" },
        .{ .kind = .element, .parent = 0, .value = "body" },
        .{ .kind = .element, .parent = 3, .value = "div" },
        .{ .kind = .text, .parent = 4, .value = "P" },
        .{ .kind = .element, .parent = 4, .value = "span" },
        .{ .kind = .text, .parent = 6, .value = "ASS" },
    };
    var info: [nodes.len]Info = @splat(.{});
    for (nodes, &info) |node, *row| if (node.kind == .element) {
        row.element = .{ .tag = node.value };
    };
    info[2].element.?.attributes = &.{.{ .name = "rel", .value = "match" }};
    const doc: dom.Document = .{ .nodes = &nodes };
    try std.testing.expectEqualDeep(Witness{ .body = 3, .wrapper = 4 }, bind(doc, &info).?);
    nodes[6].value = "button";
    try std.testing.expect(bind(doc, &info) == null);
    nodes[6].value = "span";
    info[2].element.?.attributes = &.{.{ .name = "rel", .value = "stylesheet" }};
    try std.testing.expect(bind(doc, &info) == null);
    info[2].element.?.attributes = &.{.{ .name = "rel", .value = "help" }};
    info[6].element.?.attributes = &.{.{ .name = "tabindex", .value = "0" }};
    try std.testing.expect(bind(doc, &info) == null);
}


test "recovered boxless physical parent proof never substitutes source ancestry" {
    const witness: Witness = .{ .body = 3, .wrapper = 5 };
    try std.testing.expectEqual(@as(?usize, 3), witness.inlineBody(5, 3, 3, true));
    try std.testing.expectEqual(@as(?usize, null), witness.inlineBody(5, 5, 3, true));
    try std.testing.expectEqual(@as(?usize, null), witness.inlineBody(3, 3, 3, true));
    try std.testing.expectEqual(@as(?usize, null), witness.inlineBody(5, 3, 3, false));
    try std.testing.expectEqual(@as(?usize, null), witness.inlineBody(5, 3, 2, true));
}

test "recovered boxless proof separates actual retained wrapping from redundant carrier state" {
    const allocator = std.testing.allocator;
    const sheet = try allocator.create(cascade.Program);
    defer allocator.destroy(sheet);
    const real = [_]struct { css: []const u8, whitespace: cascade.WhiteSpace, wrap: cascade.TextWrapMode }{
        .{ .css = "pre", .whitespace = .pre, .wrap = .nowrap },
        .{ .css = "pre-line", .whitespace = .pre_line, .wrap = .wrap },
        .{ .css = "normal", .whitespace = .normal, .wrap = .wrap },
    };
    inline for (real) |variant| {
        try cascade.parseInto("div{display:contents;white-space:" ++ variant.css ++ "}", .recovered_size_and_boxless, sheet);
        const original = try sheet.compute(.{ .tag = "div" });
        try std.testing.expectEqual(variant.whitespace, original.white_space.?);
        try std.testing.expectEqual(variant.wrap, original.text_wrap_mode.?);
        var proof: cascade.Style = undefined;
        try std.testing.expect(carrierProofCopy(&original, &proof));
        try std.testing.expectEqual(variant.whitespace, proof.white_space.?);
        try std.testing.expectEqual(variant.wrap, original.text_wrap_mode.?);
        try std.testing.expect(proof.text_wrap_mode == null);
        var inconsistent = original;
        inconsistent.text_wrap_mode = if (variant.wrap == .wrap) .nowrap else .wrap;
        try std.testing.expect(!carrierProofCopy(&inconsistent, &proof));
    }
    try cascade.parseInto("div{display:contents;white-space:pre;text-wrap-mode:wrap}", .recovered_size_and_boxless, sheet);
    const unsupported = try sheet.compute(.{ .tag = "div" });
    try std.testing.expectEqual(cascade.WhiteSpace.pre_wrap, unsupported.white_space.?);
    var proof: cascade.Style = undefined;
    try std.testing.expect(!carrierProofCopy(&unsupported, &proof));
    var detached = unsupported;
    detached.white_space = null;
    try std.testing.expect(!carrierProofCopy(&detached, &proof));
}
