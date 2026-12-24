//! ArrayBuffer, DataView and the typed arrays.
//!
//! One implementation serves every element kind: an element travels as raw bits,
//! which `fromBits` and `toBits` convert from and to script values. Buffers can be
//! detached and resized while a built-in runs script, so the built-ins look at the
//! view again after every call that can do so.

const std = @import("std");
const arrays = @import("arrays.zig");
const bigint = @import("bigint.zig");
const common = @import("common.zig");
const es2024 = @import("es2024_builtins.zig");
const install_fn = @import("install.zig");
const value = @import("value.zig");
const vm_mod = @import("vm.zig");

const Error = vm_mod.Error;
const JsArrayBuffer = value.JsArrayBuffer;
const JsTypedArray = value.JsTypedArray;
const Kind = value.TypedArrayKind;
const Value = value.Value;
const Vm = vm_mod.Vm;
const Method = common.Method;
const arg = common.arg;
const callbackArg = common.callbackArg;
const getNamed = common.getNamed;
const native = common.native;
const number = common.number;
const relative = common.relative;

const KindMethod = fn (*Vm, Kind, Value, []const Value) Error!Value;

/// Like `native`, for functions made once per element kind.
fn nativeOfKind(comptime method: KindMethod) value.NativeFnPtr {
    return &struct {
        fn call(vm: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
            const kind: Kind = @fromBackingInt(@intCast(@intFromPtr(ctx.?) - 1));
            return try method(@ptrCast(@alignCast(vm)), kind, this_val, args);
        }
    }.call;
}

fn kindToCtx(kind: Kind) ?*anyopaque {
    return @ptrFromInt(@as(usize, @backingInt(kind)) + 1);
}

pub fn install(vm: *Vm) Error!void {
    const alloc = vm.heap.alloc();

    const buffer = vm.array_buffer_proto;
    const buffer_ctor = try install_fn.constructor(vm, "ArrayBuffer", 1, native(bufferCtor), buffer);
    vm.array_buffer_ctor = buffer_ctor;
    try install_fn.method(vm, buffer_ctor.props.?, "isView", 1, native(bufferIsView));
    try install_fn.species(vm, buffer_ctor);
    try install_fn.toStringTag(vm, buffer, "ArrayBuffer");
    try install_fn.getter(vm, buffer, "byteLength", native(bufferByteLength));
    try install_fn.getter(vm, buffer, "maxByteLength", native(bufferMaxByteLength));
    try install_fn.getter(vm, buffer, "resizable", native(bufferResizable));
    try install_fn.getter(vm, buffer, "detached", native(bufferDetached));
    try install_fn.method(vm, buffer, "resize", 1, native(bufferResize));
    try install_fn.method(vm, buffer, "slice", 2, native(bufferSlice));
    try install_fn.method(vm, buffer, "transfer", 0, native(bufferTransfer(true)));
    try install_fn.method(vm, buffer, "transferToFixedLength", 0, native(bufferTransfer(false)));

    const view = vm.data_view_proto;
    _ = try install_fn.constructor(vm, "DataView", 1, native(viewCtor), view);
    try install_fn.toStringTag(vm, view, "DataView");
    try install_fn.getter(vm, view, "buffer", native(viewBuffer));
    try install_fn.getter(vm, view, "byteLength", native(viewByteLength));
    try install_fn.getter(vm, view, "byteOffset", native(viewByteOffset));

    const proto = vm.typed_array_proto;
    const base = try install_fn.hiddenConstructor(vm, "TypedArray", 0, native(abstractCtor), null, proto);
    try install_fn.method(vm, base.props.?, "from", 1, native(from));
    try install_fn.method(vm, base.props.?, "of", 0, native(of));
    try install_fn.species(vm, base);
    try install_fn.symbolGetter(vm, proto, vm.sym_to_string_tag, "[Symbol.toStringTag]", native(tagOf));
    try install_fn.getter(vm, proto, "buffer", native(bufferOf));
    try install_fn.getter(vm, proto, "byteLength", native(byteLengthOf));
    try install_fn.getter(vm, proto, "byteOffset", native(byteOffsetOf));
    try install_fn.getter(vm, proto, "length", native(lengthOf));
    try install_fn.method(vm, proto, "at", 1, native(at));
    try install_fn.method(vm, proto, "copyWithin", 2, native(copyWithin));
    try install_fn.method(vm, proto, "entries", 0, native(iterator(.entries)));
    try install_fn.method(vm, proto, "every", 1, native(search(.every)));
    try install_fn.method(vm, proto, "fill", 1, native(fill));
    try install_fn.method(vm, proto, "filter", 1, native(filter));
    try install_fn.method(vm, proto, "find", 1, native(search(.find)));
    try install_fn.method(vm, proto, "findIndex", 1, native(search(.find_index)));
    try install_fn.method(vm, proto, "findLast", 1, native(search(.find_last)));
    try install_fn.method(vm, proto, "findLastIndex", 1, native(search(.find_last_index)));
    try install_fn.method(vm, proto, "forEach", 1, native(search(.for_each)));
    try install_fn.method(vm, proto, "includes", 1, native(includes));
    try install_fn.method(vm, proto, "indexOf", 1, native(indexOf));
    try install_fn.method(vm, proto, "join", 1, native(join));
    try install_fn.method(vm, proto, "keys", 0, native(iterator(.keys)));
    try install_fn.method(vm, proto, "lastIndexOf", 1, native(lastIndexOf));
    try install_fn.method(vm, proto, "map", 1, native(map));
    try install_fn.method(vm, proto, "reduce", 1, native(reduce(false)));
    try install_fn.method(vm, proto, "reduceRight", 1, native(reduce(true)));
    try install_fn.method(vm, proto, "reverse", 0, native(reverse));
    try install_fn.method(vm, proto, "set", 1, native(set));
    try install_fn.method(vm, proto, "slice", 2, native(slice));
    try install_fn.method(vm, proto, "some", 1, native(search(.some)));
    try install_fn.method(vm, proto, "sort", 1, native(sort));
    try install_fn.method(vm, proto, "subarray", 2, native(subarray));
    try install_fn.method(vm, proto, "toLocaleString", 0, native(toLocaleString));
    try install_fn.method(vm, proto, "toReversed", 0, native(toReversed));
    try install_fn.method(vm, proto, "toSorted", 1, native(toSorted));
    try install_fn.method(vm, proto, "values", 0, native(iterator(.values)));
    try install_fn.method(vm, proto, "with", 2, native(with));
    // These two are the same functions as elsewhere.
    try proto.defineHidden(alloc, "toString", vm.array_proto.get("toString").?);
    _ = try proto.defineSymbolProperty(alloc, vm.sym_iterator, .hidden(proto.get("values").?));

    for (std.enums.values(Kind)) |kind| {
        const kind_proto = vm.typed_array_protos.get(kind);
        const name = kind.tagName();
        const ctor = try install_fn.constructorCtx(vm, name, 3, nativeOfKind(construct), kindToCtx(kind), kind_proto);
        _ = try vm_mod.objects.setProto(vm, .{ .native_fn = ctor }, base.props.?);
        vm.typed_array_ctors.set(kind, ctor);
        const width = number(kind.bytesPerElement());
        try install_fn.constant(vm, ctor.props.?, "BYTES_PER_ELEMENT", width);
        try install_fn.constant(vm, kind_proto, "BYTES_PER_ELEMENT", width);

        if (kind == .uint8_clamped) continue;
        const element = name[0 .. name.len - "Array".len];
        const get_name = try std.mem.concat(alloc, u8, &.{ "get", element });
        const set_name = try std.mem.concat(alloc, u8, &.{ "set", element });
        const getter = try vm.heap.newBuiltin(get_name, nativeOfKind(viewGet), kindToCtx(kind), 1);
        try view.defineHidden(alloc, get_name, .{ .native_fn = getter });
        const setter = try vm.heap.newBuiltin(set_name, nativeOfKind(viewSet), kindToCtx(kind), 2);
        try view.defineHidden(alloc, set_name, .{ .native_fn = setter });
    }
}

// ---- Conversions ----

pub fn fromBits(vm: *Vm, kind: Kind, bits: u64) Error!Value {
    if (!kind.isBigInt()) return .{ .number = kind.toNumber(bits) };
    try vm.heap.countObj();
    const alloc = vm.heap.alloc();
    const made = if (kind == .bigint64) bigint.fromI64(alloc, @bitCast(bits)) else bigint.fromU64(alloc, bits);
    return .{ .bigint = made catch |err| return es2024.mapBigIntError(vm, err) };
}

/// The bits that store `val`. This can run script.
pub fn toBits(vm: *Vm, kind: Kind, val: Value) Error!u64 {
    if (kind.isBigInt()) return (try es2024.toBigInt(vm, val)).lowBits();
    return kind.fromNumber(try vm.toNumber(val));
}

/// An element, or undefined past the end.
pub fn get(vm: *Vm, ta: *const JsTypedArray, i: usize) Error!Value {
    return try fromBits(vm, ta.kind, ta.at(i) orelse return .undefined);
}

/// ECMA-262 `ToIndex`.
fn toIndex(vm: *Vm, val: Value, message: []const u8) Error!usize {
    const n = try vm.toIntegerOrInfinity(val);
    if (n < 0 or n > 9007199254740991) return vm.throwJsError("RangeError", message);
    return value.saturatingInt(usize, n);
}

/// Charge native work that grows with the number of elements.
fn charge(vm: *Vm, elements: usize) Error!void {
    try vm.chargeElements(elements);
}

/// Charge a tight loop over the elements in `bytes` bytes.
fn chargeSearch(vm: *Vm, bytes: usize) Error!void {
    try vm.chargeElements(bytes / 64);
}

/// ECMA-262 `SpeciesConstructor`.
fn speciesConstructor(vm: *Vm, obj: Value, default: *value.JsNativeFn) Error!Value {
    const ctor = try getNamed(vm, obj, "constructor");
    if (ctor == .undefined) return .{ .native_fn = default };
    if (!ctor.isObjectLike()) return vm.throwJsError("TypeError", "constructor is not an object");
    return try common.speciesOf(vm, ctor) orelse .{ .native_fn = default };
}

// ---- ArrayBuffer ----

fn bufferCtor(vm: *Vm, _: Value, args: []const Value) Error!Value {
    if (!vm.in_construct_call) return vm.throwJsError("TypeError", "Constructor ArrayBuffer requires 'new'");
    const len = try toIndex(vm, arg(args, 0), "Invalid ArrayBuffer length");
    var max_len: ?usize = null;
    if (arg(args, 1).isObjectLike()) {
        const max_val = try getNamed(vm, args[1], "maxByteLength");
        if (max_val != .undefined) {
            max_len = try toIndex(vm, max_val, "Invalid ArrayBuffer maximum length");
            if (len > max_len.?) return vm.throwJsError("RangeError", "ArrayBuffer length exceeds its maximum");
        }
    }
    return .{ .array_buffer = try vm.heap.allocArrayBuffer(len, max_len) };
}

fn bufferIsView(_: *Vm, _: Value, args: []const Value) Error!Value {
    const val = arg(args, 0);
    return .{ .bool_val = val == .typed_array or val == .data_view };
}

fn requireBuffer(vm: *Vm, this_val: Value) Error!*JsArrayBuffer {
    if (this_val != .array_buffer) return vm.throwJsError("TypeError", "Receiver is not an ArrayBuffer");
    return this_val.array_buffer;
}

fn requireAttached(vm: *Vm, ab: *const JsArrayBuffer) Error!void {
    if (ab.detached) return vm.throwJsError("TypeError", "ArrayBuffer is detached");
}

fn bufferByteLength(vm: *Vm, this_val: Value, _: []const Value) Error!Value {
    return number((try requireBuffer(vm, this_val)).bytes.len);
}

fn bufferMaxByteLength(vm: *Vm, this_val: Value, _: []const Value) Error!Value {
    const ab = try requireBuffer(vm, this_val);
    return number(ab.max_len orelse ab.bytes.len);
}

fn bufferResizable(vm: *Vm, this_val: Value, _: []const Value) Error!Value {
    return .{ .bool_val = (try requireBuffer(vm, this_val)).max_len != null };
}

fn bufferDetached(vm: *Vm, this_val: Value, _: []const Value) Error!Value {
    return .{ .bool_val = (try requireBuffer(vm, this_val)).detached };
}

fn bufferResize(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
    const ab = try requireBuffer(vm, this_val);
    if (ab.max_len == null) return vm.throwJsError("TypeError", "ArrayBuffer is not resizable");
    const len = try toIndex(vm, arg(args, 0), "Invalid ArrayBuffer length");
    try requireAttached(vm, ab);
    if (len > ab.max_len.?) return vm.throwJsError("RangeError", "ArrayBuffer length exceeds its maximum");
    ab.resize(len);
    return .undefined;
}

fn bufferSlice(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
    const ab = try requireBuffer(vm, this_val);
    try requireAttached(vm, ab);
    const len = ab.bytes.len;
    const start = try relative(vm, arg(args, 0), len, 0);
    const end = try relative(vm, arg(args, 1), len, len);
    const count = end -| start;
    const ctor = try speciesConstructor(vm, this_val, vm.array_buffer_ctor);
    const out_val = try vm.constructValue(ctor, &.{number(count)});
    const out = try requireBuffer(vm, out_val);
    try requireAttached(vm, out);
    if (out == ab or out.bytes.len < count) return vm.throwJsError("TypeError", "Species constructor returned an unsuitable ArrayBuffer");
    try requireAttached(vm, ab);
    if (start < @min(end, ab.bytes.len)) {
        const src = ab.bytes[start..@min(end, ab.bytes.len)];
        try vm.chargeBytes(src.len);
        @memcpy(out.bytes[0..src.len], src);
    }
    return out_val;
}

/// Move the contents to a new buffer and detach this one.
fn bufferTransfer(comptime keep_resizable: bool) Method {
    return struct {
        fn call(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
            const ab = try requireBuffer(vm, this_val);
            const requested: ?usize = if (arg(args, 0) == .undefined) null else try toIndex(vm, args[0], "Invalid ArrayBuffer length");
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

// ---- DataView ----

fn viewCtor(vm: *Vm, _: Value, args: []const Value) Error!Value {
    if (!vm.in_construct_call) return vm.throwJsError("TypeError", "Constructor DataView requires 'new'");
    if (arg(args, 0) != .array_buffer) {
        return vm.throwJsError("TypeError", "First argument to DataView constructor must be an ArrayBuffer");
    }
    const ab = args[0].array_buffer;
    const offset = try toIndex(vm, arg(args, 1), "Invalid DataView byteOffset");
    try requireAttached(vm, ab);
    if (offset > ab.bytes.len) return vm.throwJsError("RangeError", "Start offset is outside the bounds of the buffer");
    const len: ?usize = if (arg(args, 2) != .undefined) len: {
        const n = try toIndex(vm, args[2], "Invalid DataView byteLength");
        try requireAttached(vm, ab);
        if (offset > ab.bytes.len or n > ab.bytes.len - offset) return vm.throwJsError("RangeError", "Invalid DataView length");
        break :len n;
    } else if (ab.max_len != null) null else ab.bytes.len - offset;
    return .{ .data_view = try vm.heap.newDataView(ab, offset, len) };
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

fn viewGet(vm: *Vm, kind: Kind, this_val: Value, args: []const Value) Error!Value {
    const dv = try requireView(vm, this_val);
    const offset = try toIndex(vm, arg(args, 0), "Offset is outside the bounds of the DataView");
    const bytes = try viewElement(vm, dv, kind, offset);
    return try fromBits(vm, kind, kind.read(bytes, if (arg(args, 1).isTruthy()) .little else .big));
}

fn viewSet(vm: *Vm, kind: Kind, this_val: Value, args: []const Value) Error!Value {
    const dv = try requireView(vm, this_val);
    const offset = try toIndex(vm, arg(args, 0), "Offset is outside the bounds of the DataView");
    const bits = try toBits(vm, kind, arg(args, 1));
    const bytes = try viewElement(vm, dv, kind, offset);
    kind.write(bytes, bits, if (arg(args, 2).isTruthy()) .little else .big);
    return .undefined;
}

// ---- Making typed arrays ----

fn allocate(vm: *Vm, kind: Kind, len: usize) Error!*JsTypedArray {
    const byte_len = std.math.mul(usize, len, kind.bytesPerElement()) catch return error.ArrayBufferLimitExceeded;
    return try vm.heap.newTypedArray(kind, try vm.heap.newArrayBuffer(byte_len), 0, len);
}

/// ECMA-262 `ValidateTypedArray`.
pub fn validate(vm: *Vm, val: Value) Error!*JsTypedArray {
    if (val != .typed_array) return vm.throwJsError("TypeError", "Receiver is not a typed array");
    if (val.typed_array.bytes() == null) return vm.throwJsError("TypeError", "Typed array is out of the bounds of its buffer");
    return val.typed_array;
}

/// ECMA-262 `TypedArrayCreateFromCtor`.
fn create(vm: *Vm, ctor: Value, args: []const Value, min_len: usize) Error!*JsTypedArray {
    const out = try validate(vm, try vm.constructValue(ctor, args));
    if (out.len() < min_len) return vm.throwJsError("TypeError", "Constructor returned a typed array that is too short");
    return out;
}

/// ECMA-262 `TypedArraySpeciesCreate`.
fn createLike(vm: *Vm, ta: *JsTypedArray, args: []const Value, min_len: usize) Error!*JsTypedArray {
    const ctor = try speciesConstructor(vm, .{ .typed_array = ta }, vm.typed_array_ctors.get(ta.kind));
    const out = try create(vm, ctor, args, min_len);
    try requireSameContent(vm, out.kind, ta.kind);
    return out;
}

fn requireSameContent(vm: *Vm, a: Kind, b: Kind) Error!void {
    if (a.isBigInt() != b.isBigInt()) return vm.throwJsError("TypeError", "Cannot mix BigInt and Number typed arrays");
}

fn abstractCtor(vm: *Vm, _: Value, _: []const Value) Error!Value {
    return vm.throwJsError("TypeError", "Abstract class TypedArray not directly constructable");
}

fn construct(vm: *Vm, kind: Kind, _: Value, args: []const Value) Error!Value {
    if (!vm.in_construct_call) return vm.throwJsError("TypeError", "Constructor of a typed array requires 'new'");
    const source = arg(args, 0);
    if (!source.isObjectLike()) {
        return .{ .typed_array = try allocate(vm, kind, try toIndex(vm, source, "Invalid typed array length")) };
    }
    switch (source) {
        .array_buffer => |ab| return try constructOnBuffer(vm, kind, ab, arg(args, 1), arg(args, 2)),
        .typed_array => |src| {
            _ = try validate(vm, source);
            const out = try allocate(vm, kind, src.len());
            try requireSameContent(vm, kind, src.kind);
            try copyElements(vm, out, 0, src);
            return .{ .typed_array = out };
        },
        else => {},
    }
    const items = try itemsOf(vm, source);
    const out = try allocate(vm, kind, items.len);
    try charge(vm, items.len);
    for (0..items.len) |i| out.put(i, try toBits(vm, kind, try items.get(vm, i)));
    return .{ .typed_array = out };
}

fn constructOnBuffer(vm: *Vm, kind: Kind, ab: *JsArrayBuffer, offset_arg: Value, length_arg: Value) Error!Value {
    const width = kind.bytesPerElement();
    const offset = try toIndex(vm, offset_arg, "Invalid typed array byteOffset");
    if (offset % width != 0) {
        return vm.throwJsError("RangeError", "Start offset of a typed array must be a multiple of BYTES_PER_ELEMENT");
    }
    const requested: ?usize = if (length_arg == .undefined) null else try toIndex(vm, length_arg, "Invalid typed array length");
    try requireAttached(vm, ab);
    if (offset > ab.bytes.len) return vm.throwJsError("RangeError", "Start offset is outside the bounds of the buffer");
    const rest = ab.bytes.len - offset;
    const len: ?usize = if (requested) |n| len: {
        if (n > rest / width) return vm.throwJsError("RangeError", "Invalid typed array length");
        break :len n;
    } else if (ab.max_len != null) null else len: {
        if (rest % width != 0) {
            return vm.throwJsError("RangeError", "Byte length of a typed array must be a multiple of BYTES_PER_ELEMENT");
        }
        break :len rest / width;
    };
    return .{ .typed_array = try vm.heap.newTypedArray(kind, ab, offset, len) };
}

/// The values of an iterable or, when it is not one, an array-like object that
/// is read as its values are needed.
const Items = struct {
    source: Value,
    len: usize,

    fn get(self: Items, vm: *Vm, i: usize) Error!Value {
        return try vm.getProperty(self.source, number(i));
    }
};

fn itemsOf(vm: *Vm, source: Value) Error!Items {
    const method = try vm.getProperty(source, .{ .symbol = vm.sym_iterator });
    if (method.isNullish()) {
        const obj = try vm.toObject(source);
        return .{ .source = obj, .len = try arrays.lengthOf(vm, obj) };
    }
    if (!method.isCallable()) return vm.throwJsError("TypeError", "Symbol.iterator is not a function");
    const list = try vm.collectWith(source, method);
    return .{ .source = .{ .array = list }, .len = list.items.items.len };
}

/// Whether elements of one kind are stored in the other as they are.
fn keepsBits(dst: Kind, src: Kind) bool {
    if (dst == src) return true;
    if (dst.bytesPerElement() != src.bytesPerElement() or dst.isFloat() or src.isFloat()) return false;
    return dst != .uint8_clamped or src != .int8;
}

/// Copy all of `src` into `dst` from `offset` on. The kinds must hold the same
/// type of content, and there must be room.
fn copyElements(vm: *Vm, dst: *JsTypedArray, offset: usize, src: *JsTypedArray) Error!void {
    const len = src.len();
    const width = dst.kind.bytesPerElement();
    if (keepsBits(dst.kind, src.kind)) {
        try vm.chargeBytes(len * width);
        @memmove(dst.byteSlice()[offset * width ..][0 .. len * width], src.byteSlice());
        return;
    }
    try charge(vm, len / 8);
    // The two can share memory.
    const bytes = try vm.backing.dupe(u8, src.byteSlice());
    defer vm.backing.free(bytes);
    const src_width = src.kind.bytesPerElement();
    const out = dst.byteSlice()[offset * width ..][0 .. len * width];
    for (0..len) |i| {
        const bits = src.kind.read(bytes[i * src_width ..], .little);
        dst.kind.write(out[i * width ..], if (dst.kind.isBigInt()) bits else dst.kind.fromNumber(src.kind.toNumber(bits)), .little);
    }
}

fn from(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
    if (!this_val.isConstructor()) return vm.throwJsError("TypeError", "Receiver is not a constructor");
    const map_fn = arg(args, 1);
    if (map_fn != .undefined and !map_fn.isCallable()) return vm.throwJsError("TypeError", "Map function is not callable");
    const items = try itemsOf(vm, arg(args, 0));
    const out = try create(vm, this_val, &.{number(items.len)}, items.len);
    try charge(vm, items.len);
    for (0..items.len) |i| {
        const item = try items.get(vm, i);
        const val = if (map_fn == .undefined) item else try vm.callValue(map_fn, arg(args, 2), &.{ item, number(i) });
        out.put(i, try toBits(vm, out.kind, val));
    }
    return .{ .typed_array = out };
}

fn of(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
    if (!this_val.isConstructor()) return vm.throwJsError("TypeError", "Receiver is not a constructor");
    const out = try create(vm, this_val, &.{number(args.len)}, args.len);
    try charge(vm, args.len);
    for (args, 0..) |item, i| out.put(i, try toBits(vm, out.kind, item));
    return .{ .typed_array = out };
}

// ---- %TypedArray%.prototype ----

fn requireTypedArray(vm: *Vm, this_val: Value) Error!*JsTypedArray {
    if (this_val != .typed_array) return vm.throwJsError("TypeError", "Receiver is not a typed array");
    return this_val.typed_array;
}

fn tagOf(vm: *Vm, this_val: Value, _: []const Value) Error!Value {
    if (this_val != .typed_array) return .undefined;
    return .{ .string = try vm.heap.newString(this_val.typed_array.kind.tagName()) };
}

fn bufferOf(vm: *Vm, this_val: Value, _: []const Value) Error!Value {
    return .{ .array_buffer = (try requireTypedArray(vm, this_val)).buffer };
}

fn byteLengthOf(vm: *Vm, this_val: Value, _: []const Value) Error!Value {
    return number((try requireTypedArray(vm, this_val)).byteSlice().len);
}

fn byteOffsetOf(vm: *Vm, this_val: Value, _: []const Value) Error!Value {
    const ta = try requireTypedArray(vm, this_val);
    return number(if (ta.bytes() == null) 0 else ta.byte_offset);
}

fn lengthOf(vm: *Vm, this_val: Value, _: []const Value) Error!Value {
    return number((try requireTypedArray(vm, this_val)).len());
}

fn at(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
    const ta = try validate(vm, this_val);
    const i = try common.elementIndex(vm, arg(args, 0), ta.len()) orelse return .undefined;
    return try get(vm, ta, i);
}

fn subarray(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
    const ta = try requireTypedArray(vm, this_val);
    const len = ta.len();
    const start = try relative(vm, arg(args, 0), len, 0);
    const offset = number(ta.byte_offset + start * ta.kind.bytesPerElement());
    const buffer = Value{ .array_buffer = ta.buffer };
    if (ta.fixed_length == null and arg(args, 1) == .undefined) {
        return .{ .typed_array = try createLike(vm, ta, &.{ buffer, offset }, 0) };
    }
    const end = try relative(vm, arg(args, 1), len, len);
    return .{ .typed_array = try createLike(vm, ta, &.{ buffer, offset, number(end -| start) }, 0) };
}

fn slice(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
    const ta = try validate(vm, this_val);
    const len = ta.len();
    const start = try relative(vm, arg(args, 0), len, 0);
    const end = try relative(vm, arg(args, 1), len, len);
    const out = try createLike(vm, ta, &.{number(end -| start)}, end -| start);
    if (end <= start) return .{ .typed_array = out };
    // Making the result can have run script that shortened the source.
    const count = @min(end, (try validate(vm, this_val)).len()) -| start;
    if (count == 0) return .{ .typed_array = out };
    if (out.kind == ta.kind) {
        const width = ta.kind.bytesPerElement();
        const src = ta.byteSlice()[start * width ..][0 .. count * width];
        const dst = out.byteSlice()[0..src.len];
        if (out.buffer == ta.buffer) {
            // Upwards byte by byte, which shows where the two overlap.
            try charge(vm, src.len);
            for (dst, src) |*d, s| d.* = s;
        } else {
            try vm.chargeBytes(src.len);
            @memcpy(dst, src);
        }
    } else {
        try charge(vm, count);
        for (0..count) |i| out.put(i, try toBits(vm, out.kind, try get(vm, ta, start + i)));
    }
    return .{ .typed_array = out };
}

fn set(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
    const ta = try requireTypedArray(vm, this_val);
    const n = try vm.toIntegerOrInfinity(arg(args, 1));
    if (n < 0) return vm.throwJsError("RangeError", "Invalid typed array offset");
    const offset = value.saturatingInt(usize, n);
    const len = (try validate(vm, this_val)).len();
    if (arg(args, 0) == .typed_array) {
        const src = try validate(vm, args[0]);
        try requireSameContent(vm, ta.kind, src.kind);
        if (offset > len or src.len() > len - offset) return vm.throwJsError("RangeError", "Source is too large");
        try copyElements(vm, ta, offset, src);
        return .undefined;
    }
    const src = try vm.toObject(arg(args, 0));
    const src_len = try arrays.lengthOf(vm, src);
    if (offset > len or src_len > len - offset) return vm.throwJsError("RangeError", "Source is too large");
    try charge(vm, src_len);
    const items = Items{ .source = src, .len = src_len };
    for (0..src_len) |i| ta.put(offset + i, try toBits(vm, ta.kind, try items.get(vm, i)));
    return .undefined;
}

fn fill(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
    const ta = try validate(vm, this_val);
    const len = ta.len();
    const bits = try toBits(vm, ta.kind, arg(args, 0));
    const start = try relative(vm, arg(args, 1), len, 0);
    const end = try relative(vm, arg(args, 2), len, len);
    const stop = @min(end, (try validate(vm, this_val)).len());
    if (stop <= start) return this_val;
    const width = ta.kind.bytesPerElement();
    const bytes = ta.byteSlice()[start * width .. stop * width];
    try vm.chargeBytes(bytes.len);
    if (width == 1) {
        @memset(bytes, @truncate(bits));
        return this_val;
    }
    // Copy what is there already, in pieces that fit the cache.
    ta.kind.write(bytes, bits, .little);
    var done = width;
    while (done < bytes.len) {
        const count = @min(done, bytes.len - done, 16 * 1024);
        @memcpy(bytes[done..][0..count], bytes[0..count]);
        done += count;
    }
    return this_val;
}

fn copyWithin(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
    const ta = try validate(vm, this_val);
    const len = ta.len();
    const to = try relative(vm, arg(args, 0), len, 0);
    const start = try relative(vm, arg(args, 1), len, 0);
    const end = try relative(vm, arg(args, 2), len, len);
    if (end <= start or to >= len) return this_val;
    const now = (try validate(vm, this_val)).len();
    const count = @min(end - start, len - to, now -| start, now -| to);
    if (count == 0) return this_val;
    const width = ta.kind.bytesPerElement();
    try vm.chargeBytes(count * width);
    const bytes = ta.byteSlice();
    @memmove(bytes[to * width ..][0 .. count * width], bytes[start * width ..][0 .. count * width]);
    return this_val;
}

fn reverse(vm: *Vm, this_val: Value, _: []const Value) Error!Value {
    const ta = try validate(vm, this_val);
    const bytes = ta.byteSlice();
    try chargeSearch(vm, bytes.len);
    switch (ta.kind.bytesPerElement()) {
        inline 1, 2, 4, 8 => |width| std.mem.reverse([width]u8, @ptrCast(bytes)),
        else => unreachable,
    }
    return this_val;
}

fn toReversed(vm: *Vm, this_val: Value, _: []const Value) Error!Value {
    const ta = try validate(vm, this_val);
    const out = try allocate(vm, ta.kind, ta.len());
    try copyElements(vm, out, 0, ta);
    return try reverse(vm, .{ .typed_array = out }, &.{});
}

fn with(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
    const ta = try validate(vm, this_val);
    const len: f64 = @floatFromInt(ta.len());
    const n = try vm.toIntegerOrInfinity(arg(args, 0));
    const i = if (n < 0) len + n else n;
    const bits = try toBits(vm, ta.kind, arg(args, 1));
    if (i < 0 or i >= @as(f64, @floatFromInt(ta.len()))) return vm.throwJsError("RangeError", "Invalid typed array index");
    const out = try allocate(vm, ta.kind, @intFromFloat(len));
    const count = @min(out.len(), ta.len());
    const byte_count = count * ta.kind.bytesPerElement();
    try vm.chargeBytes(byte_count);
    @memcpy(out.byteSlice()[0..byte_count], ta.byteSlice()[0..byte_count]);
    // The conversion can shorten the array: what is gone reads as undefined.
    if (count < out.len()) {
        const missing = try toBits(vm, ta.kind, .undefined);
        for (count..out.len()) |j| out.put(j, missing);
    }
    // An index past the old length is valid when the array grew, but not copied.
    out.put(@intFromFloat(i), bits);
    return .{ .typed_array = out };
}

// ---- Searching ----

/// The type that elements of a kind have in memory.
fn Element(comptime kind: Kind) type {
    return switch (kind) {
        .int8 => i8,
        .uint8, .uint8_clamped => u8,
        .int16 => i16,
        .uint16 => u16,
        .int32 => i32,
        .uint32 => u32,
        .float16 => f16,
        .float32 => f32,
        .float64 => f64,
        .bigint64 => i64,
        .biguint64 => u64,
    };
}

/// The element that equals `val`, or null when none can.
fn needle(comptime kind: Kind, val: Value) ?Element(kind) {
    const T = Element(kind);
    if (comptime kind.isBigInt()) {
        if (val != .bigint or val.bigint.limbs.len > 1) return null;
        const found: T = @bitCast(val.bigint.lowBits());
        return if (val.bigint.isZero() or (found < 0) == val.bigint.negative) found else null;
    }
    if (val != .number) return null;
    if (kind.toNumber(kind.fromNumber(val.number)) != val.number) return null;
    return switch (T) {
        f16, f32, f64 => @floatCast(val.number),
        else => @intFromFloat(val.number),
    };
}

/// The index of `val` among the elements in `start..end` that are still there, or
/// null.
fn find(vm: *Vm, ta: *const JsTypedArray, start: usize, end: usize, val: Value, how: enum { first, last }) Error!?usize {
    const stop = @min(end, ta.len());
    if (stop <= start) return null;
    switch (ta.kind) {
        inline else => |kind| {
            const wanted = needle(kind, val) orelse return null;
            const all: []align(1) const Element(kind) = @ptrCast(ta.byteSlice());
            const elements = all[start..stop];
            if (how == .first) {
                const found = for (elements, 0..) |element, i| {
                    if (element == wanted) break i;
                } else elements.len;
                try chargeSearch(vm, found * @sizeOf(Element(kind)));
                return if (found < elements.len) start + found else null;
            }
            var i = elements.len;
            while (i > 0 and elements[i - 1] != wanted) i -= 1;
            try chargeSearch(vm, (elements.len - i) * @sizeOf(Element(kind)));
            return if (i > 0) start + i - 1 else null;
        },
    }
}

fn indexOf(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
    const ta = try validate(vm, this_val);
    const len = ta.len();
    if (len == 0) return .{ .number = -1 };
    const start = try relative(vm, arg(args, 1), len, 0);
    return if (try find(vm, ta, start, len, arg(args, 0), .first)) |i| number(i) else .{ .number = -1 };
}

fn lastIndexOf(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
    const ta = try validate(vm, this_val);
    const len: f64 = @floatFromInt(ta.len());
    if (len == 0) return .{ .number = -1 };
    const n = if (args.len > 1) try vm.toIntegerOrInfinity(args[1]) else len - 1;
    const last = if (n < 0) len + n else @min(n, len - 1);
    if (last < 0) return .{ .number = -1 };
    const end = @as(usize, @intFromFloat(last)) + 1;
    return if (try find(vm, ta, 0, end, arg(args, 0), .last)) |i| number(i) else .{ .number = -1 };
}

fn includes(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
    const ta = try validate(vm, this_val);
    const len = ta.len();
    if (len == 0) return .{ .bool_val = false };
    const start = try relative(vm, arg(args, 1), len, 0);
    const val = arg(args, 0);
    // Elements that disappeared meanwhile count as undefined.
    if (val == .undefined) return .{ .bool_val = start < len and ta.len() < len };
    if (val == .number and std.math.isNan(val.number)) {
        switch (ta.kind) {
            inline .float16, .float32, .float64 => |kind| {
                const elements: []align(1) const Element(kind) = @ptrCast(ta.byteSlice());
                try chargeSearch(vm, (elements.len -| start) * @sizeOf(Element(kind)));
                for (elements[@min(start, elements.len)..]) |element| {
                    if (std.math.isNan(element)) return .{ .bool_val = true };
                }
            },
            else => {},
        }
        return .{ .bool_val = false };
    }
    return .{ .bool_val = try find(vm, ta, start, len, val, .first) != null };
}

// ---- Callbacks ----

const Search = enum { every, find, find_index, find_last, find_last_index, for_each, some };

fn search(comptime what: Search) Method {
    return struct {
        fn call(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
            const ta = try validate(vm, this_val);
            const len = ta.len();
            const callback = try callbackArg(vm, args);
            const backwards = what == .find_last or what == .find_last_index;
            for (0..len) |n| {
                const i = if (backwards) len - 1 - n else n;
                const element = try get(vm, ta, i);
                const res = (try vm.callValue(callback, arg(args, 1), &.{ element, number(i), this_val })).isTruthy();
                switch (what) {
                    .every => if (!res) return .{ .bool_val = false },
                    .some => if (res) return .{ .bool_val = true },
                    .find, .find_last => if (res) return element,
                    .find_index, .find_last_index => if (res) return number(i),
                    .for_each => {},
                }
            }
            return switch (what) {
                .every => .{ .bool_val = true },
                .some => .{ .bool_val = false },
                .find, .find_last, .for_each => .undefined,
                .find_index, .find_last_index => .{ .number = -1 },
            };
        }
    }.call;
}

fn map(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
    const ta = try validate(vm, this_val);
    const len = ta.len();
    const callback = try callbackArg(vm, args);
    const out = try createLike(vm, ta, &.{number(len)}, len);
    for (0..len) |i| {
        const res = try vm.callValue(callback, arg(args, 1), &.{ try get(vm, ta, i), number(i), this_val });
        out.put(i, try toBits(vm, out.kind, res));
    }
    return .{ .typed_array = out };
}

fn filter(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
    const ta = try validate(vm, this_val);
    const callback = try callbackArg(vm, args);
    var kept: std.ArrayListUnmanaged(Value) = .empty;
    defer kept.deinit(vm.backing);
    for (0..ta.len()) |i| {
        const element = try get(vm, ta, i);
        const res = try vm.callValue(callback, arg(args, 1), &.{ element, number(i), this_val });
        if (res.isTruthy()) try kept.append(vm.backing, element);
    }
    const out = try createLike(vm, ta, &.{number(kept.items.len)}, kept.items.len);
    for (kept.items, 0..) |element, i| out.put(i, try toBits(vm, out.kind, element));
    return .{ .typed_array = out };
}

fn reduce(comptime backwards: bool) Method {
    return struct {
        fn call(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
            const ta = try validate(vm, this_val);
            const len = ta.len();
            const callback = try callbackArg(vm, args);
            if (len == 0 and args.len < 2) {
                return vm.throwJsError("TypeError", "Reduce of an empty typed array with no initial value");
            }
            var acc = if (args.len > 1) args[1] else try get(vm, ta, if (backwards) len - 1 else 0);
            for (@intFromBool(args.len < 2)..len) |n| {
                const i = if (backwards) len - 1 - n else n;
                acc = try vm.callValue(callback, .undefined, &.{ acc, try get(vm, ta, i), number(i), this_val });
            }
            return acc;
        }
    }.call;
}

fn iterator(comptime what: value.ArrayIterState.What) Method {
    return struct {
        fn call(vm: *Vm, this_val: Value, _: []const Value) Error!Value {
            _ = try validate(vm, this_val);
            return try vm.makeIndexIterator(this_val, what);
        }
    }.call;
}

// ---- Text ----

fn join(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
    const ta = try validate(vm, this_val);
    const len = ta.len();
    const separator = if (arg(args, 0) == .undefined) "," else (try vm.valueToString(args[0])).bytes;
    try charge(vm, vm_mod.text_cost * len);
    var out: std.ArrayListUnmanaged(u8) = .empty;
    defer out.deinit(vm.backing);
    for (0..len) |i| {
        if (i > 0) try out.appendSlice(vm.backing, separator);
        const bits = ta.at(i) orelse continue;
        const text = try ta.kind.formatAlloc(vm.backing, bits);
        defer vm.backing.free(text);
        try out.appendSlice(vm.backing, text);
        if (out.items.len > vm.limits.heap.max_string_bytes) return error.StringLimitExceeded;
    }
    return .{ .string = try vm.heap.newString(out.items) };
}

fn toLocaleString(vm: *Vm, this_val: Value, _: []const Value) Error!Value {
    const ta = try validate(vm, this_val);
    var out: std.ArrayListUnmanaged(u8) = .empty;
    defer out.deinit(vm.backing);
    for (0..ta.len()) |i| {
        if (i > 0) try out.append(vm.backing, ',');
        const element = try get(vm, ta, i);
        if (element == .undefined) continue;
        const text = try vm.callValue(try getNamed(vm, element, "toLocaleString"), element, &.{});
        try out.appendSlice(vm.backing, (try vm.valueToString(text)).bytes);
        if (out.items.len > vm.limits.heap.max_string_bytes) return error.StringLimitExceeded;
    }
    return .{ .string = try vm.heap.newString(out.items) };
}

// ---- Sorting ----

/// Numeric order, with -0 before 0 and NaN at the end.
fn lessThan(kind: Kind, a: u64, b: u64) bool {
    switch (kind) {
        .bigint64 => return @as(i64, @bitCast(a)) < @as(i64, @bitCast(b)),
        .biguint64 => return a < b,
        else => {},
    }
    const x = kind.toNumber(a);
    const y = kind.toNumber(b);
    if (std.math.isNan(x)) return false;
    if (std.math.isNan(y)) return true;
    if (x == 0 and y == 0) return std.math.signbit(x) and !std.math.signbit(y);
    return x < y;
}

const Sorting = struct {
    vm: *Vm,
    kind: Kind,
    compare: ?Value,

    pub fn outOfOrder(self: Sorting, a: u64, b: u64) Error!bool {
        const compare = self.compare orelse return lessThan(self.kind, b, a);
        const vm = self.vm;
        const res = try vm.callValue(compare, .undefined, &.{ try fromBits(vm, self.kind, a), try fromBits(vm, self.kind, b) });
        return try vm.toNumber(res) > 0;
    }
};

/// The elements in order, for the caller to free. It sorts a copy, since the
/// comparison can change the array.
fn sorted(vm: *Vm, ta: *const JsTypedArray, compare: ?Value) Error![]u64 {
    const len = ta.len();
    try charge(vm, len *| (@as(usize, std.math.log2_int(usize, len + 1)) + 1));
    const items = try vm.backing.alloc(u64, len);
    errdefer vm.backing.free(items);
    for (items, 0..) |*item, i| item.* = ta.at(i).?;
    const scratch = try vm.backing.alloc(u64, len);
    defer vm.backing.free(scratch);
    try common.mergeSort(u64, items, scratch, Sorting{ .vm = vm, .kind = ta.kind, .compare = compare });
    return items;
}

fn sort(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
    const compare = try common.comparator(vm, args);
    const ta = try validate(vm, this_val);
    const items = try sorted(vm, ta, compare);
    defer vm.backing.free(items);
    for (items, 0..) |bits, i| ta.put(i, bits);
    return this_val;
}

fn toSorted(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
    const compare = try common.comparator(vm, args);
    const ta = try validate(vm, this_val);
    const out = try allocate(vm, ta.kind, ta.len());
    const items = try sorted(vm, ta, compare);
    defer vm.backing.free(items);
    for (items, 0..) |bits, i| out.put(i, bits);
    return .{ .typed_array = out };
}
