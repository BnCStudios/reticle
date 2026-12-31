const std = @import("std");
const common = @import("common.zig");
const ExactSum = @import("../exact_sum.zig").ExactSum;
const install_fn = @import("install.zig");
const number_mod = @import("number.zig");
const numbers = @import("../numbers.zig");
const quick = @import("quick.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Value = value.Value;
const Vm = vm_mod.Vm;
const inf = numbers.inf;
const nan = numbers.nan;
const vmFromOpaque = common.vmFromOpaque;

pub fn install(vm: *Vm) vm_mod.Error!void {
    const math = try vm.heap.newObject(vm.realm.object_proto);
    const constants = [_]struct { []const u8, f64 }{
        .{ "E", std.math.e },
        .{ "LN10", std.math.ln10 },
        .{ "LN2", std.math.ln2 },
        .{ "LOG10E", std.math.log10e },
        .{ "LOG2E", std.math.log2e },
        .{ "PI", std.math.pi },
        .{ "SQRT1_2", std.math.sqrt1_2 },
        .{ "SQRT2", std.math.sqrt2 },
    };
    for (constants) |c| try install_fn.constant(vm, math, c[0], .{ .number = c[1] });
    inline for (@typeInfo(unary).@"struct".decl_names) |name| {
        try install_fn.method(vm, math, name, 1, wrapUnary(@field(unary, name)));
        quick.install(math, name, quick.unary(@field(unary, name)));
    }
    try install_fn.method(vm, math, "atan2", 2, mathAtan2);
    try install_fn.method(vm, math, "hypot", 2, mathHypot);
    try install_fn.method(vm, math, "imul", 2, mathImul);
    try install_fn.method(vm, math, "max", 2, mathMax);
    try install_fn.method(vm, math, "min", 2, mathMin);
    try install_fn.method(vm, math, "pow", 2, mathPow);
    try install_fn.method(vm, math, "random", 0, mathRandom);
    try install_fn.method(vm, math, "sumPrecise", 1, common.native(sumPrecise));
    quick.install(math, "imul", quick.binary(imul));
    math.getOwn("imul").?.native_fn.intrinsic = .math_imul;
    quick.install(math, "max", quick.binary(max));
    quick.install(math, "min", quick.binary(min));
    try install_fn.toStringTag(vm, math, "Math");
    try vm.setGlobal("Math", .{ .object = math });
}

fn mathRandom(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (vm.random_numbers == null) vm.random_numbers = .start(vm.limits.entropy, vm.limits.random_seed);
    return .{ .number = vm.random_numbers.?.next() };
}

fn wrapUnary(comptime func: fn (f64) f64) value.NativeFnPtr {
    return struct {
        fn call(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
            return .{ .number = func(try vmFromOpaque(vm_ptr).toNumber(number_mod.arg(args, 0))) };
        }
    }.call;
}

const unary = struct {
    pub fn abs(x: f64) f64 {
        return @abs(x);
    }
    pub fn acos(x: f64) f64 {
        return std.math.acos(x);
    }
    pub fn acosh(x: f64) f64 {
        return std.math.acosh(x);
    }
    pub fn asin(x: f64) f64 {
        return std.math.asin(x);
    }
    pub fn asinh(x: f64) f64 {
        return std.math.asinh(x);
    }
    pub fn atan(x: f64) f64 {
        return std.math.atan(x);
    }
    pub fn atanh(x: f64) f64 {
        return std.math.atanh(x);
    }
    pub fn cbrt(x: f64) f64 {
        return std.math.cbrt(x);
    }
    pub fn ceil(x: f64) f64 {
        return @ceil(x);
    }
    pub fn clz32(x: f64) f64 {
        return @floatFromInt(@clz(toUint32(x)));
    }
    pub fn cos(x: f64) f64 {
        return if (std.math.isInf(x)) nan else @cos(x);
    }
    pub fn cosh(x: f64) f64 {
        return std.math.cosh(x);
    }
    pub fn f16round(x: f64) f64 {
        return @as(f16, @floatCast(x));
    }
    pub fn exp(x: f64) f64 {
        return @exp(x);
    }
    pub fn expm1(x: f64) f64 {
        return std.math.expm1(x);
    }
    pub fn floor(x: f64) f64 {
        return @floor(x);
    }
    pub fn fround(x: f64) f64 {
        return @as(f32, @floatCast(x));
    }
    pub fn log(x: f64) f64 {
        return if (x < 0) nan else @log(x);
    }
    pub fn log10(x: f64) f64 {
        return if (x < 0) nan else @log10(x);
    }
    pub fn log1p(x: f64) f64 {
        return if (x < -1) nan else std.math.log1p(x);
    }
    pub fn log2(x: f64) f64 {
        return if (x < 0) nan else @log2(x);
    }
    pub fn round(x: f64) f64 {
        // Halves go up, and results of zero keep the sign.
        if (!std.math.isFinite(x) or @trunc(x) == x) return x;
        const below = @floor(x);
        const res = if (x - below >= 0.5) below + 1 else below;
        return std.math.copysign(res, x);
    }
    pub fn sign(x: f64) f64 {
        return if (x > 0) 1 else if (x < 0) -1 else x;
    }
    pub fn sin(x: f64) f64 {
        return if (std.math.isInf(x)) nan else @sin(x);
    }
    pub fn sinh(x: f64) f64 {
        return std.math.sinh(x);
    }
    pub fn sqrt(x: f64) f64 {
        return if (x < 0) nan else @sqrt(x);
    }
    pub fn tan(x: f64) f64 {
        return if (std.math.isInf(x)) nan else @tan(x);
    }
    pub fn tanh(x: f64) f64 {
        return std.math.tanh(x);
    }
    pub fn trunc(x: f64) f64 {
        return @trunc(x);
    }
};

fn toUint32(n: f64) u32 {
    return @bitCast((Value{ .number = n }).toInt32());
}

fn mathAtan2(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const y = try vm.toNumber(number_mod.arg(args, 0));
    const x = try vm.toNumber(number_mod.arg(args, 1));
    return .{ .number = std.math.atan2(y, x) };
}

fn mathHypot(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    var res: f64 = 0;
    var infinite = false;
    for (args) |a| {
        const n = try vm.toNumber(a);
        infinite = infinite or std.math.isInf(n);
        res = std.math.hypot(res, n);
    }
    return .{ .number = if (infinite) inf else res };
}

fn mathImul(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const a = try vm.toNumber(number_mod.arg(args, 0));
    const b = try vm.toNumber(number_mod.arg(args, 1));
    return .{ .number = imul(a, b) };
}

fn imul(a: f64, b: f64) f64 {
    return @floatFromInt(@as(i32, @bitCast(toUint32(a) *% toUint32(b))));
}

fn max(a: f64, b: f64) f64 {
    return extreme(extreme(-inf, a, .gt), b, .gt);
}

fn min(a: f64, b: f64) f64 {
    return extreme(extreme(inf, a, .lt), b, .lt);
}

fn extremum(vm: *Vm, args: []const Value, comptime order: std.math.Order) vm_mod.Error!Value {
    var best: f64 = if (order == .lt) inf else -inf;
    for (args) |a| best = extreme(best, try vm.toNumber(a), order);
    return .{ .number = best };
}

/// The one of two numbers that `Math.max` or `Math.min` returns.
fn extreme(best: f64, n: f64, comptime order: std.math.Order) f64 {
    if (std.math.isNan(n) or std.math.isNan(best)) return nan;
    if (n == 0 and best == 0) return if (std.math.signbit(n) == (order == .lt)) n else best;
    return if (std.math.order(n, best) == order) n else best;
}

fn sumPrecise(vm: *Vm, _: Value, args: []const Value) vm_mod.Error!Value {
    const items = common.arg(args, 0);
    if (items.isNullish()) return vm.throwJsError("TypeError", "Value is not iterable");
    const iteration = try vm.iterateWith(items, try vm.getProperty(items, .{ .symbol = vm.sym_iterator }));
    defer iteration.deinit();
    var sum: ExactSum = .{};
    // What is not finite adds up without rounding.
    var special: f64 = 0;
    var is_negative_zero = true;
    while (try iteration.next()) |item| {
        if (item != .number) return iteration.fail(vm.throwJsError("TypeError", "Math.sumPrecise takes only numbers"));
        const n = item.number;
        is_negative_zero = is_negative_zero and n == 0 and std.math.signbit(n);
        if (std.math.isFinite(n)) sum.add(n) else special += n;
    }
    if (special != 0) return .{ .number = special };
    return .{ .number = if (is_negative_zero) -0.0 else sum.round() };
}

fn mathMax(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    return try extremum(vmFromOpaque(vm_ptr), args, .gt);
}

fn mathMin(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    return try extremum(vmFromOpaque(vm_ptr), args, .lt);
}

fn mathPow(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const base = try vm.toNumber(number_mod.arg(args, 0));
    return .{ .number = numbers.power(base, try vm.toNumber(number_mod.arg(args, 1))) };
}
