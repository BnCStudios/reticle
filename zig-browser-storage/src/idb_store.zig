const std = @import("std");
const idb_types = @import("idb_types.zig");
const idb_key = @import("idb_key.zig");

const IdbError = idb_types.IdbError;
const IdbKey = idb_key.IdbKey;
const resolveJsonPath = idb_key.resolveJsonPath;
const jsonValueToKey = idb_key.jsonValueToKey;

const IndexEntry = struct {
    index_key: IdbKey,
    primary_key: IdbKey,

    pub fn clone(self: *const IndexEntry, allocator: std.mem.Allocator) std.mem.Allocator.Error!IndexEntry {
        var ik = try self.index_key.clone(allocator);
        errdefer ik.deinit(allocator);
        const pk = try self.primary_key.clone(allocator);
        return .{ .index_key = ik, .primary_key = pk };
    }

    pub fn deinit(self: *IndexEntry, allocator: std.mem.Allocator) void {
        self.index_key.deinit(allocator);
        self.primary_key.deinit(allocator);
    }
};

pub const SecondaryIndex = struct {
    name: []u8,
    key_path: []u8,
    unique: bool,
    multi_entry: bool,
    entries: std.ArrayList(IndexEntry) = .empty,

    pub fn clone(self: *const SecondaryIndex, allocator: std.mem.Allocator) std.mem.Allocator.Error!SecondaryIndex {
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

    pub fn deinit(self: *SecondaryIndex, allocator: std.mem.Allocator) void {
        allocator.free(self.name);
        allocator.free(self.key_path);
        for (self.entries.items) |*e| e.deinit(allocator);
        self.entries.deinit(allocator);
    }

    pub fn removePrimaryKey(self: *SecondaryIndex, allocator: std.mem.Allocator, primary_key: IdbKey) void {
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

    pub fn clone(self: *const StoredRecord, allocator: std.mem.Allocator) std.mem.Allocator.Error!StoredRecord {
        var k = try self.key.clone(allocator);
        errdefer k.deinit(allocator);
        const v = try allocator.dupe(u8, self.value);
        return .{ .key = k, .value = v, .byte_size = self.byte_size };
    }

    pub fn deinit(self: *StoredRecord, allocator: std.mem.Allocator) void {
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

    pub fn clone(self: *const ObjectStore, allocator: std.mem.Allocator) std.mem.Allocator.Error!ObjectStore {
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

    pub fn deinit(self: *ObjectStore, allocator: std.mem.Allocator) void {
        allocator.free(self.name);
        if (self.key_path) |p| allocator.free(p);
        for (self.records.items) |*r| r.deinit(allocator);
        self.records.deinit(allocator);
        for (self.indexes.items) |*ix| ix.deinit(allocator);
        self.indexes.deinit(allocator);
    }

    pub fn findRecordIdx(self: *const ObjectStore, key: IdbKey) ?usize {
        for (self.records.items, 0..) |r, idx| {
            if (IdbKey.eql(r.key, key)) return idx;
        }
        return null;
    }

    pub fn findIndexConst(self: *const ObjectStore, name: []const u8) ?*const SecondaryIndex {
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

pub const Database = struct {
    name: []u8,
    version: u64,
    stores: std.ArrayList(ObjectStore) = .empty,

    pub fn clone(self: *const Database, allocator: std.mem.Allocator) std.mem.Allocator.Error!Database {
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

    pub fn deinit(self: *Database, allocator: std.mem.Allocator) void {
        allocator.free(self.name);
        for (self.stores.items) |*s| s.deinit(allocator);
        self.stores.deinit(allocator);
    }

    pub fn usedBytes(self: *const Database) usize {
        var total: usize = 0;
        for (self.stores.items) |s| total += s.used_bytes;
        return total;
    }

    pub fn findStoreConst(self: *const Database, name: []const u8) ?*const ObjectStore {
        for (self.stores.items) |*s| {
            if (std.mem.eql(u8, s.name, name)) return s;
        }
        return null;
    }

    pub fn findStoreMut(self: *Database, name: []const u8) ?*ObjectStore {
        for (self.stores.items) |*s| {
            if (std.mem.eql(u8, s.name, name)) return s;
        }
        return null;
    }
};

pub const OriginDatabases = struct {
    origin_key: []u8,
    dbs: std.ArrayList(Database) = .empty,

    pub fn deinit(self: *OriginDatabases, allocator: std.mem.Allocator) void {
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

    pub fn findDbMut(self: *OriginDatabases, name: []const u8) ?*Database {
        for (self.dbs.items) |*db| {
            if (std.mem.eql(u8, db.name, name)) return db;
        }
        return null;
    }

    pub fn usedBytes(self: *const OriginDatabases) usize {
        var total: usize = 0;
        for (self.dbs.items) |*db| total += db.usedBytes();
        return total;
    }
};

pub fn indexRecordInto(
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
