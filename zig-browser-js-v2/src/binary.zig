//! Bounded binary data and UTF-8 text coding builtins:
//! ArrayBuffer, DataView, TypedArrays (Uint8Array, Uint8ClampedArray,
//! Int32Array, Float32Array, Float64Array), TextEncoder, and TextDecoder.

const std = @import("std");
const value = @import("value.zig");
const vm_mod = @import("vm.zig");

const Value = value.Value;
const Vm = vm_mod.Vm;

fn vmFromOpaque(ptr: *anyopaque) *Vm {
    return @ptrCast(@alignCast(ptr));
}

fn addNative(vm: *Vm, obj: *value.JsObject, name: []const u8, func: value.NativeFnPtr) vm_mod.Error!void {
    const nf = try vm.heap.newNativeFn(name, func, null);
    try obj.set(vm.heap.alloc(), name, .{ .native_fn = nf });
}

fn addFnStatic(vm: *Vm, nf: *value.JsNativeFn, name: []const u8, func: value.NativeFnPtr) vm_mod.Error!void {
    if (nf.props == null) nf.props = try vm.heap.newObject(vm.object_proto);
    const child = try vm.heap.newNativeFn(name, func, null);
    try nf.props.?.set(vm.heap.alloc(), name, .{ .native_fn = child });
}

fn addFnStaticCtx(vm: *Vm, nf: *value.JsNativeFn, name: []const u8, func: value.NativeFnPtr, ctx: ?*anyopaque) vm_mod.Error!void {
    if (nf.props == null) nf.props = try vm.heap.newObject(vm.object_proto);
    const child = try vm.heap.newNativeFn(name, func, ctx);
    try nf.props.?.set(vm.heap.alloc(), name, .{ .native_fn = child });
}

fn addFnStaticVal(vm: *Vm, nf: *value.JsNativeFn, name: []const u8, val: Value) vm_mod.Error!void {
    if (nf.props == null) nf.props = try vm.heap.newObject(vm.object_proto);
    try nf.props.?.set(vm.heap.alloc(), name, val);
}

fn kindToCtx(kind: value.TypedArrayKind) ?*anyopaque {
    return @ptrFromInt(@backingInt(kind) + 1);
}

fn ctxToKind(ctx: ?*anyopaque) value.TypedArrayKind {
    return @fromBackingInt(@intCast(@intFromPtr(ctx.?) - 1));
}

pub fn install(vm: *Vm) vm_mod.Error!void {
    // ArrayBuffer
    try addNative(vm, vm.array_buffer_proto, "slice", arrayBufferSlice);
    const ab_ctor = try vm.heap.newNativeFn("ArrayBuffer", arrayBufferCtor, null);
    try addFnStaticVal(vm, ab_ctor, "prototype", .{ .object = vm.array_buffer_proto });
    try addFnStatic(vm, ab_ctor, "isView", arrayBufferIsView);
    try vm.setGlobal("ArrayBuffer", .{ .native_fn = ab_ctor });

    // DataView
    try addNative(vm, vm.data_view_proto, "getInt8", dataViewGetInt8);
    try addNative(vm, vm.data_view_proto, "setInt8", dataViewSetInt8);
    try addNative(vm, vm.data_view_proto, "getUint8", dataViewGetUint8);
    try addNative(vm, vm.data_view_proto, "setUint8", dataViewSetUint8);
    try addNative(vm, vm.data_view_proto, "getInt16", dataViewGetInt16);
    try addNative(vm, vm.data_view_proto, "setInt16", dataViewSetInt16);
    try addNative(vm, vm.data_view_proto, "getUint16", dataViewGetUint16);
    try addNative(vm, vm.data_view_proto, "setUint16", dataViewSetUint16);
    try addNative(vm, vm.data_view_proto, "getInt32", dataViewGetInt32);
    try addNative(vm, vm.data_view_proto, "setInt32", dataViewSetInt32);
    try addNative(vm, vm.data_view_proto, "getUint32", dataViewGetUint32);
    try addNative(vm, vm.data_view_proto, "setUint32", dataViewSetUint32);
    try addNative(vm, vm.data_view_proto, "getFloat32", dataViewGetFloat32);
    try addNative(vm, vm.data_view_proto, "setFloat32", dataViewSetFloat32);
    try addNative(vm, vm.data_view_proto, "getFloat64", dataViewGetFloat64);
    try addNative(vm, vm.data_view_proto, "setFloat64", dataViewSetFloat64);
    const dv_ctor = try vm.heap.newNativeFn("DataView", dataViewCtor, null);
    try addFnStaticVal(vm, dv_ctor, "prototype", .{ .object = vm.data_view_proto });
    try vm.setGlobal("DataView", .{ .native_fn = dv_ctor });

    // Shared TypedArray.prototype methods
    try addNative(vm, vm.typed_array_proto, "subarray", typedArraySubarray);
    try addNative(vm, vm.typed_array_proto, "slice", typedArraySlice);
    try addNative(vm, vm.typed_array_proto, "set", typedArraySet);
    try addNative(vm, vm.typed_array_proto, "fill", typedArrayFill);
    try addNative(vm, vm.typed_array_proto, "indexOf", typedArrayIndexOf);
    try addNative(vm, vm.typed_array_proto, "includes", typedArrayIncludes);
    try addNative(vm, vm.typed_array_proto, "at", typedArrayAt);
    try addNative(vm, vm.typed_array_proto, "map", typedArrayMap);
    try addNative(vm, vm.typed_array_proto, "filter", typedArrayFilter);
    try addNative(vm, vm.typed_array_proto, "reduce", typedArrayReduce);
    try addNative(vm, vm.typed_array_proto, "forEach", typedArrayForEach);
    try addNative(vm, vm.typed_array_proto, "some", typedArraySome);
    try addNative(vm, vm.typed_array_proto, "every", typedArrayEvery);
    try addNative(vm, vm.typed_array_proto, "find", typedArrayFind);
    try addNative(vm, vm.typed_array_proto, "findIndex", typedArrayFindIndex);
    try addNative(vm, vm.typed_array_proto, "join", typedArrayJoin);
    try addNative(vm, vm.typed_array_proto, "reverse", typedArrayReverse);
    try addNative(vm, vm.typed_array_proto, "toString", typedArrayToString);
    const ta_iter_fn = try vm.heap.newNativeFn("[Symbol.iterator]", typedArrayIterator, null);
    try vm.typed_array_proto.setSymbol(vm.heap.alloc(), vm.sym_iterator, .{ .native_fn = ta_iter_fn });

    // Concrete TypedArray constructors
    const kinds = [_]value.TypedArrayKind{ .uint8, .uint8_clamped, .int32, .float32, .float64 };
    for (kinds) |kind| {
        const proto = vm.typedArrayProtoForKind(kind);
        const name = kind.tagName();
        const bpe: f64 = @floatFromInt(kind.bytesPerElement());
        try proto.set(vm.heap.alloc(), "BYTES_PER_ELEMENT", .{ .number = bpe });
        const ctor = try vm.heap.newNativeFn(name, typedArrayCtor, kindToCtx(kind));
        try addFnStaticVal(vm, ctor, "prototype", .{ .object = proto });
        try addFnStaticVal(vm, ctor, "BYTES_PER_ELEMENT", .{ .number = bpe });
        try addFnStaticCtx(vm, ctor, "from", typedArrayFrom, kindToCtx(kind));
        try addFnStaticCtx(vm, ctor, "of", typedArrayOf, kindToCtx(kind));
        try vm.setGlobal(name, .{ .native_fn = ctor });
    }

    // TextEncoder
    try addNative(vm, vm.text_encoder_proto, "encode", textEncoderEncode);
    try addNative(vm, vm.text_encoder_proto, "encodeInto", textEncoderEncodeInto);
    const te_ctor = try vm.heap.newNativeFn("TextEncoder", textEncoderCtor, null);
    try addFnStaticVal(vm, te_ctor, "prototype", .{ .object = vm.text_encoder_proto });
    try vm.setGlobal("TextEncoder", .{ .native_fn = te_ctor });

    // TextDecoder
    try addNative(vm, vm.text_decoder_proto, "decode", textDecoderDecode);
    const td_ctor = try vm.heap.newNativeFn("TextDecoder", textDecoderCtor, null);
    try addFnStaticVal(vm, td_ctor, "prototype", .{ .object = vm.text_decoder_proto });
    try vm.setGlobal("TextDecoder", .{ .native_fn = td_ctor });
}

fn toNonNegativeIndex(vm: *Vm, val: Value, err_msg: []const u8) vm_mod.Error!usize {
    if (val == .undefined) return 0;
    const n = val.toNumber();
    if (std.math.isNan(n)) return 0;
    if (std.math.isInf(n) or n < 0.0) {
        return vm.throwJsError("RangeError", err_msg);
    }
    const max_f: f64 = @floatFromInt(std.math.maxInt(usize) / 2);
    if (n > max_f) return vm.throwJsError("RangeError", err_msg);
    return @intFromFloat(@trunc(n));
}

fn clampSliceIndex(val: Value, len: usize, default_val: usize) usize {
    if (val == .undefined) return default_val;
    const n = val.toNumber();
    if (std.math.isNan(n)) return 0;
    if (std.math.isNegativeInf(n)) return 0;
    if (std.math.isPositiveInf(n)) return len;
    const len_i: i64 = @intCast(len);
    const idx_i: i64 = @intFromFloat(@trunc(n));
    const resolved = if (idx_i < 0) @max(@as(i64, 0), len_i + idx_i) else @min(len_i, idx_i);
    return @intCast(resolved);
}

// ---- ArrayBuffer ----

fn arrayBufferCtor(vm_opaque: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_opaque);
    const byte_len: usize = if (args.len > 0)
        try toNonNegativeIndex(vm, args[0], "Invalid ArrayBuffer length")
    else
        0;
    const ab = try vm.heap.newArrayBuffer(byte_len);
    return .{ .array_buffer = ab };
}

fn arrayBufferIsView(_: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    if (args.len == 0) return .{ .bool_val = false };
    return .{ .bool_val = (args[0] == .typed_array or args[0] == .data_view) };
}

fn arrayBufferSlice(vm_opaque: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_opaque);
    if (this_val != .array_buffer) return vm.throwJsError("TypeError", "Expected ArrayBuffer receiver");
    const ab = this_val.array_buffer;
    const len = ab.bytes.len;
    const start = clampSliceIndex(if (args.len > 0) args[0] else .undefined, len, 0);
    const end = clampSliceIndex(if (args.len > 1) args[1] else .undefined, len, len);
    const copy_len = if (end > start) end - start else 0;
    const out = try vm.heap.newArrayBuffer(copy_len);
    if (copy_len > 0) {
        @memcpy(out.bytes, ab.bytes[start .. start + copy_len]);
    }
    return .{ .array_buffer = out };
}

// ---- DataView ----

fn dataViewCtor(vm_opaque: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_opaque);
    if (args.len == 0 or args[0] != .array_buffer) {
        return vm.throwJsError("TypeError", "First argument to DataView constructor must be an ArrayBuffer");
    }
    const ab = args[0].array_buffer;
    const byte_offset: usize = if (args.len > 1 and args[1] != .undefined)
        try toNonNegativeIndex(vm, args[1], "Invalid DataView byteOffset")
    else
        0;
    if (byte_offset > ab.bytes.len) {
        return vm.throwJsError("RangeError", "Start offset is outside the bounds of the buffer");
    }
    const byte_len: usize = if (args.len > 2 and args[2] != .undefined)
        try toNonNegativeIndex(vm, args[2], "Invalid DataView byteLength")
    else
        ab.bytes.len - byte_offset;
    if (byte_len > ab.bytes.len - byte_offset) {
        return vm.throwJsError("RangeError", "Invalid DataView length");
    }
    const dv = try vm.heap.newDataView(ab, byte_offset, byte_len);
    return .{ .data_view = dv };
}

fn dataViewCheck(vm: *Vm, this_val: Value, args: []const Value, width: usize) vm_mod.Error!struct { bytes: []u8, offset: usize } {
    if (this_val != .data_view) return vm.throwJsError("TypeError", "Expected DataView receiver");
    const dv = this_val.data_view;
    const off = try toNonNegativeIndex(vm, if (args.len > 0) args[0] else .undefined, "Offset is outside the bounds of the DataView");
    if (off > dv.byte_length or width > dv.byte_length - off) {
        return vm.throwJsError("RangeError", "Offset is outside the bounds of the DataView");
    }
    return .{ .bytes = dv.slice(), .offset = off };
}

fn dataViewEndian(args: []const Value, idx: usize) std.builtin.Endian {
    if (args.len > idx and args[idx].isTruthy()) return .little;
    return .big;
}

fn dataViewGetInt8(vm_opaque: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_opaque);
    const r = try dataViewCheck(vm, this_val, args, 1);
    const v: i8 = @bitCast(r.bytes[r.offset]);
    return .{ .number = @floatFromInt(v) };
}

fn dataViewSetInt8(vm_opaque: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_opaque);
    const r = try dataViewCheck(vm, this_val, args, 1);
    const v: u8 = (if (args.len > 1) args[1] else Value{ .undefined = {} }).toUint8();
    r.bytes[r.offset] = v;
    return .undefined;
}

fn dataViewGetUint8(vm_opaque: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_opaque);
    const r = try dataViewCheck(vm, this_val, args, 1);
    return .{ .number = @floatFromInt(r.bytes[r.offset]) };
}

fn dataViewSetUint8(vm_opaque: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_opaque);
    const r = try dataViewCheck(vm, this_val, args, 1);
    r.bytes[r.offset] = (if (args.len > 1) args[1] else Value{ .undefined = {} }).toUint8();
    return .undefined;
}

fn dataViewGetInt16(vm_opaque: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_opaque);
    const r = try dataViewCheck(vm, this_val, args, 2);
    const v = std.mem.readInt(i16, r.bytes[r.offset..][0..2], dataViewEndian(args, 1));
    return .{ .number = @floatFromInt(v) };
}

fn dataViewSetInt16(vm_opaque: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_opaque);
    const r = try dataViewCheck(vm, this_val, args, 2);
    const n: i32 = (if (args.len > 1) args[1] else Value{ .undefined = {} }).toInt32();
    const v: i16 = @truncate(n);
    std.mem.writeInt(i16, r.bytes[r.offset..][0..2], v, dataViewEndian(args, 2));
    return .undefined;
}

fn dataViewGetUint16(vm_opaque: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_opaque);
    const r = try dataViewCheck(vm, this_val, args, 2);
    const v = std.mem.readInt(u16, r.bytes[r.offset..][0..2], dataViewEndian(args, 1));
    return .{ .number = @floatFromInt(v) };
}

fn dataViewSetUint16(vm_opaque: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_opaque);
    const r = try dataViewCheck(vm, this_val, args, 2);
    const n: u32 = @bitCast((if (args.len > 1) args[1] else Value{ .undefined = {} }).toInt32());
    const v: u16 = @truncate(n);
    std.mem.writeInt(u16, r.bytes[r.offset..][0..2], v, dataViewEndian(args, 2));
    return .undefined;
}

fn dataViewGetInt32(vm_opaque: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_opaque);
    const r = try dataViewCheck(vm, this_val, args, 4);
    const v = std.mem.readInt(i32, r.bytes[r.offset..][0..4], dataViewEndian(args, 1));
    return .{ .number = @floatFromInt(v) };
}

fn dataViewSetInt32(vm_opaque: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_opaque);
    const r = try dataViewCheck(vm, this_val, args, 4);
    const v = (if (args.len > 1) args[1] else Value{ .undefined = {} }).toInt32();
    std.mem.writeInt(i32, r.bytes[r.offset..][0..4], v, dataViewEndian(args, 2));
    return .undefined;
}

fn dataViewGetUint32(vm_opaque: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_opaque);
    const r = try dataViewCheck(vm, this_val, args, 4);
    const v = std.mem.readInt(u32, r.bytes[r.offset..][0..4], dataViewEndian(args, 1));
    return .{ .number = @floatFromInt(v) };
}

fn dataViewSetUint32(vm_opaque: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_opaque);
    const r = try dataViewCheck(vm, this_val, args, 4);
    const v: u32 = @bitCast((if (args.len > 1) args[1] else Value{ .undefined = {} }).toInt32());
    std.mem.writeInt(u32, r.bytes[r.offset..][0..4], v, dataViewEndian(args, 2));
    return .undefined;
}

fn dataViewGetFloat32(vm_opaque: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_opaque);
    const r = try dataViewCheck(vm, this_val, args, 4);
    const bits = std.mem.readInt(u32, r.bytes[r.offset..][0..4], dataViewEndian(args, 1));
    const f: f32 = @bitCast(bits);
    return .{ .number = @floatCast(f) };
}

fn dataViewSetFloat32(vm_opaque: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_opaque);
    const r = try dataViewCheck(vm, this_val, args, 4);
    const f: f32 = @floatCast((if (args.len > 1) args[1] else Value{ .undefined = {} }).toNumber());
    const bits: u32 = @bitCast(f);
    std.mem.writeInt(u32, r.bytes[r.offset..][0..4], bits, dataViewEndian(args, 2));
    return .undefined;
}

fn dataViewGetFloat64(vm_opaque: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_opaque);
    const r = try dataViewCheck(vm, this_val, args, 8);
    const bits = std.mem.readInt(u64, r.bytes[r.offset..][0..8], dataViewEndian(args, 1));
    const f: f64 = @bitCast(bits);
    return .{ .number = f };
}

fn dataViewSetFloat64(vm_opaque: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_opaque);
    const r = try dataViewCheck(vm, this_val, args, 8);
    const bits: u64 = @bitCast((if (args.len > 1) args[1] else Value{ .undefined = {} }).toNumber());
    std.mem.writeInt(u64, r.bytes[r.offset..][0..8], bits, dataViewEndian(args, 2));
    return .undefined;
}

// ---- TypedArray ----

fn allocTypedArray(vm: *Vm, kind: value.TypedArrayKind, length: usize) vm_mod.Error!*value.JsTypedArray {
    const bpe = kind.bytesPerElement();
    const byte_len = std.math.mul(usize, length, bpe) catch return error.ArrayBufferLimitExceeded;
    const ab = try vm.heap.newArrayBuffer(byte_len);
    return try vm.heap.newTypedArray(kind, ab, 0, length);
}

fn typedArrayCtor(vm_opaque: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_opaque);
    const kind = ctxToKind(ctx);
    const bpe = kind.bytesPerElement();

    if (args.len == 0 or args[0] == .undefined) {
        return .{ .typed_array = try allocTypedArray(vm, kind, 0) };
    }

    switch (args[0]) {
        .array_buffer => |ab| {
            const byte_offset: usize = if (args.len > 1 and args[1] != .undefined)
                try toNonNegativeIndex(vm, args[1], "Invalid TypedArray byteOffset")
            else
                0;
            if (byte_offset % bpe != 0) {
                return vm.throwJsError("RangeError", "Start offset of TypedArray must be a multiple of BYTES_PER_ELEMENT");
            }
            if (byte_offset > ab.bytes.len) {
                return vm.throwJsError("RangeError", "Start offset is outside the bounds of the buffer");
            }
            const remaining = ab.bytes.len - byte_offset;
            const elem_len: usize = if (args.len > 2 and args[2] != .undefined) blk: {
                const req = try toNonNegativeIndex(vm, args[2], "Invalid TypedArray length");
                const req_bytes = std.math.mul(usize, req, bpe) catch
                    return vm.throwJsError("RangeError", "Invalid TypedArray length");
                if (req_bytes > remaining) {
                    return vm.throwJsError("RangeError", "Invalid TypedArray length");
                }
                break :blk req;
            } else blk: {
                if (remaining % bpe != 0) {
                    return vm.throwJsError("RangeError", "Byte length of TypedArray must be a multiple of BYTES_PER_ELEMENT");
                }
                break :blk remaining / bpe;
            };
            const ta = try vm.heap.newTypedArray(kind, ab, byte_offset, elem_len);
            return .{ .typed_array = ta };
        },
        .typed_array => |src| {
            const ta = try allocTypedArray(vm, kind, src.length);
            for (0..src.length) |i| {
                ta.setElem(i, .{ .number = src.getElem(i) });
            }
            return .{ .typed_array = ta };
        },
        .number => {
            const len = try toNonNegativeIndex(vm, args[0], "Invalid TypedArray length");
            return .{ .typed_array = try allocTypedArray(vm, kind, len) };
        },
        .array, .set, .map, .object, .string, .url_search_params => {
            const items = try vm.collectIterable(args[0]);
            const ta = try allocTypedArray(vm, kind, items.items.items.len);
            for (items.items.items, 0..) |item, i| {
                ta.setElem(i, item);
            }
            return .{ .typed_array = ta };
        },
        else => {
            const len = try toNonNegativeIndex(vm, args[0], "Invalid TypedArray length");
            return .{ .typed_array = try allocTypedArray(vm, kind, len) };
        },
    }
}

fn typedArrayFrom(vm_opaque: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_opaque);
    const kind = ctxToKind(ctx);
    if (args.len == 0) return vm.throwJsError("TypeError", "TypedArray.from requires an iterable");
    const items = try vm.collectIterable(args[0]);
    const map_fn: ?Value = if (args.len > 1 and (args[1] == .function or args[1] == .native_fn)) args[1] else null;
    const this_arg: Value = if (args.len > 2) args[2] else .undefined;
    const ta = try allocTypedArray(vm, kind, items.items.items.len);
    for (items.items.items, 0..) |item, i| {
        const v = if (map_fn) |mf|
            try vm.callValue(mf, this_arg, &.{ item, .{ .number = @floatFromInt(i) } })
        else
            item;
        ta.setElem(i, v);
    }
    return .{ .typed_array = ta };
}

fn typedArrayOf(vm_opaque: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_opaque);
    const kind = ctxToKind(ctx);
    const ta = try allocTypedArray(vm, kind, args.len);
    for (args, 0..) |a, i| ta.setElem(i, a);
    return .{ .typed_array = ta };
}

fn requireTypedArray(vm: *Vm, this_val: Value) vm_mod.Error!*value.JsTypedArray {
    if (this_val != .typed_array) return vm.throwJsError("TypeError", "Expected TypedArray receiver");
    return this_val.typed_array;
}

fn typedArraySubarray(vm_opaque: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_opaque);
    const ta = try requireTypedArray(vm, this_val);
    const start = clampSliceIndex(if (args.len > 0) args[0] else .undefined, ta.length, 0);
    const end = clampSliceIndex(if (args.len > 1) args[1] else .undefined, ta.length, ta.length);
    const new_len = if (end > start) end - start else 0;
    const new_off = ta.byte_offset + start * ta.kind.bytesPerElement();
    const view = try vm.heap.newTypedArray(ta.kind, ta.buffer, new_off, new_len);
    return .{ .typed_array = view };
}

fn typedArraySlice(vm_opaque: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_opaque);
    const ta = try requireTypedArray(vm, this_val);
    const start = clampSliceIndex(if (args.len > 0) args[0] else .undefined, ta.length, 0);
    const end = clampSliceIndex(if (args.len > 1) args[1] else .undefined, ta.length, ta.length);
    const new_len = if (end > start) end - start else 0;
    const out = try allocTypedArray(vm, ta.kind, new_len);
    const bpe = ta.kind.bytesPerElement();
    if (new_len > 0) {
        const src_off = ta.byte_offset + start * bpe;
        @memcpy(out.buffer.bytes, ta.buffer.bytes[src_off .. src_off + new_len * bpe]);
    }
    return .{ .typed_array = out };
}

fn typedArraySet(vm_opaque: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_opaque);
    const dst = try requireTypedArray(vm, this_val);
    if (args.len == 0) return .undefined;
    const offset: usize = if (args.len > 1 and args[1] != .undefined)
        try toNonNegativeIndex(vm, args[1], "Invalid TypedArray offset")
    else
        0;

    if (args[0] == .typed_array) {
        const src = args[0].typed_array;
        if (offset > dst.length or src.length > dst.length - offset) {
            return vm.throwJsError("RangeError", "Source is too large");
        }
        // Snapshot source values if sharing the same underlying ArrayBuffer to handle overlap cleanly.
        if (src.buffer == dst.buffer) {
            const tmp = try vm.backing.alloc(f64, src.length);
            defer vm.backing.free(tmp);
            for (0..src.length) |i| tmp[i] = src.getElem(i);
            for (0..src.length) |i| dst.setElem(offset + i, .{ .number = tmp[i] });
        } else {
            for (0..src.length) |i| dst.setElem(offset + i, .{ .number = src.getElem(i) });
        }
        return .undefined;
    }

    const items = try vm.collectIterable(args[0]);
    if (offset > dst.length or items.items.items.len > dst.length - offset) {
        return vm.throwJsError("RangeError", "Source is too large");
    }
    for (items.items.items, 0..) |item, i| {
        dst.setElem(offset + i, item);
    }
    return .undefined;
}

fn typedArrayFill(vm_opaque: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_opaque);
    const ta = try requireTypedArray(vm, this_val);
    const fill_val: Value = if (args.len > 0) args[0] else .undefined;
    const start = clampSliceIndex(if (args.len > 1) args[1] else .undefined, ta.length, 0);
    const end = clampSliceIndex(if (args.len > 2) args[2] else .undefined, ta.length, ta.length);
    var i = start;
    while (i < end) : (i += 1) {
        ta.setElem(i, fill_val);
    }
    return this_val;
}

fn typedArrayIndexOf(vm_opaque: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_opaque);
    const ta = try requireTypedArray(vm, this_val);
    if (args.len == 0 or args[0] != .number) return .{ .number = -1.0 };
    const needle = args[0].number;
    const start = clampSliceIndex(if (args.len > 1) args[1] else .undefined, ta.length, 0);
    var i = start;
    while (i < ta.length) : (i += 1) {
        if (ta.getElem(i) == needle) return .{ .number = @floatFromInt(i) };
    }
    return .{ .number = -1.0 };
}

fn typedArrayIncludes(vm_opaque: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_opaque);
    const ta = try requireTypedArray(vm, this_val);
    if (args.len == 0 or args[0] != .number) return .{ .bool_val = false };
    const needle = args[0].number;
    const start = clampSliceIndex(if (args.len > 1) args[1] else .undefined, ta.length, 0);
    var i = start;
    while (i < ta.length) : (i += 1) {
        const v = ta.getElem(i);
        if (v == needle or (std.math.isNan(v) and std.math.isNan(needle))) {
            return .{ .bool_val = true };
        }
    }
    return .{ .bool_val = false };
}

fn typedArrayAt(vm_opaque: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_opaque);
    const ta = try requireTypedArray(vm, this_val);
    const idx_f = if (args.len > 0) args[0].toNumber() else 0.0;
    const idx_i: i64 = if (std.math.isNan(idx_f)) 0 else @intFromFloat(@trunc(idx_f));
    const len_i: i64 = @intCast(ta.length);
    const resolved = if (idx_i < 0) len_i + idx_i else idx_i;
    if (resolved < 0 or resolved >= len_i) return .undefined;
    return .{ .number = ta.getElem(@intCast(resolved)) };
}

fn typedArrayMap(vm_opaque: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_opaque);
    const ta = try requireTypedArray(vm, this_val);
    if (args.len == 0) return vm.throwJsError("TypeError", "Callback required");
    const cb = args[0];
    const this_arg: Value = if (args.len > 1) args[1] else .undefined;
    const out = try allocTypedArray(vm, ta.kind, ta.length);
    for (0..ta.length) |i| {
        const res = try vm.callValue(cb, this_arg, &.{ .{ .number = ta.getElem(i) }, .{ .number = @floatFromInt(i) }, this_val });
        out.setElem(i, res);
    }
    return .{ .typed_array = out };
}

fn typedArrayFilter(vm_opaque: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_opaque);
    const ta = try requireTypedArray(vm, this_val);
    if (args.len == 0) return vm.throwJsError("TypeError", "Callback required");
    const cb = args[0];
    const this_arg: Value = if (args.len > 1) args[1] else .undefined;
    var kept: std.ArrayListUnmanaged(f64) = .empty;
    defer kept.deinit(vm.backing);
    for (0..ta.length) |i| {
        const elem = ta.getElem(i);
        const res = try vm.callValue(cb, this_arg, &.{ .{ .number = elem }, .{ .number = @floatFromInt(i) }, this_val });
        if (res.isTruthy()) try kept.append(vm.backing, elem);
    }
    const out = try allocTypedArray(vm, ta.kind, kept.items.len);
    for (kept.items, 0..) |v, i| out.setElem(i, .{ .number = v });
    return .{ .typed_array = out };
}

fn typedArrayReduce(vm_opaque: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_opaque);
    const ta = try requireTypedArray(vm, this_val);
    if (args.len == 0) return vm.throwJsError("TypeError", "Callback required");
    const cb = args[0];
    var start: usize = 0;
    var acc: Value = undefined;
    if (args.len > 1) {
        acc = args[1];
    } else {
        if (ta.length == 0) return vm.throwJsError("TypeError", "Reduce of empty TypedArray with no initial value");
        acc = .{ .number = ta.getElem(0) };
        start = 1;
    }
    var i = start;
    while (i < ta.length) : (i += 1) {
        acc = try vm.callValue(cb, .undefined, &.{ acc, .{ .number = ta.getElem(i) }, .{ .number = @floatFromInt(i) }, this_val });
    }
    return acc;
}

fn typedArrayForEach(vm_opaque: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_opaque);
    const ta = try requireTypedArray(vm, this_val);
    if (args.len == 0) return vm.throwJsError("TypeError", "Callback required");
    const cb = args[0];
    const this_arg: Value = if (args.len > 1) args[1] else .undefined;
    for (0..ta.length) |i| {
        _ = try vm.callValue(cb, this_arg, &.{ .{ .number = ta.getElem(i) }, .{ .number = @floatFromInt(i) }, this_val });
    }
    return .undefined;
}

fn typedArraySome(vm_opaque: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_opaque);
    const ta = try requireTypedArray(vm, this_val);
    if (args.len == 0) return vm.throwJsError("TypeError", "Callback required");
    const cb = args[0];
    const this_arg: Value = if (args.len > 1) args[1] else .undefined;
    for (0..ta.length) |i| {
        const res = try vm.callValue(cb, this_arg, &.{ .{ .number = ta.getElem(i) }, .{ .number = @floatFromInt(i) }, this_val });
        if (res.isTruthy()) return .{ .bool_val = true };
    }
    return .{ .bool_val = false };
}

fn typedArrayEvery(vm_opaque: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_opaque);
    const ta = try requireTypedArray(vm, this_val);
    if (args.len == 0) return vm.throwJsError("TypeError", "Callback required");
    const cb = args[0];
    const this_arg: Value = if (args.len > 1) args[1] else .undefined;
    for (0..ta.length) |i| {
        const res = try vm.callValue(cb, this_arg, &.{ .{ .number = ta.getElem(i) }, .{ .number = @floatFromInt(i) }, this_val });
        if (!res.isTruthy()) return .{ .bool_val = false };
    }
    return .{ .bool_val = true };
}

fn typedArrayFind(vm_opaque: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_opaque);
    const ta = try requireTypedArray(vm, this_val);
    if (args.len == 0) return vm.throwJsError("TypeError", "Callback required");
    const cb = args[0];
    const this_arg: Value = if (args.len > 1) args[1] else .undefined;
    for (0..ta.length) |i| {
        const elem = Value{ .number = ta.getElem(i) };
        const res = try vm.callValue(cb, this_arg, &.{ elem, .{ .number = @floatFromInt(i) }, this_val });
        if (res.isTruthy()) return elem;
    }
    return .undefined;
}

fn typedArrayFindIndex(vm_opaque: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_opaque);
    const ta = try requireTypedArray(vm, this_val);
    if (args.len == 0) return vm.throwJsError("TypeError", "Callback required");
    const cb = args[0];
    const this_arg: Value = if (args.len > 1) args[1] else .undefined;
    for (0..ta.length) |i| {
        const res = try vm.callValue(cb, this_arg, &.{ .{ .number = ta.getElem(i) }, .{ .number = @floatFromInt(i) }, this_val });
        if (res.isTruthy()) return .{ .number = @floatFromInt(i) };
    }
    return .{ .number = -1.0 };
}

fn typedArrayJoin(vm_opaque: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_opaque);
    const ta = try requireTypedArray(vm, this_val);
    const sep: []const u8 = if (args.len > 0 and args[0] != .undefined)
        (try vm.valueToString(args[0])).bytes
    else
        ",";
    var out: std.ArrayListUnmanaged(u8) = .empty;
    defer out.deinit(vm.backing);
    for (0..ta.length) |i| {
        if (i > 0) try out.appendSlice(vm.backing, sep);
        const s = try value.formatNumberAlloc(vm.backing, ta.getElem(i));
        defer vm.backing.free(s);
        try out.appendSlice(vm.backing, s);
    }
    return .{ .string = try vm.heap.newString(out.items) };
}

fn typedArrayReverse(vm_opaque: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_opaque);
    const ta = try requireTypedArray(vm, this_val);
    if (ta.length <= 1) return this_val;
    var lo: usize = 0;
    var hi: usize = ta.length - 1;
    while (lo < hi) {
        const a = ta.getElem(lo);
        const b = ta.getElem(hi);
        ta.setElem(lo, .{ .number = b });
        ta.setElem(hi, .{ .number = a });
        lo += 1;
        hi -= 1;
    }
    return this_val;
}

fn typedArrayToString(vm_opaque: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    return try typedArrayJoin(vm_opaque, null, this_val, &.{});
}

fn typedArrayIterator(vm_opaque: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_opaque);
    const ta = try requireTypedArray(vm, this_val);
    const arr = try vm.heap.newArray();
    for (0..ta.length) |i| {
        try arr.items.append(vm.heap.alloc(), .{ .number = ta.getElem(i) });
    }
    return try vm.makeArrayIterator(arr);
}

// ---- TextEncoder / TextDecoder (UTF-8) ----

fn textEncoderCtor(vm_opaque: *anyopaque, _: ?*anyopaque, _: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_opaque);
    return .{ .text_encoder = try vm.heap.newTextEncoder() };
}

fn textEncoderEncode(vm_opaque: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_opaque);
    if (this_val != .text_encoder) return vm.throwJsError("TypeError", "Expected TextEncoder receiver");
    const input: []const u8 = if (args.len > 0 and args[0] != .undefined)
        (try vm.valueToString(args[0])).bytes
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
        (try vm.valueToString(args[0])).bytes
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

    const res = try vm.heap.newObject(vm.object_proto);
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

    if (std.unicode.utf8ValidateSlice(bytes)) {
        return .{ .string = try vm.heap.newString(bytes) };
    }
    if (td.fatal) {
        return vm.throwJsError("TypeError", "The encoded data was not valid for encoding utf-8");
    }

    // Non-fatal WHATWG UTF-8 replacement with U+FFFD (\xEF\xBF\xBD).
    var out: std.ArrayListUnmanaged(u8) = .empty;
    defer out.deinit(vm.backing);
    var i: usize = 0;
    while (i < bytes.len) {
        const b0 = bytes[i];
        if (b0 < 0x80) {
            try out.append(vm.backing, b0);
            i += 1;
            continue;
        }
        const seq_len = std.unicode.utf8ByteSequenceLength(b0) catch 0;
        if (seq_len >= 2 and i + seq_len <= bytes.len) {
            if (std.unicode.utf8Decode(bytes[i .. i + seq_len])) |_| {
                try out.appendSlice(vm.backing, bytes[i .. i + seq_len]);
                i += seq_len;
                continue;
            } else |_| {}
        }
        try out.appendSlice(vm.backing, "\xEF\xBF\xBD");
        i += 1;
    }
    return .{ .string = try vm.heap.newString(out.items) };
}
