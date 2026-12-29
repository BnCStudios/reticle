const std = @import("std");
const bigint = @import("../bigint.zig");
const budget = @import("../vm/budget.zig");
const common = @import("common.zig");
const install_fn = @import("install.zig");
const instances = @import("../vm/instances.zig");
const math_mod = @import("math.zig");
const numbers = @import("../numbers.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Value = value.Value;
const Vm = vm_mod.Vm;
const inf = numbers.inf;
const nan = numbers.nan;
const vmFromOpaque = common.vmFromOpaque;

pub fn install(vm: *Vm) vm_mod.Error!void {
    const boolean_ctor = try install_fn.constructor(vm, "Boolean", 1, booleanCtor, vm.realm.boolean_proto);
    _ = boolean_ctor;
    (try vm.realm.boolean_proto.ensureRare(vm.heap.alloc())).primitive = .{ .bool_val = false };
    try install_fn.method(vm, vm.realm.boolean_proto, "toString", 0, booleanToString);
    try install_fn.method(vm, vm.realm.boolean_proto, "valueOf", 0, booleanValueOf);

    const number = (try install_fn.constructor(vm, "Number", 1, numberCtor, vm.realm.number_proto)).props.?;
    (try vm.realm.number_proto.ensureRare(vm.heap.alloc())).primitive = .{ .number = 0 };
    const constants = [_]struct { []const u8, f64 }{
        .{ "MAX_VALUE", std.math.floatMax(f64) },
        .{ "MIN_VALUE", std.math.floatTrueMin(f64) },
        .{ "EPSILON", std.math.floatEps(f64) },
        .{ "MAX_SAFE_INTEGER", 9007199254740991.0 },
        .{ "MIN_SAFE_INTEGER", -9007199254740991.0 },
        .{ "NaN", nan },
        .{ "POSITIVE_INFINITY", inf },
        .{ "NEGATIVE_INFINITY", -inf },
    };
    for (constants) |c| try install_fn.constant(vm, number, c[0], .{ .number = c[1] });
    try install_fn.method(vm, number, "isNaN", 1, numberIsNaN);
    try install_fn.method(vm, number, "isFinite", 1, numberIsFinite);
    try install_fn.method(vm, number, "isInteger", 1, numberIsInteger);
    try install_fn.method(vm, number, "isSafeInteger", 1, numberIsSafeInteger);
    // The same functions as the globals.
    for ([_][]const u8{ "parseInt", "parseFloat" }) |name| {
        try number.defineHidden(vm.heap.alloc(), name, (try vm.getGlobal(name)).?);
    }
    try install_fn.method(vm, vm.realm.number_proto, "toString", 1, numberToString);
    try install_fn.method(vm, vm.realm.number_proto, "toLocaleString", 0, numberToLocaleString);
    try install_fn.method(vm, vm.realm.number_proto, "valueOf", 0, numberValueOf);
    try install_fn.method(vm, vm.realm.number_proto, "toFixed", 1, numberToFixed);
    try install_fn.method(vm, vm.realm.number_proto, "toExponential", 1, numberToExponential);
    try install_fn.method(vm, vm.realm.number_proto, "toPrecision", 1, numberToPrecision);

    try math_mod.install(vm);
}

/// The primitive of kind `tag` in `this_val` or in the wrapper object it is.
fn thisPrimitive(vm: *Vm, this_val: Value, comptime tag: std.meta.Tag(Value), comptime name: []const u8) vm_mod.Error!@FieldType(Value, @tagName(tag)) {
    if (this_val == tag) return @field(this_val, @tagName(tag));
    if (this_val == .object) {
        if (this_val.object.primitive()) |p| if (p == tag) return @field(p, @tagName(tag));
    }
    return vm.throwJsError("TypeError", "Receiver is not a " ++ name);
}

pub fn arg(args: []const Value, i: usize) Value {
    return if (i < args.len) args[i] else .undefined;
}

/// The result of a constructor of primitives: a wrapper object after `new`.
pub fn wrapIfNew(vm: *Vm, new_target: Value, comptime default: instances.Intrinsic, prim: Value) vm_mod.Error!Value {
    if (new_target == .undefined) return prim;
    const proto = try instances.instanceProto(vm, new_target, default);
    const wrapper = try vm.toObject(prim);
    try instances.setInstanceProto(vm, wrapper, proto);
    return wrapper;
}

fn booleanCtor(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    return try wrapIfNew(vm, instances.takeNewTarget(vm), .boolean_proto, .{ .bool_val = arg(args, 0).isTruthy() });
}

fn booleanToString(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const b = try thisPrimitive(vm, this_val, .bool_val, "Boolean");
    return .{ .string = try vm.heap.newString(if (b) "true" else "false") };
}

fn booleanValueOf(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    return .{ .bool_val = try thisPrimitive(vmFromOpaque(vm_ptr), this_val, .bool_val, "Boolean") };
}

fn numberCtor(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const new_target = instances.takeNewTarget(vm);
    var prim: Value = if (args.len == 0) .{ .number = 0 } else try vm.toNumeric(args[0]);
    if (prim == .bigint) {
        try vm.chargeBigInt(bigint.linearCost(prim.bigint.limbs.len, 0));
        const n = prim.bigint.toF64();
        prim = .{ .number = n };
    }
    return try wrapIfNew(vm, new_target, .number_proto, prim);
}

fn numberIsNaN(_: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const v = arg(args, 0);
    return .{ .bool_val = v == .number and std.math.isNan(v.number) };
}

fn numberIsFinite(_: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const v = arg(args, 0);
    return .{ .bool_val = v == .number and std.math.isFinite(v.number) };
}

fn isIntegral(v: Value) bool {
    return v == .number and std.math.isFinite(v.number) and @trunc(v.number) == v.number;
}

fn numberIsInteger(_: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    return .{ .bool_val = isIntegral(arg(args, 0)) };
}

fn numberIsSafeInteger(_: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const v = arg(args, 0);
    return .{ .bool_val = isIntegral(v) and @abs(v.number) <= 9007199254740991.0 };
}

fn numberValueOf(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    return .{ .number = try thisPrimitive(vmFromOpaque(vm_ptr), this_val, .number, "Number") };
}

fn newFormatted(vm: *Vm, n: f64) vm_mod.Error!Value {
    const text = try numbers.formatAlloc(vm.backing, n);
    defer vm.backing.free(text);
    return .{ .string = try vm.heap.newString(text) };
}

fn numberToLocaleString(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    return try newFormatted(vm, try thisPrimitive(vm, this_val, .number, "Number"));
}

fn numberToString(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const n = try thisPrimitive(vm, this_val, .number, "Number");
    const radix_f = if (arg(args, 0) == .undefined) 10 else try vm.toIntegerOrInfinity(args[0]);
    if (radix_f < 2 or radix_f > 36) return vm.throwJsError("RangeError", "toString() radix must be between 2 and 36");
    const radix: u8 = @intFromFloat(radix_f);
    if (radix == 10 or !std.math.isFinite(n)) return try newFormatted(vm, n);

    // Whole digits of the largest number take 1024 bits, digits after the point 1074.
    var buf: [2200]u8 = undefined;
    var start: usize = 1100;
    var end: usize = 1100;
    var whole = @trunc(@abs(n));
    var fraction = @abs(n) - whole;
    // Digits below half the distance to the next number say nothing about `n`.
    var delta = @max(0.5 * (std.math.nextAfter(f64, @abs(n), inf) - @abs(n)), std.math.floatTrueMin(f64));
    if (fraction >= delta) {
        buf[end] = '.';
        end += 1;
        while (true) {
            fraction *= radix_f;
            delta *= radix_f;
            const digit = @trunc(fraction);
            buf[end] = std.fmt.digitToChar(@intFromFloat(digit), .lower);
            end += 1;
            fraction -= digit;
            if (fraction > 0.5 or (fraction == 0.5 and @rem(digit, 2) == 1)) {
                if (fraction + delta > 1) {
                    // Round up, carrying towards the whole part.
                    while (true) {
                        end -= 1;
                        if (buf[end] == '.') {
                            whole += 1;
                            break;
                        }
                        const d = (std.fmt.charToDigit(buf[end], radix) catch unreachable) + 1;
                        if (d < radix) {
                            buf[end] = std.fmt.digitToChar(d, .lower);
                            end += 1;
                            break;
                        }
                    }
                    break;
                }
            }
            if (fraction < delta) break;
        }
    }
    // Beyond 53 bits the low digits are not significant.
    while (whole >= 9007199254740992.0) {
        start -= 1;
        buf[start] = '0';
        whole /= radix_f;
    }
    while (true) {
        const digit = @rem(whole, radix_f);
        start -= 1;
        buf[start] = std.fmt.digitToChar(@intFromFloat(digit), .lower);
        whole = (whole - digit) / radix_f;
        if (whole < 1) break;
    }
    if (n < 0) {
        start -= 1;
        buf[start] = '-';
    }
    return .{ .string = try vm.heap.newString(buf[start..end]) };
}

fn formatArg(vm: *Vm, val: Value) vm_mod.Error!f64 {
    return try vm.toIntegerOrInfinity(val);
}

fn numberToFixed(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const n = try thisPrimitive(vm, this_val, .number, "Number");
    const f = try formatArg(vm, arg(args, 0));
    if (f < 0 or f > 100) return vm.throwJsError("RangeError", "toFixed() digits must be between 0 and 100");
    if (!std.math.isFinite(n) or @abs(n) >= 1e21) return try newFormatted(vm, n);
    const places: usize = @intFromFloat(f);
    try vm.chargeElements(budget.text_cost);
    const digits = try numbers.scaledDigits(vm.backing, @abs(n), @intCast(places));
    defer vm.backing.free(digits);
    var out: std.ArrayListUnmanaged(u8) = .empty;
    defer out.deinit(vm.backing);
    if (n < 0) try out.append(vm.backing, '-');
    const padding = (places + 1) -| digits.len;
    try out.appendNTimes(vm.backing, '0', padding);
    try out.appendSlice(vm.backing, digits);
    if (places > 0) try out.insert(vm.backing, out.items.len - places, '.');
    return .{ .string = try vm.heap.newString(out.items) };
}

fn numberToExponential(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const n = try thisPrimitive(vm, this_val, .number, "Number");
    const f = try formatArg(vm, arg(args, 0));
    if (!std.math.isFinite(n)) return try newFormatted(vm, n);
    if (f < 0 or f > 100) return vm.throwJsError("RangeError", "toExponential() digits must be between 0 and 100");
    var out: std.ArrayListUnmanaged(u8) = .empty;
    defer out.deinit(vm.backing);
    if (n < 0) try out.append(vm.backing, '-');
    const places: usize = @intFromFloat(f);
    if (arg(args, 0) == .undefined) {
        // As many digits as needed.
        var buf: [40]u8 = undefined;
        const text = std.fmt.bufPrint(&buf, "{e}", .{@abs(n)}) catch unreachable;
        const e_pos = std.mem.indexOfScalar(u8, text, 'e').?;
        try out.appendSlice(vm.backing, text[0 .. e_pos + 1]);
        if (text[e_pos + 1] != '-') try out.append(vm.backing, '+');
        try out.appendSlice(vm.backing, text[e_pos + 1 ..]);
    } else if (n == 0) {
        const zeros: [101]u8 = @splat('0');
        try numbers.appendExponential(vm.backing, &out, zeros[0 .. places + 1], 0);
    } else {
        const digits, const exp = try numbers.significantDigits(vm.backing, @abs(n), @intCast(places + 1));
        defer vm.backing.free(digits);
        try numbers.appendExponential(vm.backing, &out, digits, exp);
    }
    return .{ .string = try vm.heap.newString(out.items) };
}

fn numberToPrecision(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const n = try thisPrimitive(vm, this_val, .number, "Number");
    if (arg(args, 0) == .undefined) return try newFormatted(vm, n);
    const p = try formatArg(vm, args[0]);
    if (!std.math.isFinite(n)) return try newFormatted(vm, n);
    if (p < 1 or p > 100) return vm.throwJsError("RangeError", "toPrecision() argument must be between 1 and 100");
    const precision: i32 = @intFromFloat(p);
    var out: std.ArrayListUnmanaged(u8) = .empty;
    defer out.deinit(vm.backing);
    if (n < 0) try out.append(vm.backing, '-');
    const digits, const exp = if (n == 0) blk: {
        const zeros = try vm.backing.alloc(u8, @intCast(precision));
        @memset(zeros, '0');
        break :blk .{ zeros, 0 };
    } else try numbers.significantDigits(vm.backing, @abs(n), precision);
    defer vm.backing.free(digits);
    if (exp < -6 or exp >= precision) {
        try numbers.appendExponential(vm.backing, &out, digits, exp);
    } else if (exp < 0) {
        try out.appendSlice(vm.backing, "0.");
        try out.appendNTimes(vm.backing, '0', @intCast(-exp - 1));
        try out.appendSlice(vm.backing, digits);
    } else {
        const at: usize = @intCast(exp + 1);
        try out.appendSlice(vm.backing, digits[0..at]);
        if (at < digits.len) {
            try out.append(vm.backing, '.');
            try out.appendSlice(vm.backing, digits[at..]);
        }
    }
    return .{ .string = try vm.heap.newString(out.items) };
}
