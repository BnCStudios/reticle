//! `Attr` and `NamedNodeMap`: attributes as objects. An `Attr` of an element shows what the element
//! has under its name; once it is out of there it has a value of its own.

const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const attributes = @import("attributes.zig");
const documents = @import("documents.zig");
const handlers = @import("handlers.zig");
const host_fn_mod = @import("host_fn.zig");
const members = @import("members.zig");
const node_lists = @import("node_lists.zig");
const node_state = @import("node_state.zig");
const owners = @import("owners.zig");
const plain_target = @import("plain_target.zig");
const strings_mod = @import("strings.zig");
const tree_reading = @import("tree_reading.zig");

const Attr = dom_runtime_mod.dom.Attr;
const Bridge = bridge_mod.Bridge;
const Call = members.Call;
const JsObject = js_mod.value.JsObject;
const JsString = js_mod.value.JsString;
const NodeId = dom_runtime_mod.NodeId;
const Property = js_mod.value.Property;
const Value = js_mod.Value;
const Vm = js_mod.vm.Vm;
const accessor = members.accessor;
const boolean = members.boolean;
const find = dom_runtime_mod.attributes.find;
const findNs = dom_runtime_mod.attributes.findNs;
const getter = members.getter;
const internal = js_mod.internal;
const method = members.method;
const number = members.number;

/// Of elements.
pub const element: []const members.Member = &.{
    getter("attributes", attributesOf),
    method("getAttributeNode", 1, getAttributeNode),
    method("getAttributeNodeNS", 2, getAttributeNodeNs),
    method("setAttributeNode", 1, setAttributeNode),
    method("setAttributeNodeNS", 1, setAttributeNode),
    method("removeAttributeNode", 1, removeAttributeNode),
};

pub const map: []const members.Member = &.{
    getter("length", mapLength),
    method("item", 1, mapItem),
    method("getNamedItem", 1, getNamedItem),
    method("getNamedItemNS", 2, getNamedItemNs),
    method("removeNamedItem", 1, removeNamedItem),
    method("removeNamedItemNS", 2, removeNamedItemNs),
    method("setNamedItem", 1, setNamedItem),
    method("setNamedItemNS", 1, setNamedItem),
};

pub const attribute: []const members.Member = &.{
    getter("name", nameOf),
    accessor("value", valueOf, setValue),
    getter("localName", localName),
    getter("prefix", prefix),
    getter("namespaceURI", namespaceUri),
    getter("specified", isSpecified),
    getter("ownerElement", ownerElement),
};

/// What the members of `Node` do on an `Attr`, which is not in the tree. `members.zig` comes here
/// for every member that it puts on `Node`.
pub const node: []const members.Member = &.{
    getter("nodeType", nodeType),
    getter("nodeName", nameOf),
    accessor("nodeValue", valueOf, setValue),
    getter("baseURI", baseUri),
    getter("isConnected", hasNone),
    getter("ownerDocument", ownerDocument),
    getter("parentNode", nothing),
    getter("parentElement", nothing),
    getter("childNodes", childNodes),
    getter("firstChild", nothing),
    getter("lastChild", nothing),
    getter("previousSibling", nothing),
    getter("nextSibling", nothing),
    method("hasChildNodes", 0, hasNone),
    method("cloneNode", 0, cloneNode),
    method("compareDocumentPosition", 1, tree_reading.compareDocumentPosition),
    method("contains", 1, isItself),
    method("getRootNode", 0, getRootNode),
    method("isEqualNode", 1, isEqualNode),
    method("isSameNode", 1, isItself),
    method("lookupNamespaceURI", 1, lookupNamespaceUri),
    method("normalize", 0, normalize),
    method("appendChild", 1, hasNoPlace),
    method("insertBefore", 2, hasNoPlace),
    method("removeChild", 1, hasNoPlace),
    method("replaceChild", 2, hasNoPlace),
};

const Attribute = struct {
    name: *JsString,
    namespace: ?*JsString = null,
    /// Its value while it has no element.
    value: *JsString,
    owner: ?*JsObject = null,
    /// The document that it belongs to while it has no element, null for that of the page.
    document: ?*JsObject = null,
    child_nodes: ?*JsObject = null,
    listeners: plain_target.List = .empty,

    /// What it would be in the document.
    fn asAttr(self: *const Attribute, namespace: *[]u8) Attr {
        if (self.namespace) |own| namespace.* = @constCast(own.bytes);
        return .{ .name = @constCast(self.name.bytes), .value = &.{}, .namespace = if (self.namespace == null) null else namespace };
    }

    fn local(self: *const Attribute) []const u8 {
        var namespace: []u8 = undefined;
        return self.asAttr(&namespace).localName();
    }

    fn uri(self: *const Attribute) ?[]const u8 {
        return if (self.namespace) |own| own.bytes else null;
    }

    fn isAt(self: *const Attribute, own: Attr) bool {
        const namespace = self.uri() orelse return own.namespace == null and std.mem.eql(u8, self.name.bytes, own.name);
        return std.mem.eql(u8, namespace, own.uri() orelse return false) and std.mem.eql(u8, self.local(), own.localName());
    }
};

const AttributeMap = struct {
    pub const names: internal.Names = .{ .get = getListed, .list = listNames };

    element: *JsObject,
};

const Attributes = internal.Slot(Attribute, "Attr");
const Maps = internal.Slot(AttributeMap, "NamedNodeMap");

fn idOf(obj: *JsObject) NodeId {
    return host_fn_mod.extractNodeId(.{ .object = obj }) orelse dom_runtime_mod.none;
}

fn attributeOfThis(it: *const Call) !*Attribute {
    return Attributes.of(it.this) orelse it.illegal();
}

/// Whether `val` is an `Attr`.
pub fn isAttribute(val: Value) bool {
    return Attributes.of(val) != null;
}

pub fn listenersOf(val: Value) ?*plain_target.List {
    return if (Attributes.of(val)) |state| &state.listeners else null;
}

/// Where an `Attr` is.
pub fn spotOf(bridge: *Bridge, val: Value) ?tree_reading.Spot {
    const state = Attributes.of(val) orelse return null;
    const place = placeOf(bridge, state);
    return .{ .id = if (place != null) idOf(state.owner.?) else dom_runtime_mod.none, .attribute = val.object, .place = place orelse 0 };
}

/// `Node.textContent` of an `Attr`.
pub fn textOf(bridge: *Bridge, state_of: Value) !?Value {
    const state = Attributes.of(state_of) orelse return null;
    return .{ .string = try textOfState(bridge, state) };
}

pub fn setText(bridge: *Bridge, of: Value, text: Value) !bool {
    const state = Attributes.of(of) orelse return false;
    try assign(bridge, state, if (text.isNullish()) try bridge.js.inner.heap.newString("") else try bridge.js.inner.valueToString(text));
    return true;
}

pub fn nameOfAttribute(val: Value) ?[]const u8 {
    return if (Attributes.of(val)) |state| state.name.bytes else null;
}

/// The element of an attribute or a map of them, or the document of an attribute without one. Null for
/// one that was never anywhere but in the page.
pub fn nodeOf(val: Value) ?NodeId {
    if (Maps.of(val)) |state| return idOf(state.element);
    const state = Attributes.of(val) orelse return null;
    return idOf(state.owner orelse state.document orelse return null);
}

pub fn isMap(val: Value) bool {
    return Maps.of(val) != null;
}

/// The object of the element that has this `Attr`.
pub fn ownerOf(bridge: *Bridge, val: Value) ?*JsObject {
    const state = Attributes.of(val) orelse return null;
    return if (placeOf(bridge, state) != null) state.owner else null;
}

fn attrsOf(bridge: *Bridge, owner: *JsObject) []const Attr {
    return bridge.dom.get(idOf(owner)).?.attrs.items;
}

/// Where its element has it, or null if it has it no more.
fn placeOf(bridge: *Bridge, state: *Attribute) ?usize {
    const owner = state.owner orelse return null;
    if (findNs(bridge.dom.get(idOf(owner)).?, state.uri(), state.local())) |place| return place;
    // The attribute went without this file hearing of it.
    if (node_state.existing(owner)) |kept| forget(kept, state);
    state.document = documentObject(bridge, bridge.dom.documentOf(idOf(owner))) catch null;
    state.owner = null;
    return null;
}

/// The object of a document, or null for that of the page.
fn documentObject(bridge: *Bridge, id: NodeId) !?*JsObject {
    return if (id == bridge.dom.nodes.page) null else (try bridge.wrapNode(id)).object;
}

fn documentIdOf(bridge: *Bridge, state: *Attribute) NodeId {
    if (placeOf(bridge, state) != null) return bridge.dom.documentOf(idOf(state.owner.?));
    return if (state.document) |own| idOf(own) else bridge.dom.nodes.page;
}

/// `importNode` of an `Attr`, or null for anything else.
pub fn import(it: *Call) !?Value {
    const state = Attributes.of(it.arg(0)) orelse return null;
    return try copyFor(it, state, it.id);
}

fn copyFor(it: *Call, state: *Attribute, document: NodeId) !Value {
    return try newAttribute(it.bridge, .{ .name = state.name, .namespace = state.namespace, .value = try valueString(it, state), .document = try documentObject(it.bridge, document) });
}

/// `adoptNode` of an `Attr`, which leaves its element as in Chrome. False for anything else.
pub fn adopt(it: *Call) !bool {
    const state = Attributes.of(it.arg(0)) orelse return false;
    if (placeOf(it.bridge, state)) |place| try take(it, state.owner.?, place);
    state.document = try documentObject(it.bridge, it.id);
    return true;
}

fn forget(kept: *node_state.Kept, state: *const Attribute) void {
    for (kept.attribute_nodes.items, 0..) |obj, i| if (Attributes.of(.{ .object = obj }).? == state) {
        _ = kept.attribute_nodes.orderedRemove(i);
        return;
    };
}

/// To be called before the attribute at `place` of `owner` goes: its object keeps the value.
pub fn release(it: *Call, owner: *JsObject, place: usize) !void {
    return releaseOf(it.bridge, owner, place);
}

pub fn releaseOf(bridge: *Bridge, owner: *JsObject, place: usize) !void {
    const kept = node_state.existing(owner) orelse return;
    const own = attrsOf(bridge, owner)[place];
    for (kept.attribute_nodes.items) |obj| {
        const state = Attributes.of(.{ .object = obj }).?;
        if (!state.isAt(own)) continue;
        state.value = try bridge.js.inner.heap.newString(own.value);
        state.document = try documentObject(bridge, bridge.dom.documentOf(idOf(owner)));
        state.owner = null;
        return forget(kept, state);
    }
}

/// The object of the attribute at `place` of `owner`.
fn objectOf(bridge: *Bridge, owner: *JsObject, place: usize) !*JsObject {
    const own = attrsOf(bridge, owner)[place];
    const kept = try node_state.stateOf(bridge, owner);
    for (kept.attribute_nodes.items) |obj| if (Attributes.of(.{ .object = obj }).?.isAt(own)) return obj;
    const heap = &bridge.js.inner.heap;
    const namespace = if (own.uri()) |text| try heap.newString(text) else null;
    const made = try newAttribute(bridge, .{ .name = try heap.newString(own.name), .namespace = namespace, .value = try heap.newString(""), .owner = owner });
    try kept.attribute_nodes.append(heap.alloc(), made.object);
    return made.object;
}

fn newAttribute(bridge: *Bridge, state: Attribute) !Value {
    return try Attributes.create(&bridge.js.inner, try bridge.interfacePrototype(.Attr), state);
}

/// `document.createAttribute`.
pub fn createAttribute(it: *Call) !Value {
    const name = try it.text(0);
    try attributes.checkName(it, name);
    const own = if (documents.isXml(it.dom(), it.id)) try it.bridge.allocator.dupe(u8, name) else try std.ascii.allocLowerString(it.bridge.allocator, name);
    defer it.bridge.allocator.free(own);
    return try newAttribute(it.bridge, .{ .name = try it.vm.heap.newString(own), .value = try it.vm.heap.newString(""), .document = try documentObject(it.bridge, it.id) });
}

pub fn createAttributeNs(it: *Call) !Value {
    const namespace = try attributes.namespaceArg(it);
    const name = try it.text(1);
    try attributes.checkQualified(it, namespace, name);
    const own = if (namespace) |text| try it.vm.heap.newString(text) else null;
    return try newAttribute(it.bridge, .{ .name = try it.vm.heap.newString(name), .namespace = own, .value = try it.vm.heap.newString(""), .document = try documentObject(it.bridge, it.id) });
}

fn objectAt(it: *Call, owner: *JsObject, place: ?usize) !Value {
    return .{ .object = try objectOf(it.bridge, owner, place orelse return .null_val) };
}

/// The place that argument 0 names on `owner`.
fn named(it: *Call, owner: *JsObject) !?usize {
    const name = try it.text(0);
    return find(it.dom().get(idOf(owner)).?, name);
}

fn namedNs(it: *Call, owner: *JsObject) !?usize {
    const namespace = try attributes.namespaceArg(it);
    const local = try it.text(1);
    return findNs(it.dom().get(idOf(owner)).?, namespace, local);
}

fn put(it: *Call, owner: *JsObject, given: Value) !Value {
    const state = Attributes.of(given) orelse return it.wrongType(0, "Attr");
    if (placeOf(it.bridge, state) != null) {
        if (state.owner == owner) return given;
        return it.fail("InUseAttributeError", "The node provided is an attribute node that is already an attribute of another Element; attribute nodes must be explicitly cloned.", .{});
    }
    const id = idOf(owner);
    var namespace: []u8 = undefined;
    const place = findNs(it.dom().get(id).?, state.uri(), state.local());
    const before = try objectAt(it, owner, place);
    const kept = try node_state.stateOf(it.bridge, owner);
    try kept.attribute_nodes.ensureUnusedCapacity(it.vm.heap.alloc(), 1);
    if (place) |i| {
        // As in Chrome, the element keeps the name with its prefix, and so the attribute its place.
        const had = try it.vm.heap.newString(attrsOf(it.bridge, owner)[i].value);
        try it.dom().setAttributeAt(id, i, state.value.bytes);
        const old = Attributes.of(before).?;
        old.value = had;
        old.document = try documentObject(it.bridge, it.dom().documentOf(id));
        old.owner = null;
        forget(kept, old);
    } else try it.dom().setAttributeNs(id, state.uri(), state.name.bytes, state.value.bytes);
    kept.attribute_nodes.appendAssumeCapacity(given.object);
    state.owner = owner;
    try handlers.attributeSet(it.bridge, id, state.asAttr(&namespace), state.value.bytes, place != null);
    try it.bridge.leaveHidden();
    return before;
}

fn take(it: *Call, owner: *JsObject, place: usize) !void {
    try release(it, owner, place);
    handlers.attributeGone(it.bridge, idOf(owner), attrsOf(it.bridge, owner)[place]);
    _ = it.dom().removeAttributeAt(idOf(owner), place);
}

fn attributesOf(it: *Call) !Value {
    const state = try node_state.stateOf(it.bridge, it.object());
    if (state.attributes == null) {
        const made = try Maps.create(it.vm, try it.bridge.interfacePrototype(.NamedNodeMap), .{ .element = it.object() });
        state.attributes = made.object;
    }
    return .{ .object = state.attributes.? };
}

fn getAttributeNode(it: *Call) !Value {
    return try objectAt(it, it.object(), try named(it, it.object()));
}

fn getAttributeNodeNs(it: *Call) !Value {
    return try objectAt(it, it.object(), try namedNs(it, it.object()));
}

fn setAttributeNode(it: *Call) !Value {
    return try put(it, it.object(), it.arg(0));
}

fn removeAttributeNode(it: *Call) !Value {
    const state = Attributes.of(it.arg(0)) orelse return it.wrongType(0, "Attr");
    const place = placeOf(it.bridge, state);
    if (place == null or state.owner != it.object()) {
        return it.fail("NotFoundError", "The node provided is owned by another element.", .{});
    }
    try take(it, it.object(), place.?);
    return it.arg(0);
}

fn elementOfThis(it: *const Call) !*JsObject {
    return (Maps.of(it.this) orelse return it.illegal()).element;
}

fn mapLength(it: *Call) !Value {
    const owner = try elementOfThis(it);
    return number(it.dom().get(idOf(owner)).?.attrs.items.len);
}

fn mapItem(it: *Call) !Value {
    const owner = try elementOfThis(it);
    const i = try it.index(0);
    return try objectAt(it, owner, if (i < attrsOf(it.bridge, owner).len) i else null);
}

fn getNamedItem(it: *Call) !Value {
    const owner = try elementOfThis(it);
    return try objectAt(it, owner, try named(it, owner));
}

fn getNamedItemNs(it: *Call) !Value {
    const owner = try elementOfThis(it);
    return try objectAt(it, owner, try namedNs(it, owner));
}

fn setNamedItem(it: *Call) !Value {
    return try put(it, try elementOfThis(it), it.arg(0));
}

fn removeNamedItem(it: *Call) !Value {
    const owner = try elementOfThis(it);
    const name = try it.text(0);
    const place = find(it.dom().get(idOf(owner)).?, name) orelse return it.fail("NotFoundError", "No item with name '{s}' was found.", .{name});
    const found = try objectAt(it, owner, place);
    try take(it, owner, place);
    return found;
}

fn removeNamedItemNs(it: *Call) !Value {
    const owner = try elementOfThis(it);
    const namespace = try attributes.namespaceArg(it);
    const local = try it.text(1);
    const place = findNs(it.dom().get(idOf(owner)).?, namespace, local) orelse
        return it.fail("NotFoundError", "No item with name '{s}::{s}' was found.", .{ namespace orelse "", local });
    const found = try objectAt(it, owner, place);
    try take(it, owner, place);
    return found;
}

fn getListed(vm: *Vm, obj: *const JsObject, key: []const u8) js_mod.Error!?Property {
    const owner = Maps.of(.{ .object = @constCast(obj) }).?.element;
    const bridge = owners.bridgeOf(vm, obj);
    const index = js_mod.objects.arrayIndex(key);
    if (index == null) if (obj.proto) |proto| if (try vm.find(proto, key) != null) return null;
    const owner_node = bridge.dom.get(idOf(owner)).?;
    const place = index orelse find(owner_node, key) orelse return null;
    if (place >= owner_node.attrs.items.len) return null;
    const found = objectOf(bridge, owner, place) catch |err| return vm.mapNativeError(err);
    return node_lists.listed(key, .{ .object = found }, index != null);
}

fn listNames(vm: *Vm, obj: *const JsObject, out: *js_mod.value.JsArray) js_mod.Error!void {
    const owner = Maps.of(.{ .object = @constCast(obj) }).?.element;
    const owner_node = owners.bridgeOf(vm, obj).dom.get(idOf(owner)).?;
    try node_lists.listIndices(vm, out, owner_node.attrs.items.len);
    for (owner_node.attrs.items, 0..) |own, i| {
        // Some names lead to an attribute before it, or to none.
        if (find(owner_node, own.name) != i) continue;
        if (js_mod.objects.arrayIndex(own.name) != null or obj.getOwnProp(own.name) != null) continue;
        if (obj.proto) |proto| if (try vm.find(proto, own.name) != null) continue;
        try out.items.append(vm.heap.alloc(), .{ .string = try vm.heap.newString(own.name) });
    }
}

fn nameOf(it: *Call) !Value {
    return .{ .string = (try attributeOfThis(it)).name };
}

fn valueOf(it: *Call) !Value {
    return .{ .string = try valueString(it, try attributeOfThis(it)) };
}

fn valueString(it: *Call, state: *Attribute) !*JsString {
    return try textOfState(it.bridge, state);
}

fn textOfState(bridge: *Bridge, state: *Attribute) !*JsString {
    const place = placeOf(bridge, state) orelse return state.value;
    return try strings_mod.newCharged(&bridge.js.inner, attrsOf(bridge, state.owner.?)[place].value);
}

fn setValue(it: *Call) !Value {
    const state = try attributeOfThis(it);
    const val = try it.vm.valueToString(if (it.place.name[0] == 'v') it.arg(0) else if (it.arg(0).isNullish()) try it.string("") else it.arg(0));
    try assign(it.bridge, state, val);
    return .undefined;
}

fn assign(bridge: *Bridge, state: *Attribute, val: *JsString) !void {
    const place = placeOf(bridge, state) orelse {
        state.value = val;
        return;
    };
    const id = idOf(state.owner.?);
    try bridge.dom.setAttributeAt(id, place, val.bytes);
    var namespace: []u8 = undefined;
    try handlers.attributeSet(bridge, id, state.asAttr(&namespace), val.bytes, true);
    try bridge.leaveHidden();
}

fn localName(it: *Call) !Value {
    return try it.shared((try attributeOfThis(it)).local());
}

fn prefix(it: *Call) !Value {
    const state = try attributeOfThis(it);
    const rest = state.local().len;
    return if (rest == state.name.bytes.len) .null_val else try it.shared(state.name.bytes[0 .. state.name.bytes.len - rest - 1]);
}

fn namespaceUri(it: *Call) !Value {
    return if ((try attributeOfThis(it)).namespace) |own| .{ .string = own } else .null_val;
}

fn isSpecified(it: *Call) !Value {
    _ = try attributeOfThis(it);
    return boolean(true);
}

fn ownerElement(it: *Call) !Value {
    const owner = ownerOf(it.bridge, it.this) orelse {
        _ = try attributeOfThis(it);
        return .null_val;
    };
    return .{ .object = owner };
}

fn nodeType(it: *Call) !Value {
    _ = try attributeOfThis(it);
    return number(2);
}

fn ownerDocument(it: *Call) !Value {
    return try it.wrap(documentIdOf(it.bridge, try attributeOfThis(it)));
}

/// No node leads to it, so it is alone in its tree.
fn getRootNode(it: *Call) !Value {
    _ = try attributeOfThis(it);
    return it.this;
}

fn isItself(it: *Call) !Value {
    const state = try attributeOfThis(it);
    if (it.arg(0).isNullish()) return boolean(false);
    if (Attributes.of(it.arg(0))) |other| return boolean(other == state);
    _ = try it.nodeArg(0);
    return boolean(false);
}

fn isEqualNode(it: *Call) !Value {
    const state = try attributeOfThis(it);
    if (it.arg(0).isNullish()) return boolean(false);
    const other = Attributes.of(it.arg(0)) orelse {
        _ = try it.nodeArg(0);
        return boolean(false);
    };
    var namespace: []u8 = undefined;
    if (!state.isAt(other.asAttr(&namespace))) return boolean(false);
    return boolean(std.mem.eql(u8, (try valueString(it, state)).bytes, (try valueString(it, other)).bytes));
}

fn hasNoPlace(it: *Call) !Value {
    _ = try attributeOfThis(it);
    const name = if (std.mem.eql(u8, it.place.name, "removeChild")) "NotFoundError" else "HierarchyRequestError";
    return it.fail(name, "This node type does not support this method.", .{});
}

fn normalize(_: *Call) !Value {
    return .undefined;
}

fn nothing(_: *Call) !Value {
    return .null_val;
}

fn hasNone(_: *Call) !Value {
    return boolean(false);
}

fn childNodes(it: *Call) !Value {
    const state = try attributeOfThis(it);
    if (state.child_nodes == null) state.child_nodes = (try node_lists.fixedList(it.bridge, &.{})).object;
    return .{ .object = state.child_nodes.? };
}

fn lookupNamespaceUri(it: *Call) !Value {
    const owner = ownerOf(it.bridge, it.this) orelse return .null_val;
    it.id = idOf(owner);
    return try tree_reading.lookupNamespaceUri(it);
}

fn cloneNode(it: *Call) !Value {
    const state = try attributeOfThis(it);
    return try copyFor(it, state, documentIdOf(it.bridge, state));
}

fn baseUri(it: *Call) !Value {
    const base = try documents.baseOf(it.bridge, documentIdOf(it.bridge, try attributeOfThis(it)));
    defer it.bridge.allocator.free(base);
    return try it.string(base);
}
