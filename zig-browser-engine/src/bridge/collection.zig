//! Which script values the document and the host need when the JavaScript heap is collected.
//!
//! The wrapper of a node, with everything the page put on it, and the listeners of the node stay
//! while the node is in the document or script can reach the wrapper of any node of its tree. When
//! neither is so, script cannot get to them again and they go.

const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const dom_exception_mod = @import("dom_exception.zig");
const event_target_mod = @import("event_target.zig");
const interfaces_mod = @import("interfaces.zig");

const NodeId = dom_runtime_mod.NodeId;
const Bridge = bridge_mod.Bridge;
const JsObject = js_mod.value.JsObject;
const Tracer = js_mod.Tracer;

pub fn install(self: *Bridge) !void {
    self.js.inner.host = .{ .ctx = self, .roots = visitRoots, .extend = visitReached, .forget = forgetRest, .make = interfaces_mod.make, .dress_error = dom_exception_mod.dress };
    self.wrappers_due = nextDue(0, self.max_wrappers);
    self.listeners_due = nextDue(0, self.listeners.len);
}

/// To be called before something is added to a table that only a collection makes room in.
pub fn hurryWhenFull(self: *Bridge, used: usize, due: usize) void {
    if (used >= due) self.js.inner.heap.hurry();
}

fn nextDue(used: usize, limit: usize) usize {
    return used + (limit - used) / 2;
}

fn bridgeOf(ctx: *anyopaque) *Bridge {
    return @ptrCast(@alignCast(ctx));
}

fn visitRoots(ctx: *anyopaque, tracer: *Tracer) void {
    const self = bridgeOf(ctx);
    visitObjects(self, tracer);
    tracer.visit(self.interfaces);
    tracer.visit(.{ self.window_handlers, self.interned, self.changed_sheets.items });
    var adopted = self.adopted.valueIterator();
    while (adopted.next()) |tree| tracer.visit(tree.*);
    for (self.decodes.items) |*known| tracer.visit(known.promise);
    for (self.timers.entries.items) |timer| if (!timer.cancelled) tracer.visit(timer.callback);
    for (self.timers.raf_entries.items) |frame| if (!frame.cancelled) tracer.visit(frame.callback);
    for (self.devtools.remote_objects) |entry| if (entry.in_use) tracer.visit(entry.val);
    var active = self.active_event;
    while (active) |event| : (active = event.outer) tracer.visit(event.obj);

    if (self.fetch_host) |*fetch| {
        visitObjects(fetch, tracer);
        for (fetch.fetch_state.in_flight.items) |*flight| {
            if (flight.settled) continue;
            tracer.visit(.{ flight.promise, flight.response_obj, flight.signal });
        }
        // Time aborts these, whether or not script still has them.
        for (fetch.fetch_state.signal_timeouts.items) |timeout| tracer.visit(timeout.signal);
    }
    if (self.storage_host) |*storage| {
        visitObjects(storage, tracer);
        for (&storage.open_txs) |*slot| if (slot.in_use) tracer.visit(slot.tx_obj);
        for (&storage.pending_opens) |*slot| if (slot.in_use) tracer.visit(.{ slot.req_obj, slot.done, slot.aborted });
    }
    if (self.streaming_host) |*streaming| {
        const state = streaming.state;
        visitObjects(state, tracer);
        for (&state.es_slots) |*slot| visitStream(state.allocator, slot, tracer);
        for (&state.ws_slots) |*slot| visitStream(state.allocator, slot, tracer);
    }

    findTrees(self) catch {
        tracer.failed = true;
        return;
    };
    _ = visitTrees(self, tracer);
}

/// Every object that `host` has a field for.
fn visitObjects(host: anytype, tracer: *Tracer) void {
    const Host = @typeInfo(@TypeOf(host)).pointer.child;
    inline for (comptime std.meta.fieldNames(Host)) |name| switch (@FieldType(Host, name)) {
        *JsObject, ?*JsObject => tracer.visit(@field(host, name)),
        else => {},
    };
}

/// The slot of an EventSource or a WebSocket. Once it is over, only script keeps its object.
fn visitStream(allocator: std.mem.Allocator, slot: anytype, tracer: *Tracer) void {
    if (!slot.in_use) return;
    if (!isOver(slot)) return tracer.visit(.{ slot.js_obj, slot.listeners });
    for (&slot.listeners) |*listener| {
        if (listener.in_use) allocator.free(listener.event_type);
        listener.* = .{};
    }
}

/// Whether nothing comes from the connection any more. A blocked WebSocket is closed from the
/// start, but its page has to be told.
fn isOver(slot: anytype) bool {
    return if (@TypeOf(slot.ready_state) == u8) slot.ready_state == 2 else slot.ready_state == .closed and !slot.blocked;
}

/// Note the tree of every wrapper and listener, and which of the trees stay whatever script has.
fn findTrees(self: *Bridge) !void {
    self.reached_trees.clearRetainingCapacity();
    const open = if (self.loads) |loads| loads.items.items else &.{};
    const scripts = if (self.loads) |loads| loads.scripts.items else &.{};
    try self.reached_trees.ensureTotalCapacity(self.allocator, @intCast(2 + open.len + scripts.len + self.wrappers.count() + self.listener_count));
    self.reached_trees.putAssumeCapacity(treeOf(self, self.dom.root), {});
    // Their events are still to come.
    for (open) |load| self.reached_trees.putAssumeCapacity(treeOf(self, load.node), {});
    for (scripts) |node| self.reached_trees.putAssumeCapacity(treeOf(self, node), {});
    if (self.loads) |loads| if (loads.current != dom_runtime_mod.none) self.reached_trees.putAssumeCapacity(treeOf(self, loads.current), {});
    for (self.wrappers.keys(), self.wrappers.values()) |node, *wrapper| {
        wrapper.tree = treeOf(self, node);
        wrapper.kept = false;
    }
    for (self.listeners) |*listener| {
        if (!listener.in_use) continue;
        listener.tree = treeOf(self, listener.node_id);
        listener.kept = false;
        // The path of an event still leads to nodes that a listener took out of the document.
        if (self.events.dispatch_depth > 0) self.reached_trees.putAssumeCapacity(listener.tree, {});
    }
}

fn treeOf(self: *const Bridge, node: NodeId) NodeId {
    if (node == dom_runtime_mod.window) return self.dom.root;
    return self.dom.getRootNode(node, .{ .composed = true });
}

/// Returns whether anything was new.
fn visitTrees(self: *Bridge, tracer: *Tracer) bool {
    var found = false;
    for (self.wrappers.values()) |*wrapper| {
        if (wrapper.kept or !self.reached_trees.contains(wrapper.tree)) continue;
        wrapper.kept = true;
        tracer.visit(wrapper.*);
        found = true;
    }
    for (self.listeners) |*listener| {
        if (!listener.in_use or listener.kept or !self.reached_trees.contains(listener.tree)) continue;
        listener.kept = true;
        tracer.visit(.{ listener.callback, listener.signal });
        found = true;
    }
    return found;
}

fn visitReached(ctx: *anyopaque, tracer: *Tracer) bool {
    const self = bridgeOf(ctx);
    for (self.wrappers.values()) |*wrapper| {
        if (wrapper.kept) continue;
        if (tracer.isLive(wrapper.obj)) self.reached_trees.putAssumeCapacity(wrapper.tree, {});
    }
    return visitTrees(self, tracer);
}

fn forgetRest(ctx: *anyopaque, tracer: *const Tracer) void {
    const self = bridgeOf(ctx);
    var left = self.wrappers.count();
    while (left > 0) {
        left -= 1;
        if (!self.wrappers.values()[left].kept) self.wrappers.swapRemoveAt(left);
    }

    for (self.events.listeners.items) |*entry| {
        if (event_target_mod.listenerOf(entry)) |listener| if (!listener.kept) {
            entry.removed = true;
        };
    }
    for (self.listeners) |*listener| {
        if (!listener.in_use or listener.kept) continue;
        listener.in_use = false;
        self.listener_count -= 1;
    }

    if (self.fetch_host) |*fetch| {
        const flights = &fetch.fetch_state.in_flight;
        var kept: usize = 0;
        for (flights.items) |*flight| {
            if (flight.settled) {
                flight.deinit(fetch.fetch_state.allocator);
                continue;
            }
            flights.items[kept] = flight.*;
            kept += 1;
        }
        flights.items.len = kept;
    }
    if (self.streaming_host) |*streaming| {
        const state = streaming.state;
        for (&state.es_slots) |*slot| if (slot.in_use and isOver(slot) and !tracer.isLive(slot.js_obj.?)) slot.deinit(state.allocator);
        for (&state.ws_slots) |*slot| if (slot.in_use and isOver(slot) and !tracer.isLive(slot.js_obj.?)) slot.deinit(state.allocator);
    }
    self.wrappers_due = nextDue(self.wrappers.count(), self.max_wrappers);
    self.listeners_due = nextDue(self.listener_count, self.listeners.len);
}
