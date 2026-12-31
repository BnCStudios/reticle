//! The Array constructor and `Array.prototype`.
//!
//! As in ECMAScript, the methods work on any object with a length. Real arrays
//! take a shorter way to their elements. A callback, a getter or
//! the conversion of an argument can change the array, so no method keeps a
//! pointer to elements while script can run: each access checks again.

const std = @import("std");
const array_changes = @import("array_changes.zig");
const array_from_async = @import("array_from_async.zig");
const budget = @import("../vm/budget.zig");
const common = @import("common.zig");
const install_fn = @import("install.zig");
const instances = @import("../vm/instances.zig");
const object = @import("object.zig");
const quick = @import("quick.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Error = vm_mod.Error;
const Method = common.Method;
const Value = value.Value;
const Vm = vm_mod.Vm;
const arg = common.arg;
const callbackArg = common.callbackArg;
const getNamed = common.getNamed;
const isArray = common.isArray;
const native = common.native;
const number = common.number;
const relative = common.relative;

pub const max_length = 9007199254740991;

pub fn install(vm: *Vm) Error!void {
    const proto = vm.realm.array_proto;
    const ctor = try install_fn.constructor(vm, "Array", 1, native(construct), proto);
    vm.realm.array_ctor = ctor;
    try install_fn.species(vm, ctor);
    try install_fn.method(vm, ctor.props.?, "isArray", 1, native(isArrayMethod));
    try install_fn.method(vm, ctor.props.?, "from", 1, native(from));
    try install_fn.method(vm, ctor.props.?, "fromAsync", 1, native(array_from_async.fromAsync));
    try install_fn.method(vm, ctor.props.?, "of", 0, native(of));

    const methods = [_]struct { []const u8, u8, value.NativeFnPtr }{
        .{ "at", 1, native(at) },
        .{ "concat", 1, native(concat) },
        .{ "copyWithin", 2, native(array_changes.copyWithin) },
        .{ "entries", 0, native(iterator(.entries)) },
        .{ "every", 1, native(search(.every)) },
        .{ "fill", 1, native(array_changes.fill) },
        .{ "filter", 1, native(filter) },
        .{ "find", 1, native(search(.find)) },
        .{ "findIndex", 1, native(search(.find_index)) },
        .{ "findLast", 1, native(search(.find_last)) },
        .{ "findLastIndex", 1, native(search(.find_last_index)) },
        .{ "flat", 0, native(flat) },
        .{ "flatMap", 1, native(flatMap) },
        .{ "forEach", 1, native(search(.for_each)) },
        .{ "includes", 1, native(includes) },
        .{ "indexOf", 1, native(indexOf) },
        .{ "join", 1, arrayJoin },
        .{ "keys", 0, native(iterator(.keys)) },
        .{ "lastIndexOf", 1, native(lastIndexOf) },
        .{ "map", 1, native(map) },
        .{ "pop", 0, native(array_changes.pop) },
        .{ "push", 1, native(array_changes.push) },
        .{ "reduce", 1, native(reduce(false)) },
        .{ "reduceRight", 1, native(reduce(true)) },
        .{ "reverse", 0, native(array_changes.reverse) },
        .{ "shift", 0, native(array_changes.shift) },
        .{ "slice", 2, native(slice) },
        .{ "some", 1, native(search(.some)) },
        .{ "sort", 1, native(array_changes.sort) },
        .{ "splice", 2, native(array_changes.splice) },
        .{ "toLocaleString", 0, native(toLocaleString) },
        .{ "toReversed", 0, native(array_changes.toReversed) },
        .{ "toSorted", 1, native(array_changes.toSorted) },
        .{ "toSpliced", 2, native(array_changes.toSpliced) },
        .{ "toString", 0, arrayToString },
        .{ "unshift", 1, native(array_changes.unshift) },
        .{ "values", 0, native(iterator(.values)) },
        .{ "with", 2, native(array_changes.with) },
    };
    for (methods) |m| try install_fn.method(vm, proto, m[0], m[1], m[2]);
    quick.install(proto, "pop", quick.pop);
    quick.install(proto, "push", quick.push);
    _ = try proto.defineSymbolProperty(vm.heap.alloc(), vm.sym_iterator, .hidden(proto.get("values").?));
}

// ---- Access to the elements of any object ----

/// ECMA-262 `LengthOfArrayLike`.
pub fn lengthOf(vm: *Vm, obj: Value) Error!usize {
    if (obj == .array) return obj.array.items.items.len;
    const n = try vm.toIntegerOrInfinity(try getNamed(vm, obj, "length"));
    return @intFromFloat(@min(@max(n, 0), max_length));
}

/// Proxies that `charge` follows to the object that is searched.
pub const max_charged_proxies = 32;

/// The lengths of other objects say nothing about their size, so each step over
/// one is charged, with the search through its properties. Arrays pay for their
/// elements when they get them.
fn charge(vm: *Vm, obj: Value) Error!void {
    if (obj == .array) return;
    try vm.chargeBigInt(1);
    var searched = obj;
    for (0..max_charged_proxies) |_| {
        if (searched != .proxy) break;
        searched = searched.proxy.target;
    }
    if (searched == .object) try vm.chargeElements(2 * searched.object.props.items.len);
}

pub fn get(vm: *Vm, obj: Value, i: usize) Error!Value {
    if (obj == .array) if (obj.array.at(i)) |item| return item;
    if (try isBareHole(vm, obj, i)) return .undefined;
    try charge(vm, obj);
    return try vm.getProperty(obj, number(i));
}

/// Whether an array has a hole that no prototype fills.
fn isBareHole(vm: *Vm, obj: Value, i: usize) Error!bool {
    return obj == .array and obj.array.isHole(i) and try vm.isBareHole(obj.array, i);
}

/// The element, or null when the object has no such property.
pub fn getIfPresent(vm: *Vm, obj: Value, i: usize) Error!?Value {
    if (obj == .array) if (obj.array.at(i)) |item| return item;
    if (try isBareHole(vm, obj, i)) return null;
    try charge(vm, obj);
    return if (try vm.hasProperty(obj, number(i))) try vm.getProperty(obj, number(i)) else null;
}

fn setKey(vm: *Vm, obj: Value, key: Value, val: Value) Error!void {
    if (try vm.setPropertyChecked(obj, key, val, obj)) return;
    return vm.throwJsError("TypeError", "Cannot assign to read only property");
}

pub fn set(vm: *Vm, obj: Value, i: usize, val: Value) Error!void {
    if (obj == .array and !obj.array.frozen and i < obj.array.items.items.len and obj.array.specialAt(i) == null and
        (!obj.array.isHole(i) or (obj.array.extensible and try isBareHole(vm, obj, i))))
    {
        return obj.array.put(i, val);
    }
    try charge(vm, obj);
    try setKey(vm, obj, number(i), val);
}

pub fn delete(vm: *Vm, obj: Value, i: usize) Error!void {
    if (obj == .array and (i >= obj.array.items.items.len or obj.array.isHole(i))) return;
    try charge(vm, obj);
    if (try vm.deleteProperty(obj, number(i))) return;
    return vm.throwJsError("TypeError", "Cannot delete property");
}

/// Set an element or, given null, delete it.
pub fn setOrDelete(vm: *Vm, obj: Value, i: usize, val: ?Value) Error!void {
    if (val) |v| try set(vm, obj, i, v) else try delete(vm, obj, i);
}

pub fn setLength(vm: *Vm, obj: Value, len: usize) Error!void {
    // The trap of a proxy can keep the key.
    var length = value.JsString.ascii("length");
    const key = if (obj == .proxy) try vm.heap.newString("length") else &length;
    try setKey(vm, obj, .{ .string = key }, number(len));
}

/// Whether the elements of an array can be moved, added and removed at will.
pub fn isPlain(obj: Value) bool {
    if (obj != .array) return false;
    const a = obj.array;
    return !a.frozen and !a.sealed and a.extensible and !a.length_fixed and a.isDense();
}

pub fn append(vm: *Vm, out: *value.JsArray, val: Value) Error!void {
    if (out.items.items.len >= vm.limits.heap.max_heap_objects) return error.HeapLimitExceeded;
    try out.items.append(vm.heap.alloc(), val);
}

/// ECMA-262 `CreateDataPropertyOrThrow` with an index.
pub fn define(vm: *Vm, out: Value, i: usize, val: Value) Error!void {
    if (isPlain(out) and i == out.array.items.items.len) return try append(vm, out.array, val);
    try vm.defineData(out, number(i), val);
}

fn newArray(vm: *Vm) Error!Value {
    return .{ .array = try vm.heap.newArray() };
}

/// Whether nothing changed what `constructor` and `@@species` of this array say.
fn hasDefaultSpecies(vm: *Vm, obj: Value) Error!bool {
    if (obj != .array or obj.array.props != null) return false;
    const ctor = try vm.findOwn(vm.realm.array_proto, "constructor") orelse return false;
    if (!ctor.val.strictEquals(.{ .native_fn = vm.realm.array_ctor })) return false;
    const species = try vm.findOwnSymbol(vm.realm.array_ctor.props.?, vm.sym_species) orelse return false;
    const getter = species.getter orelse return false;
    return getter == .native_fn and getter.native_fn.func == &common.returnThis;
}

/// ECMA-262 `ArraySpeciesCreate`.
pub fn createLike(vm: *Vm, obj: Value, len: usize) Error!Value {
    const species = try speciesOf(vm, obj) orelse return try newArrayFor(vm, len);
    return try vm.constructValue(species, &.{number(len)});
}

/// The constructor for arrays derived from `obj`, or null for plain arrays.
fn speciesOf(vm: *Vm, obj: Value) Error!?Value {
    if (try hasDefaultSpecies(vm, obj) or !try isArray(vm, obj)) return null;
    const ctor = try getNamed(vm, obj, "constructor");
    if (ctor == .undefined) return null;
    // That of another window makes plain arrays of this one.
    if (ctor == .native_fn and ctor.native_fn == vm.realmOf(ctor).array_ctor) if (vm.realmOf(ctor) != vm.realm) return null;
    const species = if (ctor.isObjectLike()) try common.speciesOf(vm, ctor) orelse return null else ctor;
    if (!species.isConstructor()) return vm.throwJsError("TypeError", "constructor is not a constructor");
    return if (species.strictEquals(.{ .native_fn = vm.realm.array_ctor })) null else species;
}

/// An empty array that is about to get `len` elements and that length.
fn newArrayFor(vm: *Vm, len: usize) Error!Value {
    if (len > std.math.maxInt(u32)) return vm.throwJsError("RangeError", "Invalid array length");
    return try newArray(vm);
}

/// Make room in a new array for the elements of others. Growing step by step takes
/// up to three times the memory, which stays in use.
pub fn reserve(vm: *Vm, out: Value, count: usize) Error!void {
    if (!isPlain(out) or count > vm.limits.heap.max_heap_objects) return;
    try out.array.items.ensureTotalCapacityPrecise(vm.heap.alloc(), count);
}

// ---- Constructor ----

fn construct(vm: *Vm, _: Value, args: []const Value) Error!Value {
    const proto = try instances.instanceProto(vm, instances.takeNewTarget(vm), .array_proto);
    const out = try newArray(vm);
    try instances.setInstanceProto(vm, out, proto);
    if (args.len == 1 and args[0] == .number) {
        _ = try setLengthTo(vm, out.array, try toLength(vm, args[0]));
        return out;
    }
    for (args) |item| try append(vm, out.array, item);
    return out;
}

/// The length `val` stands for.
pub fn toLength(vm: *Vm, val: Value) Error!usize {
    const n = try vm.toNumber(val);
    if (!(n >= 0 and n <= std.math.maxInt(u32) and @trunc(n) == n)) return vm.throwJsError("RangeError", "Invalid array length");
    return @intFromFloat(n);
}

/// Set the length of an array. Elements that appear are missing. Returns false if
/// an element that has to go cannot be deleted; the array then ends with that.
pub fn setLengthTo(vm: *Vm, arr: *value.JsArray, len: usize) Error!bool {
    const old = arr.items.items.len;
    vm.noteElements(@max(len, old) - @min(len, old));
    if (len <= old) {
        var end = len;
        // Nothing can be deleted but holes, which are not there.
        if (arr.sealed or arr.frozen) {
            end = old;
            while (end > len and arr.isHole(end - 1)) end -= 1;
        }
        if (arr.sparse) |s| {
            var it = s.special.iterator();
            while (it.next()) |entry| {
                if (!entry.value_ptr.configurable) end = @max(end, entry.key_ptr.* + 1);
            }
        }
        arr.truncate(@min(end, old));
        return end == len;
    }
    if (len > vm.limits.heap.max_heap_objects) return error.HeapLimitExceeded;
    try arr.grow(vm.heap.alloc(), len);
    return true;
}

fn isArrayMethod(vm: *Vm, _: Value, args: []const Value) Error!Value {
    return .{ .bool_val = try isArray(vm, arg(args, 0)) };
}

/// What `from` and `of` fill: made by `ctor` if that is a constructor.
/// An array, or what `ctor` constructs in its place. An argument is the length to come.
pub fn createWith(vm: *Vm, ctor: Value, args: []const Value) Error!Value {
    if (!ctor.isConstructor() or ctor.strictEquals(.{ .native_fn = vm.realm.array_ctor })) {
        return try newArrayFor(vm, if (args.len > 0) @intFromFloat(args[0].number) else 0);
    }
    return try vm.constructValue(ctor, args);
}

fn from(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
    const items = arg(args, 0);
    const map_fn = arg(args, 1);
    if (map_fn != .undefined and !map_fn.isCallable()) return vm.throwJsError("TypeError", "Map function is not callable");
    if (items.isNullish()) return vm.throwJsError("TypeError", "Value is not iterable");
    const method = try vm.getProperty(items, .{ .symbol = vm.sym_iterator });
    if (!method.isNullish()) {
        if (!method.isCallable()) return vm.throwJsError("TypeError", "Symbol.iterator is not a function");
        const out = try createWith(vm, this_val, &.{});
        var it = try vm.iterateWith(items, method);
        defer it.deinit();
        var i: usize = 0;
        while (try it.next()) |item| : (i += 1) {
            if (i >= vm.limits.heap.max_heap_objects) return error.HeapLimitExceeded;
            addMapped(vm, out, i, item, map_fn, arg(args, 2), items) catch |err| return it.fail(err);
        }
        try setLength(vm, out, i);
        return out;
    }
    const source = try vm.toObject(items);
    const len = try lengthOf(vm, source);
    const out = try createWith(vm, this_val, &.{number(len)});
    for (0..len) |i| try addMapped(vm, out, i, try get(vm, source, i), map_fn, arg(args, 2), source);
    try setLength(vm, out, len);
    return out;
}

fn addMapped(vm: *Vm, out: Value, i: usize, item: Value, map_fn: Value, this_arg: Value, source: Value) Error!void {
    const val = if (map_fn == .undefined) item else try vm.callHolding(.{ out, source }, map_fn, this_arg, &.{ item, number(i) });
    try define(vm, out, i, val);
}

fn of(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
    const out = try createWith(vm, this_val, &.{number(args.len)});
    for (args, 0..) |item, i| try define(vm, out, i, item);
    try setLength(vm, out, args.len);
    return out;
}

// ---- Reading ----

fn at(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
    const obj = try vm.toObject(this_val);
    const i = try common.elementIndex(vm, arg(args, 0), try lengthOf(vm, obj)) orelse return .undefined;
    return try get(vm, obj, i);
}

/// The first `len` elements of an array, if it still has them and none is missing
/// or an accessor.
fn denseItems(obj: Value, len: usize) ?[]Value {
    if (obj != .array or !obj.array.isDense() or obj.array.items.items.len < len) return null;
    return obj.array.items.items[0..len];
}

/// `denseItems` when comparing each with `wanted` takes no longer than a moment.
fn quickItems(obj: Value, len: usize, wanted: Value) ?[]Value {
    return if (Vm.comparedBytes(wanted) <= 64) denseItems(obj, len) else null;
}

fn includes(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
    const obj = try vm.toObject(this_val);
    const len = try lengthOf(vm, obj);
    if (len == 0) return .{ .bool_val = false };
    const start = try relative(vm, arg(args, 1), len, 0);
    const wanted = arg(args, 0);
    if (quickItems(obj, len, wanted)) |items| {
        const found = for (items[start..], start..) |item, i| {
            if (item.sameValueZero(wanted)) break i;
        } else len;
        try vm.chargeSearch(found - start, 0);
        return .{ .bool_val = found < len };
    }
    var i = start;
    defer vm.noteElements(i - start);
    while (i < len) : (i += 1) {
        const item = try get(vm, obj, i);
        // Only numbers have a value that is not equal to itself.
        const same = if (item == .number) item.sameValueZero(wanted) else try vm.strictEqualsCharged(item, wanted);
        if (same) return .{ .bool_val = true };
    }
    return .{ .bool_val = false };
}

fn indexOf(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
    const obj = try vm.toObject(this_val);
    const len = try lengthOf(vm, obj);
    if (len == 0) return .{ .number = -1 };
    const start = try relative(vm, arg(args, 1), len, 0);
    const wanted = arg(args, 0);
    if (quickItems(obj, len, wanted)) |items| {
        const found = for (items[start..], start..) |item, i| {
            if (item.strictEquals(wanted)) break i;
        } else len;
        try vm.chargeSearch(found - start, 0);
        return if (found < len) number(found) else .{ .number = -1 };
    }
    var i = start;
    defer vm.noteElements(i - start);
    while (i < len) : (i += 1) {
        const item = try getIfPresent(vm, obj, i) orelse continue;
        if (try vm.strictEqualsCharged(item, wanted)) return number(i);
    }
    return .{ .number = -1 };
}

fn lastIndexOf(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
    const obj = try vm.toObject(this_val);
    const len = try lengthOf(vm, obj);
    if (len == 0) return .{ .number = -1 };
    const end: f64 = @floatFromInt(len);
    const n = if (args.len > 1) try vm.toIntegerOrInfinity(args[1]) else end - 1;
    const last = if (n < 0) end + n else @min(n, end - 1);
    if (last < 0) return .{ .number = -1 };
    const start = @as(usize, @intFromFloat(last)) + 1;
    var i = start;
    defer vm.noteElements(start - i);
    while (i > 0) {
        i -= 1;
        const item = try getIfPresent(vm, obj, i) orelse continue;
        if (try vm.strictEqualsCharged(item, arg(args, 0))) return number(i);
    }
    return .{ .number = -1 };
}

/// Append `start..end` of an array to another in one go. Returns false when an
/// element is not an ordinary one, or `out` does not simply grow.
fn appendDense(vm: *Vm, out: Value, source: Value, start: usize, end: usize) Error!bool {
    const items = denseItems(source, end) orelse return false;
    if (!isPlain(out) or out.array == source.array) return false;
    if (out.array.items.items.len + (end - start) > vm.limits.heap.max_heap_objects) return error.HeapLimitExceeded;
    try vm.chargeBytes((end - start) * @sizeOf(Value));
    try out.array.items.appendSlice(vm.heap.alloc(), items[start..end]);
    return true;
}

fn slice(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
    const obj = try vm.toObject(this_val);
    const len = try lengthOf(vm, obj);
    const start = try relative(vm, arg(args, 0), len, 0);
    const end = @max(start, try relative(vm, arg(args, 1), len, len));
    const out = try createLike(vm, obj, end - start);
    if (obj == .array) try reserve(vm, out, end - start);
    if (try appendDense(vm, out, obj, start, end)) return out;
    if (obj == .array) vm.noteElements(end - start);
    for (start..end) |i| {
        if (try getIfPresent(vm, obj, i)) |item| try define(vm, out, i - start, item);
    }
    try setLength(vm, out, end - start);
    return out;
}

fn concat(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
    const obj = try vm.toObject(this_val);
    const out = try createLike(vm, obj, 0);
    var total: usize = 0;
    for (0..args.len + 1) |k| {
        const item = if (k == 0) obj else args[k - 1];
        total += if (item == .array) item.array.items.items.len else 1;
    }
    try reserve(vm, out, total);
    var n: usize = 0;
    for (0..args.len + 1) |k| {
        const item = if (k == 0) obj else args[k - 1];
        if (!try isSpreadable(vm, item)) {
            if (n >= max_length) return vm.throwJsError("TypeError", "Array is too long");
            try define(vm, out, n, item);
            n += 1;
            continue;
        }
        const len = try lengthOf(vm, item);
        if (len > max_length - n) return vm.throwJsError("TypeError", "Array is too long");
        if (try appendDense(vm, out, item, 0, len)) {
            n += len;
            continue;
        }
        if (item == .array) vm.noteElements(len);
        for (0..len) |i| {
            if (try getIfPresent(vm, item, i)) |element| try define(vm, out, n + i, element);
        }
        n += len;
    }
    try setLength(vm, out, n);
    return out;
}

fn isSpreadable(vm: *Vm, val: Value) Error!bool {
    if (!val.isObjectLike()) return false;
    const wanted = try vm.getProperty(val, .{ .symbol = vm.sym_is_concat_spreadable });
    return if (wanted == .undefined) try isArray(vm, val) else wanted.isTruthy();
}

fn iterator(comptime what: value.ArrayIterState.What) Method {
    return struct {
        fn call(vm: *Vm, this_val: Value, _: []const Value) Error!Value {
            return try vm.makeIndexIterator(try vm.toObject(this_val), what);
        }
    }.call;
}

/// `Array.prototype.join` for anything but an array.
pub fn joinOther(vm: *Vm, obj: Value, separator: Value) Error!Value {
    const len = try lengthOf(vm, obj);
    const text = if (separator == .undefined) "," else (try vm.valueToString(separator)).bytes;
    var out: std.ArrayListUnmanaged(u8) = .empty;
    defer out.deinit(vm.backing);
    for (0..len) |i| {
        if (i > 0) try out.appendSlice(vm.backing, text);
        try vm.chargeElements(budget.text_cost);
        const item = try get(vm, obj, i);
        if (!item.isNullish()) try out.appendSlice(vm.backing, (try vm.valueToString(item)).bytes);
        if (out.items.len > vm.limits.heap.max_string_bytes) return error.StringLimitExceeded;
    }
    return .{ .string = try vm.heap.newString(out.items) };
}

fn toLocaleString(vm: *Vm, this_val: Value, _: []const Value) Error!Value {
    const obj = try vm.toObject(this_val);
    var out: std.ArrayListUnmanaged(u8) = .empty;
    defer out.deinit(vm.backing);
    for (0..try lengthOf(vm, obj)) |i| {
        if (i > 0) try out.append(vm.backing, ',');
        const item = try get(vm, obj, i);
        if (item.isNullish()) continue;
        const text = try vm.callValue(try getNamed(vm, item, "toLocaleString"), item, &.{});
        try out.appendSlice(vm.backing, (try vm.valueToString(text)).bytes);
        if (out.items.len > vm.limits.heap.max_string_bytes) return error.StringLimitExceeded;
    }
    return .{ .string = try vm.heap.newString(out.items) };
}

// ---- Callbacks ----

const Search = enum { every, find, find_index, find_last, find_last_index, for_each, some };

fn search(comptime what: Search) Method {
    return struct {
        fn call(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
            const obj = try vm.toObject(this_val);
            const len = try lengthOf(vm, obj);
            const callback = try callbackArg(vm, args);
            // The `find` family also visits missing elements, as undefined.
            const finds = switch (what) {
                .find, .find_index, .find_last, .find_last_index => true,
                .every, .for_each, .some => false,
            };
            const backwards = what == .find_last or what == .find_last_index;
            for (0..len) |n| {
                const i = if (backwards) len - 1 - n else n;
                const item = if (finds) try get(vm, obj, i) else try getIfPresent(vm, obj, i) orelse continue;
                const res = (try vm.callHolding(.{ obj, item }, callback, arg(args, 1), &.{ item, number(i), obj })).isTruthy();
                switch (what) {
                    .every => if (!res) return .{ .bool_val = false },
                    .some => if (res) return .{ .bool_val = true },
                    .find, .find_last => if (res) return item,
                    .find_index, .find_last_index => if (res) return number(i),
                    .for_each => {},
                }
            }
            return switch (what) {
                .every => .{ .bool_val = true },
                .some => .{ .bool_val = false },
                .find, .find_last, .for_each => .undefined,
                .find_index, .find_last_index => .{ .number = -1 },
            };
        }
    }.call;
}

fn map(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
    const obj = try vm.toObject(this_val);
    const len = try lengthOf(vm, obj);
    const callback = try callbackArg(vm, args);
    const species = try speciesOf(vm, obj);
    const out = if (species) |ctor| try vm.constructValue(ctor, &.{number(len)}) else try newArrayFor(vm, len);
    if (obj == .array and species == null) try reserve(vm, out, len);
    for (0..len) |i| {
        const item = try getIfPresent(vm, obj, i) orelse continue;
        try define(vm, out, i, try vm.callHolding(.{ obj, out }, callback, arg(args, 1), &.{ item, number(i), obj }));
    }
    // Missing elements at the end; a species chooses its own length.
    if (species == null and out.array.items.items.len < len) try setLength(vm, out, len);
    return out;
}

fn filter(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
    const obj = try vm.toObject(this_val);
    const len = try lengthOf(vm, obj);
    const callback = try callbackArg(vm, args);
    const out = try createLike(vm, obj, 0);
    var kept: usize = 0;
    for (0..len) |i| {
        const item = try getIfPresent(vm, obj, i) orelse continue;
        const res = try vm.callHolding(.{ obj, out, item }, callback, arg(args, 1), &.{ item, number(i), obj });
        if (!res.isTruthy()) continue;
        try define(vm, out, kept, item);
        kept += 1;
    }
    return out;
}

fn reduce(comptime backwards: bool) Method {
    return struct {
        fn call(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
            const obj = try vm.toObject(this_val);
            const len = try lengthOf(vm, obj);
            const callback = try callbackArg(vm, args);
            var acc: ?Value = if (args.len > 1) args[1] else null;
            for (0..len) |n| {
                const i = if (backwards) len - 1 - n else n;
                const item = try getIfPresent(vm, obj, i) orelse continue;
                acc = if (acc) |a| try vm.callHolding(.{obj}, callback, .undefined, &.{ a, item, number(i), obj }) else item;
            }
            return acc orelse return vm.throwJsError("TypeError", "Reduce of empty array with no initial value");
        }
    }.call;
}

const max_flat_depth = 64;

/// ECMA-262 `FlattenIntoArray`; returns the next free index of `out`.
fn flatten(vm: *Vm, out: Value, start: usize, source: Value, len: usize, depth: usize, nesting: usize) Error!usize {
    if (nesting >= max_flat_depth) return vm.throwJsError("RangeError", "Array.prototype.flat nesting too deep");
    // The same array can be nested in itself many times over.
    try vm.chargeElements(4 + if (source == .array) len else 0);
    var n = start;
    for (0..len) |i| {
        const item = try getIfPresent(vm, source, i) orelse continue;
        n = try flattenItem(vm, out, n, item, depth, nesting);
    }
    return n;
}

fn flattenItem(vm: *Vm, out: Value, n: usize, item: Value, depth: usize, nesting: usize) Error!usize {
    if (depth > 0 and try isArray(vm, item)) return try flatten(vm, out, n, item, try lengthOf(vm, item), depth - 1, nesting + 1);
    try define(vm, out, n, item);
    return n + 1;
}

fn flat(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
    const obj = try vm.toObject(this_val);
    const len = try lengthOf(vm, obj);
    const depth = if (arg(args, 0) == .undefined) 1 else try vm.toIntegerOrInfinity(args[0]);
    const out = try createLike(vm, obj, 0);
    _ = try flatten(vm, out, 0, obj, len, @intFromFloat(@min(@max(depth, 0), max_flat_depth)), 0);
    return out;
}

fn flatMap(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
    const obj = try vm.toObject(this_val);
    const len = try lengthOf(vm, obj);
    const callback = try callbackArg(vm, args);
    const out = try createLike(vm, obj, 0);
    var n: usize = 0;
    for (0..len) |i| {
        const item = try getIfPresent(vm, obj, i) orelse continue;
        const mapped = try vm.callHolding(.{ obj, out }, callback, arg(args, 1), &.{ item, number(i), obj });
        n = try flattenItem(vm, out, n, mapped, 1, 0);
    }
    return out;
}

pub fn arrayJoin(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = common.vmFromOpaque(vm_ptr);
    if (this_val != .array) return try joinOther(vm, try vm.toObject(this_val), if (args.len > 0) args[0] else .undefined);
    const arr = this_val.array;
    const sep: []const u8 = if (args.len > 0 and args[0] != .undefined)
        (try vm.valueToString(args[0])).bytes
    else
        ",";

    var buf: std.ArrayListUnmanaged(u8) = .empty;
    defer buf.deinit(vm.backing);
    try vm.joinArray(&buf, arr, sep);
    return .{ .string = try vm.heap.newString(buf.items) };
}

pub fn arrayToString(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = common.vmFromOpaque(vm_ptr);
    if (this_val.isNullish()) return vm.throwJsError("TypeError", "Cannot convert undefined or null to object");
    if (!this_val.isObjectLike()) return try object.objectToString(vm_ptr, null, this_val, &.{});
    const join = try vm.getNamed(this_val, "join");
    if (join.isCallable()) return try vm.callValue(join, this_val, &.{});
    return try object.objectToString(vm_ptr, null, this_val, &.{});
}
