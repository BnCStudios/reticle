const std = @import("std");
const dom = @import("dom.zig");

pub const max_detail_bytes: usize = 64 * 1024;
pub const max_dispatch_depth: u8 = 32;

pub const Phase = enum {
    none,
    capturing,
    at_target,
    bubbling,
};

pub const EventDetail = union(enum) {
    none,
    bytes: []const u8,
    integer: i64,
    float: f64,
    boolean: bool,
};

pub const CustomEventOptions = struct {
    bubbles: bool = false,
    cancelable: bool = false,
    detail: EventDetail = .none,
};

pub const Event = struct {
    type_name: []const u8,
    bubbles: bool = true,
    cancelable: bool = true,
    target: dom.NodeId = dom.none,
    current_target: dom.NodeId = dom.none,
    related_target: dom.NodeId = dom.none,
    phase: Phase = .none,
    default_prevented: bool = false,
    propagation_stopped: bool = false,
    immediate_stopped: bool = false,
    in_passive_listener: bool = false,
    detail: EventDetail = .none,

    pub fn stopPropagation(self: *Event) void {
        self.propagation_stopped = true;
    }

    pub fn stopImmediatePropagation(self: *Event) void {
        self.propagation_stopped = true;
        self.immediate_stopped = true;
    }

    pub fn preventDefault(self: *Event) void {
        if (self.cancelable and !self.in_passive_listener) {
            self.default_prevented = true;
        }
    }
};

pub const CustomEvent = struct {
    event: Event,
    owned_detail: ?[]u8 = null,
    allocator: ?std.mem.Allocator = null,

    pub fn init(type_name: []const u8, opts: CustomEventOptions) EventError!CustomEvent {
        switch (opts.detail) {
            .bytes => |b| {
                if (b.len > max_detail_bytes) return error.DetailTooLarge;
            },
            else => {},
        }
        return .{
            .event = .{
                .type_name = type_name,
                .bubbles = opts.bubbles,
                .cancelable = opts.cancelable,
                .detail = opts.detail,
            },
        };
    }

    pub fn initWithBytes(
        allocator: std.mem.Allocator,
        type_name: []const u8,
        detail_bytes: []const u8,
        bubbles: bool,
        cancelable: bool,
    ) EventError!CustomEvent {
        if (detail_bytes.len > max_detail_bytes) return error.DetailTooLarge;
        const owned = try allocator.dupe(u8, detail_bytes);
        return .{
            .event = .{
                .type_name = type_name,
                .bubbles = bubbles,
                .cancelable = cancelable,
                .detail = .{ .bytes = owned },
            },
            .owned_detail = owned,
            .allocator = allocator,
        };
    }

    pub fn deinit(self: *CustomEvent) void {
        if (self.owned_detail) |buf| {
            if (self.allocator) |alloc| {
                alloc.free(buf);
            }
        }
        self.owned_detail = null;
        self.allocator = null;
    }

    pub fn asEvent(self: *CustomEvent) *Event {
        return &self.event;
    }

    pub fn detailBytes(self: *const CustomEvent) ?[]const u8 {
        return switch (self.event.detail) {
            .bytes => |b| b,
            else => null,
        };
    }
};

pub const ListenerOptions = struct {
    capture: bool = false,
    once: bool = false,
    passive: bool = false,
};

pub const ListenerFn = *const fn (ctx: ?*anyopaque, event: *Event, doc: *dom.Dom) void;

pub const EventError = error{
    ListenerLimitExceeded,
    InvalidTarget,
    DetailTooLarge,
    DispatchDepthExceeded,
    OutOfMemory,
};

const ListenerEntry = struct {
    id: u64,
    node_id: dom.NodeId,
    type_name: []u8,
    callback: ListenerFn,
    ctx: ?*anyopaque,
    capture: bool,
    once: bool,
    passive: bool,
    removed: bool = false,
};

pub const EventDispatcher = struct {
    allocator: std.mem.Allocator,
    max_listeners: usize = 1_024,
    listeners: std.ArrayList(ListenerEntry) = .empty,
    next_id: u64 = 1,
    dispatch_depth: u8 = 0,

    pub fn init(allocator: std.mem.Allocator, max_listeners: usize) EventDispatcher {
        return .{
            .allocator = allocator,
            .max_listeners = max_listeners,
        };
    }

    pub fn deinit(self: *EventDispatcher) void {
        for (self.listeners.items) |l| {
            self.allocator.free(l.type_name);
        }
        self.listeners.deinit(self.allocator);
    }

    pub fn clear(self: *EventDispatcher) void {
        for (self.listeners.items) |l| {
            self.allocator.free(l.type_name);
        }
        self.listeners.clearRetainingCapacity();
    }

    pub fn activeListenerCount(self: *const EventDispatcher) usize {
        var count: usize = 0;
        for (self.listeners.items) |l| {
            if (!l.removed) count += 1;
        }
        return count;
    }

    pub fn addEventListener(
        self: *EventDispatcher,
        node_id: dom.NodeId,
        type_name: []const u8,
        callback: ListenerFn,
        ctx: ?*anyopaque,
        opts: ListenerOptions,
    ) EventError!u64 {
        if (self.activeListenerCount() >= self.max_listeners) return error.ListenerLimitExceeded;

        const dup = try self.allocator.dupe(u8, type_name);
        errdefer self.allocator.free(dup);

        const id = self.next_id;
        self.next_id += 1;
        try self.listeners.append(self.allocator, .{
            .id = id,
            .node_id = node_id,
            .type_name = dup,
            .callback = callback,
            .ctx = ctx,
            .capture = opts.capture,
            .once = opts.once,
            .passive = opts.passive,
        });
        return id;
    }

    pub fn removeEventListener(self: *EventDispatcher, listener_id: u64) bool {
        for (self.listeners.items) |*l| {
            if (l.id == listener_id and !l.removed) {
                l.removed = true;
                if (self.dispatch_depth == 0) {
                    self.compactRemoved();
                }
                return true;
            }
        }
        return false;
    }

    pub fn removeEventListenerByCallback(
        self: *EventDispatcher,
        node_id: dom.NodeId,
        type_name: []const u8,
        callback: ListenerFn,
        capture: bool,
    ) bool {
        for (self.listeners.items) |*l| {
            if (!l.removed and
                l.node_id == node_id and
                l.capture == capture and
                l.callback == callback and
                std.mem.eql(u8, l.type_name, type_name))
            {
                l.removed = true;
                if (self.dispatch_depth == 0) {
                    self.compactRemoved();
                }
                return true;
            }
        }
        return false;
    }

    pub fn dispatchCustom(
        self: *EventDispatcher,
        doc: *dom.Dom,
        target_id: dom.NodeId,
        custom_event: *CustomEvent,
    ) EventError!bool {
        return self.dispatch(doc, target_id, custom_event.asEvent());
    }

    /// Dispatches `event` to `target_id` through capture, target, and bubble phases.
    /// Returns `true` if `preventDefault()` was NOT called (matches DOM `dispatchEvent`).
    pub fn dispatch(
        self: *EventDispatcher,
        doc: *dom.Dom,
        target_id: dom.NodeId,
        event: *Event,
    ) EventError!bool {
        if (doc.get(target_id) == null) return error.InvalidTarget;
        if (self.dispatch_depth >= max_dispatch_depth) return error.DispatchDepthExceeded;

        switch (event.detail) {
            .bytes => |b| {
                if (b.len > max_detail_bytes) return error.DetailTooLarge;
            },
            else => {},
        }

        // Build path from target up to root (bounded by doc.limits.max_depth + 1).
        var path_buf: std.ArrayList(dom.NodeId) = .empty;
        defer path_buf.deinit(self.allocator);

        var cur = target_id;
        var steps: usize = 0;
        while (cur != dom.none and steps <= doc.limits.max_depth) : (steps += 1) {
            try path_buf.append(self.allocator, cur);
            const n = doc.get(cur) orelse break;
            cur = n.parent;
        }

        self.dispatch_depth += 1;
        defer {
            self.dispatch_depth -= 1;
            if (self.dispatch_depth == 0) {
                self.compactRemoved();
            }
        }

        event.target = target_id;
        event.default_prevented = false;
        event.propagation_stopped = false;
        event.immediate_stopped = false;
        event.in_passive_listener = false;

        // 1. Capture phase: root -> parent of target
        event.phase = .capturing;
        if (path_buf.items.len > 1) {
            var i: usize = path_buf.items.len - 1;
            while (i > 0) : (i -= 1) {
                if (event.propagation_stopped) break;
                try self.invokeNodeListeners(doc, path_buf.items[i], event, true);
            }
        }

        // 2. Target phase: all listeners on target (both capture & bubble) in registration order
        if (!event.propagation_stopped) {
            event.phase = .at_target;
            try self.invokeNodeListeners(doc, target_id, event, null);
        }

        // 3. Bubble phase: parent of target -> root
        if (event.bubbles and !event.propagation_stopped and path_buf.items.len > 1) {
            event.phase = .bubbling;
            var i: usize = 1;
            while (i < path_buf.items.len) : (i += 1) {
                if (event.propagation_stopped) break;
                try self.invokeNodeListeners(doc, path_buf.items[i], event, false);
            }
        }

        event.phase = .none;
        event.current_target = dom.none;
        event.in_passive_listener = false;
        return !event.default_prevented;
    }

    fn invokeNodeListeners(
        self: *EventDispatcher,
        doc: *dom.Dom,
        node_id: dom.NodeId,
        event: *Event,
        capture_filter: ?bool,
    ) !void {
        event.current_target = node_id;
        event.immediate_stopped = false;

        // Snapshot matching listener IDs so mutations during callbacks don't invalidate iteration.
        var matching: std.ArrayList(u64) = .empty;
        defer matching.deinit(self.allocator);

        for (self.listeners.items) |l| {
            if (l.removed or l.node_id != node_id) continue;
            if (!std.mem.eql(u8, l.type_name, event.type_name)) continue;
            if (capture_filter) |want_cap| {
                if (l.capture != want_cap) continue;
            }
            try matching.append(self.allocator, l.id);
        }

        for (matching.items) |lid| {
            if (event.immediate_stopped) break;
            var cb: ?ListenerFn = null;
            var ctx: ?*anyopaque = null;
            var is_passive = false;
            for (self.listeners.items) |*l| {
                if (l.id == lid and !l.removed) {
                    cb = l.callback;
                    ctx = l.ctx;
                    is_passive = l.passive;
                    if (l.once) l.removed = true;
                    break;
                }
            }
            if (cb) |f| {
                const prev_passive = event.in_passive_listener;
                event.in_passive_listener = is_passive;
                defer event.in_passive_listener = prev_passive;
                f(ctx, event, doc);
            }
        }
    }

    fn compactRemoved(self: *EventDispatcher) void {
        var write_idx: usize = 0;
        for (self.listeners.items) |l| {
            if (l.removed) {
                self.allocator.free(l.type_name);
            } else {
                self.listeners.items[write_idx] = l;
                write_idx += 1;
            }
        }
        self.listeners.items.len = write_idx;
    }
};
