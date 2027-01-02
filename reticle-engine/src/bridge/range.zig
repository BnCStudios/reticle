//! `AbstractRange`, `Range` and `StaticRange`. Where a range is, and how the changes of the tree move
//! it, the document knows. An attribute is no node there, so a range at one is only known here: it is
//! always empty.

const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const attribute_nodes = @import("attribute_nodes.zig");
const content = @import("content.zig");
const dom_exception = @import("dom_exception.zig");
const host_fn_mod = @import("host_fn.zig");
const members_mod = @import("members.zig");
const node_lists = @import("node_lists.zig");
const xml = @import("xml.zig");
const Numbered = @import("numbered.zig").Numbered;

const Bridge = bridge_mod.Bridge;
const Call = members_mod.Call;
const JsObject = js_mod.value.JsObject;
const Native = dom_runtime_mod.Range;
const NodeId = dom_runtime_mod.NodeId;
const Value = js_mod.Value;
const boolean = members_mod.boolean;
const constant = members_mod.constant;
const getter = members_mod.getter;
const method = members_mod.method;
const none = dom_runtime_mod.none;
const number = members_mod.number;
const selection_mod = dom_runtime_mod.selection;

const State = struct {
    /// The address of its `Native`. A collection would follow a pointer.
    native: usize,
    /// The attribute that it is at, whatever `native` says, or `undefined`.
    attribute: Value = .undefined,

    /// Script gets from a range to the nodes that it is in.
    pub fn trace(self: *State, visitor: *js_mod.Tracer) void {
        const range = self.ptr();
        if (range.nodes == null) return;
        visitor.noteForHost(range.startContainer());
        visitor.noteForHost(range.endContainer());
    }

    fn ptr(self: *const State) *Native {
        return @ptrFromInt(self.native);
    }
};

const Static = struct {
    start: Value,
    start_offset: u32,
    end: Value,
    end_offset: u32,
};

const Ranges = js_mod.internal.Slot(State, "Range");
const Statics = js_mod.internal.Slot(Static, "StaticRange");

pub const Entry = struct {
    id: u64,
    object: *JsObject,
    world: u32,
    native: *Native,

    pub fn deinit(self: *Entry, _: std.mem.Allocator) void {
        if (self.native.script_object == @as(*anyopaque, self.object)) self.native.script_object = null;
        self.native.release();
    }
};

/// The ranges that script has. They follow the tree until a collection finds that it has them no more.
pub const Table = struct {
    entries: Numbered(Entry) = .{},
    /// How many there may be before a collection should look for unused ones.
    due: usize = least_due,

    const least_due = 1024;

    pub fn clear(self: *Table, allocator: std.mem.Allocator) void {
        self.entries.clear(allocator);
        self.due = least_due;
    }

    pub fn forget(self: *Table, allocator: std.mem.Allocator, tracer: *const js_mod.Tracer) void {
        self.entries.forget(allocator, tracer);
        self.due = @max(least_due, 2 * self.entries.items.items.len);
    }
};

pub fn isRange(val: Value) bool {
    return Ranges.of(val) != null;
}

pub fn isStatic(val: Value) bool {
    return Statics.of(val) != null;
}

/// The range of an object, or null for anything else and for one at an attribute.
pub fn nativeAt(val: Value) ?*Native {
    const state = Ranges.of(val) orelse return null;
    return if (state.attribute == .undefined) state.ptr() else null;
}

/// A node that says which window the range is for.
pub fn nodeOf(val: Value) ?NodeId {
    const range = (Ranges.of(val) orelse return null).ptr();
    return if (range.nodes == null) null else range.startContainer();
}

pub const document: []const members_mod.Member = &.{method("createRange", 0, createRange)};

pub const abstract: []const members_mod.Member = &.{
    getter("startContainer", startContainer),
    getter("startOffset", startOffset),
    getter("endContainer", endContainer),
    getter("endOffset", endOffset),
    getter("collapsed", isCollapsed),
};

pub const constants: []const members_mod.Member = &.{
    constant("START_TO_START", 0),
    constant("START_TO_END", 1),
    constant("END_TO_END", 2),
    constant("END_TO_START", 3),
};

pub const range_members: []const members_mod.Member = constants ++ &[_]members_mod.Member{
    getter("commonAncestorContainer", commonAncestorContainer),
    method("setStart", 2, Setter(Native.setStart, .start).call),
    method("setEnd", 2, Setter(Native.setEnd, .end).call),
    method("setStartBefore", 1, BesideSetter(Native.setStartBefore, .start).call),
    method("setStartAfter", 1, BesideSetter(Native.setStartAfter, .start).call),
    method("setEndBefore", 1, BesideSetter(Native.setEndBefore, .end).call),
    method("setEndAfter", 1, BesideSetter(Native.setEndAfter, .end).call),
    method("collapse", 0, collapse),
    method("selectNode", 1, BesideSetter(Native.selectNode, .both).call),
    method("selectNodeContents", 1, selectNodeContents),
    method("compareBoundaryPoints", 2, compareBoundaryPoints),
    method("deleteContents", 0, deleteContents),
    method("extractContents", 0, extractContents),
    method("cloneContents", 0, cloneContents),
    method("insertNode", 1, insertNode),
    method("surroundContents", 1, surroundContents),
    method("cloneRange", 0, cloneRange),
    method("detach", 0, detach),
    method("isPointInRange", 2, isPointInRange),
    method("comparePoint", 2, comparePoint),
    method("intersectsNode", 1, intersectsNode),
    method("createContextualFragment", 1, createContextualFragment),
    method("toString", 0, toString),
};

/// The object of this world for a range. Takes one use of it.
pub fn wrap(self: *Bridge, native: *Native) !Value {
    if (self.world == 0) {
        if (native.script_object) |object| {
            native.release();
            return .{ .object = @ptrCast(@alignCast(object)) };
        }
    } else for (self.shared.ranges.entries.items.items) |entry| if (entry.native == native and entry.world == self.world) {
        native.release();
        return .{ .object = entry.object };
    };
    const proto = self.interfacePrototype(.Range) catch |err| {
        native.release();
        return err;
    };
    return make(self, proto, native);
}

fn make(self: *Bridge, proto: *JsObject, native: *Native) !Value {
    errdefer native.release();
    const table = &self.shared.ranges;
    self.hurryWhenFull(table.entries.items.items.len, table.due);
    const made = try Ranges.create(&self.js.inner, proto, .{ .native = @intFromPtr(native) });
    _ = try table.entries.add(self.allocator, .{ .id = table.entries.next_id, .object = made.object, .world = self.world, .native = native });
    if (self.world == 0) native.script_object = made.object;
    return made;
}

/// `new Range()`.
pub fn construct(self: *Bridge, proto: *JsObject) !Value {
    return make(self, proto, try self.dom.createRange());
}

fn createRange(it: *Call) !Value {
    return wrap(it.bridge, try Native.create(it.dom(), it.id));
}

/// What a dictionary for `StaticRange` says.
pub fn constructStatic(self: *Bridge, proto: *JsObject, args: []const Value) !Value {
    const vm = &self.js.inner;
    const given = if (args.len > 0) args[0] else .undefined;
    if (!given.isObjectLike()) return refuse(self, "1 argument required, and it has to be a 'StaticRangeInit'.");
    var read: [4]Value = undefined;
    // In the order of their names, as Web IDL reads them.
    for (&read, [_][]const u8{ "endContainer", "endOffset", "startContainer", "startOffset" }) |*val, name| {
        val.* = try vm.getNamed(given, name);
        if (val.* == .undefined) return refuse(self, "A required member of 'StaticRangeInit' is not there.");
        const is_node = host_fn_mod.extractNodeId(val.*) != null or attribute_nodes.isAttribute(val.*);
        if (std.mem.endsWith(u8, name, "Container") and !is_node) return refuse(self, "A container is not of type 'Node'.");
        if (std.mem.endsWith(u8, name, "Offset")) val.* = .{ .number = try vm.toNumber(val.*) };
    }
    for ([_]Value{ read[0], read[2] }) |container| {
        const node = self.dom.get(host_fn_mod.extractNodeId(container) orelse none);
        if (node == null or node.?.kind == .doctype)
            return dom_exception.throw(self, "InvalidNodeTypeError", "Failed to construct 'StaticRange': Neither startContainer nor endContainer can be a DocumentType or Attribute node.");
    }
    return try Statics.create(vm, proto, .{ .start = read[2], .start_offset = @bitCast(read[3].toInt32()), .end = read[0], .end_offset = @bitCast(read[1].toInt32()) });
}

fn refuse(self: *Bridge, comptime reason: []const u8) anyerror {
    return self.js.inner.throwJsError("TypeError", "Failed to construct 'StaticRange': " ++ reason);
}

/// A `StaticRange` between two points.
pub fn newStatic(it: *Call, points: *[2]dom_runtime_mod.range.Place) !Value {
    const nodes = it.dom().nodes;
    return try Statics.create(it.vm, try it.bridge.interfacePrototype(.StaticRange), .{
        .start = try it.wrap(points[0].container),
        .start_offset = dom_runtime_mod.range.offsetOf(nodes, &points[0]),
        .end = try it.wrap(points[1].container),
        .end_offset = dom_runtime_mod.range.offsetOf(nodes, &points[1]),
    });
}

/// What a native function gave, for which script pays, or the exception that its error stands for.
pub fn ask(it: *Call, result: anytype) !@typeInfo(@TypeOf(result)).error_union.payload {
    try pay(it);
    return result catch |err| switch (@as(anyerror, err)) {
        error.IndexSizeError => it.fail("IndexSizeError", "The offset is larger than the node's length.", .{}),
        error.InvalidNodeTypeError => it.fail("InvalidNodeTypeError", "The node has no parent, or is of a type that is not supported here.", .{}),
        error.WrongDocumentError => it.fail("WrongDocumentError", "The points are not in the same tree.", .{}),
        error.InvalidStateError => it.fail("InvalidStateError", "The range has a part of a node that is no text, or there is none.", .{}),
        error.HierarchyRequestError => it.fail("HierarchyRequestError", "The operation would yield an incorrect node tree.", .{}),
        else => err,
    };
}

/// Charges for the nodes that were looked at.
fn pay(it: *Call) !void {
    const nodes = it.dom().nodes;
    const steps = nodes.observer_steps;
    if (steps == 0) return;
    nodes.observer_steps = 0;
    try it.vm.chargeElements(4 *| steps);
}

fn stateOf(it: *const Call) *State {
    return Ranges.of(it.this).?;
}

fn nativeOf(it: *const Call) *Native {
    return stateOf(it).ptr();
}

const Side = enum { start, end, both };

/// To be called after points of a range were set that may have been at an attribute, which the other one
/// cannot stay at.
fn leaveAttribute(it: *Call, side: Side) void {
    const state = stateOf(it);
    if (state.attribute == .undefined) return;
    state.attribute = .undefined;
    if (side != .both) state.ptr().collapse(side == .start);
}

/// Puts both points at an attribute, which is in no document and so in no selection.
fn enterAttribute(it: *Call, attribute: Value) void {
    const state = stateOf(it);
    state.attribute = attribute;
    if (state.ptr().selection) |doc| selection_mod.removeAllRanges(doc);
}

fn startContainer(it: *Call) !Value {
    if (Statics.of(it.this)) |static| return static.start;
    const state = stateOf(it);
    return if (state.attribute != .undefined) state.attribute else try it.wrap(state.ptr().startContainer());
}

fn endContainer(it: *Call) !Value {
    if (Statics.of(it.this)) |static| return static.end;
    const state = stateOf(it);
    return if (state.attribute != .undefined) state.attribute else try it.wrap(state.ptr().endContainer());
}

fn startOffset(it: *Call) !Value {
    if (Statics.of(it.this)) |static| return number(static.start_offset);
    const state = stateOf(it);
    const offset = if (state.attribute != .undefined) 0 else state.ptr().startOffset();
    try pay(it);
    return number(offset);
}

fn endOffset(it: *Call) !Value {
    if (Statics.of(it.this)) |static| return number(static.end_offset);
    const state = stateOf(it);
    const offset = if (state.attribute != .undefined) 0 else state.ptr().endOffset();
    try pay(it);
    return number(offset);
}

fn isCollapsed(it: *Call) !Value {
    if (Statics.of(it.this)) |static| return boolean(static.start_offset == static.end_offset and static.start.object == static.end.object);
    const state = stateOf(it);
    return boolean(state.attribute != .undefined or state.ptr().collapsed());
}

fn commonAncestorContainer(it: *Call) !Value {
    const state = stateOf(it);
    return if (state.attribute != .undefined) state.attribute else try it.wrap(state.ptr().commonAncestorContainer());
}

fn Setter(comptime set: anytype, comptime side: Side) type {
    return struct {
        fn call(it: *Call) !Value {
            const node = it.arg(0);
            if (attribute_nodes.isAttribute(node)) {
                if (try it.index(1) > 0) return ask(it, @as(anyerror!Value, error.IndexSizeError));
                enterAttribute(it, node);
                return .undefined;
            }
            const id = try it.nodeArg(0);
            try ask(it, set(nativeOf(it), id, try it.index(1)));
            leaveAttribute(it, side);
            return .undefined;
        }
    };
}

fn BesideSetter(comptime set: anytype, comptime side: Side) type {
    return struct {
        fn call(it: *Call) !Value {
            if (attribute_nodes.isAttribute(it.arg(0))) return ask(it, @as(anyerror!Value, error.InvalidNodeTypeError));
            try ask(it, set(nativeOf(it), try it.nodeArg(0)));
            leaveAttribute(it, side);
            return .undefined;
        }
    };
}

fn selectNodeContents(it: *Call) !Value {
    if (attribute_nodes.isAttribute(it.arg(0))) {
        enterAttribute(it, it.arg(0));
        return .undefined;
    }
    try ask(it, nativeOf(it).selectNodeContents(try it.nodeArg(0)));
    leaveAttribute(it, .both);
    return .undefined;
}

fn collapse(it: *Call) !Value {
    if (stateOf(it).attribute == .undefined) nativeOf(it).collapse(it.arg(0).isTruthy());
    return .undefined;
}

fn orderValue(order: std.math.Order) Value {
    return number(@as(i8, switch (order) {
        .lt => -1,
        .eq => 0,
        .gt => 1,
    }));
}

fn compareBoundaryPoints(it: *Call) !Value {
    const given: u16 = @truncate(try it.index(0));
    const other = Ranges.of(it.arg(1)) orelse return it.wrongType(1, "Range");
    if (given > 3) return it.fail("NotSupportedError", "The comparison method provided must be one of 'START_TO_START', 'START_TO_END', 'END_TO_END', or 'END_TO_START'.", .{});
    const own = stateOf(it);
    if (own.attribute != .undefined or other.attribute != .undefined) {
        if (isSameObject(own.attribute, other.attribute)) return number(0);
        return ask(it, @as(anyerror!Value, error.WrongDocumentError));
    }
    return orderValue(try ask(it, own.ptr().compareBoundaryPoints(@fromBackingInt(given), other.ptr())));
}

fn isSameObject(a: Value, b: Value) bool {
    return a == .object and b == .object and a.object == b.object;
}

fn comparePoint(it: *Call) !Value {
    const own = stateOf(it);
    if (attribute_nodes.isAttribute(it.arg(0))) {
        const offset = try it.index(1);
        if (!isSameObject(own.attribute, it.arg(0))) return ask(it, @as(anyerror!Value, error.WrongDocumentError));
        return if (offset > 0) ask(it, @as(anyerror!Value, error.IndexSizeError)) else number(0);
    }
    const id = try it.nodeArg(0);
    const offset = try it.index(1);
    if (own.attribute != .undefined) return ask(it, @as(anyerror!Value, error.WrongDocumentError));
    return orderValue(try ask(it, own.ptr().comparePoint(id, offset)));
}

fn isPointInRange(it: *Call) !Value {
    const own = stateOf(it);
    if (attribute_nodes.isAttribute(it.arg(0))) {
        const offset = try it.index(1);
        if (!isSameObject(own.attribute, it.arg(0))) return boolean(false);
        return if (offset > 0) ask(it, @as(anyerror!Value, error.IndexSizeError)) else boolean(true);
    }
    const id = try it.nodeArg(0);
    const offset = try it.index(1);
    if (own.attribute != .undefined) return boolean(false);
    return boolean(try ask(it, own.ptr().isPointInRange(id, offset)));
}

fn intersectsNode(it: *Call) !Value {
    const own = stateOf(it);
    if (attribute_nodes.isAttribute(it.arg(0))) return boolean(isSameObject(own.attribute, it.arg(0)));
    const id = try it.nodeArg(0);
    if (own.attribute != .undefined) return boolean(false);
    return boolean(try ask(it, own.ptr().intersectsNode(id)));
}

/// Tells what has the focus that it goes, when it is in a range whose contents go.
pub fn leaveFocus(it: *Call, native: *Native) !void {
    const doc = it.dom();
    var node = doc.active_element;
    if (node == none) return;
    const root = doc.rootOfTree(native.startContainer());
    while (doc.rootOfTree(node) != root) node = doc.shadowHost(doc.rootOfTree(node)) orelse return;
    if (native.contains(node)) try it.bridge.leaveFocus(node, .itself);
}

fn deleteContents(it: *Call) !Value {
    if (stateOf(it).attribute != .undefined) return .undefined;
    try leaveFocus(it, nativeOf(it));
    try ask(it, nativeOf(it).deleteContents(it.dom()));
    return .undefined;
}

fn emptyFragment(it: *Call) !Value {
    return try it.wrap(try it.dom().createDocumentFragment());
}

fn extractContents(it: *Call) !Value {
    if (stateOf(it).attribute != .undefined) return emptyFragment(it);
    try leaveFocus(it, nativeOf(it));
    return try copied(it, Native.extractContents);
}

fn cloneContents(it: *Call) !Value {
    if (stateOf(it).attribute != .undefined) return emptyFragment(it);
    return try copied(it, Native.cloneContents);
}

/// The fragment that `take` makes, whose nodes script pays for.
fn copied(it: *Call, comptime take: anytype) !Value {
    const first = it.dom().nodes.made;
    const made = take(nativeOf(it), it.dom());
    try it.vm.chargeElements(16 * (it.dom().nodes.made - first));
    return try it.wrap(try ask(it, made));
}

fn insertNode(it: *Call) !Value {
    if (attribute_nodes.isAttribute(it.arg(0))) return ask(it, @as(anyerror!Value, error.HierarchyRequestError));
    const id = try it.nodeArg(0);
    if (stateOf(it).attribute != .undefined) return ask(it, @as(anyerror!Value, error.HierarchyRequestError));
    try it.bridge.leaveFocus(id, .itself);
    try ask(it, nativeOf(it).insertNode(it.dom(), id));
    return .undefined;
}

fn surroundContents(it: *Call) !Value {
    if (attribute_nodes.isAttribute(it.arg(0))) return ask(it, @as(anyerror!Value, error.HierarchyRequestError));
    const id = try it.nodeArg(0);
    try ask(it, nativeOf(it).checkSurround(id));
    if (stateOf(it).attribute != .undefined) return ask(it, @as(anyerror!Value, error.HierarchyRequestError));
    try leaveFocus(it, nativeOf(it));
    try it.bridge.leaveFocus(id, .itself);
    try ask(it, nativeOf(it).surroundContents(it.dom(), id));
    return .undefined;
}

fn cloneRange(it: *Call) !Value {
    const made = try wrap(it.bridge, try nativeOf(it).clone(it.dom()));
    Ranges.of(made).?.attribute = stateOf(it).attribute;
    return made;
}

/// Does nothing, as in the standard.
fn detach(_: *Call) !Value {
    return .undefined;
}

fn toString(it: *Call) !Value {
    if (stateOf(it).attribute != .undefined) return try it.shared("");
    const text = try nativeOf(it).toString(it.bridge.allocator);
    defer it.bridge.allocator.free(text);
    try pay(it);
    return try it.string(text);
}

/// The nodes of some markup, as if it were where the range starts. Its scripts run once they are put
/// into a document.
fn createContextualFragment(it: *Call) !Value {
    const text = try it.text(0);
    const doc = it.dom();
    const start = nativeOf(it).startContainer();
    const n = doc.get(start).?;
    const above = if (stateOf(it).attribute != .undefined) doc.documentOf(start) else if (n.isCharacterData()) n.parent else start;
    const context = if (doc.get(above)) |parent| (if (parent.kind == .element) above else none) else none;
    if (xml.isUsedFor(it.bridge, start)) {
        const around = if (context != none) context else doc.documentOf(start);
        return try it.wrap(try xml.parse(it.bridge, around, text));
    }
    const made = try parse(it, doc.documentOf(start), context, text);
    var cur = made;
    while (cur != none) : (cur = node_lists.nextInTree(doc, made, cur)) doc.getMut(cur).?.script.is_started = false;
    return try it.wrap(made);
}

/// A fragment with the nodes of `text` as they are parsed in an element, or in a body for `none`.
fn parse(it: *Call, document_id: NodeId, context: NodeId, text: []const u8) !NodeId {
    const doc = it.dom();
    const names = dom_runtime_mod.names;
    const made = try doc.createDocumentFragment();
    try doc.adopt(made, document_id);
    const n = doc.get(context);
    // Nothing can be parsed in `html` but what is its head and body.
    if (n == null or names.isHtml(n.?) and std.mem.eql(u8, names.localName(n.?), "html")) {
        try content.replaceInside(it.bridge, made, text, false);
        return made;
    }
    // Takes the place of the context, which stays as it is.
    const other = try names.createElementNs(doc, names.namespaceOf(n.?), names.localName(n.?));
    try doc.adopt(other, document_id);
    if (doc.getAttribute(context, "encoding")) |encoding| try doc.setAttribute(other, "encoding", encoding);
    try content.replaceInside(it.bridge, other, text, false);
    const from = if (doc.get(other).?.content != none) doc.get(other).?.content else other;
    while (doc.get(from).?.first_child != none) try doc.appendChild(made, doc.get(from).?.first_child);
    return made;
}
