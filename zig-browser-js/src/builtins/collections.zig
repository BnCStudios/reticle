const common = @import("common.zig");
const install_fn = @import("install.zig");
const object = @import("object.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Value = value.Value;
const Vm = vm_mod.Vm;
const copy_cost = common.copy_cost;
const insert_cost = common.insert_cost;
const vmFromOpaque = common.vmFromOpaque;

pub fn install(vm: *Vm) vm_mod.Error!void {
    // Map
    try install_fn.method(vm, vm.map_proto, "get", 1, mapGet);
    try install_fn.method(vm, vm.map_proto, "set", 2, mapSet);
    try install_fn.method(vm, vm.map_proto, "has", 1, mapHas);
    try install_fn.method(vm, vm.map_proto, "delete", 1, mapDelete);
    try install_fn.method(vm, vm.map_proto, "clear", 0, mapClear);
    try install_fn.method(vm, vm.map_proto, "forEach", 1, mapForEach);
    try install_fn.method(vm, vm.map_proto, "keys", 0, mapKeys);
    try install_fn.method(vm, vm.map_proto, "values", 0, mapValues);
    try install_fn.method(vm, vm.map_proto, "entries", 0, mapEntries);
    try install_fn.species(vm, try install_fn.constructor(vm, "Map", 0, mapCtor, vm.map_proto));

    // Set
    try install_fn.method(vm, vm.set_proto, "add", 1, setAdd);
    try install_fn.method(vm, vm.set_proto, "has", 1, setHas);
    try install_fn.method(vm, vm.set_proto, "delete", 1, setDelete);
    try install_fn.method(vm, vm.set_proto, "clear", 0, setClear);
    try install_fn.method(vm, vm.set_proto, "forEach", 1, setForEach);
    try install_fn.method(vm, vm.set_proto, "keys", 0, setValues);
    try install_fn.method(vm, vm.set_proto, "values", 0, setValues);
    try install_fn.method(vm, vm.set_proto, "entries", 0, setEntries);
    try install_fn.species(vm, try install_fn.constructor(vm, "Set", 0, setCtor, vm.set_proto));
}

fn mapSetEntryBounded(vm: *Vm, m: *value.JsMap, k: Value, v: Value) vm_mod.Error!void {
    try vm.chargeElements(insert_cost);
    try vm.chargeValueSearch(m.entries.items.len, k);
    m.setBounded(vm.heap.alloc(), k, v, vm.limits.max_collection_entries) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.CollectionLimitExceeded => {
            return vm.throwJsError("RangeError", "Map maximum size exceeded");
        },
    };
}

fn setAddItemBounded(vm: *Vm, s: *value.JsSet, v: Value) vm_mod.Error!void {
    try vm.chargeElements(insert_cost);
    try vm.chargeValueSearch(s.items.items.len, v);
    s.addBounded(vm.heap.alloc(), v, vm.limits.max_collection_entries) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.CollectionLimitExceeded => {
            return vm.throwJsError("RangeError", "Set maximum size exceeded");
        },
    };
}

fn insertMapEntryValue(vm: *Vm, m: *value.JsMap, entry: Value) vm_mod.Error!void {
    switch (entry) {
        .array => |a| {
            const k = if (a.items.items.len > 0) a.items.items[0] else .undefined;
            const v = if (a.items.items.len > 1) a.items.items[1] else .undefined;
            try mapSetEntryBounded(vm, m, k, v);
        },
        .object => |o| {
            try mapSetEntryBounded(vm, m, try object.entryPart(vm, o, "0"), try object.entryPart(vm, o, "1"));
        },
        else => {
            return vm.throwJsError("TypeError", "Iterator value is not an entry object");
        },
    }
}

fn mapCtor(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const m = try vm.heap.newMap();
    if (args.len == 0 or args[0].isNullish()) return .{ .map = m };
    switch (args[0]) {
        .array => |arr| {
            for (arr.items.items) |entry| {
                try insertMapEntryValue(vm, m, entry);
            }
        },
        .map => |other| {
            for (other.entries.items) |e| {
                try mapSetEntryBounded(vm, m, e.key, e.val);
            }
        },
        .set => |s| {
            for (s.items.items) |entry| {
                try insertMapEntryValue(vm, m, entry);
            }
        },
        .url_search_params => |p| {
            for (p.entries.items) |e| {
                const ks = Value{ .string = try vm.heap.newString(e.key) };
                const vs = Value{ .string = try vm.heap.newString(e.val) };
                try mapSetEntryBounded(vm, m, ks, vs);
            }
        },
        else => {
            const collected = try vm.collectIterable(args[0]);
            for (collected.items.items) |entry| {
                try insertMapEntryValue(vm, m, entry);
            }
        },
    }
    return .{ .map = m };
}

fn mapGet(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .map) return vm.throwJsError("TypeError", "Expected Map receiver");
    const k = if (args.len > 0) args[0] else .undefined;
    try vm.chargeValueSearch(this_val.map.entries.items.len, k);
    return this_val.map.get(k) orelse .undefined;
}

fn mapSet(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .map) return vm.throwJsError("TypeError", "Expected Map receiver");
    const k = if (args.len > 0) args[0] else .undefined;
    const v = if (args.len > 1) args[1] else .undefined;
    try mapSetEntryBounded(vm, this_val.map, k, v);
    return this_val;
}

fn mapHas(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .map) return vm.throwJsError("TypeError", "Expected Map receiver");
    const k = if (args.len > 0) args[0] else .undefined;
    try vm.chargeValueSearch(this_val.map.entries.items.len, k);
    return .{ .bool_val = this_val.map.get(k) != null };
}

fn mapDelete(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .map) return vm.throwJsError("TypeError", "Expected Map receiver");
    const k = if (args.len > 0) args[0] else .undefined;
    try vm.chargeValueSearch(this_val.map.entries.items.len, k);
    try vm.chargeBytes(this_val.map.entries.items.len * @sizeOf(value.MapEntry));
    return .{ .bool_val = this_val.map.delete(k) };
}

fn mapClear(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .map) return vm.throwJsError("TypeError", "Expected Map receiver");
    this_val.map.entries.items.len = 0;
    return .undefined;
}

fn mapForEach(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .map) return vm.throwJsError("TypeError", "Expected Map receiver");
    if (args.len == 0 or (args[0] != .function and args[0] != .native_fn)) {
        return vm.throwJsError("TypeError", "Map.prototype.forEach requires a callback");
    }
    const this_arg = if (args.len > 1) args[1] else .undefined;
    var i: usize = 0;
    while (i < this_val.map.entries.items.len) : (i += 1) {
        const e = this_val.map.entries.items[i];
        _ = try vm.callHolding(.{}, args[0], this_arg, &.{ e.val, e.key, this_val });
    }
    return .undefined;
}

fn mapKeys(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .map) return vm.throwJsError("TypeError", "Expected Map receiver");
    const out = try vm.heap.newArray();
    try vm.chargeElements(copy_cost * this_val.map.entries.items.len);
    for (this_val.map.entries.items) |e| try out.items.append(vm.heap.alloc(), e.key);
    return .{ .array = out };
}

fn mapValues(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .map) return vm.throwJsError("TypeError", "Expected Map receiver");
    const out = try vm.heap.newArray();
    try vm.chargeElements(copy_cost * this_val.map.entries.items.len);
    for (this_val.map.entries.items) |e| try out.items.append(vm.heap.alloc(), e.val);
    return .{ .array = out };
}

fn mapEntries(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .map) return vm.throwJsError("TypeError", "Expected Map receiver");
    const out = try vm.heap.newArray();
    for (this_val.map.entries.items) |e| {
        const pair = try vm.heap.newArray();
        try pair.items.append(vm.heap.alloc(), e.key);
        try pair.items.append(vm.heap.alloc(), e.val);
        try out.items.append(vm.heap.alloc(), .{ .array = pair });
    }
    return .{ .array = out };
}

fn setCtor(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const s = try vm.heap.newSet();
    if (args.len == 0 or args[0].isNullish()) return .{ .set = s };
    switch (args[0]) {
        .array => |arr| {
            for (arr.items.items) |it| try setAddItemBounded(vm, s, it);
        },
        .set => |other| {
            for (other.items.items) |it| try setAddItemBounded(vm, s, it);
        },
        .map => |m| {
            for (m.entries.items) |e| {
                const pair = try vm.heap.newArray();
                try pair.items.append(vm.heap.alloc(), e.key);
                try pair.items.append(vm.heap.alloc(), e.val);
                try setAddItemBounded(vm, s, .{ .array = pair });
            }
        },
        .string => |str| {
            var i: usize = 0;
            while (i < str.bytes.len) {
                const end = i + value.string.charLen(str.bytes[i..]);
                try setAddItemBounded(vm, s, .{ .string = try vm.heap.newString(str.bytes[i..end]) });
                i = end;
            }
        },
        .url_search_params => |p| {
            for (p.entries.items) |e| {
                const pair = try vm.heap.newArray();
                try pair.items.append(vm.heap.alloc(), .{ .string = try vm.heap.newString(e.key) });
                try pair.items.append(vm.heap.alloc(), .{ .string = try vm.heap.newString(e.val) });
                try setAddItemBounded(vm, s, .{ .array = pair });
            }
        },
        else => {
            const collected = try vm.collectIterable(args[0]);
            for (collected.items.items) |it| try setAddItemBounded(vm, s, it);
        },
    }
    return .{ .set = s };
}

fn setAdd(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .set) return vm.throwJsError("TypeError", "Expected Set receiver");
    const v = if (args.len > 0) args[0] else .undefined;
    try setAddItemBounded(vm, this_val.set, v);
    return this_val;
}

fn setHas(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .set) return vm.throwJsError("TypeError", "Expected Set receiver");
    const v = if (args.len > 0) args[0] else .undefined;
    try vm.chargeValueSearch(this_val.set.items.items.len, v);
    return .{ .bool_val = this_val.set.has(v) };
}

fn setDelete(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .set) return vm.throwJsError("TypeError", "Expected Set receiver");
    const v = if (args.len > 0) args[0] else .undefined;
    try vm.chargeValueSearch(this_val.set.items.items.len, v);
    try vm.chargeBytes(this_val.set.items.items.len * @sizeOf(Value));
    return .{ .bool_val = this_val.set.delete(v) };
}

fn setClear(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .set) return vm.throwJsError("TypeError", "Expected Set receiver");
    this_val.set.items.items.len = 0;
    return .undefined;
}

fn setForEach(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .set) return vm.throwJsError("TypeError", "Expected Set receiver");
    if (args.len == 0 or (args[0] != .function and args[0] != .native_fn)) {
        return vm.throwJsError("TypeError", "Set.prototype.forEach requires a callback");
    }
    const this_arg = if (args.len > 1) args[1] else .undefined;
    var i: usize = 0;
    while (i < this_val.set.items.items.len) : (i += 1) {
        const it = this_val.set.items.items[i];
        _ = try vm.callHolding(.{}, args[0], this_arg, &.{ it, it, this_val });
    }
    return .undefined;
}

fn setValues(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .set) return vm.throwJsError("TypeError", "Expected Set receiver");
    const out = try vm.heap.newArray();
    try vm.chargeElements(copy_cost * this_val.set.items.items.len);
    for (this_val.set.items.items) |it| try out.items.append(vm.heap.alloc(), it);
    return .{ .array = out };
}

fn setEntries(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .set) return vm.throwJsError("TypeError", "Expected Set receiver");
    const out = try vm.heap.newArray();
    for (this_val.set.items.items) |it| {
        const pair = try vm.heap.newArray();
        try pair.items.append(vm.heap.alloc(), it);
        try pair.items.append(vm.heap.alloc(), it);
        try out.items.append(vm.heap.alloc(), .{ .array = pair });
    }
    return .{ .array = out };
}
