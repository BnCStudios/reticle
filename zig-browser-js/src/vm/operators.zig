const std = @import("std");
const bigint = @import("../bigint.zig");
const bigint_builtins = @import("../builtins/bigint.zig");
const bytecode = @import("../bytecode.zig");
const function = @import("../builtins/function.zig");
const numbers = @import("../numbers.zig");
const objects = @import("objects.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Error = vm_mod.Error;
const Value = value.Value;
const Vm = vm_mod.Vm;

/// ECMA-262 `InstanceofOperator`.
pub fn instanceOf(self: *Vm, obj: Value, target: Value) Error!bool {
    if (!target.isObjectLike()) return self.throwJsError("TypeError", "Right-hand side of 'instanceof' is not an object");
    const method = try self.getProperty(target, .{ .symbol = self.sym_has_instance });
    if (!method.isNullish() and !(method == .native_fn and method.native_fn.func == &function.functionHasInstance)) {
        if (!method.isCallable()) return self.throwJsError("TypeError", "Symbol.hasInstance is not a function");
        return (try self.callValue(method, target, &.{obj})).isTruthy();
    }
    if (!target.isCallable()) return self.throwJsError("TypeError", "Right-hand side of 'instanceof' is not callable");
    return try self.ordinaryHasInstance(target, obj);
}

/// ECMA-262 `OrdinaryHasInstance`.
pub fn ordinaryHasInstance(self: *Vm, ctor: Value, obj: Value) Error!bool {
    if (!ctor.isCallable()) return false;
    if (function.boundTarget(ctor)) |target| {
        if (self.call_depth >= self.limits.max_call_depth) return error.CallDepthExceeded;
        self.call_depth += 1;
        defer self.call_depth -= 1;
        return try self.instanceOf(obj, target);
    }
    if (!obj.isObjectLike()) return false;
    const target = try self.getNamed(ctor, "prototype");
    const proto = try objects.ensureProps(self, target) orelse
        return self.throwJsError("TypeError", "Function has a prototype that is not an object");
    return protoChainContains(objects.protoOf(self, obj), proto);
}

fn protoChainContains(start: ?*value.JsObject, target: *value.JsObject) bool {
    var cur = start;
    var depth: usize = 0;
    while (cur) |p| : (depth += 1) {
        if (depth >= 64) break;
        if (p == target) return true;
        cur = p.proto;
    }
    return false;
}

/// The operators that work on two Numbers or two BigInts.
pub fn arithmetic(self: *Vm, op: bytecode.OpCode, a_val: Value, b_val: Value) Error!Value {
    const a_num = try self.toNumeric(a_val);
    const b_num = try self.toNumeric(b_val);
    if (a_num == .bigint or b_num == .bigint) {
        if (op == .ushr and a_num == .bigint and b_num == .bigint) {
            return self.throwJsError("TypeError", "BigInts have no unsigned right shift, use >> instead");
        }
        return try bigIntBinary(self, op, a_num, b_num);
    }
    const a = a_num.number;
    const b = b_num.number;
    const shift: u5 = @truncate(@as(u32, @bitCast(b_num.toInt32())));
    return .{ .number = switch (op) {
        .add => a + b,
        .sub => a - b,
        .mul => a * b,
        .div => a / b,
        .mod => numbers.remainder(a, b),
        .pow => numbers.power(a, b),
        .bit_and => @floatFromInt(a_num.toInt32() & b_num.toInt32()),
        .bit_or => @floatFromInt(a_num.toInt32() | b_num.toInt32()),
        .bit_xor => @floatFromInt(a_num.toInt32() ^ b_num.toInt32()),
        .shl => @floatFromInt(a_num.toInt32() << shift),
        .shr => @floatFromInt(a_num.toInt32() >> shift),
        .ushr => @floatFromInt(@as(u32, @bitCast(a_num.toInt32())) >> shift),
        else => unreachable,
    } };
}

/// `a < b` and the other relational operators.
pub fn compareRelational(self: *Vm, op: bytecode.OpCode, a_val: Value, b_val: Value) Error!bool {
    var a = try self.toPrimitive(a_val, .number);
    var b = try self.toPrimitive(b_val, .number);
    const order: ?std.math.Order = if (a == .string and b == .string)
        try self.orderText(a.string.bytes, b.string.bytes)
    else if (a == .bigint or b == .bigint)
        try compareBigIntRelational(self, a, b)
    else blk: {
        a = try self.toNumeric(a);
        b = try self.toNumeric(b);
        if (std.math.isNan(a.number) or std.math.isNan(b.number)) break :blk null;
        break :blk std.math.order(a.number, b.number);
    };
    const ord = order orelse return false;
    return switch (op) {
        .lt => ord == .lt,
        .lte => ord != .gt,
        .gt => ord == .gt,
        .gte => ord != .lt,
        else => unreachable,
    };
}

fn bigIntBinary(self: *Vm, op: bytecode.OpCode, a_val: Value, b_val: Value) Error!Value {
    if (a_val != .bigint or b_val != .bigint) {
        return self.throwJsError("TypeError", "Cannot mix BigInt and other types, use explicit conversions");
    }
    const a = a_val.bigint;
    const b = b_val.bigint;
    const max_limbs = self.heap.limits.max_bigint_limbs;
    try self.chargeBigInt(switch (op) {
        .mul => bigint.mulCost(a, b),
        .div, .mod => bigint.divRemCost(a, b),
        .pow => bigint.powCost(a, b, max_limbs),
        .shl, .shr => bigint.shiftCost(a, b, max_limbs),
        else => bigint.linearCost(a.limbs.len, b.limbs.len),
    });
    try self.heap.countObj();
    const alloc = self.heap.alloc();
    const res = switch (op) {
        .add => bigint.add(alloc, self.backing, a, b, max_limbs),
        .sub => bigint.sub(alloc, self.backing, a, b, max_limbs),
        .mul => bigint.mul(alloc, self.backing, a, b, max_limbs),
        .div => if (bigint.divRem(alloc, self.backing, a, b, max_limbs)) |dr| dr.quot else |e| e,
        .mod => if (bigint.divRem(alloc, self.backing, a, b, max_limbs)) |dr| dr.rem else |e| e,
        .pow => bigint.pow(alloc, self.backing, a, b, max_limbs),
        .bit_and => bigint.bitBinary(alloc, self.backing, a, b, .bit_and, max_limbs),
        .bit_or => bigint.bitBinary(alloc, self.backing, a, b, .bit_or, max_limbs),
        .bit_xor => bigint.bitBinary(alloc, self.backing, a, b, .bit_xor, max_limbs),
        .shl => bigint.shl(alloc, self.backing, a, b, max_limbs),
        .shr => bigint.shr(alloc, self.backing, a, b, max_limbs),
        else => unreachable,
    } catch |e| return bigint_builtins.mapBigIntError(self, e);
    return .{ .bigint = res };
}

pub fn bigIntUnary(self: *Vm, op: bytecode.OpCode, a: *const value.JsBigInt) Error!Value {
    const max_limbs = self.heap.limits.max_bigint_limbs;
    try self.chargeBigInt(bigint.linearCost(a.limbs.len, 0));
    try self.heap.countObj();
    const alloc = self.heap.alloc();
    const res = switch (op) {
        .neg => bigint.neg(alloc, a, max_limbs),
        .inc => bigint.add(alloc, self.backing, a, &bigint.one, max_limbs),
        .dec => bigint.sub(alloc, self.backing, a, &bigint.one, max_limbs),
        .bit_not => bigint.bitNot(alloc, self.backing, a, max_limbs),
        else => unreachable,
    } catch |e| return bigint_builtins.mapBigIntError(self, e);
    return .{ .bigint = res };
}

/// The order of the bytes of two strings, by units.
pub fn orderText(self: *Vm, a: []const u8, b: []const u8) Error!std.math.Order {
    try self.chargeScan(@min(a.len, b.len));
    return value.string.order(a, b);
}

pub fn strictEqualsCharged(self: *Vm, a: Value, b: Value) Error!bool {
    if (a == .bigint and b == .bigint) {
        try self.chargeBigInt(bigint.linearCost(a.bigint.limbs.len, b.bigint.limbs.len));
    }
    // Only strings of the same length are compared.
    if (a == .string and b == .string and a.string.bytes.len == b.string.bytes.len) {
        try self.chargeBytes(a.string.bytes.len);
    }
    return a.strictEquals(b);
}

pub fn looseEqualsCharged(self: *Vm, a_in: Value, b_in: Value) Error!bool {
    var a = a_in;
    var b = b_in;
    // Two objects compare by identity, and null/undefined never coerce.
    if (a.isObjectLike() != b.isObjectLike() and !a.isNullish() and !b.isNullish()) {
        a = try self.toPrimitive(a, .default);
        b = try self.toPrimitive(b, .default);
    }
    if (a == .bigint) {
        if (b.isNullish() or b == .symbol or b.isObjectLike()) return false;
        return (try compareBigInt(self, a.bigint, b)) == .eq;
    }
    if (b == .bigint) return try self.looseEqualsCharged(b, a);
    if (std.meta.activeTag(a) == std.meta.activeTag(b)) return try self.strictEqualsCharged(a, b);
    // A string is converted to compare it with a number or a boolean.
    for ([_]Value{ a, b }, [_]Value{ b, a }) |text, other| {
        if (text == .string and (other == .number or other == .bool_val)) try self.chargeText(text.string.bytes.len);
    }
    return a.looseEquals(b);
}

/// Order of `a` relative to the primitive `b`, or null when `b` is not
/// comparable (NaN, or a string that is not a BigInt).
fn compareBigInt(self: *Vm, a: *const value.JsBigInt, b: Value) Error!?std.math.Order {
    const max_limbs = self.heap.limits.max_bigint_limbs;
    switch (b) {
        .bigint => |bb| {
            try self.chargeBigInt(bigint.linearCost(a.limbs.len, bb.limbs.len));
            return bigint.cmp(a, bb);
        },
        .string => |s| {
            try self.chargeBigInt(bigint.parseCost(s.bytes.len, max_limbs));
            const parsed = bigint.parseString(self.backing, self.backing, s.bytes, max_limbs) catch |e| switch (e) {
                error.InvalidSyntax => return null,
                // A valid integer larger in magnitude than any BigInt here.
                error.BigIntLimitExceeded => {
                    return if (bigint.trimWhitespace(s.bytes)[0] == '-') .gt else .lt;
                },
                else => return bigint_builtins.mapBigIntError(self, e),
            };
            defer {
                self.backing.free(parsed.limbs);
                self.backing.destroy(parsed);
            }
            return bigint.cmp(a, parsed);
        },
        .symbol => return self.throwJsError("TypeError", "Cannot convert a Symbol value to a number"),
        else => {
            try self.chargeBigInt(bigint.linearCost(a.limbs.len, 0));
            return bigint.cmpWithF64(self.backing, a, b.toNumber()) catch |e| {
                return bigint_builtins.mapBigIntError(self, e);
            };
        },
    }
}

fn compareBigIntRelational(self: *Vm, a: Value, b: Value) Error!?std.math.Order {
    if (a == .bigint) return try compareBigInt(self, a.bigint, b);
    const rev = try compareBigInt(self, b.bigint, a);
    return if (rev) |o| o.invert() else null;
}
