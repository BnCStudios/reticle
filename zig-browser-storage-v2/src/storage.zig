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
    max_events: usize = 256,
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

    pub fn deinit(self: *StorageEvent, allocator: std.mem.Allocator) void {
        allocator.free(self.origin_key);
        if (self.key) |k| allocator.free(k);
        if (self.old_value) |o| allocator.free(o);
        if (self.new_value) |n| allocator.free(n);
    }
};

pub const StorageManager = struct {
    allocator: std.mem.Allocator,
    limits: StorageLimits,
    local_buckets: std.ArrayList(OriginBucket) = .empty,
    session_buckets: std.ArrayList(OriginBucket) = .empty,
    events: std.ArrayList(StorageEvent) = .empty,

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

    fn getOrCreateBucket(self: *StorageManager, area: StorageArea, origin_key: []const u8) StorageError!*OriginBucket {
        if (self.findBucketMut(area, origin_key)) |b| return b;
        const list = self.bucketsFor(area);
        if (list.items.len >= self.limits.max_origins) return error.QuotaExceededError;
        const key_dup = try self.allocator.dupe(u8, origin_key);
        errdefer self.allocator.free(key_dup);
        try list.append(self.allocator, .{ .origin_key = key_dup });
        return &list.items[list.items.len - 1];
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
        if (origin.is_opaque) return error.SecurityError;
        const okey = try origin.serialize(self.allocator);
        defer self.allocator.free(okey);
        try self.setItemByOriginKey(area, okey, item_key, value, true);
    }

    pub fn setItemByOriginKey(
        self: *StorageManager,
        area: StorageArea,
        origin_key: []const u8,
        item_key: []const u8,
        value: []const u8,
        emit_event: bool,
    ) StorageError!void {
        const entry_size = std.math.add(usize, item_key.len, value.len) catch return error.QuotaExceededError;
        const bucket = try self.getOrCreateBucket(area, origin_key);

        for (bucket.entries.items) |*e| {
            if (std.mem.eql(u8, e.key, item_key)) {
                if (std.mem.eql(u8, e.value, value)) return;
                const old_size = e.key.len + e.value.len;
                const new_used = (bucket.used_bytes - old_size) + entry_size;
                if (new_used > self.limits.max_bytes_per_origin) return error.QuotaExceededError;

                const new_val = try self.allocator.dupe(u8, value);
                const old_val_for_ev = e.value;
                e.value = new_val;
                bucket.used_bytes = new_used;
                defer self.allocator.free(old_val_for_ev);

                if (emit_event) {
                    try self.recordEvent(area, origin_key, item_key, old_val_for_ev, value);
                }
                return;
            }
        }

        if (bucket.entries.items.len >= self.limits.max_keys_per_origin) return error.QuotaExceededError;
        const next_used = std.math.add(usize, bucket.used_bytes, entry_size) catch return error.QuotaExceededError;
        if (next_used > self.limits.max_bytes_per_origin) return error.QuotaExceededError;

        {
            const k_dup = try self.allocator.dupe(u8, item_key);
            errdefer self.allocator.free(k_dup);
            const v_dup = try self.allocator.dupe(u8, value);
            errdefer self.allocator.free(v_dup);

            try bucket.entries.append(self.allocator, .{ .key = k_dup, .value = v_dup });
            bucket.used_bytes = next_used;
        }

        if (emit_event) {
            try self.recordEvent(area, origin_key, item_key, null, value);
        }
    }

    pub fn removeItem(self: *StorageManager, area: StorageArea, origin: *const origin_mod.Origin, item_key: []const u8) StorageError!void {
        if (origin.is_opaque) return error.SecurityError;
        const okey = try origin.serialize(self.allocator);
        defer self.allocator.free(okey);

        const bucket = self.findBucketMut(area, okey) orelse return;
        for (bucket.entries.items, 0..) |e, idx| {
            if (std.mem.eql(u8, e.key, item_key)) {
                bucket.used_bytes -= (e.key.len + e.value.len);
                var removed = bucket.entries.orderedRemove(idx);
                defer removed.deinit(self.allocator);
                try self.recordEvent(area, okey, item_key, removed.value, null);
                return;
            }
        }
    }

    pub fn clear(self: *StorageManager, area: StorageArea, origin: *const origin_mod.Origin) StorageError!void {
        if (origin.is_opaque) return error.SecurityError;
        const okey = try origin.serialize(self.allocator);
        defer self.allocator.free(okey);

        const bucket = self.findBucketMut(area, okey) orelse return;
        if (bucket.entries.items.len == 0) return;
        for (bucket.entries.items) |*e| e.deinit(self.allocator);
        bucket.entries.clearRetainingCapacity();
        bucket.used_bytes = 0;
        try self.recordEvent(area, okey, null, null, null);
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
    ) !void {
        if (self.limits.max_events == 0) return;

        const o_dup = try self.allocator.dupe(u8, origin_key);
        errdefer self.allocator.free(o_dup);
        const k_dup: ?[]u8 = if (item_key) |k| try self.allocator.dupe(u8, k) else null;
        errdefer if (k_dup) |k| self.allocator.free(k);
        const ov_dup: ?[]u8 = if (old_val) |o| try self.allocator.dupe(u8, o) else null;
        errdefer if (ov_dup) |o| self.allocator.free(o);
        const nv_dup: ?[]u8 = if (new_val) |n| try self.allocator.dupe(u8, n) else null;
        errdefer if (nv_dup) |n| self.allocator.free(n);

        if (self.events.items.len >= self.limits.max_events) {
            self.events.items[0].deinit(self.allocator);
            _ = self.events.orderedRemove(0);
        }
        try self.events.append(self.allocator, .{
            .area = area,
            .origin_key = o_dup,
            .key = k_dup,
            .old_value = ov_dup,
            .new_value = nv_dup,
        });
    }
};
