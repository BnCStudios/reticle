const std = @import("std");
const object_mod = @import("object.zig");
const value = @import("../value.zig");

const JsObject = object_mod.JsObject;
const Value = value.Value;

pub const MapEntry = struct {
    key: Value,
    val: Value,
};

pub const CollectionError = error{
    OutOfMemory,
    CollectionLimitExceeded,
};

fn normalizeZero(v: Value) Value {
    if (v == .number and v.number == 0.0) return .{ .number = 0.0 };
    return v;
}

pub const JsMap = struct {
    entries: std.ArrayListUnmanaged(MapEntry) = .empty,
    props: ?*JsObject = null,

    pub fn get(self: *const JsMap, key: Value) ?Value {
        for (self.entries.items) |e| {
            if (e.key.sameValueZero(key)) return e.val;
        }
        return null;
    }

    pub fn set(self: *JsMap, alloc: std.mem.Allocator, key: Value, val: Value) !void {
        self.setBounded(alloc, key, val, std.math.maxInt(usize)) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.CollectionLimitExceeded => unreachable,
        };
    }

    pub fn setBounded(
        self: *JsMap,
        alloc: std.mem.Allocator,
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
        try self.entries.append(alloc, .{ .key = norm_key, .val = val });
    }

    pub fn delete(self: *JsMap, key: Value) bool {
        for (self.entries.items, 0..) |e, i| {
            if (e.key.sameValueZero(key)) {
                _ = self.entries.orderedRemove(i);
                return true;
            }
        }
        return false;
    }
};

pub const JsSet = struct {
    items: std.ArrayListUnmanaged(Value) = .empty,
    props: ?*JsObject = null,

    pub fn has(self: *const JsSet, val: Value) bool {
        for (self.items.items) |v| {
            if (v.sameValueZero(val)) return true;
        }
        return false;
    }

    pub fn add(self: *JsSet, alloc: std.mem.Allocator, val: Value) !void {
        self.addBounded(alloc, val, std.math.maxInt(usize)) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.CollectionLimitExceeded => unreachable,
        };
    }

    pub fn addBounded(
        self: *JsSet,
        alloc: std.mem.Allocator,
        val: Value,
        max_entries: usize,
    ) CollectionError!void {
        const norm_val = normalizeZero(val);
        if (self.has(norm_val)) return;
        if (self.items.items.len >= max_entries) return error.CollectionLimitExceeded;
        try self.items.append(alloc, norm_val);
    }

    pub fn delete(self: *JsSet, val: Value) bool {
        for (self.items.items, 0..) |v, i| {
            if (v.sameValueZero(val)) {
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
        alloc: std.mem.Allocator,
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
        try self.entries.append(alloc, .{ .key = key, .val = val });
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
        alloc: std.mem.Allocator,
        val: Value,
        max_entries: usize,
    ) CollectionError!void {
        if (self.has(val)) return;
        if (self.items.items.len >= max_entries) return error.CollectionLimitExceeded;
        try self.items.append(alloc, val);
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
