//! The state of form controls that is no attribute: `value` and `checked`.

const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const host_fn_mod = @import("host_fn.zig");

const Dom = dom_runtime_mod.Dom;
const InputType = dom_runtime_mod.input_value.Type;
const NodeId = dom_runtime_mod.NodeId;
const Value = js_mod.Value;
const JsObject = js_mod.value.JsObject;
const Bridge = bridge_mod.Bridge;
const addHostAccessor = host_fn_mod.addHostAccessor;
const bridgeFromCtx = host_fn_mod.bridgeFromCtx;
const extractNodeId = host_fn_mod.extractNodeId;
const forms = dom_runtime_mod.forms;
const vmFromOpaque = host_fn_mod.vmFromOpaque;

pub fn install(self: *Bridge) !void {
    const vm = &self.js.inner;
    const proto = self.element_proto.?;
    try addHostAccessor(vm, proto, "checked", self, jsElemCheckedGet, jsElemCheckedSet);
    try addHostAccessor(vm, proto, "value", self, jsElemValueGet, jsElemValueSet);
}

fn isInputElement(doc: *const Dom, id: NodeId) bool {
    const n = doc.get(id) orelse return false;
    return n.kind == .element and std.mem.eql(u8, n.tag, "input");
}

/// Whether the element has a `value`. All elements share one prototype.
fn hasValue(doc: *const Dom, id: NodeId) bool {
    const n = doc.get(id) orelse return false;
    if (n.kind != .element) return false;
    for ([_][]const u8{ "input", "textarea", "select", "button", "option", "data", "param" }) |tag| {
        if (std.mem.eql(u8, n.tag, tag)) return true;
    }
    return false;
}

/// Whether a built-in such as `Object.assign` stored plain values on the element, without calling
/// the setters of the prototype.
pub fn isShadowed(doc: *const Dom, obj: *const JsObject, id: NodeId) bool {
    if (obj.getOwnProp("checked") != null and isInputElement(doc, id)) return true;
    return obj.getOwnProp("value") != null and hasValue(doc, id);
}

/// Applies such values and uncovers the accessors again.
pub fn applyShadowed(self: *Bridge, obj: *JsObject, id: NodeId) !void {
    if (isInputElement(self.dom, id)) {
        if (obj.getOwnProp("checked")) |own| {
            if (!own.isAccessor() and obj.delete("checked")) forms.assignChecked(self.dom, id, own.val.isTruthy());
        }
    }
    if (hasValue(self.dom, id)) {
        if (obj.getOwnProp("value")) |own| {
            if (!own.isAccessor() and obj.delete("value")) try assignValue(self, id, own.val);
        }
    }
}

fn jsElemCheckedGet(_: *anyopaque, ctx: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const bridge = bridgeFromCtx(ctx);
    // All elements share one prototype, but only inputs have this property.
    const nid = extractNodeId(this_val) orelse return .undefined;
    if (!isInputElement(bridge.dom, nid)) return .undefined;
    try bridge.syncWrappersToDom();
    return .{ .bool_val = forms.isChecked(bridge.dom, nid) };
}

fn jsElemCheckedSet(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const bridge = bridgeFromCtx(ctx);
    const val: Value = if (args.len > 0) args[0] else .undefined;
    const nid = extractNodeId(this_val) orelse return .undefined;
    if (!isInputElement(bridge.dom, nid)) {
        try this_val.object.set(vmFromOpaque(vm_p).heap.alloc(), "checked", val);
        return .undefined;
    }
    try bridge.syncWrappersToDom();
    forms.assignChecked(bridge.dom, nid, val.isTruthy());
    try bridge.refreshAllWrappers();
    return .undefined;
}

fn jsElemValueGet(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const bridge = bridgeFromCtx(ctx);
    const nid = extractNodeId(this_val) orelse return .undefined;
    if (!hasValue(bridge.dom, nid)) return .undefined;
    try bridge.syncWrappersToDom();
    const is_option = std.mem.eql(u8, bridge.dom.get(nid).?.tag, "option");
    const text = (if (is_option) forms.optionValue(bridge.dom, bridge.allocator, nid) else forms.getValue(bridge.dom, bridge.allocator, nid)) catch |err|
        return bridge.failDispatch(err);
    defer bridge.allocator.free(text);
    try vmFromOpaque(vm_p).chargeText(text.len);
    return .{ .string = try bridge.valueString(nid, text) };
}

fn jsElemValueSet(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = bridgeFromCtx(ctx);
    const val: Value = if (args.len > 0) args[0] else .undefined;
    const nid = extractNodeId(this_val) orelse return .undefined;
    if (!hasValue(bridge.dom, nid)) {
        try this_val.object.set(vm.heap.alloc(), "value", val);
        return .undefined;
    }
    // The conversion may run a script, whose own assignments come first.
    const text: Value = if (val == .null_val) val else .{ .string = try vm.valueToString(val) };
    try bridge.syncWrappersToDom();
    if (InputType.of(bridge.dom, nid) == .file and text == .string and text.string.bytes.len > 0) {
        return vm.throwJsError("InvalidStateError", "Failed to set the 'value' property on 'HTMLInputElement': This input element accepts a filename, which may only be programmatically set to the empty string.");
    }
    if (text == .string) try vm.chargeText(text.string.bytes.len);
    try assignValue(bridge, nid, text);
    return .undefined;
}

fn assignValue(self: *Bridge, id: NodeId, val: Value) !void {
    const n = self.dom.get(id) orelse return;
    const empties = val == .null_val and (std.mem.eql(u8, n.tag, "input") or std.mem.eql(u8, n.tag, "textarea"));
    const text = if (empties) "" else (try self.js.inner.valueToString(val)).bytes;
    forms.setValue(self.dom, id, text) catch |err| {
        if (bridge_mod.isEngineFailure(err)) return self.failDispatch(err);
    };
}
