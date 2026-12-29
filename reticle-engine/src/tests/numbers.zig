//! Web IDL integers from script values.

const std = @import("std");
const js_mod = @import("js");
const numbers = @import("engine").bridge.numbers;

const testing = std.testing;
const inf = std.math.inf(f64);
const nan = std.math.nan(f64);
const exact = 9007199254740991;

fn num(n: f64) js_mod.Value {
    return .{ .number = n };
}

test "plain integer types wrap around" {
    var js = try js_mod.Engine.init(testing.allocator, .{});
    defer js.deinit();
    const vm = &js.inner;
    for ([_]struct { f64, u32 }{
        .{ 0, 0 },                   .{ -0.0, 0 },                   .{ 1.9, 1 },    .{ -0.9, 0 }, .{ -1, 4294967295 },
        .{ 4294967295, 4294967295 }, .{ 4294967296, 0 },             .{ nan, 0 },    .{ inf, 0 },  .{ -inf, 0 },
        .{ 1e300, 0 },               .{ -4294967297.5, 4294967295 }, .{ -1e300, 0 },
    }) |case| try testing.expectEqual(case[1], try numbers.modulo(u32, vm, num(case[0])));
    for ([_]struct { f64, i32 }{ .{ 2147483648, -2147483648 }, .{ 4294967295, -1 }, .{ -2147483649, 2147483647 }, .{ -3.7, -3 } }) |case| {
        try testing.expectEqual(case[1], try numbers.modulo(i32, vm, num(case[0])));
    }
    try testing.expectEqual(44, try numbers.modulo(u8, vm, num(300)));
    try testing.expectEqual(-56, try numbers.modulo(i8, vm, num(200)));
    try testing.expectEqual(std.math.maxInt(u64), try numbers.modulo(u64, vm, num(-1)));
    try testing.expectEqual(-1, try numbers.modulo(i64, vm, num(-1)));
    try testing.expectEqual(0, try numbers.modulo(u64, vm, num(18446744073709551616.0)));
    try testing.expectEqual(@as(u64, 1) << 63, try numbers.modulo(u64, vm, num(-9223372036854775808.0)));
}

test "EnforceRange throws a TypeError outside the range" {
    var js = try js_mod.Engine.init(testing.allocator, .{});
    defer js.deinit();
    const vm = &js.inner;
    for ([_]f64{ -1, 4294967296, 1e300, -1e300, nan, inf, -inf }) |n| {
        try testing.expectError(error.JsException, numbers.enforceRange(u32, vm, num(n)));
        try testing.expectEqualStrings("TypeError", js.lastException().?.err.name);
    }
    for ([_]f64{ exact + 1, 1e30, 18446744073709551616.0, -1 }) |n| {
        try testing.expectError(error.JsException, numbers.enforceRange(u64, vm, num(n)));
    }
    try testing.expectError(error.JsException, numbers.enforceRange(i64, vm, num(-exact - 1)));
    try testing.expectError(error.JsException, numbers.enforceRange(i8, vm, num(-129)));
    try testing.expectEqual(0, try numbers.enforceRange(u32, vm, num(-0.9)));
    try testing.expectEqual(4294967295, try numbers.enforceRange(u32, vm, num(4294967295.9)));
    try testing.expectEqual(exact, try numbers.enforceRange(u64, vm, num(exact)));
    try testing.expectEqual(-exact, try numbers.enforceRange(i64, vm, num(-exact)));
    try testing.expectEqual(-128, try numbers.enforceRange(i8, vm, num(-128.9)));
}

test "Clamp takes the nearest integer, the even one of two" {
    var js = try js_mod.Engine.init(testing.allocator, .{});
    defer js.deinit();
    const vm = &js.inner;
    for ([_]struct { f64, u8 }{
        .{ nan, 0 }, .{ -5, 0 }, .{ -inf, 0 }, .{ inf, 255 }, .{ 255.5, 255 }, .{ 0.5, 0 }, .{ 1.5, 2 }, .{ 2.5, 2 }, .{ 2.4, 2 }, .{ 2.6, 3 },
    }) |case| try testing.expectEqual(case[1], try numbers.clamp(u8, vm, num(case[0])));
    try testing.expectEqual(-2, try numbers.clamp(i32, vm, num(-1.5)));
    try testing.expectEqual(-2, try numbers.clamp(i32, vm, num(-2.5)));
    try testing.expectEqual(exact, try numbers.clamp(u64, vm, num(1e300)));
    try testing.expectEqual(-exact, try numbers.clamp(i64, vm, num(-1e300)));
}

test "values are converted to numbers as script does it" {
    var js = try js_mod.Engine.init(testing.allocator, .{});
    defer js.deinit();
    const vm = &js.inner;
    try testing.expectEqual(16, try numbers.enforceRange(u32, vm, try js.eval("'0x10'")));
    try testing.expectEqual(7, try numbers.modulo(u32, vm, try js.eval("({ valueOf() { return 7; } })")));
    try testing.expectEqual(0, try numbers.clamp(u32, vm, .undefined));
    try testing.expectError(error.JsException, numbers.enforceRange(u32, vm, .undefined));
    try testing.expectError(error.JsException, numbers.modulo(u32, vm, try js.eval("1n")));
    try testing.expectError(error.JsException, numbers.clamp(u32, vm, try js.eval("({ valueOf() { throw 1; } })")));
    try testing.expectEqual(1, js.lastException().?.number);
}
