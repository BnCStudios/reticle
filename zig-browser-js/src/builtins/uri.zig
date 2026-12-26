//! encodeURI, encodeURIComponent, decodeURI and decodeURIComponent.

const std = @import("std");
const common = @import("common.zig");
const install_fn = @import("install.zig");
const string = @import("string.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Error = vm_mod.Error;
const Value = value.Value;
const Vm = vm_mod.Vm;
const arg = common.arg;
const native = common.native;

const Set = std.StaticBitSet(128);

fn setOf(comptime chars: []const u8) Set {
    var set = Set.empty;
    for (chars) |c| set.set(c);
    return set;
}

const reserved = setOf(";/?:@&=+$,#");
const unescaped = blk: {
    var set = setOf("-_.!~*'()");
    for (0..128) |c| if (std.ascii.isAlphanumeric(c)) set.set(c);
    break :blk set;
};

pub fn install(vm: *Vm) Error!void {
    try install_fn.globalFunction(vm, "decodeURI", 1, native(decodeUri));
    try install_fn.globalFunction(vm, "decodeURIComponent", 1, native(decodeUriComponent));
    try install_fn.globalFunction(vm, "encodeURI", 1, native(encodeUri));
    try install_fn.globalFunction(vm, "encodeURIComponent", 1, native(encodeUriComponent));
}

fn encodeUri(vm: *Vm, _: Value, args: []const Value) Error!Value {
    return try encode(vm, arg(args, 0), comptime unescaped.unionWith(reserved));
}

fn encodeUriComponent(vm: *Vm, _: Value, args: []const Value) Error!Value {
    return try encode(vm, arg(args, 0), unescaped);
}

fn decodeUri(vm: *Vm, _: Value, args: []const Value) Error!Value {
    return try decode(vm, arg(args, 0), reserved);
}

fn decodeUriComponent(vm: *Vm, _: Value, args: []const Value) Error!Value {
    return try decode(vm, arg(args, 0), Set.empty);
}

fn malformed(vm: *Vm) Error {
    return vm.throwJsError("URIError", "URI malformed");
}

fn encode(vm: *Vm, val: Value, kept: Set) Error!Value {
    const s = try vm.valueToString(val);
    try vm.chargeElements(2 * s.bytes.len);
    if (value.string.nextHalf(s.bytes, 0) != null) return malformed(vm);
    var out: std.ArrayListUnmanaged(u8) = .empty;
    defer out.deinit(vm.backing);
    var start: usize = 0;
    for (s.bytes, 0..) |c, i| {
        if (c < 128 and kept.isSet(c)) continue;
        try string.appendText(vm, &out, s.bytes[start..i]);
        const digits = "0123456789ABCDEF";
        try string.appendText(vm, &out, &.{ '%', digits[c >> 4], digits[c & 15] });
        start = i + 1;
    }
    if (start == 0) return .{ .string = s };
    try string.appendText(vm, &out, s.bytes[start..]);
    return .{ .string = try vm.heap.newString(out.items) };
}

/// Escapes of the characters in `kept` stay as they are.
fn decode(vm: *Vm, val: Value, kept: Set) Error!Value {
    const s = try vm.valueToString(val);
    const text = s.bytes;
    try vm.chargeElements(text.len);
    var out: std.ArrayListUnmanaged(u8) = .empty;
    defer out.deinit(vm.backing);
    var start: usize = 0;
    var i: usize = 0;
    while (std.mem.indexOfScalarPos(u8, text, i, '%')) |at| {
        const first = escapedByte(text, at) orelse return malformed(vm);
        if (first < 128 and kept.isSet(first)) {
            i = at + 3;
            continue;
        }
        const len = std.unicode.utf8ByteSequenceLength(first) catch return malformed(vm);
        var char: [4]u8 = undefined;
        for (char[0..len], 0..) |*byte, k| byte.* = escapedByte(text, at + 3 * k) orelse return malformed(vm);
        if (!std.unicode.utf8ValidateSlice(char[0..len])) return malformed(vm);
        try string.appendText(vm, &out, text[start..at]);
        try string.appendText(vm, &out, char[0..len]);
        i = at + 3 * @as(usize, len);
        start = i;
    }
    if (start == 0) return .{ .string = s };
    try string.appendText(vm, &out, text[start..]);
    return .{ .string = try vm.heap.newString(out.items) };
}

/// The byte that the `%XX` at `at` stands for.
fn escapedByte(text: []const u8, at: usize) ?u8 {
    if (at + 3 > text.len or text[at] != '%') return null;
    const high = std.fmt.charToDigit(text[at + 1], 16) catch return null;
    const low = std.fmt.charToDigit(text[at + 2], 16) catch return null;
    return high << 4 | low;
}
