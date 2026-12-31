const common = @import("common.zig");
const install_fn = @import("install.zig");
const instances = @import("../vm/instances.zig");
const lazy = @import("lazy.zig");
const typed_arrays = @import("typed_arrays.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Error = vm_mod.Error;
const JsArrayBuffer = value.JsArrayBuffer;
const Kind = value.TypedArrayKind;
const Method = common.Method;
const Value = value.Value;
const Vm = vm_mod.Vm;
const arg = common.arg;
const getNamed = common.getNamed;
const native = common.native;
const number = common.number;
const relative = common.relative;

pub fn install(vm: *Vm) Error!void {
    const buffer = vm.realm.array_buffer_proto;
    const buffer_ctor = try install_fn.constructor(vm, "ArrayBuffer", 1, native(bufferCtor(.plain)), buffer);
    vm.realm.array_buffer_ctor = buffer_ctor;
    try install_fn.method(vm, buffer_ctor.props.?, "isView", 1, native(bufferIsView));
    try install_fn.species(vm, buffer_ctor);
    try install_fn.toStringTag(vm, buffer, "ArrayBuffer");
    try install_fn.getter(vm, buffer, "byteLength", native(bufferByteLength(.plain)));
    try install_fn.getter(vm, buffer, "maxByteLength", native(bufferMaxByteLength(.plain)));
    try install_fn.getter(vm, buffer, "resizable", native(bufferResizable(.plain)));
    try install_fn.getter(vm, buffer, "detached", native(bufferDetached));
    try install_fn.method(vm, buffer, "resize", 1, native(bufferResize));
    try install_fn.method(vm, buffer, "slice", 2, native(bufferSlice(.plain)));
    try install_fn.method(vm, buffer, "transfer", 0, native(bufferTransfer(true)));
    try install_fn.method(vm, buffer, "transferToFixedLength", 0, native(bufferTransfer(false)));

    const view = vm.realm.data_view_proto;
    _ = try install_fn.constructor(vm, "DataView", 1, native(viewCtor), view);
    try install_fn.toStringTag(vm, view, "DataView");
    try install_fn.getter(vm, view, "buffer", native(viewBuffer));
    try install_fn.getter(vm, view, "byteLength", native(viewByteLength));
    try install_fn.getter(vm, view, "byteOffset", native(viewByteOffset));
}

/// SharedArrayBuffer, which `Limits.shared_memory` allows.
pub fn makeShared(vm: *Vm) Error!Value {
    const proto = try vm.heap.newObject(vm.realm.object_proto);
    vm.realm.shared_array_buffer_proto = proto;
    const ctor = try install_fn.hiddenConstructor(vm, "SharedArrayBuffer", 1, native(bufferCtor(.shared)), null, proto);
    try install_fn.species(vm, ctor);
    try install_fn.toStringTag(vm, proto, "SharedArrayBuffer");
    try install_fn.getter(vm, proto, "byteLength", native(bufferByteLength(.shared)));
    try install_fn.getter(vm, proto, "maxByteLength", native(bufferMaxByteLength(.shared)));
    try install_fn.getter(vm, proto, "growable", native(bufferResizable(.shared)));
    try install_fn.method(vm, proto, "grow", 1, native(bufferGrow));
    try install_fn.method(vm, proto, "slice", 2, native(bufferSlice(.shared)));
    return .{ .native_fn = ctor };
}

/// Whose methods they are. Neither class has methods for the buffers of the other.
const Class = enum {
    plain,
    shared,

    fn name(comptime self: Class) []const u8 {
        return if (self == .shared) "SharedArrayBuffer" else "ArrayBuffer";
    }
};

fn bufferCtor(comptime class: Class) Method {
    return struct {
        fn call(vm: *Vm, _: Value, args: []const Value) Error!Value {
            const new_target = try instances.needNewTarget(vm, class.name());
            const len = try typed_arrays.toIndex(vm, arg(args, 0), "Invalid buffer length");
            var max_len: ?usize = null;
            if (arg(args, 1).isObjectLike()) {
                const max_val = try getNamed(vm, args[1], "maxByteLength");
                if (max_val != .undefined) {
                    max_len = try typed_arrays.toIndex(vm, max_val, "Invalid maximum length of a buffer");
                    if (len > max_len.?) return vm.throwJsError("RangeError", "The buffer length exceeds its maximum");
                }
            }
            const proto = try instances.instanceProto(vm, new_target, if (class == .shared) .shared_array_buffer_proto else .array_buffer_proto);
            const made = try vm.heap.allocArrayBuffer(len, max_len);
            made.is_shared = class == .shared;
            try instances.setInstanceProto(vm, .{ .array_buffer = made }, proto);
            return .{ .array_buffer = made };
        }
    }.call;
}

fn bufferIsView(_: *Vm, _: Value, args: []const Value) Error!Value {
    const val = arg(args, 0);
    return .{ .bool_val = val == .typed_array or val == .data_view };
}

fn requireBuffer(vm: *Vm, comptime class: Class, this_val: Value) Error!*JsArrayBuffer {
    if (this_val != .array_buffer or this_val.array_buffer.is_shared != (class == .shared)) {
        return vm.throwJsError("TypeError", "Receiver is not of the class " ++ comptime class.name());
    }
    return this_val.array_buffer;
}

pub fn requireAttached(vm: *Vm, ab: *const JsArrayBuffer) Error!void {
    if (ab.detached) return vm.throwJsError("TypeError", "ArrayBuffer is detached");
}

fn bufferByteLength(comptime class: Class) Method {
    return struct {
        fn call(vm: *Vm, this_val: Value, _: []const Value) Error!Value {
            return number((try requireBuffer(vm, class, this_val)).bytes.len);
        }
    }.call;
}

fn bufferMaxByteLength(comptime class: Class) Method {
    return struct {
        fn call(vm: *Vm, this_val: Value, _: []const Value) Error!Value {
            const ab = try requireBuffer(vm, class, this_val);
            return number(ab.max_len orelse ab.bytes.len);
        }
    }.call;
}

fn bufferResizable(comptime class: Class) Method {
    return struct {
        fn call(vm: *Vm, this_val: Value, _: []const Value) Error!Value {
            return .{ .bool_val = (try requireBuffer(vm, class, this_val)).max_len != null };
        }
    }.call;
}

fn bufferDetached(vm: *Vm, this_val: Value, _: []const Value) Error!Value {
    return .{ .bool_val = (try requireBuffer(vm, .plain, this_val)).detached };
}

fn bufferResize(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
    const ab = try requireBuffer(vm, .plain, this_val);
    if (ab.max_len == null) return vm.throwJsError("TypeError", "ArrayBuffer is not resizable");
    const len = try typed_arrays.toIndex(vm, arg(args, 0), "Invalid ArrayBuffer length");
    try requireAttached(vm, ab);
    if (len > ab.max_len.?) return vm.throwJsError("RangeError", "ArrayBuffer length exceeds its maximum");
    ab.resize(len);
    return .undefined;
}

fn bufferSlice(comptime class: Class) Method {
    return struct {
        fn call(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
            const ab = try requireBuffer(vm, class, this_val);
            try requireAttached(vm, ab);
            const len = ab.bytes.len;
            const start = try relative(vm, arg(args, 0), len, 0);
            const end = try relative(vm, arg(args, 1), len, len);
            const count = end -| start;
            const ctor = try typed_arrays.speciesConstructor(vm, this_val, if (class == .shared) (try lazy.get(vm, .shared_array_buffer)).native_fn else vm.realm.array_buffer_ctor);
            const out_val = try vm.constructValue(ctor, &.{number(count)});
            const out = try requireBuffer(vm, class, out_val);
            try requireAttached(vm, out);
            if (out == ab or out.bytes.len < count) return vm.throwJsError("TypeError", "Species constructor returned an unsuitable buffer");
            try requireAttached(vm, ab);
            if (start < @min(end, ab.bytes.len)) {
                const src = ab.bytes[start..@min(end, ab.bytes.len)];
                try vm.chargeBytes(src.len);
                @memcpy(out.bytes[0..src.len], src);
            }
            return out_val;
        }
    }.call;
}

fn bufferGrow(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
    const ab = try requireBuffer(vm, .shared, this_val);
    if (ab.max_len == null) return vm.throwJsError("TypeError", "SharedArrayBuffer is not growable");
    const len = try typed_arrays.toIndex(vm, arg(args, 0), "Invalid buffer length");
    if (len < ab.bytes.len or len > ab.max_len.?) return vm.throwJsError("RangeError", "A SharedArrayBuffer can only grow, up to its maximum");
    ab.resize(len);
    return .undefined;
}

/// Move the contents to a new buffer and detach this one.
fn bufferTransfer(comptime keep_resizable: bool) Method {
    return struct {
        fn call(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
            const ab = try requireBuffer(vm, .plain, this_val);
            const requested: ?usize = if (arg(args, 0) == .undefined) null else try typed_arrays.toIndex(vm, args[0], "Invalid ArrayBuffer length");
            try requireAttached(vm, ab);
            const len = requested orelse ab.bytes.len;
            const max_len = if (keep_resizable) ab.max_len else null;
            if (max_len) |max| if (len > max) return vm.throwJsError("RangeError", "ArrayBuffer length exceeds its maximum");
            const out = try vm.heap.allocArrayBuffer(len, max_len);
            const kept = @min(len, ab.bytes.len);
            try vm.chargeBytes(kept);
            @memcpy(out.bytes[0..kept], ab.bytes[0..kept]);
            ab.detach();
            return .{ .array_buffer = out };
        }
    }.call;
}

fn viewCtor(vm: *Vm, _: Value, args: []const Value) Error!Value {
    const new_target = try instances.needNewTarget(vm, "DataView");
    if (arg(args, 0) != .array_buffer) {
        return vm.throwJsError("TypeError", "First argument to DataView constructor must be an ArrayBuffer");
    }
    const ab = args[0].array_buffer;
    const offset = try typed_arrays.toIndex(vm, arg(args, 1), "Invalid DataView byteOffset");
    try requireAttached(vm, ab);
    if (offset > ab.bytes.len) return vm.throwJsError("RangeError", "Start offset is outside the bounds of the buffer");
    const rest = ab.bytes.len - offset;
    const len: ?usize = if (arg(args, 2) != .undefined)
        try typed_arrays.toIndex(vm, args[2], "Invalid DataView byteLength")
    else if (ab.max_len != null) null else rest;
    if (len) |n| if (n > rest) return vm.throwJsError("RangeError", "Invalid DataView length");
    const proto = try instances.instanceProto(vm, new_target, .data_view_proto);
    // Script that ran since can have detached or resized the buffer.
    try requireAttached(vm, ab);
    if (offset > ab.bytes.len or (len orelse 0) > ab.bytes.len - offset) return vm.throwJsError("RangeError", "Invalid DataView length");
    const made = Value{ .data_view = try vm.heap.newDataView(ab, offset, len) };
    try instances.setInstanceProto(vm, made, proto);
    return made;
}

fn requireView(vm: *Vm, this_val: Value) Error!*value.JsDataView {
    if (this_val != .data_view) return vm.throwJsError("TypeError", "Receiver is not a DataView");
    return this_val.data_view;
}

fn viewBytes(vm: *Vm, dv: *const value.JsDataView) Error![]u8 {
    return dv.bytes() orelse return vm.throwJsError("TypeError", "DataView is out of the bounds of its buffer");
}

fn viewBuffer(vm: *Vm, this_val: Value, _: []const Value) Error!Value {
    return .{ .array_buffer = (try requireView(vm, this_val)).buffer };
}

fn viewByteLength(vm: *Vm, this_val: Value, _: []const Value) Error!Value {
    return number((try viewBytes(vm, try requireView(vm, this_val))).len);
}

fn viewByteOffset(vm: *Vm, this_val: Value, _: []const Value) Error!Value {
    const dv = try requireView(vm, this_val);
    _ = try viewBytes(vm, dv);
    return number(dv.byte_offset);
}

/// The bytes from `offset`, which must hold an element of this kind.
fn viewElement(vm: *Vm, dv: *const value.JsDataView, kind: Kind, offset: usize) Error![]u8 {
    const bytes = try viewBytes(vm, dv);
    if (offset > bytes.len or kind.bytesPerElement() > bytes.len - offset) {
        return vm.throwJsError("RangeError", "Offset is outside the bounds of the DataView");
    }
    return bytes[offset..];
}

pub fn viewGet(vm: *Vm, kind: Kind, this_val: Value, args: []const Value) Error!Value {
    const dv = try requireView(vm, this_val);
    const offset = try typed_arrays.toIndex(vm, arg(args, 0), "Offset is outside the bounds of the DataView");
    const bytes = try viewElement(vm, dv, kind, offset);
    return try typed_arrays.fromBits(vm, kind, kind.read(bytes, if (arg(args, 1).isTruthy()) .little else .big));
}

pub fn viewSet(vm: *Vm, kind: Kind, this_val: Value, args: []const Value) Error!Value {
    const dv = try requireView(vm, this_val);
    const offset = try typed_arrays.toIndex(vm, arg(args, 0), "Offset is outside the bounds of the DataView");
    const bits = try typed_arrays.toBits(vm, kind, arg(args, 1));
    const bytes = try viewElement(vm, dv, kind, offset);
    kind.write(bytes, bits, if (arg(args, 2).isTruthy()) .little else .big);
    return .undefined;
}
