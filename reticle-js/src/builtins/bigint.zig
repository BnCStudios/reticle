const bigint = @import("../bigint.zig");
const common = @import("common.zig");
const install_fn = @import("install.zig");
const instances = @import("../vm/instances.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Value = value.Value;
const Vm = vm_mod.Vm;
const vmFromOpaque = common.vmFromOpaque;

pub fn install(vm: *Vm) vm_mod.Error!void {
    // BigInt global function + BigInt.prototype
    const bigint_ctor = try install_fn.constructor(vm, "BigInt", 1, bigIntCtor, vm.realm.bigint_proto);
    try install_fn.method(vm, bigint_ctor.props.?, "asIntN", 2, bigIntAsIntN);
    try install_fn.method(vm, bigint_ctor.props.?, "asUintN", 2, bigIntAsUintN);

    try install_fn.method(vm, vm.realm.bigint_proto, "toLocaleString", 0, bigIntToLocaleString);
    try install_fn.method(vm, vm.realm.bigint_proto, "toString", 0, bigIntToString);
    try install_fn.method(vm, vm.realm.bigint_proto, "valueOf", 0, bigIntValueOf);
    try install_fn.toStringTag(vm, vm.realm.bigint_proto, "BigInt");
}

pub fn mapBigIntError(vm: *Vm, err: bigint.BigIntError) vm_mod.Error {
    return switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        error.BigIntLimitExceeded => vm.throwJsError("RangeError", "Maximum BigInt size exceeded"),
        error.DivisionByZero => vm.throwJsError("RangeError", "Division by zero"),
        error.NegativeExponent => vm.throwJsError("RangeError", "Exponent must be positive"),
        error.InvalidSyntax => vm.throwJsError("SyntaxError", "Cannot convert to a BigInt"),
        error.InvalidRadix => vm.throwJsError("RangeError", "toString() radix argument must be between 2 and 36"),
        error.RangeError => vm.throwJsError("RangeError", "The number cannot be converted to a BigInt because it is not an integer"),
    };
}

fn bigIntCtor(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (instances.takeNewTarget(vm) != .undefined) {
        return vm.throwJsError("TypeError", "BigInt is not a constructor");
    }
    const arg = if (args.len > 0) args[0] else .undefined;
    return valueToBigInt(vm, arg);
}

/// The `BigInt(value)` conversion: Numbers must be integral, everything else
/// goes through `ToBigInt`.
pub fn valueToBigInt(vm: *Vm, val: Value) vm_mod.Error!Value {
    const prim = try vm.toPrimitive(val, .number);
    if (prim != .number) return primitiveToBigInt(vm, prim);
    const max_limbs = vm.heap.limits.max_bigint_limbs;
    try vm.chargeBigInt(1);
    try vm.heap.countObj();
    const bi = bigint.fromF64(vm.heap.alloc(), prim.number, max_limbs) catch |e| return mapBigIntError(vm, e);
    return .{ .bigint = bi };
}

/// ECMA-262 `ToBigInt`, which rejects Numbers.
pub fn toBigInt(vm: *Vm, val: Value) vm_mod.Error!*value.JsBigInt {
    return (try primitiveToBigInt(vm, try vm.toPrimitive(val, .number))).bigint;
}

fn primitiveToBigInt(vm: *Vm, prim: Value) vm_mod.Error!Value {
    switch (prim) {
        .bigint => return prim,
        .bool_val => |b| {
            try vm.heap.countObj();
            const bi = bigint.fromU64(vm.heap.alloc(), if (b) 1 else 0) catch |e| return mapBigIntError(vm, e);
            return .{ .bigint = bi };
        },
        .string => |s| {
            const max_limbs = vm.heap.limits.max_bigint_limbs;
            try vm.chargeBigInt(bigint.parseCost(s.bytes.len, max_limbs));
            try vm.heap.countObj();
            const bi = bigint.parseString(vm.heap.alloc(), vm.backing, s.bytes, max_limbs) catch |e| return mapBigIntError(vm, e);
            return .{ .bigint = bi };
        },
        else => return vm.throwJsError("TypeError", "Cannot convert value to a BigInt"),
    }
}

/// ECMA-262 `ToIndex`.
fn parseBitsArg(vm: *Vm, val: Value) vm_mod.Error!u64 {
    const n = try vm.toIntegerOrInfinity(val);
    if (n < 0.0 or n > 9007199254740991.0) {
        return vm.throwJsError("RangeError", "Invalid bits argument");
    }
    return @intFromFloat(n);
}

fn truncateBigInt(vm: *Vm, args: []const Value, comptime signed: bool) vm_mod.Error!Value {
    const bits = try parseBitsArg(vm, if (args.len > 0) args[0] else .undefined);
    const bi = try toBigInt(vm, if (args.len > 1) args[1] else .undefined);
    const max_limbs = vm.heap.limits.max_bigint_limbs;
    // Only a negative value expands to the full requested width.
    const width_limbs: usize = if (bi.negative) @intCast(@min(bits / 64 + 1, max_limbs)) else 0;
    try vm.chargeBigInt(bigint.linearCost(bi.limbs.len, width_limbs));
    try vm.heap.countObj();
    const truncate = if (signed) bigint.asIntN else bigint.asUintN;
    const res = truncate(vm.heap.alloc(), vm.backing, bits, bi, max_limbs) catch |e| {
        return mapBigIntError(vm, e);
    };
    return .{ .bigint = res };
}

fn bigIntAsIntN(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    return truncateBigInt(vmFromOpaque(vm_ptr), args, true);
}

fn bigIntAsUintN(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    return truncateBigInt(vmFromOpaque(vm_ptr), args, false);
}

fn formatBigInt(vm: *Vm, bi: *const value.JsBigInt, radix: u8) vm_mod.Error!Value {
    try vm.chargeBigInt(bigint.toStringCost(bi, radix));
    const str_bytes = bigint.toString(vm.backing, vm.backing, bi, radix) catch |e| {
        return mapBigIntError(vm, e);
    };
    defer vm.backing.free(str_bytes);
    return .{ .string = try vm.heap.newString(str_bytes) };
}

fn bigIntToString(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const bi = Vm.bigIntData(this_val) orelse {
        return vm.throwJsError("TypeError", "BigInt.prototype.toString requires a BigInt");
    };
    var radix: u8 = 10;
    if (args.len > 0 and args[0] != .undefined) {
        const n = try vm.toIntegerOrInfinity(args[0]);
        if (n < 2.0 or n > 36.0) {
            return vm.throwJsError("RangeError", "toString() radix argument must be between 2 and 36");
        }
        radix = @intFromFloat(n);
    }
    return formatBigInt(vm, bi, radix);
}

/// Without ECMA-402 the arguments are reserved and the format is host-defined;
/// this host uses plain decimal digits.
fn bigIntToLocaleString(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const bi = Vm.bigIntData(this_val) orelse {
        return vm.throwJsError("TypeError", "BigInt.prototype.toLocaleString requires a BigInt");
    };
    return formatBigInt(vm, bi, 10);
}

fn bigIntValueOf(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const bi = Vm.bigIntData(this_val) orelse {
        return vm.throwJsError("TypeError", "BigInt.prototype.valueOf requires a BigInt");
    };
    return .{ .bigint = bi };
}
