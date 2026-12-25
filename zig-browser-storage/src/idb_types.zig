const std = @import("std");
const idb_key = @import("idb_key.zig");

const IdbKey = idb_key.IdbKey;

pub const default_idb_quota_bytes: usize = 16 * 1024 * 1024;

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
    /// An earlier transaction has to finish first.
    TransactionWaiting,
    /// The database is in use, so that it can be neither upgraded nor deleted yet.
    Blocked,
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
