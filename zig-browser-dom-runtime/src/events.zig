const std = @import("std");
const dom = @import("dom.zig");
const shadow = @import("shadow.zig");

pub const max_detail_bytes: usize = 64 * 1024;
pub const max_dispatch_depth: u8 = 32;
/// More than `Limits.max_depth`, because a slotted node adds the path through the shadow tree.
pub const max_event_path: usize = 1024;
pub const max_abort_callbacks: usize = 16;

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

/// Who caused an event. `none` covers script-dispatched and internally generated events.
pub const EventOrigin = enum {
    none,
    human,
    agent,
};

/// Keyboard modifier state. Bit order matches the CDP `modifiers` field.
pub const Modifiers = packed struct(u8) {
    alt: bool = false,
    ctrl: bool = false,
    meta: bool = false,
    shift: bool = false,
    _reserved: u4 = 0,
};

pub const PointerData = struct {
    client_x: f64 = 0,
    client_y: f64 = 0,
    page_x: f64 = 0,
    page_y: f64 = 0,
    delta_x: f64 = 0,
    delta_y: f64 = 0,
    /// DOM `button`: 0 left, 1 middle, 2 right, -1 when no button changed.
    button: i8 = 0,
    /// DOM `buttons`: bitmask of the buttons still held.
    buttons: u16 = 0,
    click_count: u32 = 0,
    pointer_id: i32 = 1,
    pointer_type: []const u8 = "mouse",
    modifiers: Modifiers = .{},
};

pub const KeyData = struct {
    key: []const u8,
    code: []const u8 = "",
    location: u8 = 0,
    repeat: bool = false,
    modifiers: Modifiers = .{},
};

pub const TextInputData = struct {
    data: ?[]const u8 = null,
    input_type: []const u8 = "insertText",
};

/// The text of a `copy`, `cut` or `paste` event.
pub const ClipboardData = struct {
    allocator: std.mem.Allocator,
    text: std.ArrayList(u8) = .empty,
    /// A text of no characters is there too.
    has_text: bool = false,
    /// Listeners of `copy` and `cut` may put a text of their own here.
    writable: bool,

    pub fn set(self: *ClipboardData, text: []const u8) std.mem.Allocator.Error!void {
        try self.text.ensureTotalCapacity(self.allocator, text.len);
        self.text.clearRetainingCapacity();
        self.text.appendSliceAssumeCapacity(text);
        self.has_text = true;
    }

    pub fn clear(self: *ClipboardData) void {
        self.text.clearRetainingCapacity();
        self.has_text = false;
    }

    pub fn deinit(self: *ClipboardData) void {
        self.text.deinit(self.allocator);
    }
};

/// Typed data for user-interface events. Slices are borrowed for the duration of the dispatch.
pub const EventPayload = union(enum) {
    none,
    pointer: PointerData,
    key: KeyData,
    text_input: TextInputData,
    clipboard: *ClipboardData,
};

pub const CustomEventOptions = struct {
    bubbles: bool = false,
    cancelable: bool = false,
    composed: bool = false,
    detail: EventDetail = .none,
};

pub const AbortCallbackFn = *const fn (ctx: ?*anyopaque, signal: *const AbortSignal) void;

const AbortCallbackEntry = struct {
    callback: AbortCallbackFn,
    ctx: ?*anyopaque = null,
};

/// WHATWG DOM AbortSignal: stack-safe, zero-allocation cancellation signal.
pub const AbortSignal = struct {
    aborted: bool = false,
    reason: ?[]const u8 = null,
    callbacks: [max_abort_callbacks]AbortCallbackEntry = undefined,
    callback_len: usize = 0,

    pub fn addAbortCallback(self: *AbortSignal, callback: AbortCallbackFn, ctx: ?*anyopaque) bool {
        if (self.aborted) {
            callback(ctx, self);
            return true;
        }
        if (self.callback_len >= max_abort_callbacks) return false;
        self.callbacks[self.callback_len] = .{ .callback = callback, .ctx = ctx };
        self.callback_len += 1;
        return true;
    }
};

/// WHATWG DOM AbortController: owns an `AbortSignal` and triggers abort once.
pub const AbortController = struct {
    sig: AbortSignal = .{},

    pub fn init() AbortController {
        return .{};
    }

    pub fn signal(self: *AbortController) *AbortSignal {
        return &self.sig;
    }

    pub fn isAborted(self: *const AbortController) bool {
        return self.sig.aborted;
    }

    pub fn abort(self: *AbortController, reason: ?[]const u8) void {
        if (self.sig.aborted) return;
        self.sig.aborted = true;
        self.sig.reason = reason;
        const count = self.sig.callback_len;
        self.sig.callback_len = 0;
        var i: usize = 0;
        while (i < count) : (i += 1) {
            self.sig.callbacks[i].callback(self.sig.callbacks[i].ctx, &self.sig);
        }
    }
};

pub const Event = struct {
    type_name: []const u8,
    bubbles: bool = true,
    cancelable: bool = true,
    composed: bool = false,
    target: dom.NodeId = dom.none,
    current_target: dom.NodeId = dom.none,
    related_target: dom.NodeId = dom.none,
    /// What listeners see as the target of an event at the window, if not the window.
    stand_in: dom.NodeId = dom.none,
    phase: Phase = .none,
    default_prevented: bool = false,
    propagation_stopped: bool = false,
    immediate_stopped: bool = false,
    in_passive_listener: bool = false,
    detail: EventDetail = .none,
    payload: EventPayload = .none,
    /// True only for events the browser itself generates; script-dispatched events stay false.
    is_trusted: bool = false,
    origin: EventOrigin = .none,
    /// The host's script object for this event, shared by every listener of one dispatch.
    script_object: ?*anyopaque = null,
    /// Set by a host listener that could not run for a reason other than an exception of the page.
    /// The dispatch stops there and returns it, so that no default action follows.
    listener_failure: ?anyerror = null,
    composed_path_buf: [max_event_path]dom.NodeId = @splat(dom.none),
    composed_path_len: usize = 0,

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

    /// Returns the composed event path visible to the current listener (empty outside dispatch).
    pub fn composedPath(self: *const Event) []const dom.NodeId {
        return self.composed_path_buf[0..self.composed_path_len];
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
                .composed = opts.composed,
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
        return initWithBytesComposed(allocator, type_name, detail_bytes, bubbles, cancelable, false);
    }

    pub fn initWithBytesComposed(
        allocator: std.mem.Allocator,
        type_name: []const u8,
        detail_bytes: []const u8,
        bubbles: bool,
        cancelable: bool,
        composed: bool,
    ) EventError!CustomEvent {
        if (detail_bytes.len > max_detail_bytes) return error.DetailTooLarge;
        const owned = try allocator.dupe(u8, detail_bytes);
        return .{
            .event = .{
                .type_name = type_name,
                .bubbles = bubbles,
                .cancelable = cancelable,
                .composed = composed,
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
    signal: ?*const AbortSignal = null,
};

pub const ListenerFn = *const fn (ctx: ?*anyopaque, event: *Event, doc: *dom.Dom) void;

pub const EventError = error{
    ListenerLimitExceeded,
    InvalidTarget,
    DetailTooLarge,
    DispatchDepthExceeded,
    EventPathLimitExceeded,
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
    signal: ?*const AbortSignal = null,
    removed: bool = false,

    fn isInactive(self: ListenerEntry) bool {
        if (self.removed) return true;
        if (self.signal) |sig| {
            if (sig.aborted) return true;
        }
        return false;
    }
};

/// What an embedder has beside listeners: at most one handler for each type of event on a node or
/// the window, such as `onclick`. It runs like a listener that is not for the capture phase, before
/// the listeners whose number is not below its place.
pub const Handlers = struct {
    ctx: *anyopaque,
    /// The number of the handlers for events of this type, or null if there are none.
    find: *const fn (ctx: *anyopaque, type_name: []const u8) ?u16,
    /// The place of the handler that `target` has now, if it has one. Runs no listener.
    place: *const fn (ctx: *anyopaque, target: dom.NodeId, handler: u16) anyerror!?u64,
    /// Runs the handler of `event.current_target` if it still has this place.
    run: *const fn (ctx: *anyopaque, event: *Event, handler: u16, place: u64) anyerror!void,
};

const PathEntry = struct {
    node: dom.NodeId,
    target: dom.NodeId,
    related_target: dom.NodeId,
};

pub const EventDispatcher = struct {
    allocator: std.mem.Allocator,
    max_listeners: usize = 1_024,
    listeners: std.ArrayList(ListenerEntry) = .empty,
    next_id: u64 = 1,
    dispatch_depth: u8 = 0,
    handlers: ?Handlers = null,
    /// Changes when the document is replaced, so a dispatch in progress can stop.
    epoch: u64 = 0,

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

    /// Drops every listener. Hosts call this when they replace the document.
    pub fn clear(self: *EventDispatcher) void {
        self.epoch +%= 1;
        for (self.listeners.items) |l| {
            self.allocator.free(l.type_name);
        }
        self.listeners.clearRetainingCapacity();
    }

    /// A number above those of all listeners that there are, for what has its place among them.
    pub fn takeId(self: *EventDispatcher) u64 {
        defer self.next_id += 1;
        return self.next_id;
    }

    /// Whether one more event can be dispatched while the ones in progress wait.
    pub fn hasRoom(self: *const EventDispatcher) bool {
        return self.dispatch_depth < max_dispatch_depth;
    }

    pub fn activeListenerCount(self: *const EventDispatcher) usize {
        var count: usize = 0;
        for (self.listeners.items) |l| {
            if (!l.isInactive()) count += 1;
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
        // Per WHATWG DOM, if the AbortSignal is already aborted, do not register the listener.
        if (opts.signal) |sig| {
            if (sig.aborted) return 0;
        }
        if (self.dispatch_depth == 0) {
            self.compactRemoved();
        }
        if (self.activeListenerCount() >= self.max_listeners) return error.ListenerLimitExceeded;

        const dup = try self.allocator.dupe(u8, type_name);
        errdefer self.allocator.free(dup);

        const id = self.takeId();
        try self.listeners.append(self.allocator, .{
            .id = id,
            .node_id = node_id,
            .type_name = dup,
            .callback = callback,
            .ctx = ctx,
            .capture = opts.capture,
            .once = opts.once,
            .passive = opts.passive,
            .signal = opts.signal,
        });
        return id;
    }

    /// Whether a listener is still there and hears of `type_name` in this phase.
    pub fn listensTo(self: *const EventDispatcher, listener_id: u64, type_name: []const u8, capture: bool) bool {
        for (self.listeners.items) |l| {
            if (l.id == listener_id) return !l.isInactive() and l.capture == capture and std.mem.eql(u8, l.type_name, type_name);
        }
        return false;
    }

    /// Whether anything listens at a node for `type_name`.
    pub fn hears(self: *const EventDispatcher, node: dom.NodeId, type_name: []const u8) bool {
        for (self.listeners.items) |l| {
            if (l.node_id == node and !l.isInactive() and std.mem.eql(u8, l.type_name, type_name)) return true;
        }
        return false;
    }

    pub fn removeEventListener(self: *EventDispatcher, listener_id: u64) bool {
        if (listener_id == 0) return false;
        for (self.listeners.items) |*l| {
            if (l.id == listener_id and !l.isInactive()) {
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
            if (!l.isInactive() and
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
    ) anyerror!bool {
        return self.dispatch(doc, target_id, custom_event.asEvent());
    }

    /// Dispatches `event` to `target_id`, a node or the window, through capture, target, and bubble phases,
    /// including Shadow DOM `<slot>` projection, `composed` boundary rules, target/relatedTarget
    /// retargeting, and closed-shadow `composedPath()` encapsulation.
    /// Returns `true` if `preventDefault()` was NOT called (matches DOM `dispatchEvent`).
    /// Besides `EventError`, returns whatever `Event.listener_failure` a listener set.
    pub fn dispatch(
        self: *EventDispatcher,
        doc: *dom.Dom,
        target_id: dom.NodeId,
        event: *Event,
    ) anyerror!bool {
        const at_window = target_id == doc.window_id;
        if (!at_window and doc.get(target_id) == null) return error.InvalidTarget;
        if (!self.hasRoom()) return error.DispatchDepthExceeded;

        switch (event.detail) {
            .bytes => |b| {
                if (b.len > max_detail_bytes) return error.DetailTooLarge;
            },
            else => {},
        }

        const orig_related = event.related_target;
        const target_root = if (at_window) dom.none else doc.rootOfTree(target_id);

        // Build full propagation path from target upwards.
        var path: std.ArrayList(PathEntry) = .empty;
        defer path.deinit(self.allocator);

        if (at_window) try path.append(self.allocator, .{
            .node = target_id,
            .target = if (event.stand_in == dom.none) target_id else event.stand_in,
            .related_target = dom.none,
        });
        var cur = if (at_window) dom.none else target_id;
        var steps: usize = 0;
        while (cur != dom.none) : (steps += 1) {
            // A shorter path would leave out listeners without a sign.
            if (steps >= max_event_path) return error.EventPathLimitExceeded;
            const retargeted_target = shadow.retarget(doc, target_id, cur);
            const retargeted_related = if (orig_related != dom.none)
                shadow.retarget(doc, orig_related, cur)
            else
                dom.none;

            try path.append(self.allocator, .{
                .node = cur,
                .target = retargeted_target,
                .related_target = retargeted_related,
            });

            const n = doc.get(cur) orelse break;

            // 1. If node is slotted into a shadow tree of its parent, step into the assigned <slot>.
            if (shadow.assignedSlot(doc, cur, false)) |slot_id| {
                cur = slot_id;
                continue;
            }

            // 2. If node is a ShadowRoot, cross to its shadow_host only when permitted:
            //    - `event.composed == true`, OR
            //    - the original target is NOT inside this shadow root (e.g. a light node slotted through it).
            if (n.isShadowRoot()) {
                if (!event.composed and cur == target_root) {
                    break;
                }
                // Outside of the tree in which the focus or the pointer moves, nothing has happened.
                if (orig_related != dom.none and shadow.retarget(doc, target_id, n.shadow_host) == n.shadow_host and
                    shadow.retarget(doc, orig_related, n.shadow_host) == n.shadow_host) break;
                cur = n.shadow_host;
                continue;
            }

            // 3. Normal tree parent.
            cur = n.parent;
        }

        // The document passes everything on, except that something has loaded.
        const last = path.items[path.items.len - 1];
        if (last.node == doc.root and !std.mem.eql(u8, event.type_name, "load")) {
            try path.append(self.allocator, .{ .node = doc.window_id, .target = last.target, .related_target = last.related_target });
        }

        self.dispatch_depth += 1;
        defer {
            self.dispatch_depth -= 1;
            if (self.dispatch_depth == 0) {
                self.compactRemoved();
            }
        }

        event.target = path.items[0].target;
        event.propagation_stopped = false;
        event.immediate_stopped = false;
        event.in_passive_listener = false;
        event.listener_failure = null;
        event.composed_path_len = 0;

        const handler = if (self.handlers) |host| host.find(host.ctx, event.type_name) else null;

        // 1. Capture phase: outermost ancestor -> parent of target
        if (path.items.len > 1) {
            var i: usize = path.items.len - 1;
            while (i > 0) : (i -= 1) {
                if (event.propagation_stopped) break;
                const entry = path.items[i];
                event.phase = if (entry.node == entry.target) .at_target else .capturing;
                try self.visitEntry(doc, event, path.items, entry, true, handler);
            }
        }

        // 2. Target phase: capturing listeners first, then the others.
        for ([_]bool{ true, false }) |capture| {
            if (event.propagation_stopped) break;
            const entry = path.items[0];
            event.phase = .at_target;
            try self.visitEntry(doc, event, path.items, entry, capture, handler);
        }

        // 3. Bubble phase: parent of target -> outermost ancestor. An event that does not bubble
        // still reaches the hosts of the shadow trees it comes out of, which are targets too.
        for (path.items[1..]) |entry| {
            if (event.propagation_stopped) break;
            event.phase = if (entry.node == entry.target) .at_target else .bubbling;
            if (event.phase == .bubbling and !event.bubbles) continue;
            try self.visitEntry(doc, event, path.items, entry, false, handler);
        }

        // Reset transient dispatch fields per WHATWG DOM.
        event.phase = .none;
        event.current_target = dom.none;
        event.in_passive_listener = false;
        event.composed_path_len = 0;
        event.target = if (at_window) path.items[0].target else shadow.retarget(doc, target_id, doc.root);
        event.related_target = orig_related;
        return !event.default_prevented;
    }

    fn visitEntry(self: *EventDispatcher, doc: *dom.Dom, event: *Event, path: []const PathEntry, entry: PathEntry, capture: bool, handler: ?u16) !void {
        const place = if (capture or handler == null) null else try self.handlers.?.place(self.handlers.?.ctx, entry.node, handler.?);
        self.prepareEventForEntry(doc, event, path, entry, place != null);
        try self.invokeNodeListeners(doc, entry.node, event, capture, if (place) |at| .{ .handler = handler.?, .place = at } else null);
    }

    fn prepareEventForEntry(
        self: *const EventDispatcher,
        doc: *const dom.Dom,
        event: *Event,
        path: []const PathEntry,
        entry: PathEntry,
        has_handler: bool,
    ) void {
        event.current_target = entry.node;
        event.target = entry.target;
        event.related_target = entry.related_target;

        // Only a listener can ask for composedPath(), and it takes long for a long path.
        event.composed_path_len = 0;
        if (!has_handler) for (self.listeners.items) |l| {
            if (l.node_id == entry.node) break;
        } else return;

        // Populate composedPath() filtering out nodes inside any closed shadow root
        // that is NOT a shadow-including inclusive ancestor of `entry.node`.
        var w: usize = 0;
        for (path) |pe| {
            if (w >= max_event_path) break;
            if (isNodeVisibleInComposedPath(doc, pe.node, entry.node)) {
                event.composed_path_buf[w] = pe.node;
                w += 1;
            }
        }
        event.composed_path_len = w;
    }

    fn invokeNodeListeners(
        self: *EventDispatcher,
        doc: *dom.Dom,
        node_id: dom.NodeId,
        event: *Event,
        capture: bool,
        own_handler: ?struct { handler: u16, place: u64 },
    ) !void {
        event.immediate_stopped = false;

        // Snapshot matching listener IDs so mutations during callbacks don't invalidate iteration.
        var matching: std.ArrayList(u64) = .empty;
        defer matching.deinit(self.allocator);

        for (self.listeners.items) |l| {
            if (l.isInactive() or l.node_id != node_id) continue;
            if (!std.mem.eql(u8, l.type_name, event.type_name)) continue;
            if (l.capture != capture) continue;
            try matching.append(self.allocator, l.id);
        }

        var waiting = own_handler;
        for (matching.items) |lid| {
            if (waiting) |own| if (own.place <= lid) {
                waiting = null;
                try self.runHandler(event, own.handler, own.place);
            };
            if (event.immediate_stopped) break;
            var cb: ?ListenerFn = null;
            var ctx: ?*anyopaque = null;
            var is_passive = false;
            for (self.listeners.items) |*l| {
                if (l.id == lid and !l.isInactive()) {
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
                if (event.listener_failure) |err| return err;
            }
        }
        if (waiting) |own| if (!event.immediate_stopped) try self.runHandler(event, own.handler, own.place);
    }

    fn runHandler(self: *EventDispatcher, event: *Event, handler: u16, place: u64) !void {
        const host = self.handlers.?;
        try host.run(host.ctx, event, handler, place);
        if (event.listener_failure) |err| return err;
    }

    fn compactRemoved(self: *EventDispatcher) void {
        var write_idx: usize = 0;
        for (self.listeners.items) |l| {
            if (l.isInactive()) {
                self.allocator.free(l.type_name);
            } else {
                self.listeners.items[write_idx] = l;
                write_idx += 1;
            }
        }
        self.listeners.items.len = write_idx;
    }
};

fn isNodeVisibleInComposedPath(doc: *const dom.Dom, path_node: dom.NodeId, current_target: dom.NodeId) bool {
    if (dom.isWindow(path_node)) return true;
    var cur = path_node;
    var steps: usize = 0;
    const max_steps = doc.limits.max_depth + 16;
    while (steps <= max_steps) : (steps += 1) {
        const root_id = doc.rootOfTree(cur);
        const root_node = doc.get(root_id) orelse return true;
        if (!root_node.isShadowRoot()) return true;
        if (root_node.shadow_mode == .closed and !shadow.isShadowIncludingInclusiveAncestor(doc, root_id, current_target)) {
            return false;
        }
        if (root_node.shadow_host == dom.none) return true;
        cur = root_node.shadow_host;
    }
    return true;
}
