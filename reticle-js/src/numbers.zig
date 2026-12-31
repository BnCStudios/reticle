//! Number conversions, and the Number, Boolean and Math built-ins.

const std = @import("std");
const bigint = @import("bigint.zig");

pub const nan = std.math.nan(f64);
pub const inf = std.math.inf(f64);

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
    var buf: [max_len]u8 = undefined;
    return try allocator.dupe(u8, format(&buf, n));
}

/// More than any number takes: a sign, 17 digits and `0.00000` before them, or an exponent.
pub const max_len = 32;

/// `formatAlloc` without memory of its own.
pub fn format(buf: *[max_len]u8, n: f64) []const u8 {
    if (std.math.isNan(n)) return "NaN";
    if (std.math.isInf(n)) return if (n > 0) "Infinity" else "-Infinity";
    if (n == 0) return "0";
    if (@trunc(n) == n and @abs(n) < 1e15) {
        const i: i64 = @intFromFloat(n);
        return std.fmt.bufPrint(buf, "{d}", .{i}) catch unreachable;
    }
    var spelled: [40]u8 = undefined;
    const text = std.fmt.bufPrint(&spelled, "{e}", .{@abs(n)}) catch unreachable;
    const e_pos = std.mem.indexOfScalar(u8, text, 'e').?;
    const exp = std.fmt.parseInt(i32, text[e_pos + 1 ..], 10) catch unreachable;
    var digits_buf: [32]u8 = undefined;
    var digits: std.ArrayListUnmanaged(u8) = .initBuffer(&digits_buf);
    for (text[0..e_pos]) |ch| if (ch != '.') digits.appendAssumeCapacity(ch);
    var out: std.ArrayListUnmanaged(u8) = .initBuffer(buf);
    layOut(&out, n < 0, digits.items, exp + 1);
    return out.items;
}

/// Write `0.digits * 10^point` as JavaScript does.
fn layOut(out: *std.ArrayListUnmanaged(u8), negative: bool, digits: []const u8, point: i32) void {
    if (negative) out.appendAssumeCapacity('-');
    const len: i32 = @intCast(digits.len);
    if (point > 21 or point < -5) {
        appendExponential(.failing, out, digits, point - 1) catch unreachable;
    } else if (point <= 0) {
        out.appendSliceAssumeCapacity("0.");
        out.appendNTimesAssumeCapacity('0', @intCast(-point));
        out.appendSliceAssumeCapacity(digits);
    } else if (point >= len) {
        out.appendSliceAssumeCapacity(digits);
        out.appendNTimesAssumeCapacity('0', @intCast(point - len));
    } else {
        const at: usize = @intCast(point);
        out.appendSliceAssumeCapacity(digits[0..at]);
        out.appendAssumeCapacity('.');
        out.appendSliceAssumeCapacity(digits[at..]);
    }
}

pub fn appendExponential(allocator: std.mem.Allocator, out: *std.ArrayListUnmanaged(u8), digits: []const u8, exp: i32) std.mem.Allocator.Error!void {
    try out.append(allocator, digits[0]);
    if (digits.len > 1) {
        try out.append(allocator, '.');
        try out.appendSlice(allocator, digits[1..]);
    }
    try out.print(allocator, "e{c}{d}", .{ @as(u8, if (exp < 0) '-' else '+'), @abs(exp) });
}

/// The decimal digits of `n * 10^scale` rounded half up. `n` is finite and not negative.
pub fn scaledDigits(allocator: std.mem.Allocator, n: f64, scale: i32) std.mem.Allocator.Error![]u8 {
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
pub fn significantDigits(allocator: std.mem.Allocator, n: f64, count: i32) std.mem.Allocator.Error!struct { []u8, i32 } {
    var exp: i32 = @intFromFloat(@floor(@log10(n)));
    while (true) {
        const digits = try scaledDigits(allocator, n, count - 1 - exp);
        const len: i32 = @intCast(digits.len);
        if (len == count) {
            // What was rounded up to a power of ten can be nearer with one digit more.
            if (digits[0] == '1' and std.mem.trimEnd(u8, digits, "0").len == 1) {
                errdefer allocator.free(digits);
                const nearer = try scaledDigits(allocator, n, count - exp);
                if (nearer.len == digits.len) {
                    allocator.free(digits);
                    return .{ nearer, exp - 1 };
                }
                allocator.free(nearer);
            }
            return .{ digits, exp };
        }
        allocator.free(digits);
        // The logarithm was off by one, or rounding carried into a new digit.
        exp += if (len > count) 1 else -1;
    }
}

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
