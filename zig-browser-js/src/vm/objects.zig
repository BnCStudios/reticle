//! Own properties and prototypes of every kind of object value.
//!
//! Only `.object` values are plain property maps. The other kinds keep their
//! state in dedicated structs and carry a `props` object for whatever script adds
//! to them, created on first use. This file is the one place that knows how the
//! two combine, so every built-in sees the same properties.

const std = @import("std");
const arrays = @import("../builtins/arrays.zig");
const budget = @import("budget.zig");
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
    return switch (val) {
        .undefined, .null_val, .proxy => null,
        .bool_val => vm.boolean_proto,
        .number => vm.number_proto,
        .bigint => vm.bigint_proto,
        .string => vm.string_proto,
        .symbol => vm.symbol_proto,
        .object => |o| o.proto,
        .array => vm.array_proto,
        .function, .native_fn => vm.function_proto,
        .map => vm.map_proto,
        .set => vm.set_proto,
        .promise => vm.promise_proto,
        .regexp => vm.regexp_proto,
        .url => vm.url_proto,
        .url_search_params => vm.url_search_params_proto,
        .array_buffer => vm.array_buffer_proto,
        .data_view => vm.data_view_proto,
        .typed_array => |ta| vm.typed_array_protos.get(ta.kind),
        .text_encoder => vm.text_encoder_proto,
        .text_decoder => vm.text_decoder_proto,
        .weak_map => vm.weak_map_proto,
        .weak_set => vm.weak_set_proto,
        inline .generator, .async_generator => |g| g.proto,
        .err => |e| vm.errorProtoForName(e.name),
    };
}

/// The object holding the ordinary own properties of `val`, if there is one yet.
pub fn props(val: Value) ?*JsObject {
    return switch (val) {
        .undefined, .null_val, .bool_val, .number, .bigint, .string, .symbol, .proxy => null,
        .object => |o| o,
        inline else => |p| p.props,
    };
}

fn isOwned(pr: *const JsObject) bool {
    return if (pr.rare) |rare| rare.owner != null else false;
}

pub fn protoOf(vm: *const Vm, val: Value) ?*JsObject {
    if (val == .object) return val.object.proto;
    if (props(val)) |pr| {
        // Embedders give the properties of a function `Object.prototype`, which
        // stands for the usual prototype of the kind.
        if (pr.proto != vm.object_proto or isOwned(pr)) return pr.proto;
    }
    return intrinsicProto(vm, val);
}

/// Change the prototype. Returns false when the object does not allow it.
pub fn setProto(vm: *Vm, val: Value, proto: ?*JsObject) Error!bool {
    if (val == .proxy) return try vm.proxySetProto(val.proxy, proto);
    if (protoOf(vm, val) == proto) return true;
    const pr = try ensureProps(vm, val) orelse return true;
    if (!pr.extensible) return false;
    var cur = proto;
    while (cur) |p| : (cur = p.proto) {
        vm.noteElements(1);
        if (p == pr) return false;
    }
    pr.proto = proto;
    return true;
}

/// Like `props`, but creates the object. Null only for primitives and proxies.
/// The built-in fields of functions and errors are then ordinary properties, so
/// that script can change, delete and list them.
pub fn ensureProps(vm: *Vm, val: Value) Error!?*JsObject {
    switch (val) {
        .undefined, .null_val, .bool_val, .number, .bigint, .string, .symbol, .proxy => return null,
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
    if (slot.* == null) slot.* = try vm.heap.newObject(vm.function_proto);
    if (slot.*.?.proto == vm.object_proto and !isOwned(slot.*.?)) slot.*.?.proto = vm.function_proto;
    (try slot.*.?.ensureRare(vm.heap.alloc())).owner = val;
    return slot.*.?;
}

fn defineFunctionFields(vm: *Vm, val: Value, f: anytype, length: u16) Error!void {
    const alloc = vm.heap.alloc();
    const pr = try functionProps(vm, val);
    const name = try vm.heap.newString(f.name);
    var fields: [2]Property = .{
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
    try pr.props.insertSlice(alloc, 0, fields[0..kept]);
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
    try pr.props.insert(vm.heap.alloc(), @min(2, pr.props.items.len), dataProp("prototype", val, writable, false, false));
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
                if (i < s.bytes.len) return dataProp(key, .{ .string = try vm.heap.newString(s.bytes[i..][0..1]) }, false, true, false);
            } else if (std.mem.eql(u8, key, "length")) {
                return dataProp(key, .{ .number = @floatFromInt(s.bytes.len) }, false, false, false);
            }
        },
        .typed_array => |ta| if (try elementKey(vm, key)) |i| {
            const bits = ta.at(i) orelse return null;
            return dataProp(key, try typed_arrays.fromBits(vm, ta.kind, bits), true, true, true);
        },
        .regexp => |r| if (std.mem.eql(u8, key, "lastIndex")) {
            return dataProp(key, .{ .number = @floatFromInt(r.last_index) }, true, false, false);
        },
        .function => |f| if (std.mem.eql(u8, key, "prototype")) {
            if (f.prototype) |proto| return dataProp(key, proto.asValue(), !f.is_class, false, false);
        },
        else => {},
    }
    const pr = switch (val) {
        .function, .native_fn, .err => try ensureProps(vm, val),
        else => props(val),
    };
    return if (pr) |p| try vm.findOwn(p, key) else null;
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
        const len = try arrays.toLength(vm, desc.val);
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
    // A read-only property compares the value with its own.
    if (desc.has_value) try vm.chargeBytes(Vm.comparedBytes(desc.val));
    if (key_val == .symbol) {
        const pr = try ensureProps(vm, val) orelse return false;
        try vm.chargeSearch(pr.symbol_props.items.len, 0);
        return try pr.defineSymbolProperty(vm.heap.alloc(), key_val.symbol, desc);
    }
    var buf: Vm.KeyBuffer = undefined;
    const key = try vm.keyText(key_val, &buf);
    switch (val) {
        .array => |a| {
            if (arrayIndex(key)) |i| return try defineElement(vm, a, i, key, desc);
            if (std.mem.eql(u8, key, "length")) return try defineLength(vm, a, desc);
            if (!a.extensible and (a.props == null or try vm.findOwn(a.props.?, key) == null)) return false;
        },
        .typed_array => |ta| if (try elementKey(vm, key)) |i| {
            if (i >= ta.len() or desc.isAccessor()) return false;
            if (desc.has_configurable and !desc.configurable) return false;
            if (desc.has_enumerable and !desc.enumerable) return false;
            if (desc.has_writable and !desc.writable) return false;
            return if (desc.has_value) try vm.setPropertyChecked(val, key_val, desc.val, val) else true;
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
    try vm.chargeSearch(pr.props.items.len, key.len);
    return try pr.defineProperty(vm.heap.alloc(), key, desc);
}

/// `[[Delete]]` of a string key, for any value but a proxy.
pub fn deleteOwn(vm: *Vm, val: Value, key: []const u8) Error!bool {
    const own = try ownProperty(vm, val, key) orelse return true;
    if (!own.configurable) return false;
    if (val == .array) if (arrayIndex(key)) |i| {
        try val.array.remove(vm.heap.alloc(), i);
        return true;
    };
    if (val == .typed_array and try elementKey(vm, key) != null) return false;
    const pr = props(val) orelse return true;
    // The properties after it move up.
    try vm.chargeSearch(pr.props.items.len, key.len);
    try vm.chargeBytes(pr.props.items.len * @sizeOf(Property));
    return pr.delete(key);
}

/// The string keys of an object in order: array indices first, sorted. The caller
/// frees the list with `vm.backing`.
pub fn orderedKeys(vm: *Vm, obj: *const JsObject) Error![][]const u8 {
    try vm.chargeElements(budget.property_cost * obj.props.items.len);
    const keys = try vm.backing.alloc([]const u8, obj.props.items.len);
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
        .string => |s| s.bytes.len,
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
        .regexp => try out.items.append(alloc, .{ .string = try vm.heap.newString("lastIndex") }),
        .function, .native_fn, .err => _ = try ensureProps(vm, val),
        else => {},
    }
    const pr = props(val) orelse return;
    const keys = try orderedKeys(vm, pr);
    defer vm.backing.free(keys);
    for (keys, 0..) |key, i| {
        // `prototype` follows `length` and `name`.
        if (i == 2 and val == .function and val.function.prototype != null) {
            try out.items.append(alloc, .{ .string = try vm.heap.newString("prototype") });
        }
        try out.items.append(alloc, .{ .string = try vm.heap.newString(key) });
    }
    if (val == .function and val.function.prototype != null and pr.props.items.len <= 2) {
        try out.items.append(alloc, .{ .string = try vm.heap.newString("prototype") });
    }
    for (pr.symbol_props.items) |p| try out.items.append(alloc, .{ .symbol = p.sym });
}

/// Append the enumerable own string keys of `val`.
pub fn enumerableKeys(vm: *Vm, val: Value, out: *value.JsArray) Error!void {
    if (val == .proxy) {
        const keys = try vm.ownKeys(val);
        for (keys.items.items) |key| {
            if (key == .string) try out.items.append(vm.heap.alloc(), key);
        }
        return;
    }
    if (val == .object) {
        const keys = try orderedKeys(vm, val.object);
        defer vm.backing.free(keys);
        for (keys, 0..) |key, i| {
            if ((try vm.findOwnNear(val.object, i, key)).?.enumerable) try out.items.append(vm.heap.alloc(), .{ .string = try vm.heap.newString(key) });
        }
        return;
    }
    const keys = try vm.heap.newArray();
    try ownKeys(vm, val, keys);
    for (keys.items.items) |key| {
        if (key != .string) continue;
        const own = try ownProperty(vm, val, key.string.bytes) orelse continue;
        if (own.enumerable) try out.items.append(vm.heap.alloc(), key);
    }
}

/// State that script reads as a property but that lives outside `props`. These
/// belong to accessors on the prototypes, which this engine does not have yet.
pub fn slotValue(vm: *Vm, val: Value, key: []const u8) Error!?Value {
    const eql = std.mem.eql;
    switch (val) {
        .map => |m| if (eql(u8, key, "size")) return .{ .number = @floatFromInt(m.entries.items.len) },
        .set => |s| if (eql(u8, key, "size")) return .{ .number = @floatFromInt(s.items.items.len) },
        .url_search_params => |p| if (eql(u8, key, "size")) return .{ .number = @floatFromInt(p.entries.items.len) },
        .regexp => |r| {
            if (eql(u8, key, "source")) return .{ .string = try vm.heap.newString(r.source) };
            if (eql(u8, key, "flags")) return .{ .string = try vm.heap.newString(r.flags_str) };
            if (eql(u8, key, "global")) return .{ .bool_val = r.compiled.flags.global };
            if (eql(u8, key, "ignoreCase")) return .{ .bool_val = r.compiled.flags.ignore_case };
            if (eql(u8, key, "multiline")) return .{ .bool_val = r.compiled.flags.multiline };
            if (eql(u8, key, "dotAll")) return .{ .bool_val = r.compiled.flags.dot_all };
            if (eql(u8, key, "unicode")) return .{ .bool_val = r.compiled.flags.unicode };
        },
        .symbol => |sym| if (eql(u8, key, "description")) {
            return if (sym.description) |d| .{ .string = try vm.heap.newString(d) } else .undefined;
        },
        .text_encoder => |te| if (eql(u8, key, "encoding")) return .{ .string = try vm.heap.newString(te.encoding) },
        .text_decoder => |td| {
            if (eql(u8, key, "encoding")) return .{ .string = try vm.heap.newString(td.encoding) };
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
