const std = @import("std");
const custom_elements = @import("custom_elements.zig");
const observer = @import("observer.zig");
const dom = @import("dom.zig");
const node_mod = @import("node.zig");
const range_mod = @import("range.zig");
const traversal = @import("traversal.zig");

const Dom = dom.Dom;
const NodeId = node_mod.NodeId;
const DomError = node_mod.DomError;

pub const Watcher = struct {
    ctx: *anyopaque,
    /// It can come before the change, and more than once for one.
    childrenChanged: *const fn (ctx: *anyopaque, parent: NodeId) void,
};

pub fn attachObserver(self: *Dom, obs: *observer.MutationObserver) observer.MutationError!void {
    for (self.nodes.observers.items) |existing| {
        if (existing == obs) return;
    }
    if (self.nodes.observers.items.len >= self.limits.max_mutation_observers) {
        return error.ObserverLimitExceeded;
    }
    try self.nodes.observers.append(self.allocator, obs);
}

pub fn hasPendingMutationRecords(self: *const Dom) bool {
    if (self.nodes.mutation_microtask_pending) return true;
    for (self.nodes.observers.items) |obs| {
        if (obs.pendingCount() > 0) return true;
    }
    return false;
}

/// Delivers queued MutationObserver records in registration order (microtask checkpoint).
/// Returns the number of observer callbacks invoked.
pub fn deliverMutationRecords(self: *Dom) usize {
    self.nodes.mutation_microtask_pending = false;
    for (self.nodes.observers.items) |obs| obs.is_due = true;
    var delivered: usize = 0;
    // A callback can take observers away, or add some that are not due.
    while (nextDue(self)) |obs| {
        obs.is_due = false;
        if (obs.deliverPending()) delivered += 1;
    }
    return delivered;
}

fn nextDue(self: *const Dom) ?*observer.MutationObserver {
    for (self.nodes.observers.items) |obs| if (obs.is_due) return obs;
    return null;
}

fn notify(self: *Dom, change: observer.MutationRecord) DomError!void {
    for (self.nodes.observers.items) |obs| {
        if (try obs.queue(self, change)) self.nodes.mutation_microtask_pending = true;
    }
}

pub fn notifyChildList(
    self: *Dom,
    target: NodeId,
    added: []const NodeId,
    removed: []const NodeId,
    prev_sibling: NodeId,
    next_sibling: NodeId,
) DomError!void {
    if (added.len == 0 and removed.len == 0) return;
    if (added.len > 0) range_mod.noteInsertion(self.nodes, target, added, next_sibling);
    if (self.nodes.watcher) |watcher| watcher.childrenChanged(watcher.ctx, target);
    if (!self.nodes.custom.isUnused()) try custom_elements.noteInserted(self, added);
    if (self.nodes.observers.items.len == 0) return;
    try notify(self, .{
        .kind = .childList,
        .target = target,
        .added_nodes = added,
        .removed_nodes = removed,
        .previous_sibling = prev_sibling,
        .next_sibling = next_sibling,
    });
}

/// `name` can have a prefix if there is a namespace.
pub fn notifyAttribute(self: *Dom, target: NodeId, name: []const u8, namespace: ?[]const u8, old_value: ?[]const u8) DomError!void {
    const custom = self.nodes.at(target).rare.custom();
    if (custom == null and self.nodes.observers.items.len == 0) return;
    const local = if (namespace == null) name else name[if (std.mem.indexOfScalar(u8, name, ':')) |colon| colon + 1 else 0..];
    if (custom != null) try custom_elements.noteAttribute(self, target, self.nodes.at(target), local, namespace, old_value);
    if (self.nodes.observers.items.len == 0) return;
    try notify(self, .{ .kind = .attributes, .target = target, .attribute_name = local, .attribute_namespace = namespace, .old_value = old_value });
}

pub fn notifyCharacterData(self: *Dom, target: NodeId, old_value: []const u8) DomError!void {
    if (self.nodes.observers.items.len == 0) return;
    try notify(self, .{ .kind = .characterData, .target = target, .old_value = old_value });
}

/// To be called before `child` is taken out from under `parent`. What fails is known later, from
/// `takeLateError`, as taking a node out cannot fail.
pub fn noteRemoval(self: *Dom, parent: NodeId, child: NodeId) void {
    if (self.nodes.watcher) |watcher| watcher.childrenChanged(watcher.ctx, parent);
    if (!self.nodes.custom.isUnused()) custom_elements.noteRemoved(self, child) catch |err| noteLateError(self, err);
    for (self.nodes.iterators.items) |iterator| iterator.noteRemoval(self, child);
    range_mod.noteRemoval(self.nodes, parent, child);
    for (self.nodes.observers.items) |obs| obs.noteRemoval(self, parent, child) catch |err| noteLateError(self, err);
}

pub fn noteLateError(self: *Dom, err: DomError) void {
    if (self.nodes.late_error == null) self.nodes.late_error = err;
}

/// Why observers may have missed a change since the last call.
pub fn takeLateError(self: *Dom) DomError!void {
    const err = self.nodes.late_error orelse return;
    self.nodes.late_error = null;
    return err;
}

/// From now on `iterator` moves on when its node is taken out. It has to stay where it is.
pub fn watchIterator(self: *Dom, iterator: *traversal.NodeIterator) DomError!void {
    try self.nodes.iterators.append(self.allocator, iterator);
}

pub fn dropIterator(self: *Dom, iterator: *traversal.NodeIterator) void {
    for (self.nodes.iterators.items, 0..) |known, i| if (known == iterator) {
        _ = self.nodes.iterators.swapRemove(i);
        return;
    };
}
