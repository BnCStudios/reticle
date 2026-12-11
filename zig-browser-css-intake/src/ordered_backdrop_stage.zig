//! A backdrop effect belongs to one frame build. Record the authored owner,
//! bind its one concrete box, then consume it at the actual paint cursor.
//! No published proof or paint sample can be imported into this transaction.
const std = @import("std");

pub const max_barriers = 8;

pub fn Ledger(comptime Effect: type) type {
    return struct {
        const Self = @This();
        pub const Barrier = struct { owner: u32, effect: Effect, box_slot: ?usize = null };
        const Fault = error{ BackdropLimit, InvalidBackdropOwner, UnboundBackdropOwner };
        entries: [max_barriers]Barrier = undefined,
        count: usize = 0,

        pub fn append(self: *Self, owner: u32, effect: Effect) Fault!void {
            if (owner == 0) return error.InvalidBackdropOwner;
            if (self.count == self.entries.len) return error.BackdropLimit;
            if (self.count != 0 and self.entries[self.count - 1].owner >= owner)
                return error.InvalidBackdropOwner;
            self.entries[self.count] = .{ .owner = owner, .effect = effect };
            self.count += 1;
        }

        pub fn bind(self: *Self, owner: u32, slot: usize) Fault!void {
            for (self.entries[0..self.count]) |entry| {
                if (entry.box_slot != null and entry.box_slot.? == slot) return error.InvalidBackdropOwner;
            }
            for (self.entries[0..self.count]) |*entry| {
                if (entry.owner != owner) continue;
                if (entry.box_slot != null) return error.InvalidBackdropOwner;
                entry.box_slot = slot;
                return;
            }
            return error.UnboundBackdropOwner;
        }

        pub const Cursor = struct {
            source: *const Self,
            consumed: u8 = 0,

            pub fn visit(self: *Cursor, slot: usize, owner: u32) Fault!?Effect {
                for (self.source.entries[0..self.source.count], 0..) |entry, i| {
                    const bound = entry.box_slot orelse return error.UnboundBackdropOwner;
                    if (bound == slot or entry.owner == owner) {
                        if (bound != slot or entry.owner != owner) return error.InvalidBackdropOwner;
                        const bit = @as(u8, 1) << @as(u3, @intCast(i));
                        if (self.consumed & bit != 0) return error.InvalidBackdropOwner;
                        self.consumed |= bit;
                        return entry.effect;
                    }
                }
                return null;
            }

            pub fn finish(self: Cursor) Fault!void {
                if (@popCount(self.consumed) != self.source.count) return error.UnboundBackdropOwner;
            }
        };
    };
}

test "barriers follow the actual sorted paint cursor and each owner is bound once" {
    var scene: Ledger(u8) = .{};
    try scene.append(11, 41);
    try scene.append(16, 80);
    try scene.bind(11, 1);
    try scene.bind(16, 6);
    try std.testing.expectError(error.InvalidBackdropOwner, scene.bind(16, 2));
    var cursor: @TypeOf(scene).Cursor = .{ .source = &scene };
    try std.testing.expectEqual(@as(?u8, null), try cursor.visit(0, 8));
    try std.testing.expectEqual(@as(?u8, 80), try cursor.visit(6, 16));
    try std.testing.expectError(error.UnboundBackdropOwner, cursor.finish());
    try std.testing.expectError(error.InvalidBackdropOwner, cursor.visit(1, 3));
    try std.testing.expectEqual(@as(?u8, 41), try cursor.visit(1, 11));
    try cursor.finish();
    try std.testing.expectError(error.InvalidBackdropOwner, cursor.visit(1, 11));
}

test "ownership limits and incomplete bindings cannot be mistaken for evidence" {
    var scene: Ledger(u8) = .{};
    try std.testing.expectError(error.InvalidBackdropOwner, scene.append(0, 3));
    for (1..max_barriers + 1) |i| try scene.append(@intCast(i), 1);
    try std.testing.expectError(error.BackdropLimit, scene.append(17, 2));
    var cursor: @TypeOf(scene).Cursor = .{ .source = &scene };
    try std.testing.expectError(error.UnboundBackdropOwner, cursor.visit(0, 1));
    var independent: @TypeOf(scene) = .{};
    try independent.append(4, 0);
    try std.testing.expectError(error.InvalidBackdropOwner, independent.append(4, 1));
}
