const std = @import("std");
const idb_types = @import("idb_types.zig");
const idb_key = @import("idb_key.zig");
const idb_store = @import("idb_store.zig");

const IdbLimits = idb_types.IdbLimits;
const IdbError = idb_types.IdbError;
const TransactionMode = idb_types.TransactionMode;
const CursorDirection = idb_types.CursorDirection;
const ObjectStoreOptions = idb_types.ObjectStoreOptions;
const IndexOptions = idb_types.IndexOptions;
const RecordView = idb_types.RecordView;
const IdbKey = idb_key.IdbKey;
const IdbKeyRange = idb_key.IdbKeyRange;
const extractSingleKeyFromJson = idb_key.extractSingleKeyFromJson;
const SecondaryIndex = idb_store.SecondaryIndex;
const Database = idb_store.Database;
const indexRecordInto = idb_store.indexRecordInto;

const TxState = enum {
    active,
    committed,
    aborted,
};

/// Atomic IndexedDB transaction (`readonly`, `readwrite`, `versionchange`).
/// Write transactions execute against a shadow-cloned staging database and swap into the live
/// database infallibly on `commit()`. Any error, OOM, `abort()`, or `deinit()` without `commit()`
/// rolls back atomically with zero partial mutations.
pub const IdbTransaction = struct {
    allocator: std.mem.Allocator,
    limits: IdbLimits,
    mode: TransactionMode,
    state: TxState = .active,
    allowed_stores: [][]u8,
    live_db: ?*Database,
    staging_db: ?Database,
    other_origin_bytes: usize,

    pub fn deinit(self: *IdbTransaction) void {
        for (self.allowed_stores) |s| self.allocator.free(s);
        if (self.allowed_stores.len > 0) self.allocator.free(self.allowed_stores);
        if (self.staging_db) |*st| {
            st.deinit(self.allocator);
            self.staging_db = null;
        }
        if (self.state == .active) {
            self.state = .aborted;
        }
    }

    pub fn abort(self: *IdbTransaction) void {
        if (self.state != .active) return;
        self.state = .aborted;
        if (self.staging_db) |*st| {
            st.deinit(self.allocator);
            self.staging_db = null;
        }
    }

    /// Commits the transaction atomically (infallible swap for write transactions).
    pub fn commit(self: *IdbTransaction) IdbError!void {
        if (self.state != .active) return error.TransactionInactiveError;
        if (self.mode != .readonly) {
            if (self.live_db) |target| {
                if (self.staging_db) |staged| {
                    var old = target.*;
                    target.* = staged;
                    self.staging_db = null;
                    old.deinit(self.allocator);
                }
            }
        }
        self.state = .committed;
    }

    fn ensureActive(self: *const IdbTransaction) IdbError!void {
        if (self.state != .active) return error.TransactionInactiveError;
    }

    fn ensureWritable(self: *const IdbTransaction) IdbError!void {
        try self.ensureActive();
        if (self.mode == .readonly) return error.ReadOnlyError;
    }

    fn ensureVersionChange(self: *const IdbTransaction) IdbError!void {
        try self.ensureActive();
        if (self.mode != .versionchange) return error.InvalidStateError;
    }

    fn isStoreInScope(self: *const IdbTransaction, store_name: []const u8) bool {
        if (self.mode == .versionchange) return true;
        for (self.allowed_stores) |s| {
            if (std.mem.eql(u8, s, store_name)) return true;
        }
        return false;
    }

    fn activeDbConst(self: *const IdbTransaction) *const Database {
        if (self.staging_db) |*st| return st;
        return self.live_db.?;
    }

    fn activeDbMut(self: *IdbTransaction) *Database {
        return &self.staging_db.?;
    }

    // ---- Schema Operations (versionchange only) ----

    pub fn createObjectStore(self: *IdbTransaction, name: []const u8, opts: ObjectStoreOptions) IdbError!void {
        try self.ensureVersionChange();
        if (name.len == 0) return error.DataError;
        const db = self.activeDbMut();
        if (db.findStoreConst(name) != null) return error.ConstraintError;
        if (db.stores.items.len >= self.limits.max_stores_per_db) return error.QuotaExceededError;

        const name_dup = try self.allocator.dupe(u8, name);
        errdefer self.allocator.free(name_dup);
        const kp_dup: ?[]u8 = if (opts.key_path) |kp| blk: {
            if (kp.len == 0) return error.DataError;
            break :blk try self.allocator.dupe(u8, kp);
        } else null;
        errdefer if (kp_dup) |p| self.allocator.free(p);

        try db.stores.append(self.allocator, .{
            .name = name_dup,
            .key_path = kp_dup,
            .auto_increment = opts.auto_increment,
        });
    }

    pub fn deleteObjectStore(self: *IdbTransaction, name: []const u8) IdbError!void {
        try self.ensureVersionChange();
        const db = self.activeDbMut();
        for (db.stores.items, 0..) |*s, idx| {
            if (std.mem.eql(u8, s.name, name)) {
                s.deinit(self.allocator);
                _ = db.stores.orderedRemove(idx);
                return;
            }
        }
        return error.NotFoundError;
    }

    pub fn createIndex(
        self: *IdbTransaction,
        store_name: []const u8,
        index_name: []const u8,
        key_path: []const u8,
        opts: IndexOptions,
    ) IdbError!void {
        try self.ensureVersionChange();
        if (index_name.len == 0 or key_path.len == 0) return error.DataError;
        const db = self.activeDbMut();
        const store = db.findStoreMut(store_name) orelse return error.NotFoundError;
        if (store.findIndexConst(index_name) != null) return error.ConstraintError;
        if (store.indexes.items.len >= self.limits.max_indexes_per_store) return error.QuotaExceededError;

        var idx_obj: SecondaryIndex = blk: {
            const name_dup = try self.allocator.dupe(u8, index_name);
            errdefer self.allocator.free(name_dup);
            const kp_dup = try self.allocator.dupe(u8, key_path);
            break :blk .{
                .name = name_dup,
                .key_path = kp_dup,
                .unique = opts.unique,
                .multi_entry = opts.multi_entry,
            };
        };
        errdefer idx_obj.deinit(self.allocator);

        // Backfill from existing records; fails with ConstraintError if unique invariant violated.
        for (store.records.items) |rec| {
            try indexRecordInto(self.allocator, &idx_obj, rec.value, rec.key);
        }

        try store.indexes.append(self.allocator, idx_obj);
    }

    pub fn deleteIndex(self: *IdbTransaction, store_name: []const u8, index_name: []const u8) IdbError!void {
        try self.ensureVersionChange();
        const db = self.activeDbMut();
        const store = db.findStoreMut(store_name) orelse return error.NotFoundError;
        for (store.indexes.items, 0..) |*ix, idx| {
            if (std.mem.eql(u8, ix.name, index_name)) {
                ix.deinit(self.allocator);
                _ = store.indexes.orderedRemove(idx);
                return;
            }
        }
        return error.NotFoundError;
    }

    // ---- Record CRUD Operations ----

    /// Inserts a new record; returns `error.ConstraintError` if key already exists.
    /// Returns an owned copy of the assigned primary key (caller frees via `key.deinit(allocator)`).
    pub fn add(
        self: *IdbTransaction,
        allocator: std.mem.Allocator,
        store_name: []const u8,
        value_json: []const u8,
        explicit_key: ?IdbKey,
    ) IdbError!IdbKey {
        return self.putInternal(allocator, store_name, value_json, explicit_key, true);
    }

    /// Inserts or replaces a record by primary key.
    /// Returns an owned copy of the assigned primary key (caller frees via `key.deinit(allocator)`).
    pub fn put(
        self: *IdbTransaction,
        allocator: std.mem.Allocator,
        store_name: []const u8,
        value_json: []const u8,
        explicit_key: ?IdbKey,
    ) IdbError!IdbKey {
        return self.putInternal(allocator, store_name, value_json, explicit_key, false);
    }

    fn putInternal(
        self: *IdbTransaction,
        out_allocator: std.mem.Allocator,
        store_name: []const u8,
        value_json: []const u8,
        explicit_key: ?IdbKey,
        no_overwrite: bool,
    ) IdbError!IdbKey {
        try self.ensureWritable();
        if (!self.isStoreInScope(store_name)) return error.NotFoundError;
        const db = self.activeDbMut();
        const store = db.findStoreMut(store_name) orelse return error.NotFoundError;

        // Per W3C IDB spec: out-of-line explicit key is forbidden if store has keyPath.
        if (store.key_path != null and explicit_key != null) return error.DataError;

        var resolved_key: IdbKey = undefined;
        var generated_auto = false;
        if (explicit_key) |ek| {
            try ek.validate();
            resolved_key = try ek.clone(self.allocator);
        } else if (store.key_path) |kp| {
            if (try extractSingleKeyFromJson(self.allocator, value_json, kp)) |k| {
                resolved_key = k;
            } else if (store.auto_increment) {
                resolved_key = .{ .number = @floatFromInt(store.next_auto_key) };
                generated_auto = true;
            } else {
                return error.DataError;
            }
        } else if (store.auto_increment) {
            resolved_key = .{ .number = @floatFromInt(store.next_auto_key) };
            generated_auto = true;
        } else {
            return error.DataError;
        }
        errdefer resolved_key.deinit(self.allocator);

        const existing_idx = store.findRecordIdx(resolved_key);
        if (no_overwrite and existing_idx != null) return error.ConstraintError;

        if (existing_idx == null and store.records.items.len >= self.limits.max_records_per_store) {
            return error.QuotaExceededError;
        }

        const new_rec_bytes = std.math.add(usize, resolved_key.byteSize(), value_json.len) catch return error.QuotaExceededError;
        const old_rec_bytes: usize = if (existing_idx) |idx| store.records.items[idx].byte_size else 0;
        const db_bytes_after = std.math.add(usize, db.usedBytes() - old_rec_bytes, new_rec_bytes) catch return error.QuotaExceededError;
        const origin_bytes_after = std.math.add(usize, self.other_origin_bytes, db_bytes_after) catch return error.QuotaExceededError;
        if (origin_bytes_after > self.limits.max_bytes_per_origin) return error.QuotaExceededError;

        // Validate all secondary index constraints BEFORE mutating the store (clone-and-swap per index).
        var updated_indexes: std.ArrayList(SecondaryIndex) = .empty;
        errdefer {
            for (updated_indexes.items) |*ix| ix.deinit(self.allocator);
            updated_indexes.deinit(self.allocator);
        }
        try updated_indexes.ensureTotalCapacity(self.allocator, store.indexes.items.len);
        for (store.indexes.items) |*ix| {
            var ix_copy = try ix.clone(self.allocator);
            errdefer ix_copy.deinit(self.allocator);
            if (existing_idx != null) {
                ix_copy.removePrimaryKey(self.allocator, resolved_key);
            }
            try indexRecordInto(self.allocator, &ix_copy, value_json, resolved_key);
            updated_indexes.appendAssumeCapacity(ix_copy);
        }

        const val_dup = try self.allocator.dupe(u8, value_json);
        errdefer self.allocator.free(val_dup);

        // Allocate return key copy before mutating store so OOM cannot leave partial state.
        var ret_key = try resolved_key.clone(out_allocator);
        errdefer ret_key.deinit(out_allocator);

        if (existing_idx == null) {
            try store.records.ensureUnusedCapacity(self.allocator, 1);
        }

        // Infallible commit into staging store.
        if (generated_auto) {
            store.next_auto_key +|= 1;
        } else if (store.auto_increment) {
            switch (resolved_key) {
                .number => |n| {
                    if (n >= 1.0 and std.math.isFinite(n)) {
                        const floored = @floor(n);
                        if (floored < 18446744073709551615.0) {
                            const as_u64: u64 = @intFromFloat(floored);
                            if (as_u64 >= store.next_auto_key) {
                                store.next_auto_key = as_u64 +| 1;
                            }
                        }
                    }
                },
                else => {},
            }
        }

        if (existing_idx) |idx| {
            store.used_bytes -= store.records.items[idx].byte_size;
            store.records.items[idx].deinit(self.allocator);
            store.records.items[idx] = .{
                .key = resolved_key,
                .value = val_dup,
                .byte_size = new_rec_bytes,
            };
            store.used_bytes += new_rec_bytes;
        } else {
            // Keep records sorted in ascending primary key order.
            var insert_pos: usize = store.records.items.len;
            for (store.records.items, 0..) |r, idx| {
                if (IdbKey.compare(resolved_key, r.key) == .lt) {
                    insert_pos = idx;
                    break;
                }
            }
            store.records.insertAssumeCapacity(insert_pos, .{
                .key = resolved_key,
                .value = val_dup,
                .byte_size = new_rec_bytes,
            });
            store.used_bytes += new_rec_bytes;
        }

        // Swap validated secondary indexes in.
        for (store.indexes.items) |*old_ix| old_ix.deinit(self.allocator);
        store.indexes.deinit(self.allocator);
        store.indexes = updated_indexes;

        return ret_key;
    }

    pub fn get(
        self: *const IdbTransaction,
        allocator: std.mem.Allocator,
        store_name: []const u8,
        range: IdbKeyRange,
    ) IdbError!?[]u8 {
        try self.ensureActive();
        if (!self.isStoreInScope(store_name)) return error.NotFoundError;
        const store = self.activeDbConst().findStoreConst(store_name) orelse return error.NotFoundError;
        for (store.records.items) |r| {
            if (range.includes(r.key)) {
                return try allocator.dupe(u8, r.value);
            }
        }
        return null;
    }

    pub fn getByKey(
        self: *const IdbTransaction,
        allocator: std.mem.Allocator,
        store_name: []const u8,
        key: IdbKey,
    ) IdbError!?[]u8 {
        return self.get(allocator, store_name, try IdbKeyRange.only(key));
    }

    pub fn getAll(
        self: *const IdbTransaction,
        allocator: std.mem.Allocator,
        store_name: []const u8,
        range_opt: ?IdbKeyRange,
        limit: ?usize,
    ) IdbError![]RecordView {
        try self.ensureActive();
        if (!self.isStoreInScope(store_name)) return error.NotFoundError;
        const store = self.activeDbConst().findStoreConst(store_name) orelse return error.NotFoundError;

        var out: std.ArrayList(RecordView) = .empty;
        errdefer {
            for (out.items) |*r| r.deinit(allocator);
            out.deinit(allocator);
        }

        for (store.records.items) |r| {
            if (range_opt) |rng| {
                if (!rng.includes(r.key)) continue;
            }
            if (limit) |lim| {
                if (out.items.len >= lim) break;
            }
            var k = try r.key.clone(allocator);
            errdefer k.deinit(allocator);
            const v = try allocator.dupe(u8, r.value);
            errdefer allocator.free(v);
            try out.append(allocator, .{ .key = k, .value = v });
        }
        return out.toOwnedSlice(allocator);
    }

    pub fn getAllKeys(
        self: *const IdbTransaction,
        allocator: std.mem.Allocator,
        store_name: []const u8,
        range_opt: ?IdbKeyRange,
        limit: ?usize,
    ) IdbError![]IdbKey {
        try self.ensureActive();
        if (!self.isStoreInScope(store_name)) return error.NotFoundError;
        const store = self.activeDbConst().findStoreConst(store_name) orelse return error.NotFoundError;

        var out: std.ArrayList(IdbKey) = .empty;
        errdefer {
            for (out.items) |*k| k.deinit(allocator);
            out.deinit(allocator);
        }

        for (store.records.items) |r| {
            if (range_opt) |rng| {
                if (!rng.includes(r.key)) continue;
            }
            if (limit) |lim| {
                if (out.items.len >= lim) break;
            }
            var k = try r.key.clone(allocator);
            errdefer k.deinit(allocator);
            try out.append(allocator, k);
        }
        return out.toOwnedSlice(allocator);
    }

    pub fn count(
        self: *const IdbTransaction,
        store_name: []const u8,
        range_opt: ?IdbKeyRange,
    ) IdbError!usize {
        try self.ensureActive();
        if (!self.isStoreInScope(store_name)) return error.NotFoundError;
        const store = self.activeDbConst().findStoreConst(store_name) orelse return error.NotFoundError;
        if (range_opt == null) return store.records.items.len;
        const rng = range_opt.?;
        var n: usize = 0;
        for (store.records.items) |r| {
            if (rng.includes(r.key)) n += 1;
        }
        return n;
    }

    pub fn deleteRange(self: *IdbTransaction, store_name: []const u8, range: IdbKeyRange) IdbError!usize {
        try self.ensureWritable();
        if (!self.isStoreInScope(store_name)) return error.NotFoundError;
        const store = self.activeDbMut().findStoreMut(store_name) orelse return error.NotFoundError;

        var removed: usize = 0;
        var i: usize = 0;
        while (i < store.records.items.len) {
            if (range.includes(store.records.items[i].key)) {
                for (store.indexes.items) |*ix| {
                    ix.removePrimaryKey(self.allocator, store.records.items[i].key);
                }
                store.used_bytes -= store.records.items[i].byte_size;
                store.records.items[i].deinit(self.allocator);
                _ = store.records.orderedRemove(i);
                removed += 1;
            } else {
                i += 1;
            }
        }
        return removed;
    }

    pub fn deleteKey(self: *IdbTransaction, store_name: []const u8, key: IdbKey) IdbError!bool {
        const n = try self.deleteRange(store_name, try IdbKeyRange.only(key));
        return n > 0;
    }

    pub fn clear(self: *IdbTransaction, store_name: []const u8) IdbError!void {
        try self.ensureWritable();
        if (!self.isStoreInScope(store_name)) return error.NotFoundError;
        const store = self.activeDbMut().findStoreMut(store_name) orelse return error.NotFoundError;
        for (store.records.items) |*r| r.deinit(self.allocator);
        store.records.clearRetainingCapacity();
        for (store.indexes.items) |*ix| {
            for (ix.entries.items) |*e| e.deinit(self.allocator);
            ix.entries.clearRetainingCapacity();
        }
        store.used_bytes = 0;
    }

    /// Deterministic cursor materialization over an object store in `direction`.
    pub fn openCursor(
        self: *const IdbTransaction,
        allocator: std.mem.Allocator,
        store_name: []const u8,
        range_opt: ?IdbKeyRange,
        direction: CursorDirection,
    ) IdbError![]RecordView {
        try self.ensureActive();
        if (!self.isStoreInScope(store_name)) return error.NotFoundError;
        const store = self.activeDbConst().findStoreConst(store_name) orelse return error.NotFoundError;

        var out: std.ArrayList(RecordView) = .empty;
        errdefer {
            for (out.items) |*r| r.deinit(allocator);
            out.deinit(allocator);
        }

        const reverse = (direction == .prev or direction == .prevunique);
        if (!reverse) {
            for (store.records.items) |r| {
                if (range_opt) |rng| {
                    if (!rng.includes(r.key)) continue;
                }
                var k = try r.key.clone(allocator);
                errdefer k.deinit(allocator);
                const v = try allocator.dupe(u8, r.value);
                errdefer allocator.free(v);
                try out.append(allocator, .{ .key = k, .value = v });
            }
        } else {
            var i = store.records.items.len;
            while (i > 0) {
                i -= 1;
                const r = store.records.items[i];
                if (range_opt) |rng| {
                    if (!rng.includes(r.key)) continue;
                }
                var k = try r.key.clone(allocator);
                errdefer k.deinit(allocator);
                const v = try allocator.dupe(u8, r.value);
                errdefer allocator.free(v);
                try out.append(allocator, .{ .key = k, .value = v });
            }
        }
        return out.toOwnedSlice(allocator);
    }

    // ---- Secondary Index Queries ----

    pub fn indexGet(
        self: *const IdbTransaction,
        allocator: std.mem.Allocator,
        store_name: []const u8,
        index_name: []const u8,
        range: IdbKeyRange,
    ) IdbError!?[]u8 {
        try self.ensureActive();
        if (!self.isStoreInScope(store_name)) return error.NotFoundError;
        const store = self.activeDbConst().findStoreConst(store_name) orelse return error.NotFoundError;
        const ix = store.findIndexConst(index_name) orelse return error.NotFoundError;

        for (ix.entries.items) |e| {
            if (range.includes(e.index_key)) {
                if (store.findRecordIdx(e.primary_key)) |ridx| {
                    return try allocator.dupe(u8, store.records.items[ridx].value);
                }
            }
        }
        return null;
    }

    pub fn indexGetAll(
        self: *const IdbTransaction,
        allocator: std.mem.Allocator,
        store_name: []const u8,
        index_name: []const u8,
        range_opt: ?IdbKeyRange,
        limit: ?usize,
    ) IdbError![]RecordView {
        try self.ensureActive();
        if (!self.isStoreInScope(store_name)) return error.NotFoundError;
        const store = self.activeDbConst().findStoreConst(store_name) orelse return error.NotFoundError;
        const ix = store.findIndexConst(index_name) orelse return error.NotFoundError;

        var out: std.ArrayList(RecordView) = .empty;
        errdefer {
            for (out.items) |*r| r.deinit(allocator);
            out.deinit(allocator);
        }

        for (ix.entries.items) |e| {
            if (range_opt) |rng| {
                if (!rng.includes(e.index_key)) continue;
            }
            if (limit) |lim| {
                if (out.items.len >= lim) break;
            }
            if (store.findRecordIdx(e.primary_key)) |ridx| {
                var k = try e.primary_key.clone(allocator);
                errdefer k.deinit(allocator);
                const v = try allocator.dupe(u8, store.records.items[ridx].value);
                errdefer allocator.free(v);
                try out.append(allocator, .{ .key = k, .value = v });
            }
        }
        return out.toOwnedSlice(allocator);
    }

    pub fn indexCount(
        self: *const IdbTransaction,
        store_name: []const u8,
        index_name: []const u8,
        range_opt: ?IdbKeyRange,
    ) IdbError!usize {
        try self.ensureActive();
        if (!self.isStoreInScope(store_name)) return error.NotFoundError;
        const store = self.activeDbConst().findStoreConst(store_name) orelse return error.NotFoundError;
        const ix = store.findIndexConst(index_name) orelse return error.NotFoundError;

        if (range_opt == null) return ix.entries.items.len;
        const rng = range_opt.?;
        var n: usize = 0;
        for (ix.entries.items) |e| {
            if (rng.includes(e.index_key)) n += 1;
        }
        return n;
    }
};
