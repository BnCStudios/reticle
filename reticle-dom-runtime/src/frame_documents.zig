//! The documents of frames. Each has a `Dom` of its own for what belongs to its window, such as the
//! focus and the changes that the host still has to look at. The nodes are those of the page, so that
//! they can move from one document to another and one limit and one collector are for all.
//!
//! What changes the tree must be asked of the `Dom` of the document it is in: the host finds that
//! with `viewOf`. A node that comes from the document of another window leaves that one here.

const std = @import("std");
const html_mod = @import("html");
const documents = @import("documents.zig");
const dom = @import("dom.zig");
const node_mod = @import("node.zig");
const xml_documents = @import("xml_documents.zig");

const Dom = dom.Dom;
const NodeId = node_mod.NodeId;
const none = node_mod.none;

/// What the document of a frame is made from.
pub const Source = union(enum) {
    html: *const html_mod.Document,
    /// The type is not HTML.
    xml: struct { type: documents.Type, text: []const u8 },
};

/// Makes the document of a frame from `source` at `place`, where it stays until `closeFrame`. `self`
/// is that of the page, which may not move from now on either.
pub fn openFrame(self: *Dom, place: *Dom, source: Source) !void {
    const nodes = self.nodes;
    if (nodes.windows_made == node_mod.window - node_mod.first_window) return error.NodeLimitExceeded;
    try nodes.windows.ensureUnusedCapacity(self.allocator, 2);
    var made: Dom = .{ .allocator = self.allocator, .limits = self.limits, .nodes = nodes, .has_nodes = false, .window_id = node_mod.window - 1 - nodes.windows_made };
    switch (source) {
        .html => |parsed| try made.takeParsed(parsed),
        .xml => |given| {
            defer self.expanded_bytes +|= made.expanded_bytes;
            try xml_documents.take(&made, given.text, given.type);
        },
    }
    const root = nodes.at(made.root);
    if (root.facts == null) {
        root.facts = try self.allocator.create(documents.Facts);
        root.facts.?.* = .{};
    }
    nodes.windows_made += 1;
    place.* = made;
    nodes.windows.putAssumeCapacity(self.root, self);
    nodes.windows.putAssumeCapacity(place.root, place);
}

/// The document has no window any more. It stays for as long as something leads to it. `url` is
/// where it came from.
pub fn closeFrame(self: *Dom, url: []const u8) void {
    std.debug.assert(!self.has_nodes);
    if (self.is_closed) return;
    self.is_closed = true;
    _ = self.nodes.windows.orderedRemove(self.root);
    while (self.takeChangedFile()) |_| {}
    while (self.takeChangedScript()) |_| {}
    while (self.firstChangedStyle()) |_| self.dropChangedStyle();
    self.selection.drop(self);
    self.active_element = none;
    self.focus_start = none;
    self.defined.forgetAwaited(self.allocator);
    const facts = self.nodes.at(self.root).facts.?;
    facts.type = self.page_type;
    // Without memory it says that it is `about:blank`.
    if (facts.url.len == 0) facts.url = self.allocator.dupe(u8, url) catch &.{};
}

/// The `Dom` of a document with a window, and null for any other.
pub fn viewOf(self: *const Dom, document: NodeId) ?*Dom {
    if (document == self.root and !self.is_closed) return @constCast(self);
    return self.nodes.windows.get(document);
}

/// The `Dom` of the document of a node when that has another window than `self`.
pub fn otherView(self: *const Dom, id: NodeId) ?*Dom {
    if (self.nodes.windows.count() == 0) return null;
    const document = documents.documentOf(self, id);
    return if (document == self.root) null else self.nodes.windows.get(document);
}

/// Takes a node, which is adopted already, out of the tree that it was in with `view`.
pub fn leave(view: ?*Dom, id: NodeId) node_mod.DomError!void {
    const other = view orelse return;
    const parent = other.nodes.at(id).parent;
    if (parent != none) _ = try other.removeChild(parent, id);
}
