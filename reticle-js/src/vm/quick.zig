//! Properties and variables for `fast.zig`. All of this gives up, with null or false, as soon as
//! the answer takes more than looking at plain objects, so null does not say that there is none.

const std = @import("std");
const budget = @import("budget.zig");
const key_index = @import("../value/key_index.zig");
const properties = @import("properties.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const JsObject = value.JsObject;
const Property = value.Property;
const Value = value.Value;
const Vm = vm_mod.Vm;

/// More prototypes than nearly all objects have.
const max_objects = 8;

/// `obj[key]`.
pub inline fn read(self: *Vm, obj: Value, key: Value, near: *u16) ?Value {
    if (key != .string) {
        const i = properties.elementIndex(key) orelse return null;
        return switch (obj) {
            .array => |arr| if (i < arr.items.items.len and arr.sparse == null) arr.items.items[i] else null,
            .typed_array => |ta| if (ta.kind.isBigInt()) null else .{ .number = ta.kind.toNumber(ta.at(i) orelse return null) },
            .string => |s| if (i < s.len and s.isAscii()) self.heap.knownChar(s.bytes[i]) else null,
            else => null,
        };
    }
    return named(self, obj, key.string.bytes, near);
}

/// `obj.name`.
pub inline fn named(self: *Vm, obj: Value, name: []const u8, near: *u16) ?Value {
    const start = switch (obj) {
        .object => |o| o,
        .array => |arr| start: {
            if (value.sameKey(name, "length")) return .{ .number = @floatFromInt(arr.items.items.len) };
            if (arr.props != null or !isMethodName(name)) return null;
            break :start self.realmAt(arr.realm).array_proto;
        },
        .string => |s| start: {
            if (value.sameKey(name, "length")) return .{ .number = @floatFromInt(s.len) };
            if (!isMethodName(name)) return null;
            break :start self.realm.string_proto;
        },
        inline .function, .native_fn => |f| return ofFunction(self, f.props orelse return null, name, near),
        else => return null,
    };
    return if (get(self, start, name, near)) |val| val.* else null;
}

/// `obj[key] = val`, and whether that was all.
pub inline fn write(self: *Vm, obj: Value, key: Value, val: Value, near: *u16) bool {
    if (key == .string) {
        if (obj != .object) return false;
        const p = own(self, obj.object, key.string.bytes, near) orelse return false;
        p.val = val;
        return true;
    }
    const i = properties.elementIndex(key) orelse return false;
    switch (obj) {
        .array => |arr| {
            if (i >= arr.items.items.len or arr.frozen or arr.sparse != null) return false;
            arr.items.items[i] = val;
        },
        .typed_array => |ta| {
            if (val != .number or ta.kind.isBigInt()) return false;
            ta.put(i, ta.kind.fromNumber(val.number));
        },
        else => return false,
    }
    return true;
}

/// Whether an array or a string without properties of its own cannot have `name` itself.
inline fn isMethodName(name: []const u8) bool {
    return name.len > 0 and !std.ascii.isDigit(name[0]);
}

/// Whether `obj` has all it has in its properties.
inline fn isPlain(obj: *const JsObject) bool {
    const rare = obj.rare orelse return true;
    return rare.owner == null and (rare.internal == null or rare.internal.?.kind.names == null);
}

/// Whether the texts are the same. Most often `b` is the very text that a search found last time.
inline fn isSame(a: []const u8, b: []const u8) bool {
    return a.len == b.len and (a.ptr == b.ptr or value.sameKey(a, b));
}

/// The own property `key`. `near` is where one of that name was found last.
inline fn ownIn(self: *Vm, obj: *JsObject, key: []const u8, near: *u16) error{LongSearch}!?*Property {
    const items = obj.props.items;
    if (near.* < items.len and isSame(items[near.*].key, key)) return &items[near.*];
    if (items.len > key_index.min_length) {
        var compared: usize = 0;
        const place = obj.locate(key, &compared);
        if (compared >= budget.free_comparisons) {
            // The long way goes on, after a look at the budget.
            self.noteElements(compared / budget.compared_per_element);
            return error.LongSearch;
        }
        const found = place orelse return null;
        near.* = std.math.lossyCast(u16, (@intFromPtr(found) - @intFromPtr(items.ptr)) / @sizeOf(Property));
        return @constCast(found);
    }
    for (items, 0..) |*p, i| if (value.sameKey(p.key, key)) {
        near.* = @intCast(i);
        return p;
    };
    return null;
}

/// The value of a property of `start` or of what it inherits from.
inline fn get(self: *Vm, start: *JsObject, key: []const u8, near: *u16) ?*const Value {
    if (key.len > budget.key_piece) return null;
    var cur: ?*JsObject = start;
    for (0..max_objects) |_| {
        const obj = cur orelse return null;
        // A long search without an index has to be charged for.
        if (!isPlain(obj) or isUnindexed(obj)) return null;
        if (ownIn(self, obj, key, near) catch return null) |p| return if (p.getter == null and p.setter == null and p.lazy == null) &p.val else null;
        cur = obj.proto;
    }
    return null;
}

/// The value of an own property of a function, whose properties are `obj`.
inline fn ofFunction(self: *Vm, obj: *JsObject, key: []const u8, near: *u16) ?Value {
    if (key.len > budget.key_piece or isUnindexed(obj)) return null;
    const p = (ownIn(self, obj, key, near) catch return null) orelse return null;
    return if (p.getter == null and p.setter == null and p.lazy == null) p.val else null;
}

/// The own property `key` of `obj` if it can be assigned to.
inline fn own(self: *Vm, obj: *JsObject, key: []const u8, near: *u16) ?*Property {
    if (key.len > budget.key_piece or obj.frozen or !isPlain(obj) or isUnindexed(obj)) return null;
    const p = (ownIn(self, obj, key, near) catch return null) orelse return null;
    return if (p.writable and p.getter == null and p.setter == null and p.lazy == null) p else null;
}

inline fn isUnindexed(obj: *const JsObject) bool {
    return obj.props.items.len > key_index.min_length and obj.searchLength() > 1;
}

/// The variable `name` in `env` or a scope around it.
pub inline fn variable(self: *const Vm, env: *value.Env, name: []const u8, near: *u16) ?*value.Binding {
    // Then searches are charged for.
    if (self.has_long_scope) return null;
    var cur: ?*value.Env = env;
    while (cur) |scope| : (cur = scope.parent) {
        const items = scope.bindings.items;
        if (near.* < items.len and isSame(items[near.*].name, name)) return &items[near.*];
        for (items, 0..) |*b, i| if (value.sameKey(b.name, name)) {
            near.* = @intCast(i);
            return b;
        };
    }
    return null;
}

/// The property of the global object that is the variable `name`.
pub inline fn global(self: *Vm, name: []const u8, near: *u16) ?*Property {
    const obj = self.realm.global_object;
    const items = obj.props.items;
    if (near.* >= items.len or !isSame(items[near.*].key, name)) {
        const found = self.realm.global_hints.of(name).*;
        if (found >= items.len or name.len > budget.key_piece or !value.sameKey(items[found].key, name)) return null;
        near.* = std.math.lossyCast(u16, found);
        if (near.* != found) return null;
    }
    const p = &items[near.*];
    return if (p.getter == null and p.setter == null and p.lazy == null) p else null;
}

/// A hint is usable without a search only while it still names a plain
/// data property. A missing or stale hint must not charge for a search.
pub fn cachedData(obj: *JsObject, key: []const u8, near: u16) ?Value {
    if (!isPlain(obj) or isUnindexed(obj) or key.len > budget.key_piece or near >= obj.props.items.len) return null;
    const p = &obj.props.items[near];
    if (!isSame(p.key, key) or p.getter != null or p.setter != null or p.lazy != null) return null;
    return p.val;
}
