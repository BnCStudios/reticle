//! Changes of the tree. Every one is checked before anything moves, so a refused one changes
//! nothing.

const std = @import("std");
const attribute_nodes = @import("attribute_nodes.zig");
const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const character_data = @import("character_data.zig");
const members = @import("members.zig");
const node_lists = @import("node_lists.zig");
const tree_reading = @import("tree_reading.zig");

const Bridge = bridge_mod.Bridge;
const Call = members.Call;
const InsertPosition = dom_runtime_mod.InsertPosition;
const NodeId = dom_runtime_mod.NodeId;
const Value = js_mod.Value;
const accessor = members.accessor;
const method = members.method;
const none = dom_runtime_mod.none;

pub const node: []const members.Member = &.{
    accessor("nodeValue", character_data.nodeValue, character_data.setNodeValue),
    method("appendChild", 1, appendChild),
    method("cloneNode", 0, cloneNode),
    method("insertBefore", 2, insertBefore),
    method("normalize", 0, normalize),
    method("removeChild", 1, removeChild),
    method("replaceChild", 2, replaceChild),
};

/// Of nodes that have children.
pub const parent: []const members.Member = &.{
    method("append", 0, append),
    method("prepend", 0, prepend),
    method("replaceChildren", 0, replaceChildren),
};

/// Of nodes that can be a child.
pub const child: []const members.Member = &.{
    method("after", 0, after),
    method("before", 0, before),
    method("remove", 0, remove),
    method("replaceWith", 0, replaceWith),
};

pub const element: []const members.Member = &.{
    method("insertAdjacentElement", 2, insertAdjacentElement),
    method("insertAdjacentText", 2, insertAdjacentText),
};

pub fn install(self: *Bridge) !void {
    const vm = &self.js.inner;
    self.element_proto = try vm.heap.newObject(vm.object_proto);
}

/// The node to insert that is given for argument `i`, or null for anything else.
fn newNode(it: *Call, i: usize) !?NodeId {
    if (attribute_nodes.nameOfAttribute(it.arg(i))) |name| {
        return it.fail("HierarchyRequestError", "Nodes of type '{s}' may not be inserted inside nodes of type '{s}'.", .{ name, (try tree_reading.nameOf(it, it.id)).string.bytes });
    }
    return it.optionalNode(i);
}

/// Throws if `new` cannot be put into `top` before `next`.
fn check(it: *Call, top: NodeId, new: NodeId, next: NodeId, replaced: NodeId) !void {
    return checkAll(it, top, &.{new}, next, replaced);
}

/// The same for nodes that go there one after the other.
fn checkAll(it: *Call, top: NodeId, new: []const NodeId, next: NodeId, replaced: NodeId) !void {
    const obstacle = it.dom().obstacleOf(top, new, next, replaced) orelse return;
    const name = "HierarchyRequestError";
    return switch (obstacle) {
        .no_parent => it.fail(name, "This node type does not support this method.", .{}),
        .contains_parent => it.fail(name, "The new child element contains the parent.", .{}),
        .wrong_kind => |id| it.fail(name, "Nodes of type '{s}' may not be inserted inside nodes of type '{s}'.", .{ (try tree_reading.nameOf(it, id)).string.bytes, (try tree_reading.nameOf(it, top)).string.bytes }),
        .second_element => it.fail(name, "Only one element on document allowed.", .{}),
        .second_doctype => it.fail(name, "Only one doctype on document allowed.", .{}),
        .doctype_after_element => it.fail(name, "Can't insert a doctype after the root element.", .{}),
        .element_before_doctype => it.fail(name, "Can't insert an element before a doctype.", .{}),
    };
}

/// Tells what has the focus that `id` goes. That can run script, after which `false` says to
/// look at everything again.
fn leaveFocus(it: *Call, id: NodeId, which: enum { itself, children }) !bool {
    const active = it.dom().active_element;
    try it.bridge.leaveFocus(id, if (which == .itself) .itself else .children);
    return it.dom().active_element == active;
}

/// Moves `new` into `top` before `next`, or to its end.
fn insert(it: *Call, top: NodeId, new: NodeId, next: NodeId) !void {
    try check(it, top, new, next, none);
    if (!try leaveFocus(it, new, .itself)) {
        try check(it, top, new, next, none);
        if (next != none and it.dom().get(next).?.parent != top) return;
    }
    try it.dom().insertBefore(top, new, next);
}

/// Takes `id` out of its parent, if it has one.
pub fn detach(it: *Call, id: NodeId) !void {
    if (it.dom().get(id).?.parent == none) return;
    _ = try leaveFocus(it, id, .itself);
    const top = it.dom().get(id).?.parent;
    if (top != none) _ = try it.dom().removeChild(top, id);
}

fn finish(it: *Call) !void {
    it.dom().findLandmarks();
}

fn appendChild(it: *Call) !Value {
    const new = try newNode(it, 0) orelse return it.wrongType(0, "Node");
    try insert(it, it.id, new, none);
    try finish(it);
    return it.arg(0);
}

fn insertBefore(it: *Call) !Value {
    const new = try newNode(it, 0) orelse return it.wrongType(0, "Node");
    const next = if (it.arg(1).isNullish()) none else try it.nodeArg(1);
    try check(it, it.id, new, next, none);
    if (next != none and it.dom().get(next).?.parent != it.id) {
        return it.fail("NotFoundError", "The node before which the new node is to be inserted is not a child of this node.", .{});
    }
    try insert(it, it.id, new, next);
    try finish(it);
    return it.arg(0);
}

fn replaceChild(it: *Call) !Value {
    const new = try newNode(it, 0) orelse return it.wrongType(0, "Node");
    const old = try it.nodeArg(1);
    const doc = it.dom();
    try check(it, it.id, new, doc.get(old).?.next_sibling, old);
    const gone = "The node to be replaced is not a child of this node.";
    if (doc.get(old).?.parent != it.id) return it.fail("NotFoundError", gone, .{});
    if (new != old) {
        const calm = try leaveFocus(it, new, .itself) and try leaveFocus(it, old, .itself);
        if (!calm) {
            try check(it, it.id, new, doc.get(old).?.next_sibling, old);
            if (doc.get(old).?.parent != it.id) return it.fail("NotFoundError", gone, .{});
        }
        _ = try doc.replaceChild(it.id, new, old);
    }
    try finish(it);
    return it.arg(1);
}

fn removeChild(it: *Call) !Value {
    const is_attribute = attribute_nodes.isAttribute(it.arg(0));
    const old = if (is_attribute) none else try it.nodeArg(0);
    if (is_attribute or it.dom().get(old).?.parent != it.id) return it.fail("NotFoundError", "The node to be removed is not a child of this node.", .{});
    try detach(it, old);
    try finish(it);
    return it.arg(0);
}

fn remove(it: *Call) !Value {
    try detach(it, it.id);
    try finish(it);
    return .undefined;
}

/// The nodes that the arguments stand for. Text becomes a node.
const Given = struct {
    ids: std.ArrayList(NodeId) = .empty,

    fn read(it: *Call) !Given {
        var self: Given = .{};
        errdefer self.deinit(it);
        try self.ids.ensureTotalCapacity(it.bridge.allocator, it.args.len);
        try it.vm.chargeElements(4 * it.args.len);
        for (0..it.args.len) |i| {
            const id = try newNode(it, i) orelse try it.dom().createTextNode(try it.text(i));
            // Given twice, a node ends up in the later place.
            if (std.mem.indexOfScalar(NodeId, self.ids.items, id)) |earlier| _ = self.ids.orderedRemove(earlier);
            self.ids.appendAssumeCapacity(id);
        }
        return self;
    }

    fn deinit(self: *Given, it: *Call) void {
        self.ids.deinit(it.bridge.allocator);
    }

    fn has(self: *const Given, id: NodeId) bool {
        return std.mem.indexOfScalar(NodeId, self.ids.items, id) != null;
    }

    /// Puts them into `top` before `next`, which is none of them.
    fn insertInto(self: *const Given, it: *Call, top: NodeId, next: NodeId) !void {
        try checkAll(it, top, self.ids.items, next, none);
        for (self.ids.items) |id| {
            // A listener that `insert` calls can have moved it.
            const place = if (next != none and it.dom().get(next).?.parent != top) none else next;
            try insert(it, top, id, place);
        }
    }

    /// The closest sibling of `from` in the direction of `field` that is not one of them.
    fn sibling(self: *const Given, it: *Call, from: NodeId, comptime field: enum { prev_sibling, next_sibling }) NodeId {
        var cur = @field(it.dom().get(from).?, @tagName(field));
        while (cur != none and self.has(cur)) cur = @field(it.dom().get(cur).?, @tagName(field));
        return cur;
    }
};

fn append(it: *Call) !Value {
    var given = try Given.read(it);
    defer given.deinit(it);
    try given.insertInto(it, it.id, none);
    try finish(it);
    return .undefined;
}

fn prepend(it: *Call) !Value {
    var given = try Given.read(it);
    defer given.deinit(it);
    const first = it.node().first_child;
    try given.insertInto(it, it.id, if (first != none and given.has(first)) given.sibling(it, first, .next_sibling) else first);
    try finish(it);
    return .undefined;
}

fn replaceChildren(it: *Call) !Value {
    var given = try Given.read(it);
    defer given.deinit(it);
    // As in Chrome, what the document has now counts, although it goes.
    try checkAll(it, it.id, given.ids.items, none, none);
    _ = try leaveFocus(it, it.id, .children);
    while (it.node().first_child != none) {
        try it.vm.chargeElements(4);
        _ = try it.dom().removeChild(it.id, it.node().first_child);
    }
    try given.insertInto(it, it.id, none);
    try finish(it);
    return .undefined;
}

fn before(it: *Call) !Value {
    if (it.node().parent == none) return .undefined;
    var given = try Given.read(it);
    defer given.deinit(it);
    const top = it.node().parent;
    if (top == none) return .undefined;
    const previous = given.sibling(it, it.id, .prev_sibling);
    var next = if (previous == none) it.dom().get(top).?.first_child else it.dom().get(previous).?.next_sibling;
    if (next != none and given.has(next)) next = given.sibling(it, next, .next_sibling);
    try given.insertInto(it, top, next);
    try finish(it);
    return .undefined;
}

fn after(it: *Call) !Value {
    if (it.node().parent == none) return .undefined;
    var given = try Given.read(it);
    defer given.deinit(it);
    const top = it.node().parent;
    if (top == none) return .undefined;
    try given.insertInto(it, top, given.sibling(it, it.id, .next_sibling));
    try finish(it);
    return .undefined;
}

fn replaceWith(it: *Call) !Value {
    if (it.node().parent == none) return .undefined;
    var given = try Given.read(it);
    defer given.deinit(it);
    const top = it.node().parent;
    if (top == none) return .undefined;
    const next = given.sibling(it, it.id, .next_sibling);
    try checkAll(it, top, given.ids.items, next, it.id);
    if (!given.has(it.id)) try detach(it, it.id);
    try given.insertInto(it, top, next);
    try finish(it);
    return .undefined;
}

fn cloneNode(it: *Call) !Value {
    const deep = it.arg(0).isTruthy();
    return switch (it.node().extendedKind()) {
        .document => it.fail("NotSupportedError", "Copying a document is not supported.", .{}),
        .shadow_root => it.fail("NotSupportedError", "ShadowRoot nodes are not clonable.", .{}),
        else => try it.wrap(try copy(it, it.id, deep)),
    };
}

pub fn copy(it: *Call, id: NodeId, deep: bool) !NodeId {
    const had = it.dom().nodes.items.len;
    const made = try it.dom().cloneNode(id, deep);
    try it.vm.chargeElements(16 * (it.dom().nodes.items.len - had));
    return made;
}

/// Joins texts next to each other and drops empty ones.
fn normalize(it: *Call) !Value {
    const doc = it.dom();
    const allocator = it.bridge.allocator;
    var joined: std.ArrayList(u8) = .empty;
    defer joined.deinit(allocator);
    var steps: usize = 0;
    var cur = node_lists.nextInTree(doc, it.id, it.id);
    while (cur != none) {
        steps += 1;
        const n = doc.get(cur).?;
        if (n.kind != .text) {
            cur = node_lists.nextInTree(doc, it.id, cur);
            continue;
        }
        const first = cur;
        if (n.text.len == 0) {
            cur = node_lists.nextInTree(doc, it.id, first);
            _ = try doc.removeChild(n.parent, first);
            continue;
        }
        joined.clearRetainingCapacity();
        try joined.appendSlice(allocator, n.text);
        while (doc.get(doc.get(first).?.next_sibling)) |next| {
            if (next.kind != .text) break;
            steps += 1;
            try joined.appendSlice(allocator, next.text);
            _ = try doc.removeChild(next.parent, doc.get(first).?.next_sibling);
        }
        try it.vm.chargeBytes(joined.items.len);
        cur = node_lists.nextInTree(doc, it.id, first);
        if (joined.items.len != doc.get(first).?.text.len) try doc.setTextContent(first, joined.items);
    }
    try it.vm.chargeElements(8 * steps);
    return .undefined;
}

pub fn position(it: *Call, raw: []const u8) !InsertPosition {
    return InsertPosition.parse(raw) orelse
        it.fail("SyntaxError", "The value provided ('{s}') is not one of 'beforeBegin', 'afterBegin', 'beforeEnd', or 'afterEnd'.", .{raw});
}

/// Puts `new` next to or into `this`. False when it would go beside a node without a parent.
fn insertAdjacent(it: *Call, where: InsertPosition, new: NodeId) !bool {
    const n = it.node();
    switch (where) {
        .afterbegin => try insert(it, it.id, new, n.first_child),
        .beforeend => try insert(it, it.id, new, none),
        .beforebegin, .afterend => {
            if (n.parent == none) return false;
            try insert(it, n.parent, new, if (where == .beforebegin) it.id else n.next_sibling);
        },
    }
    try finish(it);
    return true;
}

fn insertAdjacentElement(it: *Call) !Value {
    const where_text = try it.text(0);
    const new = try it.elementArg(1);
    const where = try position(it, where_text);
    return if (try insertAdjacent(it, where, new)) it.arg(1) else .null_val;
}

fn insertAdjacentText(it: *Call) !Value {
    const where_text = try it.text(0);
    const new = try it.text(1);
    const where = try position(it, where_text);
    _ = try insertAdjacent(it, where, try it.dom().createTextNode(new));
    return .undefined;
}
