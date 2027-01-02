//! Which script values the document and the host need when the JavaScript heap is collected.
//!
//! The wrapper of a node, with everything the page put on it, and the listeners of the node stay
//! while the node is in the document or script can reach the wrapper of any node of its tree. When
//! neither is so, script cannot get to them again and they go. The nodes themselves then go too, unless
//! the host needs them.
//!
//! There is one collection for the windows of the page and all its frames. A window that is gone goes
//! with the last object of its realm.

const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const custom_elements_mod = @import("custom_elements.zig");
const dom_exception_mod = @import("dom_exception.zig");
const event_target_mod = @import("event_target.zig");
const interfaces_mod = @import("interfaces.zig");
const mutation_observer_mod = @import("mutation_observer.zig");
const rejections_mod = @import("rejections.zig");
const Shared = @import("shared.zig").Shared;
const style_sheets_mod = @import("style_sheets.zig");

const NodeId = dom_runtime_mod.NodeId;
const Bridge = bridge_mod.Bridge;
const JsObject = js_mod.value.JsObject;
const Tracer = js_mod.Tracer;

/// What a collection knows of the nodes that have the same root, shadow trees included.
const Tree = struct {
    /// The first of its wrappers in `Shared.wrappers`, of its listeners and in `Shared.watched`.
    wrappers: ?usize = null,
    listeners: ?usize = null,
    watched: ?usize = null,
    is_reached: bool = false,
};

/// A node that an observer watches, which script can still hear of while the node is there.
pub const Watched = struct {
    observer: *JsObject,
    place: Place,
};

pub const Trees = std.AutoHashMapUnmanaged(NodeId, Tree);

/// Where a wrapper or listener belongs: the root of its tree and the next one of that.
pub const Place = struct {
    tree: NodeId = dom_runtime_mod.none,
    next: ?usize = null,
};

pub fn install(self: *Bridge) !void {
    const vm = &self.js.inner;
    const shared = self.shared;
    self.realm = vm.realm;
    if (self.isolated_from == null) {
        self.dom.host = self;
        if (std.mem.indexOfScalar(*Bridge, shared.bridges.items, self) == null) try shared.bridges.append(self.allocator, self);
    }
    vm.host = .{ .ctx = shared, .roots = visitRoots, .extend = visitReached, .forget = forgetRest };
    vm.realm.host = .{
        .ctx = self,
        .make = interfaces_mod.make,
        .dress_error = dom_exception_mod.dress,
        .rejected = rejections_mod.rejected,
        .handled_late = rejections_mod.handledLate,
    };
    if (self.has_shared) shared.listeners_due = nextDue(0, shared.listeners.len);

    // The window gets these names in several batches. Growing its property
    // array repeatedly leaves every previous array on the heap until GC.
    const constructors = comptime std.enums.values(@import("interface_names.zig").Interface);
    const handlers = comptime @import("handler_names.zig").of(.window);
    try vm.realm.global_object.props.ensureUnusedCapacity(vm.heap.alloc(), constructors.len + handlers.len);
}

/// To be called before something is added to a table that only a collection makes room in.
pub fn hurryWhenFull(self: *Bridge, used: usize, due: usize) void {
    if (used >= due) self.js.inner.heap.hurry();
}

pub fn hurryForNodes(self: *Bridge) void {
    if (self.dom.needsFreeing()) self.js.inner.heap.hurry();
}

/// Collects from a native function if it is time to, which script that neither loops nor calls a
/// function of its own does not let happen. After it the function uses nothing but `held`.
pub fn collectWhenDue(self: *Bridge, held: anytype) void {
    const vm = &self.js.inner;
    const record = vm.hold(&held);
    vm.holds = &record;
    defer vm.holds = record.outer;
    vm.blind -= 1;
    defer vm.blind += 1;
    vm.safePoint();
}

fn nextDue(used: usize, limit: usize) usize {
    return used + (limit - used) / 2;
}

fn sharedOf(ctx: *anyopaque) *Shared {
    return @ptrCast(@alignCast(ctx));
}

fn visitRoots(ctx: *anyopaque, tracer: *Tracer) void {
    const shared = sharedOf(ctx);
    const page = shared.page();
    tracer.visit(shared.interned);
    tracer.visit(shared.page_view);
    for (shared.popup_views.values()) |view| tracer.visit(view);
    if (shared.mutations.deliver) |deliver| tracer.visit(deliver);
    for (page.timers.entries.items) |timer| if (!timer.cancelled) tracer.visit(.{ timer.callback, timer.arguments });
    for (page.timers.raf_entries.items) |frame| if (!frame.cancelled) tracer.visit(frame.callback);
    var held = page.devtools.remote_objects.values.valueIterator();
    while (held.next()) |val| tracer.visit(val.*);
    for (page.devtools.awaited.items) |waiting| tracer.visit(waiting.promise);
    var active = shared.active_event;
    while (active) |event| : (active = event.outer) {
        tracer.visit(event.obj);
        // Of another world, when that heard of the event first.
        if (event.event.script_object) |first| tracer.visit(@as(*JsObject, @ptrCast(@alignCast(first))));
    }
    findTrees(shared) catch {
        tracer.failed = true;
        return;
    };
    visitRecords(shared, tracer);
    custom_elements_mod.eachKept(page.dom, Keeper{ .shared = shared, .tracer = tracer }, Keeper.keep);
    // The path of an event still leads to nodes that a listener took out of the document.
    if (page.events.dispatch_depth > 0) for (shared.listeners) |*listener| {
        if (listener.in_use) _ = visitTree(shared, listener.place.tree, tracer);
    };
    var worlds = shared.everyWorld();
    while (worlds.next()) |bridge| {
        bridge.is_visited = false;
        if (!bridge.dom.is_closed) visitWindow(bridge, tracer);
    }
}

const Keeper = struct {
    shared: *Shared,
    tracer: *Tracer,

    fn keep(self: Keeper, node: NodeId) void {
        keepNode(self.shared, node, self.tracer);
    }
};

/// What the window and its document have, whether or not script has it.
fn visitWindow(self: *Bridge, tracer: *Tracer) void {
    self.is_visited = true;
    visitObjects(self, tracer);
    tracer.visit(self.interfaces);
    tracer.visit(self.cross_origin);
    // Script gets to this one from the window, with everything that it put on it.
    if (self.dom.selection.range) |range| if (range.script_object) |object| tracer.visit(@as(*JsObject, @ptrCast(@alignCast(object))));
    custom_elements_mod.visit(self, tracer);
    for (self.messages.waiting.items) |*message| tracer.visit(.{ message.data, message.origin });
    forgetOldSheets(self);
    tracer.visit(.{ self.window_handlers, self.changed_sheets.items });
    for (self.rejections.waiting()) |item| tracer.visit(item.promise);
    for (self.decodes.items) |*known| tracer.visit(known.promise);
    for (self.frames.items) |frame| {
        tracer.visit(.{ frame.object, frame.view });
        if (frame.name) |name| tracer.visit(.{ name.text, name.attribute });
    }

    if (self.fetch_host) |*fetch| {
        visitObjects(fetch, tracer);
        for (fetch.fetch_state.in_flight.items) |*flight| {
            if (flight.settled) continue;
            tracer.visit(.{ flight.promise, flight.response_obj, flight.signal });
        }
        for (fetch.fetch_state.open.items) |*open| tracer.visit(.{ open.waiter, open.signal });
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

    const shared = self.shared;
    keepNode(shared, self.dom.root, tracer);
    noteDocuments(shared, self.dom.root, tracer);
    const loads = self.loads orelse return;
    // Their events are still to come.
    for (loads.items.items) |load| keepNode(shared, load.node, tracer);
    for (loads.scripts.items) |node| keepNode(shared, node, tracer);
    if (loads.current != dom_runtime_mod.none) keepNode(shared, loads.current, tracer);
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

/// Notes the tree of every wrapper and listener and of what observers watch, with room for each one
/// that is still to be kept.
fn findTrees(shared: *Shared) !void {
    const allocator = shared.page().allocator;
    const observed = mutation_observer_mod.nodeCount(shared) + shared.views.count();
    var most: usize = shared.wrappers.count() + shared.listener_count + observed + custom_elements_mod.keptCount(shared.page().dom);
    var worlds = shared.everyWorld();
    while (worlds.next()) |bridge| {
        most += 2;
        if (bridge.loads) |loads| most += loads.items.items.len + loads.scripts.items.len;
    }
    shared.trees.clearRetainingCapacity();
    try shared.trees.ensureTotalCapacity(allocator, @intCast(most));
    shared.watched.clearRetainingCapacity();
    try shared.watched.ensureTotalCapacity(allocator, observed);
    for (shared.mutations.entries.items.items) |entry| for (entry.native.registrations.keys()) |node| watch(shared, entry.object, node);
    for (shared.views.entries.items.items) |entry| for (entry.targets.ids()) |node| watch(shared, entry.object, node);
    for (shared.wrappers.keys(), shared.wrappers.values(), 0..) |key, *wrapper, i| wrapper.place = join(shared, key.node, .wrappers, i);
    for (shared.listeners, 0..) |*listener, i| {
        if (listener.in_use) listener.place = join(shared, listener.node_id, .listeners, i);
    }
}

/// The records that wait for their observers.
fn visitRecords(shared: *Shared, tracer: *Tracer) void {
    for (shared.mutations.entries.items.items) |entry| if (entry.native.pendingCount() > 0) {
        tracer.visit(entry.object);
        for (entry.native.records.items) |*record| {
            for (record.added_nodes) |node| keepNode(shared, node, tracer);
            for (record.removed_nodes) |node| keepNode(shared, node, tracer);
            for ([_]NodeId{ record.target, record.previous_sibling, record.next_sibling }) |node| if (node != dom_runtime_mod.none) keepNode(shared, node, tracer);
        }
    };
}

fn treeOf(shared: *const Shared, node: NodeId) NodeId {
    const dom = shared.page().dom;
    if (dom_runtime_mod.isWindow(node)) return shared.page().at(node).dom.root;
    var top = dom.getRootNode(node, .{ .composed = true });
    // The content of a template belongs to that.
    while (dom.get(top)) |n| {
        if (n.shadow_host == dom_runtime_mod.none) break;
        top = dom.getRootNode(n.shadow_host, .{ .composed = true });
    }
    return top;
}

fn watch(shared: *Shared, observer: *JsObject, node: NodeId) void {
    // One that was freed is about to go from the observer too.
    if (shared.page().dom.get(node) == null) return;
    shared.watched.appendAssumeCapacity(.{ .observer = observer, .place = join(shared, node, .watched, shared.watched.items.len) });
}

fn keepNode(shared: *Shared, node: NodeId, tracer: *Tracer) void {
    const tree = shared.trees.getOrPutAssumeCapacity(treeOf(shared, node));
    if (!tree.found_existing) tree.value_ptr.* = .{};
    _ = visitTree(shared, tree.key_ptr.*, tracer);
}

fn join(shared: *Shared, node: NodeId, comptime list: std.meta.FieldEnum(Tree), i: usize) Place {
    const tree = shared.trees.getOrPutAssumeCapacity(treeOf(shared, node));
    if (!tree.found_existing) tree.value_ptr.* = .{};
    const first = &@field(tree.value_ptr, @tagName(list));
    defer first.* = i;
    return .{ .tree = tree.key_ptr.*, .next = first.* };
}

fn isKept(shared: *const Shared, place: Place) bool {
    return shared.trees.get(place.tree).?.is_reached;
}

/// A node leads to its document, and that to the one of the contents of its templates.
fn noteDocuments(shared: *Shared, node: NodeId, tracer: *Tracer) void {
    const dom = shared.page().dom;
    const document = dom.documentOf(node);
    if (document != dom.root) tracer.noteForHost(document);
    const n = dom.get(document) orelse return;
    const contents = if (n.facts) |facts| facts.contents else return;
    if (contents != dom_runtime_mod.none) tracer.noteForHost(contents);
}

/// Visits what belongs to the tree with this root. Returns whether there was something new.
fn visitTree(shared: *Shared, root: NodeId, tracer: *Tracer) bool {
    const tree = shared.trees.getPtr(root) orelse return false;
    if (tree.is_reached) return false;
    tree.is_reached = true;
    const dom = shared.page().dom;
    var next = tree.wrappers;
    while (next) |i| {
        const node = shared.wrappers.keys()[i].node;
        const wrapper = &shared.wrappers.values()[i];
        tracer.visit(wrapper.*);
        if (dom.isInert(node)) noteDocuments(shared, node, tracer);
        var worlds = shared.everyWorld();
        while (worlds.next()) |bridge| if (bridge.adopted.count() > 0) if (bridge.adopted.get(node)) |adopted| tracer.visit(adopted);
        next = wrapper.place.next;
    }
    next = tree.listeners;
    while (next) |i| {
        const listener = &shared.listeners[i];
        tracer.visit(.{ listener.callback, listener.signal });
        if (!dom_runtime_mod.isWindow(listener.node_id) and dom.isInert(listener.node_id)) noteDocuments(shared, listener.node_id, tracer);
        next = listener.place.next;
    }
    next = tree.watched;
    while (next) |i| {
        tracer.visit(shared.watched.items[i].observer);
        next = shared.watched.items[i].place.next;
    }
    return true;
}

fn visitReached(ctx: *anyopaque, tracer: *Tracer) bool {
    const shared = sharedOf(ctx);
    var found = false;
    while (tracer.for_host.pop()) |node| {
        const root = if (shared.wrappers.getPtr(.{ .node = node, .world = 0 })) |wrapper| wrapper.place.tree else treeOf(shared, node);
        if (visitTree(shared, root, tracer)) found = true;
    }
    var worlds = shared.everyWorld();
    while (worlds.next()) |bridge| {
        if (bridge.is_visited or !bridge.realm.is_used) continue;
        visitWindow(bridge, tracer);
        // It cannot do without the window.
        if (!bridge.main().is_visited) visitWindow(bridge.main(), tracer);
        found = true;
    }
    return found;
}

/// Frees the nodes that neither script nor a document with a window nor the host needs.
fn freeNodes(shared: *Shared) void {
    const page = shared.page();
    const dom = page.dom;
    const inner = &page.js.inner;
    if (!dom.isWorthFreeing() and !inner.heap.limits.stress) return;
    if (!inner.heap.limits.stress) inner.noteElements(dom.nodes.walkLength());
    var trees = shared.trees.iterator();
    while (trees.next()) |tree| if (tree.value_ptr.is_reached) dom.keepTree(tree.key_ptr.*);
    for (shared.bridges.items) |bridge| if (bridge.host.keep_nodes) |keep| keep(bridge.host.ctx);
    if (dom.freeUnkept() == 0) return;
    shared.views.forgetGone(dom);
    for (shared.bridges.items) |bridge| {
        // It points to what the nodes held.
        bridge.styles.forget();
        if (bridge.host.nodes_freed) |freed| freed(bridge.host.ctx);
    }
}

fn forgetObservers(shared: *Shared, tracer: *const Tracer) void {
    const page = shared.page();
    shared.iterators.forget(page.dom, page.allocator, tracer);
    shared.ranges.forget(page.allocator, tracer);
    shared.mutations.entries.forget(page.allocator, tracer);
    shared.views.entries.forget(page.allocator, tracer);
}

fn forgetRest(ctx: *anyopaque, tracer: *const Tracer) void {
    const shared = sharedOf(ctx);
    var left = shared.wrappers.count();
    while (left > 0) {
        left -= 1;
        if (isKept(shared, shared.wrappers.values()[left].place)) continue;
        const gone = shared.wrappers.keys()[left];
        var worlds = shared.everyWorld();
        while (worlds.next()) |bridge| if (bridge.world == gone.world) {
            _ = bridge.adopted.remove(gone.node);
        };
        shared.wrappers.swapRemoveAt(left);
    }

    forgetObservers(shared, tracer);
    for (shared.page().events.listeners.items) |*entry| {
        if (event_target_mod.listenerOf(entry)) |listener| if (!isKept(shared, listener.place)) {
            entry.removed = true;
        };
    }
    for (shared.listeners) |*listener| {
        if (!listener.in_use or isKept(shared, listener.place)) continue;
        listener.in_use = false;
        shared.listener_count -= 1;
    }
    var worlds = shared.everyWorld();
    // Its memory goes with the window.
    while (worlds.next()) |bridge| if (bridge.isolated_from != null and !bridge.is_visited) {
        bridge.is_forgotten = true;
    };
    var i = shared.bridges.items.len;
    while (i > 0) {
        i -= 1;
        const bridge = shared.bridges.items[i];
        if (bridge.is_visited) {
            forgetRequests(bridge, tracer);
        } else {
            bridge.is_forgotten = true;
            shared.remove(bridge);
        }
    }
    shared.listeners_due = nextDue(shared.listener_count, shared.listeners.len);
    freeNodes(shared);
}

/// Drops what is over of the requests that script made.
fn forgetRequests(self: *Bridge, tracer: *const Tracer) void {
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
}
