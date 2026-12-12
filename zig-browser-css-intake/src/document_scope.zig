//! Live static document projection for a bounded, already-validated source tree.
//! Retains host nodes but excludes template fragment rows before selector or
//! resource traversal. No stylesheet, layout or frame receipt dependency.
const std = @import("std");
const dom = @import("dom");
const cascade = @import("cascade");
const source_attributes = @import("source_attributes.zig");
const isAny = @import("intake_tokens.zig").isAny;

fn passiveScopeAttributes(source: []const u8, node: dom.Node) bool {
    var attributes: [32]cascade.Attribute = undefined;
    var decoded: [512]u8 = undefined;
    var buffer: source_attributes.AttributeBuffer = .{ .storage = &attributes, .decoded = &decoded };
    _ = source_attributes.opening(source, node.value, &buffer) catch return false;
    for (attributes[0..buffer.used]) |attr| {
        if (isAny(attr.name, &.{ "id", "class" }) or std.ascii.startsWithIgnoreCase(attr.name, "data-")) continue;
        return false;
    }
    return true;
}

pub fn isDescendant(doc: dom.Document, index: usize, ancestor: usize) bool {
    var parent = doc.nodes[index].parent;
    while (parent) |p| : (parent = doc.nodes[p].parent) {
        if (p == ancestor) return true;
        if (p < ancestor) return false;
    }
    return false;
}

/// Limited static HTML scope admission. Retain hosts in the live selector
/// tree, but never hand ordinary template contents to the cascade, resource
/// loader, layout, or action planner. The strict source tree and its original
/// byte slices have already been validated. Other insertion modes and
/// declarative shadow or browsing contexts are not covered by this proof.
pub fn isolate(allocator: std.mem.Allocator, source: []const u8, doc: dom.Document, admit_body_fallback: bool) !?dom.Document {
    var needs_projection = false;
    for (doc.nodes) |node| {
        if (node.kind == .element and isAny(node.value, &.{ "noscript", "template", "iframe", "object", "embed" })) {
            needs_projection = true;
            break;
        }
    }
    if (!needs_projection) return null;

    const remap = try allocator.alloc(?u16, doc.nodes.len);
    @memset(remap, null);
    defer allocator.free(remap);
    var kept: std.ArrayList(dom.Node) = .empty;
    errdefer kept.deinit(allocator);
    var ordinary_template: ?usize = null;
    var empty_head_noscript: ?usize = null;
    var passive_body_noscript: ?usize = null;
    for (doc.nodes, 0..) |node, i| {
        if (ordinary_template) |ancestor| {
            if (isDescendant(doc, i, ancestor)) {
                // These bounded fragment nodes cannot create a document,
                // stylesheet scope, scripting state, or active resource.
                if (node.kind == .element and !isAny(node.value, &.{
                    "div",    "span",           "p",   "details", "summary", "details-dialog",
                    "button", "clipboard-copy", "svg", "path",
                })) return error.DocumentScopeUnproven;
                continue;
            }
            ordinary_template = null;
        }
        if (empty_head_noscript) |ancestor| {
            if (isDescendant(doc, i, ancestor)) {
                if (node.kind != .text or dom.trim(node.value).len != 0) return error.DocumentScopeUnproven;
                // Head noscript's allowed whitespace is part of its real DOM,
                // not template content. Preserve it for selector semantics.
            } else empty_head_noscript = null;
        }
        if (passive_body_noscript) |ancestor| {
            if (isDescendant(doc, i, ancestor)) {
                if (node.kind == .element) {
                    if (isAny(node.value, &.{ "img", "source", "picture", "iframe", "embed", "object", "video", "audio", "link", "script", "style" }))
                        return error.NoscriptFallbackResourceUnproven;
                    const parent = node.parent orelse return error.NoscriptFallbackMarkupUnproven;
                    const parent_tag = doc.nodes[parent].value;
                    const permitted_shape = if (isAny(node.value, &.{ "div", "p" }))
                        isAny(parent_tag, &.{ "noscript", "div" })
                    else if (isAny(node.value, &.{ "span", "b", "strong" }))
                        isAny(parent_tag, &.{ "p", "span", "b", "strong" })
                    else
                        false;
                    // A balanced source tree is not sufficient to prove
                    // HTML tree construction across illegal flow/phrasing
                    // mixtures, e.g. p>div would close the paragraph.
                    if (!permitted_shape or !passiveScopeAttributes(source, node))
                        return error.NoscriptFallbackMarkupUnproven;
                }
            } else passive_body_noscript = null;
        }
        if (node.kind == .element and isAny(node.value, &.{ "iframe", "object", "embed" }))
            return error.DocumentScopeUnproven;
        if (node.kind == .element and isAny(node.value, &.{ "template", "noscript" })) {
            // No shadowroot*, event, URL, or style attributes on scope hosts.
            if (!passiveScopeAttributes(source, node)) return error.DocumentScopeUnproven;
            const parent = node.parent orelse return error.DocumentScopeUnproven;
            const host = doc.nodes[parent];
            const in_head = dom.eq(host.value, "head");
            if (dom.eq(node.value, "noscript")) {
                if (in_head) {
                    empty_head_noscript = i;
                } else {
                    if (!admit_body_fallback) return error.DocumentScopeUnproven;
                    passive_body_noscript = i;
                }
            } else {
                ordinary_template = i;
            }
            // Keep this separate from table, select, foreign, and legacy
            // special insertion modes, where parentage can differ.
            var ancestor: ?u16 = parent;
            var found_scope = false;
            while (ancestor) |at| : (ancestor = doc.nodes[at].parent) {
                const entry = doc.nodes[at];
                if (isAny(entry.value, &.{ "head", "body" })) {
                    const html = entry.parent orelse return error.DocumentScopeUnproven;
                    if (!dom.eq(doc.nodes[html].value, "html") or doc.nodes[html].parent != null)
                        return error.DocumentScopeUnproven;
                    found_scope = true;
                    break;
                }
                if (!isAny(entry.value, &.{
                    "div", "main", "header", "footer", "article", "section", "aside", "nav",
                }) and (std.mem.indexOfScalar(u8, entry.value, '-') == null or std.mem.indexOfScalar(u8, entry.value, ':') != null))
                    return error.DocumentScopeUnproven;
            }
            if (!found_scope) return error.DocumentScopeUnproven;
        }
        var live = node;
        live.parent = if (node.parent) |parent| remap[parent] else null;
        if (node.parent != null and live.parent == null) return error.DocumentScopeUnproven;
        remap[i] = @intCast(kept.items.len);
        try kept.append(allocator, live);
    }
    return .{ .nodes = try kept.toOwnedSlice(allocator) };
}

test "template hosts survive while inert descendants become unreachable" {
    const source = "<html><head></head><body><div><template id=t><span>Shadow</span></template><p>Real</p></div></body></html>";
    const alloc = std.testing.allocator;
    const doc = try dom.parse(alloc, source, .{});
    defer doc.deinit(alloc);
    const live = (try isolate(alloc, source, doc, false)).?;
    defer live.deinit(alloc);
    try std.testing.expectEqual(@as(usize, 7), live.nodes.len);
    try std.testing.expectEqualStrings("template", live.nodes[4].value);
    try std.testing.expectEqualStrings("p", live.nodes[5].value);
    try std.testing.expectEqual(live.nodes[4].parent, live.nodes[5].parent);
    try std.testing.expectEqualStrings("Real", live.nodes[6].value);
}

test "body noscript refusal distinguishes unproved markup from a resource" {
    const format = "<html><head></head><body><noscript>{s}</noscript></body></html>";
    const alloc = std.testing.allocator;
    var scratch: [128]u8 = undefined;
    for ([_][]const u8{ "<img src='/offline'>", "<p onclick='x'>Text</p>", "<p><strong>Text</strong></p>" }, 0..) |fragment, i| {
        const source = try std.fmt.bufPrint(&scratch, format, .{fragment});
        const doc = try dom.parse(alloc, source, .{});
        defer doc.deinit(alloc);
        try std.testing.expectError(error.DocumentScopeUnproven, isolate(alloc, source, doc, false));
        switch (i) {
            0 => try std.testing.expectError(error.NoscriptFallbackResourceUnproven, isolate(alloc, source, doc, true)),
            1 => try std.testing.expectError(error.NoscriptFallbackMarkupUnproven, isolate(alloc, source, doc, true)),
            else => {
                const live = (try isolate(alloc, source, doc, true)).?;
                defer live.deinit(alloc);
                try std.testing.expectEqual(doc.nodes.len, live.nodes.len);
            },
        }
    }
}
