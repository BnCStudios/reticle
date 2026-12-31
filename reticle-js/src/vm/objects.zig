//! Own properties and prototypes of every kind of object value.
//!
//! Only `.object` values are plain property maps. The other kinds keep their
//! state in dedicated structs and carry a `props` object for whatever script adds
//! to them, created on first use. This file is the one place that knows how the
//! two combine, so every built-in sees the same properties.

const std = @import("std");
const arrays = @import("../builtins/arrays.zig");
const budget = @import("budget.zig");
const bytecode = @import("../bytecode.zig");
const errors_mod = @import("errors.zig");
const internal = @import("../value/internal.zig");
const key_index = @import("../value/key_index.zig");
const namespaces = @import("../modules/namespaces.zig");
const properties = @import("properties.zig");
const proxy = @import("proxy.zig");
const Realm = @import("../realm.zig").Realm;
const typed_arrays = @import("../builtins/typed_arrays.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Value = value.Value;
const JsObject = value.JsObject;
const Property = value.Property;
const Vm = vm_mod.Vm;
const Error = vm_mod.Error;

/// The prototype values of this kind start with, before script changes it.
fn intrinsicProto(vm: *const Vm, val: Value) ?*JsObject {
    const realm = vm.realmOf(val);
    return switch (val) {
        .undefined, .null_val, .proxy => null,
        .bool_val => realm.boolean_proto,
        .number => realm.number_proto,
        .bigint => realm.bigint_proto,
        .string => realm.string_proto,
        .symbol => realm.symbol_proto,
        .object => |o| o.proto,
        .array => realm.array_proto,
        .function => |f| functionProto(realm, f),
        .native_fn => realm.function_proto,
        .map => realm.map_proto,
        .set => realm.set_proto,
        .promise => realm.promise_proto,
        .regexp => realm.regexp_proto,
        .url => realm.url_proto,
        .url_search_params => realm.url_search_params_proto,
        .array_buffer => |ab| if (ab.is_shared) realm.shared_array_buffer_proto else realm.array_buffer_proto,
        .data_view => realm.data_view_proto,
        .typed_array => |ta| realm.typed_array_protos.get(ta.kind),
        .text_encoder => realm.text_encoder_proto,
        .text_decoder => realm.text_decoder_proto,
        .weak_map => realm.weak_map_proto,
        .weak_set => realm.weak_set_proto,
        inline .generator, .async_generator => |g| g.proto,
        .err => |e| errors_mod.errorProtoIn(realm, e.name),
    };
}

fn functionProto(realm: *const Realm, f: *const value.JsFunction) *JsObject {
    if (f.is_generator) return if (f.is_async) realm.async_generator_function_proto else realm.generator_function_proto;
    return if (f.is_async) realm.async_function_proto else realm.function_proto;
}

/// The object holding the ordinary own properties of `val`, if there is one yet.
pub fn props(val: Value) ?*JsObject {
    return switch (val) {
        .undefined, .null_val, .bool_val, .number, .bigint, .string, .symbol => null,
        .object => |o| o,
        inline else => |p| p.props,
    };
}

/// The prototype of anything but a proxy.
pub fn protoOf(vm: *const Vm, val: Value) ?*JsObject {
    if (val == .object) return val.object.proto;
    if (props(val)) |pr| {
        // Embedders give the properties of a function `Object.prototype`, which
        // stands for the usual prototype of the kind.
        if (pr.proto != vm.realmOf(val).object_proto or pr.owner() != null) return pr.proto;
    }
    return intrinsicProto(vm, val);
}

/// `[[GetPrototypeOf]]`.
pub fn getProto(vm: *Vm, val: Value) Error!?*JsObject {
    return if (val == .proxy) try proxy.getProto(vm, val.proxy) else protoOf(vm, val);
}

/// `[[SetPrototypeOf]]`. Returns false when the object does not allow it.
pub fn setProto(vm: *Vm, val: Value, proto: ?*JsObject) Error!bool {
    if (val == .proxy) return try vm.proxySetProto(val.proxy, proto);
    if (protoOf(vm, val) == proto) return true;
    const pr = try ensureProps(vm, val) orelse return true;
    if (val == .array and !val.array.extensible) return false;
    // That of `Object.prototype` never changes.
    if (!pr.extensible or pr == vm.realmAt(pr.realm).object_proto) return false;
    var cur = proto;
    while (cur) |p| : (cur = p.proto) {
        vm.noteElements(1);
        if (p == pr) return false;
        if (p.owner()) |owner| if (owner == .proxy) break;
    }
    pr.proto = proto;
    return true;
}

/// Like `props`, but creates the object. Null only for primitives.
/// The built-in fields of functions and errors are then ordinary properties, so
/// that script can change, delete and list them.
pub fn ensureProps(vm: *Vm, val: Value) Error!?*JsObject {
    switch (val) {
        .undefined, .null_val, .bool_val, .number, .bigint, .string, .symbol => return null,
        .object => |o| return o,
        .function => |f| {
            if (!f.fields_in_props) try defineFunctionFields(vm, val, f, f.param_count);
            return f.props.?;
        },
        .native_fn => |nf| {
            if (!nf.fields_in_props) try defineFunctionFields(vm, val, nf, nf.length);
            return nf.props.?;
        },
        .err => |e| {
            if (e.props == null) {
                const alloc = vm.heap.alloc();
                const pr = try vm.heap.newObject(intrinsicProto(vm, val));
                (try pr.ensureRare(alloc)).owner = val;
                if (vm.isUnlistedErrorName(e.name)) try pr.defineHidden(alloc, "name", .{ .string = try vm.heap.newString(e.name) });
                if (e.message.len > 0) try pr.defineHidden(alloc, "message", .{ .string = try vm.heap.newString(e.message) });
                if (e.cause) |cause| try pr.defineHidden(alloc, "cause", cause);
                if (e.errors) |errors| try pr.defineHidden(alloc, "errors", .{ .array = errors });
                e.props = pr;
            }
            return e.props.?;
        },
        inline else => |p| {
            if (p.props == null) {
                p.props = try vm.heap.newObject(intrinsicProto(vm, val));
                (try p.props.?.ensureRare(vm.heap.alloc())).owner = val;
                if (val == .array) p.props.?.extensible = val.array.extensible;
            }
            return p.props.?;
        },
    }
}

/// The object holding the own properties of a function, without its built-in
/// fields: enough to add to it or inherit from it.
pub fn functionProps(vm: *Vm, val: Value) Error!*JsObject {
    const slot = switch (val) {
        .function => |f| &f.props,
        .native_fn => |nf| &nf.props,
        else => unreachable,
    };
    if (slot.* == null) slot.* = try vm.heap.newObject(intrinsicProto(vm, val));
    if (slot.*.?.proto == vm.realmOf(val).object_proto and slot.*.?.owner() == null) slot.*.?.proto = intrinsicProto(vm, val);
    (try slot.*.?.ensureRare(vm.heap.alloc())).owner = val;
    return slot.*.?;
}

fn defineFunctionFields(vm: *Vm, val: Value, f: anytype, length: u16) Error!void {
    const alloc = vm.heap.alloc();
    const pr = try functionProps(vm, val);
    const name = try vm.heap.newString(f.name);
    var fields: [2]value.StoredProperty = .{
        .{ .key = "length", .val = .{ .number = @floatFromInt(length) }, .writable = false, .enumerable = false },
        .{ .key = "name", .val = .{ .string = name }, .writable = false, .enumerable = false },
    };
    // A static member of a class can already have taken the name.
    var kept: usize = 0;
    for (fields) |field| {
        if (pr.getOwnProp(field.key) != null) continue;
        fields[kept] = field;
        kept += 1;
    }
    try pr.insert(alloc, 0, fields[0..kept]);
    f.fields_in_props = true;
}

/// Give a function a `prototype` that is not an object.
pub fn dropPrototype(vm: *Vm, f: *value.JsFunction, val: Value) Error!bool {
    return try storePrototype(vm, f, val, true);
}

/// Keep `prototype` as an ordinary property, which can be read-only.
pub fn storePrototype(vm: *Vm, f: *value.JsFunction, val: Value, writable: bool) Error!bool {
    if (f.is_class) return false;
    const pr = (try ensureProps(vm, .{ .function = f })).?;
    f.prototype = null;
    // It follows `length` and `name`.
    try pr.insert(vm.heap.alloc(), @min(2, pr.props.items.len), &.{.{ .key = "prototype", .val = val, .writable = writable, .enumerable = false, .configurable = false }});
    return true;
}

fn dataProp(key: []const u8, val: Value, writable: bool, enumerable: bool, configurable: bool) Property {
    return .{ .key = key, .val = val, .writable = writable, .enumerable = enumerable, .configurable = configurable };
}

/// An array index: a decimal integer with no sign and no leading zero.
pub fn arrayIndex(key: []const u8) ?usize {
    if (key.len == 0 or key.len > 10 or (key[0] == '0' and key.len > 1)) return null;
    var n: usize = 0;
    for (key) |ch| {
        if (ch < '0' or ch > '9') return null;
        n = n * 10 + (ch - '0');
    }
    return if (n < std.math.maxInt(u32)) n else null;
}

/// The element of a typed array that `key` stands for. Every canonical number is
/// one: those that are not an index, such as "-0" and "1.5", are past the end.
pub fn elementKey(vm: *Vm, key: []const u8) Error!?usize {
    if (arrayIndex(key)) |i| return i;
    if (key.len == 0) return null;
    try vm.chargeText(key.len);
    switch (key[0]) {
        '0'...'9', '-', 'I', 'N' => {},
        else => return null,
    }
    const past_end = std.math.maxInt(usize);
    if (std.mem.eql(u8, key, "-0")) return past_end;
    const text = try value.formatNumberAlloc(vm.backing, value.numbers.parse(key));
    defer vm.backing.free(text);
    return if (std.mem.eql(u8, text, key)) past_end else null;
}

/// A property key that is not converted any more.
pub const Key = union(enum) {
    text: []const u8,
    symbol: *value.JsSymbol,
};

/// `[[GetOwnProperty]]`. The `key` of the result says nothing.
pub fn getOwnProperty(vm: *Vm, val: Value, key_val: Value) Error!?Property {
    if (val == .proxy) return try proxy.getOwn(vm, val.proxy, try vm.propertyKey(key_val));
    var buf: Vm.KeyBuffer = undefined;
    return try ownByKey(vm, val, try properties.keyOf(vm, key_val, &buf));
}

/// `getOwnProperty` of anything but a proxy.
pub fn ownByKey(vm: *Vm, val: Value, key: Key) Error!?Property {
    switch (key) {
        .text => |text| return try ownProperty(vm, val, text),
        .symbol => |sym| {
            const p = try vm.findOwnSymbol(props(val) orelse return null, sym) orelse return null;
            return ofSymbol(p);
        },
    }
}

pub fn ofSymbol(p: value.SymbolProperty) Property {
    return .{ .key = "", .val = p.val, .getter = p.getter, .setter = p.setter, .writable = p.writable, .enumerable = p.enumerable, .configurable = p.configurable };
}

/// The own property of `val` named `key`, for any value but a proxy.
pub fn ownProperty(vm: *Vm, val: Value, key: []const u8) Error!?Property {
    switch (val) {
        .array => |a| {
            if (arrayIndex(key)) |i| {
                if (a.specialAt(i)) |special| {
                    var p = special.*;
                    p.key = key;
                    if (a.frozen) p.writable = false;
                    if (a.frozen or a.sealed) p.configurable = false;
                    return p;
                }
                if (a.at(i)) |item| return dataProp(key, item, !a.frozen, true, !a.frozen and !a.sealed);
            } else if (std.mem.eql(u8, key, "length")) {
                return dataProp(key, .{ .number = @floatFromInt(a.items.items.len) }, !a.frozen and !a.length_fixed, false, false);
            }
        },
        .string => |s| {
            if (arrayIndex(key)) |i| {
                if (i < s.len) return dataProp(key, try vm.unitString(s, i), false, true, false);
            } else if (std.mem.eql(u8, key, "length")) {
                return dataProp(key, .{ .number = @floatFromInt(s.len) }, false, false, false);
            }
        },
        .typed_array => |ta| if (try elementKey(vm, key)) |i| {
            const bits = ta.at(i) orelse return null;
            return dataProp(key, try typed_arrays.fromBits(vm, ta.kind, bits), true, true, true);
        },
        .function => |f| if (value.sameKey(key, "prototype")) {
            if (f.prototype) |proto| return dataProp(key, proto.asValue(), !f.is_class, false, false);
        },
        else => {},
    }
    if (props(val)) |pr| {
        if (try vm.findOwn(pr, key)) |p| return if (namespaces.is(val)) try namespaces.dataProperty(vm, p) else p;
        if (internal.namesOf(pr)) |names| return try names.get(vm, pr, key);
    }
    // What becomes an ordinary property when script changes something.
    const field: ?Value = switch (val) {
        .function => |f| if (f.fields_in_props) null else try functionField(vm, key, f.name, f.param_count),
        .native_fn => |nf| if (nf.fields_in_props) null else try functionField(vm, key, nf.name, nf.length),
        .err => |e| if (e.props == null) try errorField(vm, key, e) else null,
        else => null,
    };
    return dataProp(key, field orelse return null, val == .err, false, true);
}

/// Whether script cannot write to `key` as it belongs to the `Names` of `val`.
pub fn isListed(vm: *Vm, val: Value, key: []const u8) Error!bool {
    if (val != .object) return false;
    const names = internal.namesOf(val.object) orelse return false;
    if (names.change != null) return false;
    if (arrayIndex(key) != null) return true;
    return try vm.findOwn(val.object, key) == null and try names.get(vm, val.object, key) != null;
}

inline fn functionField(vm: *Vm, key: []const u8, name: []const u8, length: u16) Error!?Value {
    if (value.sameKey(key, "name")) return .{ .string = try vm.heap.newString(name) };
    return if (value.sameKey(key, "length")) .{ .number = @floatFromInt(length) } else null;
}

fn errorField(vm: *Vm, key: []const u8, e: *const value.JsError) Error!?Value {
    if (std.mem.eql(u8, key, "message")) return if (e.message.len > 0) .{ .string = try vm.heap.newString(e.message) } else null;
    if (std.mem.eql(u8, key, "name")) return if (vm.isUnlistedErrorName(e.name)) .{ .string = try vm.heap.newString(e.name) } else null;
    if (std.mem.eql(u8, key, "cause")) return e.cause;
    if (std.mem.eql(u8, key, "errors")) return if (e.errors) |errors| .{ .array = errors } else null;
    return null;
}

fn defineElement(vm: *Vm, a: *value.JsArray, i: usize, key: []const u8, desc: value.PropDescriptorInput) Error!bool {
    const cur = try ownProperty(vm, .{ .array = a }, key);
    if (cur == null) {
        if (!a.extensible or a.sealed or a.frozen) return false;
        if (i >= a.items.items.len and a.length_fixed) return false;
        if (i >= vm.limits.heap.max_heap_objects) return error.HeapLimitExceeded;
    }
    var merged = value.mergeElement(cur, key, desc) orelse return false;
    // The place in the array says it, and the text is not kept.
    merged.key = "";
    if (a.frozen) return true;
    if (i >= a.items.items.len) try a.grow(vm.heap.alloc(), i + 1);
    if (merged.isAccessor() or !merged.writable or !merged.enumerable or !(merged.configurable or a.sealed)) {
        try a.putSpecial(vm.heap.alloc(), i, merged);
    } else {
        a.put(i, merged.val);
    }
    return true;
}

/// ECMA-262 `ArraySetLength`.
fn defineLength(vm: *Vm, a: *value.JsArray, desc: value.PropDescriptorInput) Error!bool {
    var ok = true;
    if (desc.has_value) {
        const len = if (desc.val.isObjectLike()) len: {
            // The standard converts it twice, and wants the same both times.
            const first: u32 = @bitCast((Value{ .number = try vm.toNumber(desc.val) }).toInt32());
            if (try vm.toNumber(desc.val) != @as(f64, @floatFromInt(first))) return vm.throwJsError("RangeError", "Invalid array length");
            break :len first;
        } else try arrays.toLength(vm, desc.val);
        if (desc.isAccessor() or (desc.has_configurable and desc.configurable) or (desc.has_enumerable and desc.enumerable)) return false;
        const fixed = a.length_fixed or a.frozen;
        if (fixed and ((desc.has_writable and desc.writable) or len != a.items.items.len)) return false;
        ok = try arrays.setLengthTo(vm, a, len);
    } else {
        if (desc.isAccessor() or (desc.has_configurable and desc.configurable) or (desc.has_enumerable and desc.enumerable)) return false;
        if ((a.length_fixed or a.frozen) and desc.has_writable and desc.writable) return false;
    }
    if (desc.has_writable and !desc.writable) a.length_fixed = true;
    return ok;
}

/// `[[DefineOwnProperty]]`.
pub fn defineOwnProperty(vm: *Vm, val: Value, key_val: Value, desc: value.PropDescriptorInput) Error!bool {
    if (val == .proxy) return try proxy.defineOwn(vm, val.proxy, try vm.propertyKey(key_val), desc);
    var buf: Vm.KeyBuffer = undefined;
    return try defineByKey(vm, val, try properties.keyOf(vm, key_val, &buf), desc);
}

/// An object with the values on top of the stack, which it takes from there.
pub fn newRecord(vm: *Vm, record: *bytecode.Record) Error!*value.JsObject {
    if (!record.is_made) {
        for (record.names, record.keys) |name, *key| key.* = (try vm.heap.newName(name)).bytes;
        record.is_made = true;
    }
    const at = vm.stack.items.len - record.keys.len;
    vm.noteParts(budget.record_member_parts * record.keys.len);
    const obj = try vm.heap.newObject(vm.realm.object_proto);
    try obj.props.ensureTotalCapacityPrecise(vm.heap.alloc(), record.room);
    for (record.keys, vm.stack.items[at..]) |key, val| obj.props.appendAssumeCapacity(.{ .key = key, .val = val });
    vm.stack.items.len = at;
    return obj;
}

/// Give an object that is being made one more property. False when it has to go the long way.
pub fn addMember(vm: *Vm, obj: *value.JsObject, key: []const u8, val: Value) Error!bool {
    const members = obj.props.items;
    if (obj.rare != null or !obj.extensible or members.len >= key_index.min_length or key.len > budget.key_piece) return false;
    for (members) |*p| if (value.sameKey(p.key, key)) return false;
    try vm.chargeSearch(members.len, key.len);
    try obj.append(vm.heap.alloc(), .{ .key = try vm.heap.keepName(key), .val = val });
    return true;
}

/// `defineOwnProperty` of anything but a proxy.
pub fn defineByKey(vm: *Vm, val: Value, any_key: Key, desc: value.PropDescriptorInput) Error!bool {
    if (any_key == .text and namespaces.is(val)) return try namespaces.define(vm, val, any_key.text, desc);
    // A read-only property compares the value with its own.
    if (desc.has_value) try vm.chargeBytes(Vm.comparedBytes(desc.val));
    const key = switch (any_key) {
        .text => |text| text,
        .symbol => |sym| {
            const pr = try ensureProps(vm, val) orelse return false;
            try vm.chargeSearch(pr.symbol_props.items.len, 0);
            return try pr.defineSymbolProperty(vm.heap.alloc(), sym, desc);
        },
    };
    if (try isListed(vm, val, key)) return false;
    if (internal.changeOf(val)) |change| {
        if (!desc.isData()) return false;
        try change.set(vm, val.object, key, desc.val);
        return true;
    }
    switch (val) {
        .array => |a| {
            if (arrayIndex(key)) |i| return try defineElement(vm, a, i, key, desc);
            if (std.mem.eql(u8, key, "length")) return try defineLength(vm, a, desc);
        },
        .typed_array => |ta| if (try elementKey(vm, key)) |i| {
            if (i >= ta.len() or desc.isAccessor()) return false;
            if (desc.has_configurable and !desc.configurable) return false;
            if (desc.has_enumerable and !desc.enumerable) return false;
            if (desc.has_writable and !desc.writable) return false;
            // The conversion can run script that shortens the array.
            if (desc.has_value) ta.put(i, try typed_arrays.toBits(vm, ta.kind, desc.val));
            return true;
        },
        .function => |f| if (std.mem.eql(u8, key, "prototype") and f.prototype != null) {
            if (desc.isAccessor() or desc.configurable or desc.enumerable) return false;
            const old = f.prototype.?;
            if (f.is_class) return !desc.writable and (!desc.has_value or try ensureProps(vm, desc.val) == old);
            const val_now = if (desc.has_value) desc.val else old.asValue();
            if (desc.has_writable and !desc.writable) return try storePrototype(vm, f, val_now, false);
            f.prototype = try ensureProps(vm, val_now) orelse return try storePrototype(vm, f, val_now, true);
            return true;
        },
        else => {},
    }
    const pr = try ensureProps(vm, val) orelse return false;
    try vm.chargeSearch(pr.searchLength(), key.len);
    // Whether the change is allowed can depend on the value.
    if (pr.has_lazy) _ = try vm.findOwn(pr, key);
    return try pr.defineProperty(vm.heap.alloc(), key, desc);
}

/// `[[Delete]]` of a string key, for any value but a proxy.
pub fn deleteOwn(vm: *Vm, val: Value, key: []const u8) Error!bool {
    if (namespaces.is(val)) return try vm.findOwn(val.object, key) == null;
    const own = try ownProperty(vm, val, key) orelse return true;
    if (internal.changeOf(val)) |change| {
        try change.delete(vm, val.object, key);
        return true;
    }
    if (!own.configurable or try isListed(vm, val, key)) return false;
    if (val == .array) if (arrayIndex(key)) |i| {
        try val.array.remove(vm.heap.alloc(), i);
        return true;
    };
    if (val == .typed_array and try elementKey(vm, key) != null) return false;
    const pr = (try ensureProps(vm, val)).?;
    // The properties after it move up.
    try vm.chargeSearch(pr.searchLength(), key.len);
    try vm.chargeBytes(pr.props.items.len * @sizeOf(value.StoredProperty));
    return pr.delete(key);
}

/// The string keys of an object in order: array indices first, sorted. The caller
/// frees the list with `vm.backing`.
pub fn orderedKeys(vm: *Vm, obj: *const JsObject) Error![][]const u8 {
    const listed = if (internal.namesOf(obj)) |names| listed: {
        const out = try vm.heap.newArray();
        try names.list(vm, obj, out);
        break :listed out.items.items;
    } else &.{};
    try vm.chargeElements(budget.property_cost * (obj.props.items.len + listed.len));
    const keys = try vm.backing.alloc([]const u8, obj.props.items.len + listed.len);
    if (listed.len > 0) {
        for (listed, keys[0..listed.len]) |from, *to| to.* = from.string.bytes;
        for (obj.props.items, keys[listed.len..]) |p, *to| to.* = p.key;
        return keys;
    }
    var count: usize = 0;
    for (obj.props.items) |p| {
        if (arrayIndex(p.key) == null) continue;
        keys[count] = p.key;
        count += 1;
    }
    std.mem.sortUnstable([]const u8, keys[0..count], {}, struct {
        fn lessThan(_: void, a: []const u8, b: []const u8) bool {
            return arrayIndex(a).? < arrayIndex(b).?;
        }
    }.lessThan);
    const has_indices = count > 0;
    for (obj.props.items) |p| {
        if (has_indices and arrayIndex(p.key) != null) continue;
        keys[count] = p.key;
        count += 1;
    }
    return keys;
}

/// The own property keys in order: indices, strings, then symbols.
pub fn ownKeys(vm: *Vm, val: Value, out: *value.JsArray) Error!void {
    const alloc = vm.heap.alloc();
    const count = switch (val) {
        .array => |a| a.items.items.len,
        .string => |s| s.len,
        .typed_array => |ta| ta.len(),
        else => 0,
    };
    try vm.chargeElements(budget.property_cost * count);
    for (0..count) |i| {
        if (val == .array and val.array.isHole(i)) continue;
        var buf: [20]u8 = undefined;
        const key = std.fmt.bufPrint(&buf, "{d}", .{i}) catch unreachable;
        try out.items.append(alloc, .{ .string = try vm.heap.newString(key) });
    }
    switch (val) {
        .array, .string => try out.items.append(alloc, .{ .string = try vm.heap.newString("length") }),
        .function, .native_fn, .err => _ = try ensureProps(vm, val),
        else => {},
    }
    const pr = props(val) orelse return;
    const keys = try orderedKeys(vm, pr);
    defer vm.backing.free(keys);
    // `prototype` follows `length` and `name`, which come after the indices.
    var before_prototype: usize = if (val == .function and val.function.prototype != null) 3 else 0;
    for (keys) |key| {
        if (before_prototype > 0 and arrayIndex(key) == null) {
            before_prototype -= 1;
            if (before_prototype == 0) try out.items.append(alloc, .{ .string = try vm.heap.newString("prototype") });
        }
        try out.items.append(alloc, .{ .string = try vm.heap.newString(key) });
    }
    if (before_prototype > 0) try out.items.append(alloc, .{ .string = try vm.heap.newString("prototype") });
    for (pr.symbol_props.items) |p| try out.items.append(alloc, .{ .symbol = p.sym });
}

/// Append the enumerable own string keys of `val`.
pub fn enumerableKeys(vm: *Vm, val: Value, out: *value.JsArray) Error!void {
    if (val == .object and !namespaces.is(val)) {
        const keys = try orderedKeys(vm, val.object);
        defer vm.backing.free(keys);
        for (keys, 0..) |key, i| {
            const own = try vm.findOwnNear(val.object, i, key) orelse continue;
            if (own.enumerable) try out.items.append(vm.heap.alloc(), .{ .string = try vm.heap.newString(key) });
        }
        return;
    }
    const keys = try vm.ownKeys(val);
    for (keys.items.items) |key| {
        if (key != .string) continue;
        const own = try getOwnProperty(vm, val, key) orelse continue;
        if (own.enumerable) try out.items.append(vm.heap.alloc(), key);
    }
}

/// Append the keys that `for (key in val)` visits.
pub fn inheritedKeys(vm: *Vm, val: Value, out: *value.JsArray) Error!void {
    // Also those that are not enumerable, which hide others of the same name.
    var seen: std.StringHashMapUnmanaged(void) = .empty;
    defer seen.deinit(vm.backing);
    var cur: ?Value = val;
    while (cur) |obj| {
        const proto = try getProto(vm, obj);
        if (obj == .object and !namespaces.is(obj)) {
            const keys = try orderedKeys(vm, obj.object);
            defer vm.backing.free(keys);
            for (keys, 0..) |key, i| {
                try vm.chargeElements(8 + key.len / 4);
                if ((try seen.getOrPut(vm.backing, key)).found_existing) continue;
                const own = try vm.findOwnNear(obj.object, i, key) orelse continue;
                if (own.enumerable) try out.items.append(vm.heap.alloc(), .{ .string = try vm.heap.newString(key) });
            }
        } else {
            const keys = try vm.ownKeys(obj);
            try vm.chargeElements(8 * keys.items.items.len);
            for (keys.items.items) |key| {
                if (key != .string or seen.contains(key.string.bytes)) continue;
                const own = try getOwnProperty(vm, obj, key) orelse continue;
                try vm.chargeText(key.string.bytes.len);
                try seen.put(vm.backing, key.string.bytes, {});
                if (own.enumerable) try out.items.append(vm.heap.alloc(), key);
            }
        }
        cur = if (proto) |p| p.asValue() else null;
    }
}

/// Whether an object or a prototype has the property, which was at `index` of the
/// object. A proxy is not asked again.
pub fn stillHas(vm: *Vm, val: Value, key: []const u8, index: usize) Error!bool {
    var cur = val;
    while (true) {
        if (cur == .proxy) return true;
        const own = if (cur == .object) try vm.findOwnNear(cur.object, index, key) else try ownProperty(vm, cur, key);
        if (own != null) return true;
        cur = (protoOf(vm, cur) orelse return false).asValue();
    }
}

/// State that script reads as a property but that lives outside `props`. These
/// belong to accessors on the prototypes, which this engine does not have yet.
pub fn slotValue(vm: *Vm, val: Value, key: []const u8) Error!?Value {
    const eql = std.mem.eql;
    switch (val) {
        .url_search_params => |p| if (eql(u8, key, "size")) return .{ .number = @floatFromInt(p.entries.items.len) },
        .text_encoder => |te| if (eql(u8, key, "encoding")) return .{ .string = try vm.heap.newString(te.encoding) },
        .text_decoder => |td| {
            var buf: [32]u8 = undefined;
            if (eql(u8, key, "encoding")) return .{ .string = try vm.heap.newString(std.ascii.lowerString(&buf, td.encoding)) };
            if (eql(u8, key, "fatal")) return .{ .bool_val = td.fatal };
            if (eql(u8, key, "ignoreBOM")) return .{ .bool_val = td.ignore_bom };
        },
        .url => |u| return try urlPart(vm, u, key),
        else => {},
    }
    return null;
}

fn urlPart(vm: *Vm, u: *const value.JsUrl, key: []const u8) Error!?Value {
    const eql = std.mem.eql;
    if (eql(u8, key, "searchParams")) return .{ .url_search_params = u.search_params };
    if (eql(u8, key, "username")) return .{ .string = try vm.heap.newString(u.username) };
    if (eql(u8, key, "password")) return .{ .string = try vm.heap.newString(u.password) };
    if (eql(u8, key, "hostname")) return .{ .string = try vm.heap.newString(u.hostname) };
    if (eql(u8, key, "port")) return .{ .string = try vm.heap.newString(u.port) };
    if (eql(u8, key, "pathname")) return .{ .string = try vm.heap.newString(u.pathname) };
    const text = if (eql(u8, key, "protocol"))
        try std.fmt.allocPrint(vm.backing, "{s}:", .{u.scheme})
    else if (eql(u8, key, "host"))
        try u.formatHostAlloc(vm.backing)
    else if (eql(u8, key, "origin"))
        try u.formatOriginAlloc(vm.backing)
    else if (eql(u8, key, "search"))
        try u.formatSearchAlloc(vm.backing)
    else if (eql(u8, key, "hash"))
        try std.fmt.allocPrint(vm.backing, "{s}{s}", .{ if (u.hash.len > 0) "#" else "", u.hash })
    else if (eql(u8, key, "href"))
        try u.formatHrefAlloc(vm.backing)
    else
        return null;
    defer vm.backing.free(text);
    return .{ .string = try vm.heap.newString(text) };
}
