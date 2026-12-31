//! Where the keys of an object with many properties are, so that a search need not
//! look at all of them.

const std = @import("std");
const property = @import("property.zig");

const StoredProperty = property.StoredProperty;

/// What comparing keys with `key` costs, each: the pieces it has.
pub inline fn piecesOf(key: []const u8) usize {
    return 1 + key.len / 64;
}

/// Objects with no more properties than this are searched without an index.
pub const min_length = 16;

pub const KeyIndex = struct {
    /// Each holds `empty`, `gone` or the place of a property and `first`. The length
    /// is a power of two.
    slots: []u32 = &.{},
    /// How many slots are not `empty`.
    used: usize = 0,
    /// Of the keys in the slots, by place. The index says nothing unless those are
    /// all, so that no key is hashed twice.
    hashes: std.ArrayListUnmanaged(u32) = .empty,
    /// How many slots changes looked at that the next `find` has to count.
    work: usize = 0,

    const empty = 0;
    const gone = 1;
    const first = 2;
    /// How many slots a scan passes in the time that one takes otherwise.
    const scanned_at_once = 8;

    pub fn deinit(self: *KeyIndex, alloc: std.mem.Allocator) void {
        alloc.free(self.slots);
        self.hashes.deinit(alloc);
    }

    /// The place of `key`. Adds the pieces of it that were compared to `compared`,
    /// and what changes did since the last call, which its length has no part in.
    pub fn find(self: *KeyIndex, items: []const StoredProperty, key: []const u8, compared: *usize) ?usize {
        const hash = hashOf(key);
        const start = self.startOf(hash);
        var at = start;
        defer {
            compared.* +|= self.work +| (at - start + 1) *| piecesOf(key);
            self.work = 0;
        }
        while (true) : (at += 1) {
            const slot = self.slots[at & (self.slots.len - 1)];
            if (slot == empty) return null;
            if (slot != gone and std.mem.eql(u8, items[slot - first].key, key)) return slot - first;
        }
    }

    fn hashOf(key: []const u8) u32 {
        return @truncate(std.hash.Wyhash.hash(0, key));
    }

    /// The slot to begin with for `hash`. Those after it follow, round the end.
    fn startOf(self: *const KeyIndex, hash: u32) usize {
        return hash & (self.slots.len - 1);
    }

    /// Take in what was added at the end of `items`.
    pub fn extend(self: *KeyIndex, alloc: std.mem.Allocator, items: []const StoredProperty) !void {
        const known = self.hashes.items.len;
        const added = items[known..];
        try self.hashes.ensureUnusedCapacity(alloc, added.len);
        try self.makeRoom(alloc, added.len);
        for (added, known..) |item, place| {
            const hash = hashOf(item.key);
            self.hashes.appendAssumeCapacity(hash);
            self.put(hash, place);
        }
    }

    /// To be called before `props`, which are not there yet, are put at `at`.
    pub fn insert(self: *KeyIndex, alloc: std.mem.Allocator, at: usize, props: []const StoredProperty) !void {
        if (at > self.hashes.items.len) return;
        try self.hashes.ensureUnusedCapacity(alloc, props.len);
        try self.makeRoom(alloc, props.len);
        const hashes = self.hashes.addManyAtAssumeCapacity(at, props.len);
        for (hashes, props) |*hash, prop| hash.* = hashOf(prop.key);
        self.putAll();
    }

    /// At least half of the slots stay empty.
    fn makeRoom(self: *KeyIndex, alloc: std.mem.Allocator, count: usize) !void {
        if ((self.used + count) * 2 <= self.slots.len) return;
        const slots = try alloc.alloc(u32, std.math.ceilPowerOfTwoAssert(usize, (self.hashes.items.len + count) * 4));
        alloc.free(self.slots);
        self.slots = slots;
        self.putAll();
    }

    fn putAll(self: *KeyIndex) void {
        @memset(self.slots, empty);
        self.used = 0;
        self.work += self.slots.len / scanned_at_once;
        for (self.hashes.items, 0..) |hash, place| self.put(hash, place);
    }

    fn put(self: *KeyIndex, hash: u32, place: usize) void {
        const start = self.startOf(hash);
        var at = start;
        while (self.slots[at & (self.slots.len - 1)] > gone) at += 1;
        const slot = &self.slots[at & (self.slots.len - 1)];
        self.used += @intFromBool(slot.* == empty);
        slot.* = @intCast(place + first);
        self.work += at - start + 1;
    }

    fn slotOf(self: *KeyIndex, place: usize) *u32 {
        const start = self.startOf(self.hashes.items[place]);
        var at = start;
        while (self.slots[at & (self.slots.len - 1)] != place + first) at += 1;
        self.work += at - start + 1;
        return &self.slots[at & (self.slots.len - 1)];
    }

    /// To be called before the property at `index` is taken out and those after it
    /// move up. Looks at no more slots than there are properties to move, or so.
    pub fn remove(self: *KeyIndex, index: usize) void {
        const known = self.hashes.items.len;
        if (index >= known) return;
        self.slotOf(index).* = gone;
        if ((known - index) * scanned_at_once > self.slots.len) {
            const removed: u32 = @intCast(index + first);
            for (self.slots) |*slot| slot.* -= @intFromBool(slot.* > removed);
            self.work += self.slots.len / scanned_at_once;
        } else {
            for (index + 1..known) |place| self.slotOf(place).* -= 1;
        }
        _ = self.hashes.orderedRemove(index);
    }
};

test "an index follows its properties" {
    const alloc = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(alloc);
    defer arena.deinit();
    var items: std.ArrayListUnmanaged(StoredProperty) = .empty;
    defer items.deinit(alloc);
    var index: KeyIndex = .{};
    defer index.deinit(alloc);
    var prng = std.Random.DefaultPrng.init(1);
    for (0..3000) |i| {
        if (items.items.len > 0 and prng.random().uintLessThan(u8, 5) < 2) {
            const at = prng.random().uintLessThan(usize, items.items.len);
            const key = items.items[at].key;
            index.remove(at);
            _ = items.orderedRemove(at);
            var compared: usize = 0;
            try std.testing.expectEqual(null, index.find(items.items, key, &compared));
        } else if (i % 100 == 7) {
            const at = prng.random().uintAtMost(usize, items.items.len);
            const props = [_]StoredProperty{ .{ .key = try std.fmt.allocPrint(arena.allocator(), "a{d}", .{i}) }, .{ .key = try std.fmt.allocPrint(arena.allocator(), "b{d}", .{i}) } };
            try index.insert(alloc, at, &props);
            try items.insertSlice(alloc, at, &props);
        } else {
            try items.append(alloc, .{ .key = try std.fmt.allocPrint(arena.allocator(), "k{d}", .{i}) });
            try index.extend(alloc, items.items);
        }
        index.work = 0;
        if (i % 50 == 0) for (items.items, 0..) |item, at| {
            var compared: usize = 0;
            try std.testing.expectEqual(at, index.find(items.items, item.key, &compared));
            try std.testing.expect(compared < 64);
        };
    }
}

test "a search goes round the end of the slots" {
    const alloc = std.testing.allocator;
    var index: KeyIndex = .{};
    defer index.deinit(alloc);
    try index.hashes.appendNTimes(alloc, std.math.maxInt(u32), 5);
    try index.makeRoom(alloc, 1);
    for (0..5) |place| try std.testing.expectEqual(place + KeyIndex.first, index.slotOf(place).*);
    index.remove(1);
    for (0..4) |place| try std.testing.expectEqual(place + KeyIndex.first, index.slotOf(place).*);
}

test "changes of an index cost no more than the properties that move" {
    const alloc = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(alloc);
    defer arena.deinit();
    var items: std.ArrayListUnmanaged(StoredProperty) = .empty;
    defer items.deinit(alloc);
    var index: KeyIndex = .{};
    defer index.deinit(alloc);
    for (0..8193) |i| {
        try items.append(alloc, .{ .key = try std.fmt.allocPrint(arena.allocator(), "k{d}", .{i}) });
        try index.extend(alloc, items.items);
    }
    try std.testing.expect(index.work < 8193 * 8);
    index.work = 0;
    while (items.items.len > 18) {
        index.remove(items.items.len - 1);
        items.items.len -= 1;
    }
    try std.testing.expect(index.work < 8193 * 4);
    index.work = 0;
    for (0..20_000) |i| {
        try items.append(alloc, .{ .key = try std.fmt.allocPrint(arena.allocator(), "n{d}", .{i}) });
        try index.extend(alloc, items.items);
        const at = i % items.items.len;
        index.remove(at);
        _ = items.orderedRemove(at);
    }
    try std.testing.expect(index.work < 20_000 * 40);
    // What changes did is counted once, by the next search.
    const work = index.work;
    var compared: usize = 0;
    try std.testing.expectEqual(3, index.find(items.items, items.items[3].key, &compared));
    try std.testing.expect(compared > work);
    compared = 0;
    _ = index.find(items.items, items.items[3].key, &compared);
    try std.testing.expect(compared < 64);
}
