//! UTF-8 text coding built-ins: TextEncoder and TextDecoder.

const std = @import("std");
const common = @import("common.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");
const install_fn = @import("install.zig");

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
    if (args.len > 0 and args[0] != .undefined) {
        const label = (try vm.valueToString(args[0])).bytes;
        try vm.chargeText(label.len);
        if (!isSupportedUtf8Label(label)) {
            return vm.throwJsError("RangeError", "The encoding label provided is not supported");
        }
    }
    var fatal = false;
    var ignore_bom = false;
    if (args.len > 1 and args[1] == .object) {
        if (args[1].object.get("fatal")) |fv| fatal = fv.isTruthy();
        if (args[1].object.get("ignoreBOM")) |bv| ignore_bom = bv.isTruthy();
    }
    return .{ .text_decoder = try vm.heap.newTextDecoder(fatal, ignore_bom) };
}

fn textDecoderDecode(vm_opaque: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_opaque);
    if (this_val != .text_decoder) return vm.throwJsError("TypeError", "Expected TextDecoder receiver");
    const td = this_val.text_decoder;
    if (args.len == 0 or args[0] == .undefined) {
        return .{ .string = try vm.heap.newString("") };
    }
    const raw_bytes: []const u8 = switch (args[0]) {
        .array_buffer => |ab| ab.bytes,
        .typed_array => |ta| ta.byteSlice(),
        .data_view => |dv| dv.slice(),
        else => return vm.throwJsError("TypeError", "The provided value is not of type '(ArrayBuffer or ArrayBufferView)'"),
    };

    var bytes = raw_bytes;
    if (!td.ignore_bom and bytes.len >= 3 and bytes[0] == 0xEF and bytes[1] == 0xBB and bytes[2] == 0xBF) {
        bytes = bytes[3..];
    }

    if (td.fatal) {
        try vm.chargeText(bytes.len);
        if (!std.unicode.utf8ValidateSlice(bytes)) return vm.throwJsError("TypeError", "The encoded data was not valid for encoding utf-8");
    }
    return .{ .string = try vm.decodeUtf8(bytes) };
}
