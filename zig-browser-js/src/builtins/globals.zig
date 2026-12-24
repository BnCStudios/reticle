const std = @import("std");
const bigint = @import("../bigint.zig");
const common = @import("common.zig");
const install_fn = @import("install.zig");
const numbers = @import("../numbers.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Value = value.Value;
const Vm = vm_mod.Vm;
const vmFromOpaque = common.vmFromOpaque;

pub fn install(vm: *Vm) vm_mod.Error!void {
    // Global constants & helpers
    const constants = [_]struct { []const u8, Value }{
        .{ "undefined", .undefined },
        .{ "NaN", .{ .number = std.math.nan(f64) } },
        .{ "Infinity", .{ .number = std.math.inf(f64) } },
    };
    for (constants) |c| {
        try vm.global_env.define(vm.heap.alloc(), c[0], c[1], true);
        vm.global_env.findOwn(c[0]).?.is_silent = true;
    }
    try install_fn.globalFunction(vm, "parseInt", 2, globalParseInt);
    try install_fn.globalFunction(vm, "parseFloat", 1, globalParseFloat);
    try install_fn.globalFunction(vm, "isNaN", 1, globalIsNaN);
    try install_fn.globalFunction(vm, "isFinite", 1, globalIsFinite);
}

fn globalParseInt(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (args.len == 0) return .{ .number = std.math.nan(f64) };
    const s = try vm.valueToString(args[0]);
    const trimmed = bigint.trimWhitespace(s.bytes);
    try vm.chargeText(s.bytes.len - trimmed.len);
    if (trimmed.len == 0) return .{ .number = std.math.nan(f64) };

    var radix: u8 = 10;
    var radix_is_default = true;
    if (args.len >= 2) {
        const r = (Value{ .number = try vm.toNumber(args[1]) }).toInt32();
        if (r != 0) {
            if (r < 2 or r > 36) return .{ .number = std.math.nan(f64) };
            radix = @intCast(r);
            radix_is_default = false;
        }
    }

    var slice = trimmed;
    var neg = false;
    if (slice[0] == '-') {
        neg = true;
        slice = slice[1..];
    } else if (slice[0] == '+') {
        slice = slice[1..];
    }

    if ((radix_is_default or radix == 16) and
        slice.len >= 2 and slice[0] == '0' and (slice[1] == 'x' or slice[1] == 'X'))
    {
        radix = 16;
        slice = slice[2..];
    }

    var digits: usize = 0;
    while (digits < slice.len) : (digits += 1) _ = std.fmt.charToDigit(slice[digits], radix) catch break;
    if (digits == 0) return .{ .number = std.math.nan(f64) };
    try vm.chargeText(digits);
    // Decimal digits are read exactly, not accumulated.
    const n = if (radix == 10) numbers.parse(slice[0..digits]) else numbers.parseDigits(slice[0..digits], radix).?;
    return .{ .number = if (neg) -n else n };
}

fn globalParseFloat(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (args.len == 0) return .{ .number = std.math.nan(f64) };
    const s = try vm.valueToString(args[0]);
    const trimmed = bigint.trimWhitespace(s.bytes);
    try vm.chargeText(s.bytes.len - trimmed.len);
    if (trimmed.len == 0) return .{ .number = std.math.nan(f64) };

    var end: usize = 0;
    if (end < trimmed.len and (trimmed[end] == '+' or trimmed[end] == '-')) end += 1;
    var has_digit = false;
    while (end < trimmed.len and trimmed[end] >= '0' and trimmed[end] <= '9') : (end += 1) has_digit = true;
    if (end < trimmed.len and trimmed[end] == '.') {
        end += 1;
        while (end < trimmed.len and trimmed[end] >= '0' and trimmed[end] <= '9') : (end += 1) has_digit = true;
    }
    if (std.mem.startsWith(u8, std.mem.trimStart(u8, trimmed[0..@min(trimmed.len, 1)], "+-"), "I") or
        (trimmed.len > 1 and trimmed[1] == 'I'))
    {
        const unsigned = std.mem.trimStart(u8, trimmed, "+-");
        if (std.mem.startsWith(u8, unsigned, "Infinity") and trimmed.len - unsigned.len <= 1) {
            return .{ .number = if (trimmed[0] == '-') -std.math.inf(f64) else std.math.inf(f64) };
        }
    }
    if (!has_digit) return .{ .number = std.math.nan(f64) };
    if (end < trimmed.len and (trimmed[end] == 'e' or trimmed[end] == 'E')) {
        const exp_start = end;
        end += 1;
        if (end < trimmed.len and (trimmed[end] == '+' or trimmed[end] == '-')) end += 1;
        var exp_digits: usize = 0;
        while (end < trimmed.len and trimmed[end] >= '0' and trimmed[end] <= '9') : (end += 1) exp_digits += 1;
        if (exp_digits == 0) end = exp_start;
    }
    try vm.chargeText(end);
    const parsed = std.fmt.parseFloat(f64, trimmed[0..end]) catch std.math.nan(f64);
    return .{ .number = parsed };
}

fn globalIsNaN(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    if (args.len == 0) return .{ .bool_val = true };
    return .{ .bool_val = std.math.isNan(try vmFromOpaque(vm_ptr).toNumber(args[0])) };
}

fn globalIsFinite(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    if (args.len == 0) return .{ .bool_val = false };
    return .{ .bool_val = std.math.isFinite(try vmFromOpaque(vm_ptr).toNumber(args[0])) };
}
