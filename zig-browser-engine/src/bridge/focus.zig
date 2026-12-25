const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const host_fn_mod = @import("host_fn.zig");

const NodeId = dom_runtime_mod.NodeId;
const Value = js_mod.Value;
const Bridge = bridge_mod.Bridge;
const addHostMethod = host_fn_mod.addHostMethod;
const bridgeFromCtx = host_fn_mod.bridgeFromCtx;
const extractNodeId = host_fn_mod.extractNodeId;

pub fn focusFirst(self: *Bridge, nodes: []const NodeId) !void {
    const f = self.host.focus_first orelse return;
    f(self.host.ctx, nodes) catch |err| return self.failDispatch(err);
}

/// Tells an element that it loses the focus, before it leaves the document with `node` or as one of
/// its children. Chrome does so while everything is still in its place.
pub fn leaveFocus(self: *Bridge, node: NodeId, which: enum { itself, children }) !void {
    const active = self.dom.active_element;
    if (active == dom_runtime_mod.none or !self.dom.isConnected(node)) return;
    if (which == .children and active == node) return;
    if (!dom_runtime_mod.shadow.isShadowIncludingInclusiveAncestor(self.dom, node, active)) return;
    try blurElement(self, active);
}

/// Takes the focus from an element that the `hidden` attribute has just hidden. Everything else that
/// hides or disables it is noticed with the next frame.
pub fn leaveHidden(self: *Bridge) !void {
    const active = self.dom.active_element;
    if (active == dom_runtime_mod.none or !dom_runtime_mod.isInHiddenSubtree(self.dom, active)) return;
    try blurElement(self, active);
}

fn blurElement(self: *Bridge, node: NodeId) !void {
    const f = self.host.blur_element orelse return;
    f(self.host.ctx, node) catch |err| return self.failDispatch(err);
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
    try blurElement(bridge, nid);
    return .undefined;
}
