const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const abort = @import("../fetch/abort.zig");
const collection_mod = @import("collection.zig");
const dom_exception = @import("dom_exception.zig");
const event_object_mod = @import("event_object.zig");
const host_fn_mod = @import("host_fn.zig");
const input = @import("devtools").input;
const members = @import("members.zig");
const node_state = @import("node_state.zig");
const plain_target = @import("plain_target.zig");
const shared = @import("shared.zig");

const Dom = dom_runtime_mod.Dom;
const NodeId = dom_runtime_mod.NodeId;
const DomEvent = dom_runtime_mod.Event;
const ListenerEntry = @typeInfo(@FieldType(dom_runtime_mod.EventDispatcher, "listeners").Slice).pointer.child;
const Value = js_mod.Value;
const Vm = js_mod.vm.Vm;
const JsObject = js_mod.value.JsObject;
const ActiveEvent = event_object_mod.ActiveEvent;
const Bridge = bridge_mod.Bridge;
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
    /// Ends it when it aborts.
    signal: Value = .undefined,
    in_use: bool = false,
    /// For the current collection.
    place: collection_mod.Place = .{},
};

/// The script listener behind an entry of the dispatcher, if it is one.
pub fn listenerOf(entry: *const ListenerEntry) ?*JsListener {
    return if (entry.callback == &domEventTrampoline and !entry.removed) @ptrCast(@alignCast(entry.ctx.?)) else null;
}

/// Runs a listener, and then the microtasks unless script dispatched the event. An exception of the
/// page is reported, after which the page carries on; any other error is returned.
pub fn callListener(self: *Bridge, callback: Value, this_val: Value, ev_obj: *JsObject) !void {
    if (!shared.isActive(self, callback)) return;
    const vm = &self.js.inner;
    const held = .{ callback, this_val, ev_obj };
    const record = vm.hold(&held);
    vm.holds = &record;
    defer vm.holds = record.outer;
    // The dispatcher goes on along the path.
    const outer_held = self.dom.holdNodes();
    defer self.dom.nodes.held_below = outer_held;
    const custom = &self.dom.nodes.custom;
    const outer_elements = custom.open();
    defer custom.close(outer_elements);
    {
        const outer = showEvent(self, ev_obj);
        defer self.window_event = outer;
        callCallback(vm, callback, this_val, .{ .object = ev_obj }) catch |err| try self.reportException(err);
    }
    vm.drainMicrotasks() catch |err| try self.reportException(err);
}

/// Makes the event that listeners run for `window.event`, unless its target is in a shadow tree.
/// Returns what to put back into `window_event`.
pub fn showEvent(self: *Bridge, ev_obj: *JsObject) ?*JsObject {
    const outer = self.window_event;
    const active = self.shared.active_event.?;
    const root = self.dom.get(self.dom.rootOfTree(active.event.current_target));
    const is_hidden = active.plain == null and root != null and root.?.isShadowRoot();
    self.window_event = if (is_hidden) null else ev_obj;
    return outer;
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

fn registerJsListener(self: *Bridge, node_id: NodeId, in: ListenerArguments) !void {
    const type_name = in.type_name.bytes;
    const options = in.options;
    if (findListener(self, node_id, type_name, in.callback, options.capture)) |known| {
        if (!abort.isAborted(known.signal)) return;
        drop(self, known);
    }
    self.hurryWhenFull(self.shared.listener_count, self.shared.listeners_due);
    const entry = for (self.shared.listeners) |*l| {
        if (l.in_use and abort.isAborted(l.signal)) drop(self, l);
        if (!l.in_use) break l;
    } else return error.ListenerLimitExceeded;
    entry.* = .{
        .bridge = self,
        .node_id = node_id,
        .callback = in.callback,
        .once = options.once,
        .signal = in.signal,
        .in_use = true,
    };
    self.shared.listener_count += 1;
    entry.id = self.events.addEventListener(node_id, type_name, domEventTrampoline, entry, options) catch |err| {
        release(self, entry);
        return err;
    };
}

fn findListener(self: *Bridge, node_id: NodeId, type_name: []const u8, callback: Value, capture: bool) ?*JsListener {
    for (self.shared.listeners) |*l| {
        if (l.in_use and l.node_id == node_id and l.callback.strictEquals(callback) and self.events.listensTo(l.id, type_name, capture)) return l;
    }
    return null;
}

fn drop(self: *Bridge, listener: *JsListener) void {
    _ = self.events.removeEventListener(listener.id);
    release(self, listener);
}

/// Drops the listeners of a document and what is in it, and of the window with its document.
pub fn dropWithin(self: *Bridge, document: NodeId) void {
    for (self.shared.listeners) |*l| {
        if (!l.in_use) continue;
        const is_within = if (l.node_id == self.dom.window_id) document == self.dom.root else self.dom.getRootNode(l.node_id, .{ .composed = true }) == document;
        if (is_within) drop(self, l);
    }
}

fn release(self: *Bridge, listener: *JsListener) void {
    listener.in_use = false;
    self.shared.listener_count -= 1;
}

pub fn install(self: *Bridge) !void {
    const heap = &self.js.inner.heap;
    const proto = self.element_proto.?;
    inline for (.{
        .{ "addEventListener", jsAddEventListener, 2 },
        .{ "removeEventListener", jsRemoveEventListener, 2 },
        .{ "dispatchEvent", jsDispatchEvent, 1 },
    }) |method| {
        const func = try heap.newBuiltin(method[0], host_fn_mod.guarded(method[1]), self, method[2]);
        try proto.set(heap.alloc(), method[0], .{ .native_fn = func });
    }
}

pub const clicking: []const members.Member = &.{members.method("click", 0, click)};

fn click(it: *members.Call) !Value {
    const bridge = it.bridge;
    if (input.isDisabledControl(bridge.dom, it.id)) return .undefined;
    const kept = try node_state.stateOf(bridge, it.object());
    if (kept.is_clicking) return .undefined;
    kept.is_clicking = true;
    defer kept.is_clicking = false;
    try it.vm.chargeElements(8 * bridge.shared.listener_count);
    var event: DomEvent = .{ .type_name = "click", .composed = true, .payload = .{ .pointer = .{ .pointer_id = -1, .pointer_type = "" } } };
    const sent = if (bridge.host.send_click) |sender| sender(bridge.host.ctx, it.id, &event) else bridge.events.dispatch(bridge.dom, it.id, &event);
    _ = sent catch |err| return bridge.failDispatch(err);
    return .undefined;
}

const Target = union(enum) {
    /// A node or the window.
    node: NodeId,
    plain: *plain_target.List,

    /// The window that it belongs to.
    fn owner(self: Target, bridge: *Bridge) *Bridge {
        return if (self == .node) bridge.at(self.node) else bridge;
    }

    /// What a method was called on, which is the window when it was called on nothing.
    fn of(vm: *Vm, bridge: *Bridge, this_val: Value) !Target {
        if (host_fn_mod.extractNodeId(this_val)) |node| return .{ .node = node };
        const of_window = if (this_val.isNullish()) bridge else shared.ofWindow(bridge, this_val);
        if (of_window) |own| return .{ .node = own.dom.window_id };
        if (plain_target.listenersOf(this_val)) |list| return .{ .plain = list };
        return vm.throwJsError("TypeError", "Illegal invocation");
    }
};

fn domEventTrampoline(ctx: ?*anyopaque, event: *DomEvent, _: *Dom) void {
    const listener: *JsListener = @ptrCast(@alignCast(ctx.?));
    if (!listener.in_use or abort.isAborted(listener.signal)) return;
    runDomListener(listener, event) catch |err| {
        if (event.listener_failure == null) event.listener_failure = err;
    };
}

fn runDomListener(listener: *JsListener, event: *DomEvent) !void {
    const bridge = listener.bridge;
    const callback = listener.callback;
    // The dispatcher has dropped it already, and the page may use its place again.
    if (listener.once) release(bridge, listener);

    const ev_obj = try objectFor(bridge, event);
    const cur_val = try event_object_mod.targetValue(bridge, event.current_target);
    const active = ActiveEvent{ .obj = ev_obj, .event = event, .outer = bridge.shared.active_event };
    bridge.shared.active_event = &active;
    defer bridge.shared.active_event = active.outer;

    try bridge.callListener(callback, cur_val, ev_obj);
}

/// The object of the event for the listener that runs next. Every listener of one dispatch gets the
/// same object, with its fields set again each time.
pub fn objectFor(bridge: *Bridge, event: *DomEvent) !*JsObject {
    // Another world or window can be the one that sent it.
    const before = bridge.enter();
    defer bridge.leave(before);
    const ev_obj: *JsObject = if (event.script_object) |existing| try event_object_mod.inWorld(bridge, @ptrCast(@alignCast(existing)), event) else made: {
        // The first listener of an event of the host.
        bridge.js.resetInstructionCount();
        const made = try newEventObject(bridge.at(event.target), event.payload);
        event.script_object = made;
        break :made made;
    };
    try setEventFields(bridge, ev_obj, event);
    return ev_obj;
}

const ListenerArguments = struct {
    type_name: *js_mod.value.JsString,
    callback: Value,
    options: dom_runtime_mod.ListenerOptions = .{},
    signal: Value = .undefined,

    /// Null when there is nothing to add or remove.
    fn read(vm: *Vm, comptime method: []const u8, args: []const Value) !?ListenerArguments {
        const failed = "Failed to execute '" ++ method ++ "' on 'EventTarget': ";
        if (args.len < 2) {
            return vm.throwJsError("TypeError", if (args.len == 0) failed ++ "2 arguments required, but only 0 present." else failed ++ "2 arguments required, but only 1 present.");
        }
        const type_name = try vm.valueToString(args[0]);
        if (!args[1].isNullish() and !event_object_mod.isObject(args[1])) return vm.throwJsError("TypeError", failed ++ "parameter 2 is not of type 'Object'.");
        var out: ListenerArguments = .{ .type_name = type_name, .callback = args[1] };
        const options: Value = if (args.len > 2) args[2] else .undefined;
        if (event_object_mod.isObject(options)) {
            out.options.capture = (try vm.getNamed(options, "capture")).isTruthy();
            // The rest is about what a listener does and not about which one it is.
            if (comptime std.mem.eql(u8, method, "addEventListener")) {
                out.options.once = (try vm.getNamed(options, "once")).isTruthy();
                out.options.passive = (try vm.getNamed(options, "passive")).isTruthy();
                out.signal = try vm.getNamed(options, "signal");
                if (out.signal != .undefined and abort.signalOf(out.signal) == null) return vm.throwJsError("TypeError", failed ++ "member signal is not of type AbortSignal.");
            }
        } else out.options.capture = options.isTruthy();
        return if (args[1].isNullish()) null else out;
    }
};

fn jsAddEventListener(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const target = try Target.of(vm, bridgeFromCtx(ctx), this_val);
    const bridge = target.owner(bridgeFromCtx(ctx));
    const in = try ListenerArguments.read(vm, "addEventListener", args) orelse return .undefined;
    if (abort.isAborted(in.signal)) return .undefined;
    switch (target) {
        .node => |node| try registerJsListener(bridge, node, in),
        .plain => |list| try plain_target.add(bridge, list, .{ .type_name = in.type_name, .callback = in.callback, .capture = in.options.capture, .once = in.options.once, .passive = in.options.passive, .signal = in.signal }),
    }
    return .undefined;
}

fn jsRemoveEventListener(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const target = try Target.of(vm, bridgeFromCtx(ctx), this_val);
    const bridge = target.owner(bridgeFromCtx(ctx));
    const in = try ListenerArguments.read(vm, "removeEventListener", args) orelse return .undefined;
    switch (target) {
        .node => |node| {
            const listener = findListener(bridge, node, in.type_name.bytes, in.callback, in.options.capture) orelse return .undefined;
            drop(bridge, listener);
        },
        .plain => |list| try plain_target.remove(vm, list, in.type_name.bytes, in.callback, in.options.capture),
    }
    return .undefined;
}

fn jsDispatchEvent(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const target = try Target.of(vm, bridgeFromCtx(ctx), this_val);
    const bridge = target.owner(bridgeFromCtx(ctx));
    var in = try ScriptEvent.read(vm, bridge, args);
    const record = vm.hold(&in.held);
    vm.holds = &record;
    defer vm.holds = record.outer;
    const obj = in.held[0].object;
    const state = event_object_mod.stateOf(obj);
    if (event_object_mod.takeStopped(obj)) return .{ .bool_val = !in.event.default_prevented };
    switch (target) {
        .node => |node| {
            // Each node of the path looks through them all.
            try vm.chargeElements(8 * bridge.shared.listener_count);
            state.target = try event_object_mod.targetValue(bridge, node);
            defer state.is_prevented = in.event.default_prevented;
            return .{ .bool_val = send(bridge, node, state, &in.event) catch |err| switch (err) {
                error.InvalidTarget => return .{ .bool_val = false },
                else => return bridge.failDispatch(err),
            } };
        },
        .plain => |list| {
            state.target = this_val;
            defer state.is_prevented = in.event.default_prevented;
            plain_target.dispatch(bridge, list, this_val, obj, &in.event) catch |err| return bridge.failDispatch(err);
            return .{ .bool_val = !in.event.default_prevented };
        },
    }
}

/// A click does what the element does when the user clicks it.
fn send(bridge: *Bridge, node: NodeId, state: *const event_object_mod.State, event: *DomEvent) !bool {
    if (state.class.is(.MouseEvent) and std.mem.eql(u8, event.type_name, "click")) {
        if (bridge.host.send_click) |sender| return sender(bridge.host.ctx, node, event);
    }
    return bridge.events.dispatch(bridge.dom, node, event);
}

/// An event that a script dispatches.
const ScriptEvent = struct {
    event: DomEvent,
    /// The event object and its type, which `event` points to: the caller holds them.
    held: [2]Value,

    fn read(vm: *Vm, bridge: *Bridge, args: []const Value) !ScriptEvent {
        const failed = "Failed to execute 'dispatchEvent' on 'EventTarget': ";
        if (args.len == 0) return vm.throwJsError("TypeError", failed ++ "1 argument required, but only 0 present.");
        if (!event_object_mod.isEvent(args[0])) return vm.throwJsError("TypeError", failed ++ "parameter 1 is not of type 'Event'.");
        const obj = args[0].object;
        var active = bridge.shared.active_event;
        while (active) |outer| : (active = outer.outer) {
            if (outer.obj == obj) return dom_exception.throw(bridge, "InvalidStateError", failed ++ "The event is already being dispatched.");
        }
        const state = event_object_mod.stateOf(obj);
        const type_str = state.type_name orelse return dom_exception.throw(bridge, "InvalidStateError", failed ++ "The event provided is uninitialized.");
        state.is_trusted = false;
        state.elsewhere = null;
        return .{ .held = .{ args[0], .{ .string = type_str } }, .event = .{
            .type_name = type_str.bytes,
            .bubbles = state.bubbles,
            .cancelable = state.cancelable,
            .composed = state.composed,
            .default_prevented = state.is_prevented,
            .related_target = host_fn_mod.extractNodeId(state.related) orelse dom_runtime_mod.none,
            .script_object = obj,
        } };
    }
};
