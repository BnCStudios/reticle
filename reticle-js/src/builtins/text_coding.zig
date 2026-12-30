//! TextEncoder and TextDecoder. All encodings but UTF-8 are the embedder's, see `text_codec.zig`.

const std = @import("std");
const common = @import("common.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");
const install_fn = @import("install.zig");

const JsTextDecoder = @import("../value/host_types.zig").JsTextDecoder;
const Value = value.Value;
const Vm = vm_mod.Vm;
const vmFromOpaque = common.vmFromOpaque;

pub fn install(vm: *Vm) vm_mod.Error!void {
    // TextEncoder
    try install_fn.method(vm, vm.realm.text_encoder_proto, "encode", 0, textEncoderEncode);
    try install_fn.method(vm, vm.realm.text_encoder_proto, "encodeInto", 2, textEncoderEncodeInto);
    _ = try install_fn.constructor(vm, "TextEncoder", 0, textEncoderCtor, vm.realm.text_encoder_proto);

    // TextDecoder
    try install_fn.method(vm, vm.realm.text_decoder_proto, "decode", 0, textDecoderDecode);
    _ = try install_fn.constructor(vm, "TextDecoder", 0, textDecoderCtor, vm.realm.text_decoder_proto);
}

fn textEncoderCtor(vm_opaque: *anyopaque, _: ?*anyopaque, _: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_opaque);
    return .{ .text_encoder = try vm.heap.newTextEncoder() };
}

fn textEncoderEncode(vm_opaque: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_opaque);
    if (this_val != .text_encoder) return vm.throwJsError("TypeError", "Expected TextEncoder receiver");
    const input: []const u8 = if (args.len > 0 and args[0] != .undefined)
        (try vm.toUsvString(args[0])).bytes
    else
        "";
    const ab = try vm.heap.newArrayBuffer(input.len);
    if (input.len > 0) @memcpy(ab.bytes, input);
    const ta = try vm.heap.newTypedArray(.uint8, ab, 0, input.len);
    return .{ .typed_array = ta };
}

fn textEncoderEncodeInto(vm_opaque: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_opaque);
    if (this_val != .text_encoder) return vm.throwJsError("TypeError", "Expected TextEncoder receiver");
    const input: []const u8 = if (args.len > 0 and args[0] != .undefined)
        (try vm.toUsvString(args[0])).bytes
    else
        "";
    if (args.len < 2 or args[1] != .typed_array or args[1].typed_array.kind != .uint8) {
        return vm.throwJsError("TypeError", "Destination must be a Uint8Array");
    }
    const dest = args[1].typed_array.byteSlice();
    var src_i: usize = 0;
    var dst_i: usize = 0;
    var code_units_read: usize = 0;

    while (src_i < input.len) {
        const seq_len = std.unicode.utf8ByteSequenceLength(input[src_i]) catch 1;
        if (src_i + seq_len > input.len) break;
        const cp = std.unicode.utf8Decode(input[src_i .. src_i + seq_len]) catch {
            // Replacement char U+FFFD is 3 UTF-8 bytes, 1 UTF-16 code unit.
            if (dst_i + 3 > dest.len) break;
            dest[dst_i] = 0xEF;
            dest[dst_i + 1] = 0xBF;
            dest[dst_i + 2] = 0xBD;
            dst_i += 3;
            src_i += 1;
            code_units_read += 1;
            continue;
        };
        if (dst_i + seq_len > dest.len) break;
        @memcpy(dest[dst_i .. dst_i + seq_len], input[src_i .. src_i + seq_len]);
        dst_i += seq_len;
        src_i += seq_len;
        code_units_read += if (cp > 0xFFFF) 2 else 1;
    }

    try vm.chargeElements(src_i);
    const res = try vm.heap.newObject(vm.realm.object_proto);
    try res.set(vm.heap.alloc(), "read", .{ .number = @floatFromInt(code_units_read) });
    try res.set(vm.heap.alloc(), "written", .{ .number = @floatFromInt(dst_i) });
    return .{ .object = res };
}

fn isSupportedUtf8Label(raw: []const u8) bool {
    const trimmed = std.mem.trim(u8, raw, " \t\n\r\x0c");
    if (std.ascii.eqlIgnoreCase(trimmed, "utf-8")) return true;
    if (std.ascii.eqlIgnoreCase(trimmed, "utf8")) return true;
    if (std.ascii.eqlIgnoreCase(trimmed, "unicode-1-1-utf-8")) return true;
    return false;
}

fn textDecoderCtor(vm_opaque: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_opaque);
    const decoder = try vm.heap.newTextDecoder(false, false);
    if (args.len > 0 and args[0] != .undefined) {
        const label = (try vm.valueToString(args[0])).bytes;
        try vm.chargeText(label.len);
        if (vm.limits.text_codec) |codec| {
            const found = codec.find(label) orelse return noSuchEncoding(vm);
            if (std.mem.eql(u8, found.name, "replacement")) return noSuchEncoding(vm);
            decoder.encoding = found.name;
            decoder.state = found.state;
        } else if (!isSupportedUtf8Label(label)) return noSuchEncoding(vm);
    } else if (vm.limits.text_codec) |codec| decoder.state = codec.find("utf-8").?.state;
    const options = common.arg(args, 1);
    decoder.fatal = try option(vm, options, "fatal");
    decoder.ignore_bom = try option(vm, options, "ignoreBOM");
    return .{ .text_decoder = decoder };
}

fn noSuchEncoding(vm: *Vm) anyerror {
    return vm.throwJsError("RangeError", "The encoding label provided is not supported");
}

/// A member of a dictionary that is false when it is not there.
fn option(vm: *Vm, options: Value, name: []const u8) !bool {
    switch (options) {
        .undefined, .null_val => return false,
        .number, .bool_val, .string, .symbol, .bigint => return vm.throwJsError("TypeError", "The options are not an object"),
        else => {},
    }
    return (try vm.getNamed(options, name)).isTruthy();
}

fn textDecoderDecode(vm_opaque: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_opaque);
    if (this_val != .text_decoder) return vm.throwJsError("TypeError", "Expected TextDecoder receiver");
    const td = this_val.text_decoder;
    const input = common.arg(args, 0);
    switch (input) {
        .undefined, .array_buffer, .typed_array, .data_view => {},
        else => return vm.throwJsError("TypeError", "The provided value is not of type '(ArrayBuffer or ArrayBufferView)'"),
    }
    const is_last = !try option(vm, common.arg(args, 1), "stream");
    // Only now, as the options can be script that takes the bytes away.
    const bytes: []const u8 = switch (input) {
        .array_buffer => |ab| ab.bytes,
        .typed_array => |ta| ta.byteSlice(),
        .data_view => |dv| dv.slice(),
        else => "",
    };
    const codec = vm.limits.text_codec orelse return .{ .string = try decodeWhole(vm, td, bytes) };

    const is_utf8 = std.mem.eql(u8, td.encoding, "UTF-8") or std.mem.eql(u8, td.encoding, "utf-8");
    try vm.chargeText(if (is_utf8) bytes.len else 4 *| bytes.len);
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(vm.backing);
    codec.decode(vm.backing, &out, &td.state, bytes, .{ .is_last = is_last, .is_fatal = td.fatal }) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.Invalid => {
            td.has_begun = false;
            return vm.throwJsError("TypeError", "The encoded data was not valid for its encoding");
        },
    };
    var text: []const u8 = out.items;
    if (!td.has_begun and text.len > 0) {
        td.has_begun = true;
        const has_mark = is_utf8 or std.mem.startsWith(u8, td.encoding, "UTF-16");
        if (has_mark and !td.ignore_bom) text = std.mem.cutPrefix(u8, text, "\u{FEFF}") orelse text;
    }
    if (is_last) td.has_begun = false;
    return .{ .string = try vm.heap.newString(text) };
}

/// UTF-8 that is all there.
fn decodeWhole(vm: *Vm, td: *const JsTextDecoder, raw: []const u8) !*value.JsString {
    const bytes = if (td.ignore_bom) raw else std.mem.cutPrefix(u8, raw, "\u{FEFF}") orelse raw;
    if (td.fatal) {
        try vm.chargeText(bytes.len);
        if (!std.unicode.utf8ValidateSlice(bytes)) return vm.throwJsError("TypeError", "The encoded data was not valid for encoding utf-8");
    }
    return try vm.decodeUtf8(bytes);
}
