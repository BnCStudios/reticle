//! What native code keeps for objects of script that a collection may free: each entry has a number,
//! which the object knows, and stays where it is.

const std = @import("std");
const js_mod = @import("js");

/// `T` has the fields `id: u64` and `object: *JsObject`.
pub fn Numbered(comptime T: type) type {
    return struct {
        /// In the order in which they were made.
        items: std.ArrayList(*T) = .empty,
        next_id: u64 = 0,

        const Self = @This();

        /// Takes what `entry` owns, unless it fails.
        pub fn add(self: *Self, allocator: std.mem.Allocator, entry: T) !*T {
            std.debug.assert(entry.id == self.next_id);
            try self.items.ensureUnusedCapacity(allocator, 1);
            const own = try allocator.create(T);
            own.* = entry;
            self.items.appendAssumeCapacity(own);
            self.next_id += 1;
            return own;
        }

        pub fn find(self: *const Self, id: u64) ?*T {
            const i = std.sort.binarySearch(*T, self.items.items, id, compare) orelse return null;
            return self.items.items[i];
        }

        fn compare(id: u64, entry: *T) std.math.Order {
            return std.math.order(id, entry.id);
        }

        pub fn clear(self: *Self, allocator: std.mem.Allocator) void {
            for (self.items.items) |entry| destroy(allocator, entry);
            self.items.clearRetainingCapacity();
        }

        /// Drops those whose object nothing leads to.
        pub fn forget(self: *Self, allocator: std.mem.Allocator, tracer: *const js_mod.Tracer) void {
            var kept: usize = 0;
            for (self.items.items) |entry| {
                if (!tracer.isLive(entry.object)) {
                    destroy(allocator, entry);
                    continue;
                }
                self.items.items[kept] = entry;
                kept += 1;
            }
            self.items.shrinkRetainingCapacity(kept);
        }

        fn destroy(allocator: std.mem.Allocator, entry: *T) void {
            entry.deinit(allocator);
            allocator.destroy(entry);
        }

        pub fn deinit(self: *Self, allocator: std.mem.Allocator) void {
            self.clear(allocator);
            self.items.deinit(allocator);
        }
    };
}
