//! Where a node is in its tree and what kind it is. None of this depends on what the page assigned
//! to its objects, so nothing is synced first.

const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const attribute_nodes = @import("attribute_nodes.zig");
const document = @import("document.zig");
const documents = @import("documents.zig");
const members = @import("members.zig");
const node_lists = @import("node_lists.zig");

const Call = members.Call;
const Dom = dom_runtime_mod.Dom;
const Node = dom_runtime_mod.Node;
const NodeId = dom_runtime_mod.NodeId;
const Value = js_mod.Value;
const accessor = members.accessor;
const boolean = members.boolean;
const constant = members.constant;
const getter = members.getter;
const method = members.method;
const names = dom_runtime_mod.names;
const none = dom_runtime_mod.none;
const number = members.number;

pub const node: []const members.Member = &.{
    getter("nodeType", nodeType),
    getter("nodeName", nodeName),
    getter("baseURI", documents.baseUri),
    getter("isConnected", isConnected),
    getter("ownerDocument", ownerDocument),
    getter("parentNode", parentNode),
    getter("parentElement", parentElement),
    getter("childNodes", node_lists.childNodes),
    getter("firstChild", firstChild),
    getter("lastChild", lastChild),
    getter("previousSibling", previousSibling),
    getter("nextSibling", nextSibling),
    method("contains", 1, contains),
    method("getRootNode", 0, getRootNode),
    method("hasChildNodes", 0, hasChildNodes),
    method("isEqualNode", 1, isEqualNode),
    method("isSameNode", 1, isSameNode),
    method("compareDocumentPosition", 1, compareDocumentPosition),
    method("lookupNamespaceURI", 1, lookupNamespaceUri),
};

pub const constants: []const members.Member = &.{
    constant("ELEMENT_NODE", 1),
    constant("ATTRIBUTE_NODE", 2),
    constant("TEXT_NODE", 3),
    constant("CDATA_SECTION_NODE", 4),
    constant("ENTITY_REFERENCE_NODE", 5),
    constant("ENTITY_NODE", 6),
    constant("PROCESSING_INSTRUCTION_NODE", 7),
    constant("COMMENT_NODE", 8),
    constant("DOCUMENT_NODE", 9),
    constant("DOCUMENT_TYPE_NODE", 10),
    constant("DOCUMENT_FRAGMENT_NODE", 11),
    constant("NOTATION_NODE", 12),
    constant("DOCUMENT_POSITION_DISCONNECTED", 1),
    constant("DOCUMENT_POSITION_PRECEDING", 2),
    constant("DOCUMENT_POSITION_FOLLOWING", 4),
    constant("DOCUMENT_POSITION_CONTAINS", 8),
    constant("DOCUMENT_POSITION_CONTAINED_BY", 16),
    constant("DOCUMENT_POSITION_IMPLEMENTATION_SPECIFIC", 32),
};

pub const element: []const members.Member = &.{
    getter("tagName", nodeName),
    getter("localName", localName),
    getter("namespaceURI", namespaceUri),
    getter("prefix", prefix),
};

/// Of nodes that have children.
pub const parent: []const members.Member = &.{
    getter("children", node_lists.children),
    getter("firstElementChild", firstElementChild),
    getter("lastElementChild", lastElementChild),
    getter("childElementCount", childElementCount),
};

/// Of nodes that have element siblings.
pub const sibling: []const members.Member = &.{
    getter("previousElementSibling", previousElementSibling),
    getter("nextElementSibling", nextElementSibling),
};

fn nodeType(it: *Call) !Value {
    return number(it.node().nodeType());
}

/// `Node.nodeName`, also in messages.
pub fn nameOf(it: *const Call, id: NodeId) !Value {
    const n = it.dom().get(id).?;
    return switch (n.extendedKind()) {
        .element => upperName(it, n),
        .text => try it.shared(if (n.is_cdata) "#cdata-section" else "#text"),
        .processing_instruction => try it.shared(n.tag),
        .comment => try it.shared("#comment"),
        .document => try it.shared("#document"),
        .document_fragment, .shadow_root => try it.shared("#document-fragment"),
        .doctype => try it.shared(document.doctypePart(n, .name)),
    };
}

fn upperName(it: *const Call, n: *const Node) !Value {
    const folds = names.foldsCase(n);
    if (n.prefix().len == 0) {
        if (!folds) return try it.shared(n.tag);
        var buf: [32]u8 = undefined;
        if (n.tag.len <= buf.len) return try it.shared(std.ascii.upperString(&buf, n.tag));
    }
    const name = try std.mem.concat(it.bridge.allocator, u8, &names.qualifiedParts(n));
    defer it.bridge.allocator.free(name);
    if (folds) for (name) |*c| {
        c.* = std.ascii.toUpper(c.*);
    };
    return try it.string(name);
}

fn nodeName(it: *Call) !Value {
    return try nameOf(it, it.id);
}

fn localName(it: *Call) !Value {
    return try it.shared(names.localName(it.node()));
}

fn namespaceUri(it: *Call) !Value {
    return try it.shared(names.namespaceOf(it.node()) orelse return .null_val);
}

fn prefix(it: *Call) !Value {
    return try it.shared(names.prefix(it.node()) orelse return .null_val);
}

pub fn lookupNamespaceUri(it: *Call) !Value {
    const wanted = try it.nullableText(0);
    if (std.mem.eql(u8, wanted, "xml")) return try it.string("http://www.w3.org/XML/1998/namespace");
    if (std.mem.eql(u8, wanted, "xmlns")) return try it.string("http://www.w3.org/2000/xmlns/");
    const doc = it.dom();
    var cur = switch (it.node().extendedKind()) {
        .document => elementAmong(doc, it.node().first_child, .next),
        .element => it.id,
        else => it.node().parent,
    };
    while (doc.get(cur)) |n| : (cur = n.parent) {
        if (n.kind != .element) break;
        if (std.mem.eql(u8, names.prefix(n) orelse "", wanted)) return try it.shared(names.namespaceOf(n) orelse return .null_val);
    }
    return .null_val;
}

fn isConnected(it: *Call) !Value {
    return boolean(it.dom().isInDocument(it.id));
}

fn ownerDocument(it: *Call) !Value {
    return if (it.dom().isDocument(it.id)) .null_val else try it.wrap(it.dom().documentOf(it.id));
}

fn parentNode(it: *Call) !Value {
    return try it.wrap(it.node().parent);
}

fn parentElement(it: *Call) !Value {
    const id = it.node().parent;
    const n = it.dom().get(id) orelse return .null_val;
    return if (n.kind == .element) try it.wrap(id) else .null_val;
}

fn firstChild(it: *Call) !Value {
    return try it.wrap(it.node().first_child);
}

fn lastChild(it: *Call) !Value {
    return try it.wrap(it.node().last_child);
}

fn previousSibling(it: *Call) !Value {
    return try it.wrap(it.node().prev_sibling);
}

fn nextSibling(it: *Call) !Value {
    return try it.wrap(it.node().next_sibling);
}

const Direction = enum { next, previous };

/// The first element from `start` on.
pub fn elementAmong(doc: *const Dom, start: NodeId, comptime direction: Direction) NodeId {
    var cur = start;
    var walk = doc.nodes.walk();
    while (walk.get(cur)) |n| : (cur = if (direction == .next) n.next_sibling else n.prev_sibling) {
        if (n.kind == .element) break;
    }
    return cur;
}

fn firstElementChild(it: *Call) !Value {
    return try it.wrap(elementAmong(it.dom(), it.node().first_child, .next));
}

fn lastElementChild(it: *Call) !Value {
    return try it.wrap(elementAmong(it.dom(), it.node().last_child, .previous));
}

fn nextElementSibling(it: *Call) !Value {
    return try it.wrap(elementAmong(it.dom(), it.node().next_sibling, .next));
}

fn previousElementSibling(it: *Call) !Value {
    return try it.wrap(elementAmong(it.dom(), it.node().prev_sibling, .previous));
}

fn childElementCount(it: *Call) !Value {
    const list = try node_lists.childrenOf(it);
    return number(try node_lists.length(it.bridge, list));
}

fn hasChildNodes(it: *Call) !Value {
    return boolean(it.node().first_child != none);
}

fn contains(it: *Call) !Value {
    if (it.arg(0).isNullish()) return boolean(false);
    if (attribute_nodes.isAttribute(it.arg(0))) return boolean(false);
    return boolean(it.dom().isAncestor(it.id, try it.nodeArg(0)));
}

fn getRootNode(it: *Call) !Value {
    const composed = it.arg(0).isObjectLike() and (try it.vm.getNamed(it.arg(0), "composed")).isTruthy();
    return try it.wrap(it.dom().getRootNode(it.id, .{ .composed = composed }));
}

fn isSameNode(it: *Call) !Value {
    if (it.arg(0).isNullish() or attribute_nodes.isAttribute(it.arg(0))) return boolean(false);
    return boolean(it.id == try it.nodeArg(0));
}

fn isEqualNode(it: *Call) !Value {
    if (it.arg(0).isNullish() or attribute_nodes.isAttribute(it.arg(0))) return boolean(false);
    const other = try it.nodeArg(0);
    return boolean(try treesEqual(it, it.id, other));
}

fn treesEqual(it: *Call, top: NodeId, other_top: NodeId) !bool {
    const doc = it.dom();
    var a = top;
    var b = other_top;
    while (true) {
        const x = doc.get(a).?;
        const y = doc.get(b).?;
        try it.vm.chargeElements(16 + 8 * x.attrs.items.len);
        try it.vm.chargeBytes(x.text.len);
        if (!nodesEqual(doc, a, b)) return false;
        if ((x.first_child == none) != (y.first_child == none)) return false;
        if (x.first_child != none) {
            a = x.first_child;
            b = y.first_child;
            continue;
        }
        while (true) {
            if (a == top) return true;
            const p = doc.get(a).?;
            const q = doc.get(b).?;
            if ((p.next_sibling == none) != (q.next_sibling == none)) return false;
            if (p.next_sibling != none) {
                a = p.next_sibling;
                b = q.next_sibling;
                break;
            }
            a = p.parent;
            b = q.parent;
        }
    }
}

fn nodesEqual(doc: *const Dom, a: NodeId, b: NodeId) bool {
    const x = doc.get(a).?;
    const y = doc.get(b).?;
    if (x.nodeType() != y.nodeType() or !std.mem.eql(u8, x.tag, y.tag) or !std.mem.eql(u8, x.prefix(), y.prefix()) or !std.mem.eql(u8, x.text, y.text)) return false;
    if (x.has_no_namespace != y.has_no_namespace or !std.mem.eql(u8, x.namespace, y.namespace)) return false;
    if (x.attrs.items.len != y.attrs.items.len) return false;
    for (x.attrs.items) |attribute| {
        const same = dom_runtime_mod.attributes.findNs(y, attribute.uri(), attribute.localName()) orelse return false;
        if (!std.mem.eql(u8, y.attrs.items[same].value, attribute.value)) return false;
    }
    return true;
}

const implementation_specific = 32;
const disconnected = 1 | implementation_specific;
const preceding = 2;
const following = 4;
const contains_it = 8;
const contained_by = 16;

/// A place that has an order: a node, or an attribute of the node `id`.
pub const Spot = struct {
    id: NodeId,
    attribute: ?*js_mod.value.JsObject = null,
    place: usize = 0,

    /// An order that stays the same, for places that are not in the same tree.
    fn isBefore(self: Spot, other: Spot) bool {
        if (self.id != other.id) return self.id < other.id;
        return @intFromPtr(self.attribute) < @intFromPtr(other.attribute);
    }
};

pub fn compareDocumentPosition(it: *Call) !Value {
    const mine_spot = attribute_nodes.spotOf(it.bridge, it.this) orelse Spot{ .id = it.id };
    const other_spot = attribute_nodes.spotOf(it.bridge, it.arg(0)) orelse Spot{ .id = try it.nodeArg(0) };
    if (mine_spot.id == other_spot.id and mine_spot.attribute == other_spot.attribute) return number(0);
    const doc = it.dom();
    const self = mine_spot.id;
    const other = other_spot.id;
    if (self == none or other == none or doc.rootOfTree(other) != doc.rootOfTree(self)) {
        return number(@as(u8, disconnected) | if (other_spot.isBefore(mine_spot)) @as(u8, preceding) else following);
    }
    if (self == other) {
        if (mine_spot.attribute == null) return number(contained_by | following);
        if (other_spot.attribute == null) return number(contains_it | preceding);
        return number(@as(u8, implementation_specific) | if (other_spot.place < mine_spot.place) @as(u8, preceding) else following);
    }
    // An attribute contains nothing.
    if (doc.isAncestor(other, self)) return number(@as(u8, preceding) | if (other_spot.attribute == null) @as(u8, contains_it) else 0);
    if (doc.isAncestor(self, other)) return number(@as(u8, following) | if (mine_spot.attribute == null) @as(u8, contained_by) else 0);

    // The children of the closest common ancestor that lead to each.
    var mine = self;
    while (!doc.isAncestor(doc.get(mine).?.parent, other)) mine = doc.get(mine).?.parent;
    var theirs = other;
    while (doc.get(theirs).?.parent != doc.get(mine).?.parent) theirs = doc.get(theirs).?.parent;
    var cur = doc.get(mine).?.next_sibling;
    var steps: usize = 0;
    var walk = doc.nodes.walk();
    while (walk.get(cur)) |n| : (cur = n.next_sibling) {
        steps += 1;
        if (cur == theirs) break;
    }
    try it.vm.chargeElements(steps);
    return number(@as(u8, if (cur == theirs) following else preceding));
}
