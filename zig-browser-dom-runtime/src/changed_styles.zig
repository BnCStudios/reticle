const std = @import("std");
const dom = @import("dom.zig");
const node_mod = @import("node.zig");

const Dom = dom.Dom;
const NodeId = node_mod.NodeId;
const none = node_mod.none;

/// The first `<style>` element, in the order of the changes, that was put into a tree or whose
/// children or `type` changed. It may be in no document. `dropChangedStyle` goes to the next.
pub fn firstChangedStyle(self: *const Dom) ?NodeId {
    return if (self.first_changed_style == none) null else self.first_changed_style;
}

pub fn dropChangedStyle(self: *Dom) void {
    const n = self.getMut(self.first_changed_style) orelse return;
    self.first_changed_style = n.next_changed_style;
    if (self.first_changed_style == none) self.last_changed_style = none;
    n.style_changed = false;
    n.next_changed_style = none;
}

/// Puts `id` at the end of the changed styles if it is a `<style>`. It cannot fail: the list
/// runs through the nodes.
pub fn noteStyleChange(self: *Dom, id: NodeId) void {
    const n = self.getMut(id) orelse return;
    if (n.kind != .element or n.style_changed or !std.mem.eql(u8, n.tag, "style")) return;
    n.style_changed = true;
    if (self.getMut(self.last_changed_style)) |last| {
        last.next_changed_style = id;
    } else {
        self.first_changed_style = id;
    }
    self.last_changed_style = id;
}

pub fn noteMetaChange(self: *Dom, id: NodeId) void {
    const n = self.get(id) orelse return;
    if (n.kind == .element and std.mem.eql(u8, n.tag, "meta")) self.meta_changed = true;
}

/// Notes every `<style>` and `<meta>` in a subtree that was inserted, shadow trees included.
pub fn noteInsertedStyles(self: *Dom, id: NodeId) void {
    // An insertion is refused when the result is deeper than this. The parser and
    // `setTextContent` can put a text one level below.
    noteInsertedStylesTo(self, id, self.limits.max_depth + 1);
}

fn noteInsertedStylesTo(self: *Dom, id: NodeId, levels: usize) void {
    const n = self.get(id) orelse return;
    noteStyleChange(self, id);
    noteMetaChange(self, id);
    if (levels == 0) return;
    if (n.shadow_root != none) noteInsertedStylesTo(self, n.shadow_root, levels - 1);
    var child = n.first_child;
    while (child != none) : (child = self.nodes.items[child].next_sibling) noteInsertedStylesTo(self, child, levels - 1);
}
