//! Listeners of event targets that are not in the document: what `new EventTarget()` and its
//! subclasses make, and `Attr`. The object itself keeps them, so they go when it goes.

const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const abort = @import("../fetch/abort.zig");
const attribute_nodes = @import("attribute_nodes.zig");
const event_object = @import("event_object.zig");

const Bridge = bridge_mod.Bridge;
const DomEvent = dom_runtime_mod.Event;
const JsObject = js_mod.value.JsObject;
const JsString = js_mod.value.JsString;
const Value = js_mod.Value;
const Vm = js_mod.vm.Vm;

const Listener = struct {
    /// Later listeners have higher ones.
    id: u64 = 0,
    type_name: *JsString,
    /// A function, or an object with a `handleEvent` method.
    callback: Value,
    capture: bool,
    once: bool,
    passive: bool,
    /// Ends it when it aborts.
    signal: Value = .undefined,

    fn isOver(self: *const Listener) bool {
        return abort.isAborted(self.signal);
    }

    fn is(self: *const Listener, type_name: []const u8, callback: Value, capture: bool) bool {
        return self.capture == capture and self.callback.strictEquals(callback) and std.mem.eql(u8, self.type_name.bytes, type_name);
    }

    fn compare(id: u64, self: Listener) std.math.Order {
        return std.math.order(id, self.id);
    }
};

/// In the order in which they were added.
pub const List = std.ArrayListUnmanaged(Listener);

pub const PlainTarget = js_mod.internal.Slot(struct { listeners: List = .empty }, "EventTarget");

/// The listeners of `val`, or null when it is no such target.
pub fn listenersOf(val: Value) ?*List {
    if (PlainTarget.of(val)) |state| return &state.listeners;
    return attribute_nodes.listenersOf(val);
}

pub fn add(bridge: *Bridge, list: *List, listener: Listener) !void {
    const vm = &bridge.js.inner;
    try vm.chargeElements(list.items.len);
    dropEnded(list);
    for (list.items) |*known| if (known.is(listener.type_name.bytes, listener.callback, listener.capture)) return;
    try vm.heap.checkGrowth(list);
    try list.append(vm.heap.alloc(), listener);
    list.items[list.items.len - 1].id = bridge.events.takeId();
}

fn dropEnded(list: *List) void {
    var kept: usize = 0;
    for (list.items) |listener| {
        if (listener.isOver()) continue;
        list.items[kept] = listener;
        kept += 1;
    }
    list.shrinkRetainingCapacity(kept);
}

pub fn remove(vm: *Vm, list: *List, type_name: []const u8, callback: Value, capture: bool) !void {
    try vm.chargeElements(list.items.len);
    for (list.items, 0..) |*known, i| if (known.is(type_name, callback, capture)) {
        _ = list.orderedRemove(i);
        return;
    };
}

/// Runs what listens to `event` on `target`, whose listeners `list` has. The caller holds both.
pub fn dispatch(bridge: *Bridge, list: *List, target: Value, obj: *JsObject, event: *DomEvent) !void {
    const vm = &bridge.js.inner;
    event.phase = .at_target;
    defer event.phase = .none;
    const active: event_object.ActiveEvent = .{ .obj = obj, .event = event, .plain = target, .outer = bridge.shared.active_event };
    bridge.shared.active_event = &active;
    defer bridge.shared.active_event = active.outer;

    // Listeners that are added from here on wait for the next event.
    const end = bridge.events.takeId();
    for ([_]bool{ true, false }) |capture| {
        if (event.propagation_stopped) return;
        var after: u64 = 0;
        while (next(list, after, end, event.type_name, capture)) |i| {
            if (event.immediate_stopped) return;
            const listener = list.items[i];
            try vm.chargeElements(1 + list.items.len);
            after = listener.id;
            if (listener.once) _ = list.orderedRemove(i);
            event.in_passive_listener = listener.passive;
            defer event.in_passive_listener = false;
            try bridge.callListener(listener.callback, target, obj);
            if (event.listener_failure) |err| return err;
        }
    }
}

/// The place of the first listener for this phase with a number between the two.
fn next(list: *const List, after: u64, end: u64, type_name: []const u8, capture: bool) ?usize {
    const start = std.sort.upperBound(Listener, list.items, after, Listener.compare);
    for (list.items[start..], start..) |*listener, i| {
        if (listener.id >= end) return null;
        if (listener.capture == capture and !listener.isOver() and std.mem.eql(u8, listener.type_name.bytes, type_name)) return i;
    }
    return null;
}
