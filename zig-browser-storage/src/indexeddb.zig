const std = @import("std");
const origin_mod = @import("origin.zig");
const idb_types = @import("idb_types.zig");
const idb_key = @import("idb_key.zig");
const idb_store = @import("idb_store.zig");
const idb_schedule = @import("idb_schedule.zig");
const idb_transaction = @import("idb_transaction.zig");

pub const IdbLimits = idb_types.IdbLimits;
pub const IdbError = idb_types.IdbError;
pub const TransactionMode = idb_types.TransactionMode;
pub const CursorDirection = idb_types.CursorDirection;
pub const ObjectStoreOptions = idb_types.ObjectStoreOptions;
pub const IndexOptions = idb_types.IndexOptions;
const DatabaseInfo = idb_types.DatabaseInfo;
pub const IdbKey = idb_key.IdbKey;
pub const IdbKeyRange = idb_key.IdbKeyRange;
const Database = idb_store.Database;
const OriginDatabases = idb_store.OriginDatabases;
pub const IdbTransaction = idb_transaction.IdbTransaction;

/// Origin-partitioned, bounded transactional `IndexedDB`-lite factory. It must stay where it is
/// while a transaction is alive.
pub const IdbFactory = struct {
    allocator: std.mem.Allocator,
    limits: IdbLimits,
    origins: std.ArrayList(OriginDatabases) = .empty,
    schedule: idb_schedule.Schedule = .{},
    next_database_id: u64 = 1,

    pub fn init(allocator: std.mem.Allocator, limits: IdbLimits) IdbFactory {
        return .{
            .allocator = allocator,
            .limits = limits,
        };
    }

    pub fn deinit(self: *IdbFactory) void {
        for (self.origins.items) |*o| o.deinit(self.allocator);
        self.origins.deinit(self.allocator);
        self.schedule.deinit(self.allocator);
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

    const Found = struct { origin: *OriginDatabases, database: *Database };

    /// The database with this id, until databases are added or removed.
    pub fn findDatabase(self: *IdbFactory, id: u64) ?Found {
        for (self.origins.items) |*o| {
            for (o.dbs.items) |*db| if (db.id == id) return .{ .origin = o, .database = db };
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
        var tx = try self.beginUpgrade(origin, db_name, requested_version) orelse return requested_version;
        defer tx.deinit();
        try on_upgrade(upgrade_ctx, &tx, tx.old_version, requested_version);
        if (tx.state == .aborted) return error.AbortError;
        if (tx.state == .active) try tx.commit();
        return requested_version;
    }

    /// Starts the `versionchange` transaction that gives a database its new version, creating the
    /// database if there is none. Null when it has that version already, and `error.Blocked`
    /// while other transactions of the database are alive.
    pub fn beginUpgrade(self: *IdbFactory, origin: *const origin_mod.Origin, db_name: []const u8, version: u64) IdbError!?IdbTransaction {
        if (origin.is_opaque) return error.SecurityError;
        if (version == 0) return error.InvalidVersion;
        if (db_name.len == 0) return error.DataError;

        if (try self.isBlocked(origin, db_name, version)) return error.Blocked;
        const okey = try origin.serialize(self.allocator);
        defer self.allocator.free(okey);
        if (self.findOriginMut(okey)) |ob| if (ob.findDbMut(db_name)) |db| {
            if (version < db.version) return error.VersionError;
            if (version == db.version) return null;
            return try self.upgrade(db, version);
        };
        const id = try self.addDatabase(okey, db_name);
        errdefer self.removeDatabase(id);
        return try self.upgrade(self.findDatabase(id).?.database, version);
    }

    /// Whether opening this version of a database, or deleting it for null, has to wait until
    /// transactions of that database are over.
    pub fn isBlocked(self: *IdbFactory, origin: *const origin_mod.Origin, db_name: []const u8, version: ?u64) IdbError!bool {
        if (origin.is_opaque) return false;
        const okey = try origin.serialize(self.allocator);
        defer self.allocator.free(okey);
        const db = (self.findOriginMut(okey) orelse return false).findDbMut(db_name) orelse return false;
        if (version) |wanted| if (wanted <= db.version) return false;
        return self.schedule.isBusy(db.id);
    }

    fn upgrade(self: *IdbFactory, db: *const Database, version: u64) IdbError!IdbTransaction {
        var staged = try db.clone(self.allocator);
        errdefer staged.deinit(self.allocator);
        staged.version = version;
        return .{
            .factory = self,
            .id = try self.schedule.add(self.allocator, db.id, .versionchange, &.{}),
            .database = db.id,
            .old_version = db.version,
            .mode = .versionchange,
            .allowed_stores = &.{},
            .staged_db = staged,
        };
    }

    /// An empty database, whose version stays 0 until its first upgrade is committed.
    fn addDatabase(self: *IdbFactory, okey: []const u8, db_name: []const u8) IdbError!u64 {
        const existing = self.findOriginMut(okey);
        if (existing == null and self.origins.items.len >= self.limits.max_origins) return error.QuotaExceededError;
        const count = if (existing) |ob| ob.dbs.items.len else 0;
        if (count >= self.limits.max_databases_per_origin) return error.QuotaExceededError;

        const name = try self.allocator.dupe(u8, db_name);
        errdefer self.allocator.free(name);
        const id = self.next_database_id;
        const db: Database = .{ .id = id, .name = name, .version = 0 };
        if (existing) |ob| {
            try ob.dbs.append(self.allocator, db);
        } else {
            const key = try self.allocator.dupe(u8, okey);
            errdefer self.allocator.free(key);
            var dbs: std.ArrayList(Database) = .empty;
            errdefer dbs.deinit(self.allocator);
            try dbs.append(self.allocator, db);
            try self.origins.append(self.allocator, .{ .origin_key = key, .dbs = dbs });
        }
        self.next_database_id += 1;
        return id;
    }

    /// Takes the database away, and its origin when that has no other.
    pub fn removeDatabase(self: *IdbFactory, id: u64) void {
        for (self.origins.items, 0..) |*o, origin_index| {
            for (o.dbs.items, 0..) |*db, index| {
                if (db.id != id) continue;
                db.deinit(self.allocator);
                _ = o.dbs.orderedRemove(index);
                if (o.dbs.items.len > 0) return;
                o.deinit(self.allocator);
                _ = self.origins.orderedRemove(origin_index);
                return;
            }
        }
    }

    /// Creates a `readonly` or `readwrite` transaction scoped to `store_names`. It can be used
    /// once `IdbTransaction.mayStart` says so.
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
        if (self.schedule.isUpgrading(db.id)) return error.InvalidStateError;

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

        return .{
            .factory = self,
            .id = try self.schedule.add(self.allocator, db.id, mode, allowed),
            .database = db.id,
            .old_version = db.version,
            .mode = mode,
            .allowed_stores = allowed,
        };
    }

    /// Whether there was one. `error.Blocked` while transactions of the database are alive.
    pub fn deleteDatabase(self: *IdbFactory, origin: *const origin_mod.Origin, db_name: []const u8) IdbError!bool {
        if (origin.is_opaque) return error.SecurityError;
        const okey = try origin.serialize(self.allocator);
        defer self.allocator.free(okey);
        const ob = self.findOriginMut(okey) orelse return false;
        const db = ob.findDbMut(db_name) orelse return false;
        if (self.schedule.isBusy(db.id)) return error.Blocked;
        self.removeDatabase(db.id);
        return true;
    }

    pub fn databases(self: *const IdbFactory, allocator: std.mem.Allocator, origin: *const origin_mod.Origin) IdbError![]DatabaseInfo {
        if (origin.is_opaque) return error.SecurityError;
        const okey = try origin.serialize(self.allocator);
        defer self.allocator.free(okey);
        const ob = self.findOriginConst(okey) orelse return allocator.alloc(DatabaseInfo, 0);

        var out: std.ArrayList(DatabaseInfo) = .empty;
        errdefer {
            for (out.items) |*d| d.deinit(allocator);
            out.deinit(allocator);
        }
        try out.ensureTotalCapacityPrecise(allocator, ob.dbs.items.len);
        for (ob.dbs.items) |db| {
            if (db.version == 0) continue;
            out.appendAssumeCapacity(.{ .name = try allocator.dupe(u8, db.name), .version = db.version });
        }
        return out.toOwnedSlice(allocator);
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
