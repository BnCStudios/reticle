const dom_runtime_v2 = @import("dom_runtime_v2");
const js_v2 = @import("js_v2");
const bridge_mod = @import("../bridge.zig");
const host_fn_mod = @import("host_fn.zig");

const NodeId = dom_runtime_v2.NodeId;
const Value = js_v2.Value;
const Bridge = bridge_mod.Bridge;
const addHostMethod = host_fn_mod.addHostMethod;
const bridgeFromCtx = host_fn_mod.bridgeFromCtx;
const extractNodeId = host_fn_mod.extractNodeId;

pub fn focusFirst(self: *Bridge, nodes: []const NodeId) !void {
    const f = self.host.focus_first orelse return;
    f(self.host.ctx, nodes) catch |err| return self.failDispatch(err);
}

pub fn install(self: *Bridge) !void {
    const vm = &self.js.inner;
    const proto = self.element_proto.?;
    try addHostMethod(vm, proto, "focus", self, jsElemFocus);
    try addHostMethod(vm, proto, "blur", self, jsElemBlur);
}

fn jsElemFocus(_: *anyopaque, ctx: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const bridge = bridgeFromCtx(ctx);
    try bridge.syncWrappersToDom();
    const nid = extractNodeId(this_val) orelse return .undefined;
    try bridge.focusFirst(&.{nid});
    return .undefined;
}

fn jsElemBlur(_: *anyopaque, ctx: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const bridge = bridgeFromCtx(ctx);
    try bridge.syncWrappersToDom();
    const nid = extractNodeId(this_val) orelse return .undefined;
    if (bridge.host.blur_element) |f| {
        f(bridge.host.ctx, nid) catch |err| return bridge.failDispatch(err);
    }
    return .undefined;
}
