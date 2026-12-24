const std = @import("std");
const dom_runtime_v2 = @import("dom_runtime_v2");
const js_v2 = @import("js_v2");
const bridge_mod = @import("../bridge.zig");
const forms_mod = @import("../forms.zig");
const host_fn_mod = @import("host_fn.zig");

const NodeId = dom_runtime_v2.NodeId;
const DomEvent = dom_runtime_v2.Event;
const Value = js_v2.Value;
const Bridge = bridge_mod.Bridge;
const addHostMethod = host_fn_mod.addHostMethod;
const bridgeFromCtx = host_fn_mod.bridgeFromCtx;
const extractNodeId = host_fn_mod.extractNodeId;

pub fn install(self: *Bridge) !void {
    const vm = &self.js.inner;
    const proto = self.element_proto.?;
    try addHostMethod(vm, proto, "checkValidity", self, jsElemCheckValidity);
    try addHostMethod(vm, proto, "reportValidity", self, jsElemReportValidity);
    try addHostMethod(vm, proto, "submit", self, jsFormSubmit);
    try addHostMethod(vm, proto, "requestSubmit", self, jsFormRequestSubmit);
}

fn jsElemCheckValidity(_: *anyopaque, ctx: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    return checkValidity(bridgeFromCtx(ctx), this_val, null);
}

fn jsElemReportValidity(_: *anyopaque, ctx: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const bridge = bridgeFromCtx(ctx);
    var unhandled: std.ArrayList(NodeId) = .empty;
    defer unhandled.deinit(bridge.allocator);
    const valid = try checkValidity(bridge, this_val, &unhandled);
    try bridge.focusFirst(unhandled.items);
    return valid;
}

/// Collects in `unhandled` the invalid controls whose `invalid` event no listener canceled.
fn checkValidity(bridge: *Bridge, this_val: Value, unhandled: ?*std.ArrayList(NodeId)) !Value {
    try bridge.syncWrappersToDom();
    const nid = extractNodeId(this_val) orelse return .{ .bool_val = true };
    const n = bridge.dom.get(nid) orelse return .{ .bool_val = true };
    if (n.kind == .element and std.mem.eql(u8, n.tag, "form")) {
        const res = forms_mod.validateFormReporting(bridge.allocator, bridge.dom, bridge.events, nid, true, unhandled) catch |err| return bridge.failDispatch(err);
        return .{ .bool_val = res.valid };
    }
    const form_id = dom_runtime_v2.forms.findAncestorForm(bridge.dom, nid);
    const res = try forms_mod.validateControl(bridge.allocator, bridge.dom, nid, form_id);
    if (!res.valid) {
        var ev = DomEvent{ .type_name = "invalid", .bubbles = false, .cancelable = true, .is_trusted = true };
        const not_prevented = bridge.events.dispatch(bridge.dom, nid, &ev) catch |err| return bridge.failDispatch(err);
        if (not_prevented) {
            if (unhandled) |list| try list.append(bridge.allocator, nid);
        }
    }
    return .{ .bool_val = res.valid };
}

fn jsFormSubmit(_: *anyopaque, ctx: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const bridge = bridgeFromCtx(ctx);
    try bridge.syncWrappersToDom();
    const nid = extractNodeId(this_val) orelse return .undefined;
    if (bridge.host.submit_form) |f| {
        _ = f(bridge.host.ctx, nid, null, true) catch |err| return bridge.refused(err, .undefined);
    }
    return .undefined;
}

fn jsFormRequestSubmit(_: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const bridge = bridgeFromCtx(ctx);
    try bridge.syncWrappersToDom();
    const nid = extractNodeId(this_val) orelse return .undefined;
    const submitter: ?NodeId = if (args.len > 0) extractNodeId(args[0]) else null;
    if (bridge.host.submit_form) |f| {
        _ = f(bridge.host.ctx, nid, submitter, false) catch |err| return bridge.refused(err, .undefined);
    }
    return .undefined;
}
