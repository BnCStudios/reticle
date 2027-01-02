//! `Selection`, `window.getSelection()` and `document.getSelection()`. What is selected, the document
//! of the window knows.

const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const attribute_nodes = @import("attribute_nodes.zig");
const host_fn_mod = @import("host_fn.zig");
const members_mod = @import("members.zig");
const range_mod = @import("range.zig");
const rendered_text = @import("rendered_text.zig");

const Bridge = bridge_mod.Bridge;
const Call = members_mod.Call;
const NodeId = dom_runtime_mod.NodeId;
const Place = dom_runtime_mod.range.Place;
const RangeError = dom_runtime_mod.RangeError;
const Value = js_mod.Value;
const ask = range_mod.ask;
const boolean = members_mod.boolean;
const getter = members_mod.getter;
const method = members_mod.method;
const native = dom_runtime_mod.selection;
const number = members_mod.number;

/// The document that it is for.
const Selections = js_mod.internal.Slot(struct { document: NodeId }, "Selection");

pub fn isSelection(val: Value) bool {
    return Selections.of(val) != null;
}

pub fn nodeOf(val: Value) ?NodeId {
    return (Selections.of(val) orelse return null).document;
}

pub const document: []const members_mod.Member = &.{method("getSelection", 0, ofDocument)};

pub const members: []const members_mod.Member = &.{
    getter("anchorNode", Node(native.Selection.anchor).get),
    getter("anchorOffset", Offset(native.Selection.anchor).get),
    getter("focusNode", Node(native.Selection.focus).get),
    getter("focusOffset", Offset(native.Selection.focus).get),
    getter("isCollapsed", isCollapsed),
    getter("rangeCount", rangeCount),
    getter("type", typeOf),
    getter("direction", direction),
    method("getRangeAt", 1, getRangeAt),
    method("addRange", 1, addRange),
    method("removeRange", 1, removeRange),
    method("removeAllRanges", 0, removeAllRanges),
    method("empty", 0, removeAllRanges),
    method("getComposedRanges", 0, getComposedRanges),
    method("collapse", 1, collapse),
    method("setPosition", 1, collapse),
    method("collapseToStart", 0, collapseToStart),
    method("collapseToEnd", 0, collapseToEnd),
    method("extend", 1, extend),
    method("setBaseAndExtent", 4, setBaseAndExtent),
    method("selectAllChildren", 1, selectAllChildren),
    method("deleteFromDocument", 0, deleteFromDocument),
    method("containsNode", 1, containsNode),
    method("toString", 0, toString),
};

/// The same object each time.
fn objectOf(self: *Bridge) !Value {
    if (self.interfaces.selection) |made| return .{ .object = made };
    const made = try Selections.create(&self.js.inner, try self.interfacePrototype(.Selection), .{ .document = self.dom.root });
    self.interfaces.selection = made.object;
    return made;
}

/// `window.getSelection()`.
pub fn ofWindow(_: *anyopaque, ctx: ?*anyopaque, _: Value, _: []const Value) anyerror!Value {
    const self: *Bridge = @ptrCast(@alignCast(ctx.?));
    return if (self.dom.is_closed) .null_val else try objectOf(self);
}

/// Queues a task that fires `selectionchange`, if there is need for one. Nobody waits for a frame then.
pub fn tellLater(self: *Bridge) !void {
    const main = self.main();
    if (main.interfaces.tells_selection or nextChange(main) == null) return;
    const callback = try main.js.inner.heap.newNativeFn("", tell, main);
    _ = main.timers.schedule(main.dom.window_id, .{ .native_fn = callback }, 0) catch |err| switch (err) {
        // The next frame fires it.
        error.TimerLimitExceeded => return,
        else => return err,
    };
    main.interfaces.tells_selection = true;
}

fn nextChange(self: *const Bridge) ?usize {
    for (self.dom.text_events.items, 0..) |waiting, i| if (waiting.kind == .selection_change) return i;
    return null;
}

/// Fires what waits now, oldest first. What a listener selects comes behind that and has a task of its own.
fn tell(_: *anyopaque, ctx: ?*anyopaque, _: Value, _: []const Value) anyerror!Value {
    const self: *Bridge = @ptrCast(@alignCast(ctx.?));
    self.interfaces.tells_selection = false;
    var left: usize = 0;
    for (self.dom.text_events.items) |waiting| left += @intFromBool(waiting.kind == .selection_change);
    while (left > 0) : (left -= 1) {
        const waiting = self.dom.text_events.orderedRemove(nextChange(self) orelse break);
        if (self.dom.get(waiting.field) == null) continue;
        var event: dom_runtime_mod.Event = .{ .type_name = "selectionchange", .bubbles = waiting.field != self.dom.root, .cancelable = false, .is_trusted = true, .origin = waiting.origin };
        _ = try self.events.dispatch(self.dom, waiting.field, &event);
    }
    return .undefined;
}

fn ofDocument(it: *Call) !Value {
    return if (it.dom().root != it.id or it.dom().is_closed) .null_val else try objectOf(it.bridge);
}

fn own(it: *Call) *native.Selection {
    return &it.dom().selection;
}

fn Node(comptime find: fn (*native.Selection) ?*Place) type {
    return struct {
        fn get(it: *Call) !Value {
            return try it.wrap((find(own(it)) orelse return .null_val).container);
        }
    };
}

fn Offset(comptime find: fn (*native.Selection) ?*Place) type {
    return struct {
        fn get(it: *Call) !Value {
            const place = find(own(it)) orelse return number(0);
            return number(try ask(it, @as(RangeError!u32, dom_runtime_mod.range.offsetOf(it.dom().nodes, place))));
        }
    };
}

fn isCollapsed(it: *Call) !Value {
    return boolean(own(it).isCollapsed());
}

fn rangeCount(it: *Call) !Value {
    return number(@intFromBool(own(it).range != null));
}

fn typeOf(it: *Call) !Value {
    return try it.shared(if (own(it).range == null) "None" else if (own(it).isCollapsed()) "Caret" else "Range");
}

fn direction(it: *Call) !Value {
    return try it.shared(@tagName(own(it).direction()));
}

fn getRangeAt(it: *Call) !Value {
    const i = try it.index(0);
    const range = own(it).range;
    if (i > 0 or range == null) return it.fail("IndexSizeError", "{d} is not a valid index.", .{i});
    return try range_mod.wrap(it.bridge, range.?.keep());
}

fn addRange(it: *Call) !Value {
    const range = range_mod.nativeAt(it.arg(0)) orelse return if (range_mod.isRange(it.arg(0))) .undefined else it.wrongType(0, "Range");
    if (!it.dom().is_closed) native.addRange(it.dom(), range);
    return .undefined;
}

fn removeRange(it: *Call) !Value {
    if (!range_mod.isRange(it.arg(0))) return it.wrongType(0, "Range");
    const range = own(it).range;
    if (range == null or range != range_mod.nativeAt(it.arg(0))) return it.fail("NotFoundError", "The range is not the selected one.", .{});
    native.removeAllRanges(it.dom());
    return .undefined;
}

fn removeAllRanges(it: *Call) !Value {
    native.removeAllRanges(it.dom());
    return .undefined;
}

/// What is selected with its real ends, as far as they are not in a shadow tree that the page does not
/// say that it knows.
fn getComposedRanges(it: *Call) !Value {
    var roots: std.ArrayList(NodeId) = .empty;
    defer roots.deinit(it.bridge.allocator);
    const given = it.arg(0);
    if (!given.isNullish() and !given.isObjectLike()) return it.wrongType(0, "GetComposedRangesOptions");
    const list = if (given.isObjectLike()) try it.vm.getNamed(given, "shadowRoots") else .undefined;
    if (list != .undefined) {
        const items = try members_mod.sequence(it.vm, list) orelse return it.wrongType(0, "GetComposedRangesOptions");
        for (items) |item| {
            const id = host_fn_mod.extractNodeId(item) orelse dom_runtime_mod.none;
            if (!it.dom().isShadowRoot(id)) return it.fail("TypeError", "Failed to convert value to 'ShadowRoot'.", .{});
            try roots.append(it.bridge.allocator, id);
        }
    }
    const made = try it.vm.heap.newArray();
    var places = native.composedPlaces(it.dom(), roots.items) orelse return .{ .array = made };
    try made.items.append(it.vm.heap.alloc(), try range_mod.newStatic(it, &places));
    return .{ .array = made };
}

/// Argument `i` as a node, or null for an attribute, which has no children and is in no document: only
/// an offset can be wrong.
fn nodeOrAttribute(it: *Call, i: usize, offset: u32) !?NodeId {
    if (!attribute_nodes.isAttribute(it.arg(i))) return try it.nodeArg(i);
    return if (offset > 0) ask(it, @as(RangeError!?NodeId, error.IndexSizeError)) else null;
}

fn collapse(it: *Call) !Value {
    if (it.arg(0).isNullish()) return removeAllRanges(it);
    if (!attribute_nodes.isAttribute(it.arg(0))) _ = try it.nodeArg(0);
    const offset = try it.index(1);
    const id = try nodeOrAttribute(it, 0, offset) orelse return .undefined;
    try ask(it, native.collapse(it.dom(), id, offset));
    return .undefined;
}

fn collapseToStart(it: *Call) !Value {
    if (own(it).range == null) return nothingSelected(it);
    try ask(it, native.collapseToStart(it.dom()));
    return .undefined;
}

fn collapseToEnd(it: *Call) !Value {
    if (own(it).range == null) return nothingSelected(it);
    try ask(it, native.collapseToEnd(it.dom()));
    return .undefined;
}

fn nothingSelected(it: *Call) anyerror {
    return it.fail("InvalidStateError", "There is no selection.", .{});
}

fn extend(it: *Call) !Value {
    if (attribute_nodes.isAttribute(it.arg(0))) return .undefined;
    const id = try it.nodeArg(0);
    const offset = try it.index(1);
    if (!it.dom().isConnected(id)) return .undefined;
    if (own(it).range == null) return nothingSelected(it);
    try ask(it, native.extend(it.dom(), id, offset));
    return .undefined;
}

fn setBaseAndExtent(it: *Call) !Value {
    for ([_]usize{ 0, 2 }) |i| if (!attribute_nodes.isAttribute(it.arg(i))) {
        _ = try it.nodeArg(i);
    };
    const offsets = [2]u32{ try it.index(1), try it.index(3) };
    const from = try nodeOrAttribute(it, 0, offsets[0]);
    const to = try nodeOrAttribute(it, 2, offsets[1]);
    if (from == null or to == null) return .undefined;
    try ask(it, native.setBaseAndExtent(it.dom(), from.?, offsets[0], to.?, offsets[1]));
    return .undefined;
}

fn selectAllChildren(it: *Call) !Value {
    const id = try nodeOrAttribute(it, 0, 0) orelse return .undefined;
    try ask(it, native.selectAllChildren(it.dom(), id));
    return .undefined;
}

fn deleteFromDocument(it: *Call) !Value {
    const range = (own(it).range orelse return .undefined).keep();
    defer range.release();
    try range_mod.leaveFocus(it, range);
    try ask(it, range.deleteContents(it.dom()));
    return .undefined;
}

fn containsNode(it: *Call) !Value {
    const id = try nodeOrAttribute(it, 0, 0) orelse return boolean(false);
    const found = native.containsNode(it.dom(), id, it.arg(1).isTruthy());
    return boolean(try ask(it, @as(RangeError!bool, found)));
}

/// What the user sees of it.
fn toString(it: *Call) !Value {
    const doc = it.dom();
    const allocator = it.bridge.allocator;
    if (doc.get(doc.selection_field) != null) {
        const value = try dom_runtime_mod.forms.getText(doc, allocator, doc.selection_field);
        defer allocator.free(value);
        try it.vm.chargeText(value.len);
        return try it.string(dom_runtime_mod.text_edit.selectionIn(doc, doc.selection_field, value).slice(value));
    }
    const range = own(it).range orelse return try it.shared("");
    if (range.collapsed()) return try it.shared("");
    const text = rendered_text.ofRange(it.bridge, range) catch |err| return it.bridge.refused(err, try it.shared(""));
    defer allocator.free(text);
    return try it.string(text);
}
