const std = @import("std");
const bigint = @import("../bigint.zig");
const common = @import("common.zig");
const install_fn = @import("install.zig");
const numbers = @import("../numbers.zig");
const string = @import("string.zig");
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
    for (constants) |c| try install_fn.constant(vm, vm.realm.global_object, c[0], c[1]);
    try install_fn.globalFunction(vm, "parseInt", 2, globalParseInt);
    try install_fn.globalFunction(vm, "parseFloat", 1, globalParseFloat);
    try install_fn.globalFunction(vm, "isNaN", 1, globalIsNaN);
    try install_fn.globalFunction(vm, "isFinite", 1, globalIsFinite);
    try install_fn.globalFunction(vm, "escape", 1, common.native(escape));
    try install_fn.globalFunction(vm, "unescape", 1, common.native(unescape));
}

/// Annex B.2.1.1. It counts in units of UTF-16.
fn escape(vm: *Vm, _: Value, args: []const Value) vm_mod.Error!Value {
    const s = try vm.valueToString(common.arg(args, 0));
    try vm.chargeElements(2 * s.bytes.len);
    var out: std.ArrayListUnmanaged(u8) = .empty;
    defer out.deinit(vm.backing);
    var i: usize = 0;
    while (i < s.bytes.len) {
        const step = value.string.decode(s.bytes[i..]);
        defer i += step.len;
        const cp = step.cp.?;
        if (cp < 0x80 and (std.ascii.isAlphanumeric(@intCast(cp)) or std.mem.findScalar(u8, "@*_+-./", @intCast(cp)) != null)) {
            try string.appendText(vm, &out, s.bytes[i..][0..1]);
            continue;
        }
        var buf: [12]u8 = undefined;
        try string.appendText(vm, &out, if (cp < 0x100)
            std.fmt.bufPrint(&buf, "%{X:0>2}", .{cp}) catch unreachable
        else if (cp < 0x10000)
            std.fmt.bufPrint(&buf, "%u{X:0>4}", .{cp}) catch unreachable
        else
            std.fmt.bufPrint(&buf, "%u{X:0>4}%u{X:0>4}", .{ 0xD800 + ((cp - 0x10000) >> 10), 0xDC00 + ((cp - 0x10000) & 0x3FF) }) catch unreachable);
    }
    return .{ .string = try vm.heap.newString(out.items) };
}

/// Annex B.2.1.2. What is no whole escape stays as it is.
fn unescape(vm: *Vm, _: Value, args: []const Value) vm_mod.Error!Value {
    const s = try vm.valueToString(common.arg(args, 0));
    const text = s.bytes;
    try vm.chargeElements(text.len);
    var out: std.ArrayListUnmanaged(u8) = .empty;
    defer out.deinit(vm.backing);
    var i: usize = 0;
    while (i < text.len) {
        const step = value.string.decode(text[i..]);
        var unit: u21 = step.cp.?;
        var len: usize = step.len;
        if (unit == '%') {
            if (hexAt(text, i + 1, 2)) |byte| {
                unit = byte;
                len = 3;
            } else if (i + 1 < text.len and text[i + 1] == 'u') if (hexAt(text, i + 2, 4)) |two| {
                unit = two;
                len = 6;
            };
        }
        // Two halves that meet become one character.
        try value.string.appendCodePoint(vm.backing, &out, unit);
        i += len;
    }
    return .{ .string = try vm.heap.newString(out.items) };
}

fn hexAt(text: []const u8, start: usize, comptime count: usize) ?u16 {
    if (start + count > text.len) return null;
    var out: u16 = 0;
    for (text[start..][0..count]) |c| out = out << 4 | (std.fmt.charToDigit(c, 16) catch return null);
    return out;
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
