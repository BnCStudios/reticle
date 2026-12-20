//! ES2020-2024 standard library builtins: BigInt, AsyncGenerator.prototype,
//! Array.prototype change-by-copy methods (toReversed/toSorted/with), and
//! cycle-safe bounded `structuredClone`.

const std = @import("std");
const value = @import("value.zig");
const bigint = @import("bigint.zig");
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

fn addFnStatic(vm: *Vm, fn_obj: *value.JsNativeFn, name: []const u8, func: value.NativeFnPtr) vm_mod.Error!void {
    if (fn_obj.props == null) {
        fn_obj.props = try vm.heap.newObject(vm.object_proto);
    }
    try addNative(vm, fn_obj.props.?, name, func);
}

pub fn install(vm: *Vm) vm_mod.Error!void {
    // BigInt global function + BigInt.prototype
    try addNative(vm, vm.bigint_proto, "toString", bigIntToString);
    try addNative(vm, vm.bigint_proto, "valueOf", bigIntValueOf);

    const bigint_ctor = try vm.heap.newNativeFn("BigInt", bigIntCtor, null);
    bigint_ctor.props = try vm.heap.newObject(vm.object_proto);
    try bigint_ctor.props.?.set(vm.heap.alloc(), "prototype", .{ .object = vm.bigint_proto });
    try addFnStatic(vm, bigint_ctor, "asIntN", bigIntAsIntN);
    try addFnStatic(vm, bigint_ctor, "asUintN", bigIntAsUintN);
    try vm.setGlobal("BigInt", .{ .native_fn = bigint_ctor });

    // AsyncGenerator.prototype
    try addNative(vm, vm.async_generator_proto, "next", asyncGenNext);
    try addNative(vm, vm.async_generator_proto, "return", asyncGenReturn);
    try addNative(vm, vm.async_generator_proto, "throw", asyncGenThrow);
    const async_iter_fn = try vm.heap.newNativeFn("[Symbol.asyncIterator]", asyncGenSelfIterator, null);
    try vm.async_generator_proto.setSymbol(vm.heap.alloc(), vm.sym_async_iterator, .{ .native_fn = async_iter_fn });

    // ES2023 Array.prototype change-by-copy methods
    try addNative(vm, vm.array_proto, "toReversed", arrayToReversed);
    try addNative(vm, vm.array_proto, "toSorted", arrayToSorted);
    try addNative(vm, vm.array_proto, "with", arrayWith);

    // Global `structuredClone`
    const clone_fn = try vm.heap.newNativeFn("structuredClone", structuredCloneFn, null);
    try vm.setGlobal("structuredClone", .{ .native_fn = clone_fn });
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

pub fn valueToBigInt(vm: *Vm, val: Value) vm_mod.Error!Value {
    const max_limbs = vm.heap.limits.max_bigint_limbs;
    switch (val) {
        .bigint => |b| return .{ .bigint = b },
        .bool_val => |b| {
            try vm.heap.countObj();
            const bi = bigint.fromU64(vm.heap.alloc(), if (b) 1 else 0) catch |e| return mapBigIntError(vm, e);
            return .{ .bigint = bi };
        },
        .number => |n| {
            try vm.heap.countObj();
            const bi = bigint.fromF64(vm.heap.alloc(), n, max_limbs) catch |e| return mapBigIntError(vm, e);
            return .{ .bigint = bi };
        },
        .string => |s| {
            try vm.heap.countObj();
            const bi = bigint.parseString(vm.heap.alloc(), vm.backing, s.bytes, max_limbs) catch |e| return mapBigIntError(vm, e);
            return .{ .bigint = bi };
        },
        else => return vm.throwJsError("TypeError", "Cannot convert value to a BigInt"),
    }
}

fn parseBitsArg(vm: *Vm, val: Value) vm_mod.Error!u64 {
    if (val == .bigint) {
        return vm.throwJsError("TypeError", "Cannot convert a BigInt value to a number");
    }
    const n = val.toNumber();
    if (std.math.isNan(n) or n == 0.0) return 0;
    if (n < 0.0 or std.math.isInf(n) or n > 9007199254740991.0) {
        return vm.throwJsError("RangeError", "Invalid bits argument");
    }
    return @intFromFloat(@trunc(n));
}

fn bigIntAsIntN(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const bits = try parseBitsArg(vm, if (args.len > 0) args[0] else .undefined);
    const bi_arg = if (args.len > 1) args[1] else .undefined;
    if (bi_arg != .bigint) return vm.throwJsError("TypeError", "BigInt.asIntN requires a BigInt");
    try vm.heap.countObj();
    const res = bigint.asIntN(vm.heap.alloc(), vm.backing, bits, bi_arg.bigint, vm.heap.limits.max_bigint_limbs) catch |e| {
        return mapBigIntError(vm, e);
    };
    return .{ .bigint = res };
}

fn bigIntAsUintN(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const bits = try parseBitsArg(vm, if (args.len > 0) args[0] else .undefined);
    const bi_arg = if (args.len > 1) args[1] else .undefined;
    if (bi_arg != .bigint) return vm.throwJsError("TypeError", "BigInt.asUintN requires a BigInt");
    try vm.heap.countObj();
    const res = bigint.asUintN(vm.heap.alloc(), vm.backing, bits, bi_arg.bigint, vm.heap.limits.max_bigint_limbs) catch |e| {
        return mapBigIntError(vm, e);
    };
    return .{ .bigint = res };
}

fn bigIntToString(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .bigint) return vm.throwJsError("TypeError", "BigInt.prototype.toString requires a BigInt");
    var radix: u8 = 10;
    if (args.len > 0 and args[0] != .undefined) {
        const rn = args[0].toNumber();
        if (std.math.isNan(rn) or std.math.isInf(rn)) {
            return vm.throwJsError("RangeError", "toString() radix argument must be between 2 and 36");
        }
        const ti = @trunc(rn);
        if (ti < 2.0 or ti > 36.0) {
            return vm.throwJsError("RangeError", "toString() radix argument must be between 2 and 36");
        }
        radix = @intFromFloat(ti);
    }
    const str_bytes = bigint.toString(vm.backing, vm.backing, this_val.bigint, radix) catch |e| {
        return mapBigIntError(vm, e);
    };
    defer vm.backing.free(str_bytes);
    return .{ .string = try vm.heap.newString(str_bytes) };
}

fn bigIntValueOf(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .bigint) return vm.throwJsError("TypeError", "BigInt.prototype.valueOf requires a BigInt");
    return this_val;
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
// ES2023 Array.prototype change-by-copy methods
// ---------------------------------------------------------------------------

fn arrayToReversed(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .array) return vm.throwJsError("TypeError", "Array.prototype.toReversed requires an Array");
    const src = this_val.array.items.items;
    if (src.len > vm.limits.max_collection_entries) {
        return vm.throwJsError("RangeError", "Array exceeds collection limit");
    }
    const out = try vm.heap.newArray();
    try out.items.ensureTotalCapacity(vm.heap.alloc(), src.len);
    var i = src.len;
    while (i > 0) {
        i -= 1;
        out.items.appendAssumeCapacity(src[i]);
    }
    return .{ .array = out };
}

fn arrayToSorted(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .array) return vm.throwJsError("TypeError", "Array.prototype.toSorted requires an Array");
    const cmp_fn: ?Value = if (args.len > 0 and args[0] != .undefined) blk: {
        if (!args[0].isCallable()) {
            return vm.throwJsError("TypeError", "The comparison function must be either a function or undefined");
        }
        break :blk args[0];
    } else null;

    const src = this_val.array.items.items;
    if (src.len > vm.limits.max_collection_entries) {
        return vm.throwJsError("RangeError", "Array exceeds collection limit");
    }
    const out = try vm.heap.newArray();
    try out.items.ensureTotalCapacity(vm.heap.alloc(), src.len);
    for (src) |v| out.items.appendAssumeCapacity(v);

    // Stable insertion sort (bounded by max_instructions via compare calls & item count).
    const items = out.items.items;
    var i: usize = 1;
    while (i < items.len) : (i += 1) {
        const key = items[i];
        var j: usize = i;
        while (j > 0) {
            if (vm.instruction_count >= vm.limits.max_instructions) return error.InstructionLimitExceeded;
            vm.instruction_count += 1;
            const prev = items[j - 1];
            const gt = try compareSortValues(vm, prev, key, cmp_fn);
            if (gt) {
                items[j] = prev;
                j -= 1;
            } else {
                break;
            }
        }
        items[j] = key;
    }
    return .{ .array = out };
}

fn compareSortValues(vm: *Vm, a: Value, b: Value, cmp_fn: ?Value) vm_mod.Error!bool {
    if (a == .undefined and b == .undefined) return false;
    if (a == .undefined) return true;
    if (b == .undefined) return false;
    if (cmp_fn) |cf| {
        const res = try vm.callValue(cf, .undefined, &.{ a, b });
        const n = res.toNumber();
        return !std.math.isNan(n) and n > 0.0;
    }
    const sa = try vm.valueToString(a);
    const sb = try vm.valueToString(b);
    return std.mem.order(u8, sa.bytes, sb.bytes) == .gt;
}

fn arrayWith(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .array) return vm.throwJsError("TypeError", "Array.prototype.with requires an Array");
    const src = this_val.array.items.items;
    if (src.len > vm.limits.max_collection_entries) {
        return vm.throwJsError("RangeError", "Array exceeds collection limit");
    }
    const idx_val = if (args.len > 0) args[0] else .undefined;
    if (idx_val == .bigint) return vm.throwJsError("TypeError", "Cannot convert a BigInt value to a number");
    const raw_f = idx_val.toNumber();
    const rel_i: i64 = if (std.math.isNan(raw_f) or raw_f == 0.0)
        0
    else if (std.math.isInf(raw_f))
        return vm.throwJsError("RangeError", "Invalid index")
    else
        @intFromFloat(@trunc(raw_f));

    const len_i: i64 = @intCast(src.len);
    const actual_i: i64 = if (rel_i < 0) len_i + rel_i else rel_i;
    if (actual_i < 0 or actual_i >= len_i) {
        return vm.throwJsError("RangeError", "Invalid index");
    }
    const actual: usize = @intCast(actual_i);
    const replacement = if (args.len > 1) args[1] else .undefined;

    const out = try vm.heap.newArray();
    try out.items.ensureTotalCapacity(vm.heap.alloc(), src.len);
    for (src, 0..) |v, idx| {
        out.items.appendAssumeCapacity(if (idx == actual) replacement else v);
    }
    return .{ .array = out };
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

            const cloned = try vm.heap.newObject(vm.object_proto);
            const out_val = Value{ .object = cloned };
            try state.seen.put(vm.backing, key, out_val);

            for (obj.props.items) |prop| {
                if (!prop.enumerable) continue;
                const v = if (prop.getter) |g|
                    try vm.callValue(g, val, &.{})
                else
                    prop.val;
                const cv = try cloneValue(state, v, depth + 1);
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
            try cloned.items.ensureTotalCapacity(vm.heap.alloc(), arr.items.items.len);
            for (arr.items.items) |elem| {
                const ce = try cloneValue(state, elem, depth + 1);
                cloned.items.appendAssumeCapacity(ce);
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
            for (m.entries.items) |e| {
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
            for (s.items.items) |v| {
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

            const cloned = try vm.heap.newArrayBuffer(ab.bytes.len);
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
            const cloned = try vm.heap.newDataView(cloned_ab, dv.byte_offset, dv.byte_length);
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
            const cloned = try vm.heap.newTypedArray(ta.kind, cloned_ab, ta.byte_offset, ta.length);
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
