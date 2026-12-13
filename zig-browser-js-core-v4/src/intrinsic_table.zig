//! A prototype's immutable, insertion-ordered method table. Entries hold
//! only permanent native values; live JS values belong in the ordinary heap.
//! Copying a transaction copies the masks but shares the read-only table.
const std = @import("std");

pub fn Named(comptime Key: type, comptime Value: type) type {
    return struct {
        const Self = @This();
        pub const Entry = struct { key: Key, value: Value };
        entries: []const Entry = &.{},
        pristine: u64 = 0,
        sealed: bool = false,
        frozen: bool = false,

        pub fn init(comptime entries: []const Entry) Self {
            comptime {
                @setEvalBranchQuota(100_000);
                if (entries.len > 64) @compileError("intrinsic table exceeds the presence mask");
                for (entries, 0..) |entry, i| {
                    if (entry.key != .name) @compileError("only named methods belong in this table");
                    for (entries[0..i]) |earlier| {
                        if (entry.key.equal(earlier.key)) @compileError("duplicate intrinsic name");
                    }
                }
            }
            const mask = comptime if (entries.len == 64) std.math.maxInt(u64) else (@as(u64, 1) << @intCast(entries.len)) - 1;
            return .{ .entries = entries, .pristine = mask };
        }

        pub fn find(self: *const Self, key: Key) ?usize {
            if (self.pristine == 0 or key != .name) return null;
            for (self.entries, 0..) |entry, i| {
                if (self.contains(i) and entry.key.equal(key)) return i;
            }
            return null;
        }

        pub fn contains(self: *const Self, i: usize) bool {
            return self.pristine & (@as(u64, 1) << @intCast(i)) != 0;
        }

        /// A write or deletion permanently leaves the pristine table for
        /// that key. Re-adding a removed property never resurrects its slot.
        pub fn retire(self: *Self, i: usize) void {
            self.pristine &= ~(@as(u64, 1) << @intCast(i));
        }
    };
}
