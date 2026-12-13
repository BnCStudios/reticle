const std = @import("std");
const heap = @import("object_heap.zig");
const Store = heap.Store(u16);
const a = heap.Key.fromAscii("a") catch unreachable;
const b = heap.Key.fromAscii("b") catch unreachable;
const c = heap.Key.fromAscii("c") catch unreachable;
const entries = [_]Store.Methods.Entry{ .{ .key = a, .value = 1 }, .{ .key = b, .value = 2 } };

test "CreateHTML intrinsic table ownership, overlay order and transaction rollback" {
    var live: Store = .{};
    const owner = try live.createIntrinsicBox(0, &entries);
    try std.testing.expectEqual(0, live.property_count);
    try std.testing.expect(live.hasStoredKey(a) and try live.has(owner, b));
    try std.testing.expectEqual(@as(?u16, 1), try live.get(owner, a));
    var trial = live;
    try trial.put(owner, c, 3);
    try trial.put(owner, b, 22);
    try trial.defineOwnData(owner, a, .{ .getter = 17, .enumerable = true }, 0, .{});
    try std.testing.expectError(error.AccessorReadRequired, trial.get(owner, a));
    try std.testing.expectEqual(@as(?u16, 17), (try trial.descriptor(owner, a)).?.getter);
    var keys: [heap.max_own_keys]heap.Key = undefined;
    const all = try trial.ownKeys(owner, false, &keys);
    try std.testing.expect(all.len == 3 and all[0].equal(a) and all[1].equal(b) and all[2].equal(c));
    const enumerable = try trial.ownKeys(owner, true, &keys);
    try std.testing.expect(enumerable.len == 2 and enumerable[0].equal(a) and enumerable[1].equal(c));
    try std.testing.expect(try trial.delete(owner, a));
    try std.testing.expect(!trial.hasStoredKey(a));
    try trial.put(owner, a, 11);
    const again = try trial.ownKeys(owner, false, &keys);
    try std.testing.expect(again.len == 3 and again[0].equal(b) and again[1].equal(c) and again[2].equal(a));
    try std.testing.expectEqual(@as(?u16, 1), try live.get(owner, a));
    try std.testing.expectEqual(@as(?u16, 2), try live.get(owner, b));
    try std.testing.expectEqual(0, live.property_count);
}

test "CreateHTML pristine keys remain writable on a sealed prototype but not after freezing" {
    var store: Store = .{};
    const owner = try store.createIntrinsicBox(0, &entries);
    try store.preventExtensions(owner);
    try std.testing.expect(!try store.hasIntegrity(owner, false));
    try store.setIntegrity(owner, false);
    try std.testing.expect(try store.hasIntegrity(owner, false));
    try std.testing.expect(!try store.hasIntegrity(owner, true));
    try std.testing.expect(!try store.delete(owner, a));
    try store.put(owner, b, 7);
    try std.testing.expectError(error.ObjectNotExtensible, store.put(owner, c, 8));
    try store.setIntegrity(owner, true);
    try store.setIntegrity(owner, false);
    try std.testing.expect(try store.hasIntegrity(owner, true));
    try std.testing.expectError(error.PropertyNotWritable, store.put(owner, a, 9));
    try std.testing.expectError(error.PropertyNotWritable, store.put(owner, b, 9));
    try std.testing.expectError(error.IncompatibleDescriptor, store.defineOwnData(owner, a, .{ .value = 100 }, 0, .{}));
    try std.testing.expectEqual(1, store.property_count);
    try std.testing.expectEqual(@as(?u16, 1), try store.get(owner, a));
}

test "CreateHTML full ordinary heap refuses overlays atomically and never overruns key storage" {
    var store: Store = .{};
    const owner = try store.createIntrinsicBox(0, &entries);
    for (0..heap.max_properties) |i| try store.put(owner, .{ .index = @intCast(i) }, 7);
    try std.testing.expectError(error.PropertyLimit, store.put(owner, a, 99));
    try std.testing.expectError(error.PropertyLimit, store.defineOwnData(owner, b, .{ .enumerable = true }, 0, .{}));
    try std.testing.expectEqual(@as(?u16, 1), try store.get(owner, a));
    try std.testing.expect(!(try store.descriptor(owner, b)).?.attributes.enumerable);
    var keys: [heap.max_own_keys]heap.Key = undefined;
    try std.testing.expectError(error.PropertyLimit, store.ownKeys(owner, false, &keys));
    try std.testing.expectEqual(heap.max_properties, (try store.ownKeys(owner, true, &keys)).len);
    try std.testing.expect(try store.delete(owner, a));
    try std.testing.expectEqual(heap.max_own_keys, (try store.ownKeys(owner, false, &keys)).len);
    try std.testing.expect(!try store.has(owner, a));
    try std.testing.expect(try store.delete(owner, .{ .index = 0 }));
    try store.put(owner, b, 44);
    try std.testing.expectEqual(@as(?u16, 44), try store.get(owner, b));
}
