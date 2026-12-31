//! The methods of Uint8Array for base64 and hexadecimal text.

const std = @import("std");
const common = @import("common.zig");
const install_fn = @import("install.zig");
const typed_arrays = @import("typed_arrays.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Error = vm_mod.Error;
const Value = value.Value;
const Vm = vm_mod.Vm;
const arg = common.arg;
const native = common.native;

pub fn install(vm: *Vm) Error!void {
    const statics = try install_fn.statics(vm, vm.realm.typed_array_ctors.get(.uint8));
    try install_fn.method(vm, statics, "fromBase64", 1, native(fromBase64));
    try install_fn.method(vm, statics, "fromHex", 1, native(fromHex));
    const proto = vm.realm.typed_array_protos.get(.uint8);
    try install_fn.method(vm, proto, "setFromBase64", 1, native(setFromBase64));
    try install_fn.method(vm, proto, "setFromHex", 1, native(setFromHex));
    try install_fn.method(vm, proto, "toBase64", 0, native(toBase64));
    try install_fn.method(vm, proto, "toHex", 0, native(toHex));
}

const Alphabet = enum { base64, base64url };

/// What happens to the last characters when they are not four.
const LastChunk = enum { loose, strict, @"stop-before-partial" };

fn requireBytes(vm: *Vm, this_val: Value) Error!*value.JsTypedArray {
    if (this_val != .typed_array or this_val.typed_array.kind != .uint8) return vm.throwJsError("TypeError", "Receiver is not a Uint8Array");
    return this_val.typed_array;
}

fn requireText(vm: *Vm, val: Value) Error![]const u8 {
    if (val != .string) return vm.throwJsError("TypeError", "The argument must be a string");
    return val.string.bytes;
}

fn optionsOf(vm: *Vm, val: Value) Error!Value {
    if (val != .undefined and !val.isObjectLike()) return vm.throwJsError("TypeError", "The options must be an object");
    return val;
}

/// The option called `name`, which is not converted to a string.
fn choice(vm: *Vm, options: Value, comptime name: []const u8, comptime default: anytype) Error!@TypeOf(default) {
    if (options == .undefined) return default;
    const val = try vm.getNamed(options, name);
    if (val == .undefined) return default;
    if (val == .string) if (std.meta.stringToEnum(@TypeOf(default), val.string.bytes)) |chosen| return chosen;
    return vm.throwJsError("TypeError", "Invalid value for the option " ++ name);
}

const Decoded = struct { read: usize = 0, written: usize = 0, is_valid: bool = true };

fn isSpace(char: u8) bool {
    return switch (char) {
        '\t', '\n', 0x0c, '\r', ' ' => true,
        else => false,
    };
}

fn sextet(char: u8, alphabet: Alphabet) ?u24 {
    return switch (char) {
        'A'...'Z' => char - 'A',
        'a'...'z' => char - 'a' + 26,
        '0'...'9' => char - '0' + 52,
        '+', '/' => if (alphabet == .base64) (if (char == '+') 62 else 63) else null,
        '-', '_' => if (alphabet == .base64url) (if (char == '-') 62 else 63) else null,
        else => null,
    };
}

/// ECMA-262 `FromBase64`: as much of `text` as `out` has room for.
fn decodeBase64(text: []const u8, alphabet: Alphabet, last_chunk: LastChunk, out: []u8) Decoded {
    var done: Decoded = .{};
    if (out.len == 0) return done;
    var chunk: u24 = 0;
    var chunk_len: usize = 0;
    var i: usize = 0;
    while (true) {
        while (i < text.len and isSpace(text[i])) i += 1;
        if (i == text.len) {
            if (chunk_len > 0) switch (last_chunk) {
                .@"stop-before-partial" => return done,
                .strict => return invalid(done),
                .loose => {
                    if (chunk_len == 1) return invalid(done);
                    putPartial(&done, chunk, chunk_len, out);
                },
            };
            done.read = text.len;
            return done;
        }
        const char = text[i];
        i += 1;
        if (char == '=') {
            if (chunk_len < 2) return invalid(done);
            while (i < text.len and isSpace(text[i])) i += 1;
            if (chunk_len == 2) {
                if (i == text.len) return if (last_chunk == .@"stop-before-partial") done else invalid(done);
                if (text[i] == '=') i += 1;
                while (i < text.len and isSpace(text[i])) i += 1;
            }
            if (i < text.len) return invalid(done);
            const extra_bits: u24 = if (chunk_len == 2) 0xf else 0x3;
            if (last_chunk == .strict and chunk & extra_bits != 0) return invalid(done);
            putPartial(&done, chunk, chunk_len, out);
            done.read = text.len;
            return done;
        }
        const bits = sextet(char, alphabet) orelse return invalid(done);
        const room = out.len - done.written;
        if ((room == 1 and chunk_len == 2) or (room == 2 and chunk_len == 3)) return done;
        chunk = chunk << 6 | bits;
        chunk_len += 1;
        if (chunk_len < 4) continue;
        std.mem.writeInt(u24, out[done.written..][0..3], chunk, .big);
        done.written += 3;
        done.read = i;
        chunk = 0;
        chunk_len = 0;
        if (done.written == out.len) return done;
    }
}

fn invalid(done: Decoded) Decoded {
    return .{ .read = done.read, .written = done.written, .is_valid = false };
}

/// Write the one or two bytes in two or three characters.
fn putPartial(done: *Decoded, chunk: u24, chunk_len: usize, out: []u8) void {
    const bits = if (chunk_len == 2) chunk << 12 else chunk << 6;
    var bytes: [3]u8 = undefined;
    std.mem.writeInt(u24, &bytes, bits, .big);
    @memcpy(out[done.written..][0 .. chunk_len - 1], bytes[0 .. chunk_len - 1]);
    done.written += chunk_len - 1;
}

/// ECMA-262 `FromHex`.
fn decodeHex(text: []const u8, out: []u8) Decoded {
    var done: Decoded = .{};
    if (value.string.unitCount(text) % 2 != 0) return invalid(done);
    while (done.read < text.len and done.written < out.len) : (done.read += 2) {
        const high = std.fmt.charToDigit(text[done.read], 16) catch return invalid(done);
        const low = std.fmt.charToDigit(text[done.read + 1], 16) catch return invalid(done);
        out[done.written] = high << 4 | low;
        done.written += 1;
    }
    return done;
}

fn newBytes(vm: *Vm, done: Decoded, bytes: []const u8) Error!Value {
    if (!done.is_valid) return vm.throwJsError("SyntaxError", "The string does not have the right format");
    const out = try typed_arrays.allocate(vm, .uint8, done.written);
    @memcpy(out.byteSlice(), bytes[0..done.written]);
    return .{ .typed_array = out };
}

fn counts(vm: *Vm, done: Decoded) Error!Value {
    if (!done.is_valid) return vm.throwJsError("SyntaxError", "The string does not have the right format");
    const out = try vm.heap.newObject(vm.realm.object_proto);
    try out.set(vm.heap.alloc(), "read", common.number(done.read));
    try out.set(vm.heap.alloc(), "written", common.number(done.written));
    return .{ .object = out };
}

fn fromBase64(vm: *Vm, _: Value, args: []const Value) Error!Value {
    const text = try requireText(vm, arg(args, 0));
    const options = try optionsOf(vm, arg(args, 1));
    const alphabet = try choice(vm, options, "alphabet", Alphabet.base64);
    const last_chunk = try choice(vm, options, "lastChunkHandling", LastChunk.loose);
    try vm.chargeBytes(text.len);
    const bytes = try vm.backing.alloc(u8, (text.len / 4 + 1) * 3);
    defer vm.backing.free(bytes);
    return try newBytes(vm, decodeBase64(text, alphabet, last_chunk, bytes), bytes);
}

fn setFromBase64(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
    const into = try requireBytes(vm, this_val);
    const text = try requireText(vm, arg(args, 0));
    const options = try optionsOf(vm, arg(args, 1));
    const alphabet = try choice(vm, options, "alphabet", Alphabet.base64);
    const last_chunk = try choice(vm, options, "lastChunkHandling", LastChunk.loose);
    _ = try typed_arrays.validate(vm, this_val);
    try vm.chargeBytes(text.len);
    return try counts(vm, decodeBase64(text, alphabet, last_chunk, into.byteSlice()));
}

fn fromHex(vm: *Vm, _: Value, args: []const Value) Error!Value {
    const text = try requireText(vm, arg(args, 0));
    try vm.chargeBytes(text.len);
    const bytes = try vm.backing.alloc(u8, text.len / 2);
    defer vm.backing.free(bytes);
    return try newBytes(vm, decodeHex(text, bytes), bytes);
}

fn setFromHex(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
    const into = try requireBytes(vm, this_val);
    const text = try requireText(vm, arg(args, 0));
    _ = try typed_arrays.validate(vm, this_val);
    try vm.chargeBytes(text.len);
    return try counts(vm, decodeHex(text, into.byteSlice()));
}

fn toBase64(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
    const from = try requireBytes(vm, this_val);
    const options = try optionsOf(vm, arg(args, 0));
    const alphabet = try choice(vm, options, "alphabet", Alphabet.base64);
    const omits_padding = options != .undefined and (try vm.getNamed(options, "omitPadding")).isTruthy();
    _ = try typed_arrays.validate(vm, this_val);
    const bytes = from.byteSlice();
    try vm.chargeBytes(bytes.len);
    const codecs = switch (alphabet) {
        .base64 => .{ std.base64.standard, std.base64.standard_no_pad },
        .base64url => .{ std.base64.url_safe, std.base64.url_safe_no_pad },
    };
    const encoder = if (omits_padding) codecs[1].Encoder else codecs[0].Encoder;
    const size = encoder.calcSize(bytes.len);
    if (size > vm.limits.heap.max_string_bytes) return error.StringLimitExceeded;
    const text = try vm.backing.alloc(u8, size);
    defer vm.backing.free(text);
    return .{ .string = try vm.heap.newString(encoder.encode(text, bytes)) };
}

fn toHex(vm: *Vm, this_val: Value, _: []const Value) Error!Value {
    const from = try requireBytes(vm, this_val);
    _ = try typed_arrays.validate(vm, this_val);
    const bytes = from.byteSlice();
    try vm.chargeBytes(bytes.len);
    if (bytes.len > vm.limits.heap.max_string_bytes / 2) return error.StringLimitExceeded;
    const text = try vm.backing.alloc(u8, bytes.len * 2);
    defer vm.backing.free(text);
    for (bytes, 0..) |byte, i| text[2 * i ..][0..2].* = std.fmt.hex(byte);
    return .{ .string = try vm.heap.newString(text) };
}

test "base64 stops where the room ends and keeps what came before an error" {
    var out: [5]u8 = undefined;
    try std.testing.expectEqual(Decoded{ .read = 4, .written = 3 }, decodeBase64("Zm9vYmFy", .base64, .loose, &out));
    try std.testing.expectEqual(Decoded{ .read = 4, .written = 3, .is_valid = false }, decodeBase64("Zm9v Ym.y", .base64, .loose, &out));
    try std.testing.expectEqual(Decoded{ .read = 8, .written = 4 }, decodeBase64("Zm9vYg==", .base64, .strict, &out));
    try std.testing.expectEqual(Decoded{ .read = 4, .written = 3 }, decodeBase64("Zm9vYg", .base64, .@"stop-before-partial", &out));
    try std.testing.expectEqual(Decoded{ .is_valid = false }, decodeHex("abc", &out));
    try std.testing.expectEqual(Decoded{ .read = 2, .written = 1 }, decodeHex("ab\u{2603}\u{2603}", out[0..1]));
}
