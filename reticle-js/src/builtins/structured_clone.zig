const std = @import("std");
const budget = @import("../vm/budget.zig");
const common = @import("common.zig");
const copy_props = @import("../vm/copy_props.zig");
const date = @import("date.zig");
const install_fn = @import("install.zig");
const keyed = @import("keyed.zig");
const lazy = @import("lazy.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Value = value.Value;
const Vm = vm_mod.Vm;
const vmFromOpaque = common.vmFromOpaque;

pub fn install(vm: *Vm) vm_mod.Error!void {
    // Global `structuredClone`
    try install_fn.globalFunction(vm, "structuredClone", 1, structuredCloneFn);
}

const CloneState = struct {
    vm: *Vm,
    seen: std.AutoHashMapUnmanaged(usize, Value) = .empty,
    nodes: usize = 0,
    max_depth: usize = 64,
    max_nodes: usize,
};

pub fn structuredCloneFn(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    return clone(vmFromOpaque(vm_ptr), if (args.len > 0) args[0] else .undefined);
}

pub fn clone(vm: *Vm, val: Value) vm_mod.Error!Value {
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
    try vm.chargeElements(budget.property_cost);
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

            if (date.DateSlot.of(val)) |state_of_date| {
                const copy = try date.DateSlot.create(vm, try lazy.proto(vm, .date_proto), state_of_date.*);
                try state.seen.put(vm.backing, key, copy);
                return copy;
            }
            // The global object belongs to the embedder.
            const is_global = for (vm.realms.items) |realm| {
                if (realm != null and realm.?.global_object == obj) break true;
            } else false;
            if (is_global) return vm.throwJsError("DataCloneError", "Value cannot be cloned");
            if (obj.rare) |rare| if (rare.internal != null) return vm.throwJsError("DataCloneError", "Value cannot be cloned");

            const cloned = try vm.heap.newObject(vm.realm.object_proto);
            const out_val = Value{ .object = cloned };
            try state.seen.put(vm.backing, key, out_val);

            // Getters inside the graph can change any container being cloned.
            var props = try copy_props.OwnProps.init(vm, obj);
            defer props.deinit();
            while (try props.next()) |prop| {
                if (prop.sym != null) break;
                const cv = try cloneValue(state, try props.read(prop), depth + 1);
                try vm.storeProp(cloned, prop.key, cv);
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
            const entries = try m.entries.toSlice(vm.backing);
            defer vm.backing.free(entries);
            for (entries) |e| {
                const ck = try cloneValue(state, e.key, depth + 1);
                const cv = try cloneValue(state, e.val, depth + 1);
                try keyed.put(vm, &cloned.entries, .{ .key = ck, .val = cv }, "Map");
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
            const items = try s.items.toSlice(vm.backing);
            defer vm.backing.free(items);
            for (items) |v| {
                const cv = try cloneValue(state, v, depth + 1);
                try keyed.put(vm, &cloned.items, cv, "Set");
            }
            return out_val;
        },

        .regexp => |r| {
            const key = @intFromPtr(r);
            if (state.seen.get(key)) |existing| return existing;
            if (state.nodes >= state.max_nodes) return vm.throwJsError("RangeError", "structuredClone node limit exceeded");
            state.nodes += 1;

            const cloned = try vm.newRegExp(r.source, r.flags_str);
            const out_val = Value{ .regexp = cloned };
            try state.seen.put(vm.backing, key, out_val);
            return out_val;
        },

        .array_buffer => |ab| {
            const key = @intFromPtr(ab);
            if (state.seen.get(key)) |existing| return existing;
            if (state.nodes >= state.max_nodes) return vm.throwJsError("RangeError", "structuredClone node limit exceeded");
            state.nodes += 1;

            // Only agents that share memory could have it, as with a page that is not isolated.
            if (ab.is_shared) return vm.throwJsError("DataCloneError", "A SharedArrayBuffer could not be cloned");
            if (ab.detached) return vm.throwJsError("DataCloneError", "An ArrayBuffer is detached and could not be cloned");
            try vm.chargeBytes(ab.bytes.len);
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
