//! Documents and parts of documents that are made from XML.

const std = @import("std");
const html_mod = @import("html");
const changed_files = @import("changed_files.zig");
const changed_scripts = @import("changed_scripts.zig");
const changed_styles = @import("changed_styles.zig");
const custom_elements = @import("custom_elements.zig");
const documents = @import("documents.zig");
const dom = @import("dom.zig");
const names = @import("names.zig");
const node_mod = @import("node.zig");
const node_position = @import("node_position.zig");
const node_store = @import("node_store.zig");
const text_limit = @import("text_limit.zig");

const xml = html_mod.xml;
const Attr = node_mod.Attr;
const Dom = dom.Dom;
const NodeId = node_mod.NodeId;
const none = node_mod.none;

pub const Error = node_mod.DomError || error{InputTooLarge};

/// How many levels the box with an error adds to a document, or a template to what is in it.
const spare_levels = 8;

fn limitsOf(self: *Dom) xml.Limits {
    const limits = self.limits;
    return .{
        .max_input_bytes = limits.max_html_bytes,
        .max_nodes = limits.max_nodes,
        .max_depth = limits.max_depth -| spare_levels,
        .max_attributes = limits.max_attrs_per_node,
        .expanded = &self.expanded_bytes,
    };
}

fn asDomError(err: xml.Error) Error {
    return switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        error.InputTooLarge => error.InputTooLarge,
        error.TooManyNodes => error.NodeLimitExceeded,
        error.TooManyAttributes => error.AttrLimitExceeded,
    };
}

/// The document of a page. When `text` is not well-formed it shows what is wrong and what was read
/// before that.
pub fn load(allocator: std.mem.Allocator, text: []const u8, kind: documents.Type, limits: node_mod.Limits) Error!Dom {
    var self = try Dom.initEmpty(allocator, limits);
    errdefer self.deinit();
    try fill(&self, text, kind);
    return self;
}

/// Makes the document of `self`, which has none yet, from `text`. After an error some nodes can be
/// there, which nothing leads to.
pub fn take(self: *Dom, text: []const u8, kind: documents.Type) Error!void {
    self.page_type = kind;
    self.root = try node_store.allocNode(self, .{ .kind = .document });
    self.nodes.at(self.root).document = self.root;
    try fill(self, text, kind);
}

fn fill(self: *Dom, text: []const u8, kind: documents.Type) Error!void {
    self.page_type = kind;
    // Chrome shows nothing at all for an empty file.
    if (text.len > 0) try read(self, self.root, text, .parser);
    node_position.findLandmarks(self);
}

/// Fills a new document, whose scripts never run.
pub fn parseInto(self: *Dom, document: NodeId, text: []const u8) Error!void {
    try read(self, document, text, .script);
}

/// A new document whose scripts never run, or null when `text` is not well-formed.
pub fn parseNew(self: *Dom, new: documents.New, text: []const u8) Error!?NodeId {
    var parsed = xml.parse(self.allocator, text, limitsOf(self)) catch |err| return asDomError(err);
    defer parsed.deinit();
    if (parsed.failures.items.len > 0) return null;
    const document = try self.createDocument(new);
    try build(self, &parsed, document, .script);
    return document;
}

const Maker = enum { parser, script };

fn read(self: *Dom, document: NodeId, text: []const u8, maker: Maker) Error!void {
    var parsed = xml.parse(self.allocator, text, limitsOf(self)) catch |err| return asDomError(err);
    defer parsed.deinit();
    if (parsed.failures.items.len > 0) try xml.insertFailure(&parsed);
    try build(self, &parsed, document, maker);
}

/// A fragment with what `text` is inside of `context`, or null when it is not well-formed there.
pub fn parseFragment(self: *Dom, context: NodeId, text: []const u8) Error!?NodeId {
    var arena: std.heap.ArenaAllocator = .init(self.allocator);
    defer arena.deinit();
    const bound = try boundAt(self, arena.allocator(), context);
    var parsed = xml.parseFragment(self.allocator, text, bound, limitsOf(self)) catch |err| return asDomError(err);
    defer parsed.deinit();
    if (parsed.failures.items.len > 0) return null;
    const made = self.nodes.made;
    errdefer node_store.rollbackNodes(self, made);
    const fragment = try self.createDocumentFragment();
    try documents.adopt(self, fragment, documents.documentOf(self, context));
    try build(self, &parsed, fragment, .script);
    var added = self.nodes.iteratorFrom(made);
    while (added.next()) |entry| if (self.hasAttribute(entry.id, "style")) changed_styles.noteStyleAttribute(self, entry.id);
    changed_files.noteMade(self, made);
    try custom_elements.noteMade(self, made);
    return fragment;
}

/// What prefixes mean in a node, the innermost first in the list of those with the same name.
fn boundAt(self: *const Dom, arena: std.mem.Allocator, context: NodeId) std.mem.Allocator.Error![]const xml.Bound {
    var found: std.StringArrayHashMapUnmanaged([]const u8) = .empty;
    var cur = context;
    for (0..self.limits.max_depth * 2 + 16) |_| {
        const n = self.get(cur) orelse break;
        if (n.kind == .element) {
            const own = try found.getOrPut(arena, n.prefix());
            if (!own.found_existing) own.value_ptr.* = names.namespaceOf(n) orelse "";
        }
        for (n.attrs.items) |attribute| {
            if (!std.mem.eql(u8, attribute.uri() orelse continue, names.xmlns)) continue;
            const name = attribute.localName();
            const declared = try found.getOrPut(arena, if (attribute.prefix() == null) "" else name);
            if (!declared.found_existing) declared.value_ptr.* = attribute.value;
        }
        cur = if (n.parent != none) n.parent else n.shadow_host;
    }
    const out = try arena.alloc(xml.Bound, found.count());
    for (found.keys(), found.values(), out) |prefix, namespace, *bound| bound.* = .{ .prefix = prefix, .namespace = namespace };
    return out;
}

/// Makes the nodes in the order of the tree and puts them into `top`, which is empty.
fn build(self: *Dom, parsed: *const xml.Document, top: NodeId, maker: Maker) Error!void {
    const nodes = parsed.nodes.items;
    const made = try self.allocator.alloc(NodeId, nodes.len);
    defer self.allocator.free(made);
    made[0] = top;
    var cur = nodes[0].first_child;
    while (cur != xml.none) {
        const parent = insideOf(self, made[nodes[cur].parent]);
        const id = try make(self, &nodes[cur], maker);
        try documents.adopt(self, id, documents.documentOf(self, parent));
        append(self, parent, id);
        made[cur] = id;

        cur = if (nodes[cur].first_child != xml.none) nodes[cur].first_child else while (cur != xml.none) : (cur = nodes[cur].parent) {
            if (nodes[cur].next_sibling != xml.none) break nodes[cur].next_sibling;
        } else xml.none;
    }
    self.markDirty();
}

/// Where the children of an element are: in the content of a template, or in itself.
fn insideOf(self: *const Dom, id: NodeId) NodeId {
    const content = self.nodes.at(id).content;
    return if (content != none) content else id;
}

fn append(self: *Dom, parent: NodeId, id: NodeId) void {
    const last = self.nodes.at(parent).last_child;
    if (last != none) self.nodes.at(last).next_sibling = id else self.nodes.at(parent).first_child = id;
    self.nodes.at(parent).last_child = id;
    const n = self.nodes.at(id);
    n.parent = parent;
    n.prev_sibling = last;
}

fn make(self: *Dom, src: *const xml.Node, maker: Maker) Error!NodeId {
    switch (src.kind) {
        .document => unreachable,
        .doctype => {
            const text = try doctypeText(self.allocator, src);
            defer self.allocator.free(text);
            return self.createDoctype(text);
        },
        .text => return self.createTextNode(src.text),
        .cdata => return self.createCdataSection(src.text),
        .comment => return self.createComment(src.text),
        .processing_instruction => return self.createProcessingInstruction(src.name, src.text),
        .element => {},
    }
    const local = if (src.prefix_len == 0) src.name else src.name[src.prefix_len + 1 ..];
    const id = try names.createNamed(self, src.namespace, src.name[0..src.prefix_len], local);
    const n = self.nodes.at(id);
    try n.attrs.ensureTotalCapacityPrecise(self.allocator, src.attributes.len);
    for (src.attributes) |own| {
        try text_limit.reserve(self, own.name.len +| own.value.len +| text_limit.lengthOf(own.namespace));
        n.attrs.appendAssumeCapacity(try Attr.init(self.allocator, own.name, own.value, own.namespace));
        self.nodes.used_names.note(own.name, own.value);
    }
    switch (maker) {
        .parser => changed_scripts.noteParsed(n),
        .script => changed_scripts.notePasted(n),
    }
    try custom_elements.noteParsed(self, n);
    return id;
}

/// What stands after `<!DOCTYPE`.
fn doctypeText(allocator: std.mem.Allocator, src: *const xml.Node) std.mem.Allocator.Error![]u8 {
    const quote = if (std.mem.indexOfScalar(u8, src.system_id, '"') == null) "\"" else "'";
    if (src.public_id.len > 0) return std.mem.concat(allocator, u8, &.{ src.name, " PUBLIC \"", src.public_id, "\" ", quote, src.system_id, quote });
    if (src.system_id.len > 0) return std.mem.concat(allocator, u8, &.{ src.name, " SYSTEM ", quote, src.system_id, quote });
    return allocator.dupe(u8, src.name);
}
