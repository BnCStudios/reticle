const std = @import("std");
const dom = @import("dom.zig");
const node_mod = @import("node.zig");
const NodeTable = @import("node_table.zig").NodeTable;
const text_limit = @import("text_limit.zig");

pub const MutationType = enum {
    childList,
    attributes,
    characterData,
};

pub const MutationObserverInit = struct {
    child_list: bool = false,
    attributes: ?bool = null,
    character_data: ?bool = null,
    subtree: bool = false,
    attribute_old_value: bool = false,
    character_data_old_value: bool = false,
    attribute_filter: ?[]const []const u8 = null,
};

pub const MutationRecord = struct {
    kind: MutationType,
    target: dom.NodeId,
    added_nodes: []const dom.NodeId = &.{},
    removed_nodes: []const dom.NodeId = &.{},
    previous_sibling: dom.NodeId = dom.none,
    next_sibling: dom.NodeId = dom.none,
    /// Without the prefix.
    attribute_name: ?[]const u8 = null,
    attribute_namespace: ?[]const u8 = null,
    old_value: ?[]const u8 = null,

    pub fn deinit(self: *MutationRecord, allocator: std.mem.Allocator) void {
        allocator.free(self.added_nodes);
        allocator.free(self.removed_nodes);
        if (self.attribute_name) |name| allocator.free(name);
        if (self.attribute_namespace) |uri| allocator.free(uri);
        if (self.old_value) |value| allocator.free(value);
        self.* = .{ .kind = self.kind, .target = self.target };
    }

    fn copy(self: *const MutationRecord, allocator: std.mem.Allocator) std.mem.Allocator.Error!MutationRecord {
        var own: MutationRecord = .{
            .kind = self.kind,
            .target = self.target,
            .previous_sibling = self.previous_sibling,
            .next_sibling = self.next_sibling,
        };
        errdefer own.deinit(allocator);
        own.added_nodes = try allocator.dupe(dom.NodeId, self.added_nodes);
        own.removed_nodes = try allocator.dupe(dom.NodeId, self.removed_nodes);
        if (self.attribute_name) |name| own.attribute_name = try allocator.dupe(u8, name);
        if (self.attribute_namespace) |uri| own.attribute_namespace = try allocator.dupe(u8, uri);
        if (self.old_value) |value| own.old_value = try allocator.dupe(u8, value);
        return own;
    }

    /// What it takes besides itself, as far as a page can make that long.
    pub fn bytes(self: *const MutationRecord) usize {
        const old = if (self.old_value) |value| value.len else 0;
        return old +| (self.added_nodes.len +| self.removed_nodes.len) *| @sizeOf(dom.NodeId);
    }
};

pub const MutationCallback = *const fn (
    ctx: ?*anyopaque,
    records: []const MutationRecord,
    observer: *MutationObserver,
) void;

pub const MutationError = error{
    InvalidTarget,
    InvalidOptions,
    ObserverLimitExceeded,
    OutOfMemory,
};

const ResolvedOptions = struct {
    child_list: bool,
    attributes: bool,
    character_data: bool,
    subtree: bool,
    attribute_old_value: bool,
    character_data_old_value: bool,
    attribute_filter: ?[][]u8 = null,

    fn deinit(self: *ResolvedOptions, allocator: std.mem.Allocator) void {
        if (self.attribute_filter) |flt| {
            for (flt) |s| allocator.free(s);
            allocator.free(flt);
            self.attribute_filter = null;
        }
    }

    fn hasAttribute(self: *const ResolvedOptions, change: *const MutationRecord) bool {
        if (!self.attributes) return false;
        const filter = self.attribute_filter orelse return true;
        if (change.attribute_namespace != null) return false;
        for (filter) |name| if (std.mem.eql(u8, name, change.attribute_name.?)) return true;
        return false;
    }
};

/// A node that was taken out of an observed subtree stays observed until the next delivery (DOM,
/// "transient registered observer").
const Transient = struct {
    /// The registration whose options count, or `none` once that is gone.
    source: dom.NodeId,
    /// The next one of the same node.
    next: ?u32,
};

pub const MutationObserver = struct {
    allocator: std.mem.Allocator,
    callback: MutationCallback,
    ctx: ?*anyopaque = null,
    /// The nodes of the page while this observes any.
    nodes: ?*NodeTable = null,
    /// By the node that is observed, which they do not keep.
    registrations: std.array_hash_map.Auto(dom.NodeId, ResolvedOptions) = .empty,
    /// The first in `transients` of each node.
    transient_of: std.AutoHashMapUnmanaged(dom.NodeId, u32) = .empty,
    transients: std.ArrayList(Transient) = .empty,
    records: std.ArrayList(MutationRecord) = .empty,
    /// While `Dom.deliverMutationRecords` still has to come to it.
    is_due: bool = false,

    pub fn init(allocator: std.mem.Allocator, callback: MutationCallback, ctx: ?*anyopaque) MutationObserver {
        return .{
            .allocator = allocator,
            .callback = callback,
            .ctx = ctx,
        };
    }

    pub fn deinit(self: *MutationObserver) void {
        self.disconnect();
        self.registrations.deinit(self.allocator);
        self.transient_of.deinit(self.allocator);
        self.transients.deinit(self.allocator);
        self.records.deinit(self.allocator);
    }

    pub fn observe(
        self: *MutationObserver,
        doc: *dom.Dom,
        target: dom.NodeId,
        opts: MutationObserverInit,
    ) MutationError!void {
        if (doc.get(target) == null) return error.InvalidTarget;

        // Per W3C DOM spec §4.3.2 observe(target, options):
        const eff_attributes = opts.attributes orelse (opts.attribute_old_value or opts.attribute_filter != null);
        const eff_character_data = opts.character_data orelse opts.character_data_old_value;

        if (opts.attribute_old_value and !eff_attributes) return error.InvalidOptions;
        if (opts.attribute_filter != null and !eff_attributes) return error.InvalidOptions;
        if (opts.character_data_old_value and !eff_character_data) return error.InvalidOptions;
        if (!opts.child_list and !eff_attributes and !eff_character_data) return error.InvalidOptions;

        if (self.nodes) |known| if (known != doc.nodes) self.disconnect();

        var resolved = ResolvedOptions{
            .child_list = opts.child_list,
            .attributes = eff_attributes,
            .character_data = eff_character_data,
            .subtree = opts.subtree,
            .attribute_old_value = opts.attribute_old_value,
            .character_data_old_value = opts.character_data_old_value,
        };
        errdefer resolved.deinit(self.allocator);

        if (opts.attribute_filter) |raw_filter| {
            const copy = try self.allocator.alloc([]u8, raw_filter.len);
            var initialized: usize = 0;
            errdefer {
                for (copy[0..initialized]) |s| self.allocator.free(s);
                self.allocator.free(copy);
            }
            for (raw_filter, 0..) |name, idx| {
                copy[idx] = try self.allocator.dupe(u8, name);
                initialized += 1;
            }
            resolved.attribute_filter = copy;
        }

        if (self.nodes == null) {
            try doc.attachObserver(self);
            self.nodes = doc.nodes;
            self.is_due = false;
        }

        const entry = try self.registrations.getOrPut(self.allocator, target);
        if (entry.found_existing) {
            entry.value_ptr.deinit(self.allocator);
            self.forgetTransientsOf(target);
        }
        entry.value_ptr.* = resolved;
    }

    pub fn disconnect(self: *MutationObserver) void {
        if (self.nodes) |nodes| {
            const i = std.mem.indexOfScalar(*MutationObserver, nodes.observers.items, self).?;
            _ = nodes.observers.orderedRemove(i);
            self.nodes = null;
        }
        for (self.registrations.values()) |*options| options.deinit(self.allocator);
        self.registrations.clearRetainingCapacity();
        self.clearTransients();
        self.clearRecords();
    }

    pub fn clearTransients(self: *MutationObserver) void {
        self.transients.clearRetainingCapacity();
        self.transient_of.clearRetainingCapacity();
    }

    fn forgetTransientsOf(self: *MutationObserver, source: dom.NodeId) void {
        for (self.transients.items) |*transient| if (transient.source == source) {
            transient.source = dom.none;
        };
    }

    /// To be called before `child` is taken out from under `parent`.
    pub fn noteRemoval(self: *MutationObserver, doc: *dom.Dom, parent: dom.NodeId, child: dom.NodeId) std.mem.Allocator.Error!void {
        var cur = parent;
        while (doc.get(cur)) |node| : (cur = node.parent) {
            doc.nodes.observer_steps +|= 1;
            if (self.registrations.getPtr(cur)) |options| if (options.subtree) try self.addTransient(child, cur);
            var next = self.transient_of.get(cur);
            while (next) |i| {
                const transient = self.transients.items[i];
                doc.nodes.observer_steps +|= 1;
                if (transient.source != dom.none) try self.addTransient(child, transient.source);
                next = transient.next;
            }
        }
    }

    fn addTransient(self: *MutationObserver, node: dom.NodeId, source: dom.NodeId) std.mem.Allocator.Error!void {
        const first = self.transient_of.get(node);
        var next = first;
        while (next) |i| : (next = self.transients.items[i].next) if (self.transients.items[i].source == source) return;
        try self.transients.ensureUnusedCapacity(self.allocator, 1);
        try self.transient_of.put(self.allocator, node, @intCast(self.transients.items.len));
        self.transients.appendAssumeCapacity(.{ .source = source, .next = first });
    }

    /// Drops what is about nodes that are no more.
    pub fn forgetGone(self: *MutationObserver, doc: *const dom.Dom) void {
        var left = self.registrations.count();
        while (left > 0) {
            left -= 1;
            const target = self.registrations.keys()[left];
            if (doc.get(target) != null) continue;
            self.registrations.values()[left].deinit(self.allocator);
            self.registrations.swapRemoveAt(left);
            self.forgetTransientsOf(target);
        }
        var known = self.transient_of.keyIterator();
        while (known.next()) |node| if (doc.get(node.*) != null) return;
        self.clearTransients();
    }

    pub fn takeRecords(self: *MutationObserver, allocator: std.mem.Allocator) std.mem.Allocator.Error![]MutationRecord {
        if (self.records.items.len == 0) return &.{};

        // If caller passes the same allocator, transfer ownership without extra copies.
        if (allocator.ptr == self.allocator.ptr and allocator.vtable == self.allocator.vtable) {
            return self.records.toOwnedSlice(self.allocator);
        }

        const out = try allocator.alloc(MutationRecord, self.records.items.len);
        var built: usize = 0;
        errdefer {
            for (out[0..built]) |*r| r.deinit(allocator);
            allocator.free(out);
        }

        for (self.records.items, out) |*record, *own| {
            own.* = try record.copy(allocator);
            built += 1;
        }
        self.clearRecords();
        return out;
    }

    pub fn pendingCount(self: *const MutationObserver) usize {
        return self.records.items.len;
    }

    pub fn clearRecords(self: *MutationObserver) void {
        for (self.records.items) |*r| {
            r.deinit(self.allocator);
        }
        self.records.clearRetainingCapacity();
    }

    /// Internal: called by `Dom.deliverMutationRecords` during microtask checkpoint.
    pub fn deliverPending(self: *MutationObserver) bool {
        if (self.records.items.len == 0) return false;
        var batch = self.records;
        self.records = .empty;
        defer {
            for (batch.items) |*r| r.deinit(self.allocator);
            batch.deinit(self.allocator);
        }
        self.clearTransients();
        self.callback(self.ctx, batch.items, self);
        return true;
    }

    /// Internal: queues a record of `change` if this observes its target. Returns whether it did.
    pub fn queue(self: *MutationObserver, doc: *dom.Dom, change: MutationRecord) node_mod.DomError!bool {
        const wants_old = self.interestIn(doc, &change) orelse return false;
        if (self.records.items.len >= doc.limits.max_mutation_records_per_observer) return error.MutationLimitExceeded;
        var kept = change;
        if (!wants_old) kept.old_value = null;
        try text_limit.reserve(doc, kept.bytes());
        try self.records.ensureUnusedCapacity(self.allocator, 1);
        self.records.appendAssumeCapacity(try kept.copy(self.allocator));
        return true;
    }

    /// Null when it does not want to hear of `change`, otherwise whether it wants the old value.
    fn interestIn(self: *const MutationObserver, doc: *dom.Dom, change: *const MutationRecord) ?bool {
        var found: ?bool = null;
        var cur = change.target;
        while (doc.get(cur)) |node| : (cur = node.parent) {
            doc.nodes.observer_steps +|= 1;
            if (self.registrations.getPtr(cur)) |options| {
                if (cur == change.target or options.subtree) note(&found, options, change);
            }
            var next = self.transient_of.get(cur);
            while (next) |i| {
                const transient = self.transients.items[i];
                doc.nodes.observer_steps +|= 1;
                if (self.registrations.getPtr(transient.source)) |options| note(&found, options, change);
                next = transient.next;
            }
        }
        return found;
    }

    fn note(found: *?bool, options: *const ResolvedOptions, change: *const MutationRecord) void {
        const wanted, const wants_old = switch (change.kind) {
            .childList => .{ options.child_list, false },
            .attributes => .{ options.hasAttribute(change), options.attribute_old_value },
            .characterData => .{ options.character_data, options.character_data_old_value },
        };
        if (wanted) found.* = (found.* orelse false) or wants_old;
    }
};
