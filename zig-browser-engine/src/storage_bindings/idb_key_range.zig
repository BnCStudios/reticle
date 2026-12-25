const std = @import("std");
const storage_mod = @import("storage");
const js_mod = @import("js");
const host_mod = @import("host.zig");

const Value = js_mod.Value;
const Vm = js_mod.vm.Vm;
const StorageBindingsHost = host_mod.StorageBindingsHost;
const addHostMethod = host_mod.addHostMethod;
const hostFromCtx = host_mod.hostFromCtx;
const vmFromOpaque = host_mod.vmFromOpaque;

pub fn install(host: *StorageBindingsHost) !void {
    const vm = &host.js.inner;
    const kr_proto = try vm.heap.newObject(vm.object_proto);
    try addHostMethod(vm, kr_proto, "includes", host, jsIdbKeyRangeIncludes);
    host.idb_key_range_proto = kr_proto;

    const kr_ctor = try vm.heap.newObject(vm.object_proto);
    try addHostMethod(vm, kr_ctor, "only", host, jsIdbKeyRangeOnly);
    try addHostMethod(vm, kr_ctor, "lowerBound", host, jsIdbKeyRangeLowerBound);
    try addHostMethod(vm, kr_ctor, "upperBound", host, jsIdbKeyRangeUpperBound);
    try addHostMethod(vm, kr_ctor, "bound", host, jsIdbKeyRangeBound);
    try vm.setGlobal("IDBKeyRange", .{ .object = kr_ctor });
}

pub fn jsValueToIdbKey(val: Value) ?storage_mod.IdbKey {
    return switch (val) {
        .number => |n| if (std.math.isFinite(n)) .{ .number = n } else null,
        .string => |s| .{ .string = s.bytes },
        else => null,
    };
}

pub fn idbKeyToJsValue(vm: *Vm, key: storage_mod.IdbKey) !Value {
    return switch (key) {
        .number => |n| .{ .number = n },
        .string => |s| .{ .string = try vm.heap.newString(s) },
        .binary => |b| .{ .string = try vm.heap.newString(b) },
        .array => |items| blk: {
            const arr = try vm.heap.newArray();
            const ha = vm.heap.alloc();
            for (items) |it| {
                try arr.items.append(ha, try idbKeyToJsValue(vm, it));
            }
            break :blk .{ .array = arr };
        },
    };
}

pub fn extractIdbKeyRange(val: Value) ?storage_mod.IdbKeyRange {
    if (val == .object) {
        if (val.object.getOwn("__zbe_idb_kr")) |tag| {
            if (tag == .bool_val and tag.bool_val) {
                const lower = if (val.object.getOwn("lower")) |lv| jsValueToIdbKey(lv) else null;
                const upper = if (val.object.getOwn("upper")) |uv| jsValueToIdbKey(uv) else null;
                const lower_open = if (val.object.getOwn("lowerOpen")) |v| v.isTruthy() else false;
                const upper_open = if (val.object.getOwn("upperOpen")) |v| v.isTruthy() else false;
                return .{
                    .lower = lower,
                    .upper = upper,
                    .lower_open = lower_open,
                    .upper_open = upper_open,
                };
            }
        }
    }
    if (jsValueToIdbKey(val)) |k| {
        return storage_mod.IdbKeyRange.only(k) catch null;
    }
    return null;
}

/// The range of an optional argument, null when it is not given.
pub fn optionalRange(vm: *Vm, args: []const Value) !?storage_mod.IdbKeyRange {
    if (args.len == 0 or args[0] == .undefined or args[0] == .null_val) return null;
    return extractIdbKeyRange(args[0]) orelse vm.throwJsError("DataError", "Invalid key or key range");
}

fn makeJsKeyRange(
    vm: *Vm,
    host: *StorageBindingsHost,
    lower: Value,
    upper: Value,
    lower_open: bool,
    upper_open: bool,
) !Value {
    const ha = vm.heap.alloc();
    const obj = try vm.heap.newObject(host.idb_key_range_proto orelse vm.object_proto);
    try obj.set(ha, "__zbe_idb_kr", .{ .bool_val = true });
    try obj.set(ha, "lower", lower);
    try obj.set(ha, "upper", upper);
    try obj.set(ha, "lowerOpen", .{ .bool_val = lower_open });
    try obj.set(ha, "upperOpen", .{ .bool_val = upper_open });
    return .{ .object = obj };
}

fn jsIdbKeyRangeOnly(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    if (args.len == 0 or jsValueToIdbKey(args[0]) == null) {
        return vm.throwJsError("DataError", "Invalid IDBKeyRange.only key");
    }
    return makeJsKeyRange(vm, host, args[0], args[0], false, false);
}

fn jsIdbKeyRangeLowerBound(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    if (args.len == 0 or jsValueToIdbKey(args[0]) == null) {
        return vm.throwJsError("DataError", "Invalid IDBKeyRange.lowerBound key");
    }
    const open = if (args.len > 1) args[1].isTruthy() else false;
    return makeJsKeyRange(vm, host, args[0], .undefined, open, true);
}

fn jsIdbKeyRangeUpperBound(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    if (args.len == 0 or jsValueToIdbKey(args[0]) == null) {
        return vm.throwJsError("DataError", "Invalid IDBKeyRange.upperBound key");
    }
    const open = if (args.len > 1) args[1].isTruthy() else false;
    return makeJsKeyRange(vm, host, .undefined, args[0], true, open);
}

fn jsIdbKeyRangeBound(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    if (args.len < 2 or jsValueToIdbKey(args[0]) == null or jsValueToIdbKey(args[1]) == null) {
        return vm.throwJsError("DataError", "Invalid IDBKeyRange.bound keys");
    }
    const lo = if (args.len > 2) args[2].isTruthy() else false;
    const uo = if (args.len > 3) args[3].isTruthy() else false;
    return makeJsKeyRange(vm, host, args[0], args[1], lo, uo);
}

fn jsIdbKeyRangeIncludes(_: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    if (args.len == 0) return .{ .bool_val = false };
    const range = extractIdbKeyRange(this_val) orelse return .{ .bool_val = false };
    const key = jsValueToIdbKey(args[0]) orelse return .{ .bool_val = false };
    return .{ .bool_val = range.includes(key) };
}
