const std = @import("std");
const origin_mod = @import("origin.zig");
const idb_types = @import("idb_types.zig");
const idb_key = @import("idb_key.zig");
const idb_store = @import("idb_store.zig");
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
