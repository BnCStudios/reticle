const std = @import("std");
const heap_mod = @import("../heap.zig");
const object_mod = @import("object.zig");
const value = @import("../value.zig");

const Heap = heap_mod.Heap;
const JsObject = object_mod.JsObject;
const Value = value.Value;

pub const MapEntry = struct {
    key: Value,
    val: Value,
};

pub const CollectionError = heap_mod.HeapError || error{
    CollectionLimitExceeded,
};

fn normalizeZero(v: Value) Value {
    if (v == .number and v.number == 0.0) return .{ .number = 0.0 };
    return v;
}

/// The places of what was taken out of a collection, kept while cursors go through it.
///
/// Script can drop an iterator before its end. So those in iterators only count until
/// the next collection of memory, where each that is still alive calls `renew`. It
/// has seen all removals then, and they can be forgotten.
pub const Removals = struct {
    /// Stands for the removal of everything.
    const all = std.math.maxInt(usize);

    places: std.ArrayListUnmanaged(usize) = .empty,
    /// How many there were before `places`.
    forgotten: usize = 0,
    /// Cursors that native code has and closes.
    native: usize = 0,
    /// Cursors in iterators, counted since collection number `counted_at`.
    iterators: usize = 0,
    counted_at: usize = 0,
    /// The number of the last collection when `places` was last looked at.
    noted_at: usize = 0,

    pub const Reader = enum { native, iterator };

    fn total(self: *const Removals) usize {
        return self.forgotten + self.places.items.len;
    }

    fn forget(self: *Removals) void {
        self.forgotten = self.total();
        self.places.clearRetainingCapacity();
    }

    fn iteratorsAt(self: *Removals, now: usize) *usize {
        if (self.counted_at != now) self.iterators = 0;
        self.counted_at = now;
        return &self.iterators;
    }

    fn note(self: *Removals, heap: *Heap, place: usize) error{OutOfMemory}!void {
        const iterators = self.iteratorsAt(heap.collections).*;
        // The first since a collection: only native cursors may not have seen the others.
        if (self.noted_at != heap.collections and self.native == 0) self.forget();
        self.noted_at = heap.collections;
        if (self.native + iterators > 0) try self.places.append(heap.alloc(), place);
    }

    /// A cursor at the start. `close` must be called for one of native code.
    pub fn open(self: *Removals, heap: *const Heap, reader: Reader) Cursor {
        switch (reader) {
            .native => self.native += 1,
            .iterator => self.iteratorsAt(heap.collections).* += 1,
        }
        return .{ .seen = self.total() };
    }

    pub fn close(self: *Removals, heap: *const Heap, reader: Reader) void {
        const iterators = self.iteratorsAt(heap.collections);
        switch (reader) {
            .native => self.native -= 1,
            .iterator => iterators.* -= 1,
        }
        if (self.native + iterators.* == 0) self.forget();
    }

    /// To be called right after a collection for every iterator that is alive.
    pub fn renew(self: *Removals, heap: *const Heap, cursor: *Cursor) void {
        self.follow(cursor);
        self.iteratorsAt(heap.collections).* += 1;
    }

    /// How many removals `next` goes through.
    pub fn behind(self: *const Removals, cursor: *const Cursor) usize {
        return self.total() - cursor.seen;
    }

    fn follow(self: *const Removals, cursor: *Cursor) void {
        for (self.places.items[cursor.seen - self.forgotten ..]) |place| {
            if (place == all) {
                cursor.index = 0;
            } else if (place < cursor.index) {
                cursor.index -= 1;
            }
        }
        cursor.seen = self.total();
    }

    /// The index of the next element of a collection that has `len` now.
    pub fn next(self: *const Removals, cursor: *Cursor, len: usize) ?usize {
        self.follow(cursor);
        if (cursor.index >= len) return null;
        cursor.index += 1;
        return cursor.index - 1;
    }
};

/// A place in a Map or Set that moves along when script removes what is before it.
pub const Cursor = struct {
    index: usize = 0,
    /// How many of the removals `index` takes into account.
    seen: usize,
};

pub const JsMap = struct {
    entries: std.ArrayListUnmanaged(MapEntry) = .empty,
    removals: Removals = .{},
    props: ?*JsObject = null,

    pub fn get(self: *const JsMap, key: Value) ?Value {
        for (self.entries.items) |e| {
            if (e.key.sameValueZero(key)) return e.val;
        }
        return null;
    }

    pub fn set(self: *JsMap, heap: *Heap, key: Value, val: Value) heap_mod.HeapError!void {
        self.setBounded(heap, key, val, std.math.maxInt(usize)) catch |err| switch (err) {
            error.CollectionLimitExceeded => unreachable,
            else => |e| return e,
        };
    }

    pub fn setBounded(
        self: *JsMap,
        heap: *Heap,
        key: Value,
        val: Value,
        max_entries: usize,
    ) CollectionError!void {
        const norm_key = normalizeZero(key);
        for (self.entries.items) |*e| {
            if (e.key.sameValueZero(norm_key)) {
                e.val = val;
                return;
            }
        }
        if (self.entries.items.len >= max_entries) return error.CollectionLimitExceeded;
        try heap.checkGrowth(&self.entries);
        try self.entries.append(heap.alloc(), .{ .key = norm_key, .val = val });
    }

    pub fn clear(self: *JsMap, heap: *Heap) !void {
        try self.removals.note(heap, Removals.all);
        self.entries.items.len = 0;
    }

    pub fn delete(self: *JsMap, heap: *Heap, key: Value) !bool {
        for (self.entries.items, 0..) |e, i| {
            if (e.key.sameValueZero(key)) {
                try self.removals.note(heap, i);
                _ = self.entries.orderedRemove(i);
                return true;
            }
        }
        return false;
    }
};

pub const JsSet = struct {
    items: std.ArrayListUnmanaged(Value) = .empty,
    removals: Removals = .{},
    props: ?*JsObject = null,

    pub fn has(self: *const JsSet, val: Value) bool {
        for (self.items.items) |v| {
            if (v.sameValueZero(val)) return true;
        }
        return false;
    }

    pub fn add(self: *JsSet, heap: *Heap, val: Value) heap_mod.HeapError!void {
        self.addBounded(heap, val, std.math.maxInt(usize)) catch |err| switch (err) {
            error.CollectionLimitExceeded => unreachable,
            else => |e| return e,
        };
    }

    pub fn addBounded(
        self: *JsSet,
        heap: *Heap,
        val: Value,
        max_entries: usize,
    ) CollectionError!void {
        const norm_val = normalizeZero(val);
        if (self.has(norm_val)) return;
        if (self.items.items.len >= max_entries) return error.CollectionLimitExceeded;
        try heap.checkGrowth(&self.items);
        try self.items.append(heap.alloc(), norm_val);
    }

    pub fn clear(self: *JsSet, heap: *Heap) !void {
        try self.removals.note(heap, Removals.all);
        self.items.items.len = 0;
    }

    pub fn delete(self: *JsSet, heap: *Heap, val: Value) !bool {
        for (self.items.items, 0..) |v, i| {
            if (v.sameValueZero(val)) {
                try self.removals.note(heap, i);
                _ = self.items.orderedRemove(i);
                return true;
            }
        }
        return false;
    }
};

pub const JsWeakMap = struct {
    entries: std.ArrayListUnmanaged(MapEntry) = .empty,
    props: ?*JsObject = null,

    pub fn get(self: *const JsWeakMap, key: Value) ?Value {
        if (!key.isObjectLike()) return null;
        for (self.entries.items) |e| {
            if (e.key.strictEquals(key)) return e.val;
        }
        return null;
    }

    pub fn has(self: *const JsWeakMap, key: Value) bool {
        return self.get(key) != null;
    }

    pub fn setBounded(
        self: *JsWeakMap,
        heap: *Heap,
        key: Value,
        val: Value,
        max_entries: usize,
    ) CollectionError!void {
        for (self.entries.items) |*e| {
            if (e.key.strictEquals(key)) {
                e.val = val;
                return;
            }
        }
        if (self.entries.items.len >= max_entries) return error.CollectionLimitExceeded;
        try heap.checkGrowth(&self.entries);
        try self.entries.append(heap.alloc(), .{ .key = key, .val = val });
    }

    pub fn delete(self: *JsWeakMap, key: Value) bool {
        if (!key.isObjectLike()) return false;
        for (self.entries.items, 0..) |e, i| {
            if (e.key.strictEquals(key)) {
                _ = self.entries.orderedRemove(i);
                return true;
            }
        }
        return false;
    }
};

pub const JsWeakSet = struct {
    items: std.ArrayListUnmanaged(Value) = .empty,
    props: ?*JsObject = null,

    pub fn has(self: *const JsWeakSet, val: Value) bool {
        if (!val.isObjectLike()) return false;
        for (self.items.items) |v| {
            if (v.strictEquals(val)) return true;
        }
        return false;
    }

    pub fn addBounded(
        self: *JsWeakSet,
        heap: *Heap,
        val: Value,
        max_entries: usize,
    ) CollectionError!void {
        if (self.has(val)) return;
        if (self.items.items.len >= max_entries) return error.CollectionLimitExceeded;
        try heap.checkGrowth(&self.items);
        try self.items.append(heap.alloc(), val);
    }

    pub fn delete(self: *JsWeakSet, val: Value) bool {
        if (!val.isObjectLike()) return false;
        for (self.items.items, 0..) |v, i| {
            if (v.strictEquals(val)) {
                _ = self.items.orderedRemove(i);
                return true;
            }
        }
        return false;
    }
};
