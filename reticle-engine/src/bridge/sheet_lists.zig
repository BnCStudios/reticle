//! `StyleSheetList`: `styleSheets` of a document or a shadow root.

const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const host_fn_mod = @import("host_fn.zig");
const members = @import("members.zig");
const node_lists = @import("node_lists.zig");
const node_state = @import("node_state.zig");
const owners = @import("owners.zig");
const style_sheets = @import("style_sheets.zig");

const Bridge = bridge_mod.Bridge;
const Call = members.Call;
const JsObject = js_mod.value.JsObject;
const NodeId = dom_runtime_mod.NodeId;
const Property = js_mod.value.Property;
const Value = js_mod.Value;
const Vm = js_mod.vm.Vm;
const getter = members.getter;
const internal = js_mod.internal;
const method = members.method;
const none = dom_runtime_mod.none;

pub const scope: []const members.Member = &.{getter("styleSheets", styleSheets)};
pub const list: []const members.Member = &.{ getter("length", length), method("item", 1, item) };

const List = struct {
    pub const names: internal.Names = .{ .get = getListed, .list = listNames };

    /// The document or shadow root, which it keeps.
    root: *JsObject,
    /// The elements with a sheet, as of `version` of the documents.
    ids: std.ArrayListUnmanaged(NodeId) = .empty,
    version: ?u64 = null,
};

const Lists = internal.Slot(List, "StyleSheetList");

fn styleSheets(it: *Call) !Value {
    const state = try node_state.stateOf(it.bridge, it.object());
    if (state.style_sheets == null) {
        state.style_sheets = (try Lists.create(it.vm, try it.bridge.interfacePrototype(.StyleSheetList), .{ .root = it.object() })).object;
    }
    return .{ .object = state.style_sheets.? };
}

pub fn nodeOf(val: Value) ?NodeId {
    return host_fn_mod.extractNodeId(.{ .object = (Lists.of(val) orelse return null).root });
}

pub fn isList(val: Value) bool {
    return Lists.of(val) != null;
}

fn idsOf(bridge: *Bridge, self: *List) ![]const NodeId {
    const doc = bridge.dom;
    if (self.version == doc.nodes.generation) return self.ids.items;
    const vm = &bridge.js.inner;
    self.version = null;
    self.ids.clearRetainingCapacity();
    const root = host_fn_mod.extractNodeId(.{ .object = self.root }).?;
    var steps: usize = 0;
    var cur = doc.get(root).?.first_child;
    while (cur != none) : (cur = node_lists.nextInTree(doc, root, cur)) {
        steps += 1;
        if (try style_sheets.elementHasSheet(bridge, cur)) try self.ids.append(vm.heap.alloc(), cur);
    }
    try vm.chargeElements(8 *| steps);
    self.version = doc.nodes.generation;
    return self.ids.items;
}

fn at(bridge: *Bridge, self: *List, i: usize) !?Value {
    const ids = try idsOf(bridge, self);
    if (i >= ids.len) return null;
    return .{ .object = try style_sheets.objectOf(bridge, try style_sheets.sheetOf(bridge, ids[i])) };
}

fn length(it: *Call) !Value {
    return members.number((try idsOf(it.bridge, Lists.of(it.this).?)).len);
}

fn item(it: *Call) !Value {
    const i = try it.index(0);
    return try at(it.bridge, Lists.of(it.this).?, i) orelse .null_val;
}

fn getListed(vm: *Vm, obj: *const JsObject, key: []const u8) js_mod.Error!?Property {
    const i = js_mod.objects.arrayIndex(key) orelse return null;
    const val = at(owners.bridgeOf(vm, obj), Lists.of(.{ .object = @constCast(obj) }).?, i) catch |err| return vm.mapNativeError(err);
    return node_lists.listed(key, val orelse return null, true);
}

fn listNames(vm: *Vm, obj: *const JsObject, out: *js_mod.value.JsArray) js_mod.Error!void {
    const ids = idsOf(owners.bridgeOf(vm, obj), Lists.of(.{ .object = @constCast(obj) }).?) catch |err| return vm.mapNativeError(err);
    try vm.chargeElements(48 *| ids.len);
    return node_lists.listIndices(vm, out, ids.len);
}
