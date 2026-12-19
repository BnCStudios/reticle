const std = @import("std");

pub const max_nodes = 64;
pub const max_depth = 16;
pub const max_listeners = 128;
pub const max_queued = 32;
pub const max_drain_dispatches = max_queued;
pub const max_microtasks = 32;
pub const max_microtask_budget = 64;

pub const NodeId = u32;
pub const ListenerId = u32;
pub const MicrotaskId = u32;
pub const Kind = enum { click, input, change, focus, blur, key_down, key_up, submit };
pub const Phase = enum { capturing, at_target, bubbling };
pub const Modality = enum { agent, pointer, keyboard };

pub const Event = struct {
    kind: Kind,
    target: NodeId,
    cancelable: bool = true,
    bubbles: bool = true,
    modality: ?Modality = null,
};

pub const Listener = struct {
    node: NodeId,
    kind: Kind,
    id: ListenerId,
    capture: bool = false,
    once: bool = false,
    passive: bool = false,

    fn same(self: Listener, other: Listener) bool {
        return self.node == other.node and self.kind == other.kind and self.id == other.id and self.capture == other.capture;
    }
};

pub const MicrotaskRequest = struct {
    node: NodeId,
    tag: u32,
};

pub const Microtask = struct {
    id: MicrotaskId,
    node: NodeId,
    tag: u32,
    cancelled: bool = false,
};

pub const MicrotaskContext = struct {
    microtask: Microtask,
    generation: u32,
};

pub const MicrotaskFlow = struct {
    enqueue_event: ?Event = null,
    enqueue_microtask: ?MicrotaskRequest = null,
    cancel_microtask: ?MicrotaskId = null,
    cancel_node_microtasks: ?NodeId = null,
};

pub const Context = struct {
    event: Event,
    current_target: NodeId,
    phase: Phase,
    listener: Listener,
    default_prevented: bool,
};

pub const Flow = struct {
    prevent_default: bool = false,
    stop_propagation: bool = false,
    stop_immediate: bool = false,
    enqueue: ?Event = null,
    enqueue_microtask: ?MicrotaskRequest = null,
    cancel_microtask: ?MicrotaskId = null,
    cancel_node_microtasks: ?NodeId = null,
    add_listener: ?Listener = null,
    remove_listener: ?Listener = null,
};

pub const Result = struct {
    default_prevented: bool = false,
    propagation_stopped: bool = false,
    invoked: usize = 0,
};

pub const DrainResult = struct {
    dispatched: usize = 0,
    invoked: usize = 0,
    first_default_prevented: bool = false,
    any_default_prevented: bool = false,
    any_propagation_stopped: bool = false,
};

pub const MicrotaskDrainResult = struct {
    executed: usize = 0,
    cancelled_skipped: usize = 0,
    enqueued_events: usize = 0,
};

pub const TurnDrainResult = struct {
    dispatched: usize = 0,
    invoked: usize = 0,
    microtasks_executed: usize = 0,
    microtasks_cancelled: usize = 0,
    first_default_prevented: bool = false,
    any_default_prevented: bool = false,
    any_propagation_stopped: bool = false,
};

pub const VisibleControl = struct {
    node: NodeId,
    enabled: bool = true,
    visible: bool = true,
};

const Node = struct { id: NodeId, parent: ?NodeId, depth: usize };

pub const State = struct {
    nodes: [max_nodes]Node = undefined,
    listeners: [max_listeners]Listener = undefined,
    queued: [max_queued]Event = undefined,
    microtasks: [max_microtasks]Microtask = undefined,
    node_count: usize = 0,
    listener_count: usize = 0,
    queue_count: usize = 0,
    microtask_count: usize = 0,
    next_microtask_id: MicrotaskId = 1,
    generation: u32 = 1,

    fn node(self: *const State, id: NodeId) ?Node {
        for (self.nodes[0..self.node_count]) |n| if (n.id == id) return n;
        return null;
    }

    fn findListenerIndex(self: *const State, item: Listener) ?usize {
        for (self.listeners[0..self.listener_count], 0..) |existing, i| {
            if (existing.same(item)) return i;
        }
        return null;
    }

    fn hasMicrotaskId(self: *const State, id: MicrotaskId) bool {
        for (self.microtasks[0..self.microtask_count]) |task| {
            if (task.id == id) return true;
        }
        return false;
    }

    fn nextNonZeroMicrotaskId(id: MicrotaskId) MicrotaskId {
        return if (id == std.math.maxInt(MicrotaskId)) 1 else id + 1;
    }

    fn allocateMicrotaskId(self: *State) MicrotaskId {
        var candidate = if (self.next_microtask_id == 0) 1 else self.next_microtask_id;
        while (self.hasMicrotaskId(candidate)) {
            candidate = nextNonZeroMicrotaskId(candidate);
        }
        self.next_microtask_id = nextNonZeroMicrotaskId(candidate);
        return candidate;
    }

    fn bumpGeneration(self: *State) void {
        if (self.generation < std.math.maxInt(u32)) self.generation += 1;
    }

    pub fn assertInvariants(self: *const State) void {
        std.debug.assert(self.node_count <= max_nodes);
        std.debug.assert(self.listener_count <= max_listeners);
        std.debug.assert(self.queue_count <= max_queued);
        std.debug.assert(self.microtask_count <= max_microtasks);
        std.debug.assert(self.next_microtask_id >= 1);
        std.debug.assert(self.generation >= 1);
        for (self.nodes[0..self.node_count], 0..) |n, i| {
            std.debug.assert(n.id != 0);
            std.debug.assert(n.depth >= 1 and n.depth <= max_depth);
            for (self.nodes[0..i]) |prev| std.debug.assert(prev.id != n.id);
            if (n.parent) |p| {
                const parent = self.node(p) orelse unreachable;
                std.debug.assert(parent.depth + 1 == n.depth);
            } else {
                std.debug.assert(n.depth == 1);
            }
        }
        for (self.listeners[0..self.listener_count], 0..) |item, i| {
            std.debug.assert(item.id != 0);
            std.debug.assert(self.node(item.node) != null);
            for (self.listeners[0..i]) |prev| std.debug.assert(!prev.same(item));
        }
        for (self.queued[0..self.queue_count]) |event| {
            std.debug.assert(self.node(event.target) != null);
        }
        for (self.microtasks[0..self.microtask_count], 0..) |task, i| {
            std.debug.assert(task.id != 0);
            std.debug.assert(self.node(task.node) != null);
            for (self.microtasks[0..i]) |prev| std.debug.assert(prev.id != task.id);
        }
    }

    pub fn addNode(self: *State, id: NodeId, parent: ?NodeId) !void {
        if (id == 0) return error.InvalidNode;
        if (self.node(id) != null) return error.DuplicateNode;
        if (self.node_count == max_nodes) return error.NodeLimit;
        const depth = if (parent) |p| (self.node(p) orelse return error.UnknownParent).depth + 1 else 1;
        if (depth > max_depth) return error.DepthLimit;
        self.nodes[self.node_count] = .{ .id = id, .parent = parent, .depth = depth };
        self.node_count += 1;
    }

    pub fn addListener(self: *State, item: Listener) !void {
        if (item.id == 0) return error.InvalidListener;
        if (self.node(item.node) == null) return error.UnknownTarget;
        if (self.findListenerIndex(item) != null) return;
        if (self.listener_count == max_listeners) return error.ListenerLimit;
        self.listeners[self.listener_count] = item;
        self.listener_count += 1;
    }

    fn removeIndex(self: *State, index: usize) void {
        std.mem.copyForwards(Listener, self.listeners[index .. self.listener_count - 1], self.listeners[index + 1 .. self.listener_count]);
        self.listener_count -= 1;
    }

    pub fn removeListener(self: *State, item: Listener) bool {
        const index = self.findListenerIndex(item) orelse return false;
        self.removeIndex(index);
        return true;
    }

    pub fn enqueue(self: *State, event: Event) !void {
        if (self.node(event.target) == null) return error.UnknownTarget;
        if (self.queue_count == max_queued) return error.QueueLimit;
        self.queued[self.queue_count] = event;
        self.queue_count += 1;
    }

    fn popQueued(self: *State) Event {
        const event = self.queued[0];
        std.mem.copyForwards(Event, self.queued[0 .. self.queue_count - 1], self.queued[1..self.queue_count]);
        self.queue_count -= 1;
        return event;
    }

    pub fn enqueueMicrotask(self: *State, request: MicrotaskRequest) !MicrotaskId {
        if (self.node(request.node) == null) return error.UnknownTarget;
        if (self.microtask_count == max_microtasks) return error.MicrotaskQueueLimit;
        const id = self.allocateMicrotaskId();
        self.microtasks[self.microtask_count] = .{
            .id = id,
            .node = request.node,
            .tag = request.tag,
            .cancelled = false,
        };
        self.microtask_count += 1;
        return id;
    }

    pub fn cancelMicrotask(self: *State, id: MicrotaskId) bool {
        if (id == 0) return false;
        for (self.microtasks[0..self.microtask_count]) |*task| {
            if (task.id == id and !task.cancelled) {
                task.cancelled = true;
                return true;
            }
        }
        return false;
    }

    fn cancelMicrotaskForNode(self: *State, id: MicrotaskId, owner_node: NodeId) bool {
        if (id == 0) return false;
        for (self.microtasks[0..self.microtask_count]) |*task| {
            if (task.id == id and task.node == owner_node and !task.cancelled) {
                task.cancelled = true;
                return true;
            }
        }
        return false;
    }

    pub fn cancelMicrotasksForNode(self: *State, target_node: NodeId) usize {
        var cancelled: usize = 0;
        for (self.microtasks[0..self.microtask_count]) |*task| {
            if (task.node == target_node and !task.cancelled) {
                task.cancelled = true;
                cancelled += 1;
            }
        }
        return cancelled;
    }

    pub fn cancelAllMicrotasks(self: *State) usize {
        var cancelled: usize = 0;
        for (self.microtasks[0..self.microtask_count]) |*task| {
            if (!task.cancelled) {
                task.cancelled = true;
                cancelled += 1;
            }
        }
        return cancelled;
    }

    fn popMicrotask(self: *State) Microtask {
        const task = self.microtasks[0];
        std.mem.copyForwards(Microtask, self.microtasks[0 .. self.microtask_count - 1], self.microtasks[1..self.microtask_count]);
        self.microtask_count -= 1;
        return task;
    }

    fn drainMicrotasksInPlace(
        self: *State,
        budget_remaining: *usize,
        callbacks_invoked: *usize,
        host: anytype,
        comptime callback: anytype,
    ) !MicrotaskDrainResult {
        var summary: MicrotaskDrainResult = .{};
        while (self.microtask_count > 0) {
            const task = self.popMicrotask();
            if (task.cancelled) {
                summary.cancelled_skipped += 1;
                continue;
            }
            if (budget_remaining.* == 0) return error.MicrotaskBudgetExceeded;
            budget_remaining.* -= 1;
            callbacks_invoked.* += 1;
            const flow: MicrotaskFlow = try callback(host, MicrotaskContext{
                .microtask = task,
                .generation = self.generation,
            });
            summary.executed += 1;
            if (flow.cancel_microtask) |cancel_id| _ = self.cancelMicrotaskForNode(cancel_id, task.node);
            if (flow.cancel_node_microtasks) |cancel_node| {
                if (cancel_node == task.node) _ = self.cancelMicrotasksForNode(cancel_node);
            }
            if (flow.enqueue_microtask) |req| _ = try self.enqueueMicrotask(req);
            if (flow.enqueue_event) |ev| {
                try self.enqueue(ev);
                summary.enqueued_events += 1;
            }
        }
        return summary;
    }

    pub fn drainMicrotasks(
        self: *State,
        max_steps: usize,
        host: anytype,
        comptime callback: anytype,
    ) !MicrotaskDrainResult {
        var next = self.*;
        var budget: usize = @min(max_steps, max_microtask_budget);
        var callbacks_invoked: usize = 0;
        errdefer if (callbacks_invoked > 0) self.bumpGeneration();
        const summary = try next.drainMicrotasksInPlace(&budget, &callbacks_invoked, host, callback);
        self.* = next;
        return summary;
    }

    pub fn dispatchNext(self: *State, host: anytype, comptime callback: anytype) !?Result {
        if (self.queue_count == 0) return null;
        var next = self.*;
        var callbacks_invoked: usize = 0;
        errdefer if (callbacks_invoked > 0) self.bumpGeneration();
        const event = next.popQueued();
        const result = try next.run(event, &callbacks_invoked, host, callback);
        self.* = next;
        return result;
    }

    pub fn dispatchDrain(self: *State, max_dispatches: usize, host: anytype, comptime callback: anytype) !DrainResult {
        var next = self.*;
        var summary: DrainResult = .{};
        var callbacks_invoked: usize = 0;
        errdefer if (callbacks_invoked > 0) self.bumpGeneration();
        const limit = @min(max_dispatches, max_drain_dispatches);
        while (next.queue_count > 0) {
            if (summary.dispatched >= limit) return error.DispatchBudgetExceeded;
            const event = next.popQueued();
            const result = try next.run(event, &callbacks_invoked, host, callback);
            if (summary.dispatched == 0) summary.first_default_prevented = result.default_prevented;
            summary.dispatched += 1;
            summary.invoked += result.invoked;
            if (result.default_prevented) summary.any_default_prevented = true;
            if (result.propagation_stopped) summary.any_propagation_stopped = true;
        }
        self.* = next;
        return summary;
    }

    fn dispatchDrainWithMicrotasksInPlace(
        self: *State,
        max_dispatches: usize,
        max_microtasks_total: usize,
        callbacks_invoked: *usize,
        host: anytype,
        comptime event_cb: anytype,
        comptime microtask_cb: anytype,
    ) !TurnDrainResult {
        var summary: TurnDrainResult = .{};
        const dispatch_limit = @min(max_dispatches, max_drain_dispatches);
        var microtask_budget: usize = @min(max_microtasks_total, max_microtask_budget);
        while (self.queue_count > 0 or self.microtask_count > 0) {
            if (self.queue_count > 0) {
                if (summary.dispatched >= dispatch_limit) return error.DispatchBudgetExceeded;
                const event = self.popQueued();
                const result = try self.run(event, callbacks_invoked, host, event_cb);
                if (summary.dispatched == 0) summary.first_default_prevented = result.default_prevented;
                summary.dispatched += 1;
                summary.invoked += result.invoked;
                if (result.default_prevented) summary.any_default_prevented = true;
                if (result.propagation_stopped) summary.any_propagation_stopped = true;
            }
            if (self.microtask_count > 0) {
                const mt = try self.drainMicrotasksInPlace(&microtask_budget, callbacks_invoked, host, microtask_cb);
                summary.microtasks_executed += mt.executed;
                summary.microtasks_cancelled += mt.cancelled_skipped;
            }
        }
        return summary;
    }

    pub fn dispatchDrainWithMicrotasks(
        self: *State,
        max_dispatches: usize,
        max_microtasks_total: usize,
        host: anytype,
        comptime event_cb: anytype,
        comptime microtask_cb: anytype,
    ) !TurnDrainResult {
        var next = self.*;
        var callbacks_invoked: usize = 0;
        errdefer if (callbacks_invoked > 0) self.bumpGeneration();
        const summary = try next.dispatchDrainWithMicrotasksInPlace(
            max_dispatches,
            max_microtasks_total,
            &callbacks_invoked,
            host,
            event_cb,
            microtask_cb,
        );
        self.* = next;
        return summary;
    }

    pub fn dispatchVisibleAction(
        self: *State,
        expected_generation: u32,
        control: VisibleControl,
        modality: Modality,
        max_dispatches: usize,
        max_microtasks_total: usize,
        host: anytype,
        comptime event_cb: anytype,
        comptime microtask_cb: anytype,
    ) !TurnDrainResult {
        if (expected_generation != self.generation) return error.StaleGeneration;
        if (!control.visible or !control.enabled) return error.InactiveControl;
        if (self.node(control.node) == null) return error.UnknownTarget;
        const next_gen = std.math.add(u32, self.generation, 1) catch return error.GenerationExhausted;
        var next = self.*;
        try next.enqueue(.{ .kind = .click, .target = control.node, .modality = modality });
        var callbacks_invoked: usize = 0;
        errdefer if (callbacks_invoked > 0) {
            self.generation = next_gen;
        };
        const summary = try next.dispatchDrainWithMicrotasksInPlace(
            max_dispatches,
            max_microtasks_total,
            &callbacks_invoked,
            host,
            event_cb,
            microtask_cb,
        );
        next.generation = next_gen;
        self.* = next;
        return summary;
    }

    pub fn dispatch(self: *State, event: Event, host: anytype, comptime callback: anytype) !Result {
        var next = self.*;
        var callbacks_invoked: usize = 0;
        errdefer if (callbacks_invoked > 0) self.bumpGeneration();
        const result = try next.run(event, &callbacks_invoked, host, callback);
        self.* = next;
        return result;
    }

    fn run(self: *State, event: Event, callbacks_invoked: *usize, host: anytype, comptime callback: anytype) !Result {
        var cursor = self.node(event.target) orelse return error.UnknownTarget;
        var path: [max_depth]NodeId = undefined;
        const depth = cursor.depth;
        for (0..depth) |i| {
            path[i] = cursor.id;
            if (cursor.parent) |parent| cursor = self.node(parent).?;
        }
        var result: Result = .{};
        var i = depth;
        while (i > 1) {
            i -= 1;
            try self.visit(event, path[i], .capturing, true, &result, callbacks_invoked, host, callback);
            if (result.propagation_stopped) return result;
        }
        try self.visit(event, path[0], .at_target, true, &result, callbacks_invoked, host, callback);
        if (result.propagation_stopped) return result;
        try self.visit(event, path[0], .at_target, false, &result, callbacks_invoked, host, callback);
        if (!event.bubbles or result.propagation_stopped) return result;
        for (path[1..depth]) |parent| {
            try self.visit(event, parent, .bubbling, false, &result, callbacks_invoked, host, callback);
            if (result.propagation_stopped) break;
        }
        return result;
    }

    fn visit(
        self: *State,
        event: Event,
        id: NodeId,
        phase: Phase,
        capture: bool,
        result: *Result,
        callbacks_invoked: *usize,
        host: anytype,
        comptime callback: anytype,
    ) !void {
        var snapshot: [max_listeners]Listener = undefined;
        var snapshot_count: usize = 0;
        for (self.listeners[0..self.listener_count]) |item| {
            if (item.node == id and item.kind == event.kind and item.capture == capture) {
                snapshot[snapshot_count] = item;
                snapshot_count += 1;
            }
        }
        var removed_in_phase: [max_listeners]bool = @splat(false);
        for (snapshot[0..snapshot_count], 0..) |item, s_idx| {
            if (removed_in_phase[s_idx]) continue;
            const live_idx = self.findListenerIndex(item) orelse continue;
            if (item.once) self.removeIndex(live_idx);
            result.invoked += 1;
            callbacks_invoked.* += 1;
            const flow: Flow = try callback(host, Context{
                .event = event,
                .current_target = id,
                .phase = phase,
                .listener = item,
                .default_prevented = result.default_prevented,
            });
            if (flow.remove_listener) |rem| {
                _ = self.removeListener(rem);
                for (snapshot[s_idx + 1 .. snapshot_count], s_idx + 1..) |pending, p_idx| {
                    if (pending.same(rem)) removed_in_phase[p_idx] = true;
                }
            }
            if (flow.add_listener) |add| try self.addListener(add);
            if (flow.cancel_microtask) |cancel_id| _ = self.cancelMicrotaskForNode(cancel_id, id);
            if (flow.cancel_node_microtasks) |cancel_node| {
                if (cancel_node == id) _ = self.cancelMicrotasksForNode(cancel_node);
            }
            if (flow.enqueue_microtask) |req| _ = try self.enqueueMicrotask(req);
            if (flow.enqueue) |follow_up| try self.enqueue(follow_up);
            if (flow.prevent_default and event.cancelable and !item.passive) result.default_prevented = true;
            if (flow.stop_propagation or flow.stop_immediate) result.propagation_stopped = true;
            if (flow.stop_immediate) return;
        }
    }
};
