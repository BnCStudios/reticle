//! ES2020-2024 standard library builtins: BigInt, AsyncGenerator.prototype and
//! cycle-safe bounded `structuredClone`.

const std = @import("std");
const value = @import("value.zig");
const bigint = @import("bigint.zig");
const vm_mod = @import("vm.zig");
const install_fn = @import("install.zig");

const Value = value.Value;
const Vm = vm_mod.Vm;

fn vmFromOpaque(ptr: *anyopaque) *Vm {
    return @ptrCast(@alignCast(ptr));
}

pub fn install(vm: *Vm) vm_mod.Error!void {
    // BigInt global function + BigInt.prototype
    const bigint_ctor = try install_fn.constructor(vm, "BigInt", 1, bigIntCtor, vm.bigint_proto);
    try install_fn.method(vm, bigint_ctor.props.?, "asIntN", 2, bigIntAsIntN);
    try install_fn.method(vm, bigint_ctor.props.?, "asUintN", 2, bigIntAsUintN);

    try install_fn.method(vm, vm.bigint_proto, "toLocaleString", 0, bigIntToLocaleString);
    try install_fn.method(vm, vm.bigint_proto, "toString", 0, bigIntToString);
    try install_fn.method(vm, vm.bigint_proto, "valueOf", 0, bigIntValueOf);
    try install_fn.toStringTag(vm, vm.bigint_proto, "BigInt");

    // AsyncGenerator.prototype
    try install_fn.method(vm, vm.async_generator_proto, "next", 1, asyncGenNext);
    try install_fn.method(vm, vm.async_generator_proto, "return", 1, asyncGenReturn);
    try install_fn.method(vm, vm.async_generator_proto, "throw", 1, asyncGenThrow);
    try install_fn.symbolMethod(vm, vm.async_generator_proto, vm.sym_async_iterator, "[Symbol.asyncIterator]", asyncGenSelfIterator);

    // Global `structuredClone`
    try install_fn.globalFunction(vm, "structuredClone", 1, structuredCloneFn);
}

// ---------------------------------------------------------------------------
// BigInt
// ---------------------------------------------------------------------------

pub fn mapBigIntError(vm: *Vm, err: bigint.BigIntError) vm_mod.Error {
    return switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        error.BigIntLimitExceeded => vm.throwJsError("RangeError", "Maximum BigInt size exceeded"),
        error.DivisionByZero => vm.throwJsError("RangeError", "Division by zero"),
        error.NegativeExponent => vm.throwJsError("RangeError", "Exponent must be positive"),
        error.InvalidSyntax => vm.throwJsError("SyntaxError", "Cannot convert to a BigInt"),
        error.InvalidRadix => vm.throwJsError("RangeError", "toString() radix argument must be between 2 and 36"),
        error.RangeError => vm.throwJsError("RangeError", "The number cannot be converted to a BigInt because it is not an integer"),
    };
}

fn bigIntCtor(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (vm.in_construct_call) {
        return vm.throwJsError("TypeError", "BigInt is not a constructor");
    }
    const arg = if (args.len > 0) args[0] else .undefined;
    return valueToBigInt(vm, arg);
}

/// The `BigInt(value)` conversion: Numbers must be integral, everything else
/// goes through `ToBigInt`.
pub fn valueToBigInt(vm: *Vm, val: Value) vm_mod.Error!Value {
    const prim = try vm.toPrimitive(val, .number);
    if (prim != .number) return primitiveToBigInt(vm, prim);
    const max_limbs = vm.heap.limits.max_bigint_limbs;
    try vm.chargeBigInt(1);
    try vm.heap.countObj();
    const bi = bigint.fromF64(vm.heap.alloc(), prim.number, max_limbs) catch |e| return mapBigIntError(vm, e);
    return .{ .bigint = bi };
}

/// ECMA-262 `ToBigInt`, which rejects Numbers.
pub fn toBigInt(vm: *Vm, val: Value) vm_mod.Error!*value.JsBigInt {
    return (try primitiveToBigInt(vm, try vm.toPrimitive(val, .number))).bigint;
}

fn primitiveToBigInt(vm: *Vm, prim: Value) vm_mod.Error!Value {
    switch (prim) {
        .bigint => return prim,
        .bool_val => |b| {
            try vm.heap.countObj();
            const bi = bigint.fromU64(vm.heap.alloc(), if (b) 1 else 0) catch |e| return mapBigIntError(vm, e);
            return .{ .bigint = bi };
        },
        .string => |s| {
            const max_limbs = vm.heap.limits.max_bigint_limbs;
            try vm.chargeBigInt(bigint.parseCost(s.bytes.len, max_limbs));
            try vm.heap.countObj();
            const bi = bigint.parseString(vm.heap.alloc(), vm.backing, s.bytes, max_limbs) catch |e| return mapBigIntError(vm, e);
            return .{ .bigint = bi };
        },
        else => return vm.throwJsError("TypeError", "Cannot convert value to a BigInt"),
    }
}

/// ECMA-262 `ToIndex`.
fn parseBitsArg(vm: *Vm, val: Value) vm_mod.Error!u64 {
    const n = try vm.toIntegerOrInfinity(val);
    if (n < 0.0 or n > 9007199254740991.0) {
        return vm.throwJsError("RangeError", "Invalid bits argument");
    }
    return @intFromFloat(n);
}

fn truncateBigInt(vm: *Vm, args: []const Value, comptime signed: bool) vm_mod.Error!Value {
    const bits = try parseBitsArg(vm, if (args.len > 0) args[0] else .undefined);
    const bi = try toBigInt(vm, if (args.len > 1) args[1] else .undefined);
    const max_limbs = vm.heap.limits.max_bigint_limbs;
    // Only a negative value expands to the full requested width.
    const width_limbs: usize = if (bi.negative) @intCast(@min(bits / 64 + 1, max_limbs)) else 0;
    try vm.chargeBigInt(bigint.linearCost(bi.limbs.len, width_limbs));
    try vm.heap.countObj();
    const truncate = if (signed) bigint.asIntN else bigint.asUintN;
    const res = truncate(vm.heap.alloc(), vm.backing, bits, bi, max_limbs) catch |e| {
        return mapBigIntError(vm, e);
    };
    return .{ .bigint = res };
}

fn bigIntAsIntN(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    return truncateBigInt(vmFromOpaque(vm_ptr), args, true);
}

fn bigIntAsUintN(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    return truncateBigInt(vmFromOpaque(vm_ptr), args, false);
}

fn formatBigInt(vm: *Vm, bi: *const value.JsBigInt, radix: u8) vm_mod.Error!Value {
    try vm.chargeBigInt(bigint.toStringCost(bi, radix));
    const str_bytes = bigint.toString(vm.backing, vm.backing, bi, radix) catch |e| {
        return mapBigIntError(vm, e);
    };
    defer vm.backing.free(str_bytes);
    return .{ .string = try vm.heap.newString(str_bytes) };
}

fn bigIntToString(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const bi = Vm.bigIntData(this_val) orelse {
        return vm.throwJsError("TypeError", "BigInt.prototype.toString requires a BigInt");
    };
    var radix: u8 = 10;
    if (args.len > 0 and args[0] != .undefined) {
        const n = try vm.toIntegerOrInfinity(args[0]);
        if (n < 2.0 or n > 36.0) {
            return vm.throwJsError("RangeError", "toString() radix argument must be between 2 and 36");
        }
        radix = @intFromFloat(n);
    }
    return formatBigInt(vm, bi, radix);
}

/// Without ECMA-402 the arguments are reserved and the format is host-defined;
/// this host uses plain decimal digits.
fn bigIntToLocaleString(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const bi = Vm.bigIntData(this_val) orelse {
        return vm.throwJsError("TypeError", "BigInt.prototype.toLocaleString requires a BigInt");
    };
    return formatBigInt(vm, bi, 10);
}

fn bigIntValueOf(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const bi = Vm.bigIntData(this_val) orelse {
        return vm.throwJsError("TypeError", "BigInt.prototype.valueOf requires a BigInt");
    };
    return .{ .bigint = bi };
}

// ---------------------------------------------------------------------------
// AsyncGenerator.prototype
// ---------------------------------------------------------------------------

fn asyncGenNext(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .async_generator) {
        return vm.throwJsError("TypeError", "AsyncGenerator.prototype.next called on incompatible receiver");
    }
    const arg = if (args.len > 0) args[0] else .undefined;
    return try vm.enqueueAsyncGenRequest(this_val.async_generator, .next, arg);
}

fn asyncGenReturn(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .async_generator) {
        return vm.throwJsError("TypeError", "AsyncGenerator.prototype.return called on incompatible receiver");
    }
    const arg = if (args.len > 0) args[0] else .undefined;
    return try vm.enqueueAsyncGenRequest(this_val.async_generator, .return_val, arg);
}

fn asyncGenThrow(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .async_generator) {
        return vm.throwJsError("TypeError", "AsyncGenerator.prototype.throw called on incompatible receiver");
    }
    const arg = if (args.len > 0) args[0] else .undefined;
    return try vm.enqueueAsyncGenRequest(this_val.async_generator, .throw_err, arg);
}

fn asyncGenSelfIterator(_: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    return this_val;
}

// ---------------------------------------------------------------------------
// Cycle-safe bounded `structuredClone`
// ---------------------------------------------------------------------------

const CloneState = struct {
    vm: *Vm,
    seen: std.AutoHashMapUnmanaged(usize, Value) = .empty,
    nodes: usize = 0,
    max_depth: usize = 64,
    max_nodes: usize,
};

fn structuredCloneFn(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const val = if (args.len > 0) args[0] else .undefined;
    var state = CloneState{
        .vm = vm,
        .max_nodes = vm.limits.max_collection_entries,
    };
    defer state.seen.deinit(vm.backing);
    return cloneValue(&state, val, 0);
}

fn cloneValue(state: *CloneState, val: Value, depth: usize) vm_mod.Error!Value {
    const vm = state.vm;
    if (depth > state.max_depth) {
        return vm.throwJsError("RangeError", "structuredClone maximum depth exceeded");
    }
    switch (val) {
        .undefined, .null_val, .bool_val, .number, .string, .bigint => return val,

        .symbol,
        .function,
        .native_fn,
        .promise,
        .proxy,
        .weak_map,
        .weak_set,
        .generator,
        .async_generator,
        .text_encoder,
        .text_decoder,
        .url,
        .url_search_params,
        => return vm.throwJsError("DataCloneError", "Value cannot be cloned"),

        .object => |obj| {
            const key = @intFromPtr(obj);
            if (state.seen.get(key)) |existing| return existing;
            if (state.nodes >= state.max_nodes) return vm.throwJsError("RangeError", "structuredClone node limit exceeded");
            state.nodes += 1;

            // A wrapper is cloned as its primitive, without its own properties.
            if (obj.primitive()) |p| {
                if (p == .symbol) return vm.throwJsError("DataCloneError", "Value cannot be cloned");
                const wrapper = try vm.toObject(p);
                try state.seen.put(vm.backing, key, wrapper);
                return wrapper;
            }

            const cloned = try vm.heap.newObject(vm.object_proto);
            const out_val = Value{ .object = cloned };
            try state.seen.put(vm.backing, key, out_val);

            // Getters inside the graph can change any container being cloned.
            var props = try vm_mod.OwnProps.init(vm, obj);
            defer props.deinit();
            while (props.next()) |prop| {
                if (prop.sym != null) break;
                const cv = try cloneValue(state, try props.read(prop), depth + 1);
                try cloned.set(vm.heap.alloc(), prop.key, cv);
            }
            return out_val;
        },

        .array => |arr| {
            const key = @intFromPtr(arr);
            if (state.seen.get(key)) |existing| return existing;
            if (state.nodes >= state.max_nodes) return vm.throwJsError("RangeError", "structuredClone node limit exceeded");
            state.nodes += 1;

            const cloned = try vm.heap.newArray();
            const out_val = Value{ .array = cloned };
            try state.seen.put(vm.backing, key, out_val);
            const len = arr.items.items.len;
            try cloned.items.ensureTotalCapacity(vm.heap.alloc(), len);
            for (0..len) |i| {
                if (i >= arr.items.items.len or arr.isHole(i)) {
                    try cloned.grow(vm.heap.alloc(), i + 1);
                    continue;
                }
                const ce = try cloneValue(state, try vm.elementAt(arr, i), depth + 1);
                try cloned.items.append(vm.heap.alloc(), ce);
            }
            return out_val;
        },

        .map => |m| {
            const key = @intFromPtr(m);
            if (state.seen.get(key)) |existing| return existing;
            if (state.nodes >= state.max_nodes) return vm.throwJsError("RangeError", "structuredClone node limit exceeded");
            state.nodes += 1;

            const cloned = try vm.heap.newMap();
            const out_val = Value{ .map = cloned };
            try state.seen.put(vm.backing, key, out_val);
            const entries = try vm.backing.dupe(value.MapEntry, m.entries.items);
            defer vm.backing.free(entries);
            for (entries) |e| {
                const ck = try cloneValue(state, e.key, depth + 1);
                const cv = try cloneValue(state, e.val, depth + 1);
                try cloned.set(vm.heap.alloc(), ck, cv);
            }
            return out_val;
        },

        .set => |s| {
            const key = @intFromPtr(s);
            if (state.seen.get(key)) |existing| return existing;
            if (state.nodes >= state.max_nodes) return vm.throwJsError("RangeError", "structuredClone node limit exceeded");
            state.nodes += 1;

            const cloned = try vm.heap.newSet();
            const out_val = Value{ .set = cloned };
            try state.seen.put(vm.backing, key, out_val);
            const items = try vm.backing.dupe(Value, s.items.items);
            defer vm.backing.free(items);
            for (items) |v| {
                const cv = try cloneValue(state, v, depth + 1);
                try cloned.add(vm.heap.alloc(), cv);
            }
            return out_val;
        },

        .regexp => |r| {
            const key = @intFromPtr(r);
            if (state.seen.get(key)) |existing| return existing;
            if (state.nodes >= state.max_nodes) return vm.throwJsError("RangeError", "structuredClone node limit exceeded");
            state.nodes += 1;

            const cloned = vm.heap.newRegExp(r.source, r.flags_str) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                error.HeapLimitExceeded => return error.HeapLimitExceeded,
                error.StringLimitExceeded => return error.StringLimitExceeded,
                error.ArrayBufferLimitExceeded => return error.ArrayBufferLimitExceeded,
                else => return vm.throwJsError("SyntaxError", "Failed to clone RegExp"),
            };
            cloned.last_index = 0;
            const out_val = Value{ .regexp = cloned };
            try state.seen.put(vm.backing, key, out_val);
            return out_val;
        },

        .array_buffer => |ab| {
            const key = @intFromPtr(ab);
            if (state.seen.get(key)) |existing| return existing;
            if (state.nodes >= state.max_nodes) return vm.throwJsError("RangeError", "structuredClone node limit exceeded");
            state.nodes += 1;

            if (ab.detached) return vm.throwJsError("DataCloneError", "An ArrayBuffer is detached and could not be cloned");
            const cloned = try vm.heap.allocArrayBuffer(ab.bytes.len, ab.max_len);
            @memcpy(cloned.bytes, ab.bytes);
            const out_val = Value{ .array_buffer = cloned };
            try state.seen.put(vm.backing, key, out_val);
            return out_val;
        },

        .data_view => |dv| {
            const key = @intFromPtr(dv);
            if (state.seen.get(key)) |existing| return existing;
            if (state.nodes >= state.max_nodes) return vm.throwJsError("RangeError", "structuredClone node limit exceeded");
            state.nodes += 1;

            const cloned_ab = (try cloneValue(state, .{ .array_buffer = dv.buffer }, depth + 1)).array_buffer;
            const cloned = try vm.heap.newDataView(cloned_ab, dv.byte_offset, dv.fixed_length);
            const out_val = Value{ .data_view = cloned };
            try state.seen.put(vm.backing, key, out_val);
            return out_val;
        },

        .typed_array => |ta| {
            const key = @intFromPtr(ta);
            if (state.seen.get(key)) |existing| return existing;
            if (state.nodes >= state.max_nodes) return vm.throwJsError("RangeError", "structuredClone node limit exceeded");
            state.nodes += 1;

            const cloned_ab = (try cloneValue(state, .{ .array_buffer = ta.buffer }, depth + 1)).array_buffer;
            const cloned = try vm.heap.newTypedArray(ta.kind, cloned_ab, ta.byte_offset, ta.fixed_length);
            const out_val = Value{ .typed_array = cloned };
            try state.seen.put(vm.backing, key, out_val);
            return out_val;
        },

        .err => |e| {
            const key = @intFromPtr(e);
            if (state.seen.get(key)) |existing| return existing;
            if (state.nodes >= state.max_nodes) return vm.throwJsError("RangeError", "structuredClone node limit exceeded");
            state.nodes += 1;

            const cloned = try vm.heap.newError(e.name, e.message);
            const out_val = Value{ .err = cloned };
            try state.seen.put(vm.backing, key, out_val);
            if (e.errors) |errs_arr| {
                cloned.errors = (try cloneValue(state, .{ .array = errs_arr }, depth + 1)).array;
            }
            if (e.cause) |c| {
                cloned.cause = try cloneValue(state, c, depth + 1);
            }
            return out_val;
        },
    }
}
