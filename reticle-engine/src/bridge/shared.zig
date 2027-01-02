//! What the window of a page and those of its frames have in common, as script can take a node, a
//! function or an event from one to another.
//!
//! Each window has a `Bridge` with a realm and the `Dom` of its document. Which one a node belongs to
//! is for its document to say: `at` finds it. A function goes with the window it was made for, so
//! most calls are at the right one from the start.

const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const Bridge = @import("../bridge.zig").Bridge;
const collection_mod = @import("collection.zig");
const custom_elements_mod = @import("custom_elements.zig");
const event_object_mod = @import("event_object.zig");
const event_target_mod = @import("event_target.zig");
const mutation_observer_mod = @import("mutation_observer.zig");
const range_mod = @import("range.zig");
const traversal_mod = @import("traversal.zig");
const view_observers_mod = @import("view_observers.zig");
const wrappers_mod = @import("wrappers.zig");

const JsListener = event_target_mod.JsListener;
const JsString = js_mod.value.JsString;
const NodeId = dom_runtime_mod.NodeId;

pub const Shared = struct {
    /// That of the page, and then those of the frames that have or had a document. One whose window is
    /// gone stays for as long as script has something of its realm.
    bridges: std.ArrayList(*Bridge) = .empty,
    /// Whether some window has or had an isolated world.
    has_worlds: bool = false,
    /// The object of each node that script has seen, for each world that has seen it.
    wrappers: std.array_hash_map.Auto(wrappers_mod.Key, wrappers_mod.WrapperEntry) = .empty,
    listeners: []JsListener,
    listener_count: usize = 0,
    /// How many there may be before a collection has to make room.
    listeners_due: usize = 0,
    /// The trees of the nodes with an object or a listener, for the current collection.
    trees: collection_mod.Trees = .empty,
    /// The nodes that observers watch, for the current collection.
    watched: std.ArrayList(collection_mod.Watched) = .empty,
    mutations: mutation_observer_mod.Table = .{},
    views: view_observers_mod.Table = .{},
    iterators: traversal_mod.Table = .{},
    ranges: range_mod.Table = .{},
    custom: custom_elements_mod.Table = .{},
    active_event: ?*const event_object_mod.ActiveEvent = null,
    /// `window.name` of the page, which its documents of one origin hand on.
    name: []u8 = &.{},
    /// Short strings that events repeat, such as type names and keys.
    interned: std.StringHashMapUnmanaged(*JsString) = .empty,
    /// The window of the page as documents of other origins have it; `cross_origin.zig`.
    page_view: ?*js_mod.value.JsObject = null,
    /// The windows of other pages that script has seen, by their numbers.
    popup_views: std.AutoArrayHashMapUnmanaged(u64, *js_mod.value.JsObject) = .empty,

    pub fn create(allocator: std.mem.Allocator, max_listeners: usize) !*Shared {
        std.debug.assert(max_listeners > 0);
        const self = try allocator.create(Shared);
        errdefer allocator.destroy(self);
        const listeners = try allocator.alloc(JsListener, max_listeners);
        @memset(listeners, .{ .bridge = undefined, .node_id = dom_runtime_mod.none, .callback = .undefined });
        self.* = .{ .listeners = listeners };
        return self;
    }

    pub fn destroy(self: *Shared, allocator: std.mem.Allocator) void {
        self.bridges.deinit(allocator);
        self.wrappers.deinit(allocator);
        self.interned.deinit(allocator);
        self.popup_views.deinit(allocator);
        self.trees.deinit(allocator);
        self.watched.deinit(allocator);
        self.mutations.entries.deinit(allocator);
        self.views.entries.deinit(allocator);
        self.iterators.entries.deinit(allocator);
        self.ranges.entries.deinit(allocator);
        self.custom.deinit(allocator);
        allocator.free(self.name);
        allocator.free(self.listeners);
        allocator.destroy(self);
    }

    /// To be called when the heap that the objects are in goes.
    pub fn clear(self: *Shared, allocator: std.mem.Allocator, dom: *dom_runtime_mod.Dom) void {
        self.mutations.clear(allocator);
        self.views.clear(allocator);
        self.iterators.clear(dom, allocator);
        self.ranges.clear(allocator);
        self.custom.clear(allocator);
        self.wrappers.clearRetainingCapacity();
        self.interned.clearRetainingCapacity();
        for (self.listeners) |*listener| listener.in_use = false;
        self.listener_count = 0;
        self.page_view = null;
        self.popup_views.clearRetainingCapacity();
        self.has_worlds = false;
    }

    /// Whether everything that script can have belongs to one window and one world.
    pub fn isSingle(self: *const Shared) bool {
        return self.bridges.items.len == 1 and !self.has_worlds;
    }

    /// The windows, and after each its isolated worlds.
    pub fn everyWorld(self: *const Shared) Worlds {
        return .{ .shared = self };
    }

    pub const Worlds = struct {
        shared: *const Shared,
        window: usize = 0,
        /// 0 for the window itself.
        world: usize = 0,

        pub fn next(self: *Worlds) ?*Bridge {
            while (self.window < self.shared.bridges.items.len) {
                const window = self.shared.bridges.items[self.window];
                const i = self.world;
                self.world += 1;
                if (i == 0) return window;
                if (i > window.worlds.items.len) {
                    self.window += 1;
                    self.world = 0;
                } else if (!window.worlds.items[i - 1].is_forgotten) return window.worlds.items[i - 1];
            }
            return null;
        }
    };

    /// The observers that this window made hear nothing more, whoever still has them.
    pub fn endObservers(self: *Shared, window: *const Bridge) void {
        for (self.mutations.entries.items.items) |own| if (own.window == window) {
            own.window = null;
            own.native.disconnect();
        };
        for (self.views.entries.items.items) |own| if (own.window == window) {
            own.window = null;
            own.targets.clear();
        };
    }

    pub fn page(self: *const Shared) *Bridge {
        return self.bridges.items[0];
    }

    pub fn remove(self: *Shared, bridge: *Bridge) void {
        const i = std.mem.indexOfScalar(*Bridge, self.bridges.items, bridge) orelse return;
        _ = self.bridges.orderedRemove(i);
        self.custom.forget(bridge);
    }
};

/// The window that a node, or the number of a window, belongs to: `self` for a node whose document has
/// none. To be asked before the document is changed, as what follows from that is for its window.
pub fn at(self: *Bridge, target: NodeId) *Bridge {
    if (self.shared.bridges.items.len == 1) return self;
    if (dom_runtime_mod.isWindow(target)) {
        for (self.shared.bridges.items) |other| if (other.dom.window_id == target) return asIn(self, other) orelse self;
        return self;
    }
    const view = self.dom.otherView(target) orelse return self;
    return asIn(self, @ptrCast(@alignCast(view.host orelse return self))) orelse self;
}

/// How the world of `self` sees `window`. Null when it has not been there.
pub fn asIn(self: *const Bridge, window: *Bridge) ?*Bridge {
    if (self.world == 0) return window;
    for (window.worlds.items) |world| if (world.world == self.world and !world.is_forgotten) return world;
    return null;
}

/// Goes over to the realm of the window and returns the one to go back to with `leave`. Needed
/// wherever the engine makes objects for the window or runs something of it.
pub fn enter(self: *Bridge) *js_mod.Realm {
    return self.js.inner.enter(self.realm);
}

pub fn leave(self: *Bridge, before: *js_mod.Realm) void {
    self.js.inner.goBack(before);
}

/// The window that what `self` makes for script belongs to: none once it is closed, as it can go while
/// script still has that.
pub fn ifOpen(self: *Bridge) ?*Bridge {
    return if (self.dom.is_closed) null else self;
}

/// The window of a function, or of an object with one.
pub fn ofFunction(self: *Bridge, callback: js_mod.Value) *Bridge {
    const host = self.js.inner.realmOf(callback).host orelse return self;
    return @ptrCast(@alignCast(host.ctx));
}

/// Whether the scripts of its document run. Those of clients of DevTools always do.
pub fn isScripted(self: *const Bridge) bool {
    return !self.sandbox.scripts and !self.devtools.overrides.scripts_are_off;
}

/// Whether the window of a function, or of an object with one, still has its document and may run scripts.
/// Else the function hears of no events.
pub fn isActive(self: *Bridge, callback: js_mod.Value) bool {
    const host = self.js.inner.realmOf(callback).host orelse return true;
    const window: *Bridge = @ptrCast(@alignCast(host.ctx));
    return !window.dom.is_closed and (window.world != 0 or window.isScripted());
}

/// The window whose script began all that runs now: HTML, "entry settings object".
pub fn entry(self: *Bridge) *Bridge {
    const vm = &self.js.inner;
    var frame = vm.frames orelse return self;
    while (frame.outer) |outer| frame = outer;
    return @ptrCast(@alignCast(vm.realmAt(vm.chunks.items[frame.chunk_index].realm).host.?.ctx));
}

/// The window of the innermost script that runs, whatever functions of the browser it calls: HTML,
/// "incumbent settings object".
pub fn incumbent(self: *Bridge) *Bridge {
    const vm = &self.js.inner;
    const frame = vm.frames orelse return self;
    return @ptrCast(@alignCast(vm.realmAt(vm.chunks.items[frame.chunk_index].realm).host.?.ctx));
}

/// The window whose object `val` is.
pub fn ofWindow(self: *Bridge, val: js_mod.Value) ?*Bridge {
    if (val != .object) return null;
    if (val.object == self.window_obj) return self;
    var worlds = self.shared.everyWorld();
    while (worlds.next()) |other| if (val.object == other.window_obj) return other;
    return null;
}
