//! Elements that show a file or tell when they have loaded, after a change that can make them load
//! again. Loading is for the host.

const std = @import("std");
const changed_scripts = @import("changed_scripts.zig");
const dom = @import("dom.zig");
const otherView = @import("frame_documents.zig").otherView;
const names = @import("names.zig");
const node_mod = @import("node.zig");
const xml_stylesheet = @import("xml_stylesheet.zig");

const Dom = dom.Dom;
const Node = node_mod.Node;
const NodeId = node_mod.NodeId;
const none = node_mod.none;

pub const FileState = struct {
    is_noted: bool = false,
    is_inserted: bool = false,
    is_changed: bool = false,
    next: NodeId = none,
};

pub const Kind = enum { img, link, style, iframe, instruction };

pub fn kindOf(n: *const Node) ?Kind {
    if (xml_stylesheet.isInstruction(n)) return .instruction;
    if (n.kind != .element or !names.isHtml(n)) return null;
    return switch (n.tag.len) {
        3 => if (std.mem.eql(u8, n.tag, "img")) .img else null,
        4 => if (std.mem.eql(u8, n.tag, "link")) .link else null,
        5 => if (std.mem.eql(u8, n.tag, "style")) .style else null,
        6 => if (std.mem.eql(u8, n.tag, "iframe")) .iframe else null,
        else => null,
    };
}

/// The attributes that say which file it is.
fn isAddress(kind: Kind, name: []const u8) bool {
    const list: []const []const u8 = switch (kind) {
        .img => &.{ "src", "srcset", "sizes", "crossorigin", "referrerpolicy", "loading" },
        .link => &.{ "href", "rel", "type", "disabled", "crossorigin", "as" },
        .style => &.{"type"},
        .iframe => &.{ "src", "srcdoc" },
        .instruction => &.{},
    };
    for (list) |known| if (std.mem.eql(u8, known, name)) return true;
    return false;
}

pub fn noteAttribute(self: *Dom, id: NodeId, name: []const u8) void {
    const kind = kindOf(self.get(id) orelse return) orelse return;
    // A document that is in the markup comes before one at an address.
    if (kind == .iframe and std.mem.eql(u8, name, "src") and self.hasAttribute(id, "srcdoc")) return;
    if (isAddress(kind, name)) noteChange(self, id);
}

/// Called for each node that was put into a tree.
pub fn noteInserted(self: *Dom, id: NodeId) void {
    // An iframe gets its window between the scripts around it.
    const kind = kindOf(self.get(id) orelse return) orelse return;
    if (kind == .iframe) return changed_scripts.noteFrame(self, id);
    enlist(self, id);
    self.getMut(id).?.file.is_inserted = true;
}

pub fn noteRemovedSheet(self: *Dom, id: NodeId) void {
    switch (kindOf(self.get(id) orelse return) orelse return) {
        .style, .link, .instruction => noteChange(self, id),
        .img, .iframe => {},
    }
}

/// Called when the text of a `<style>` or a processing instruction changed.
pub fn noteText(self: *Dom, id: NodeId) void {
    switch (kindOf(self.get(id) orelse return) orelse return) {
        .style, .instruction => noteChange(self, id),
        .img, .link, .iframe => {},
    }
}

/// Called once the nodes from `first` on are there to stay, which markup or a copy made.
pub fn noteMade(self: *Dom, first: NodeId) void {
    var added = self.nodes.iteratorFrom(first);
    while (added.next()) |entry| if (kindOf(entry.node) == .img) noteChange(self, entry.id);
}

fn noteChange(self: *Dom, id: NodeId) void {
    enlist(self, id);
    self.getMut(id).?.file.is_changed = true;
}

/// It cannot fail: the list runs through the nodes.
fn enlist(self: *Dom, id: NodeId) void {
    const n = self.getMut(id).?;
    if (n.file.is_noted) return;
    n.file.is_noted = true;
    if (self.getMut(self.last_changed_file)) |last| last.file.next = id else self.first_changed_file = id;
    self.last_changed_file = id;
}

pub const Changed = struct {
    id: NodeId,
    /// Whether it came into a tree.
    is_inserted: bool,
    /// Whether it may name another file. An image that only moved keeps what it has loaded.
    is_changed: bool,
};

/// The next element that may need another file, in the order of the changes. It may be in no document.
pub fn takeChangedFile(self: *Dom) ?Changed {
    while (true) {
        const id = self.first_changed_file;
        const n = self.getMut(id) orelse return null;
        self.first_changed_file = n.file.next;
        if (n.file.next == none) self.last_changed_file = none;
        const noted = n.file;
        n.file = .{};
        const view = otherView(self, id) orelse return .{ .id = id, .is_inserted = noted.is_inserted, .is_changed = noted.is_changed };
        // It went to another window meanwhile.
        enlist(view, id);
        n.file.is_inserted = noted.is_inserted;
        n.file.is_changed = noted.is_changed;
    }
}
