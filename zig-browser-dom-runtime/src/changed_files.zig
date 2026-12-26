//! Elements that show a file or tell when they have loaded, after a change that can make them load
//! again. Loading is for the host.

const std = @import("std");
const dom = @import("dom.zig");
const names = @import("names.zig");
const node_mod = @import("node.zig");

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

pub const Kind = enum { img, link, style, iframe };

pub fn kindOf(n: *const Node) ?Kind {
    return if (n.kind == .element and names.isHtml(n)) std.meta.stringToEnum(Kind, n.tag) else null;
}

/// The attributes that say which file it is.
fn isAddress(kind: Kind, name: []const u8) bool {
    const list: []const []const u8 = switch (kind) {
        .img => &.{ "src", "srcset", "sizes", "crossorigin", "referrerpolicy", "loading" },
        .link => &.{ "href", "rel", "type", "disabled", "crossorigin", "as" },
        .style => &.{"type"},
        .iframe => &.{ "src", "srcdoc" },
    };
    for (list) |known| if (std.mem.eql(u8, known, name)) return true;
    return false;
}

pub fn noteAttribute(self: *Dom, id: NodeId, name: []const u8) void {
    const kind = kindOf(self.get(id) orelse return) orelse return;
    if (isAddress(kind, name)) noteChange(self, id);
}

/// Called for each node that was put into a tree.
pub fn noteInserted(self: *Dom, id: NodeId) void {
    const n = self.get(id) orelse return;
    if (kindOf(n) == null) return;
    enlist(self, id);
    self.getMut(id).?.file.is_inserted = true;
}

/// Called when the text of a `<style>` changed.
pub fn noteText(self: *Dom, id: NodeId) void {
    if (kindOf(self.get(id) orelse return) == .style) noteChange(self, id);
}

/// Called once the nodes from `first` on are there to stay, which markup or a copy made.
pub fn noteMade(self: *Dom, first: usize) void {
    for (first..self.nodes.items.len) |i| {
        const id: NodeId = @intCast(i);
        if (kindOf(self.get(id).?) == .img) noteChange(self, id);
    }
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
    const id = self.first_changed_file;
    const n = self.getMut(id) orelse return null;
    self.first_changed_file = n.file.next;
    if (n.file.next == none) self.last_changed_file = none;
    defer n.file = .{};
    return .{ .id = id, .is_inserted = n.file.is_inserted, .is_changed = n.file.is_changed };
}
