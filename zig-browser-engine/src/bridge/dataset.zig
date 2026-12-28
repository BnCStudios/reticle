//! `dataset`, a `DOMStringMap` over the `data-` attributes of an element.

const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const attribute_nodes = @import("attribute_nodes.zig");
const dom_exception = @import("dom_exception.zig");
const host_fn_mod = @import("host_fn.zig");
const members = @import("members.zig");
const node_lists = @import("node_lists.zig");
const node_state = @import("node_state.zig");
const owners = @import("owners.zig");
const strings_mod = @import("strings.zig");

const Attr = dom_runtime_mod.dom.Attr;
const Bridge = bridge_mod.Bridge;
const Call = members.Call;
const Error = js_mod.Error;
const JsObject = js_mod.value.JsObject;
const NodeId = dom_runtime_mod.NodeId;
const Property = js_mod.value.Property;
const Value = js_mod.Value;
const Vm = js_mod.vm.Vm;
const internal = js_mod.internal;

/// Of HTML, SVG and MathML elements.
pub const element: []const members.Member = &.{members.getter("dataset", dataset)};

const StringMap = struct {
    pub const names: internal.Names = .{ .get = getNamed, .list = listNames, .change = .{ .set = set, .delete = delete } };

    element: *JsObject,
};

const Maps = internal.Slot(StringMap, "DOMStringMap");

fn dataset(it: *Call) !Value {
    const state = try node_state.stateOf(it.bridge, it.object());
    if (state.dataset == null) {
        state.dataset = (try Maps.create(it.vm, try it.bridge.interfacePrototype(.DOMStringMap), .{ .element = it.object() })).object;
    }
    return .{ .object = state.dataset.? };
}

const prefix = "data-";

/// What comes after the prefix in the name of an attribute that the map has. Chrome also shows those
/// with a namespace, which the standard and its tests keep apart.
fn restOf(attribute: Attr) ?[]const u8 {
    if (attribute.namespace != null or !std.mem.startsWith(u8, attribute.name, prefix)) return null;
    const rest = attribute.name[prefix.len..];
    for (rest) |c| if (std.ascii.isUpper(c)) return null;
    return rest;
}

/// Whether a small letter with a hyphen before it is at `i`, which is a capital in the map.
fn isCapital(rest: []const u8, i: usize) bool {
    return rest[i] == '-' and i + 1 < rest.len and std.ascii.isLower(rest[i + 1]);
}

fn isNamed(rest: []const u8, key: []const u8) bool {
    var i: usize = 0;
    for (key) |c| {
        if (i == rest.len) return false;
        const shown = if (isCapital(rest, i)) std.ascii.toUpper(rest[i + 1]) else rest[i];
        if (c != shown) return false;
        i += if (isCapital(rest, i)) 2 else 1;
    }
    return i == rest.len;
}

pub fn nodeOf(val: Value) ?NodeId {
    return host_fn_mod.extractNodeId(.{ .object = (Maps.of(val) orelse return null).element });
}

fn elementOf(obj: *const JsObject) *JsObject {
    return Maps.of(.{ .object = @constCast(obj) }).?.element;
}

fn idOf(obj: *const JsObject) NodeId {
    return host_fn_mod.extractNodeId(.{ .object = elementOf(obj) }).?;
}

fn attributesOf(vm: *Vm, obj: *const JsObject) []const Attr {
    return owners.bridgeOf(vm, obj).dom.get(idOf(obj)).?.attrs.items;
}

fn find(vm: *Vm, obj: *const JsObject, key: []const u8) Error!?usize {
    const attributes = attributesOf(vm, obj);
    try vm.chargeSearch(attributes.len, key.len);
    for (attributes, 0..) |attribute, i| {
        if (isNamed(restOf(attribute) orelse continue, key)) return i;
    }
    return null;
}

fn getNamed(vm: *Vm, obj: *const JsObject, key: []const u8) Error!?Property {
    const place = try find(vm, obj, key) orelse return null;
    const val = attributesOf(vm, obj)[place].value;
    return .{ .key = key, .val = .{ .string = try strings_mod.newCharged(vm, val) } };
}

fn listNames(vm: *Vm, obj: *const JsObject, out: *js_mod.value.JsArray) Error!void {
    var name: std.ArrayListUnmanaged(u8) = .empty;
    defer name.deinit(vm.backing);
    for (attributesOf(vm, obj)) |attribute| {
        const rest = restOf(attribute) orelse continue;
        try vm.chargeText(16 + rest.len);
        name.clearRetainingCapacity();
        var i: usize = 0;
        while (i < rest.len) : (i += 1) {
            if (isCapital(rest, i)) {
                i += 1;
                try name.append(vm.backing, std.ascii.toUpper(rest[i]));
            } else try name.append(vm.backing, rest[i]);
        }
        try out.items.append(vm.heap.alloc(), .{ .string = try vm.heap.newString(name.items) });
    }
}

fn set(vm: *Vm, obj: *JsObject, key: []const u8, val: Value) Error!void {
    const text = (try vm.valueToString(val)).bytes;
    const bridge = owners.bridgeOf(vm, obj);
    const generation = bridge.dom.generation;
    const result = write(bridge, idOf(obj), key, text);
    _ = members.finish(bridge, generation, if (result) |_| .undefined else |err| err) catch |err| return vm.mapNativeError(err);
}

fn write(bridge: *Bridge, id: NodeId, key: []const u8, text: []const u8) !void {
    try bridge.js.inner.chargeBytes(text.len);
    try bridge.js.inner.chargeText(key.len);
    try bridge.js.inner.chargeSearch(bridge.dom.get(id).?.attrs.items.len, key.len);
    var name: std.ArrayListUnmanaged(u8) = .empty;
    defer name.deinit(bridge.allocator);
    try name.appendSlice(bridge.allocator, prefix);
    for (key, 0..) |c, i| {
        if (isCapital(key, i)) return refuse(bridge, key, key, "property name");
        if (std.ascii.isUpper(c)) try name.append(bridge.allocator, '-');
        try name.append(bridge.allocator, std.ascii.toLower(c));
    }
    if (!dom_runtime_mod.names.isValidAttributeName(name.items)) return refuse(bridge, key, name.items, "attribute name");
    try bridge.dom.setAttributeNs(id, null, name.items, text);
}

fn refuse(bridge: *Bridge, key: []const u8, name: []const u8, comptime what: []const u8) anyerror {
    const message = try std.fmt.allocPrint(bridge.allocator, "Failed to set a named property '{s}' on 'DOMStringMap': '{s}' is not a valid " ++ what ++ ".", .{ key, name });
    defer bridge.allocator.free(message);
    return dom_exception.throw(bridge, if (comptime std.mem.eql(u8, what, "property name")) "SyntaxError" else "InvalidCharacterError", message);
}

fn delete(vm: *Vm, obj: *JsObject, key: []const u8) Error!void {
    const place = try find(vm, obj, key) orelse return;
    const bridge = owners.bridgeOf(vm, obj);
    const generation = bridge.dom.generation;
    attribute_nodes.releaseOf(bridge, elementOf(obj), place) catch |err| return vm.mapNativeError(err);
    if (!bridge.dom.removeAttributeAt(idOf(obj), place)) return error.OutOfMemory;
    _ = members.finish(bridge, generation, .undefined) catch |err| return vm.mapNativeError(err);
}
