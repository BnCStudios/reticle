const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const host_fn_mod = @import("host_fn.zig");

const Dom = dom_runtime_mod.Dom;
const NodeId = dom_runtime_mod.NodeId;
const Value = js_mod.Value;
const Bridge = bridge_mod.Bridge;
const addHostAccessor = host_fn_mod.addHostAccessor;
const bridgeFromCtx = host_fn_mod.bridgeFromCtx;
const extractNodeId = host_fn_mod.extractNodeId;
const vmFromOpaque = host_fn_mod.vmFromOpaque;

pub fn install(self: *Bridge) !void {
    const vm = &self.js.inner;
    const proto = self.element_proto.?;
    try addHostAccessor(vm, proto, "checked", self, jsElemCheckedGet, jsElemCheckedSet);
}

pub fn isInputElement(doc: *const Dom, id: NodeId) bool {
    const n = doc.get(id) orelse return false;
    return n.kind == .element and std.mem.eql(u8, n.tag, "input");
}

fn jsElemCheckedGet(_: *anyopaque, ctx: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const bridge = bridgeFromCtx(ctx);
    // All elements share one prototype, but only inputs have this property.
    const nid = extractNodeId(this_val) orelse return .undefined;
    if (!isInputElement(bridge.dom, nid)) return .undefined;
    try bridge.syncWrappersToDom();
    return .{ .bool_val = dom_runtime_mod.forms.isChecked(bridge.dom, nid) };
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
    dom_runtime_mod.forms.assignChecked(bridge.dom, nid, val.isTruthy());
    try bridge.refreshAllWrappers();
    return .undefined;
}
