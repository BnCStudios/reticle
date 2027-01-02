const std = @import("std");
const changed_files = @import("changed_files.zig");
const custom_elements = @import("custom_elements.zig");
const documents = @import("documents.zig");
const dom = @import("dom.zig");
const node_mod = @import("node.zig");
const text_limit = @import("text_limit.zig");

const Dom = dom.Dom;
const NodeId = node_mod.NodeId;
const none = node_mod.none;
const DomError = node_mod.DomError;
const Node = node_mod.Node;

pub fn allocNode(self: *Dom, node: Node) DomError!NodeId {
    if (self.nodes.count >= self.limits.max_nodes) return error.NodeLimitExceeded;
    try text_limit.reserve(self, text_limit.bytesOf(&node));
    var own = node;
    if (own.document == none) own.in_xml = self.page_type != .html;
    if (own.document == none and own.facts == null and self.root != self.nodes.page) own.document = self.root;
    const id = try self.nodes.add(self.allocator, own);
    self.nodes.growth.nodes += 1;
    return id;
}

/// Frees every node made since `Dom.nodes.made` was `made`.
pub fn rollbackNodes(self: *Dom, made: NodeId) void {
    var added = self.nodes.iteratorFrom(made);
    while (added.next()) |entry| {
        documents.undo(self, entry.node);
        self.nodes.remove(self.allocator, entry.id);
    }
}

/// `allocNode` for an element of the document of the page, which gives a template its content.
pub fn addElement(self: *Dom, node: Node) DomError!NodeId {
    if (!documents.isTemplate(&node)) return allocNode(self, node);
    const content = try documents.createContent(self, self.root);
    errdefer self.nodes.remove(self.allocator, content);
    const id = try allocNode(self, node);
    self.nodes.at(id).content = content;
    self.nodes.at(content).shadow_host = id;
    return id;
}

pub fn createElement(self: *Dom, tag: []const u8) DomError!NodeId {
    if (tag.len == 0) return error.InvalidNode;
    const lower = try self.allocator.alloc(u8, tag.len);
    errdefer self.allocator.free(lower);
    for (tag, 0..) |c, i| lower[i] = std.ascii.toLower(c);
    const id = try addElement(self, .{ .kind = .element, .tag = lower });
    self.markDirty();
    return id;
}

pub fn createTextNode(self: *Dom, text: []const u8) DomError!NodeId {
    const dup: []u8 = if (text.len > 0) try self.allocator.dupe(u8, text) else &.{};
    errdefer if (dup.len > 0) self.allocator.free(dup);
    const id = try allocNode(self, .{ .kind = .text, .text = dup });
    self.markDirty();
    return id;
}

pub fn createComment(self: *Dom, text: []const u8) DomError!NodeId {
    const dup: []u8 = if (text.len > 0) try self.allocator.dupe(u8, text) else &.{};
    errdefer if (dup.len > 0) self.allocator.free(dup);
    const id = try allocNode(self, .{ .kind = .comment, .text = dup });
    self.markDirty();
    return id;
}

pub fn createCdataSection(self: *Dom, text: []const u8) DomError!NodeId {
    const id = try createTextNode(self, text);
    self.nodes.at(id).is_cdata = true;
    return id;
}

pub fn createProcessingInstruction(self: *Dom, target: []const u8, data: []const u8) DomError!NodeId {
    if (target.len == 0) return error.InvalidNode;
    const own_target = try self.allocator.dupe(u8, target);
    errdefer self.allocator.free(own_target);
    const own_data: []u8 = if (data.len > 0) try self.allocator.dupe(u8, data) else &.{};
    errdefer if (own_data.len > 0) self.allocator.free(own_data);
    const id = try allocNode(self, .{ .kind = .processing_instruction, .tag = own_target, .text = own_data });
    self.markDirty();
    return id;
}

pub fn createDocumentFragment(self: *Dom) DomError!NodeId {
    const id = try allocNode(self, .{
        .kind = .document,
        .is_document_fragment = true,
    });
    self.markDirty();
    return id;
}

pub fn cloneNode(self: *Dom, node_id: NodeId, deep: bool) DomError!NodeId {
    return cloneInto(self, node_id, deep, documents.documentOf(self, node_id));
}

/// A copy for `document`, which a copy of a document has no use for.
pub fn cloneInto(self: *Dom, node_id: NodeId, deep: bool, document: NodeId) DomError!NodeId {
    _ = self.get(node_id) orelse return error.InvalidNode;
    const made = self.nodes.made;
    errdefer rollbackNodes(self, made);

    const cloned = try cloneNodeRec(self, node_id, deep, 0, document);
    changed_files.noteMade(self, made);
    try custom_elements.noteMade(self, made);
    self.markDirty();
    return cloned;
}

fn cloneNodeRec(self: *Dom, src_id: NodeId, deep: bool, depth: usize, document: NodeId) DomError!NodeId {
    if (depth > self.limits.max_depth) return error.NestingLimitExceeded;
    const src_snapshot = self.get(src_id) orelse return error.InvalidNode;
    if (src_snapshot.isShadowRoot()) return error.NotSupportedError;
    const kind = src_snapshot.kind;
    const is_frag = src_snapshot.is_document_fragment;
    const attr_count = src_snapshot.attrs.items.len;

    var cloned = Node{
        .kind = kind,
        .is_document_fragment = is_frag,
        .is_cdata = src_snapshot.is_cdata,
    };
    var transferred = false;
    errdefer if (!transferred) cloned.deinit(self.allocator);

    if (src_snapshot.tag.len > 0) {
        cloned.tag = try self.allocator.dupe(u8, src_snapshot.tag);
    }
    if (src_snapshot.namespace.len > 0) {
        cloned.namespace = try self.allocator.dupe(u8, src_snapshot.namespace);
    }
    cloned.has_no_namespace = src_snapshot.has_no_namespace;
    if (src_snapshot.rare.get(.prefix)) |prefix| try cloned.rare.set(self.allocator, .prefix, prefix);
    if (src_snapshot.rare.custom()) |own| if (own.is) |is| try custom_elements.setIs(self, &cloned, is);
    cloned.script.is_started = src_snapshot.script.is_started;
    if (src_snapshot.rare.get(.nonce)) |nonce| try cloned.rare.set(self.allocator, .nonce, nonce);
    if (src_snapshot.text.len > 0) {
        cloned.text = try self.allocator.dupe(u8, src_snapshot.text);
    }
    if (src_snapshot.form_state.value) |fv| {
        cloned.form_state.value = try self.allocator.dupe(u8, fv);
        cloned.form_state.value_is_default = src_snapshot.form_state.value_is_default;
    }
    cloned.form_state.checked = src_snapshot.form_state.checked;
    cloned.form_state.selected_index = src_snapshot.form_state.selected_index;
    cloned.form_state.disabled = src_snapshot.form_state.disabled;

    if (attr_count > self.limits.max_attrs_per_node) return error.AttrLimitExceeded;
    try cloned.attrs.ensureTotalCapacity(self.allocator, attr_count);
    for (self.nodes.at(src_id).attrs.items) |a| {
        cloned.attrs.appendAssumeCapacity(try a.copy(self.allocator));
    }

    if (self.nodes.at(src_id).rare.get(.style)) |css| try cloned.rare.set(self.allocator, .style, css);

    if (src_snapshot.extendedKind() == .document) {
        cloned.document_mode = src_snapshot.document_mode;
        const facts = try self.allocator.create(documents.Facts);
        facts.* = .{ .type = documents.typeOf(self, src_id) };
        cloned.facts = facts;
        if (documents.factsOf(self, src_id)) |own| {
            facts.is_plain = own.is_plain;
            if (own.mime.len > 0) facts.mime = try self.allocator.dupe(u8, own.mime);
            if (own.url.len > 0) facts.url = try self.allocator.dupe(u8, own.url);
            if (own.base.len > 0) facts.base = try self.allocator.dupe(u8, own.base);
        }
    } else documents.setDocument(self, &cloned, document);
    const content = if (documents.isTemplate(&cloned)) try documents.createContent(self, document) else none;

    const new_id = try allocNode(self, cloned);
    transferred = true;
    const inner = if (cloned.facts == null) document else new_id;
    if (content != none) {
        self.nodes.at(new_id).content = content;
        self.nodes.at(content).shadow_host = new_id;
        if (deep) try cloneChildren(self, src_snapshot.content, content, depth + 1, documents.documentOf(self, content));
    }

    // Clone a clonable shadow root attached to a shadow host per WHATWG DOM.
    const src_sr_id = self.nodes.at(src_id).shadow_root;
    if (src_sr_id != none) {
        if (self.get(src_sr_id)) |src_sr| {
            if (src_sr.isShadowRoot() and src_sr.shadow_clonable) {
                const sr_mode = src_sr.shadow_mode;
                const sr_declarative = src_sr.shadow_declarative;
                const sr_delegates = src_sr.shadow_delegates_focus;
                const sr_serializable = src_sr.shadow_serializable;
                const sr_assignment = src_sr.shadow_slot_assignment;
                const cloned_sr_id = try allocNode(self, .{
                    .kind = .document,
                    .is_shadow_root = true,
                    .shadow_mode = sr_mode,
                    .shadow_host = new_id,
                    .shadow_declarative = sr_declarative,
                    .shadow_delegates_focus = sr_delegates,
                    .shadow_clonable = true,
                    .shadow_serializable = sr_serializable,
                    .shadow_slot_assignment = sr_assignment,
                });
                self.getMut(new_id).?.shadow_root = cloned_sr_id;
                documents.setDocument(self, self.nodes.at(cloned_sr_id), document);
                try cloneChildren(self, src_sr_id, cloned_sr_id, depth + 1, document);
            }
        }
    }

    if (deep) try cloneChildren(self, src_id, new_id, depth + 1, inner);
    return new_id;
}

/// Copies what is in `src_id` into a new node, which no observer hears of.
fn cloneChildren(self: *Dom, src_id: NodeId, parent: NodeId, depth: usize, document: NodeId) DomError!void {
    var child = (self.get(src_id) orelse return).first_child;
    while (child != none) : (child = self.nodes.at(child).next_sibling) {
        const copy = try cloneNodeRec(self, child, true, depth, document);
        const p = self.nodes.at(parent);
        const last = p.last_child;
        if (last != none) self.nodes.at(last).next_sibling = copy else p.first_child = copy;
        p.last_child = copy;
        const c = self.nodes.at(copy);
        c.parent = parent;
        c.prev_sibling = last;
    }
}
