const std = @import("std");
const heap_mod = @import("../heap.zig");
const object_mod = @import("object.zig");
const keyed_list = @import("keyed_list.zig");
const value = @import("../value.zig");

const Heap = heap_mod.Heap;
const JsObject = object_mod.JsObject;
const KeyedList = keyed_list.KeyedList;
const Value = value.Value;

pub const MapEntry = struct {
    key: Value,
    val: Value,
};

/// The places of what no longer has one in a collection, kept while cursors go through it.
///
/// Script can drop an iterator before its end. So those in iterators only count until
/// the next collection of memory, where each that is still alive calls `renew`. It
/// has seen all removals then, and they can be forgotten.
pub const Removals = struct {
    /// Stands for the removal of everything.
    pub const all = std.math.maxInt(usize);

    places: std.ArrayListUnmanaged(usize) = .empty,
    /// How many there were before `places`.
    forgotten: usize = 0,
    /// Cursors that native code has and closes.
    native: u32 = 0,
    /// Cursors in iterators, counted since collection number `counted_at`.
    iterators: u32 = 0,
    counted_at: u32 = 0,
    /// The number of the last collection when `places` was last looked at.
    noted_at: u32 = 0,

    pub const Reader = enum { native, iterator };

    fn total(self: *const Removals) usize {
        return self.forgotten + self.places.items.len;
    }

    fn forget(self: *Removals) void {
        self.forgotten = self.total();
        self.places.clearRetainingCapacity();
    }

    /// The number of the last collection. Only whether it is another one matters.
    fn timeOf(heap: *const Heap) u32 {
        return @truncate(heap.collections);
    }

    fn iteratorsAt(self: *Removals, now: u32) *u32 {
        if (self.counted_at != now) self.iterators = 0;
        self.counted_at = now;
        return &self.iterators;
    }

    /// The entry at `place` was taken out, and those after it moved.
    pub fn note(self: *Removals, heap: *Heap, place: usize) error{OutOfMemory}!void {
        if (self.isFollowed(heap)) try self.places.append(heap.alloc(), place);
    }

    /// The gaps, which are the places whose hash is 0, are about to be closed.
    pub fn noteGaps(self: *Removals, heap: *Heap, hashes: []const u32, gaps: usize) error{OutOfMemory}!void {
        if (!self.isFollowed(heap)) return;
        try self.places.ensureUnusedCapacity(heap.alloc(), gaps);
        // From the last on, so that none of these places changes before its turn.
        var place = hashes.len;
        while (place > 0) {
            place -= 1;
            if (hashes[place] == 0) self.places.appendAssumeCapacity(place);
        }
    }

    /// Whether a cursor needs to know what is noted now.
    fn isFollowed(self: *Removals, heap: *const Heap) bool {
        const iterators = self.iteratorsAt(timeOf(heap)).*;
        // The first since a collection: only native cursors may not have seen the others.
        if (self.noted_at != timeOf(heap) and self.native == 0) self.forget();
        self.noted_at = timeOf(heap);
        return self.native + iterators > 0;
    }

    /// A cursor at the start. `close` must be called for one of native code.
    pub fn open(self: *Removals, heap: *const Heap, reader: Reader) Cursor {
        switch (reader) {
            .native => self.native += 1,
            .iterator => self.iteratorsAt(timeOf(heap)).* += 1,
        }
        return .{ .seen = self.total() };
    }

    pub fn close(self: *Removals, heap: *const Heap, reader: Reader) void {
        const iterators = self.iteratorsAt(timeOf(heap));
        switch (reader) {
            .native => self.native -= 1,
            .iterator => iterators.* -= 1,
        }
        if (self.native + iterators.* == 0) self.forget();
    }

    /// To be called right after a collection for every iterator that is alive.
    pub fn renew(self: *Removals, heap: *const Heap, cursor: *Cursor) void {
        self.follow(cursor);
        self.iteratorsAt(timeOf(heap)).* += 1;
    }

    /// How many removals `follow` goes through.
    pub fn behind(self: *const Removals, cursor: *const Cursor) usize {
        return self.total() - cursor.seen;
    }

    pub fn follow(self: *const Removals, cursor: *Cursor) void {
        for (self.places.items[cursor.seen - self.forgotten ..]) |place| {
            if (place == all) {
                cursor.index = 0;
            } else if (place < cursor.index) {
                cursor.index -= 1;
            }
        }
        cursor.seen = self.total();
    }
};

/// A place in a Map or Set that moves along when script removes what is before it.
pub const Cursor = struct {
    index: usize = 0,
    /// How many of the removals `index` takes into account.
    seen: usize,
};

pub const JsMap = struct {
    entries: KeyedList(MapEntry) = .{},
    removals: Removals = .{},
    props: ?*JsObject = null,
    realm: u16 = 0,

    pub fn list(self: *JsMap) *KeyedList(MapEntry) {
        return &self.entries;
    }
};

pub const JsSet = struct {
    items: KeyedList(Value) = .{},
    removals: Removals = .{},
    props: ?*JsObject = null,
    realm: u16 = 0,

    pub fn list(self: *JsSet) *KeyedList(Value) {
        return &self.items;
    }
};

pub const JsWeakMap = struct {
    entries: KeyedList(MapEntry) = .{},
    props: ?*JsObject = null,
    realm: u16 = 0,
};

pub const JsWeakSet = struct {
    items: KeyedList(Value) = .{},
    props: ?*JsObject = null,
    realm: u16 = 0,
};
