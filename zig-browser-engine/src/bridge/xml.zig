//! XML in and out of documents: the markup of nodes in a document that is not HTML, `DOMParser` for
//! those types and `XMLSerializer`.

const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const attribute_nodes = @import("attribute_nodes.zig");
const bridge_mod = @import("../bridge.zig");
const content = @import("content.zig");
const dom_exception = @import("dom_exception.zig");
const members = @import("members.zig");

const Bridge = bridge_mod.Bridge;
const Call = members.Call;
const JsObject = js_mod.value.JsObject;
const NodeId = dom_runtime_mod.NodeId;
const Value = js_mod.Value;
const none = dom_runtime_mod.none;
const xml_documents = dom_runtime_mod.xml_documents;
const xml_markup = dom_runtime_mod.xml_markup;

pub const serializer: []const members.Member = &.{members.method("serializeToString", 1, serializeToString)};

const Serializers = js_mod.internal.Slot(struct { page: NodeId }, "XMLSerializer");

pub fn isSerializer(val: Value) bool {
    return Serializers.of(val) != null;
}

pub fn constructSerializer(bridge: *Bridge, proto: *JsObject) !Value {
    return try Serializers.create(&bridge.js.inner, proto, .{ .page = bridge.dom.root });
}

/// Whether the markup of a node is XML.
pub fn isUsedFor(bridge: *const Bridge, node: NodeId) bool {
    return bridge.dom.typeOf(bridge.dom.documentOf(node)) != .html;
}

/// Makes script pay for the text of entities, for attributes that nobody wrote and for long namespaces,
/// which are not in the length of what it gave. `before` is what the count was. Script can catch a
/// failure and try again, so this comes before any.
fn chargeExpansion(bridge: *Bridge, before: usize) !void {
    try bridge.js.inner.chargeElements(content.parse_cost *| (bridge.dom.expanded_bytes -| before));
}

/// The nodes that `text` stands for inside of `context`, in a fragment. Throws when it is not
/// well-formed there.
fn parse(bridge: *Bridge, context: NodeId, text: []const u8) !NodeId {
    try bridge.js.inner.chargeElements(content.parse_cost *| text.len);
    const before = bridge.dom.expanded_bytes;
    const made = xml_documents.parseFragment(bridge.dom, context, text);
    try chargeExpansion(bridge, before);
    return try made orelse
        dom_exception.throw(bridge, "SyntaxError", "The provided markup is invalid XML, and therefore cannot be inserted into an XML document.");
}

/// Puts the nodes of `text` into `parent` before `next`, or at its end.
pub fn insert(bridge: *Bridge, parent: NodeId, next: NodeId, text: []const u8) !void {
    const made = try parse(bridge, parent, text);
    try bridge.dom.insertBefore(parent, made, next);
}

pub fn replaceInside(bridge: *Bridge, node: NodeId, text: []const u8) !void {
    const dom = bridge.dom;
    const made = try parse(bridge, node, text);
    const holder = dom.get(node).?.content;
    try dom.replaceContents(if (holder != none) holder else node, made);
}

/// Puts the nodes of `text` where `node` is, which is in an element or a fragment.
pub fn replace(bridge: *Bridge, node: NodeId, text: []const u8) !void {
    const parent = bridge.dom.get(node).?.parent;
    _ = try bridge.dom.replaceChild(parent, try parse(bridge, parent, text), node);
}

/// Whoever asks pays for the length of the text.
pub fn write(bridge: *Bridge, node: NodeId, which: enum { itself, inside }) ![]u8 {
    var passed: usize = 0;
    const text = xml_markup.writeCounted(bridge.dom, bridge.allocator, node, which == .inside, &passed) catch |err| {
        try bridge.js.inner.chargeElements(content.markup_cost *| passed);
        return err;
    };
    errdefer bridge.allocator.free(text);
    try bridge.js.inner.chargeElements(content.markup_cost *| (passed -| text.len));
    return text;
}

/// `DOMParser.parseFromString`: one that is not well-formed tells of that itself.
pub fn parseDocument(it: *Call, text: []const u8, kind: dom_runtime_mod.documents.Type, address: []const u8) !Value {
    try it.vm.chargeElements(content.parse_cost *| text.len);
    const document = try it.dom().createDocument(.{ .url = address, .type = kind });
    const before = it.dom().expanded_bytes;
    const made = xml_documents.parseInto(it.dom(), document, text);
    try chargeExpansion(it.bridge, before);
    try made;
    return try it.wrap(document);
}

/// The document in the answer to a request, or null when it is not well-formed.
pub fn parseAnswer(it: *Call, text: []const u8, new: dom_runtime_mod.documents.New) !Value {
    try it.vm.chargeElements(content.parse_cost *| text.len);
    const before = it.dom().expanded_bytes;
    const made = xml_documents.parseNew(it.dom(), new, text);
    try chargeExpansion(it.bridge, before);
    return if (try made) |document| try it.wrap(document) else .null_val;
}

fn serializeToString(it: *Call) !Value {
    if (attribute_nodes.isAttribute(it.arg(0))) return try it.string("");
    const node = it.optionalNode(0) orelse return it.wrongType(0, "Node");
    const text = try write(it.bridge, node, .itself);
    defer it.bridge.allocator.free(text);
    try it.vm.chargeElements(content.markup_cost *| text.len);
    return try it.string(text);
}
