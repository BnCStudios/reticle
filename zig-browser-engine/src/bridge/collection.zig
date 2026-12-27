//! Which script values the document and the host need when the JavaScript heap is collected.
//!
//! The wrapper of a node, with everything the page put on it, and the listeners of the node stay
//! while the node is in the document or script can reach the wrapper of any node of its tree. When
//! neither is so, script cannot get to them again and they go. The nodes themselves then go too, unless
//! the host needs them.

const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const dom_exception_mod = @import("dom_exception.zig");
const event_target_mod = @import("event_target.zig");
const interfaces_mod = @import("interfaces.zig");
const rejections_mod = @import("rejections.zig");
const style_sheets_mod = @import("style_sheets.zig");

const NodeId = dom_runtime_mod.NodeId;
const Bridge = bridge_mod.Bridge;
const JsObject = js_mod.value.JsObject;
const Tracer = js_mod.Tracer;

/// What a collection knows of the nodes that have the same root, shadow trees included.
const Tree = struct {
    /// The first of its wrappers in `Bridge.wrappers` and of its listeners.
    wrappers: ?usize = null,
    listeners: ?usize = null,
    is_reached: bool = false,
};

pub const Trees = std.AutoHashMapUnmanaged(NodeId, Tree);

/// Where a wrapper or listener belongs: the root of its tree and the next one of that.
pub const Place = struct {
    tree: NodeId = dom_runtime_mod.none,
    next: ?usize = null,
};

pub fn install(self: *Bridge) !void {
    self.js.inner.host = .{ .ctx = self, .roots = visitRoots, .extend = visitReached, .forget = forgetRest };
    self.js.inner.realm.host = .{
        .ctx = self,
        .make = interfaces_mod.make,
        .dress_error = dom_exception_mod.dress,
        .rejected = rejections_mod.rejected,
        .handled_late = rejections_mod.handledLate,
    };
    self.listeners_due = nextDue(0, self.listeners.len);
}

/// To be called before something is added to a table that only a collection makes room in.
pub fn hurryWhenFull(self: *Bridge, used: usize, due: usize) void {
    if (used >= due) self.js.inner.heap.hurry();
}

/// Has a collection soon when many nodes were made since the last one, as it frees the unused ones.
pub fn hurryForNodes(self: *Bridge) void {
    if (self.dom.needsFreeing()) self.js.inner.heap.hurry();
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
    forgetOldSheets(self);
    tracer.visit(.{ self.window_handlers, self.interned, self.changed_sheets.items });
    if (self.adopted.get(self.dom.root)) |adopted| tracer.visit(adopted);
    for (self.rejections.waiting()) |item| tracer.visit(item.promise);
    for (self.decodes.items) |*known| tracer.visit(known.promise);
    for (self.timers.entries.items) |timer| if (!timer.cancelled) tracer.visit(timer.callback);
    for (self.timers.raf_entries.items) |frame| if (!frame.cancelled) tracer.visit(frame.callback);
    var held = self.devtools.remote_objects.values.valueIterator();
    while (held.next()) |val| tracer.visit(val.*);
    for (self.devtools.awaited.items) |waiting| tracer.visit(waiting.promise);
    var active = self.active_event;
    while (active) |event| : (active = event.outer) tracer.visit(event.obj);

    if (self.fetch_host) |*fetch| {
        visitObjects(fetch, tracer);
        for (fetch.fetch_state.in_flight.items) |*flight| {
            if (flight.settled) continue;
            tracer.visit(.{ flight.promise, flight.response_obj, flight.signal });
        }
        for (fetch.fetch_state.open.items) |*open| tracer.visit(.{ open.promise, open.signal });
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

    findTrees(self, tracer) catch {
        tracer.failed = true;
    };
}

/// What script did to a sheet counts no more once its element has another one or none.
fn forgetOldSheets(self: *Bridge) void {
    var i = self.changed_sheets.items.len;
    while (i > 0) {
        i -= 1;
        const sheet = self.changed_sheets.items[i];
        if (style_sheets_mod.elementOf(self, sheet) != null) continue;
        sheet.is_listed = false;
        _ = self.changed_sheets.swapRemove(i);
    }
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

/// Notes the tree of every wrapper and listener, and visits the trees that stay whatever script has.
fn findTrees(self: *Bridge, tracer: *Tracer) !void {
    self.trees.clearRetainingCapacity();
    const open = if (self.loads) |loads| loads.items.items else &.{};
    const scripts = if (self.loads) |loads| loads.scripts.items else &.{};
    try self.trees.ensureTotalCapacity(self.allocator, @intCast(2 + open.len + scripts.len + self.wrappers.count() + self.listener_count));
    for (self.wrappers.keys(), self.wrappers.values(), 0..) |node, *wrapper, i| wrapper.place = join(self, node, .wrappers, i);
    for (self.listeners, 0..) |*listener, i| {
        if (listener.in_use) listener.place = join(self, listener.node_id, .listeners, i);
    }
    keepNode(self, self.dom.root, tracer);
    noteDocuments(self, self.dom.root, tracer);
    // Their events are still to come.
    for (open) |load| keepNode(self, load.node, tracer);
    for (scripts) |node| keepNode(self, node, tracer);
    if (self.loads) |loads| if (loads.current != dom_runtime_mod.none) keepNode(self, loads.current, tracer);
    // The path of an event still leads to nodes that a listener took out of the document.
    if (self.events.dispatch_depth > 0) for (self.listeners) |*listener| {
        if (listener.in_use) _ = visitTree(self, listener.place.tree, tracer);
    };
}

fn treeOf(self: *const Bridge, node: NodeId) NodeId {
    const dom = self.dom;
    if (node == dom_runtime_mod.window) return dom.root;
    var top = dom.getRootNode(node, .{ .composed = true });
    // The content of a template belongs to that.
    while (dom.get(top)) |n| {
        if (n.shadow_host == dom_runtime_mod.none) break;
        top = dom.getRootNode(n.shadow_host, .{ .composed = true });
    }
    return top;
}

fn keepNode(self: *Bridge, node: NodeId, tracer: *Tracer) void {
    const tree = self.trees.getOrPutAssumeCapacity(treeOf(self, node));
    if (!tree.found_existing) tree.value_ptr.* = .{};
    _ = visitTree(self, tree.key_ptr.*, tracer);
}

fn join(self: *Bridge, node: NodeId, comptime list: std.meta.FieldEnum(Tree), i: usize) Place {
    const tree = self.trees.getOrPutAssumeCapacity(treeOf(self, node));
    if (!tree.found_existing) tree.value_ptr.* = .{};
    const first = &@field(tree.value_ptr, @tagName(list));
    defer first.* = i;
    return .{ .tree = tree.key_ptr.*, .next = first.* };
}

fn isKept(self: *const Bridge, place: Place) bool {
    return self.trees.get(place.tree).?.is_reached;
}

/// A node leads to its document, and that to the one of the contents of its templates.
fn noteDocuments(self: *Bridge, node: NodeId, tracer: *Tracer) void {
    const document = self.dom.documentOf(node);
    if (document != self.dom.root) tracer.noteForHost(document);
    const n = self.dom.get(document) orelse return;
    const contents = if (n.facts) |facts| facts.contents else return;
    if (contents != dom_runtime_mod.none) tracer.noteForHost(contents);
}

/// Visits what belongs to the tree with this root. Returns whether there was something new.
fn visitTree(self: *Bridge, root: NodeId, tracer: *Tracer) bool {
    const tree = self.trees.getPtr(root) orelse return false;
    if (tree.is_reached) return false;
    tree.is_reached = true;
    var next = tree.wrappers;
    while (next) |i| {
        const wrapper = &self.wrappers.values()[i];
        tracer.visit(wrapper.*);
        if (self.dom.isInert(self.wrappers.keys()[i])) noteDocuments(self, self.wrappers.keys()[i], tracer);
        if (self.adopted.count() > 0) if (self.adopted.get(self.wrappers.keys()[i])) |adopted| tracer.visit(adopted);
        next = wrapper.place.next;
    }
    next = tree.listeners;
    while (next) |i| {
        const listener = &self.listeners[i];
        tracer.visit(.{ listener.callback, listener.signal });
        if (listener.node_id != dom_runtime_mod.window and self.dom.isInert(listener.node_id)) noteDocuments(self, listener.node_id, tracer);
        next = listener.place.next;
    }
    return true;
}

fn visitReached(ctx: *anyopaque, tracer: *Tracer) bool {
    const self = bridgeOf(ctx);
    var found = false;
    while (tracer.for_host.pop()) |node| {
        const root = if (self.wrappers.getPtr(node)) |wrapper| wrapper.place.tree else treeOf(self, node);
        if (visitTree(self, root, tracer)) found = true;
    }
    return found;
}

/// Frees the nodes that neither script nor the document nor the host needs.
fn freeNodes(self: *Bridge) void {
    const dom = self.dom;
    const inner = &self.js.inner;
    if (!dom.isWorthFreeing() and !inner.heap.limits.stress) return;
    if (!inner.heap.limits.stress) inner.noteElements(dom.nodes.count);
    var trees = self.trees.iterator();
    while (trees.next()) |tree| if (tree.value_ptr.is_reached) dom.keepTree(tree.key_ptr.*);
    if (self.host.keep_nodes) |keep| keep(self.host.ctx);
    if (dom.freeUnkept() == 0) return;
    // It points to what the nodes held.
    self.styles.forget();
    if (self.host.nodes_freed) |freed| freed(self.host.ctx);
}

fn forgetRest(ctx: *anyopaque, tracer: *const Tracer) void {
    const self = bridgeOf(ctx);
    var left = self.wrappers.count();
    while (left > 0) {
        left -= 1;
        if (isKept(self, self.wrappers.values()[left].place)) continue;
        _ = self.adopted.remove(self.wrappers.keys()[left]);
        self.wrappers.swapRemoveAt(left);
    }

    for (self.events.listeners.items) |*entry| {
        if (event_target_mod.listenerOf(entry)) |listener| if (!isKept(self, listener.place)) {
            entry.removed = true;
        };
    }
    for (self.listeners) |*listener| {
        if (!listener.in_use or isKept(self, listener.place)) continue;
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
    self.listeners_due = nextDue(self.listener_count, self.listeners.len);
    freeNodes(self);
}
