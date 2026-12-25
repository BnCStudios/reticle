//! Web IDL integer types from script values. `T` is the integer that the interface names: `u32` for
//! `unsigned long`, `u64` for `unsigned long long`. Each conversion can run script, so nothing that
//! script can change may be looked up before it.

const std = @import("std");
const js_mod = @import("js");

const Value = js_mod.Value;
const Vm = js_mod.vm.Vm;

/// A type without an extended attribute: the number modulo 2 to the power of its bits.
pub fn modulo(comptime T: type, vm: *Vm, val: Value) js_mod.Error!T {
    const n = @trunc(try vm.toNumber(val));
    if (!std.math.isFinite(n)) return 0;
    // Exact, as every width divides 2^64 and the remainder of floats has no error.
    const magnitude: u64 = @intFromFloat(@rem(@abs(n), 18446744073709551616.0));
    const wrapped = if (n < 0) 0 -% magnitude else magnitude;
    return @bitCast(@as(@Int(.unsigned, @bitSizeOf(T)), @truncate(wrapped)));
}

/// `[EnforceRange]`: a TypeError for what `T` cannot hold, and for NaN and infinity.
pub fn enforceRange(comptime T: type, vm: *Vm, val: Value) js_mod.Error!T {
    const n = @trunc(try vm.toNumber(val));
    // NaN fails both comparisons.
    if (n >= lowest(T) and n <= highest(T)) return @intFromFloat(n);
    return vm.throwJsError("TypeError", "The number is outside the range of " ++ comptime idlName(T));
}

/// `[Clamp]`: the nearest integer that `T` holds, the even one of two. 0 for NaN.
pub fn clamp(comptime T: type, vm: *Vm, val: Value) js_mod.Error!T {
    const n = try vm.toNumber(val);
    if (std.math.isNan(n)) return 0;
    const inside = std.math.clamp(n, lowest(T), highest(T));
    const below = @floor(inside);
    const up = switch (std.math.order(inside - below, 0.5)) {
        .lt => false,
        .gt => true,
        .eq => @rem(below, 2) != 0,
    };
    return @intFromFloat(if (up) below + 1 else below);
}

/// 64 bit types end where numbers stop being exact.
fn highest(comptime T: type) f64 {
    return @floatFromInt(@min(std.math.maxInt(T), std.math.maxInt(u53)));
}

fn lowest(comptime T: type) f64 {
    return @floatFromInt(@max(std.math.minInt(T), -std.math.maxInt(u53)));
}

fn idlName(comptime T: type) []const u8 {
    return switch (T) {
        i8 => "byte",
        u8 => "octet",
        i16 => "short",
        u16 => "unsigned short",
        i32 => "long",
        u32 => "unsigned long",
        i64 => "long long",
        u64 => "unsigned long long",
        else => @compileError("not an integer type of Web IDL"),
    };
}
