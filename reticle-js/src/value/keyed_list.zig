//! The entries of a Map, Set, WeakMap or WeakSet: a list in the order in which they
//! were added. A long one has a table that finds an entry by its key.
//!
//! In a list with a table an entry that is taken out leaves a gap, so that nothing
//! moves. Once there are more gaps than entries all are closed. A short list has no
//! gaps. Cursors learn from `Removals` what moved.
//!
//! What the operations of a table take is counted in `Table.work`, for the caller to
//! charge. That depends on the keys and what was done with them, never on where
//! memory is.

const std = @import("std");
const cells = @import("../heap/cells.zig");
const collections = @import("collections.zig");
const heap_mod = @import("../heap.zig");
const value = @import("../value.zig");

const Allocator = std.mem.Allocator;
const Cursor = collections.Cursor;
const Heap = heap_mod.Heap;
const HeapError = heap_mod.HeapError;
const Removals = collections.Removals;
const Value = value.Value;

/// A list that never had more entries than this has no table.
pub const max_short = 8;
/// How many slots or hashes a scan passes in the time that one takes otherwise.
const scanned_at_once = 8;
/// How many bytes of two keys are compared in the time that a slot takes.
const compared_at_once = 64;

/// What a key hashes to: never 0.
pub const Hash = u32;

const Table = struct {
    /// Each holds `empty`, `gone` or the place of an entry and `first`. The length is
    /// a power of two, and at least a quarter is `empty`.
    slots: []u32,
    /// How many slots are not `empty`.
    used: usize = 0,
    /// Of the keys, by place. 0 stands for a gap.
    hashes: std.ArrayListUnmanaged(Hash) = .empty,
    gaps: usize = 0,
    /// There are only gaps before this place.
    head: usize = 0,
    work: usize = 0,

    const empty = 0;
    const gone = 1;
    const first = 2;

    fn hasRoom(self: *const Table) bool {
        return (self.used + 1) * 4 <= self.slots.len * 3;
    }

    /// Fill the slots anew.
    fn putAll(self: *Table) void {
        @memset(self.slots, empty);
        self.used = 0;
        self.work += self.slots.len / scanned_at_once;
        for (self.hashes.items, 0..) |hash, place| if (hash != 0) self.put(hash, place);
    }

    fn put(self: *Table, hash: Hash, place: usize) void {
        var at: usize = hash;
        while (self.slots[at & (self.slots.len - 1)] > gone) at += 1;
        const slot = &self.slots[at & (self.slots.len - 1)];
        self.used += @intFromBool(slot.* == empty);
        slot.* = @intCast(place + first);
        self.work += at - hash + 1;
    }

    fn takeOut(self: *Table, place: usize) void {
        const hash = self.hashes.items[place];
        var at: usize = hash;
        while (self.slots[at & (self.slots.len - 1)] != place + first) at += 1;
        self.work += at - hash + 1;
        self.slots[at & (self.slots.len - 1)] = gone;
        self.hashes.items[place] = 0;
        self.gaps += 1;
        if (place == self.head) self.head = self.skipGaps(place);
    }

    /// The first place from `from` on that is no gap.
    fn skipGaps(self: *Table, from: usize) usize {
        const start = @max(from, self.head);
        var place = start;
        while (place < self.hashes.items.len and self.hashes.items[place] == 0) place += 1;
        self.work += (place - start) / scanned_at_once;
        return place;
    }
};

fn slotsFor(count: usize) usize {
    return std.math.ceilPowerOfTwoAssert(usize, count * 2);
}

fn hashOf(key: Value) Hash {
    const mixed: u64 = switch (key) {
        .undefined => 1,
        .null_val => 2,
        .bool_val => |b| 3 + @as(u64, @intFromBool(b)),
        .number => |n| std.hash.int(@as(u64, @bitCast(if (std.math.isNan(n)) std.math.nan(f64) else if (n == 0) 0 else n))),
        .string => |s| textHash(s.bytes),
        .bigint => |b| std.hash.Wyhash.hash(1 + @as(u64, @intFromBool(b.negative)), std.mem.sliceAsBytes(b.limbs)),
        .symbol => |s| std.hash.int(s.id),
        // An object has no number of its own, but its cell does.
        inline else => |object| std.hash.int(cells.numberAt(@intFromPtr(object))),
    };
    return @max(1, @as(Hash, @truncate(mixed)));
}

/// Of the bytes of a text. Nearly all keys are short, and then this reads each byte once or twice
/// and multiplies twice. All bytes and the length count.
pub fn textHash(bytes: []const u8) u64 {
    const len = bytes.len;
    if (len > 16) return std.hash.Wyhash.hash(0, bytes);
    const low: u64, const high: u64 = if (len >= 8)
        .{ std.mem.readInt(u64, bytes[0..8], .little), std.mem.readInt(u64, bytes[len - 8 ..][0..8], .little) }
    else if (len >= 4)
        .{ std.mem.readInt(u32, bytes[0..4], .little), std.mem.readInt(u32, bytes[len - 4 ..][0..4], .little) }
    else if (len > 0)
        .{ @as(u64, bytes[0]) << 16 | @as(u64, bytes[len / 2]) << 8 | bytes[len - 1], 0 }
    else
        .{ 0, 0 };
    // Above the bytes of a text of less than eight, so that none of them can make up for it.
    const count = @as(u64, len) << 56;
    return fold((low ^ count ^ 0xa0761d6478bd642f) *% 0x9E3779B97F4A7C15 ^ high, 0xe7037ed1a0b428db);
}

/// Both halves of the product, one over the other.
inline fn fold(a: u64, b: u64) u64 {
    const product = @as(u128, a) * b;
    return @as(u64, @truncate(product)) ^ @as(u64, @truncate(product >> 64));
}

/// `SameValueZero` of two keys that hash alike, so that they are nearly always the same.
inline fn isSameKey(a: Value, b: Value) bool {
    if (a == .string and b == .string) {
        const x = a.string;
        const y = b.string;
        return x == y or (x.bytes.len == y.bytes.len and (x.bytes.ptr == y.bytes.ptr or std.mem.eql(u8, x.bytes, y.bytes)));
    }
    return a.sameValueZero(b);
}

pub fn KeyedList(comptime Element: type) type {
    return struct {
        const Self = @This();
        pub const Entry = Element;

        /// The entries, and gaps when there is a table.
        items: std.ArrayListUnmanaged(Entry) = .empty,
        table: ?*Table = null,

        const gap: Entry = if (Entry == Value) .undefined else .{ .key = .undefined, .val = .undefined };

        pub fn keyOf(entry: Entry) Value {
            return if (Entry == Value) entry else entry.key;
        }

        pub fn count(self: *const Self) usize {
            return self.items.items.len - if (self.table) |t| t.gaps else 0;
        }

        /// Take the work since the last call.
        pub fn takeWork(self: *const Self) usize {
            const t = self.table orelse return 0;
            defer t.work = 0;
            return t.work;
        }

        /// Take the work since the last call if that is at most `most` steps. Otherwise it stays, for
        /// the next `takeWork`.
        pub fn takeLittleWork(self: *const Self, most: usize) bool {
            const t = self.table orelse return true;
            if (t.work > most) return false;
            t.work = 0;
            return true;
        }

        pub const Found = struct {
            place: ?usize,
            /// For `append`; 0 when it was not needed.
            hash: Hash = 0,
        };

        /// Look for an entry with this key, as `SameValueZero` compares.
        pub fn find(self: *const Self, key: Value) Found {
            const t = self.table orelse {
                for (self.items.items, 0..) |entry, place| if (keyOf(entry).sameValueZero(key)) return .{ .place = place };
                return .{ .place = null };
            };
            const hash = hashOf(key);
            var at: usize = hash;
            defer t.work += at - hash + 1;
            while (true) : (at += 1) {
                const slot = t.slots[at & (t.slots.len - 1)];
                if (slot == Table.empty) return .{ .place = null, .hash = hash };
                if (slot == Table.gone) continue;
                const place = slot - Table.first;
                if (t.hashes.items[place] != hash) continue;
                t.work += switch (key) {
                    .string => |s| s.bytes.len / compared_at_once,
                    .bigint => |b| b.limbs.len * 8 / compared_at_once,
                    else => 0,
                };
                if (isSameKey(keyOf(self.items.items[place]), key)) return .{ .place = place, .hash = hash };
            }
        }

        /// Add an entry whose key `find` did not find; `hash` is what it returned.
        pub fn append(self: *Self, heap: *Heap, entry: Entry, hash: Hash) HeapError!void {
            const place = self.items.items.len;
            try heap.checkGrowth(&self.items);
            try self.items.ensureUnusedCapacity(heap.alloc(), 1);
            if (self.table == null and place == max_short) self.table = try self.newTable(heap, place + 1);
            if (self.table) |t| {
                try heap.checkGrowth(&t.hashes);
                try t.hashes.ensureUnusedCapacity(heap.alloc(), 1);
                if (!t.hasRoom()) {
                    const slots = slotsFor(self.count() + 1);
                    try heap.checkRoom(slots * @sizeOf(u32));
                    t.slots = try heap.alloc().alloc(u32, slots);
                    t.putAll();
                }
                const known = if (hash != 0) hash else hashOf(keyOf(entry));
                t.hashes.appendAssumeCapacity(known);
                t.put(known, place);
            }
            self.items.appendAssumeCapacity(entry);
        }

        /// Whether `append` would take no memory.
        pub fn hasRoom(self: *const Self) bool {
            const place = self.items.items.len;
            if (place == self.items.capacity) return false;
            const t = self.table orelse return place < max_short;
            return t.hashes.items.len < t.hashes.capacity and t.hasRoom();
        }

        /// `append` when `hasRoom`.
        pub fn appendAssumeRoom(self: *Self, entry: Entry, hash: Hash) void {
            if (self.table) |t| {
                t.hashes.appendAssumeCapacity(hash);
                t.put(hash, self.items.items.len);
            }
            self.items.appendAssumeCapacity(entry);
        }

        /// A table of the entries, of which there will be `len` soon.
        fn newTable(self: *const Self, heap: *Heap, len: usize) HeapError!*Table {
            const alloc = heap.alloc();
            const slots = slotsFor(len);
            try heap.checkRoom((slots + len) * @sizeOf(u32));
            const t = try alloc.create(Table);
            t.* = .{ .slots = try alloc.alloc(u32, slots) };
            try t.hashes.ensureTotalCapacityPrecise(alloc, len);
            for (self.items.items) |entry| t.hashes.appendAssumeCapacity(hashOf(keyOf(entry)));
            t.putAll();
            return t;
        }

        /// Take out the entry at `place`. `removals` are those of a list with cursors.
        pub fn remove(self: *Self, heap: *Heap, place: usize, removals: ?*Removals) error{OutOfMemory}!void {
            const t = self.table orelse {
                if (removals) |r| try r.note(heap, place);
                _ = self.items.orderedRemove(place);
                return;
            };
            t.takeOut(place);
            self.items.items[place] = gap;
            if (t.gaps * 2 <= self.items.items.len) return;
            if (removals) |r| try r.noteGaps(heap, t.hashes.items, t.gaps);
            self.close();
        }

        /// Close all gaps, in the memory that there is.
        fn close(self: *Self) void {
            const t = self.table.?;
            const len = self.items.items.len;
            var kept: usize = 0;
            for (self.items.items, t.hashes.items) |entry, hash| {
                if (hash == 0) continue;
                self.items.items[kept] = entry;
                t.hashes.items[kept] = hash;
                kept += 1;
            }
            self.items.items.len = kept;
            t.hashes.items.len = kept;
            t.gaps = 0;
            t.head = 0;
            t.work += len / 2;
            // A list that became short must not fill the slots of a long one again and
            // again.
            t.slots = t.slots[0..@min(t.slots.len, slotsFor(@max(1, kept)) * 2)];
            t.putAll();
        }

        pub fn clear(self: *Self, heap: *Heap, removals: *Removals) error{OutOfMemory}!void {
            try removals.note(heap, Removals.all);
            self.* = .{};
        }

        /// Take out every entry whose key `isKept` refuses. Allocates nothing and
        /// counts no work, as this is part of a collection of memory.
        pub fn retain(self: *Self, ctx: anytype, comptime isKept: fn (@TypeOf(ctx), Value) bool) void {
            const t = self.table orelse {
                var kept: usize = 0;
                for (self.items.items) |entry| if (isKept(ctx, keyOf(entry))) {
                    self.items.items[kept] = entry;
                    kept += 1;
                };
                self.items.items.len = kept;
                return;
            };
            const work = t.work;
            defer t.work = work;
            const gaps = t.gaps;
            for (self.items.items, t.hashes.items) |entry, *hash| {
                if (hash.* == 0 or isKept(ctx, keyOf(entry))) continue;
                hash.* = 0;
                t.gaps += 1;
            }
            if (t.gaps != gaps) self.close();
        }

        /// The next entry for `cursor`, or null when there is none now.
        pub fn next(self: *const Self, removals: *const Removals, cursor: *Cursor) ?Entry {
            removals.follow(cursor);
            if (self.table) |t| cursor.index = t.skipGaps(cursor.index);
            if (cursor.index >= self.items.items.len) return null;
            defer cursor.index += 1;
            return self.items.items[cursor.index];
        }

        /// The entries without the gaps, for the caller to free.
        pub fn toSlice(self: *const Self, alloc: Allocator) Allocator.Error![]Entry {
            const out = try alloc.alloc(Entry, self.count());
            const t = self.table orelse {
                @memcpy(out, self.items.items);
                return out;
            };
            var len: usize = 0;
            for (self.items.items, t.hashes.items) |entry, hash| if (hash != 0) {
                out[len] = entry;
                len += 1;
            };
            return out;
        }

        /// Make this empty list a copy of `other`.
        pub fn copy(self: *Self, heap: *Heap, other: *const Self) HeapError!void {
            const len = other.count();
            if (len == 0) return;
            try heap.checkRoom(len * @sizeOf(Entry));
            try self.items.ensureTotalCapacityPrecise(heap.alloc(), len);
            const t = other.table orelse return self.items.appendSliceAssumeCapacity(other.items.items);
            for (other.items.items, t.hashes.items) |entry, hash| if (hash != 0) self.items.appendAssumeCapacity(entry);
            if (len <= max_short) return;
            // Not from the keys, which would be read again.
            const slots = slotsFor(len);
            try heap.checkRoom((slots + len) * @sizeOf(u32));
            const made = try heap.alloc().create(Table);
            made.* = .{ .slots = try heap.alloc().alloc(u32, slots) };
            try made.hashes.ensureTotalCapacityPrecise(heap.alloc(), len);
            for (t.hashes.items) |hash| if (hash != 0) made.hashes.appendAssumeCapacity(hash);
            made.putAll();
            self.table = made;
        }
    };
}

const Pair = struct { list: KeyedList(Value) = .{}, removals: Removals = .{} };

/// What a list must hold, kept in the simplest way.
const Model = struct {
    keys: std.ArrayListUnmanaged(Value) = .empty,
    alloc: Allocator,

    fn placeOf(self: *const Model, key: Value) ?usize {
        for (self.keys.items, 0..) |known, i| if (known.sameValueZero(key)) return i;
        return null;
    }
};

test "a list holds what a simple one does, and so do its cursors" {
    const testing = std.testing;
    var heap = try Heap.init(testing.allocator, .{ .stress = false });
    defer heap.deinit();
    var prng = std.Random.DefaultPrng.init(7);
    const random = prng.random();
    for ([_]u64{ 6, 40, 700 }) |range| {
        var pair: Pair = .{};
        var model: Model = .{ .alloc = testing.allocator };
        defer model.keys.deinit(testing.allocator);
        // Where a cursor is in the model: how many entries are before it.
        var cursors: [3]struct { real: Cursor, place: usize } = undefined;
        for (&cursors) |*c| c.* = .{ .real = pair.removals.open(&heap, .native), .place = 0 };
        for (0..6000) |step| {
            const key: Value = .{ .number = @floatFromInt(random.uintLessThan(u64, range)) };
            // Grows for a while, then shrinks.
            const adds = random.uintLessThan(u64, 10) < (if (step / 1000 % 2 == 0) @as(u64, 7) else 2);
            const found = pair.list.find(key);
            const place = model.placeOf(key);
            try testing.expectEqual(place == null, found.place == null);
            if (adds and place == null) {
                try pair.list.append(&heap, key, found.hash);
                try model.keys.append(testing.allocator, key);
            } else if (!adds and place != null) {
                try pair.list.remove(&heap, found.place.?, &pair.removals);
                _ = model.keys.orderedRemove(place.?);
                for (&cursors) |*c| c.place -= @intFromBool(place.? < c.place);
            }
            if (step % 1500 == 1499) {
                try pair.list.clear(&heap, &pair.removals);
                model.keys.clearRetainingCapacity();
                for (&cursors) |*c| c.place = 0;
            }
            const c = &cursors[random.uintLessThan(usize, cursors.len)];
            if (random.boolean()) {
                const next = pair.list.next(&pair.removals, &c.real);
                try testing.expectEqual(c.place < model.keys.items.len, next != null);
                if (next) |val| {
                    try testing.expectEqual(model.keys.items[c.place].number, val.number);
                    c.place += 1;
                }
            }
            try testing.expectEqual(model.keys.items.len, pair.list.count());
            if (step % 100 != 0) continue;
            const all = try pair.list.toSlice(testing.allocator);
            defer testing.allocator.free(all);
            var copied: KeyedList(Value) = .{};
            try copied.copy(&heap, &pair.list);
            for (all, model.keys.items, copied.items.items, 0..) |a, b, d, i| {
                try testing.expectEqual(b.number, a.number);
                try testing.expectEqual(b.number, d.number);
                try testing.expectEqual(i, copied.find(b).place);
            }
        }
    }
}

test "the work of a table is counted and stays in proportion" {
    const testing = std.testing;
    var heap = try Heap.init(testing.allocator, .{ .stress = false });
    defer heap.deinit();
    const n = 20_000;
    var pair: Pair = .{};
    for (0..n) |i| try pair.list.append(&heap, .{ .number = @floatFromInt(i) }, 0);
    try testing.expect(pair.list.takeWork() < n * 8);
    // A queue: the first goes and another comes, for long enough that all gaps are
    // closed again and again.
    const moved = 4 * n;
    for (0..moved) |i| {
        var cursor = pair.removals.open(&heap, .native);
        try testing.expectEqual(@as(f64, @floatFromInt(i)), pair.list.next(&pair.removals, &cursor).?.number);
        pair.removals.close(&heap, .native);
        try pair.list.remove(&heap, pair.list.find(.{ .number = @floatFromInt(i) }).place.?, &pair.removals);
        try pair.list.append(&heap, .{ .number = @floatFromInt(n + i) }, 0);
    }
    try testing.expect(pair.list.takeWork() < moved * 16);
    try testing.expect(pair.list.items.items.len <= 2 * n + 2);
    // Gaps after the first entry are passed again and again, and that is counted.
    for (moved + 1..moved + n / 2) |i| try pair.list.remove(&heap, pair.list.find(.{ .number = @floatFromInt(i) }).place.?, &pair.removals);
    _ = pair.list.takeWork();
    for (0..100) |_| {
        var cursor = pair.removals.open(&heap, .native);
        defer pair.removals.close(&heap, .native);
        _ = pair.list.next(&pair.removals, &cursor);
        _ = pair.list.next(&pair.removals, &cursor);
    }
    try testing.expect(pair.list.takeWork() >= 100 * ((n / 2 - 2) / scanned_at_once));
    // Taken once.
    try testing.expectEqual(0, pair.list.takeWork());
}

test "a long list that lost all its entries at once is short again" {
    const testing = std.testing;
    var heap = try Heap.init(testing.allocator, .{ .stress = false });
    defer heap.deinit();
    var pair: Pair = .{};
    for (0..50_000) |i| try pair.list.append(&heap, .{ .number = @floatFromInt(i) }, 0);
    const keepNone = struct {
        fn keepNone(_: void, _: Value) bool {
            return false;
        }
    }.keepNone;
    pair.list.retain({}, keepNone);
    _ = pair.list.takeWork();
    for (0..1000) |_| {
        try pair.list.append(&heap, .{ .number = 1 }, 0);
        try pair.list.remove(&heap, pair.list.find(.{ .number = 1 }).place.?, &pair.removals);
    }
    try testing.expect(pair.list.takeWork() < 10_000);
    // Nor does a cleared one keep or take the memory of what it had.
    for (0..50_000) |i| try pair.list.append(&heap, .{ .number = @floatFromInt(i) }, 0);
    try pair.list.clear(&heap, &pair.removals);
    const held = heap.cells.used_bytes;
    for (0..100) |_| {
        for (0..max_short + 1) |i| try pair.list.append(&heap, .{ .number = @floatFromInt(i) }, 0);
        try pair.list.clear(&heap, &pair.removals);
    }
    try testing.expect(heap.cells.used_bytes - held < 100 * 2048);
}

test "a table stays within the memory of the heap" {
    const testing = std.testing;
    for (1..40) |i| {
        var heap = try Heap.init(testing.allocator, .{ .stress = false });
        defer heap.deinit();
        heap.limits.max_heap_bytes = heap.cells.held_bytes + i * 50_000;
        var pair: Pair = .{};
        var number: f64 = 0;
        while (pair.list.append(&heap, .{ .number = number }, 0)) |_| number += 1 else |err| try testing.expectEqual(error.HeapLimitExceeded, err);
        // Cells come in blocks, here for entries, slots and hashes.
        try testing.expect(heap.cells.held_bytes <= heap.limits.max_heap_bytes + 96 * 1024);
    }
}

test "keys that were chosen to share a slot count as the work they make" {
    const testing = std.testing;
    var heap = try Heap.init(testing.allocator, .{ .stress = false });
    defer heap.deinit();
    const n = 400;
    var pair: Pair = .{};
    var number: f64 = 0;
    while (pair.list.count() < n) : (number += 1) {
        const key: Value = .{ .number = number };
        if (hashOf(key) & 1023 == 7) try pair.list.append(&heap, key, 0);
    }
    try testing.expect(pair.list.takeWork() >= n * (n - 1) / 2);
    _ = pair.list.find(pair.list.items.items[n - 1]);
    try testing.expect(pair.list.takeWork() >= n);
}

test "a list is whole after memory ran out" {
    const testing = std.testing;
    var failures: usize = 0;
    for (0..60) |allowed| {
        var failing = testing.FailingAllocator.init(testing.allocator, .{ .fail_index = std.math.maxInt(usize) });
        var heap = try Heap.init(failing.allocator(), .{ .stress = false });
        defer heap.deinit();
        var pair: Pair = .{};
        // An iterator follows all the time.
        var cursor = pair.removals.open(&heap, .iterator);
        failing.fail_index = failing.alloc_index + allowed;
        var number: usize = 0;
        var tries: usize = 0;
        while (number < 5000) : (tries += 1) {
            try testing.expect(tries < 6000);
            pair.list.append(&heap, .{ .number = @floatFromInt(number) }, 0) catch {
                failures += 1;
                failing.fail_index = std.math.maxInt(usize);
                try testing.expectEqual(number, pair.list.count());
                continue;
            };
            number += 1;
        }
        failing.fail_index = failing.alloc_index + allowed / 8;
        for (0..4000) |i| {
            const place = pair.list.find(.{ .number = @floatFromInt(i) }).place.?;
            pair.list.remove(&heap, place, &pair.removals) catch {
                failures += 1;
                failing.fail_index = std.math.maxInt(usize);
                // Either it is out or it is not.
                if (pair.list.find(.{ .number = @floatFromInt(i) }).place) |again| try pair.list.remove(&heap, again, &pair.removals);
            };
        }
        try testing.expectEqual(1000, pair.list.count());
        for (4000..5000) |i| {
            try testing.expect(pair.list.find(.{ .number = @floatFromInt(i) }).place != null);
            try testing.expectEqual(@as(f64, @floatFromInt(i)), pair.list.next(&pair.removals, &cursor).?.number);
        }
    }
    try testing.expect(failures > 5);
}

test "keys that are equal hash alike" {
    const testing = std.testing;
    try testing.expectEqual(hashOf(.{ .number = 0 }), hashOf(.{ .number = -0.0 }));
    try testing.expectEqual(hashOf(.{ .number = std.math.nan(f64) }), hashOf(.{ .number = -std.math.nan(f64) }));
    var heap = try Heap.init(testing.allocator, .{});
    defer heap.deinit();
    const a = try heap.newString("key 1");
    const b = try heap.newString("key 1");
    try testing.expect(a != b);
    try testing.expectEqual(hashOf(.{ .string = a }), hashOf(.{ .string = b }));
    // Two engines that do the same give objects the same numbers.
    var other = try Heap.init(testing.allocator, .{});
    defer other.deinit();
    _ = try other.newString("key 1");
    _ = try other.newString("key 1");
    for (0..2000) |_| {
        try testing.expectEqual(hashOf(.{ .object = try heap.newObject(null) }), hashOf(.{ .object = try other.newObject(null) }));
    }
}

test "every byte of a text and its length count in its hash" {
    var bytes: [40]u8 = undefined;
    for (&bytes, 0..) |*b, i| b.* = @intCast('a' + i % 26);
    for (0..bytes.len) |len| {
        const hash = textHash(bytes[0..len]);
        for (len + 1..bytes.len) |other| try std.testing.expect(hash != textHash(bytes[0..other]));
        for (0..len) |i| {
            bytes[i] ^= 1;
            defer bytes[i] ^= 1;
            try std.testing.expect(hash != textHash(bytes[0..len]));
        }
    }
    // Names that differ in a number share few slots of a table.
    for ([_][]const u8{ "", "n", "key", "a longer name " }) |name| {
        var taken: [2048]bool = @splat(false);
        var slots: usize = 0;
        for (0..1000) |i| {
            var buf: [32]u8 = undefined;
            const slot = &taken[@intCast(textHash(std.fmt.bufPrint(&buf, "{s}{d}", .{ name, i }) catch unreachable) % taken.len)];
            slots += @intFromBool(!slot.*);
            slot.* = true;
        }
        try std.testing.expect(slots > 700);
    }
}
