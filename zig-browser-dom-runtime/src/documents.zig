//! The documents of a page. The shape, for documents without a window and for frames:
//! - One `Dom` holds the nodes of the page and of every other document it makes, so one limit, one
//!   budget and one collector are for all of them, and nodes move between documents as they are.
//! - `Dom.root` is the document of the page. Every other document is a `document` node with `Facts`.
//! - A node knows its document by `Node.document`; `none` is the page's, so that nothing is paid for
//!   pages without others. All nodes of a tree with its shadow trees have the same one.
//! - The content of a `<template>` is a fragment that hangs on the element by `Node.content`. Its
//!   nodes are in the "template contents owner document", which each document gets when it needs one.
//! - Inserting a node adopts it. Only what is in the tree of the page has scripts, files, style and
//!   focus: `isConnected` asks for that, `isInDocument` for any document.
//! - A node keeps its document, and a document that for the contents of its templates. A document
//!   does not keep nodes outside of its tree. So a document goes when nothing leads to it.
//! - Script objects belong to nodes, not to documents: there is one wrapper per node in one heap.
//! - The document of a frame has a `Dom` of its own for the same nodes: `frame_documents.zig`.

const std = @import("std");
const html_mod = @import("html");
const changed_scripts = @import("changed_scripts.zig");
const dom = @import("dom.zig");
const names = @import("names.zig");
const node_mod = @import("node.zig");
const node_store = @import("node_store.zig");

const Dom = dom.Dom;
const DomError = node_mod.DomError;
const Node = node_mod.Node;
const NodeId = node_mod.NodeId;
const none = node_mod.none;

/// What a document was made from.
pub const Type = enum {
    html,
    xml,
    xhtml,
    svg,
    text_xml,

    pub fn mime(self: Type) []const u8 {
        return switch (self) {
            .html => "text/html",
            .xml => "application/xml",
            .xhtml => "application/xhtml+xml",
            .svg => "image/svg+xml",
            .text_xml => "text/xml",
        };
    }

    /// What a page with this `Content-Type` is. Nobody looks at its text to find out.
    pub fn ofContentType(header: ?[]const u8) Type {
        const text = header orelse return .html;
        const essence = std.mem.trim(u8, text[0 .. std.mem.indexOfScalar(u8, text, ';') orelse text.len], " \t\r\n\x0c");
        for (std.enums.values(Type)) |known| if (std.ascii.eqlIgnoreCase(essence, known.mime())) return known;
        return if (std.ascii.endsWithIgnoreCase(essence, "+xml")) .xml else .html;
    }
};

/// What a document that is not the page's knows of itself.
pub const Facts = struct {
    /// `typeOf` reads it.
    type: Type = .html,
    /// `new Document()` made it, so it is nothing more special.
    is_plain: bool = false,
    /// What the server called it, where `type` says less. Else empty.
    mime: []u8 = &.{},
    /// Empty for `about:blank`.
    url: []u8 = &.{},
    /// Where addresses start in it without a `<base>`, when that is not `url`.
    base: []u8 = &.{},
    /// `document.readyState`, which script sees change while it writes the document.
    ready_state: []const u8 = "complete",
    /// The document of the contents of its templates.
    contents: NodeId = none,
    /// The document that it is that for.
    owner: NodeId = none,
    /// The list of the documents that are still to be kept.
    next_due: NodeId = none,
    is_due: bool = false,

    pub fn destroy(self: *Facts, allocator: std.mem.Allocator) void {
        if (self.mime.len > 0) allocator.free(self.mime);
        if (self.url.len > 0) allocator.free(self.url);
        if (self.base.len > 0) allocator.free(self.base);
        allocator.destroy(self);
    }
};

pub const New = struct { type: Type = .html, is_plain: bool = false, mime: []const u8 = "", url: []const u8 = "", base: []const u8 = "" };

/// A document without nodes and without a window.
pub fn createDocument(self: *Dom, new: New) DomError!NodeId {
    const facts = try self.allocator.create(Facts);
    facts.* = .{ .type = new.type, .is_plain = new.is_plain };
    errdefer facts.destroy(self.allocator);
    if (new.mime.len > 0 and !std.mem.eql(u8, new.mime, new.type.mime())) facts.mime = try self.allocator.dupe(u8, new.mime);
    if (new.url.len > 0) facts.url = try self.allocator.dupe(u8, new.url);
    if (new.base.len > 0) facts.base = try self.allocator.dupe(u8, new.base);
    return try node_store.allocNode(self, .{ .kind = .document, .facts = facts });
}

/// What a document was made from, also one with a window.
pub fn typeOf(self: *const Dom, document: NodeId) Type {
    if (self.viewOf(document)) |view| return view.page_type;
    return if (factsOf(self, document)) |facts| facts.type else self.page_type;
}

/// `document.contentType`.
pub fn mimeOf(self: *const Dom, document: NodeId) []const u8 {
    if (factsOf(self, document)) |facts| if (facts.mime.len > 0) return facts.mime;
    return typeOf(self, document).mime();
}

/// Null for a document with a window.
pub fn factsOf(self: *const Dom, document: NodeId) ?*Facts {
    if (self.viewOf(document) != null) return null;
    return (self.get(document) orelse return null).facts;
}

pub fn isDocument(self: *const Dom, id: NodeId) bool {
    return (self.get(id) orelse return false).extendedKind() == .document;
}

/// The document of a node, and that itself for a document.
pub fn documentOf(self: *const Dom, id: NodeId) NodeId {
    const n = self.get(id) orelse return self.root;
    if (n.extendedKind() == .document) return id;
    return if (n.document == none) self.nodes.page else n.document;
}

/// Whether the node is in the tree of a document, whichever that is.
pub fn isInDocument(self: *const Dom, id: NodeId) bool {
    return self.get(id) != null and isDocument(self, self.getRootNode(id, .{ .composed = true }));
}

/// Whether nothing of the node can ever load, run or show, as its document has no window.
pub fn isInert(self: *const Dom, id: NodeId) bool {
    return self.viewOf(documentOf(self, id)) == null;
}

pub fn isTemplate(n: *const Node) bool {
    return n.kind == .element and names.isHtml(n) and std.mem.eql(u8, names.localName(n), "template");
}

/// The document for what is in the templates of `document`: HTML, "appropriate template contents
/// owner document".
pub fn contentsDocument(self: *Dom, document: NodeId) DomError!NodeId {
    const known = self.nodes.at(document).facts;
    if (known) |facts| {
        if (facts.owner != none) return document;
        if (facts.contents != none) return facts.contents;
    }
    const facts = known orelse blk: {
        // The document of the page has no more than this to know here.
        const own = try self.allocator.create(Facts);
        own.* = .{};
        self.nodes.at(document).facts = own;
        break :blk own;
    };
    const made = try createDocument(self, .{ .type = typeOf(self, document) });
    self.nodes.at(made).facts.?.owner = document;
    facts.contents = made;
    return made;
}

/// Called before the node goes because what made it failed.
pub fn undo(self: *Dom, n: *const Node) void {
    const facts = n.facts orelse return;
    const owner = self.get(facts.owner) orelse return;
    if (owner.facts) |of_owner| of_owner.contents = none;
}

/// A fragment for the content of a template of `document`. It has yet to be put there.
pub fn createContent(self: *Dom, document: NodeId) DomError!NodeId {
    const inert = try contentsDocument(self, document);
    const id = try node_store.allocNode(self, .{ .kind = .document, .is_document_fragment = true });
    setDocument(self, self.nodes.at(id), inert);
    return id;
}

pub fn setDocument(self: *const Dom, n: *Node, document: NodeId) void {
    n.document = if (document == self.nodes.page) none else document;
    n.in_xml = typeOf(self, document) != .html;
}

/// Moves the node with all in it to a document. It stays where it is.
pub fn adopt(self: *Dom, id: NodeId, document: NodeId) DomError!void {
    if (documentOf(self, id) == document) return;
    const contents = if (hasContent(self, id)) try contentsDocument(self, document) else none;
    move(self, id, document, contents);
}

fn hasContent(self: *const Dom, id: NodeId) bool {
    const n = self.nodes.at(id);
    if (n.content != none) return true;
    if (n.shadow_root != none and hasContent(self, n.shadow_root)) return true;
    var child = n.first_child;
    while (child != none) : (child = self.nodes.at(child).next_sibling) if (hasContent(self, child)) return true;
    return false;
}

fn move(self: *Dom, id: NodeId, document: NodeId, contents: NodeId) void {
    const n = self.nodes.at(id);
    setDocument(self, n, document);
    if (n.shadow_root != none) move(self, n.shadow_root, document, contents);
    if (n.content != none and documentOf(self, n.content) != contents) move(self, n.content, contents, contents);
    var child = n.first_child;
    while (child != none) : (child = self.nodes.at(child).next_sibling) move(self, child, document, contents);
}

/// Hangs the contents of templates on them after a whole document was taken from the parser with
/// its nodes in their order, the first of which has the number `first`.
pub fn takeParsedContents(self: *Dom, parsed: *const html_mod.Document, first: NodeId) DomError!void {
    for (parsed.nodes.items, 0..) |*src, i| {
        const content = src.template_content;
        if (content == html_mod.tree.none) continue;
        const template = first + @as(NodeId, @intCast(i));
        self.nodes.at(template).content = first + content;
        self.nodes.at(first + content).shadow_host = template;
    }
    for (parsed.nodes.items) |*src| {
        const content = src.template_content;
        if (content == html_mod.tree.none or documentOf(self, first + content) != self.root) continue;
        try adopt(self, first + content, try contentsDocument(self, self.root));
    }
    // The parser is done with these when it comes to their end, and they run when script puts them
    // into the page.
    var all = self.nodes.iteratorFrom(first);
    while (all.next()) |entry| if (documentOf(self, entry.id) != self.root and changed_scripts.isScript(entry.node)) {
        entry.node.script = .{};
    };
}
