const std = @import("std");
const storage_mod = @import("storage");
const js_mod = @import("js");
const guard = @import("../guard.zig");
const host_mod = @import("host.zig");

const Value = js_mod.Value;
const Vm = js_mod.vm.Vm;
const StorageBindingsHost = host_mod.StorageBindingsHost;
const addHostMethod = host_mod.addHostMethod;
const hostFromCtx = host_mod.hostFromCtx;
const vmFromOpaque = host_mod.vmFromOpaque;

/// The bounds are keys, or undefined where there is none.
const Range = struct { lower: Value, upper: Value, lower_open: bool, upper_open: bool };
const Ranges = js_mod.Slot(Range, "IDBKeyRange");

pub fn install(host: *StorageBindingsHost) !void {
    const vm = &host.js.inner;
    const kr_proto = try vm.heap.newObject(vm.realm.object_proto);
    try addHostMethod(vm, kr_proto, "includes", host, jsIdbKeyRangeIncludes);
    host.idb_key_range_proto = kr_proto;

    const kr_ctor = try vm.heap.newObject(vm.realm.object_proto);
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

/// The range that `val` stands for, or that of only the key `val`.
pub fn extractIdbKeyRange(val: Value) ?storage_mod.IdbKeyRange {
    if (Ranges.of(val)) |range| return boundsOf(range);
    return storage_mod.IdbKeyRange.only(jsValueToIdbKey(val) orelse return null) catch null;
}

fn boundsOf(range: *const Range) storage_mod.IdbKeyRange {
    return .{
        .lower = jsValueToIdbKey(range.lower),
        .upper = jsValueToIdbKey(range.upper),
        .lower_open = range.lower_open,
        .upper_open = range.upper_open,
    };
}

/// The range of an optional argument, null when it is not given.
pub fn optionalRange(vm: *Vm, args: []const Value) !?storage_mod.IdbKeyRange {
    if (args.len == 0 or args[0] == .undefined or args[0] == .null_val) return null;
    return extractIdbKeyRange(args[0]) orelse vm.throwJsError("DataError", "Invalid key or key range");
}

fn makeJsKeyRange(vm: *Vm, host: *StorageBindingsHost, range: Range) !Value {
    const ha = vm.heap.alloc();
    const made = try Ranges.create(vm, host.idb_key_range_proto orelse vm.realm.object_proto, range);
    try made.object.set(ha, "lower", range.lower);
    try made.object.set(ha, "upper", range.upper);
    try made.object.set(ha, "lowerOpen", .{ .bool_val = range.lower_open });
    try made.object.set(ha, "upperOpen", .{ .bool_val = range.upper_open });
    return made;
}

fn jsIdbKeyRangeOnly(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    if (args.len == 0 or jsValueToIdbKey(args[0]) == null) {
        return vm.throwJsError("DataError", "Invalid IDBKeyRange.only key");
    }
    return makeJsKeyRange(vm, host, .{ .lower = args[0], .upper = args[0], .lower_open = false, .upper_open = false });
}

fn jsIdbKeyRangeLowerBound(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    if (args.len == 0 or jsValueToIdbKey(args[0]) == null) {
        return vm.throwJsError("DataError", "Invalid IDBKeyRange.lowerBound key");
    }
    const open = if (args.len > 1) args[1].isTruthy() else false;
    return makeJsKeyRange(vm, host, .{ .lower = args[0], .upper = .undefined, .lower_open = open, .upper_open = true });
}

fn jsIdbKeyRangeUpperBound(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    if (args.len == 0 or jsValueToIdbKey(args[0]) == null) {
        return vm.throwJsError("DataError", "Invalid IDBKeyRange.upperBound key");
    }
    const open = if (args.len > 1) args[1].isTruthy() else false;
    return makeJsKeyRange(vm, host, .{ .lower = .undefined, .upper = args[0], .lower_open = true, .upper_open = open });
}

fn jsIdbKeyRangeBound(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    if (args.len < 2 or jsValueToIdbKey(args[0]) == null or jsValueToIdbKey(args[1]) == null) {
        return vm.throwJsError("DataError", "Invalid IDBKeyRange.bound keys");
    }
    const lo = if (args.len > 2) args[2].isTruthy() else false;
    const uo = if (args.len > 3) args[3].isTruthy() else false;
    return makeJsKeyRange(vm, host, .{ .lower = args[0], .upper = args[1], .lower_open = lo, .upper_open = uo });
}

fn jsIdbKeyRangeIncludes(vm_p: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const range = try guard.receiver(vm, Ranges, this_val);
    if (args.len == 0) return vm.throwJsError("TypeError", "includes requires a key");
    const key = jsValueToIdbKey(args[0]) orelse return vm.throwJsError("DataError", "Invalid key");
    return .{ .bool_val = boundsOf(range).includes(key) };
}
