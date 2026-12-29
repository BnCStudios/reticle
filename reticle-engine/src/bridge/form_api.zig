const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const forms_mod = @import("../forms.zig");
const dom_exception = @import("dom_exception.zig");
const validation_mod = @import("../validation.zig");
const host_fn_mod = @import("host_fn.zig");

const NodeId = dom_runtime_mod.NodeId;
const DomEvent = dom_runtime_mod.Event;
const Value = js_mod.Value;
const Bridge = bridge_mod.Bridge;
const addNodeAccessor = host_fn_mod.addNodeAccessor;
const addNodeMethod = host_fn_mod.addNodeMethod;
const bridgeFromCtx = host_fn_mod.bridgeFromCtx;
const extractNodeId = host_fn_mod.extractNodeId;

pub fn install(self: *Bridge) !void {
    try addNodeMethod(self, "checkValidity", jsElemCheckValidity);
    try addNodeMethod(self, "reportValidity", jsElemReportValidity);
    try addNodeAccessor(self, "validationMessage", jsElemValidationMessage, null);
    try addNodeMethod(self, "submit", jsFormSubmit);
    try addNodeMethod(self, "requestSubmit", jsFormRequestSubmit);
    try addNodeMethod(self, "reset", jsFormReset);
}

fn jsElemCheckValidity(_: *anyopaque, ctx: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    return checkValidity(bridgeFromCtx(ctx), this_val, null);
}

fn jsElemReportValidity(_: *anyopaque, ctx: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const bridge = bridgeFromCtx(ctx);
    var unhandled: std.ArrayList(NodeId) = .empty;
    defer unhandled.deinit(bridge.allocator);
    const valid = try checkValidity(bridge, this_val, &unhandled);
    if (bridge.host.report_invalid) |f| f(bridge.host.ctx, unhandled.items) catch |err| return bridge.failDispatch(err);
    return valid;
}

fn jsElemValidationMessage(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const bridge = bridgeFromCtx(ctx);
    const vm = host_fn_mod.vmFromOpaque(vm_p);
    const nid = extractNodeId(this_val) orelse return .undefined;
    const n = bridge.dom.get(nid) orelse return .undefined;
    if (n.kind != .element) return .undefined;
    for ([_][]const u8{ "input", "select", "textarea", "button", "fieldset", "output", "object" }) |tag| {
        if (std.mem.eql(u8, n.tag, tag)) break;
    } else return .undefined;
    const result = try forms_mod.validateControl(bridge.allocator, bridge.dom, nid, dom_runtime_mod.forms.findAncestorForm(bridge.dom, nid));
    const message = try validation_mod.messageAlloc(bridge.allocator, bridge.dom, nid, result.reason);
    defer bridge.allocator.free(message);
    return .{ .string = try vm.heap.newString(message) };
}

/// Collects in `unhandled` the invalid controls whose `invalid` event no listener canceled.
fn checkValidity(bridge: *Bridge, this_val: Value, unhandled: ?*std.ArrayList(NodeId)) !Value {
    const nid = extractNodeId(this_val) orelse return .{ .bool_val = true };
    const n = bridge.dom.get(nid) orelse return .{ .bool_val = true };
    if (n.kind == .element and std.mem.eql(u8, n.tag, "form")) {
        const res = forms_mod.validateFormReporting(bridge.allocator, bridge.dom, bridge.events, nid, true, unhandled) catch |err| return bridge.failDispatch(err);
        return .{ .bool_val = res.valid };
    }
    const form_id = dom_runtime_mod.forms.findAncestorForm(bridge.dom, nid);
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
    const nid = extractNodeId(this_val) orelse return .undefined;
    if (bridge.host.submit_form) |f| {
        _ = f(bridge.host.ctx, nid, null, true) catch |err| return bridge.refused(err, .undefined);
    }
    return .undefined;
}

fn jsFormReset(_: *anyopaque, ctx: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const bridge = bridgeFromCtx(ctx);
    const form = extractNodeId(this_val) orelse return .undefined;
    const n = bridge.dom.get(form) orelse return .undefined;
    if (n.kind != .element or !std.mem.eql(u8, n.tag, "form")) return .undefined;
    // A form that is telling of its reset is being reset already.
    var active = bridge.shared.active_event;
    while (active) |outer| : (active = outer.outer) {
        if (outer.event.target == form and std.mem.eql(u8, outer.event.type_name, "reset")) return .undefined;
    }
    var ev = DomEvent{ .type_name = "reset", .is_trusted = true };
    const proceeds = bridge.events.dispatch(bridge.dom, form, &ev) catch |err| return bridge.failDispatch(err);
    if (!proceeds) return .undefined;
    dom_runtime_mod.forms.resetForm(bridge.dom, form);
    return .undefined;
}

fn jsFormRequestSubmit(_: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const bridge = bridgeFromCtx(ctx);
    const nid = extractNodeId(this_val) orelse return .undefined;
    const submitter = try submitterOf(bridge, nid, if (args.len > 0) args[0] else .undefined);
    if (bridge.host.submit_form) |f| {
        _ = f(bridge.host.ctx, nid, submitter, false) catch |err| return bridge.refused(err, .undefined);
    }
    return .undefined;
}

/// The button that a script names as the one that sends the form.
pub fn submitterOf(bridge: *Bridge, form: NodeId, given: Value) !?NodeId {
    if (given.isNullish()) return null;
    const id = extractNodeId(given) orelse return bridge.js.inner.throwJsError("TypeError", "The submitter is not of type 'HTMLElement'.");
    if (!forms_mod.isSubmitButton(bridge.dom, id)) return bridge.js.inner.throwJsError("TypeError", "The specified element is not a submit button.");
    if (dom_runtime_mod.forms.formOwner(bridge.dom, id) != form) return dom_exception.throw(bridge, "NotFoundError", "The specified element is not owned by this form element.");
    return id;
}
