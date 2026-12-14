//! Census for the immutable recovered HTML block clip lane. There is no
//! action, focus, selector-state, resource, font, or capture credential.
//! The caller still certifies original CSS and actual used paint separately.
const std = @import("std");
const dom = @import("dom");
const TreeAttrs = @import("source_attributes.zig").TreeAttrs;

pub const Census = struct {
    body: u16,
    source: [3]u32 = @splat(0),
    count: usize = 0,

    pub fn contains(self: Census, source: u32) bool {
        for (self.source[0..self.count]) |id| if (id == source) return true;
        return false;
    }
};

fn allowed(tag: []const u8, set: []const []const u8) bool {
    for (set) |value| if (dom.eq(tag, value)) return true;
    return false;
}

fn attributeOnly(attrs: []const @import("cascade").Attribute, names: []const []const u8) bool {
    for (attrs) |attr| if (!allowed(attr.name, names)) return false;
    return true;
}

/// The existing recovered host is responsible for standard HTML mode,
/// raw stylesheet provenance, namespace and external resource checks.
/// Count every visible candidate from its connected source parent, not
/// from emitted boxes that could have dropped a child or wrapper.
pub fn scan(doc: dom.Document, attrs: []const TreeAttrs) ?Census {
    if (doc.nodes.len == 0 or doc.nodes.len != attrs.len) return null;
    var found: ?Census = null;
    var head: ?u16 = null;
    var styles: usize = 0;
    for (doc.nodes, attrs, 0..) |node, props, i| {
        const parent = node.parent;
        if (props.hidden_override != null or (if (parent) |p| p >= i else i != 0)) return null;
        if (node.kind == .text) {
            if (props.attributes.len != 0) return null;
            if (dom.trim(node.value).len == 0) continue;
            const container = parent orelse return null;
            const owner = doc.nodes[container];
            if (owner.parent != head or head == null or !allowed(owner.value, &.{ "style", "title" })) return null;
            continue;
        }
        const tag = node.value;
        if (i == 0) {
            if (!dom.eq(tag, "html") or !attributeOnly(props.attributes, &.{ "class", "id", "lang" })) return null;
        } else if (dom.eq(tag, "head")) {
            if (parent != 0 or head != null or props.attributes.len != 0) return null;
            head = std.math.cast(u16, i) orelse return null;
        } else if (dom.eq(tag, "body")) {
            if (parent != 0 or found != null or !attributeOnly(props.attributes, &.{ "class", "id" })) return null;
            found = .{ .body = std.math.cast(u16, i) orelse return null };
        } else if (parent != null and parent == head) {
            if (dom.eq(tag, "style")) {
                if (styles != 0 or props.attributes.len != 0) return null;
                styles = 1;
            } else if (dom.eq(tag, "meta")) {
                if (props.attributes.len != 1 or !dom.eq(props.attributes[0].name, "charset") or
                    !dom.eq(props.attributes[0].value, "utf-8")) return null;
            } else if (dom.eq(tag, "link")) {
                if (!attributeOnly(props.attributes, &.{ "rel", "href", "title" })) return null;
                var relation = false;
                var reference = false;
                for (props.attributes) |attr| {
                    if (dom.eq(attr.name, "rel")) {
                        if (relation or !allowed(attr.value, &.{ "help", "author", "match", "reviewer", "mismatch" })) return null;
                        relation = true;
                    } else if (dom.eq(attr.name, "href")) {
                        if (reference or dom.trim(attr.value).len == 0) return null;
                        reference = true;
                    }
                }
                if (!relation or !reference) return null;
            } else if (!dom.eq(tag, "title") or props.attributes.len != 0) return null;
        } else {
            const data = if (found) |*value| value else return null;
            if (data.count == data.source.len or
                !allowed(tag, &.{ "div", "section", "article", "main", "header", "footer", "aside", "nav" }) or
                !attributeOnly(props.attributes, &.{ "class", "id", "style" })) return null;
            const owner: u16 = if (data.count == 0) data.body else @intCast(data.source[data.count - 1] - 1);
            if (parent != owner) return null;
            data.source[data.count] = (std.math.cast(u32, i) orelse return null) + 1;
            data.count += 1;
        }
    }
    const data = found orelse return null;
    return if (styles == 1 and data.count >= 2) data else null;
}
