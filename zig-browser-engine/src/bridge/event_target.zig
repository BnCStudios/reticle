const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const attribute_nodes = @import("attribute_nodes.zig");
const event_object_mod = @import("event_object.zig");
const host_fn_mod = @import("host_fn.zig");
const window_mod = @import("window.zig");

const Dom = dom_runtime_mod.Dom;
const NodeId = dom_runtime_mod.NodeId;
const DomEvent = dom_runtime_mod.Event;
const ListenerEntry = @typeInfo(@FieldType(dom_runtime_mod.EventDispatcher, "listeners").Slice).pointer.child;
const Value = js_mod.Value;
const Vm = js_mod.vm.Vm;
const JsObject = js_mod.value.JsObject;
const ActiveEvent = event_object_mod.ActiveEvent;
const Bridge = bridge_mod.Bridge;
const addHostMethod = host_fn_mod.addHostMethod;
const bridgeFromCtx = host_fn_mod.bridgeFromCtx;
const newEventObject = event_object_mod.newEventObject;
const setEventFields = event_object_mod.setEventFields;
const vmFromOpaque = host_fn_mod.vmFromOpaque;

pub const JsListener = struct {
    bridge: *Bridge,
    node_id: NodeId,
    /// A function, or an object with a `handleEvent` method.
    callback: Value,
    /// Its number at the dispatcher.
    id: u64 = 0,
    once: bool = false,
    in_use: bool = false,
    /// The root of the tree of the node and whether this stays, as the current collection found.
    tree: NodeId = dom_runtime_mod.none,
    kept: bool = false,
};

/// The script listener behind an entry of the dispatcher, if it is one.
pub fn listenerOf(entry: *const ListenerEntry) ?*JsListener {
    return if (entry.callback == &domEventTrampoline and !entry.removed) @ptrCast(@alignCast(entry.ctx.?)) else null;
}

/// Runs a listener, and then the microtasks unless script dispatched the event. An exception of the
/// page goes to the console, after which the page carries on; any other error is returned.
pub fn callListener(self: *Bridge, callback: Value, this_val: Value, ev_obj: *JsObject) !void {
    const vm = &self.js.inner;
    const held = .{ callback, this_val, ev_obj };
    const record = vm.hold(&held);
    vm.holds = &record;
    defer vm.holds = record.outer;
    callCallback(vm, callback, this_val, .{ .object = ev_obj }) catch |err| try self.reportException(err);
    vm.drainMicrotasks() catch |err| try self.reportException(err);
}

fn callCallback(vm: *Vm, callback: Value, this_val: Value, event: Value) !void {
    if (callback == .function or callback == .native_fn) {
        _ = try vm.callVisible(callback, this_val, &.{event});
        return;
    }
    const handler = try vm.getNamed(callback, "handleEvent");
    if (handler != .function and handler != .native_fn) return vm.throwJsError("TypeError", "EventListener.handleEvent is not a function");
    const held = .{handler};
    const record = vm.hold(&held);
    vm.holds = &record;
    defer vm.holds = record.outer;
    _ = try vm.callVisible(handler, callback, &.{event});
}

fn registerJsListener(self: *Bridge, node_id: NodeId, type_name: []const u8, callback: Value, options: dom_runtime_mod.ListenerOptions) !void {
    if (findListener(self, node_id, type_name, callback, options.capture) != null) return;
    self.hurryWhenFull(self.listener_count, self.listeners_due);
    const entry = for (self.listeners) |*l| {
        if (!l.in_use) break l;
    } else return error.ListenerLimitExceeded;
    entry.* = .{
        .bridge = self,
        .node_id = node_id,
        .callback = callback,
        .once = options.once,
        .in_use = true,
    };
    self.listener_count += 1;
    entry.id = self.events.addEventListener(node_id, type_name, domEventTrampoline, entry, options) catch |err| {
        release(self, entry);
        return err;
    };
}

fn findListener(self: *Bridge, node_id: NodeId, type_name: []const u8, callback: Value, capture: bool) ?*JsListener {
    for (self.listeners) |*l| {
        if (l.in_use and l.node_id == node_id and l.callback.strictEquals(callback) and self.events.listensTo(l.id, type_name, capture)) return l;
    }
    return null;
}

fn release(self: *Bridge, listener: *JsListener) void {
    listener.in_use = false;
    self.listener_count -= 1;
}

pub fn install(self: *Bridge) !void {
    try addMethods(self, self.element_proto.?);
}

/// The window has these as properties of its own.
pub fn addMethods(self: *Bridge, obj: *JsObject) !void {
    const vm = &self.js.inner;
    try addHostMethod(vm, obj, "addEventListener", self, jsAddEventListener);
    try addHostMethod(vm, obj, "removeEventListener", self, jsRemoveEventListener);
    try addHostMethod(vm, obj, "dispatchEvent", self, jsDispatchEvent);
}

/// What `new EventTarget()` makes. Its listeners are not kept yet, so an event finds none.
pub const PlainTarget = js_mod.internal.Slot(struct {}, "EventTarget");

const Target = union(enum) {
    node: NodeId,
    window: *JsObject,
    plain,

    /// What a method was called on, which is the window when it was called on nothing.
    fn of(vm: *Vm, bridge: *Bridge, this_val: Value) !Target {
        if (host_fn_mod.extractNodeId(this_val)) |node| return .{ .node = node };
        if (bridge.window_obj) |window| {
            if (this_val.isNullish() or (this_val == .object and this_val.object == window)) return .{ .window = window };
        }
        if (PlainTarget.of(this_val) != null or attribute_nodes.isAttribute(this_val)) return .plain;
        return vm.throwJsError("TypeError", "Illegal invocation");
    }
};

fn domEventTrampoline(ctx: ?*anyopaque, event: *DomEvent, _: *Dom) void {
    const listener: *JsListener = @ptrCast(@alignCast(ctx.?));
    if (!listener.in_use) return;
    runDomListener(listener, event) catch |err| {
        if (event.listener_failure == null) event.listener_failure = err;
    };
}

fn runDomListener(listener: *JsListener, event: *DomEvent) !void {
    const bridge = listener.bridge;
    const callback = listener.callback;
    // The dispatcher has dropped it already, and the page may use its place again.
    if (listener.once) release(bridge, listener);

    // Every listener of one dispatch gets the same object, with its fields set again each time.
    const ev_obj: *JsObject = if (event.script_object) |existing| @ptrCast(@alignCast(existing)) else made: {
        // The first listener of an event of the host.
        bridge.js.resetInstructionCount();
        break :made try newEventObject(bridge, event.payload);
    };
    event.script_object = ev_obj;
    const cur_val = try event_object_mod.targetValue(bridge, event.current_target);
    try setEventFields(bridge, ev_obj, event);

    const active = ActiveEvent{ .obj = ev_obj, .event = event, .outer = bridge.active_event };
    bridge.active_event = &active;
    defer bridge.active_event = active.outer;

    try bridge.callListener(callback, cur_val, ev_obj);
}

pub const ListenerArguments = struct {
    type_name: []const u8,
    callback: Value,
    options: dom_runtime_mod.ListenerOptions = .{},

    /// Null when there is nothing to add or remove.
    fn read(vm: *Vm, comptime method: []const u8, args: []const Value) !?ListenerArguments {
        const failed = "Failed to execute '" ++ method ++ "' on 'EventTarget': ";
        if (args.len < 2) {
            return vm.throwJsError("TypeError", if (args.len == 0) failed ++ "2 arguments required, but only 0 present." else failed ++ "2 arguments required, but only 1 present.");
        }
        const type_name = (try vm.valueToString(args[0])).bytes;
        if (!args[1].isNullish() and !event_object_mod.isObject(args[1])) return vm.throwJsError("TypeError", failed ++ "parameter 2 is not of type 'Object'.");
        var out: ListenerArguments = .{ .type_name = type_name, .callback = args[1] };
        const options: Value = if (args.len > 2) args[2] else .undefined;
        if (event_object_mod.isObject(options)) {
            out.options.capture = (try vm.getNamed(options, "capture")).isTruthy();
            // The rest is about what a listener does and not about which one it is.
            if (comptime std.mem.eql(u8, method, "addEventListener")) {
                out.options.once = (try vm.getNamed(options, "once")).isTruthy();
                out.options.passive = (try vm.getNamed(options, "passive")).isTruthy();
            }
        } else out.options.capture = options.isTruthy();
        return if (args[1].isNullish()) null else out;
    }
};

fn jsAddEventListener(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = bridgeFromCtx(ctx);
    const target = try Target.of(vm, bridge, this_val);
    const in = try ListenerArguments.read(vm, "addEventListener", args) orelse return .undefined;
    switch (target) {
        .node => |node| try registerJsListener(bridge, node, in.type_name, in.callback, in.options),
        .window => try window_mod.addListener(bridge, in),
        .plain => {},
    }
    return .undefined;
}

fn jsRemoveEventListener(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = bridgeFromCtx(ctx);
    const target = try Target.of(vm, bridge, this_val);
    const in = try ListenerArguments.read(vm, "removeEventListener", args) orelse return .undefined;
    switch (target) {
        .node => |node| {
            const listener = findListener(bridge, node, in.type_name, in.callback, in.options.capture) orelse return .undefined;
            _ = bridge.events.removeEventListener(listener.id);
            release(bridge, listener);
        },
        .window => window_mod.removeListener(bridge, in),
        .plain => {},
    }
    return .undefined;
}

fn jsDispatchEvent(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = bridgeFromCtx(ctx);
    const target = try Target.of(vm, bridge, this_val);
    var in = try ScriptEvent.read(vm, bridge, args);
    const record = vm.hold(&in.held);
    vm.holds = &record;
    defer vm.holds = record.outer;
    const target_val: Value = switch (target) {
        .node => |node| try event_object_mod.targetValue(bridge, node),
        .window => |window| .{ .object = window },
        .plain => this_val,
    };
    try in.held[0].object.set(vm.heap.alloc(), "target", target_val);
    // Each node of the path looks through them all.
    try vm.chargeElements(8 * bridge.listener_count);
    switch (target) {
        .node => |node| return .{ .bool_val = bridge.events.dispatch(bridge.dom, node, &in.event) catch |err| switch (err) {
            error.InvalidTarget => return .{ .bool_val = false },
            else => return bridge.failDispatch(err),
        } },
        .window => |window| window_mod.runListeners(bridge, window, in.held[0].object, &in.event) catch |err| return bridge.failDispatch(err),
        .plain => {},
    }
    return .{ .bool_val = !in.event.default_prevented };
}

/// An event that a script dispatches, on a node or on the window.
pub const ScriptEvent = struct {
    event: DomEvent,
    /// The event object and its type, which `event` points to: the caller holds them.
    held: [2]Value,

    pub fn read(vm: *Vm, bridge: *Bridge, args: []const Value) !ScriptEvent {
        const failed = "Failed to execute 'dispatchEvent' on 'EventTarget': ";
        if (args.len == 0) return vm.throwJsError("TypeError", failed ++ "1 argument required, but only 0 present.");
        if (!event_object_mod.isEvent(args[0])) return vm.throwJsError("TypeError", failed ++ "parameter 1 is not of type 'Event'.");
        const obj = args[0].object;
        var active = bridge.active_event;
        while (active) |outer| : (active = outer.outer) {
            if (outer.obj == obj) return vm.throwJsError("InvalidStateError", failed ++ "The event is already being dispatched.");
        }
        try obj.set(vm.heap.alloc(), "isTrusted", .{ .bool_val = false });
        const type_str = try vm.valueToString(obj.getOwn("type") orelse .undefined);
        return .{ .held = .{ args[0], .{ .string = type_str } }, .event = .{
            .type_name = type_str.bytes,
            .bubbles = event_object_mod.flagOf(obj, "bubbles"),
            .cancelable = event_object_mod.flagOf(obj, "cancelable"),
            .composed = event_object_mod.isComposed(args[0]),
            .default_prevented = event_object_mod.flagOf(obj, "defaultPrevented"),
            .script_object = obj,
        } };
    }
};
