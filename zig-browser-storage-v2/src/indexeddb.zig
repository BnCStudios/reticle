const std = @import("std");
const origin_mod = @import("origin.zig");

pub const default_idb_quota_bytes: usize = 16 * 1024 * 1024;
pub const max_key_depth: usize = 8;

pub const IdbLimits = struct {
    max_origins: usize = 64,
    max_databases_per_origin: usize = 16,
    max_stores_per_db: usize = 32,
    max_indexes_per_store: usize = 16,
    max_records_per_store: usize = 4_096,
    max_bytes_per_origin: usize = default_idb_quota_bytes,
};

pub const IdbError = error{
    SecurityError,
    QuotaExceededError,
    ConstraintError,
    DataError,
    NotFoundError,
    VersionError,
    InvalidVersion,
    InvalidStateError,
    ReadOnlyError,
    TransactionInactiveError,
    AbortError,
    OutOfMemory,
};

pub const TransactionMode = enum(u8) {
    readonly = 0,
    readwrite = 1,
    versionchange = 2,
};

pub const CursorDirection = enum(u8) {
    next = 0,
    prev = 1,
    nextunique = 2,
    prevunique = 3,
};

pub const ObjectStoreOptions = struct {
    key_path: ?[]const u8 = null,
    auto_increment: bool = false,
};

pub const IndexOptions = struct {
    unique: bool = false,
    multi_entry: bool = false,
};

/// W3C IndexedDB typed key with total ordering: `number < string < binary < array`.
pub const IdbKey = union(enum) {
    number: f64,
    string: []const u8,
    binary: []const u8,
    array: []const IdbKey,

    pub fn validate(self: IdbKey) IdbError!void {
        return self.validateDepth(0);
    }

    fn validateDepth(self: IdbKey, depth: usize) IdbError!void {
        if (depth > max_key_depth) return error.DataError;
        switch (self) {
            .number => |n| {
                if (std.math.isNan(n)) return error.DataError;
            },
            .string, .binary => {},
            .array => |items| {
                for (items) |item| {
                    try item.validateDepth(depth + 1);
                }
            },
        }
    }

    fn typeRank(self: IdbKey) u8 {
        return switch (self) {
            .number => 0,
            .string => 1,
            .binary => 2,
            .array => 3,
        };
    }

    pub fn compare(a: IdbKey, b: IdbKey) std.math.Order {
        const ra = a.typeRank();
        const rb = b.typeRank();
        if (ra != rb) return std.math.order(ra, rb);
        return switch (a) {
            .number => |na| blk: {
                const nb = b.number;
                if (na < nb) break :blk .lt;
                if (na > nb) break :blk .gt;
                break :blk .eq;
            },
            .string => |sa| std.mem.order(u8, sa, b.string),
            .binary => |ba| std.mem.order(u8, ba, b.binary),
            .array => |aa| blk: {
                const ab = b.array;
                const min_len = @min(aa.len, ab.len);
                for (0..min_len) |i| {
                    const ord = IdbKey.compare(aa[i], ab[i]);
                    if (ord != .eq) break :blk ord;
                }
                break :blk std.math.order(aa.len, ab.len);
            },
        };
    }

    pub fn eql(a: IdbKey, b: IdbKey) bool {
        return IdbKey.compare(a, b) == .eq;
    }

    pub fn clone(self: IdbKey, allocator: std.mem.Allocator) std.mem.Allocator.Error!IdbKey {
        return switch (self) {
            .number => |n| .{ .number = n },
            .string => |s| .{ .string = try allocator.dupe(u8, s) },
            .binary => |b| .{ .binary = try allocator.dupe(u8, b) },
            .array => |items| blk: {
                const dup = try allocator.alloc(IdbKey, items.len);
                var built: usize = 0;
                errdefer {
                    for (dup[0..built]) |*it| it.deinit(allocator);
                    allocator.free(dup);
                }
                for (items, 0..) |it, i| {
                    dup[i] = try it.clone(allocator);
                    built += 1;
                }
                break :blk .{ .array = dup };
            },
        };
    }

    pub fn deinit(self: *IdbKey, allocator: std.mem.Allocator) void {
        switch (self.*) {
            .number => {},
            .string => |s| allocator.free(s),
            .binary => |b| allocator.free(b),
            .array => |items| {
                for (items) |it| {
                    var copy = it;
                    copy.deinit(allocator);
                }
                allocator.free(items);
            },
        }
    }

    pub fn byteSize(self: IdbKey) usize {
        return switch (self) {
            .number => @sizeOf(f64),
            .string => |s| s.len,
            .binary => |b| b.len,
            .array => |items| blk: {
                var sum: usize = 0;
                for (items) |it| sum +|= it.byteSize();
                break :blk sum;
            },
        };
    }
};

/// W3C `IDBKeyRange` bounds predicate (`only`, `lowerBound`, `upperBound`, `bound`).
pub const IdbKeyRange = struct {
    lower: ?IdbKey = null,
    upper: ?IdbKey = null,
    lower_open: bool = false,
    upper_open: bool = false,

    pub fn only(val: IdbKey) IdbError!IdbKeyRange {
        try val.validate();
        return .{
            .lower = val,
            .upper = val,
            .lower_open = false,
            .upper_open = false,
        };
    }

    pub fn lowerBound(val: IdbKey, open: bool) IdbError!IdbKeyRange {
        try val.validate();
        return .{
            .lower = val,
            .upper = null,
            .lower_open = open,
            .upper_open = false,
        };
    }

    pub fn upperBound(val: IdbKey, open: bool) IdbError!IdbKeyRange {
        try val.validate();
        return .{
            .lower = null,
            .upper = val,
            .lower_open = false,
            .upper_open = open,
        };
    }

    pub fn bound(lower: IdbKey, upper: IdbKey, lower_open: bool, upper_open: bool) IdbError!IdbKeyRange {
        try lower.validate();
        try upper.validate();
        const ord = IdbKey.compare(lower, upper);
        if (ord == .gt) return error.DataError;
        if (ord == .eq and (lower_open or upper_open)) return error.DataError;
        return .{
            .lower = lower,
            .upper = upper,
            .lower_open = lower_open,
            .upper_open = upper_open,
        };
    }

    pub fn includes(self: IdbKeyRange, key: IdbKey) bool {
        if (self.lower) |lo| {
            const ord = IdbKey.compare(key, lo);
            if (ord == .lt) return false;
            if (ord == .eq and self.lower_open) return false;
        }
        if (self.upper) |hi| {
            const ord = IdbKey.compare(key, hi);
            if (ord == .gt) return false;
            if (ord == .eq and self.upper_open) return false;
        }
        return true;
    }
};

pub const RecordView = struct {
    key: IdbKey,
    value: []u8,

    pub fn deinit(self: *RecordView, allocator: std.mem.Allocator) void {
        self.key.deinit(allocator);
        allocator.free(self.value);
    }
};

pub const DatabaseInfo = struct {
    name: []u8,
    version: u64,

    pub fn deinit(self: *DatabaseInfo, allocator: std.mem.Allocator) void {
        allocator.free(self.name);
    }
};

const IndexEntry = struct {
    index_key: IdbKey,
    primary_key: IdbKey,

    fn clone(self: *const IndexEntry, allocator: std.mem.Allocator) std.mem.Allocator.Error!IndexEntry {
        var ik = try self.index_key.clone(allocator);
        errdefer ik.deinit(allocator);
        const pk = try self.primary_key.clone(allocator);
        return .{ .index_key = ik, .primary_key = pk };
    }

    fn deinit(self: *IndexEntry, allocator: std.mem.Allocator) void {
        self.index_key.deinit(allocator);
        self.primary_key.deinit(allocator);
    }
};

const SecondaryIndex = struct {
    name: []u8,
    key_path: []u8,
    unique: bool,
    multi_entry: bool,
    entries: std.ArrayList(IndexEntry) = .empty,

    fn clone(self: *const SecondaryIndex, allocator: std.mem.Allocator) std.mem.Allocator.Error!SecondaryIndex {
        const name = try allocator.dupe(u8, self.name);
        errdefer allocator.free(name);
        const kp = try allocator.dupe(u8, self.key_path);
        errdefer allocator.free(kp);

        var entries: std.ArrayList(IndexEntry) = .empty;
        errdefer {
            for (entries.items) |*e| e.deinit(allocator);
            entries.deinit(allocator);
        }
        try entries.ensureTotalCapacity(allocator, self.entries.items.len);
        for (self.entries.items) |*e| {
            entries.appendAssumeCapacity(try e.clone(allocator));
        }

        return .{
            .name = name,
            .key_path = kp,
            .unique = self.unique,
            .multi_entry = self.multi_entry,
            .entries = entries,
        };
    }

    fn deinit(self: *SecondaryIndex, allocator: std.mem.Allocator) void {
        allocator.free(self.name);
        allocator.free(self.key_path);
        for (self.entries.items) |*e| e.deinit(allocator);
        self.entries.deinit(allocator);
    }

    fn removePrimaryKey(self: *SecondaryIndex, allocator: std.mem.Allocator, primary_key: IdbKey) void {
        var i: usize = 0;
        while (i < self.entries.items.len) {
            if (IdbKey.eql(self.entries.items[i].primary_key, primary_key)) {
                self.entries.items[i].deinit(allocator);
                _ = self.entries.orderedRemove(i);
            } else {
                i += 1;
            }
        }
    }

    fn insertSorted(self: *SecondaryIndex, allocator: std.mem.Allocator, index_key: IdbKey, primary_key: IdbKey) IdbError!void {
        var insert_pos: usize = self.entries.items.len;
        for (self.entries.items, 0..) |e, idx| {
            const kord = IdbKey.compare(index_key, e.index_key);
            if (kord == .eq) {
                if (self.unique and !IdbKey.eql(primary_key, e.primary_key)) {
                    return error.ConstraintError;
                }
                const pord = IdbKey.compare(primary_key, e.primary_key);
                if (pord == .eq) return; // duplicate (index_key, primary_key) pair
                if (pord == .lt) {
                    insert_pos = idx;
                    break;
                }
            } else if (kord == .lt) {
                insert_pos = idx;
                break;
            }
        }

        var ik = try index_key.clone(allocator);
        errdefer ik.deinit(allocator);
        var pk = try primary_key.clone(allocator);
        errdefer pk.deinit(allocator);
        try self.entries.insert(allocator, insert_pos, .{ .index_key = ik, .primary_key = pk });
    }
};

const StoredRecord = struct {
    key: IdbKey,
    value: []u8,
    byte_size: usize,

    fn clone(self: *const StoredRecord, allocator: std.mem.Allocator) std.mem.Allocator.Error!StoredRecord {
        var k = try self.key.clone(allocator);
        errdefer k.deinit(allocator);
        const v = try allocator.dupe(u8, self.value);
        return .{ .key = k, .value = v, .byte_size = self.byte_size };
    }

    fn deinit(self: *StoredRecord, allocator: std.mem.Allocator) void {
        self.key.deinit(allocator);
        allocator.free(self.value);
    }
};

const ObjectStore = struct {
    name: []u8,
    key_path: ?[]u8,
    auto_increment: bool,
    next_auto_key: u64 = 1,
    records: std.ArrayList(StoredRecord) = .empty,
    indexes: std.ArrayList(SecondaryIndex) = .empty,
    used_bytes: usize = 0,

    fn clone(self: *const ObjectStore, allocator: std.mem.Allocator) std.mem.Allocator.Error!ObjectStore {
        const name = try allocator.dupe(u8, self.name);
        errdefer allocator.free(name);
        const kp: ?[]u8 = if (self.key_path) |p| try allocator.dupe(u8, p) else null;
        errdefer if (kp) |p| allocator.free(p);

        var recs: std.ArrayList(StoredRecord) = .empty;
        errdefer {
            for (recs.items) |*r| r.deinit(allocator);
            recs.deinit(allocator);
        }
        try recs.ensureTotalCapacity(allocator, self.records.items.len);
        for (self.records.items) |*r| {
            recs.appendAssumeCapacity(try r.clone(allocator));
        }

        var idxs: std.ArrayList(SecondaryIndex) = .empty;
        errdefer {
            for (idxs.items) |*ix| ix.deinit(allocator);
            idxs.deinit(allocator);
        }
        try idxs.ensureTotalCapacity(allocator, self.indexes.items.len);
        for (self.indexes.items) |*ix| {
            idxs.appendAssumeCapacity(try ix.clone(allocator));
        }

        return .{
            .name = name,
            .key_path = kp,
            .auto_increment = self.auto_increment,
            .next_auto_key = self.next_auto_key,
            .records = recs,
            .indexes = idxs,
            .used_bytes = self.used_bytes,
        };
    }

    fn deinit(self: *ObjectStore, allocator: std.mem.Allocator) void {
        allocator.free(self.name);
        if (self.key_path) |p| allocator.free(p);
        for (self.records.items) |*r| r.deinit(allocator);
        self.records.deinit(allocator);
        for (self.indexes.items) |*ix| ix.deinit(allocator);
        self.indexes.deinit(allocator);
    }

    fn findRecordIdx(self: *const ObjectStore, key: IdbKey) ?usize {
        for (self.records.items, 0..) |r, idx| {
            if (IdbKey.eql(r.key, key)) return idx;
        }
        return null;
    }

    fn findIndexConst(self: *const ObjectStore, name: []const u8) ?*const SecondaryIndex {
        for (self.indexes.items) |*ix| {
            if (std.mem.eql(u8, ix.name, name)) return ix;
        }
        return null;
    }

    fn findIndexMut(self: *ObjectStore, name: []const u8) ?*SecondaryIndex {
        for (self.indexes.items) |*ix| {
            if (std.mem.eql(u8, ix.name, name)) return ix;
        }
        return null;
    }
};

const Database = struct {
    name: []u8,
    version: u64,
    stores: std.ArrayList(ObjectStore) = .empty,

    fn clone(self: *const Database, allocator: std.mem.Allocator) std.mem.Allocator.Error!Database {
        const name = try allocator.dupe(u8, self.name);
        errdefer allocator.free(name);

        var stores: std.ArrayList(ObjectStore) = .empty;
        errdefer {
            for (stores.items) |*s| s.deinit(allocator);
            stores.deinit(allocator);
        }
        try stores.ensureTotalCapacity(allocator, self.stores.items.len);
        for (self.stores.items) |*s| {
            stores.appendAssumeCapacity(try s.clone(allocator));
        }

        return .{
            .name = name,
            .version = self.version,
            .stores = stores,
        };
    }

    fn deinit(self: *Database, allocator: std.mem.Allocator) void {
        allocator.free(self.name);
        for (self.stores.items) |*s| s.deinit(allocator);
        self.stores.deinit(allocator);
    }

    fn usedBytes(self: *const Database) usize {
        var total: usize = 0;
        for (self.stores.items) |s| total += s.used_bytes;
        return total;
    }

    fn findStoreConst(self: *const Database, name: []const u8) ?*const ObjectStore {
        for (self.stores.items) |*s| {
            if (std.mem.eql(u8, s.name, name)) return s;
        }
        return null;
    }

    fn findStoreMut(self: *Database, name: []const u8) ?*ObjectStore {
        for (self.stores.items) |*s| {
            if (std.mem.eql(u8, s.name, name)) return s;
        }
        return null;
    }
};

const OriginDatabases = struct {
    origin_key: []u8,
    dbs: std.ArrayList(Database) = .empty,

    fn deinit(self: *OriginDatabases, allocator: std.mem.Allocator) void {
        allocator.free(self.origin_key);
        for (self.dbs.items) |*db| db.deinit(allocator);
        self.dbs.deinit(allocator);
    }

    fn findDbConst(self: *const OriginDatabases, name: []const u8) ?*const Database {
        for (self.dbs.items) |*db| {
            if (std.mem.eql(u8, db.name, name)) return db;
        }
        return null;
    }

    fn findDbMut(self: *OriginDatabases, name: []const u8) ?*Database {
        for (self.dbs.items) |*db| {
            if (std.mem.eql(u8, db.name, name)) return db;
        }
        return null;
    }

    fn usedBytes(self: *const OriginDatabases) usize {
        var total: usize = 0;
        for (self.dbs.items) |*db| total += db.usedBytes();
        return total;
    }
};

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

/// Origin-partitioned, bounded transactional `IndexedDB`-lite factory.
pub const IdbFactory = struct {
    allocator: std.mem.Allocator,
    limits: IdbLimits,
    origins: std.ArrayList(OriginDatabases) = .empty,

    pub fn init(allocator: std.mem.Allocator, limits: IdbLimits) IdbFactory {
        return .{
            .allocator = allocator,
            .limits = limits,
        };
    }

    pub fn deinit(self: *IdbFactory) void {
        for (self.origins.items) |*o| o.deinit(self.allocator);
        self.origins.deinit(self.allocator);
    }

    fn findOriginConst(self: *const IdbFactory, origin_key: []const u8) ?*const OriginDatabases {
        for (self.origins.items) |*o| {
            if (std.mem.eql(u8, o.origin_key, origin_key)) return o;
        }
        return null;
    }

    fn findOriginMut(self: *IdbFactory, origin_key: []const u8) ?*OriginDatabases {
        for (self.origins.items) |*o| {
            if (std.mem.eql(u8, o.origin_key, origin_key)) return o;
        }
        return null;
    }

    /// `indexedDB.open(name, version)` with atomic `versionchange` upgrade transaction.
    /// If `on_upgrade` returns an error or calls `tx.abort()`, all schema and data changes
    /// are rolled back atomically (and a newly created database is never persisted).
    pub fn open(
        self: *IdbFactory,
        origin: *const origin_mod.Origin,
        db_name: []const u8,
        requested_version: u64,
        upgrade_ctx: anytype,
        comptime on_upgrade: fn (@TypeOf(upgrade_ctx), *IdbTransaction, u64, u64) IdbError!void,
    ) IdbError!u64 {
        if (origin.is_opaque) return error.SecurityError;
        if (requested_version == 0) return error.InvalidVersion;
        if (db_name.len == 0) return error.DataError;

        const okey = try origin.serialize(self.allocator);
        defer self.allocator.free(okey);

        if (self.findOriginMut(okey)) |ob| {
            if (ob.findDbMut(db_name)) |existing_db| {
                if (requested_version < existing_db.version) return error.VersionError;
                if (requested_version == existing_db.version) return existing_db.version;

                const old_ver = existing_db.version;
                const other_bytes = ob.usedBytes() - existing_db.usedBytes();
                var staged = try existing_db.clone(self.allocator);
                staged.version = requested_version;

                var tx = IdbTransaction{
                    .allocator = self.allocator,
                    .limits = self.limits,
                    .mode = .versionchange,
                    .allowed_stores = &.{},
                    .live_db = existing_db,
                    .staging_db = staged,
                    .other_origin_bytes = other_bytes,
                };
                defer tx.deinit();

                try on_upgrade(upgrade_ctx, &tx, old_ver, requested_version);
                if (tx.state == .aborted) return error.AbortError;
                if (tx.state == .active) try tx.commit();
                return existing_db.version;
            }

            // New database in existing origin bucket.
            if (ob.dbs.items.len >= self.limits.max_databases_per_origin) return error.QuotaExceededError;
            try ob.dbs.ensureUnusedCapacity(self.allocator, 1);

            const name_dup = try self.allocator.dupe(u8, db_name);
            const staged = Database{
                .name = name_dup,
                .version = requested_version,
            };
            var tx = IdbTransaction{
                .allocator = self.allocator,
                .limits = self.limits,
                .mode = .versionchange,
                .allowed_stores = &.{},
                .live_db = null,
                .staging_db = staged,
                .other_origin_bytes = ob.usedBytes(),
            };
            defer tx.deinit();

            try on_upgrade(upgrade_ctx, &tx, 0, requested_version);
            if (tx.state == .aborted) return error.AbortError;

            // Infallible commit: move staged DB into origin bucket.
            const final_db = tx.staging_db.?;
            tx.staging_db = null;
            tx.state = .committed;
            ob.dbs.appendAssumeCapacity(final_db);
            return requested_version;
        }

        // Brand-new origin bucket and brand-new database.
        if (self.origins.items.len >= self.limits.max_origins) return error.QuotaExceededError;
        if (self.limits.max_databases_per_origin == 0) return error.QuotaExceededError;

        const okey_dup = try self.allocator.dupe(u8, okey);
        errdefer self.allocator.free(okey_dup);

        var dbs: std.ArrayList(Database) = .empty;
        errdefer dbs.deinit(self.allocator);
        try dbs.ensureUnusedCapacity(self.allocator, 1);
        try self.origins.ensureUnusedCapacity(self.allocator, 1);

        const name_dup = try self.allocator.dupe(u8, db_name);
        const staged = Database{
            .name = name_dup,
            .version = requested_version,
        };
        var tx = IdbTransaction{
            .allocator = self.allocator,
            .limits = self.limits,
            .mode = .versionchange,
            .allowed_stores = &.{},
            .live_db = null,
            .staging_db = staged,
            .other_origin_bytes = 0,
        };
        defer tx.deinit();

        try on_upgrade(upgrade_ctx, &tx, 0, requested_version);
        if (tx.state == .aborted) return error.AbortError;

        const final_db = tx.staging_db.?;
        tx.staging_db = null;
        tx.state = .committed;
        dbs.appendAssumeCapacity(final_db);
        self.origins.appendAssumeCapacity(.{
            .origin_key = okey_dup,
            .dbs = dbs,
        });
        return requested_version;
    }

    /// Starts a `readonly` or `readwrite` transaction scoped to `store_names`.
    pub fn beginTransaction(
        self: *IdbFactory,
        origin: *const origin_mod.Origin,
        db_name: []const u8,
        store_names: []const []const u8,
        mode: TransactionMode,
    ) IdbError!IdbTransaction {
        if (origin.is_opaque) return error.SecurityError;
        if (mode == .versionchange) return error.InvalidStateError;
        if (store_names.len == 0) return error.InvalidStateError;

        const okey = try origin.serialize(self.allocator);
        defer self.allocator.free(okey);
        const ob = self.findOriginMut(okey) orelse return error.NotFoundError;
        const db = ob.findDbMut(db_name) orelse return error.NotFoundError;

        for (store_names) |sn| {
            if (db.findStoreConst(sn) == null) return error.NotFoundError;
        }

        const allowed = try self.allocator.alloc([]u8, store_names.len);
        var built: usize = 0;
        errdefer {
            for (allowed[0..built]) |s| self.allocator.free(s);
            self.allocator.free(allowed);
        }
        for (store_names, 0..) |sn, i| {
            allowed[i] = try self.allocator.dupe(u8, sn);
            built += 1;
        }

        const other_bytes = ob.usedBytes() - db.usedBytes();
        const staged: ?Database = if (mode == .readwrite) try db.clone(self.allocator) else null;

        return .{
            .allocator = self.allocator,
            .limits = self.limits,
            .mode = mode,
            .allowed_stores = allowed,
            .live_db = db,
            .staging_db = staged,
            .other_origin_bytes = other_bytes,
        };
    }

    pub fn deleteDatabase(self: *IdbFactory, origin: *const origin_mod.Origin, db_name: []const u8) IdbError!bool {
        if (origin.is_opaque) return error.SecurityError;
        const okey = try origin.serialize(self.allocator);
        defer self.allocator.free(okey);
        const ob = self.findOriginMut(okey) orelse return false;
        for (ob.dbs.items, 0..) |*db, idx| {
            if (std.mem.eql(u8, db.name, db_name)) {
                db.deinit(self.allocator);
                _ = ob.dbs.orderedRemove(idx);
                return true;
            }
        }
        return false;
    }

    pub fn databases(self: *const IdbFactory, allocator: std.mem.Allocator, origin: *const origin_mod.Origin) IdbError![]DatabaseInfo {
        if (origin.is_opaque) return error.SecurityError;
        const okey = try origin.serialize(self.allocator);
        defer self.allocator.free(okey);
        const ob = self.findOriginConst(okey) orelse return allocator.alloc(DatabaseInfo, 0);

        const out = try allocator.alloc(DatabaseInfo, ob.dbs.items.len);
        var built: usize = 0;
        errdefer {
            for (out[0..built]) |*d| d.deinit(allocator);
            allocator.free(out);
        }
        for (ob.dbs.items, 0..) |db, i| {
            out[i] = .{
                .name = try allocator.dupe(u8, db.name),
                .version = db.version,
            };
            built += 1;
        }
        return out;
    }

    pub fn usedBytes(self: *const IdbFactory, origin: *const origin_mod.Origin) IdbError!usize {
        if (origin.is_opaque) return error.SecurityError;
        const okey = try origin.serialize(self.allocator);
        defer self.allocator.free(okey);
        const ob = self.findOriginConst(okey) orelse return 0;
        return ob.usedBytes();
    }

    pub fn remainingBytes(self: *const IdbFactory, origin: *const origin_mod.Origin) IdbError!usize {
        const used = try self.usedBytes(origin);
        return self.limits.max_bytes_per_origin -| used;
    }
};

fn resolveJsonPath(root: std.json.Value, key_path: []const u8) ?std.json.Value {
    var cur = root;
    var it = std.mem.splitScalar(u8, key_path, '.');
    while (it.next()) |seg| {
        if (seg.len == 0) return null;
        switch (cur) {
            .object => |obj| {
                cur = obj.get(seg) orelse return null;
            },
            else => return null,
        }
    }
    return cur;
}

fn jsonValueToKey(allocator: std.mem.Allocator, val: std.json.Value, depth: usize) IdbError!?IdbKey {
    if (depth > max_key_depth) return null;
    return switch (val) {
        .integer => |i| .{ .number = @floatFromInt(i) },
        .float => |f| blk: {
            if (std.math.isNan(f)) break :blk null;
            break :blk .{ .number = f };
        },
        .string => |s| .{ .string = try allocator.dupe(u8, s) },
        .array => |arr| blk: {
            const items = try allocator.alloc(IdbKey, arr.items.len);
            var built: usize = 0;
            errdefer {
                for (items[0..built]) |*it| it.deinit(allocator);
                allocator.free(items);
            }
            for (arr.items, 0..) |elem, i| {
                const sub = (try jsonValueToKey(allocator, elem, depth + 1)) orelse {
                    for (items[0..built]) |*it| it.deinit(allocator);
                    allocator.free(items);
                    return null;
                };
                items[i] = sub;
                built += 1;
            }
            break :blk .{ .array = items };
        },
        else => null,
    };
}

fn extractSingleKeyFromJson(allocator: std.mem.Allocator, value_json: []const u8, key_path: []const u8) IdbError!?IdbKey {
    var parsed = std.json.parseFromSlice(std.json.Value, allocator, value_json, .{}) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return null,
    };
    defer parsed.deinit();

    const target = resolveJsonPath(parsed.value, key_path) orelse return null;
    return jsonValueToKey(allocator, target, 0);
}

fn indexRecordInto(
    allocator: std.mem.Allocator,
    ix: *SecondaryIndex,
    value_json: []const u8,
    primary_key: IdbKey,
) IdbError!void {
    var parsed = std.json.parseFromSlice(std.json.Value, allocator, value_json, .{}) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return,
    };
    defer parsed.deinit();

    const target = resolveJsonPath(parsed.value, ix.key_path) orelse return;
    if (ix.multi_entry) {
        switch (target) {
            .array => |arr| {
                for (arr.items) |elem| {
                    if (try jsonValueToKey(allocator, elem, 0)) |k_val| {
                        var k = k_val;
                        defer k.deinit(allocator);
                        try ix.insertSorted(allocator, k, primary_key);
                    }
                }
                return;
            },
            else => {},
        }
    }

    if (try jsonValueToKey(allocator, target, 0)) |k_val| {
        var k = k_val;
        defer k.deinit(allocator);
        try ix.insertSorted(allocator, k, primary_key);
    }
}
