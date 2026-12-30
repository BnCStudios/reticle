const std = @import("std");
const origin_mod = @import("origin.zig");

pub const default_quota_bytes: usize = 5 * 1024 * 1024;

pub const StorageArea = enum(u8) {
    local = 0,
    session = 1,
};

pub const StorageLimits = struct {
    max_bytes_per_origin: usize = default_quota_bytes,
    max_origins: usize = 256,
    max_keys_per_origin: usize = 10_000,
    /// Optional diagnostic history, independent of subscriber delivery.
    max_events: usize = 0,
    max_subscribers: usize = 64,
    max_events_per_subscriber: usize = 128,
};

pub const StorageError = error{
    SecurityError,
    QuotaExceededError,
    OutOfMemory,
};

pub const StorageEntry = struct {
    key: []u8,
    value: []u8,

    pub fn deinit(self: *StorageEntry, allocator: std.mem.Allocator) void {
        allocator.free(self.key);
        allocator.free(self.value);
    }
};

pub const OriginBucket = struct {
    origin_key: []u8,
    entries: std.ArrayList(StorageEntry) = .empty,
    used_bytes: usize = 0,

    pub fn deinit(self: *OriginBucket, allocator: std.mem.Allocator) void {
        for (self.entries.items) |*e| e.deinit(allocator);
        self.entries.deinit(allocator);
        allocator.free(self.origin_key);
    }
};

pub const StorageEvent = struct {
    area: StorageArea,
    origin_key: []u8,
    key: ?[]u8,
    old_value: ?[]u8,
    new_value: ?[]u8,
    url: ?[]u8 = null,
    source_context_id: u64 = 0,

    pub fn deinit(self: *StorageEvent, allocator: std.mem.Allocator) void {
        allocator.free(self.origin_key);
        if (self.key) |k| allocator.free(k);
        if (self.old_value) |o| allocator.free(o);
        if (self.new_value) |n| allocator.free(n);
        if (self.url) |u| allocator.free(u);
    }

    pub fn clone(self: *const StorageEvent, allocator: std.mem.Allocator) std.mem.Allocator.Error!StorageEvent {
        const o_dup = try allocator.dupe(u8, self.origin_key);
        errdefer allocator.free(o_dup);
        const k_dup: ?[]u8 = if (self.key) |k| try allocator.dupe(u8, k) else null;
        errdefer if (k_dup) |k| allocator.free(k);
        const ov_dup: ?[]u8 = if (self.old_value) |o| try allocator.dupe(u8, o) else null;
        errdefer if (ov_dup) |o| allocator.free(o);
        const nv_dup: ?[]u8 = if (self.new_value) |n| try allocator.dupe(u8, n) else null;
        errdefer if (nv_dup) |n| allocator.free(n);
        const u_dup: ?[]u8 = if (self.url) |u| try allocator.dupe(u8, u) else null;
        return .{
            .area = self.area,
            .origin_key = o_dup,
            .key = k_dup,
            .old_value = ov_dup,
            .new_value = nv_dup,
            .url = u_dup,
            .source_context_id = self.source_context_id,
        };
    }
};

const ContextSubscription = struct {
    context_id: u64,
    area: StorageArea,
    origin_key: []u8,
    queue: std.ArrayList(StorageEvent) = .empty,

    fn deinit(self: *ContextSubscription, allocator: std.mem.Allocator) void {
        allocator.free(self.origin_key);
        for (self.queue.items) |*ev| ev.deinit(allocator);
        self.queue.deinit(allocator);
    }
};

pub const StorageManager = struct {
    /// Local storage belongs to the browser context, session storage to the page.
    pub const StorageAreaResolver = struct {
        page: *StorageManager,
        context: ?*StorageManager,

        pub fn resolve(self: StorageAreaResolver, area: StorageArea) *StorageManager {
            return switch (area) {
                .local => self.context orelse self.page,
                .session => self.page,
            };
        }
    };

    allocator: std.mem.Allocator,
    limits: StorageLimits,
    local_buckets: std.ArrayList(OriginBucket) = .empty,
    session_buckets: std.ArrayList(OriginBucket) = .empty,
    events: std.ArrayList(StorageEvent) = .empty,
    subscribers: std.ArrayList(ContextSubscription) = .empty,

    pub fn init(allocator: std.mem.Allocator, limits: StorageLimits) StorageManager {
        return .{
            .allocator = allocator,
            .limits = limits,
        };
    }

    pub fn deinit(self: *StorageManager) void {
        for (self.local_buckets.items) |*b| b.deinit(self.allocator);
        self.local_buckets.deinit(self.allocator);
        for (self.session_buckets.items) |*b| b.deinit(self.allocator);
        self.session_buckets.deinit(self.allocator);
        for (self.events.items) |*e| e.deinit(self.allocator);
        self.events.deinit(self.allocator);
        for (self.subscribers.items) |*s| s.deinit(self.allocator);
        self.subscribers.deinit(self.allocator);
    }

    fn bucketsFor(self: *StorageManager, area: StorageArea) *std.ArrayList(OriginBucket) {
        return switch (area) {
            .local => &self.local_buckets,
            .session => &self.session_buckets,
        };
    }

    fn bucketsForConst(self: *const StorageManager, area: StorageArea) []const OriginBucket {
        return switch (area) {
            .local => self.local_buckets.items,
            .session => self.session_buckets.items,
        };
    }

    fn findBucketConst(self: *const StorageManager, area: StorageArea, origin_key: []const u8) ?*const OriginBucket {
        for (self.bucketsForConst(area)) |*b| {
            if (std.mem.eql(u8, b.origin_key, origin_key)) return b;
        }
        return null;
    }

    fn findBucketMut(self: *StorageManager, area: StorageArea, origin_key: []const u8) ?*OriginBucket {
        for (self.bucketsFor(area).items) |*b| {
            if (std.mem.eql(u8, b.origin_key, origin_key)) return b;
        }
        return null;
    }

    /// Registers a browsing context to receive cross-context `StorageEvent` notifications
    /// for mutations to `(area, origin)` originating from *other* context IDs.
    pub fn subscribeContext(
        self: *StorageManager,
        context_id: u64,
        area: StorageArea,
        origin: *const origin_mod.Origin,
    ) StorageError!void {
        if (origin.is_opaque) return error.SecurityError;
        const okey = try origin.serialize(self.allocator);
        errdefer self.allocator.free(okey);

        for (self.subscribers.items) |*sub| {
            if (sub.context_id == context_id and sub.area == area and std.mem.eql(u8, sub.origin_key, okey)) {
                self.allocator.free(okey);
                return;
            }
        }
        if (self.subscribers.items.len >= self.limits.max_subscribers) {
            return error.QuotaExceededError;
        }
        try self.subscribers.append(self.allocator, .{
            .context_id = context_id,
            .area = area,
            .origin_key = okey,
        });
    }

    /// Unregisters all subscriptions belonging to `context_id`.
    pub fn unsubscribeContext(self: *StorageManager, context_id: u64) void {
        var i: usize = 0;
        while (i < self.subscribers.items.len) {
            if (self.subscribers.items[i].context_id == context_id) {
                self.subscribers.items[i].deinit(self.allocator);
                _ = self.subscribers.orderedRemove(i);
            } else {
                i += 1;
            }
        }
    }

    pub fn pendingEventsForContext(self: *const StorageManager, context_id: u64) usize {
        var total: usize = 0;
        for (self.subscribers.items) |sub| {
            if (sub.context_id == context_id) total += sub.queue.items.len;
        }
        return total;
    }

    pub fn popEventForContext(self: *StorageManager, context_id: u64) ?StorageEvent {
        for (self.subscribers.items) |*sub| {
            if (sub.context_id == context_id and sub.queue.items.len > 0) {
                return sub.queue.orderedRemove(0);
            }
        }
        return null;
    }

    pub fn getItem(self: *const StorageManager, area: StorageArea, origin: *const origin_mod.Origin, item_key: []const u8) StorageError!?[]const u8 {
        if (origin.is_opaque) return error.SecurityError;
        const okey = try origin.serialize(self.allocator);
        defer self.allocator.free(okey);
        const bucket = self.findBucketConst(area, okey) orelse return null;
        for (bucket.entries.items) |e| {
            if (std.mem.eql(u8, e.key, item_key)) return e.value;
        }
        return null;
    }

    pub fn setItem(
        self: *StorageManager,
        area: StorageArea,
        origin: *const origin_mod.Origin,
        item_key: []const u8,
        value: []const u8,
    ) StorageError!void {
        return self.setItemInContext(area, origin, item_key, value, 0, null);
    }

    pub fn setItemInContext(
        self: *StorageManager,
        area: StorageArea,
        origin: *const origin_mod.Origin,
        item_key: []const u8,
        value: []const u8,
        source_context_id: u64,
        source_url: ?[]const u8,
    ) StorageError!void {
        if (origin.is_opaque) return error.SecurityError;
        const okey = try origin.serialize(self.allocator);
        defer self.allocator.free(okey);
        try self.setItemByOriginKeyWithContext(area, okey, item_key, value, true, source_context_id, source_url);
    }

    pub fn setItemByOriginKey(
        self: *StorageManager,
        area: StorageArea,
        origin_key: []const u8,
        item_key: []const u8,
        value: []const u8,
        emit_event: bool,
    ) StorageError!void {
        return self.setItemByOriginKeyWithContext(area, origin_key, item_key, value, emit_event, 0, null);
    }

    fn setItemByOriginKeyWithContext(
        self: *StorageManager,
        area: StorageArea,
        origin_key: []const u8,
        item_key: []const u8,
        value: []const u8,
        emit_event: bool,
        source_context_id: u64,
        source_url: ?[]const u8,
    ) StorageError!void {
        const entry_size = std.math.add(usize, item_key.len, value.len) catch return error.QuotaExceededError;

        // Check existing bucket first so we never allocate a zombie empty bucket on QuotaExceededError.
        if (self.findBucketMut(area, origin_key)) |bucket| {
            for (bucket.entries.items) |*e| {
                if (std.mem.eql(u8, e.key, item_key)) {
                    if (std.mem.eql(u8, e.value, value)) return;
                    const old_size = e.key.len + e.value.len;
                    const new_used = std.math.add(usize, bucket.used_bytes - old_size, entry_size) catch return error.QuotaExceededError;
                    if (new_used > self.limits.max_bytes_per_origin) return error.QuotaExceededError;

                    const new_val = try self.allocator.dupe(u8, value);
                    errdefer self.allocator.free(new_val);

                    if (emit_event) {
                        try self.recordEvent(area, origin_key, item_key, e.value, value, source_context_id, source_url);
                    }
                    const old_val = e.value;
                    e.value = new_val;
                    bucket.used_bytes = new_used;
                    self.allocator.free(old_val);
                    return;
                }
            }

            if (bucket.entries.items.len >= self.limits.max_keys_per_origin) return error.QuotaExceededError;
            const next_used = std.math.add(usize, bucket.used_bytes, entry_size) catch return error.QuotaExceededError;
            if (next_used > self.limits.max_bytes_per_origin) return error.QuotaExceededError;

            const k_dup = try self.allocator.dupe(u8, item_key);
            errdefer self.allocator.free(k_dup);
            const v_dup = try self.allocator.dupe(u8, value);
            errdefer self.allocator.free(v_dup);
            try bucket.entries.ensureUnusedCapacity(self.allocator, 1);

            if (emit_event) {
                try self.recordEvent(area, origin_key, item_key, null, value, source_context_id, source_url);
            }
            bucket.entries.appendAssumeCapacity(.{ .key = k_dup, .value = v_dup });
            bucket.used_bytes = next_used;
            return;
        }

        // Brand-new bucket: validate all limits before mutating.
        const list = self.bucketsFor(area);
        if (list.items.len >= self.limits.max_origins) return error.QuotaExceededError;
        if (self.limits.max_keys_per_origin == 0) return error.QuotaExceededError;
        if (entry_size > self.limits.max_bytes_per_origin) return error.QuotaExceededError;

        const okey_dup = try self.allocator.dupe(u8, origin_key);
        errdefer self.allocator.free(okey_dup);
        const k_dup = try self.allocator.dupe(u8, item_key);
        errdefer self.allocator.free(k_dup);
        const v_dup = try self.allocator.dupe(u8, value);
        errdefer self.allocator.free(v_dup);

        var entries: std.ArrayList(StorageEntry) = .empty;
        errdefer entries.deinit(self.allocator);
        try entries.ensureUnusedCapacity(self.allocator, 1);
        try list.ensureUnusedCapacity(self.allocator, 1);

        if (emit_event) {
            try self.recordEvent(area, origin_key, item_key, null, value, source_context_id, source_url);
        }

        entries.appendAssumeCapacity(.{ .key = k_dup, .value = v_dup });
        list.appendAssumeCapacity(.{
            .origin_key = okey_dup,
            .entries = entries,
            .used_bytes = entry_size,
        });
    }

    pub fn removeItem(self: *StorageManager, area: StorageArea, origin: *const origin_mod.Origin, item_key: []const u8) StorageError!void {
        return self.removeItemInContext(area, origin, item_key, 0, null);
    }

    pub fn removeItemInContext(
        self: *StorageManager,
        area: StorageArea,
        origin: *const origin_mod.Origin,
        item_key: []const u8,
        source_context_id: u64,
        source_url: ?[]const u8,
    ) StorageError!void {
        if (origin.is_opaque) return error.SecurityError;
        const okey = try origin.serialize(self.allocator);
        defer self.allocator.free(okey);

        const bucket = self.findBucketMut(area, okey) orelse return;
        for (bucket.entries.items, 0..) |e, idx| {
            if (std.mem.eql(u8, e.key, item_key)) {
                try self.recordEvent(area, okey, item_key, e.value, null, source_context_id, source_url);
                bucket.used_bytes -= (e.key.len + e.value.len);
                var removed = bucket.entries.orderedRemove(idx);
                removed.deinit(self.allocator);
                return;
            }
        }
    }

    pub fn clear(self: *StorageManager, area: StorageArea, origin: *const origin_mod.Origin) StorageError!void {
        return self.clearInContext(area, origin, 0, null);
    }

    pub fn clearInContext(
        self: *StorageManager,
        area: StorageArea,
        origin: *const origin_mod.Origin,
        source_context_id: u64,
        source_url: ?[]const u8,
    ) StorageError!void {
        if (origin.is_opaque) return error.SecurityError;
        const okey = try origin.serialize(self.allocator);
        defer self.allocator.free(okey);

        const bucket = self.findBucketMut(area, okey) orelse return;
        if (bucket.entries.items.len == 0) return;
        try self.recordEvent(area, okey, null, null, null, source_context_id, source_url);
        for (bucket.entries.items) |*e| e.deinit(self.allocator);
        bucket.entries.clearRetainingCapacity();
        bucket.used_bytes = 0;
    }

    /// Removes both `localStorage` and `sessionStorage` data for `origin`.
    pub fn clearOrigin(self: *StorageManager, origin: *const origin_mod.Origin) StorageError!void {
        try self.clear(.local, origin);
        try self.clear(.session, origin);
    }

    pub fn key(self: *const StorageManager, area: StorageArea, origin: *const origin_mod.Origin, index: usize) StorageError!?[]const u8 {
        if (origin.is_opaque) return error.SecurityError;
        const okey = try origin.serialize(self.allocator);
        defer self.allocator.free(okey);
        const bucket = self.findBucketConst(area, okey) orelse return null;
        if (index >= bucket.entries.items.len) return null;
        return bucket.entries.items[index].key;
    }

    pub fn length(self: *const StorageManager, area: StorageArea, origin: *const origin_mod.Origin) StorageError!usize {
        if (origin.is_opaque) return error.SecurityError;
        const okey = try origin.serialize(self.allocator);
        defer self.allocator.free(okey);
        const bucket = self.findBucketConst(area, okey) orelse return 0;
        return bucket.entries.items.len;
    }

    pub fn usedBytes(self: *const StorageManager, area: StorageArea, origin: *const origin_mod.Origin) StorageError!usize {
        if (origin.is_opaque) return error.SecurityError;
        const okey = try origin.serialize(self.allocator);
        defer self.allocator.free(okey);
        const bucket = self.findBucketConst(area, okey) orelse return 0;
        return bucket.used_bytes;
    }

    pub fn remainingBytes(self: *const StorageManager, area: StorageArea, origin: *const origin_mod.Origin) StorageError!usize {
        const used = try self.usedBytes(area, origin);
        return self.limits.max_bytes_per_origin -| used;
    }

    pub fn eventCount(self: *const StorageManager) usize {
        return self.events.items.len;
    }

    pub fn popEvent(self: *StorageManager) ?StorageEvent {
        if (self.events.items.len == 0) return null;
        return self.events.orderedRemove(0);
    }

    fn recordEvent(
        self: *StorageManager,
        area: StorageArea,
        origin_key: []const u8,
        item_key: ?[]const u8,
        old_val: ?[]const u8,
        new_val: ?[]const u8,
        source_context_id: u64,
        source_url: ?[]const u8,
    ) std.mem.Allocator.Error!void {
        // Prepare base event template on stack for cloning into global log and cross-context queues.
        var base_ev: ?StorageEvent = null;
        errdefer if (base_ev) |*e| e.deinit(self.allocator);

        if (self.limits.max_events > 0) {
            base_ev = try allocEvent(self.allocator, area, origin_key, item_key, old_val, new_val, source_context_id, source_url);
            try self.events.ensureUnusedCapacity(self.allocator, 1);
        }

        // Pre-allocate clones for all eligible cross-context subscribers (same area + origin,
        // different source_context_id) so partial OOM never leaves half-delivered notifications.
        var sub_indices: std.ArrayList(usize) = .empty;
        defer sub_indices.deinit(self.allocator);
        var sub_clones: std.ArrayList(StorageEvent) = .empty;
        defer {
            for (sub_clones.items) |*ev| ev.deinit(self.allocator);
            sub_clones.deinit(self.allocator);
        }

        if (self.limits.max_events_per_subscriber > 0) {
            for (self.subscribers.items, 0..) |*sub, idx| {
                if (sub.area != area) continue;
                if (!std.mem.eql(u8, sub.origin_key, origin_key)) continue;
                if (source_context_id != 0 and sub.context_id == source_context_id) continue;

                try sub.queue.ensureUnusedCapacity(self.allocator, 1);
                const ev_copy = if (base_ev) |*b|
                    try b.clone(self.allocator)
                else
                    try allocEvent(self.allocator, area, origin_key, item_key, old_val, new_val, source_context_id, source_url);
                errdefer {
                    var tmp = ev_copy;
                    tmp.deinit(self.allocator);
                }
                try sub_indices.append(self.allocator, idx);
                try sub_clones.append(self.allocator, ev_copy);
            }
        }

        // Infallible commit phase.
        if (base_ev) |ev| {
            base_ev = null;
            if (self.events.items.len >= self.limits.max_events) {
                self.events.items[0].deinit(self.allocator);
                _ = self.events.orderedRemove(0);
            }
            self.events.appendAssumeCapacity(ev);
        }

        for (sub_indices.items, sub_clones.items) |sub_idx, ev| {
            var sub = &self.subscribers.items[sub_idx];
            if (sub.queue.items.len >= self.limits.max_events_per_subscriber) {
                sub.queue.items[0].deinit(self.allocator);
                _ = sub.queue.orderedRemove(0);
            }
            sub.queue.appendAssumeCapacity(ev);
        }
        // Ownership transferred to subscriber queues; clear without deinit.
        sub_clones.items.len = 0;
    }
};

fn allocEvent(
    allocator: std.mem.Allocator,
    area: StorageArea,
    origin_key: []const u8,
    item_key: ?[]const u8,
    old_val: ?[]const u8,
    new_val: ?[]const u8,
    source_context_id: u64,
    source_url: ?[]const u8,
) std.mem.Allocator.Error!StorageEvent {
    const o_dup = try allocator.dupe(u8, origin_key);
    errdefer allocator.free(o_dup);
    const k_dup: ?[]u8 = if (item_key) |k| try allocator.dupe(u8, k) else null;
    errdefer if (k_dup) |k| allocator.free(k);
    const ov_dup: ?[]u8 = if (old_val) |o| try allocator.dupe(u8, o) else null;
    errdefer if (ov_dup) |o| allocator.free(o);
    const nv_dup: ?[]u8 = if (new_val) |n| try allocator.dupe(u8, n) else null;
    errdefer if (nv_dup) |n| allocator.free(n);
    const u_dup: ?[]u8 = if (source_url) |u| try allocator.dupe(u8, u) else null;
    return .{
        .area = area,
        .origin_key = o_dup,
        .key = k_dup,
        .old_value = ov_dup,
        .new_value = nv_dup,
        .url = u_dup,
        .source_context_id = source_context_id,
    };
}
