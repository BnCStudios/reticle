//! Number conversions, and the Number, Boolean and Math built-ins.

const std = @import("std");
const bigint = @import("bigint.zig");
const value = @import("value.zig");
const vm_mod = @import("vm.zig");
const install_fn = @import("install.zig");

const Value = value.Value;
const Vm = vm_mod.Vm;
const nan = std.math.nan(f64);
const inf = std.math.inf(f64);

fn vmFromOpaque(ptr: *anyopaque) *Vm {
    return @ptrCast(@alignCast(ptr));
}

// ---------------------------------------------------------------------------
// Text
// ---------------------------------------------------------------------------

/// ECMA-262 `StringToNumber`.
pub fn parse(text: []const u8) f64 {
    const s = bigint.trimWhitespace(text);
    if (s.len == 0) return 0;
    if (s.len > 2 and s[0] == '0') {
        const radix: f64 = switch (s[1]) {
            'x', 'X' => 16,
            'o', 'O' => 8,
            'b', 'B' => 2,
            else => 0,
        };
        if (radix != 0) return parseDigits(s[2..], @intFromFloat(radix)) orelse nan;
    }
    const unsigned = if (s[0] == '+' or s[0] == '-') s[1..] else s;
    if (std.mem.eql(u8, unsigned, "Infinity")) return if (s[0] == '-') -inf else inf;
    // The library also accepts `inf`, `nan`, hexadecimal and `_`.
    var digits: usize = 0;
    for (unsigned) |ch| switch (ch) {
        '0'...'9' => digits += 1,
        '.', 'e', 'E', '+', '-' => {},
        else => return nan,
    };
    if (digits == 0) return nan;
    return std.fmt.parseFloat(f64, s) catch nan;
}

/// The value of a run of digits in `radix`, or null if one does not belong. Exact
/// halves of the last place round to even also when more digits follow.
pub fn parseDigits(text: []const u8, radix: u8) ?f64 {
    if (text.len == 0) return null;
    var acc: f64 = 0;
    for (text) |ch| {
        const d = std.fmt.charToDigit(ch, radix) catch return null;
        acc = acc * @as(f64, @floatFromInt(radix)) + @as(f64, @floatFromInt(d));
    }
    if (acc < 9007199254740992.0 or !std.math.isPowerOfTwo(radix)) return acc;

    // Collect 64 bits, remember whether any lower bit was set, and round once.
    const width: u6 = @intCast(std.math.log2_int(u8, radix));
    var bits: u64 = 0;
    var exp: i32 = 0;
    var sticky = false;
    for (text) |ch| {
        const d = std.fmt.charToDigit(ch, radix) catch unreachable;
        var i = width;
        while (i > 0) {
            i -= 1;
            const bit: u64 = (d >> @intCast(i)) & 1;
            if (bits >> 63 == 0) {
                bits = bits << 1 | bit;
            } else {
                exp +|= 1;
                sticky = sticky or bit == 1;
            }
        }
    }
    if (sticky) bits |= 1;
    return std.math.ldexp(@as(f64, @floatFromInt(bits)), exp);
}

/// ECMA-262 `Number::toString` with radix 10.
pub fn formatAlloc(allocator: std.mem.Allocator, n: f64) std.mem.Allocator.Error![]u8 {
    if (std.math.isNan(n)) return try allocator.dupe(u8, "NaN");
    if (std.math.isInf(n)) return try allocator.dupe(u8, if (n > 0) "Infinity" else "-Infinity");
    if (n == 0) return try allocator.dupe(u8, "0");
    if (@trunc(n) == n and @abs(n) < 1e15) {
        const i: i64 = @intFromFloat(n);
        return try std.fmt.allocPrint(allocator, "{d}", .{i});
    }
    var buf: [40]u8 = undefined;
    const text = std.fmt.bufPrint(&buf, "{e}", .{@abs(n)}) catch unreachable;
    const e_pos = std.mem.indexOfScalar(u8, text, 'e').?;
    const exp = std.fmt.parseInt(i32, text[e_pos + 1 ..], 10) catch unreachable;
    var digits_buf: [32]u8 = undefined;
    var digits: std.ArrayListUnmanaged(u8) = .initBuffer(&digits_buf);
    for (text[0..e_pos]) |ch| if (ch != '.') digits.appendAssumeCapacity(ch);
    return layOut(allocator, n < 0, digits.items, exp + 1);
}

/// Write `0.digits * 10^point` as JavaScript does.
fn layOut(allocator: std.mem.Allocator, negative: bool, digits: []const u8, point: i32) std.mem.Allocator.Error![]u8 {
    var out: std.ArrayListUnmanaged(u8) = .empty;
    errdefer out.deinit(allocator);
    if (negative) try out.append(allocator, '-');
    const len: i32 = @intCast(digits.len);
    if (point > 21 or point < -5) {
        try appendExponential(allocator, &out, digits, point - 1);
    } else if (point <= 0) {
        try out.appendSlice(allocator, "0.");
        try out.appendNTimes(allocator, '0', @intCast(-point));
        try out.appendSlice(allocator, digits);
    } else if (point >= len) {
        try out.appendSlice(allocator, digits);
        try out.appendNTimes(allocator, '0', @intCast(point - len));
    } else {
        const at: usize = @intCast(point);
        try out.appendSlice(allocator, digits[0..at]);
        try out.append(allocator, '.');
        try out.appendSlice(allocator, digits[at..]);
    }
    return try out.toOwnedSlice(allocator);
}

fn appendExponential(allocator: std.mem.Allocator, out: *std.ArrayListUnmanaged(u8), digits: []const u8, exp: i32) std.mem.Allocator.Error!void {
    try out.append(allocator, digits[0]);
    if (digits.len > 1) {
        try out.append(allocator, '.');
        try out.appendSlice(allocator, digits[1..]);
    }
    try out.print(allocator, "e{c}{d}", .{ @as(u8, if (exp < 0) '-' else '+'), @abs(exp) });
}

/// The decimal digits of `n * 10^scale` rounded half up. `n` is finite and not negative.
fn scaledDigits(allocator: std.mem.Allocator, n: f64, scale: i32) std.mem.Allocator.Error![]u8 {
    const Big = std.math.big.int.Managed;
    const bits: u64 = @bitCast(n);
    const raw_exp: i32 = @intCast(bits >> 52 & 0x7ff);
    const fraction = bits & (1 << 52) - 1;
    const mantissa = if (raw_exp == 0) fraction else fraction | 1 << 52;
    const exp = @as(i32, @max(raw_exp, 1)) - 1075;

    var num = try Big.initSet(allocator, mantissa);
    defer num.deinit();
    var den = try Big.initSet(allocator, 1);
    defer den.deinit();
    var ten = try Big.initSet(allocator, 10);
    defer ten.deinit();
    var factor = try Big.init(allocator);
    defer factor.deinit();
    try factor.pow(&ten, @abs(scale));
    const scaled = if (scale >= 0) &num else &den;
    var product = try Big.init(allocator);
    defer product.deinit();
    try product.mul(scaled, &factor);
    scaled.swap(&product);
    const shifted = if (exp >= 0) &num else &den;
    try shifted.shiftLeft(shifted, @abs(exp));
    // floor((2 * num + den) / (2 * den))
    try num.shiftLeft(&num, 1);
    try num.add(&num, &den);
    try den.shiftLeft(&den, 1);
    var quotient = try Big.init(allocator);
    defer quotient.deinit();
    var rest = try Big.init(allocator);
    defer rest.deinit();
    try quotient.divFloor(&rest, &num, &den);
    return quotient.toString(allocator, 10, .lower) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.InvalidBase => unreachable,
    };
}

/// `count` significant digits of `n`, which is positive, and its decimal exponent.
fn significantDigits(allocator: std.mem.Allocator, n: f64, count: i32) std.mem.Allocator.Error!struct { []u8, i32 } {
    var exp: i32 = @intFromFloat(@floor(@log10(n)));
    while (true) {
        const digits = try scaledDigits(allocator, n, count - 1 - exp);
        const len: i32 = @intCast(digits.len);
        if (len == count) return .{ digits, exp };
        allocator.free(digits);
        // The logarithm was off by one, or rounding carried into a new digit.
        exp += if (len > count) 1 else -1;
    }
}

// ---------------------------------------------------------------------------
// Operators
// ---------------------------------------------------------------------------

pub fn remainder(a: f64, b: f64) f64 {
    if (std.math.isNan(a) or std.math.isNan(b) or std.math.isInf(a) or b == 0) return nan;
    if (std.math.isInf(b) or a == 0) return a;
    return std.math.copysign(@rem(@abs(a), @abs(b)), a);
}

pub fn power(base: f64, exponent: f64) f64 {
    if (std.math.isNan(exponent)) return nan;
    if (@abs(base) == 1 and std.math.isInf(exponent)) return nan;
    return std.math.pow(f64, base, exponent);
}

// ---------------------------------------------------------------------------
// Built-ins
// ---------------------------------------------------------------------------

pub fn install(vm: *Vm) vm_mod.Error!void {
    const boolean_ctor = try install_fn.constructor(vm, "Boolean", 1, booleanCtor, vm.boolean_proto);
    _ = boolean_ctor;
    (try vm.boolean_proto.ensureRare(vm.heap.alloc())).primitive = .{ .bool_val = false };
    try install_fn.method(vm, vm.boolean_proto, "toString", 0, booleanToString);
    try install_fn.method(vm, vm.boolean_proto, "valueOf", 0, booleanValueOf);

    const number = (try install_fn.constructor(vm, "Number", 1, numberCtor, vm.number_proto)).props.?;
    (try vm.number_proto.ensureRare(vm.heap.alloc())).primitive = .{ .number = 0 };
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
        try number.defineHidden(vm.heap.alloc(), name, vm.getGlobal(name).?);
    }
    try install_fn.method(vm, vm.number_proto, "toString", 1, numberToString);
    try install_fn.method(vm, vm.number_proto, "toLocaleString", 0, numberToLocaleString);
    try install_fn.method(vm, vm.number_proto, "valueOf", 0, numberValueOf);
    try install_fn.method(vm, vm.number_proto, "toFixed", 1, numberToFixed);
    try install_fn.method(vm, vm.number_proto, "toExponential", 1, numberToExponential);
    try install_fn.method(vm, vm.number_proto, "toPrecision", 1, numberToPrecision);

    try installMath(vm);
}

/// The primitive of kind `tag` in `this_val` or in the wrapper object it is.
fn thisPrimitive(vm: *Vm, this_val: Value, comptime tag: std.meta.Tag(Value), comptime name: []const u8) vm_mod.Error!@FieldType(Value, @tagName(tag)) {
    if (this_val == tag) return @field(this_val, @tagName(tag));
    if (this_val == .object) {
        if (this_val.object.primitive()) |p| if (p == tag) return @field(p, @tagName(tag));
    }
    return vm.throwJsError("TypeError", "Receiver is not a " ++ name);
}

fn arg(args: []const Value, i: usize) Value {
    return if (i < args.len) args[i] else .undefined;
}

/// The result of a constructor of primitives: a wrapper object after `new`.
pub fn wrapIfNew(vm: *Vm, prim: Value) vm_mod.Error!Value {
    return if (vm.in_construct_call) try vm.toObject(prim) else prim;
}

fn booleanCtor(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    return try wrapIfNew(vmFromOpaque(vm_ptr), .{ .bool_val = arg(args, 0).isTruthy() });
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
    const in_new = vm.in_construct_call;
    var prim: Value = if (args.len == 0) .{ .number = 0 } else try vm.toNumeric(args[0]);
    if (prim == .bigint) {
        try vm.chargeBigInt(bigint.linearCost(prim.bigint.limbs.len, 0));
        const n = prim.bigint.toF64();
        prim = .{ .number = n };
    }
    return if (in_new) try vm.toObject(prim) else prim;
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
    const text = try formatAlloc(vm.backing, n);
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
    const digits = try scaledDigits(vm.backing, @abs(n), @intCast(places));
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
        try appendExponential(vm.backing, &out, zeros[0 .. places + 1], 0);
    } else {
        const digits, const exp = try significantDigits(vm.backing, @abs(n), @intCast(places + 1));
        defer vm.backing.free(digits);
        try appendExponential(vm.backing, &out, digits, exp);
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
    } else try significantDigits(vm.backing, @abs(n), precision);
    defer vm.backing.free(digits);
    if (exp < -6 or exp >= precision) {
        try appendExponential(vm.backing, &out, digits, exp);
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

// ---------------------------------------------------------------------------
// Math
// ---------------------------------------------------------------------------

fn installMath(vm: *Vm) vm_mod.Error!void {
    const math = try vm.heap.newObject(vm.object_proto);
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
    }
    try install_fn.method(vm, math, "atan2", 2, mathAtan2);
    try install_fn.method(vm, math, "hypot", 2, mathHypot);
    try install_fn.method(vm, math, "imul", 2, mathImul);
    try install_fn.method(vm, math, "max", 2, mathMax);
    try install_fn.method(vm, math, "min", 2, mathMin);
    try install_fn.method(vm, math, "pow", 2, mathPow);
    try install_fn.toStringTag(vm, math, "Math");
    try vm.setGlobal("Math", .{ .object = math });
}

fn wrapUnary(comptime func: fn (f64) f64) value.NativeFnPtr {
    return struct {
        fn call(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
            return .{ .number = func(try vmFromOpaque(vm_ptr).toNumber(arg(args, 0))) };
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
    const y = try vm.toNumber(arg(args, 0));
    const x = try vm.toNumber(arg(args, 1));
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
    const a = toUint32(try vm.toNumber(arg(args, 0)));
    const b = toUint32(try vm.toNumber(arg(args, 1)));
    return .{ .number = @floatFromInt(@as(i32, @bitCast(a *% b))) };
}

fn extremum(vm: *Vm, args: []const Value, comptime order: std.math.Order) vm_mod.Error!Value {
    var best: f64 = if (order == .lt) inf else -inf;
    for (args) |a| {
        const n = try vm.toNumber(a);
        if (std.math.isNan(n) or std.math.isNan(best)) {
            best = nan;
        } else if (n == 0 and best == 0) {
            if (std.math.signbit(n) == (order == .lt)) best = n;
        } else if (std.math.order(n, best) == order) {
            best = n;
        }
    }
    return .{ .number = best };
}

fn mathMax(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    return try extremum(vmFromOpaque(vm_ptr), args, .gt);
}

fn mathMin(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    return try extremum(vmFromOpaque(vm_ptr), args, .lt);
}

fn mathPow(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const base = try vm.toNumber(arg(args, 0));
    return .{ .number = power(base, try vm.toNumber(arg(args, 1))) };
}
