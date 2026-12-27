const observer = @import("observer.zig");
const dom = @import("dom.zig");
const node_mod = @import("node.zig");
const text_limit = @import("text_limit.zig");

const Dom = dom.Dom;
const NodeId = node_mod.NodeId;
const DomError = node_mod.DomError;

pub fn attachObserver(self: *Dom, obs: *observer.MutationObserver) observer.MutationError!void {
    for (self.observers.items) |existing| {
        if (existing == obs) return;
    }
    if (self.observers.items.len >= self.limits.max_mutation_observers) {
        return error.ObserverLimitExceeded;
    }
    try self.observers.append(self.allocator, obs);
}

pub fn detachObserver(self: *Dom, obs: *observer.MutationObserver) void {
    for (self.observers.items, 0..) |existing, idx| {
        if (existing == obs) {
            _ = self.observers.orderedRemove(idx);
            return;
        }
    }
}

pub fn hasPendingMutationRecords(self: *const Dom) bool {
    if (self.mutation_microtask_pending) return true;
    for (self.observers.items) |obs| {
        if (obs.pendingCount() > 0) return true;
    }
    return false;
}

/// Delivers queued MutationObserver records in registration order (microtask checkpoint).
/// Returns the number of observer callbacks invoked.
pub fn deliverMutationRecords(self: *Dom) usize {
    self.mutation_microtask_pending = false;
    if (self.observers.items.len == 0) return 0;

    var snapshot_buf: [64]*observer.MutationObserver = undefined;
    const count = @min(self.observers.items.len, snapshot_buf.len);
    @memcpy(snapshot_buf[0..count], self.observers.items[0..count]);

    var delivered: usize = 0;
    for (snapshot_buf[0..count]) |obs| {
        if (!isObserverAttached(self, obs)) continue;
        if (obs.deliverPending()) {
            delivered += 1;
        }
    }
    return delivered;
}

fn isObserverAttached(self: *const Dom, target_obs: *const observer.MutationObserver) bool {
    for (self.observers.items) |obs| {
        if (obs == target_obs) return true;
    }
    return false;
}

pub fn notifyChildList(
    self: *Dom,
    target: NodeId,
    added: []const NodeId,
    removed: []const NodeId,
    prev_sibling: NodeId,
    next_sibling: NodeId,
) DomError!void {
    if (self.observers.items.len == 0) return;
    for (self.observers.items) |obs| {
        if (try obs.maybeQueueChildList(self, target, added, removed, prev_sibling, next_sibling)) {
            self.mutation_microtask_pending = true;
        }
    }
}

pub fn notifyAttribute(
    self: *Dom,
    target: NodeId,
    attr_name: []const u8,
    old_value: ?[]const u8,
) DomError!void {
    if (self.observers.items.len == 0) return;
    for (self.observers.items) |obs| {
        if (try obs.maybeQueueAttribute(self, target, attr_name, old_value)) {
            self.mutation_microtask_pending = true;
            try text_limit.reserve(self, text_limit.lengthOf(old_value));
        }
    }
}

pub fn notifyCharacterData(
    self: *Dom,
    target: NodeId,
    old_value: []const u8,
) DomError!void {
    if (self.observers.items.len == 0) return;
    for (self.observers.items) |obs| {
        if (try obs.maybeQueueCharacterData(self, target, old_value)) {
            self.mutation_microtask_pending = true;
            try text_limit.reserve(self, old_value.len);
        }
    }
}
