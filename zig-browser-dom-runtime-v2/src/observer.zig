const std = @import("std");
const dom = @import("dom.zig");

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
    added_nodes: []dom.NodeId = &.{},
    removed_nodes: []dom.NodeId = &.{},
    previous_sibling: dom.NodeId = dom.none,
    next_sibling: dom.NodeId = dom.none,
    attribute_name: ?[]u8 = null,
    old_value: ?[]u8 = null,

    pub fn deinit(self: *MutationRecord, allocator: std.mem.Allocator) void {
        if (self.added_nodes.len > 0) allocator.free(self.added_nodes);
        if (self.removed_nodes.len > 0) allocator.free(self.removed_nodes);
        if (self.attribute_name) |a| allocator.free(a);
        if (self.old_value) |v| allocator.free(v);
        self.added_nodes = &.{};
        self.removed_nodes = &.{};
        self.attribute_name = null;
        self.old_value = null;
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
    TargetLimitExceeded,
    RecordLimitExceeded,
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

    fn matchesAttribute(self: *const ResolvedOptions, attr_name: []const u8) bool {
        if (!self.attributes) return false;
        const flt = self.attribute_filter orelse return true;
        for (flt) |allowed| {
            if (std.ascii.eqlIgnoreCase(allowed, attr_name)) return true;
        }
        return false;
    }
};

const Registration = struct {
    target: dom.NodeId,
    options: ResolvedOptions,

    fn deinit(self: *Registration, allocator: std.mem.Allocator) void {
        self.options.deinit(allocator);
    }
};

pub const max_targets_per_observer: usize = 64;

pub const MutationObserver = struct {
    allocator: std.mem.Allocator,
    callback: MutationCallback,
    ctx: ?*anyopaque = null,
    doc: ?*dom.Dom = null,
    registrations: std.ArrayList(Registration) = .empty,
    records: std.ArrayList(MutationRecord) = .empty,
    max_records: usize = 1_024,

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

        if (self.doc != null and self.doc.? != doc) {
            self.disconnect();
        }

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

        // Attach to document observer registry if not already attached.
        if (self.doc == null) {
            try doc.attachObserver(self);
            self.doc = doc;
            self.max_records = doc.limits.max_mutation_records_per_observer;
        }

        // Replace existing registration for the same target, or append a new one.
        for (self.registrations.items) |*reg| {
            if (reg.target == target) {
                reg.options.deinit(self.allocator);
                reg.options = resolved;
                return;
            }
        }

        if (self.registrations.items.len >= max_targets_per_observer) {
            return error.TargetLimitExceeded;
        }
        try self.registrations.append(self.allocator, .{
            .target = target,
            .options = resolved,
        });
    }

    pub fn disconnect(self: *MutationObserver) void {
        if (self.doc) |d| {
            d.detachObserver(self);
            self.doc = null;
        }
        for (self.registrations.items) |*reg| {
            reg.deinit(self.allocator);
        }
        self.registrations.clearRetainingCapacity();
        self.clearRecords();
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

        for (self.records.items, 0..) |src, idx| {
            var dst = MutationRecord{
                .kind = src.kind,
                .target = src.target,
                .previous_sibling = src.previous_sibling,
                .next_sibling = src.next_sibling,
            };
            errdefer dst.deinit(allocator);
            if (src.added_nodes.len > 0) dst.added_nodes = try allocator.dupe(dom.NodeId, src.added_nodes);
            if (src.removed_nodes.len > 0) dst.removed_nodes = try allocator.dupe(dom.NodeId, src.removed_nodes);
            if (src.attribute_name) |a| dst.attribute_name = try allocator.dupe(u8, a);
            if (src.old_value) |v| dst.old_value = try allocator.dupe(u8, v);
            out[idx] = dst;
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
        const batch = self.records.toOwnedSlice(self.allocator) catch return false;
        defer {
            for (batch) |*r| r.deinit(self.allocator);
            self.allocator.free(batch);
        }
        self.callback(self.ctx, batch, self);
        return true;
    }

    /// Internal: evaluate whether `doc` mutation on `target` matches this observer and enqueue a record.
    pub fn maybeQueueChildList(
        self: *MutationObserver,
        doc: *const dom.Dom,
        target: dom.NodeId,
        added: []const dom.NodeId,
        removed: []const dom.NodeId,
        prev_sibling: dom.NodeId,
        next_sibling: dom.NodeId,
    ) std.mem.Allocator.Error!bool {
        if (added.len == 0 and removed.len == 0) return false;
        if (!self.matchesNode(doc, target, .childList, null).matched) return false;
        if (self.records.items.len >= self.max_records) return false;

        var rec = MutationRecord{
            .kind = .childList,
            .target = target,
            .previous_sibling = prev_sibling,
            .next_sibling = next_sibling,
        };
        errdefer rec.deinit(self.allocator);

        if (added.len > 0) rec.added_nodes = try self.allocator.dupe(dom.NodeId, added);
        if (removed.len > 0) rec.removed_nodes = try self.allocator.dupe(dom.NodeId, removed);
        try self.records.append(self.allocator, rec);
        return true;
    }

    pub fn maybeQueueAttribute(
        self: *MutationObserver,
        doc: *const dom.Dom,
        target: dom.NodeId,
        attr_name: []const u8,
        old_value: ?[]const u8,
    ) std.mem.Allocator.Error!bool {
        const m = self.matchesNode(doc, target, .attributes, attr_name);
        if (!m.matched) return false;
        if (self.records.items.len >= self.max_records) return false;

        var rec = MutationRecord{
            .kind = .attributes,
            .target = target,
        };
        errdefer rec.deinit(self.allocator);

        rec.attribute_name = try self.allocator.dupe(u8, attr_name);
        if (m.want_old_value) {
            if (old_value) |ov| {
                rec.old_value = try self.allocator.dupe(u8, ov);
            }
        }
        try self.records.append(self.allocator, rec);
        return true;
    }

    pub fn maybeQueueCharacterData(
        self: *MutationObserver,
        doc: *const dom.Dom,
        target: dom.NodeId,
        old_value: []const u8,
    ) std.mem.Allocator.Error!bool {
        const m = self.matchesNode(doc, target, .characterData, null);
        if (!m.matched) return false;
        if (self.records.items.len >= self.max_records) return false;

        var rec = MutationRecord{
            .kind = .characterData,
            .target = target,
        };
        errdefer rec.deinit(self.allocator);

        if (m.want_old_value) {
            rec.old_value = try self.allocator.dupe(u8, old_value);
        }
        try self.records.append(self.allocator, rec);
        return true;
    }

    const MatchInfo = struct {
        matched: bool = false,
        want_old_value: bool = false,
    };

    fn matchesNode(
        self: *const MutationObserver,
        doc: *const dom.Dom,
        target: dom.NodeId,
        kind: MutationType,
        attr_name: ?[]const u8,
    ) MatchInfo {
        var info = MatchInfo{};
        var cur = target;
        var steps: usize = 0;
        while (cur != dom.none and steps <= doc.limits.max_depth) : (steps += 1) {
            const is_self = (cur == target);
            for (self.registrations.items) |*reg| {
                if (reg.target != cur) continue;
                if (!is_self and !reg.options.subtree) continue;
                switch (kind) {
                    .childList => {
                        if (reg.options.child_list) info.matched = true;
                    },
                    .attributes => {
                        if (reg.options.matchesAttribute(attr_name.?)) {
                            info.matched = true;
                            if (reg.options.attribute_old_value) info.want_old_value = true;
                        }
                    },
                    .characterData => {
                        if (reg.options.character_data) {
                            info.matched = true;
                            if (reg.options.character_data_old_value) info.want_old_value = true;
                        }
                    },
                }
            }
            const n = doc.get(cur) orelse break;
            cur = n.parent;
        }
        return info;
    }
};
