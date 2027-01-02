const std = @import("std");
const classes = @import("classes.zig");
const internal = @import("../value/internal.zig");
const lazy = @import("../builtins/lazy.zig");
const namespaces = @import("../modules/namespaces.zig");
const objects = @import("objects.zig");
const typed_arrays = @import("../builtins/typed_arrays.zig");
const url = @import("../url.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Error = vm_mod.Error;
const Key = objects.Key;
const Value = value.Value;
const Vm = vm_mod.Vm;

/// `arr[i]`, also if that is missing or an accessor.
pub fn elementAt(self: *Vm, arr: *value.JsArray, i: usize) Error!Value {
    if (arr.at(i)) |item| return item;
    if (try self.isBareHole(arr, i)) return .undefined;
    return try self.getProperty(.{ .array = arr }, .{ .number = @floatFromInt(i) });
}

/// Whether element `i` is missing and no prototype has one either.
pub fn isBareHole(self: *Vm, arr: *value.JsArray, i: usize) Error!bool {
    if (i < arr.items.items.len and !arr.isHole(i)) return false;
    const proto = objects.protoOf(self, .{ .array = arr }) orelse return true;
    const found = proto.findIndex(i);
    self.noteElements(found.searched);
    try self.chargeCompared(found.compared);
    return !found.exists;
}

fn readProp(self: *Vm, prop: anytype, receiver: Value) Error!Value {
    const getter = (if (@TypeOf(prop) == *const value.StoredProperty) prop.getter() else prop.getter) orelse return prop.val;
    return if (saysNothing(self, getter, receiver)) .undefined else try self.callValue(getter, receiver, &.{});
}

/// Whether `accessor` is that of `caller` or `arguments`, used on a plain function that
/// is not strict. Pages read those, which do not say who called the function.
fn saysNothing(self: *Vm, accessor: Value, receiver: Value) bool {
    if (accessor != .native_fn or accessor.native_fn != self.realm.throw_type_error or receiver != .function) return false;
    const f = receiver.function;
    return !(f.is_strict or f.is_arrow or f.is_method or f.is_async or f.is_generator);
}

pub fn getSymbolProperty(self: *Vm, obj: Value, sym: *value.JsSymbol) Error!Value {
    return try self.getPropertyWithReceiver(obj, .{ .symbol = sym }, obj);
}

pub fn getProperty(self: *Vm, obj: Value, key_val: Value) Error!Value {
    return try self.getPropertyWithReceiver(obj, key_val, obj);
}

/// `getProperty` for a name that the engine knows.
pub fn getNamed(self: *Vm, obj: Value, name: []const u8) Error!Value {
    if (obj.isNullish()) return self.throwNamedError("TypeError", "Cannot read properties of null or undefined (reading '{s}')", name);
    return try getKey(self, obj, .{ .text = name }, obj);
}

/// What a search along prototypes finds.
const Found = union(enum) {
    none,
    /// Until script runs or the object changes.
    property: *const value.StoredProperty,
    /// Of the `Names` of an object.
    listed: value.Property,
    symbol: *const value.SymbolProperty,
    /// An object that is more than a map of properties. The search goes on there.
    other: Value,
};

/// Search `start` and what it inherits from.
fn search(self: *Vm, start: *const value.JsObject, key: Key) Error!Found {
    var compared: usize = 0;
    var steps: usize = 0;
    var cur: ?*const value.JsObject = start;
    const found: Found = while (cur) |o| : (cur = o.proto) {
        if (o.owner()) |owner| {
            // A native function such as `Function.prototype` can have all it has here.
            if (owner != .native_fn or !owner.native_fn.fields_in_props) break .{ .other = owner };
        }
        switch (key) {
            .text => |text| if (o.locate(text, &compared)) |p| {
                if (p.lazy) |id| {
                    @branchHint(.unlikely);
                    _ = try lazy.fillProperty(self, o, text, id);
                    break .{ .property = o.locate(text, &compared).? };
                }
                break .{ .property = p };
            } else if (internal.namesOf(o)) |names| {
                @branchHint(.unlikely);
                if (try names.get(self, o, text)) |p| break .{ .listed = p };
            },
            .symbol => |sym| if (o.locateSymbol(sym, &compared)) |p| break .{ .symbol = p },
        }
        steps += 1;
    } else .none;
    try self.chargeCompared(compared +| steps);
    return found;
}

fn searchInherited(self: *Vm, obj: Value, key: Key) Error!Found {
    return try search(self, objects.protoOf(self, obj) orelse return .none, key);
}

/// The key as a value again, which the trap of a proxy can keep.
fn keyValue(self: *Vm, key: Key) Error!Value {
    return switch (key) {
        .text => |text| .{ .string = try self.heap.newString(text) },
        .symbol => |sym| .{ .symbol = sym },
    };
}

/// Room for the text of an index.
pub const KeyBuffer = [20]u8;

/// The text of a property key that is not a symbol. That of an index is written
/// to `buf`, as a string object for each would soon use up the heap. Converting
/// other values can run script.
pub fn keyText(self: *Vm, val: Value, buf: *KeyBuffer) Error![]const u8 {
    if (val == .number and val.number >= 0 and val.number < 9007199254740992 and @trunc(val.number) == val.number) {
        return std.fmt.bufPrint(buf, "{d}", .{@as(u64, @intFromFloat(val.number))}) catch unreachable;
    }
    return (try self.valueToString(val)).bytes;
}

/// The index that an element is read or written with, if `val` is one.
pub fn elementIndex(val: Value) ?usize {
    if (val != .number) return null;
    const n = val.number;
    return if (n >= 0 and n < std.math.maxInt(u32) and @trunc(n) == n) @intFromFloat(n) else null;
}

/// ECMA-262 `ToPropertyKey`: a symbol, a string or the number of an element.
/// Converting an object can run script.
pub fn propertyKey(self: *Vm, val: Value) Error!Value {
    if (val == .symbol or val == .string or elementIndex(val) != null) return val;
    const prim = try self.toPrimitive(val, .string);
    return if (prim == .symbol) prim else .{ .string = try self.valueToString(prim) };
}

/// `propertyKey` for a search. `buf` can hold the text, as in `keyText`.
pub fn keyOf(self: *Vm, val: Value, buf: *KeyBuffer) Error!Key {
    if (val == .string) return .{ .text = val.string.bytes };
    if (val == .symbol) return .{ .symbol = val.symbol };
    if (val.isObjectLike()) {
        const prim = try self.toPrimitive(val, .string);
        if (prim == .symbol) return .{ .symbol = prim.symbol };
        return .{ .text = try self.keyText(prim, buf) };
    }
    return .{ .text = try self.keyText(val, buf) };
}

fn throwNullish(self: *Vm, comptime verb: []const u8, comptime doing: []const u8, key: Value) Error {
    const message = "Cannot " ++ verb ++ " properties of null or undefined";
    if (key != .string) return self.throwJsError("TypeError", message);
    return self.throwNamedError("TypeError", message ++ " (" ++ doing ++ " '{s}')", key.string.bytes);
}

pub fn getPropertyWithReceiver(self: *Vm, obj: Value, key_val: Value, receiver: Value) Error!Value {
    if (obj.isNullish()) return throwNullish(self, "read", "reading", key_val);
    if (key_val == .symbol and key_val.symbol.is_private) return try classes.privateGet(self, obj, key_val.symbol);
    if (elementIndex(key_val)) |i| switch (obj) {
        .array => |a| if (a.at(i)) |item| return item,
        .string => |s| if (i < s.len) return try self.unitString(s, i),
        .typed_array => |ta| return try typed_arrays.get(self, ta, i),
        else => {},
    };
    if (obj == .proxy) return try self.proxyGet(obj.proxy, key_val, receiver);
    var buf: KeyBuffer = undefined;
    return try getKey(self, obj, try keyOf(self, key_val, &buf), receiver);
}

/// Tells quickly that the most used kinds of value have no property `key` of their
/// own, which is so for nearly every method.
inline fn hasNoOwn(obj: Value, key: []const u8) bool {
    return switch (obj) {
        .array => |a| a.props == null and !value.sameKey(key, "length") and !startsWithDigit(key),
        .string => !value.sameKey(key, "length") and !startsWithDigit(key),
        .function => |f| f.props == null and !value.sameKey(key, "prototype") and !value.sameKey(key, "name") and !value.sameKey(key, "length"),
        else => false,
    };
}

inline fn startsWithDigit(key: []const u8) bool {
    return key.len > 0 and std.ascii.isDigit(key[0]);
}

fn getKey(self: *Vm, start: Value, key: Key, receiver: Value) Error!Value {
    var obj = start;
    while (true) {
        const found = switch (obj) {
            .proxy => |pr| return try self.proxyGet(pr, try keyValue(self, key), receiver),
            .object => |o| try search(self, o, key),
            else => found: {
                if (key == .text) {
                    if (hasNoOwn(obj, key.text)) break :found try searchInherited(self, obj, key);
                    if (obj == .typed_array) if (try objects.elementKey(self, key.text)) |i| return try typed_arrays.get(self, obj.typed_array, i);
                    if (try objects.slotValue(self, obj, key.text)) |v| return v;
                }
                if (try objects.ownByKey(self, obj, key)) |p| return try readProp(self, p, receiver);
                break :found try searchInherited(self, obj, key);
            },
        };
        obj = switch (found) {
            .none => return .undefined,
            inline .property, .symbol, .listed => |p| return try readProp(self, p, receiver),
            .other => |other| other,
        };
    }
}

pub fn setProperty(self: *Vm, obj: Value, key_val: Value, val: Value) Error!void {
    _ = try self.setPropertyChecked(obj, key_val, val, obj);
}

/// `[[Set]]`. Returns false when the property cannot be written.
pub fn setPropertyChecked(self: *Vm, obj: Value, key_val: Value, val: Value, receiver: Value) Error!bool {
    if (obj.isNullish()) return throwNullish(self, "set", "setting", key_val);
    if (key_val == .symbol and key_val.symbol.is_private) {
        try classes.privateSet(self, obj, key_val.symbol, val);
        return true;
    }
    if (obj == .proxy) return try self.proxySet(obj.proxy, key_val, val, receiver);
    var buf: KeyBuffer = undefined;
    const key = try keyOf(self, key_val, &buf);
    const on_itself = obj.isObjectLike() and obj.strictEquals(receiver);
    if (on_itself and key == .text) {
        if (internal.changeOf(obj)) |change| {
            try change.set(self, obj.object, key.text, val);
            return true;
        }
        if (try objects.isListed(self, obj, key.text)) return false;
    }
    if (on_itself and key == .text) {
        if (try setQuickly(self, obj, key.text, val)) |done| return done;
    }

    var holder = obj;
    var is_own = true;
    const found: ?value.Property = while (true) {
        if (holder == .proxy) return try self.proxySet(holder.proxy, try keyValue(self, key), val, receiver);
        if (namespaces.is(holder)) return false;
        if (holder == .typed_array and key == .text) if (try objects.elementKey(self, key.text)) |i| {
            if (holder.strictEquals(receiver)) {
                // The conversion can run script that shortens the array.
                holder.typed_array.put(i, try typed_arrays.toBits(self, holder.typed_array.kind, val));
                return true;
            }
            if (i >= holder.typed_array.len()) return true;
        };
        if (try objects.ownByKey(self, holder, key)) |p| break p;
        is_own = false;
        if (key == .text and try objects.slotValue(self, holder, key.text) != null) return false;
        switch (try searchInherited(self, holder, key)) {
            .none => break null,
            .property => |p| break p.whole(),
            .listed => |p| break p,
            .symbol => |p| break objects.ofSymbol(p.*),
            .other => |other| holder = other,
        }
    };
    if (found) |p| {
        if (p.isAccessor()) {
            const setter = p.setter orelse return false;
            if (setter == .undefined) return false;
            if (!saysNothing(self, setter, receiver)) _ = try self.callValue(setter, receiver, &.{val});
            return true;
        }
        if (!p.writable) return false;
    }
    if (!receiver.isObjectLike()) return false;
    const change: value.PropDescriptorInput = .{ .has_value = true, .val = val };
    if (on_itself and is_own) return try define(self, receiver, key, change);
    if (!on_itself) if (try getOwn(self, receiver, key)) |p| {
        return if (p.isAccessor() or !p.writable) false else try define(self, receiver, key, change);
    };
    if (receiver == .object and key == .text and internal.changeOf(receiver) == null) {
        const o = receiver.object;
        if (!o.extensible) return false;
        if (!on_itself and try objects.isListed(self, receiver, key.text)) return false;
        try o.append(self.heap.alloc(), .{ .key = try self.heap.alloc().dupe(u8, key.text), .val = val });
        return true;
    }
    return try define(self, receiver, key, .assigned(val));
}

fn getOwn(self: *Vm, obj: Value, key: Key) Error!?value.Property {
    return if (obj == .proxy) try objects.getOwnProperty(self, obj, try keyValue(self, key)) else try objects.ownByKey(self, obj, key);
}

fn define(self: *Vm, obj: Value, key: Key, desc: value.PropDescriptorInput) Error!bool {
    if (obj == .proxy) return try objects.defineOwnProperty(self, obj, try keyValue(self, key), desc);
    return try objects.defineByKey(self, obj, key, desc);
}

/// ECMA-262 `CreateDataProperty`.
pub fn createData(self: *Vm, obj: Value, key: Value, val: Value) Error!bool {
    return try objects.defineOwnProperty(self, obj, key, .assigned(val));
}

/// What a write to an object itself most often does. Null when it takes a look at
/// more than the object.
fn setQuickly(self: *Vm, obj: Value, key: []const u8, val: Value) Error!?bool {
    switch (obj) {
        .object => |o| {
            var compared: usize = 0;
            const own = o.locate(key, &compared);
            try self.chargeCompared(compared);
            if (own) |p| return if (o.replace(p, val)) true else null;
            if (o.proto) |proto| if (try search(self, proto, .{ .text = key }) != .none) return null;
            if (!o.extensible) return false;
            try o.append(self.heap.alloc(), .{ .key = try self.heap.keepName(key), .val = val });
            return true;
        },
        .array => |arr| if (objects.arrayIndex(key)) |idx| {
            const len = arr.items.items.len;
            if (arr.frozen or arr.specialAt(idx) != null) return null;
            if (idx < len and !arr.isHole(idx)) {
                arr.items.items[idx] = val;
                return true;
            }
            if (!arr.extensible or (idx >= len and arr.length_fixed) or !try self.isBareHole(arr, idx)) return null;
            if (idx >= self.limits.heap.max_heap_objects) return error.HeapLimitExceeded;
            if (idx == len) {
                try arr.items.append(self.heap.alloc(), val);
                return true;
            }
            if (idx > len) try arr.grow(self.heap.alloc(), idx + 1);
            arr.put(idx, val);
            return true;
        },
        .url => |u| {
            const href = std.mem.eql(u8, key, "href");
            const part = std.meta.stringToEnum(url.record.Part, key);
            if (!href and part == null) return null;
            const s = (try self.toUsvString(val)).bytes;
            try self.chargeElements(s.len);
            var scratch = std.heap.ArenaAllocator.init(self.backing);
            defer scratch.deinit();
            const arena = scratch.allocator();
            var next = u.record;
            if (href) {
                next = url.record.parse(arena, s, null) catch |err| switch (err) {
                    error.OutOfMemory => return error.OutOfMemory,
                    error.InvalidUrl => return self.throwJsError("TypeError", "Invalid URL"),
                };
            } else try next.set(arena, part.?, s);
            const alloc = self.heap.alloc();
            try self.chargeElements(next.cloneBytes());
            if (href or part == .search) {
                const parsed = url.parseQueryBody(arena, next.query orelse "") catch |err| switch (err) {
                    error.OutOfMemory => return error.OutOfMemory,
                    else => return false,
                };
                var entries: @TypeOf(u.search_params.entries) = try .initCapacity(alloc, parsed.len);
                for (parsed) |p| entries.appendAssumeCapacity(.{
                    .key = try alloc.dupe(u8, p.key),
                    .val = try alloc.dupe(u8, p.val),
                });
                u.record = try next.clone(alloc);
                u.search_params.entries = entries;
                u.search_params.changed = false;
            } else {
                u.record = try next.clone(alloc);
            }
            return true;
        },
        else => {},
    }
    return null;
}

pub fn hasProperty(self: *Vm, start: Value, key_val: Value) Error!bool {
    if (key_val == .symbol and key_val.symbol.is_private) return try classes.privateHas(self, start, key_val.symbol);
    if (start == .proxy) return try self.proxyHas(start.proxy, key_val);
    var buf: KeyBuffer = undefined;
    const key = try keyOf(self, key_val, &buf);
    var obj = start;
    while (true) {
        const found = switch (obj) {
            .proxy => |pr| return try self.proxyHas(pr, try keyValue(self, key)),
            .object => |o| try search(self, o, key),
            else => found: {
                if (key == .text) {
                    if (obj == .typed_array) if (try objects.elementKey(self, key.text)) |i| return i < obj.typed_array.len();
                    if (try objects.slotValue(self, obj, key.text) != null) return true;
                }
                if (try objects.ownByKey(self, obj, key) != null) return true;
                break :found try searchInherited(self, obj, key);
            },
        };
        obj = switch (found) {
            .none => return false,
            .property, .symbol, .listed => return true,
            .other => |other| other,
        };
    }
}

pub fn deleteProperty(self: *Vm, obj: Value, key_val: Value) Error!bool {
    if (obj == .proxy) return try self.proxyDeleteProperty(obj.proxy, key_val);
    if (obj.isNullish()) return self.throwJsError("TypeError", "Cannot convert undefined or null to object");
    var buf: KeyBuffer = undefined;
    switch (try keyOf(self, key_val, &buf)) {
        .text => |text| return try objects.deleteOwn(self, obj, text),
        .symbol => |sym| {
            const pr = objects.props(obj) orelse return true;
            try self.chargeSearch(pr.symbol_props.items.len, 0);
            return pr.deleteSymbol(sym);
        },
    }
}

pub fn ownKeys(self: *Vm, obj: Value) Error!*value.JsArray {
    if (obj == .proxy) return try self.proxyOwnKeys(obj.proxy);
    const out = try self.heap.newArray();
    try objects.ownKeys(self, obj, out);
    return out;
}
