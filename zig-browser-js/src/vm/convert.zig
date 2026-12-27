const std = @import("std");
const arrays = @import("../builtins/arrays.zig");
const budget_mod = @import("budget.zig");
const objects = @import("objects.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Error = vm_mod.Error;
const Value = value.Value;
const Vm = vm_mod.Vm;
const property_cost = budget_mod.property_cost;
const text_cost = budget_mod.text_cost;

pub const PrimitiveHint = enum { default, number, string };

/// Arrays currently being stringified, innermost first.
pub const ArrayStringFrame = struct {
    arr: *value.JsArray,
    depth: usize,
    parent: ?*const ArrayStringFrame,
};

const max_array_string_depth = 256;

pub fn valueToString(self: *Vm, val: Value) Error!*value.JsString {
    if (val == .string) return val.string;
    if (val == .symbol) return self.throwJsError("TypeError", "Cannot convert a Symbol value to a string");
    if (val == .array and try hasDefaultArrayToString(self, val.array)) {
        var out: std.ArrayListUnmanaged(u8) = .empty;
        defer out.deinit(self.backing);
        try self.joinArray(&out, val.array, ",");
        return try self.heap.newString(out.items);
    }
    const prim = try self.toPrimitive(val, .string);
    if (prim == .string) return prim.string;
    if (prim == .symbol) return self.throwJsError("TypeError", "Cannot convert a Symbol value to a string");
    try self.chargeBigIntFormat(prim);
    const formatted = try prim.formatAlloc(self.backing);
    defer self.backing.free(formatted);
    return try self.heap.newString(formatted);
}

/// Append the elements of `arr` to `out`, each converted with `ToString`. An
/// array nested inside itself contributes nothing, also when the inner join
/// is started by an element's own conversion method.
pub fn joinArray(
    self: *Vm,
    out: *std.ArrayListUnmanaged(u8),
    arr: *value.JsArray,
    sep: []const u8,
) Error!void {
    const parent = self.array_string_frame;
    const depth = if (parent) |p| p.depth + 1 else 0;
    if (depth >= max_array_string_depth) {
        return self.throwJsError("RangeError", "Array nesting is too deep to convert to a string");
    }
    var cur = parent;
    while (cur) |f| : (cur = f.parent) {
        if (f.arr == arr) return;
    }
    const frame = ArrayStringFrame{ .arr = arr, .depth = depth, .parent = parent };
    self.array_string_frame = &frame;
    defer self.array_string_frame = parent;

    // Conversion methods can resize `arr`: the length is read once, up front,
    // and elements removed since then read as undefined.
    const len = arr.items.items.len;
    try self.chargeElements(text_cost *| (len + 1));
    for (0..len) |i| {
        if (i > 0) try out.appendSlice(self.backing, sep);
        if (out.items.len > self.heap.limits.max_string_bytes) return error.StringLimitExceeded;
        const item = try self.elementAt(arr, i);
        if (item.isNullish()) continue;
        if (item == .array and try hasDefaultArrayToString(self, item.array)) {
            try self.joinArray(out, item.array, ",");
            continue;
        }
        const prim = try self.toPrimitive(item, .string);
        if (prim == .symbol) return self.throwJsError("TypeError", "Cannot convert a Symbol value to a string");
        if (prim == .string) {
            try out.appendSlice(self.backing, prim.string.bytes);
            continue;
        }
        try self.chargeBigIntFormat(prim);
        const part = try prim.formatAlloc(self.backing);
        defer self.backing.free(part);
        try out.appendSlice(self.backing, part);
    }
}

/// Whether `ToString` of `arr` is the built-in comma join, with no user override.
fn hasDefaultArrayToString(self: *Vm, arr: *const value.JsArray) Error!bool {
    if (arr.props) |pr| {
        if (try self.findOwn(pr, "toString") != null or try self.findOwn(pr, "join") != null) return false;
        if (try self.findSymbol(pr, self.sym_to_primitive) != null) return false;
    }
    if (try self.findSymbol(self.realm.array_proto, self.sym_to_primitive) != null) return false;
    const to_string = (try self.find(self.realm.array_proto, "toString") orelse return false).val;
    const join = (try self.find(self.realm.array_proto, "join") orelse return false).val;
    return to_string == .native_fn and to_string.native_fn.func == &arrays.arrayToString and
        join == .native_fn and join.native_fn.func == &arrays.arrayJoin;
}

/// The BigInt held by a primitive or by a wrapper object (`Object(1n)`).
pub fn bigIntData(val: Value) ?*value.JsBigInt {
    return switch (val) {
        .bigint => |b| b,
        .object => |o| if (o.primitive()) |p| bigIntData(p) else null,
        else => null,
    };
}

/// ECMA-262 `ToPrimitive`.
pub fn toPrimitive(self: *Vm, val: Value, hint: PrimitiveHint) Error!Value {
    if (!val.isObjectLike()) return val;
    const exotic = try self.getProperty(val, .{ .symbol = self.sym_to_primitive });
    if (!exotic.isNullish()) {
        if (!exotic.isCallable()) {
            return self.throwJsError("TypeError", "Symbol.toPrimitive is not a function");
        }
        const hint_arg = Value{ .string = try self.heap.newString(@tagName(hint)) };
        const res = try self.callValue(exotic, val, &.{hint_arg});
        if (!res.isObjectLike()) return res;
        return self.throwJsError("TypeError", "Cannot convert object to primitive value");
    }
    return ordinaryToPrimitive(self, val, hint);
}

/// ECMA-262 `OrdinaryToPrimitive`.
pub fn ordinaryToPrimitive(self: *Vm, val: Value, hint: PrimitiveHint) Error!Value {
    const order: [2][]const u8 = if (hint == .string)
        .{ "toString", "valueOf" }
    else
        .{ "valueOf", "toString" };
    for (order) |name| {
        const method = try self.getProperty(val, .{ .string = try self.heap.newString(name) });
        if (!method.isCallable()) continue;
        const res = try self.callValue(method, val, &.{});
        if (!res.isObjectLike()) return res;
    }
    return self.throwJsError("TypeError", "Cannot convert object to primitive value");
}

/// Apply `ToPrimitive` to both operands of an operator that involves a BigInt
/// or a BigInt wrapper object. Operators on other types are left alone.
/// ECMA-262 `ToNumeric`: a Number or a BigInt.
pub fn toNumeric(self: *Vm, val: Value) Error!Value {
    if (val == .number) return val;
    const prim = try self.toPrimitive(val, .number);
    if (prim == .string) try self.chargeText(prim.string.bytes.len);
    if (prim == .symbol) return self.throwJsError("TypeError", "Cannot convert a Symbol value to a number");
    return if (prim == .bigint) prim else .{ .number = prim.toNumber() };
}

/// ECMA-262 `ToNumber`.
pub fn toNumber(self: *Vm, val: Value) Error!f64 {
    const numeric = try self.toNumeric(val);
    if (numeric == .bigint) return self.throwJsError("TypeError", "Cannot convert a BigInt value to a number");
    return numeric.number;
}

/// ECMA-262 `ToIntegerOrInfinity`.
pub fn toIntegerOrInfinity(self: *Vm, val: Value) Error!f64 {
    const n = try self.toNumber(val);
    // The sum turns -0 into 0.
    return if (std.math.isNan(n)) 0 else @trunc(n) + 0;
}

/// ECMA-262 `ToObject`: primitives get a wrapper object.
pub fn toObject(self: *Vm, val: Value) Error!Value {
    if (val.isObjectLike()) return val;
    const proto = objects.protoOf(self, val) orelse {
        return self.throwJsError("TypeError", "Cannot convert undefined or null to object");
    };
    const obj = try self.heap.newObject(proto);
    (try obj.ensureRare(self.heap.alloc())).primitive = val;
    if (val == .string) {
        const alloc = self.heap.alloc();
        const len = val.string.len;
        try self.chargeElements(property_cost *| len);
        try obj.props.ensureTotalCapacityPrecise(alloc, len + 1);
        for (0..len) |i| {
            const key = try std.fmt.allocPrint(alloc, "{d}", .{i});
            try obj.append(alloc, .{ .key = key, .val = try self.unitString(val.string, i), .writable = false, .configurable = false });
        }
        try obj.append(alloc, .{ .key = "length", .val = .{ .number = @floatFromInt(len) }, .writable = false, .enumerable = false, .configurable = false });
    }
    return .{ .object = obj };
}
