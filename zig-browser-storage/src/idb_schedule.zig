//! Which transactions are alive, and which of them may run.

const std = @import("std");
const idb_types = @import("idb_types.zig");

const TransactionMode = idb_types.TransactionMode;

const LiveTransaction = struct {
    id: u64,
    database: u64,
    mode: TransactionMode,
    /// Names of the transaction, which outlives this record. A version change has none and gets all.
    scope: []const []const u8,
    started: bool = false,

    fn overlaps(self: LiveTransaction, other: LiveTransaction) bool {
        if (self.database != other.database) return false;
        if (self.mode == .versionchange or other.mode == .versionchange) return true;
        for (self.scope) |name| {
            for (other.scope) |other_name| if (std.mem.eql(u8, name, other_name)) return true;
        }
        return false;
    }
};

pub const Schedule = struct {
    /// In the order of their creation.
    live: std.ArrayList(LiveTransaction) = .empty,
    next_id: u64 = 1,

    pub fn deinit(self: *Schedule, allocator: std.mem.Allocator) void {
        self.live.deinit(allocator);
    }

    pub fn add(self: *Schedule, allocator: std.mem.Allocator, database: u64, mode: TransactionMode, scope: []const []const u8) std.mem.Allocator.Error!u64 {
        const id = self.next_id;
        try self.live.append(allocator, .{ .id = id, .database = database, .mode = mode, .scope = scope });
        self.next_id += 1;
        return id;
    }

    pub fn remove(self: *Schedule, id: u64) void {
        for (self.live.items, 0..) |live, i| {
            if (live.id != id) continue;
            _ = self.live.orderedRemove(i);
            return;
        }
    }

    /// Whether every earlier transaction that this one has to wait for is over. Two that overlap
    /// run one after the other, unless both only read.
    pub fn mayStart(self: *Schedule, id: u64) bool {
        const index = for (self.live.items, 0..) |live, i| {
            if (live.id == id) break i;
        } else return false;
        const this = &self.live.items[index];
        if (this.started) return true;
        for (self.live.items[0..index]) |earlier| {
            if (this.mode == .readonly and earlier.mode == .readonly) continue;
            if (this.overlaps(earlier)) return false;
        }
        this.started = true;
        return true;
    }

    pub fn isBusy(self: *const Schedule, database: u64) bool {
        for (self.live.items) |live| if (live.database == database) return true;
        return false;
    }

    pub fn isUpgrading(self: *const Schedule, database: u64) bool {
        for (self.live.items) |live| if (live.database == database and live.mode == .versionchange) return true;
        return false;
    }
};
