const std = @import("std");
const idb_types = @import("idb_types.zig");
const idb_key = @import("idb_key.zig");
const idb_store = @import("idb_store.zig");
const IdbFactory = @import("indexeddb.zig").IdbFactory;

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
const ObjectStore = idb_store.ObjectStore;
const indexRecordInto = idb_store.indexRecordInto;

const TxState = enum {
    active,
    committed,
    aborted,
};

/// Numbers of a key generator end here, where they stop being exact.
const max_generated_key: u64 = 1 << 53;

/// Atomic IndexedDB transaction (`readonly`, `readwrite`, `versionchange`).
///
/// It holds the id of its database and looks that up each time. Writes go to copies of the stores
/// that it changes, which take the place of the originals on `commit()`. No other transaction sees
/// or changes these stores until then, see `Schedule`. Any error, `abort()`, or `deinit()` without
/// `commit()` leaves the database as it was.
pub const IdbTransaction = struct {
    factory: *IdbFactory,
    id: u64,
    database: u64,
    /// That of the database when the transaction was created; 0 for a new database.
    old_version: u64,
    mode: TransactionMode,
    state: TxState = .active,
    allowed_stores: [][]u8,
    /// Of a version change: the database that it makes.
    staged_db: ?Database = null,
    /// Of a readwrite transaction: the stores that it has changed.
    staged_stores: std.ArrayList(ObjectStore) = .empty,

    pub fn deinit(self: *IdbTransaction) void {
        self.abort();
        const allocator = self.factory.allocator;
        for (self.allowed_stores) |s| allocator.free(s);
        allocator.free(self.allowed_stores);
        self.allowed_stores = &.{};
    }

    pub fn abort(self: *IdbTransaction) void {
        if (self.state == .active) self.finish(.aborted);
    }

    /// Makes all changes visible at once. If that fails the transaction is aborted, except for
    /// `error.TransactionWaiting`.
    pub fn commit(self: *IdbTransaction) IdbError!void {
        try self.ensureRunning();
        self.publish() catch |err| {
            self.finish(.aborted);
            return err;
        };
        self.finish(.committed);
    }

    /// Whether requests can run now. Once true it stays so until the transaction ends.
    pub fn mayStart(self: *const IdbTransaction) bool {
        return self.factory.schedule.mayStart(self.id);
    }

    fn publish(self: *IdbTransaction) IdbError!void {
        if (self.mode == .readonly) return;
        const found = self.factory.findDatabase(self.database) orelse return error.AbortError;
        // Transactions that ran beside this one can have used the room that there was.
        const bytes = self.originBytes() orelse return error.AbortError;
        if (bytes > self.factory.limits.max_bytes_per_origin and bytes > found.origin.usedBytes()) return error.QuotaExceededError;

        if (self.staged_db) |*staged| std.mem.swap(Database, found.database, staged);
        for (self.staged_stores.items) |*staged| {
            // The stores of a database do not change while a transaction uses it.
            std.mem.swap(ObjectStore, found.database.findStoreMut(staged.name).?, staged);
        }
    }

    fn finish(self: *IdbTransaction, state: TxState) void {
        const factory = self.factory;
        self.state = state;
        factory.schedule.remove(self.id);
        if (self.staged_db) |*db| db.deinit(factory.allocator);
        self.staged_db = null;
        for (self.staged_stores.items) |*store| store.deinit(factory.allocator);
        self.staged_stores.clearAndFree(factory.allocator);
        if (state == .aborted and self.old_version == 0) factory.removeDatabase(self.database);
    }

    fn ensureRunning(self: *const IdbTransaction) IdbError!void {
        if (self.state != .active) return error.TransactionInactiveError;
        if (!self.mayStart()) return error.TransactionWaiting;
    }

    fn ensureWritable(self: *const IdbTransaction) IdbError!void {
        if (self.state != .active) return error.TransactionInactiveError;
        if (self.mode == .readonly) return error.ReadOnlyError;
        try self.ensureRunning();
    }

    /// The database that a version change makes.
    fn upgradedDb(self: *IdbTransaction) IdbError!*Database {
        if (self.state != .active) return error.TransactionInactiveError;
        if (self.mode != .versionchange) return error.InvalidStateError;
        return &self.staged_db.?;
    }

    fn isStoreInScope(self: *const IdbTransaction, store_name: []const u8) bool {
        if (self.mode == .versionchange) return true;
        for (self.allowed_stores) |s| {
            if (std.mem.eql(u8, s, store_name)) return true;
        }
        return false;
    }

    /// The store for questions about its keys and indexes. These do not change while a transaction
    /// waits, so that the answer comes before it may start.
    fn describeStore(self: *const IdbTransaction, name: []const u8) IdbError!*const ObjectStore {
        if (self.state != .active) return error.TransactionInactiveError;
        if (!self.isStoreInScope(name)) return error.NotFoundError;
        if (self.staged_db) |*db| return db.findStoreConst(name) orelse error.NotFoundError;
        const found = self.factory.findDatabase(self.database) orelse return error.NotFoundError;
        return found.database.findStoreConst(name) orelse error.NotFoundError;
    }

    pub fn hasStore(self: *const IdbTransaction, name: []const u8) bool {
        _ = self.describeStore(name) catch return false;
        return true;
    }

    pub fn hasIndex(self: *const IdbTransaction, store_name: []const u8, index_name: []const u8) bool {
        const store = self.describeStore(store_name) catch return false;
        return store.findIndexConst(index_name) != null;
    }

    /// Fails with what `put` and `add` would say about the arguments, whatever the store contains.
    pub fn checkRecord(self: *const IdbTransaction, store_name: []const u8, value_json: []const u8, explicit_key: ?IdbKey) IdbError!void {
        const store = try self.describeStore(store_name);
        if (self.mode == .readonly) return error.ReadOnlyError;
        if (explicit_key) |key| {
            if (store.key_path != null) return error.DataError;
            return key.validate();
        }
        if (store.auto_increment) return;
        const allocator = self.factory.allocator;
        var key = try extractSingleKeyFromJson(allocator, value_json, store.key_path orelse return error.DataError) orelse return error.DataError;
        key.deinit(allocator);
    }

    /// The store as this transaction sees it, until the next change of anything.
    fn readStore(self: *const IdbTransaction, name: []const u8) IdbError!*const ObjectStore {
        try self.ensureRunning();
        if (!self.isStoreInScope(name)) return error.NotFoundError;
        if (self.staged_db) |*db| return db.findStoreConst(name) orelse error.NotFoundError;
        for (self.staged_stores.items) |*store| if (std.mem.eql(u8, store.name, name)) return store;
        const found = self.factory.findDatabase(self.database) orelse return error.NotFoundError;
        return found.database.findStoreConst(name) orelse error.NotFoundError;
    }

    /// The copy of the store that this transaction changes.
    fn writeStore(self: *IdbTransaction, name: []const u8) IdbError!*ObjectStore {
        try self.ensureWritable();
        const current = try self.readStore(name);
        if (self.staged_db) |*db| return db.findStoreMut(name).?;
        for (self.staged_stores.items) |*store| if (store == current) return store;
        const allocator = self.factory.allocator;
        try self.staged_stores.ensureUnusedCapacity(allocator, 1);
        self.staged_stores.appendAssumeCapacity(try current.clone(allocator));
        return &self.staged_stores.items[self.staged_stores.items.len - 1];
    }

    /// What the origin would use after a commit. Null when the database is gone.
    fn originBytes(self: *const IdbTransaction) ?usize {
        const found = self.factory.findDatabase(self.database) orelse return null;
        var total = found.origin.usedBytes();
        if (self.staged_db) |*db| total = total - found.database.usedBytes() + db.usedBytes();
        for (self.staged_stores.items) |*store| {
            const live = found.database.findStoreConst(store.name) orelse continue;
            total = total - live.used_bytes + store.used_bytes;
        }
        return total;
    }

    // ---- Schema Operations (versionchange only) ----

    pub fn createObjectStore(self: *IdbTransaction, name: []const u8, opts: ObjectStoreOptions) IdbError!void {
        const db = try self.upgradedDb();
        if (name.len == 0) return error.DataError;
        if (db.findStoreConst(name) != null) return error.ConstraintError;
        if (db.stores.items.len >= self.factory.limits.max_stores_per_db) return error.QuotaExceededError;

        const name_dup = try self.factory.allocator.dupe(u8, name);
        errdefer self.factory.allocator.free(name_dup);
        const kp_dup: ?[]u8 = if (opts.key_path) |kp| blk: {
            if (kp.len == 0) return error.DataError;
            break :blk try self.factory.allocator.dupe(u8, kp);
        } else null;
        errdefer if (kp_dup) |p| self.factory.allocator.free(p);

        try db.stores.append(self.factory.allocator, .{
            .name = name_dup,
            .key_path = kp_dup,
            .auto_increment = opts.auto_increment,
        });
    }

    pub fn deleteObjectStore(self: *IdbTransaction, name: []const u8) IdbError!void {
        const db = try self.upgradedDb();
        for (db.stores.items, 0..) |*s, idx| {
            if (std.mem.eql(u8, s.name, name)) {
                s.deinit(self.factory.allocator);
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
        const db = try self.upgradedDb();
        if (index_name.len == 0 or key_path.len == 0) return error.DataError;
        const store = db.findStoreMut(store_name) orelse return error.NotFoundError;
        if (store.findIndexConst(index_name) != null) return error.ConstraintError;
        if (store.indexes.items.len >= self.factory.limits.max_indexes_per_store) return error.QuotaExceededError;

        var idx_obj: SecondaryIndex = blk: {
            const name_dup = try self.factory.allocator.dupe(u8, index_name);
            errdefer self.factory.allocator.free(name_dup);
            const kp_dup = try self.factory.allocator.dupe(u8, key_path);
            break :blk .{
                .name = name_dup,
                .key_path = kp_dup,
                .unique = opts.unique,
                .multi_entry = opts.multi_entry,
            };
        };
        errdefer idx_obj.deinit(self.factory.allocator);

        // Backfill from existing records; fails with ConstraintError if unique invariant violated.
        for (store.records.items) |rec| {
            try indexRecordInto(self.factory.allocator, &idx_obj, rec.value, rec.key);
        }

        try store.indexes.append(self.factory.allocator, idx_obj);
    }

    pub fn deleteIndex(self: *IdbTransaction, store_name: []const u8, index_name: []const u8) IdbError!void {
        const db = try self.upgradedDb();
        const store = db.findStoreMut(store_name) orelse return error.NotFoundError;
        for (store.indexes.items, 0..) |*ix, idx| {
            if (std.mem.eql(u8, ix.name, index_name)) {
                ix.deinit(self.factory.allocator);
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
        const store = try self.writeStore(store_name);

        // Per W3C IDB spec: out-of-line explicit key is forbidden if store has keyPath.
        if (store.key_path != null and explicit_key != null) return error.DataError;

        var resolved_key: IdbKey = undefined;
        var generated_auto = false;
        if (explicit_key) |ek| {
            try ek.validate();
            resolved_key = try ek.clone(self.factory.allocator);
        } else if (store.key_path) |kp| {
            if (try extractSingleKeyFromJson(self.factory.allocator, value_json, kp)) |k| {
                resolved_key = k;
            } else if (store.auto_increment) {
                resolved_key = try nextGeneratedKey(store);
                generated_auto = true;
            } else {
                return error.DataError;
            }
        } else if (store.auto_increment) {
            resolved_key = try nextGeneratedKey(store);
            generated_auto = true;
        } else {
            return error.DataError;
        }
        errdefer resolved_key.deinit(self.factory.allocator);

        const existing_idx = store.findRecordIdx(resolved_key);
        if (no_overwrite and existing_idx != null) return error.ConstraintError;

        if (existing_idx == null and store.records.items.len >= self.factory.limits.max_records_per_store) {
            return error.QuotaExceededError;
        }

        const new_rec_bytes = std.math.add(usize, resolved_key.byteSize(), value_json.len) catch return error.QuotaExceededError;
        const old_rec_bytes: usize = if (existing_idx) |idx| store.records.items[idx].byte_size else 0;
        const origin_bytes = self.originBytes() orelse return error.AbortError;
        const origin_bytes_after = std.math.add(usize, origin_bytes - old_rec_bytes, new_rec_bytes) catch return error.QuotaExceededError;
        if (origin_bytes_after > self.factory.limits.max_bytes_per_origin) return error.QuotaExceededError;

        // Validate all secondary index constraints BEFORE mutating the store (clone-and-swap per index).
        var updated_indexes: std.ArrayList(SecondaryIndex) = .empty;
        errdefer {
            for (updated_indexes.items) |*ix| ix.deinit(self.factory.allocator);
            updated_indexes.deinit(self.factory.allocator);
        }
        try updated_indexes.ensureTotalCapacity(self.factory.allocator, store.indexes.items.len);
        for (store.indexes.items) |*ix| {
            var ix_copy = try ix.clone(self.factory.allocator);
            errdefer ix_copy.deinit(self.factory.allocator);
            if (existing_idx != null) {
                ix_copy.removePrimaryKey(self.factory.allocator, resolved_key);
            }
            try indexRecordInto(self.factory.allocator, &ix_copy, value_json, resolved_key);
            updated_indexes.appendAssumeCapacity(ix_copy);
        }

        const val_dup = try self.factory.allocator.dupe(u8, value_json);
        errdefer self.factory.allocator.free(val_dup);

        // Allocate return key copy before mutating store so OOM cannot leave partial state.
        var ret_key = try resolved_key.clone(out_allocator);
        errdefer ret_key.deinit(out_allocator);

        if (existing_idx == null) {
            try store.records.ensureUnusedCapacity(self.factory.allocator, 1);
        }

        // Infallible commit into staging store.
        if (generated_auto) {
            store.next_auto_key += 1;
        } else if (store.auto_increment and resolved_key == .number and resolved_key.number >= 1) {
            const given: u64 = @intFromFloat(@min(resolved_key.number, max_generated_key));
            store.next_auto_key = @max(store.next_auto_key, given + 1);
        }

        if (existing_idx) |idx| {
            store.used_bytes -= store.records.items[idx].byte_size;
            store.records.items[idx].deinit(self.factory.allocator);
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
        for (store.indexes.items) |*old_ix| old_ix.deinit(self.factory.allocator);
        store.indexes.deinit(self.factory.allocator);
        store.indexes = updated_indexes;

        return ret_key;
    }

    fn nextGeneratedKey(store: *const ObjectStore) IdbError!IdbKey {
        if (store.next_auto_key > max_generated_key) return error.ConstraintError;
        return .{ .number = @floatFromInt(store.next_auto_key) };
    }

    pub fn get(
        self: *const IdbTransaction,
        allocator: std.mem.Allocator,
        store_name: []const u8,
        range: IdbKeyRange,
    ) IdbError!?[]u8 {
        const store = try self.readStore(store_name);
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
        const store = try self.readStore(store_name);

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
        const store = try self.readStore(store_name);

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
        const store = try self.readStore(store_name);
        if (range_opt == null) return store.records.items.len;
        const rng = range_opt.?;
        var n: usize = 0;
        for (store.records.items) |r| {
            if (rng.includes(r.key)) n += 1;
        }
        return n;
    }

    pub fn deleteRange(self: *IdbTransaction, store_name: []const u8, range: IdbKeyRange) IdbError!usize {
        const store = try self.writeStore(store_name);

        var removed: usize = 0;
        var i: usize = 0;
        while (i < store.records.items.len) {
            if (range.includes(store.records.items[i].key)) {
                for (store.indexes.items) |*ix| {
                    ix.removePrimaryKey(self.factory.allocator, store.records.items[i].key);
                }
                store.used_bytes -= store.records.items[i].byte_size;
                store.records.items[i].deinit(self.factory.allocator);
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
        const store = try self.writeStore(store_name);
        for (store.records.items) |*r| r.deinit(self.factory.allocator);
        store.records.clearRetainingCapacity();
        for (store.indexes.items) |*ix| {
            for (ix.entries.items) |*e| e.deinit(self.factory.allocator);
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
        const store = try self.readStore(store_name);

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
        const store = try self.readStore(store_name);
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
        const store = try self.readStore(store_name);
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
        const store = try self.readStore(store_name);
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
