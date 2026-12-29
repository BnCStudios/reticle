//! `NodeList` and `HTMLCollection`. A live list remembers its nodes until the tree changes, so a
//! loop over its indices walks the document once.

const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const documents = @import("documents.zig");
const labels = @import("labels.zig");
const members = @import("members.zig");
const named_globals = @import("named_globals.zig");
const node_state = @import("node_state.zig");
const owners = @import("owners.zig");
const tree_reading = @import("tree_reading.zig");

const Bridge = bridge_mod.Bridge;
const Call = members.Call;
const Dom = dom_runtime_mod.Dom;
const JsObject = js_mod.value.JsObject;
const Node = dom_runtime_mod.Node;
const NodeId = dom_runtime_mod.NodeId;
const Property = js_mod.value.Property;
const Value = js_mod.Value;
const Vm = js_mod.vm.Vm;
const dom_names = dom_runtime_mod.names;
const eql = std.mem.eql;
const getter = members.getter;
const internal = js_mod.internal;
const method = members.method;
const none = dom_runtime_mod.none;
const number = members.number;

pub const node_list: []const members.Member = &.{
    getter("length", listLength),
    method("item", 1, item),
};

pub const collection: []const members.Member = &.{
    getter("length", listLength),
    method("item", 1, item),
    method("namedItem", 1, namedItem),
};

/// The lists that a document has of its own.
pub const OfDocument = enum {
    anchors,
    applets,
    embeds,
    forms,
    images,
    links,
    scripts,

    fn has(self: OfDocument, doc: *const Dom, id: NodeId) bool {
        const n = doc.get(id).?;
        if (!dom_names.isHtml(n)) return false;
        return switch (self) {
            .anchors => eql(u8, n.tag, "a") and doc.getAttribute(id, "name") != null,
            .applets => false,
            .embeds => eql(u8, n.tag, "embed"),
            .forms => eql(u8, n.tag, "form"),
            .images => eql(u8, n.tag, "img"),
            .links => (eql(u8, n.tag, "a") or eql(u8, n.tag, "area")) and doc.getAttribute(id, "href") != null,
            .scripts => eql(u8, n.tag, "script"),
        };
    }
};

/// Which nodes a list has.
pub const What = union(enum) {
    /// Those it was made with.
    fixed,
    child_nodes,
    children,
    /// Elements by the name in the markup; those of HTML by the one in small letters, unless their
    /// document is one of XML.
    tag: struct { name: []const u8, lower: []const u8 },
    tag_ns: struct { namespace: ?[]const u8, local: []const u8 },
    /// Elements with all of these classes.
    classes: []const u8,
    name: []const u8,
    /// What a global variable of this name shows.
    global: []const u8,
    of_document: OfDocument,
    /// Those of the `select` that the list belongs to.
    options,
    /// The chosen ones of them, which can change without the tree.
    selected_options,
    /// The labels of the form control that the list belongs to.
    labels,

    fn isSame(self: What, other: What) bool {
        return switch (self) {
            .tag => |tag| other == .tag and eql(u8, tag.name, other.tag.name),
            .classes => |classes| other == .classes and eql(u8, classes, other.classes),
            .name => |own| other == .name and eql(u8, own, other.name),
            .global => |own| other == .global and eql(u8, own, other.global),
            .options, .selected_options => std.meta.activeTag(self) == std.meta.activeTag(other),
            else => false,
        };
    }

    fn dependsOnAttributes(self: What) bool {
        return self == .labels or self == .classes or self == .name or self == .global or (self == .of_document and (self.of_document == .anchors or self.of_document == .links));
    }

    /// Its text in memory of the script heap, where the list keeps it.
    fn kept(self: What, alloc: std.mem.Allocator) !What {
        return switch (self) {
            .tag => |tag| .{ .tag = .{ .name = try alloc.dupe(u8, tag.name), .lower = try std.ascii.allocLowerString(alloc, tag.name) } },
            .tag_ns => |tag| .{ .tag_ns = .{ .namespace = if (tag.namespace) |uri| try alloc.dupe(u8, uri) else null, .local = try alloc.dupe(u8, tag.local) } },
            .classes => |classes| .{ .classes = try alloc.dupe(u8, classes) },
            .name => |own| .{ .name = try alloc.dupe(u8, own) },
            .global => |own| .{ .global = try alloc.dupe(u8, own) },
            else => self,
        };
    }

    fn has(self: What, doc: *const Dom, id: NodeId, n: *const Node) bool {
        if (self == .child_nodes) return true;
        if (n.kind != .element) return false;
        switch (self) {
            .tag => |tag| return eql(u8, tag.name, "*") or dom_names.isQualifiedName(n, if (dom_names.foldsCase(n)) tag.lower else tag.name),
            .tag_ns => |tag| {
                if (!eql(u8, tag.local, "*") and !eql(u8, tag.local, dom_names.localName(n))) return false;
                const own = dom_names.namespaceOf(n) orelse return tag.namespace == null;
                const wanted = tag.namespace orelse return false;
                return eql(u8, wanted, "*") or eql(u8, wanted, own);
            },
            .classes => |classes| {
                var wanted = std.mem.tokenizeAny(u8, classes, " \t\n\r\x0c");
                if (wanted.peek() == null or n.attrs.items.len == 0) return false;
                while (wanted.next()) |class| if (!doc.classListContains(id, class)) return false;
                return true;
            },
            .name => |own| return dom_names.isHtml(n) and eql(u8, doc.getAttribute(id, "name") orelse return false, own),
            .global => |own| return named_globals.isNamed(doc, id, own),
            .of_document => |which| return which.has(doc, id),
            .options => {
                if (!dom_names.isHtml(n) or !eql(u8, n.tag, "option")) return false;
                const parent = doc.get(n.parent) orelse return false;
                const above = if (eql(u8, parent.tag, "optgroup")) doc.get(parent.parent) orelse return false else parent;
                return dom_names.isHtml(above) and eql(u8, above.tag, "select");
            },
            else => return true,
        }
    }
};

pub const List = struct {
    pub const names: internal.Names = .{ .get = getListed, .list = listNames };

    what: What,
    /// The object of the node whose tree this shows, which it keeps.
    root: ?*JsObject = null,
    root_id: NodeId = none,
    /// The nodes, as of `version` of the tree.
    ids: std.ArrayListUnmanaged(NodeId) = .empty,
    version: ?u64 = null,
    fixed: []const Value = &.{},
};

const NodeLists = internal.Slot(List, "NodeList");
const Collections = internal.Slot(List, "HTMLCollection");

/// The node whose tree a live list shows.
pub fn nodeOf(val: Value) ?NodeId {
    const list = listOf(val) orelse return null;
    return if (list.root_id == none) null else list.root_id;
}

fn listOf(val: Value) ?*List {
    return NodeLists.of(val) orelse Collections.of(val);
}

pub fn isNodeList(val: Value) bool {
    return NodeLists.of(val) != null;
}

pub fn isCollection(val: Value) bool {
    return Collections.of(val) != null;
}

/// The `select` whose options `val` lists.
pub fn optionsOwner(val: Value) ?NodeId {
    const list = Collections.of(val) orelse return null;
    return if (list.what == .options) list.root_id else null;
}

fn stateOfThis(it: *const Call) !*List {
    return switch (it.place.interface) {
        .NodeList => NodeLists.of(it.this),
        .HTMLCollection => Collections.of(it.this),
        else => unreachable,
    } orelse it.illegal();
}

/// The nodes of a live list, found again if the tree has changed since.
fn idsOf(bridge: *Bridge, list: *List) ![]const NodeId {
    const doc = bridge.dom;
    const version = if (list.what.dependsOnAttributes()) doc.nodes.generation else doc.nodes.generation -% doc.nodes.attribute_changes;
    if (list.version == version) return list.ids.items;
    const vm = &bridge.js.inner;
    const alloc = vm.heap.alloc();
    list.version = null;
    list.ids.clearRetainingCapacity();
    if (list.what == .selected_options) {
        var next = dom_runtime_mod.forms.nextOption(doc, list.root_id, null);
        var looked: usize = 1;
        while (next) |id| : (next = dom_runtime_mod.forms.nextOption(doc, list.root_id, id)) looked += 1;
        try vm.chargeElements(16 * looked);
        next = dom_runtime_mod.forms.nextChosen(doc, list.root_id, null);
        while (next) |id| : (next = dom_runtime_mod.forms.nextChosen(doc, list.root_id, id)) try list.ids.append(alloc, id);
        return list.ids.items;
    }
    if (list.what == .labels) {
        const looked = try labels.find(doc, alloc, list.root_id, &list.ids);
        list.version = version;
        try vm.chargeElements(16 * looked);
        return list.ids.items;
    }
    const only_children = list.what == .child_nodes or list.what == .children;
    var steps: usize = 0;
    var cur = doc.get(list.root_id).?.first_child;
    var walk = doc.nodes.walk();
    while (cur != none) {
        steps += 1;
        const n = walk.get(cur).?;
        if (list.what.has(doc, cur, n)) try list.ids.append(alloc, cur);
        cur = if (only_children) n.next_sibling else nextInTree(&walk, list.root_id, cur);
    }
    list.version = version;
    // A class or a name is compared with text of the page.
    try vm.chargeElements(steps * @as(usize, if (list.what.dependsOnAttributes()) 16 else 8));
    return list.ids.items;
}

/// The node after `id` in the tree below `top`. `doc` is a `Dom`, or a `NodeTable.Walk` of one.
pub fn nextInTree(doc: anytype, top: NodeId, id: NodeId) NodeId {
    const n = doc.get(id).?;
    if (n.first_child != none) return n.first_child;
    var cur = id;
    while (cur != top and cur != none) {
        const c = doc.get(cur).?;
        if (c.next_sibling != none) return c.next_sibling;
        cur = c.parent;
    }
    return none;
}

pub fn length(bridge: *Bridge, list: *List) !usize {
    return if (list.what == .fixed) list.fixed.len else (try idsOf(bridge, list)).len;
}

fn at(bridge: *Bridge, list: *List, i: usize) !?Value {
    if (list.what == .fixed) return if (i < list.fixed.len) list.fixed[i] else null;
    if (i == 0) {
        // A loop that empties an element asks for nothing else.
        const first = bridge.dom.get(list.root_id).?.first_child;
        const id = switch (list.what) {
            .child_nodes => first,
            .children => tree_reading.elementAmong(bridge.dom, first, .next),
            else => null,
        };
        if (id) |found| return if (found == none) null else try bridge.wrapNode(found);
    }
    const ids = try idsOf(bridge, list);
    return if (i < ids.len) try bridge.wrapNode(ids[i]) else null;
}

/// The element that a collection has under a name: the first with it as its `id` or, in HTML, `name`.
fn named(bridge: *Bridge, list: *List, name: []const u8) !NodeId {
    if (name.len == 0) return none;
    const doc = bridge.dom;
    const ids = try idsOf(bridge, list);
    try bridge.js.inner.chargeElements(4 * ids.len);
    for (ids) |id| {
        if (eql(u8, doc.getAttribute(id, "id") orelse "", name)) return id;
        if (dom_names.isHtml(doc.get(id).?) and eql(u8, doc.getAttribute(id, "name") orelse "", name)) return id;
    }
    return none;
}

pub fn listed(key: []const u8, val: Value, enumerable: bool) Property {
    return .{ .key = key, .val = val, .writable = false, .enumerable = enumerable, .configurable = true };
}

fn getListed(vm: *Vm, obj: *const JsObject, key: []const u8) js_mod.Error!?Property {
    const this = Value{ .object = @constCast(obj) };
    const list = listOf(this).?;
    const bridge = owners.bridgeOf(vm, obj);
    if (js_mod.objects.arrayIndex(key)) |i| {
        const val = at(bridge, list, i) catch |err| return vm.mapNativeError(err);
        return listed(key, val orelse return null, true);
    }
    if (Collections.of(this) == null) return null;
    // What a collection inherits comes first.
    if (obj.proto) |proto| if (try vm.find(proto, key) != null) return null;
    const id = named(bridge, list, key) catch |err| return vm.mapNativeError(err);
    if (id == none) return null;
    return listed(key, bridge.wrapNode(id) catch |err| return vm.mapNativeError(err), false);
}

pub fn listIndices(vm: *Vm, out: *js_mod.value.JsArray, count: usize) js_mod.Error!void {
    for (0..count) |i| {
        var buf: [20]u8 = undefined;
        const key = std.fmt.bufPrint(&buf, "{d}", .{i}) catch unreachable;
        try out.items.append(vm.heap.alloc(), .{ .string = try vm.heap.newString(key) });
    }
}

fn listNames(vm: *Vm, obj: *const JsObject, out: *js_mod.value.JsArray) js_mod.Error!void {
    const this = Value{ .object = @constCast(obj) };
    const list = listOf(this).?;
    const bridge = owners.bridgeOf(vm, obj);
    const count = length(bridge, list) catch |err| return vm.mapNativeError(err);
    try vm.chargeElements(16 * count);
    try listIndices(vm, out, count);
    if (Collections.of(this) == null) return;
    var seen: std.StringHashMapUnmanaged(void) = .empty;
    defer seen.deinit(vm.backing);
    const doc = bridge.dom;
    for (idsOf(bridge, list) catch |err| return vm.mapNativeError(err)) |id| {
        const by_name = if (dom_names.isHtml(doc.get(id).?)) doc.getAttribute(id, "name") else null;
        for ([_]?[]const u8{ doc.getAttribute(id, "id"), by_name }) |maybe| {
            const name = maybe orelse continue;
            if (name.len == 0 or js_mod.objects.arrayIndex(name) != null or (try seen.getOrPut(vm.backing, name)).found_existing) continue;
            if (obj.getOwnProp(name) != null) continue;
            if (obj.proto) |proto| if (try vm.find(proto, name) != null) continue;
            try out.items.append(vm.heap.alloc(), .{ .string = try vm.heap.newString(name) });
        }
    }
}

fn newList(bridge: *Bridge, interface: @import("interface_names.zig").Interface, state: List) !*JsObject {
    const vm = &bridge.js.inner;
    const proto = try bridge.interfacePrototype(interface);
    const made = if (interface == .NodeList) try NodeLists.create(vm, proto, state) else try Collections.create(vm, proto, state);
    return made.object;
}

/// A list of nodes that stays as it is.
pub fn fixedList(bridge: *Bridge, objects: []const Value) !Value {
    return .{ .object = try newList(bridge, .NodeList, .{ .what = .fixed, .fixed = objects }) };
}

pub fn labelsList(bridge: *Bridge, control: *JsObject, id: NodeId) !*JsObject {
    return newList(bridge, .NodeList, .{ .what = .labels, .root = control, .root_id = id });
}

pub fn childNodes(it: *Call) !Value {
    const state = try node_state.stateOf(it.bridge, it.object());
    if (state.child_nodes == null) state.child_nodes = try newList(it.bridge, .NodeList, .{ .what = .child_nodes, .root = it.object(), .root_id = it.id });
    return .{ .object = state.child_nodes.? };
}

pub fn children(it: *Call) !Value {
    return .{ .object = try childrenObject(it) };
}

fn childrenObject(it: *Call) !*JsObject {
    const state = try node_state.stateOf(it.bridge, it.object());
    if (state.children == null) state.children = try newList(it.bridge, .HTMLCollection, .{ .what = .children, .root = it.object(), .root_id = it.id });
    return state.children.?;
}

pub fn childrenOf(it: *Call) !*List {
    return Collections.of(.{ .object = try childrenObject(it) }).?;
}

/// The one live list of this kind that the document of `this` has.
pub fn ofDocument(comptime which: OfDocument) members.Fn {
    return struct {
        fn get(it: *Call) anyerror!Value {
            const kept = (try documents.keptOf(it.bridge, it.object())).lists.getPtr(which);
            if (kept.* == null) kept.* = try newList(it.bridge, .HTMLCollection, .{ .what = .{ .of_document = which }, .root = it.object(), .root_id = it.id });
            return .{ .object = kept.*.? };
        }
    }.get;
}

/// The live list of what is below `this`. Asking again gives the same one, as long as it is
/// among the latest.
pub fn below(it: *Call, what: What) !Value {
    return try belowNode(it.bridge, it.object(), it.id, what);
}

/// The elements of the page that are a global variable of this name together.
pub fn globalsNamed(bridge: *Bridge, name: []const u8) !Value {
    const page = try bridge.wrapNode(bridge.dom.root);
    return try belowNode(bridge, page.object, bridge.dom.root, .{ .global = name });
}

fn belowNode(bridge: *Bridge, node: *JsObject, id: NodeId, what: What) !Value {
    const state = try node_state.stateOf(bridge, node);
    for (state.lists) |slot| {
        const obj = slot orelse continue;
        if (listOf(.{ .object = obj }).?.what.isSame(what)) return .{ .object = obj };
    }
    const kept = try what.kept(bridge.js.inner.heap.alloc());
    const made = try newList(bridge, switch (what) {
        .name => .NodeList,
        .options => .HTMLOptionsCollection,
        else => .HTMLCollection,
    }, .{ .what = kept, .root = node, .root_id = id });
    state.lists[state.next_list] = made;
    state.next_list = (state.next_list + 1) % @as(u8, @intCast(state.lists.len));
    return .{ .object = made };
}

fn listLength(it: *Call) !Value {
    const list = try stateOfThis(it);
    return number(try length(it.bridge, list));
}

fn item(it: *Call) !Value {
    const list = try stateOfThis(it);
    return try at(it.bridge, list, try it.index(0)) orelse .null_val;
}

fn namedItem(it: *Call) !Value {
    const list = try stateOfThis(it);
    const name = try it.text(0);
    return try it.wrap(try named(it.bridge, list, name));
}

/// Lists have these from `Array.prototype`.
pub fn addArrayMethods(vm: *Vm, proto: *JsObject, names: []const []const u8) !void {
    for (names) |name| {
        const own = vm.realm.array_proto.getOwnProp(name) orelse continue;
        try proto.set(vm.heap.alloc(), name, own.val);
    }
}

pub fn addIterator(vm: *Vm, proto: *JsObject) !void {
    const values = vm.realm.array_proto.getOwnSymbolProp(vm.sym_iterator) orelse return;
    _ = try proto.defineSymbolProperty(vm.heap.alloc(), vm.sym_iterator, .hidden(values.val));
}
