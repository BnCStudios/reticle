//! What style attributes set. It is their text, unless a policy of the page forbids that or script
//! set something that no text says.

const std = @import("std");
const changed_styles = @import("changed_styles.zig");
const dom = @import("dom.zig");
const node_mod = @import("node.zig");
const text_limit = @import("text_limit.zig");

const Dom = dom.Dom;
const DomError = node_mod.DomError;
const NodeId = node_mod.NodeId;

/// The declarations of the element's style attribute that apply, or null without one.
pub fn styleText(self: *const Dom, id: NodeId) ?[]const u8 {
    const text = self.getAttribute(id, "style") orelse return null;
    return self.get(id).?.style_text orelse text;
}

/// Lets the style attribute of the element set `css` until the attribute changes. It counts as
/// looked at.
pub fn setStyleText(self: *Dom, id: NodeId, css: []const u8) DomError!void {
    const n = self.getMut(id) orelse return error.InvalidNode;
    try text_limit.reserve(self, css.len);
    const own = try self.allocator.dupe(u8, css);
    if (n.style_text) |old| self.allocator.free(old);
    n.style_text = own;
    n.style_changed.attribute = false;
    self.markDirty();
}

/// The change of the style attribute needs no look, as script made it in a way that is allowed.
pub fn allowStyleAttribute(self: *Dom, id: NodeId) void {
    if (self.getMut(id)) |n| n.style_changed.attribute = false;
}

pub fn changed(self: *Dom, id: NodeId) void {
    const n = self.getMut(id).?;
    if (n.style_text) |old| self.allocator.free(old);
    n.style_text = null;
    changed_styles.noteStyleAttribute(self, id);
}
