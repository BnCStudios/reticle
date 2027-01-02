const std = @import("std");
const changes_mod = @import("changes.zig");
const foreign = @import("foreign.zig");
const tokenizer = @import("tokenizer.zig");

const Namespace = foreign.Namespace;

pub const NodeId = u32;
pub const none: NodeId = std.math.maxInt(NodeId);

pub const Limits = struct {
    max_nodes: usize = 100_000,
    /// Total payload and attribute slots copied into selectedcontent across the document.
    /// A live DOM owns each copy even when the parser shares its storage.
    max_clone_bytes: usize = 8 << 20,
    max_clone_attrs: usize = 65_536,
    /// Leave unfinished selectedcontent targets empty when a copy budget runs out.
    soft_stop_clones: bool = false,
    max_depth: usize = 256,
    max_active_formatting: usize = 64,
    max_shadow_depth: usize = 32,
    /// Whether scripts can run in the document, as then what is in `<noscript>` is only text.
    scripting: bool = true,
    /// Whether a `<template shadowrootmode>` makes a shadow root.
    shadow_roots: bool = true,
    /// Keep the initial document mode even with a missing or legacy DOCTYPE, as for iframe srcdoc.
    cannot_change_mode: bool = false,
    tokenizer: tokenizer.Limits = .{},
};

pub const Error = tokenizer.Error || error{
    TooManyNodes,
    MaxDepthExceeded,
    MaxShadowDepthExceeded,
};

pub const ShadowRootMode = enum {
    open,
    closed,
};

pub const NodeKind = enum {
    document,
    document_fragment,
    shadow_root,
    doctype,
    element,
    text,
    comment,
    /// The target is in `tag` and the data in `text`.
    processing_instruction,
};

pub const Node = struct {
    kind: NodeKind,
    parent: NodeId = none,
    first_child: NodeId = none,
    last_child: NodeId = none,
    prev_sibling: NodeId = none,
    next_sibling: NodeId = none,
    /// Element namespace. The HTML parser never uses `.other`.
    namespace: Namespace = .html,
    /// Element tag name (lowercased for HTML; case-adjusted for SVG/MathML).
    tag: []const u8 = "",
    /// Immutable in the document arena. Clones can share the slice.
    attrs: []const tokenizer.Attribute = &.{},
    /// Decoded text / comment / doctype payload.
    text: []const u8 = "",
    self_closing: bool = false,
    /// Inert `.document_fragment` node owned by an HTML `<template>` element.
    template_content: NodeId = none,
    /// Attached declarative `.shadow_root` node owned by a shadow host element.
    shadow_root: NodeId = none,
    /// Host element owning this `.shadow_root` node.
    shadow_host: NodeId = none,
    /// Shadow root mode (`open` or `closed`) when `kind == .shadow_root`.
    shadow_mode: ?ShadowRootMode = null,
    /// Declarative Shadow DOM `shadowrootdelegatesfocus` flag.
    shadow_delegates_focus: bool = false,
    /// Declarative Shadow DOM `shadowrootclonable` flag.
    shadow_clonable: bool = false,
    /// Declarative Shadow DOM `shadowrootserializable` flag.
    shadow_serializable: bool = false,
    /// Internal parser marker for `<template shadowrootmode="...">` while open.
    is_declarative_shadow: bool = false,
    /// A copy in selectedcontent has its own identity even if it inherited a node ID attribute.
    is_selectedcontent_clone: bool = false,

    /// The tag of an HTML element, or nothing.
    pub fn htmlTag(self: *const Node) []const u8 {
        return if (self.kind == .element and self.namespace == .html) self.tag else "";
    }
};

/// Namespace URIs for XML elements and foreign content in HTML, empty for none.
pub const NamespacesOf = struct {
    element: []const u8,
    /// One for each attribute.
    attributes: []const []const u8,
};

pub const Document = struct {
    pub const Mode = @import("doctype.zig").Mode;

    arena: std.heap.ArenaAllocator,
    nodes: std.ArrayListUnmanaged(Node) = .empty,
    root: NodeId = 0,
    /// The initial DOCTYPE, including the distinction between empty and missing IDs.
    doctype: ?tokenizer.Doctype = null,
    mode: Mode = .no_quirks,
    html_id: NodeId = none,
    head_id: NodeId = none,
    /// The `<body>`, or the `<frameset>` that a page has instead of one.
    body_id: NodeId = none,
    /// Whether letter case counts in the names of its elements and attributes, as in XML.
    has_exact_names: bool = false,
    /// Of the elements for which `Node.namespace` does not say it all.
    namespaces: std.AutoHashMapUnmanaged(NodeId, NamespacesOf) = .empty,
    /// Hears of every change, if somebody follows them.
    changes: ?*changes_mod.Changes = null,

    pub fn deinit(self: *Document) void {
        self.arena.deinit();
        self.* = undefined;
    }

    pub fn get(self: *const Document, id: NodeId) *const Node {
        std.debug.assert(id < self.nodes.items.len);
        return &self.nodes.items[id];
    }

    pub fn getMut(self: *Document, id: NodeId) *Node {
        std.debug.assert(id < self.nodes.items.len);
        return &self.nodes.items[id];
    }

    pub fn isElement(self: *const Document, id: NodeId, tag: []const u8) bool {
        if (id == none or id >= self.nodes.items.len) return false;
        const n = &self.nodes.items[id];
        return n.kind == .element and std.mem.eql(u8, n.tag, tag);
    }

    pub fn isElementInNs(self: *const Document, id: NodeId, ns: Namespace, tag: []const u8) bool {
        if (id == none or id >= self.nodes.items.len) return false;
        const n = &self.nodes.items[id];
        return n.kind == .element and n.namespace == ns and std.mem.eql(u8, n.tag, tag);
    }

    pub fn templateContent(self: *const Document, id: NodeId) ?NodeId {
        if (id == none or id >= self.nodes.items.len) return null;
        const tc = self.nodes.items[id].template_content;
        return if (tc == none) null else tc;
    }

    pub fn shadowRoot(self: *const Document, id: NodeId) ?NodeId {
        if (id == none or id >= self.nodes.items.len) return null;
        const sr = self.nodes.items[id].shadow_root;
        return if (sr == none) null else sr;
    }

    pub fn getAttr(self: *const Document, id: NodeId, name: []const u8) ?[]const u8 {
        if (id == none or id >= self.nodes.items.len) return null;
        const n = &self.nodes.items[id];
        if (n.kind != .element) return null;
        for (n.attrs) |attr| {
            if (std.mem.eql(u8, attr.name, name)) return attr.value;
        }
        return null;
    }

    pub fn hasAttr(self: *const Document, id: NodeId, name: []const u8) bool {
        return self.getAttr(id, name) != null;
    }

    /// Search all allocated elements, including shadow trees, template contents
    /// and detached nodes. Use body_id for the active body or frameset.
    pub fn findFirst(self: *const Document, tag: []const u8) ?NodeId {
        for (self.nodes.items, 0..) |n, i| {
            if (n.kind == .element and std.mem.eql(u8, n.tag, tag)) {
                return @intCast(i);
            }
        }
        return null;
    }

    pub fn textContent(self: *const Document, id: NodeId, allocator: std.mem.Allocator) ![]u8 {
        var out: std.ArrayListUnmanaged(u8) = .empty;
        errdefer out.deinit(allocator);
        try self.collectText(id, allocator, &out);
        return try out.toOwnedSlice(allocator);
    }

    fn collectText(
        self: *const Document,
        id: NodeId,
        allocator: std.mem.Allocator,
        out: *std.ArrayListUnmanaged(u8),
    ) !void {
        if (id == none or id >= self.nodes.items.len) return;
        const n = &self.nodes.items[id];
        if (n.kind == .text) {
            try out.appendSlice(allocator, n.text);
            return;
        }
        if (n.kind == .element and n.namespace == .html and
            (std.mem.eql(u8, n.tag, "script") or std.mem.eql(u8, n.tag, "style")))
        {
            return;
        }
        var child = n.first_child;
        while (child != none) {
            try self.collectText(child, allocator, out);
            child = self.nodes.items[child].next_sibling;
        }
    }

    pub fn detachNode(self: *Document, child_id: NodeId) void {
        if (child_id == none or child_id >= self.nodes.items.len) return;
        if (self.changes) |changes| changes.note(.{ .removed = child_id });
        self.unlink(child_id);
    }

    fn notePlace(self: *Document, id: NodeId, at: changes_mod.Place) void {
        const changes = self.changes orelse return;
        // Its shadow root is there instead.
        if (!self.nodes.items[id].is_declarative_shadow) changes.note(.{ .placed = .{ .node = id, .at = at } });
    }

    fn unlink(self: *Document, child_id: NodeId) void {
        const child = self.getMut(child_id);
        const parent_id = child.parent;
        if (parent_id == none) return;
        const prev = child.prev_sibling;
        const next = child.next_sibling;
        if (prev != none) {
            self.getMut(prev).next_sibling = next;
        } else {
            self.getMut(parent_id).first_child = next;
        }
        if (next != none) {
            self.getMut(next).prev_sibling = prev;
        } else {
            self.getMut(parent_id).last_child = prev;
        }
        const c = self.getMut(child_id);
        c.parent = none;
        c.prev_sibling = none;
        c.next_sibling = none;
    }

    pub fn appendChild(self: *Document, parent_id: NodeId, child_id: NodeId) void {
        if (parent_id == child_id or parent_id == none or child_id == none) return;
        self.notePlace(child_id, .{ .parent = parent_id });
        if (self.nodes.items[child_id].parent != none) {
            self.unlink(child_id);
        }
        const prev_last = self.nodes.items[parent_id].last_child;
        {
            const child = self.getMut(child_id);
            child.parent = parent_id;
            child.prev_sibling = prev_last;
            child.next_sibling = none;
        }
        if (prev_last != none) {
            self.getMut(prev_last).next_sibling = child_id;
        } else {
            self.getMut(parent_id).first_child = child_id;
        }
        self.getMut(parent_id).last_child = child_id;
    }

    pub fn insertBefore(self: *Document, parent_id: NodeId, new_child_id: NodeId, ref_child_id: NodeId) void {
        if (parent_id == new_child_id or parent_id == none or new_child_id == none) return;
        if (ref_child_id == none or self.nodes.items[ref_child_id].parent != parent_id) {
            self.appendChild(parent_id, new_child_id);
            return;
        }
        if (new_child_id == ref_child_id) return;
        self.notePlace(new_child_id, .{ .parent = parent_id, .before = ref_child_id });
        if (self.nodes.items[new_child_id].parent != none) {
            self.unlink(new_child_id);
        }
        const prev = self.nodes.items[ref_child_id].prev_sibling;
        {
            const child = self.getMut(new_child_id);
            child.parent = parent_id;
            child.prev_sibling = prev;
            child.next_sibling = ref_child_id;
        }
        if (prev != none) {
            self.getMut(prev).next_sibling = new_child_id;
        } else {
            self.getMut(parent_id).first_child = new_child_id;
        }
        self.getMut(ref_child_id).prev_sibling = new_child_id;
    }
};
