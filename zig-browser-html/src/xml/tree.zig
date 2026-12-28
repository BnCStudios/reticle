const std = @import("std");

pub const NodeId = u32;
pub const none: NodeId = std.math.maxInt(NodeId);

pub const namespaces = struct {
    pub const html = "http://www.w3.org/1999/xhtml";
    pub const svg = "http://www.w3.org/2000/svg";
    pub const xml = "http://www.w3.org/XML/1998/namespace";
    pub const xmlns = "http://www.w3.org/2000/xmlns/";
};

pub const Limits = struct {
    max_input_bytes: usize = 16 << 20,
    max_nodes: usize = 100_000,
    /// Of elements in each other.
    max_depth: usize = 256,
    max_attributes: usize = 128,
    /// Gets the bytes that entities, default attributes and long namespaces add to the text, also
    /// when no document comes out.
    expanded: ?*usize = null,
};

/// Why there is no document at all. Markup that is not well-formed is a `Failure` instead.
pub const Error = error{ OutOfMemory, InputTooLarge, TooManyNodes, TooManyAttributes };

/// What is wrong with the markup.
pub const Failure = struct {
    line: usize,
    column: usize,
    message: []const u8,
    /// Whether the parser stopped there. It goes on after a wrong use of namespaces.
    is_fatal: bool,
};

/// What a prefix means, or without one the names of elements that have none.
pub const Bound = struct { prefix: []const u8, namespace: []const u8 };

pub const NodeKind = enum { document, doctype, element, text, cdata, comment, processing_instruction };

pub const Attribute = struct {
    /// With the prefix.
    name: []const u8,
    value: []const u8,
    namespace: ?[]const u8 = null,
};

pub const Node = struct {
    kind: NodeKind,
    parent: NodeId = none,
    first_child: NodeId = none,
    last_child: NodeId = none,
    prev_sibling: NodeId = none,
    next_sibling: NodeId = none,
    /// Of an element with its prefix, of a doctype, and the target of a processing instruction.
    name: []const u8 = "",
    /// How much of `name` is the prefix, without the colon.
    prefix_len: u32 = 0,
    namespace: ?[]const u8 = null,
    attributes: []const Attribute = &.{},
    /// Of a text, a comment and a processing instruction.
    text: []const u8 = "",
    public_id: []const u8 = "",
    system_id: []const u8 = "",
};

pub const Document = struct {
    arena: std.heap.ArenaAllocator,
    /// The first one is the document. The others are in the order in which they start.
    nodes: std.ArrayList(Node) = .empty,
    failures: std.ArrayList(Failure) = .empty,

    pub fn deinit(self: *Document) void {
        self.arena.deinit();
        self.* = undefined;
    }

    pub fn root(self: *const Document) NodeId {
        var cur = self.nodes.items[0].first_child;
        while (cur != none) : (cur = self.nodes.items[cur].next_sibling) if (self.nodes.items[cur].kind == .element) break;
        return cur;
    }

    /// Adds a node as the last child of `parent`.
    pub fn append(self: *Document, parent: NodeId, node: Node) error{OutOfMemory}!NodeId {
        const id: NodeId = @intCast(self.nodes.items.len);
        try self.nodes.append(self.arena.allocator(), node);
        self.link(parent, id);
        return id;
    }

    pub fn link(self: *Document, parent: NodeId, id: NodeId) void {
        const nodes = self.nodes.items;
        const last = nodes[parent].last_child;
        nodes[id].parent = parent;
        nodes[id].prev_sibling = last;
        nodes[id].next_sibling = none;
        if (last == none) nodes[parent].first_child = id else nodes[last].next_sibling = id;
        nodes[parent].last_child = id;
    }

    pub fn unlink(self: *Document, id: NodeId) void {
        const nodes = self.nodes.items;
        const node = &nodes[id];
        if (node.prev_sibling == none) nodes[node.parent].first_child = node.next_sibling else nodes[node.prev_sibling].next_sibling = node.next_sibling;
        if (node.next_sibling == none) nodes[node.parent].last_child = node.prev_sibling else nodes[node.next_sibling].prev_sibling = node.prev_sibling;
        node.parent = none;
        node.prev_sibling = none;
        node.next_sibling = none;
    }
};
