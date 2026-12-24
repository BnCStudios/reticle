const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const event_object_mod = @import("event_object.zig");
const host_fn_mod = @import("host_fn.zig");

const Dom = dom_runtime_mod.Dom;
const NodeId = dom_runtime_mod.NodeId;
const DomEvent = dom_runtime_mod.Event;
const ListenerEntry = @typeInfo(@FieldType(dom_runtime_mod.EventDispatcher, "listeners").Slice).pointer.child;
const Value = js_mod.Value;
const JsObject = js_mod.value.JsObject;
const ActiveEvent = event_object_mod.ActiveEvent;
const Bridge = bridge_mod.Bridge;
const addHostMethod = host_fn_mod.addHostMethod;
const bridgeFromCtx = host_fn_mod.bridgeFromCtx;
const extractNodeId = host_fn_mod.extractNodeId;
const newEventObject = event_object_mod.newEventObject;
const setEventFields = event_object_mod.setEventFields;
const vmFromOpaque = host_fn_mod.vmFromOpaque;

pub const JsListener = struct {
    bridge: *Bridge,
    node_id: NodeId,
    callback: Value,
    in_use: bool = false,
    /// The root of the tree of the node and whether this stays, as the current collection found.
    tree: NodeId = dom_runtime_mod.none,
    kept: bool = false,
};

/// The script listener behind an entry of the dispatcher, if it is one.
pub fn listenerOf(entry: *const ListenerEntry) ?*JsListener {
    return if (entry.callback == &domEventTrampoline and !entry.removed) @ptrCast(@alignCast(entry.ctx.?)) else null;
}

/// Runs a listener and the microtasks it queued. An exception of the page goes to the console,
/// after which the page carries on; any other error is returned.
pub fn callListener(self: *Bridge, callback: Value, this_val: Value, ev_obj: *JsObject) !void {
    const vm = &self.js.inner;
    vm.resetInstructionCount();
    const held = .{ callback, this_val, ev_obj };
    const record = vm.hold(&held);
    vm.holds = &record;
    defer vm.holds = record.outer;
    _ = vm.callVisible(callback, this_val, &.{.{ .object = ev_obj }}) catch |err| try self.reportException(err);
    vm.drainMicrotasks() catch |err| try self.reportException(err);
}

fn registerJsListener(self: *Bridge, node_id: NodeId, type_name: []const u8, callback: Value, options: dom_runtime_mod.ListenerOptions) !void {
    self.hurryWhenFull(self.listener_count, self.listeners_due);
    var slot: ?*JsListener = null;
    for (self.listeners) |*l| {
        if (!l.in_use) {
            slot = l;
            break;
        }
    }
    const entry = slot orelse return error.ListenerLimitExceeded;
    entry.* = .{
        .bridge = self,
        .node_id = node_id,
        .callback = callback,
        .in_use = true,
    };
    self.listener_count += 1;
    _ = self.events.addEventListener(node_id, type_name, domEventTrampoline, entry, options) catch |err| {
        entry.in_use = false;
        self.listener_count -= 1;
        return err;
    };
}

pub fn install(self: *Bridge) !void {
    const vm = &self.js.inner;
    const proto = self.element_proto.?;
    try addHostMethod(vm, proto, "addEventListener", self, jsElemAddEventListener);
    try addHostMethod(vm, proto, "dispatchEvent", self, jsElemDispatchEvent);
}

fn domEventTrampoline(ctx: ?*anyopaque, event: *DomEvent, _: *Dom) void {
    const listener: *JsListener = @ptrCast(@alignCast(ctx.?));
    if (!listener.in_use) return;
    runDomListener(listener, event) catch |err| {
        if (event.listener_failure == null) event.listener_failure = err;
    };
}

fn runDomListener(listener: *JsListener, event: *DomEvent) !void {
    const bridge = listener.bridge;

    try bridge.syncAroundListener();

    // Every listener of one dispatch gets the same object, with its fields set again each time.
    const ev_obj: *JsObject = if (event.script_object) |existing|
        @ptrCast(@alignCast(existing))
    else
        try newEventObject(bridge, event.payload);
    event.script_object = ev_obj;
    const cur_val = try event_object_mod.targetValue(bridge, event.current_target);
    try setEventFields(bridge, ev_obj, event, cur_val);

    const active = ActiveEvent{ .obj = ev_obj, .event = event, .outer = bridge.active_event };
    bridge.active_event = &active;
    defer bridge.active_event = active.outer;

    try bridge.callListener(listener.callback, cur_val, ev_obj);
    try bridge.syncAroundListener();
}

pub fn jsElemAddEventListener(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = bridgeFromCtx(ctx);
    const nid = extractNodeId(this_val) orelse return .undefined;
    if (args.len < 2) return .undefined;
    if (args[1] != .function and args[1] != .native_fn) return .undefined;
    const type_s = try vm.valueToString(args[0]);
    const options: Value = if (args.len > 2) args[2] else .undefined;
    const capture = switch (options) {
        .object => |o| if (o.get("capture")) |v| v.isTruthy() else false,
        else => options.isTruthy(),
    };
    try registerJsListener(bridge, nid, type_s.bytes, args[1], .{ .capture = capture });
    return .undefined;
}

pub fn jsElemDispatchEvent(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = bridgeFromCtx(ctx);
    try bridge.syncWrappersToDom();
    const nid = extractNodeId(this_val) orelse return .{ .bool_val = false };
    if (args.len == 0) return .{ .bool_val = false };

    var type_name: []const u8 = "";
    var bubbles = true;
    var cancelable = true;
    switch (args[0]) {
        .string => |s| type_name = s.bytes,
        .object => |o| {
            if (o.get("type")) |tv| {
                const ts = try vm.valueToString(tv);
                type_name = ts.bytes;
            }
            if (o.get("bubbles")) |bv| bubbles = bv.isTruthy();
            if (o.get("cancelable")) |cv| cancelable = cv.isTruthy();
        },
        else => return .{ .bool_val = false },
    }
    if (type_name.len == 0) return .{ .bool_val = false };

    var ev = DomEvent{
        .type_name = type_name,
        .bubbles = bubbles,
        .cancelable = cancelable,
    };
    const not_prevented = bridge.events.dispatch(bridge.dom, nid, &ev) catch |err| switch (err) {
        error.InvalidTarget => return .{ .bool_val = false },
        else => return bridge.failDispatch(err),
    };
    try bridge.syncWrappersToDom();
    return .{ .bool_val = not_prevented };
}
