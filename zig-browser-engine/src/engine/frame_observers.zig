//! What a frame tells `ResizeObserver` and `IntersectionObserver` (HTML, "update the rendering"). A
//! frame is due for them when something moved since the last one.

const std = @import("std");
const js_mod = @import("js");
const engine_mod = @import("../engine.zig");
const intersection_observer = @import("../bridge/intersection_observer.zig");
const resize_observer = @import("../bridge/resize_observer.zig");
const shared_mod = @import("../bridge/shared.zig");
const view_observers = @import("../bridge/view_observers.zig");
const window_mod = @import("../bridge/window.zig");

const Bridge = @import("../bridge.zig").Bridge;
const BrowserEngine = engine_mod.BrowserEngine;
const EngineState = @import("state.zig").EngineState;
const JsObject = js_mod.value.JsObject;
const Value = js_mod.Value;

/// Two frames with equal keys show everything in the same place.
pub const Key = struct {
    hash: u64,

    fn of(page: *const EngineState) Key {
        var hasher: std.hash.Wyhash = .init(0);
        for (page.bridge.shared.bridges.items) |bridge| {
            if (bridge.dom.is_closed) continue;
            const st: *const EngineState = .of(bridge);
            std.hash.autoHash(&hasher, .{
                st.current_doc_id,
                st.dom.generation,
                st.layout_rebuilds,
                st.element_scroll_generation,
                [2]u32{ @bitCast(st.scroll_x), @bitCast(st.scroll_y) },
                // Stays true when the window cannot be laid out.
                st.layout_dirty,
            });
        }
        return .{ .hash = hasher.final() };
    }
};

pub fn isDue(page: *const EngineState) bool {
    const views = &page.bridge.shared.views;
    if (!views.hasTargets()) return false;
    return views.is_asked or !std.meta.eql(page.observed, Key.of(page));
}

/// Goes through the windows that there are when their turn comes, those of frames after the one that
/// has them: a callback can end some and begin others.
const Windows = struct {
    page: *EngineState,
    last: ?@FieldType(EngineState, "current_doc_id") = null,

    fn next(self: *Windows) ?BrowserEngine {
        var found: ?*EngineState = null;
        for (self.page.bridge.shared.bridges.items) |bridge| {
            const st: *EngineState = .of(bridge);
            if (bridge.dom.is_closed or if (self.last) |last| st.current_doc_id <= last else false) continue;
            if (found == null or st.current_doc_id < found.?.current_doc_id) found = st;
        }
        self.last = (found orelse return null).current_doc_id;
        return .{ .state = found.? };
    }
};

/// Tells all windows of the page.
pub fn run(self: *BrowserEngine) !void {
    const st = self.state;
    std.debug.assert(st.isPage());
    st.bridge.shared.views.is_asked = false;
    // Also when this fails: the same page would fail again.
    defer if (st.observed == null) {
        st.observed = .of(st);
    };
    st.observed = null;
    var windows: Windows = .{ .page = st };
    while (windows.next()) |found| {
        var window = found;
        st.js.resetInstructionCount();
        tellSizes(&window.state.bridge) catch |err| try window.noteScriptFailure("ResizeObserver", err);
    }
    windows = .{ .page = st };
    while (windows.next()) |found| {
        var window = found;
        st.js.resetInstructionCount();
        look(&window.state.bridge) catch |err| try window.noteScriptFailure("IntersectionObserver", err);
    }
    // What the callbacks change is for the next frame.
    st.observed = .of(st);
    windows = .{ .page = st };
    while (windows.next()) |found| {
        var window = found;
        st.js.resetInstructionCount();
        tellViews(&window.state.bridge) catch |err| try window.noteScriptFailure("IntersectionObserver", err);
    }
}

const Observer = struct { id: u64, object: *JsObject };

/// The observers that the window has now, as a callback can make some and forget others.
fn snapshot(bridge: *Bridge) ![]Observer {
    var out: std.ArrayList(Observer) = .empty;
    errdefer out.deinit(bridge.allocator);
    for (bridge.shared.views.entries.items.items) |entry| {
        if (view_observers.isOf(entry, bridge)) try out.append(bridge.allocator, .{ .id = entry.id, .object = entry.object });
    }
    return out.toOwnedSlice(bridge.allocator);
}

fn tellSizes(bridge: *Bridge) !void {
    const vm = &bridge.js.inner;
    var depth: usize = 0;
    while (!bridge.dom.is_closed) {
        const found = try resize_observer.gather(bridge, depth);
        depth = found.top orelse {
            if (!found.are_skipped) return;
            // They get their turn with the next frame.
            bridge.shared.views.is_asked = true;
            const before = bridge.enter();
            defer bridge.leave(before);
            _ = try window_mod.dispatchError(bridge, .{ .exception = .null_val, .text = "ResizeObserver loop completed with undelivered notifications.", .file = bridge.current_url.*, .is_thrown = false });
            return;
        };
        const observers = try snapshot(bridge);
        defer bridge.allocator.free(observers);
        const record = vm.hold(&observers);
        vm.holds = &record;
        defer vm.holds = record.outer;
        for (observers) |observer| {
            // An earlier callback may have changed the page or ended this one, or the window.
            const entry = bridge.shared.views.entries.find(observer.id) orelse continue;
            if (entry.targets != .resize) continue;
            const own = entry.window orelse continue;
            const entries = entries: {
                const before = own.enter();
                defer own.leave(before);
                vm.blind += 1;
                defer vm.blind -= 1;
                break :entries try resize_observer.entriesFor(own, &entry.targets.resize) orelse continue;
            };
            try call(bridge, resize_observer.callbackOf(observer.object), observer.object, entries);
        }
    }
}

/// Finds what `tellViews` has to tell.
fn look(bridge: *Bridge) !void {
    const vm = &bridge.js.inner;
    vm.blind += 1;
    defer vm.blind -= 1;
    for (bridge.shared.views.entries.items.items) |entry| {
        if (entry.targets != .intersection or !view_observers.isOf(entry, bridge)) continue;
        const own = entry.window.?;
        const before = own.enter();
        defer own.leave(before);
        try intersection_observer.look(own, entry.object, &entry.targets.intersection);
    }
}

fn tellViews(bridge: *Bridge) !void {
    const vm = &bridge.js.inner;
    const observers = try snapshot(bridge);
    defer bridge.allocator.free(observers);
    const record = vm.hold(&observers);
    vm.holds = &record;
    defer vm.holds = record.outer;
    for (observers) |observer| {
        const entry = bridge.shared.views.entries.find(observer.id) orelse continue;
        if (entry.targets != .intersection) continue;
        const own = entry.window orelse continue;
        const due = due: {
            const before = own.enter();
            defer own.leave(before);
            break :due try intersection_observer.due(vm, observer.object) orelse continue;
        };
        try call(bridge, due.callback, observer.object, due.records);
    }
}

fn call(bridge: *Bridge, callback: Value, object: *JsObject, entries: Value) !void {
    if (!shared_mod.isActive(bridge, callback)) return;
    const observer: Value = .{ .object = object };
    const reporter = shared_mod.ofFunction(bridge, callback);
    _ = bridge.js.inner.callVisible(callback, observer, &.{ entries, observer }) catch |err| try reporter.reportException(err);
    bridge.js.drainMicrotasks() catch |err| try reporter.reportException(err);
}
