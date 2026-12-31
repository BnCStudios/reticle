const std = @import("std");
const changed_files = @import("changed_files.zig");
const changed_scripts = @import("changed_scripts.zig");
const dom = @import("dom.zig");
const node_mod = @import("node.zig");
const NodeTable = @import("node_table.zig").NodeTable;
const otherView = @import("frame_documents.zig").otherView;
const style_sheets = @import("style_sheets.zig");
const xml_stylesheet = @import("xml_stylesheet.zig");

const Dom = dom.Dom;
const NodeId = node_mod.NodeId;
const none = node_mod.none;

/// The first element, in the order of the changes, that is a `<style>` that was put into a tree or
/// whose children or `type` changed, or that got another style attribute. Its `style_changed` says
/// which. It may be in no document. `dropChangedStyle` goes to the next.
pub fn firstChangedStyle(self: *Dom) ?NodeId {
    while (self.getMut(self.first_changed_style)) |n| {
        const id = self.first_changed_style;
        const view = otherView(self, id) orelse return id;
        // It went to another window meanwhile.
        const noted = n.style_changed;
        dropChangedStyle(self);
        enlist(view, id, n);
        n.style_changed = noted;
    }
    return null;
}

pub fn dropChangedStyle(self: *Dom) void {
    const n = self.getMut(self.first_changed_style) orelse return;
    self.first_changed_style = n.next_changed_style;
    if (self.first_changed_style == none) self.last_changed_style = none;
    n.style_changed = .{};
    n.next_changed_style = none;
}

/// Whether a change of the node can matter to anything here. Most nodes that move are none of these.
fn isWatched(n: *const node_mod.Node) bool {
    if (n.kind != .element) return xml_stylesheet.isInstruction(n);
    return switch (n.tag.len) {
        3 => std.mem.eql(u8, n.tag, "img"),
        4 => std.mem.eql(u8, n.tag, "link") or std.mem.eql(u8, n.tag, "meta"),
        5 => std.mem.eql(u8, n.tag, "style"),
        6 => std.mem.eql(u8, n.tag, "script") or std.mem.eql(u8, n.tag, "iframe"),
        else => false,
    };
}

/// Puts `id` at the end of the changed styles if it is a `<style>`, and notes a `<script>` as well.
/// It cannot fail: the list runs through the nodes. Called when the children of `id` changed.
pub fn noteStyleChange(self: *Dom, id: NodeId) void {
    noteLandmarks(self, id);
    if (!isWatched(self.get(id) orelse return)) return;
    changed_scripts.noteChange(self, id);
    changed_files.noteText(self, id);
    noteTypeChange(self, id);
}

/// `html`, `head` and `body` are children of these two.
pub fn noteLandmarks(self: *Dom, parent: NodeId) void {
    if (parent == self.root or parent == self.html_id) self.landmarks_changed = true;
}

/// `noteStyleChange` for what makes no script run.
pub fn noteTypeChange(self: *Dom, id: NodeId) void {
    noteLandmarks(self, id);
    const n = self.getMut(id) orelse return;
    if (n.kind != .element or !std.mem.eql(u8, n.tag, "style")) return;
    style_sheets.drop(self, id);
    if (n.style_changed.sheet) return;
    enlist(self, id, n);
    n.style_changed.sheet = true;
}

/// Puts the element at the end of the changed styles, for its style attribute.
pub fn noteStyleAttribute(self: *Dom, id: NodeId) void {
    const n = self.getMut(id) orelse return;
    enlist(self, id, n);
    n.style_changed.attribute = true;
}

fn enlist(self: *Dom, id: NodeId, n: *node_mod.Node) void {
    if (n.style_changed.listed) return;
    n.style_changed.listed = true;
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

/// Notes every `<style>`, `<script>` and `<meta>` in a subtree that was inserted, shadow trees included.
pub fn noteInsertedStyles(self: *Dom, id: NodeId) void {
    noteTree(self, id, true);
}

/// The host has to let go of the files of sheets that left, even inside a removed subtree.
pub fn noteRemovedSheets(self: *Dom, id: NodeId) void {
    noteTree(self, id, false);
}

fn noteTree(self: *Dom, id: NodeId, comptime inserted: bool) void {
    // An insertion is refused when the result is deeper than this. The parser and
    // `setTextContent` can put a text one level below.
    var walk = self.nodes.walk();
    const n = walk.get(id) orelse return;
    noteTreeTo(self, &walk, id, n, self.limits.max_depth + 1, inserted);
}

fn noteTreeTo(self: *Dom, walk: *NodeTable.Walk, id: NodeId, n: *const node_mod.Node, levels: usize, comptime inserted: bool) void {
    if (isWatched(n)) {
        if (inserted) {
            noteStyleChange(self, id);
            noteMetaChange(self, id);
            changed_files.noteInserted(self, id);
        } else if (n.sheet != null or std.mem.eql(u8, n.tag, "style")) {
            changed_files.noteRemovedSheet(self, id);
        }
    }
    if (levels == 0 or (n.first_child == none and n.shadow_root == none)) return;
    if (walk.get(n.shadow_root)) |shadow| noteTreeTo(self, walk, n.shadow_root, shadow, levels - 1, inserted);
    var child = n.first_child;
    while (walk.get(child)) |c| : (child = c.next_sibling) {
        if (c.kind == .text or c.kind == .comment) continue;
        noteTreeTo(self, walk, child, c, levels - 1, inserted);
    }
}
