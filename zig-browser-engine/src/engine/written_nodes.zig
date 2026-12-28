//! Carries what the parser of an open document did over to the live document, which scripts have
//! changed in the meantime. As the parser of HTML works on that one, a node goes where the live tree
//! has its parent, and text goes on with the live text before it.

const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const html_mod = @import("html");
const dom_markup = @import("../dom_markup.zig");

const Allocator = std.mem.Allocator;
const Dom = dom_runtime_mod.Dom;
const NodeId = dom_runtime_mod.NodeId;
const OpenParser = html_mod.OpenParser;
const none = dom_runtime_mod.none;

const Place = struct { parent: NodeId, before: NodeId = none };

pub const WrittenNodes = struct {
    /// The live node of each node of the parser, or `none` for one that has not come to it.
    live: std.ArrayList(NodeId) = .empty,
    /// How much text was copied because somebody observes the document.
    copied_bytes: usize = 0,

    pub fn deinit(self: *WrittenNodes, allocator: Allocator) void {
        self.live.deinit(allocator);
        self.* = undefined;
    }

    /// For a document whose first `count` nodes have the numbers from `first` on.
    pub fn startAt(self: *WrittenNodes, allocator: Allocator, first: NodeId, count: usize) !void {
        try self.live.ensureUnusedCapacity(allocator, count);
        for (0..count) |id| self.live.appendAssumeCapacity(first + @as(NodeId, @intCast(id)));
    }

    /// For a document that has nothing in it.
    pub fn startIn(self: *WrittenNodes, allocator: Allocator, document: NodeId) !void {
        try self.live.append(allocator, document);
    }

    /// Does what `parser` did since the last call.
    pub fn follow(self: *WrittenNodes, dom: *Dom, parser: *OpenParser) !void {
        const changes = &parser.changes.list;
        // After an error the rest can no longer be done either.
        defer changes.clearRetainingCapacity();
        const made = parser.doc.nodes.items.len;
        try self.live.appendNTimes(dom.allocator, none, made - @min(made, self.live.items.len));
        for (changes.items) |change| self.one(dom, &parser.doc, change) catch |err| switch (err) {
            // Script has made a tree in which it has no place.
            error.HierarchyRequestError, error.NotFoundError, error.InvalidNode, error.NotSupportedError => {},
            else => return err,
        };
    }

    fn one(self: *WrittenNodes, dom: *Dom, doc: *const html_mod.Document, change: html_mod.Change) !void {
        switch (change) {
            .placed => |placed| {
                const id = try self.nodeFor(dom, doc, placed.node);
                const at = try self.placeOf(dom, doc, placed.at.parent, placed.at.before);
                if (id != at.before) try dom.insertBefore(at.parent, id, at.before);
            },
            .removed => |node| {
                const id = self.live.items[node];
                const parent = (dom.get(id) orelse return).parent;
                if (parent != none) _ = try dom.removeChild(parent, id);
            },
            .text => |text| {
                const at = try self.placeOf(dom, doc, text.at.parent, text.at.before);
                const parent = dom.get(at.parent).?;
                const previous = if (at.before == none) parent.last_child else dom.get(at.before).?.prev_sibling;
                if (dom.get(previous)) |n| if (n.kind == .text) {
                    self.live.items[text.node] = previous;
                    if (dom.nodes.observers.items.len > 0) self.copied_bytes +|= n.text.len;
                    return dom.appendText(previous, text.data);
                };
                const id = try dom.createTextNode(text.data);
                self.live.items[text.node] = id;
                try dom.insertBefore(at.parent, id, at.before);
            },
            .attributes => |attributes| {
                const id = self.live.items[attributes.node];
                if (dom.get(id) == null) return;
                for (attributes.added, 0..) |own, i| {
                    if (!dom.hasAttribute(id, own.name)) try dom_markup.addParsedAttributes(dom, id, doc.get(attributes.node).namespace, attributes.added[i..][0..1]);
                }
            },
            .shadow => |shadow| {
                const host = try self.nodeFor(dom, doc, shadow.host);
                self.live.items[shadow.root] = try dom_markup.attachParsedShadow(dom, host, doc.get(shadow.root));
            },
        }
    }

    /// The parser fills some elements before it puts them somewhere.
    fn placeOf(self: *WrittenNodes, dom: *Dom, doc: *const html_mod.Document, parent: NodeId, before: NodeId) !Place {
        if (before != none) {
            const next = self.live.items[before];
            if (dom.get(next)) |n| if (n.parent != none) return .{ .parent = n.parent, .before = next };
        }
        return .{ .parent = try self.nodeFor(dom, doc, parent) };
    }

    /// The live node, which is made if there is none yet.
    fn nodeFor(self: *WrittenNodes, dom: *Dom, doc: *const html_mod.Document, node: NodeId) !NodeId {
        const known = self.live.items[node];
        if (known != none) return known;
        const src = doc.get(node);
        const id = switch (src.kind) {
            .element => try dom_markup.createParsedElement(dom, src, .parsed),
            .text => try dom.createTextNode(src.text),
            .comment => try dom.createComment(src.text),
            .processing_instruction => try dom.createProcessingInstruction(src.tag, src.text),
            .doctype => try dom.createDoctype(src.text),
            .document, .document_fragment, .shadow_root => return error.InvalidNode,
        };
        self.live.items[node] = id;
        if (src.template_content != none) self.live.items[src.template_content] = dom.get(id).?.content;
        return id;
    }

    /// To be called after a collection, before a freed number is used again.
    pub fn forgetFreed(self: *WrittenNodes, dom: *const Dom) void {
        for (self.live.items) |*id| if (dom.get(id.*) == null) {
            id.* = none;
        };
    }
};
