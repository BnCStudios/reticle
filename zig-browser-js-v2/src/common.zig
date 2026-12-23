//! Steps that the array, typed array and buffer built-ins share.

const std = @import("std");
const value = @import("value.zig");
const vm_mod = @import("vm.zig");

const Error = vm_mod.Error;
const Value = value.Value;
const Vm = vm_mod.Vm;

pub const Method = fn (*Vm, Value, []const Value) Error!Value;

pub fn native(comptime method: Method) value.NativeFnPtr {
    return &struct {
        fn call(vm: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
            return try method(@ptrCast(@alignCast(vm)), this_val, args);
        }
    }.call;
}

pub fn arg(args: []const Value, i: usize) Value {
    return if (i < args.len) args[i] else .undefined;
}

pub fn number(n: usize) Value {
    return .{ .number = @floatFromInt(n) };
}

pub fn getNamed(vm: *Vm, obj: Value, name: []const u8) Error!Value {
    return try vm.getNamed(obj, name);
}

/// An index argument that counts from the end when negative, within 0...len.
pub fn relative(vm: *Vm, val: Value, len: usize, default: usize) Error!usize {
    if (val == .undefined) return default;
    const n = try vm.toIntegerOrInfinity(val);
    const end: f64 = @floatFromInt(len);
    return @intFromFloat(if (n < 0) @max(end + n, 0) else @min(n, end));
}

/// An index argument that counts from the end when negative; null when it is not
/// that of an element.
pub fn elementIndex(vm: *Vm, val: Value, len: usize) Error!?usize {
    const n = try vm.toIntegerOrInfinity(val);
    const end: f64 = @floatFromInt(len);
    const i = if (n < 0) end + n else n;
    return if (i < 0 or i >= end) null else @intFromFloat(i);
}

pub fn callbackArg(vm: *Vm, args: []const Value) Error!Value {
    const callback = arg(args, 0);
    if (!callback.isCallable()) return vm.throwJsError("TypeError", "Callback is not a function");
    return callback;
}

/// The comparison function given to a sorting method, if there is one.
pub fn comparator(vm: *Vm, args: []const Value) Error!?Value {
    const compare = arg(args, 0);
    if (compare == .undefined) return null;
    if (!compare.isCallable()) return vm.throwJsError("TypeError", "Comparison is not a function");
    return compare;
}

/// `@@species` of a constructor, or null when the default is meant.
pub fn speciesOf(vm: *Vm, ctor: Value) Error!?Value {
    const species = try vm.getSymbolProperty(ctor, vm.sym_species);
    if (species.isNullish()) return null;
    if (!species.isConstructor()) return vm.throwJsError("TypeError", "Symbol.species is not a constructor");
    return species;
}

/// A stable merge sort. `context.outOfOrder(a, b)` tells whether `b` must come
/// before `a`, which now precedes it. Both slices have the same length; the result
/// ends up in `items`.
pub fn mergeSort(comptime T: type, items: []T, scratch: []T, context: anytype) Error!void {
    var from = items;
    var to = scratch;
    var width: usize = 1;
    while (width < items.len) : (width *= 2) {
        var start: usize = 0;
        while (start < items.len) : (start += 2 * width) {
            const middle = @min(start + width, items.len);
            const end = @min(start + 2 * width, items.len);
            // Halves that are in order stay as they are, so sorted input takes one
            // comparison per element.
            if (middle == end or !try context.outOfOrder(from[middle - 1], from[middle])) {
                @memcpy(to[start..end], from[start..end]);
                continue;
            }
            if (width == 1) {
                to[start] = from[middle];
                to[middle] = from[start];
                continue;
            }
            var left = start;
            var right = middle;
            for (to[start..end]) |*out| {
                const take_right = left == middle or
                    (right < end and try context.outOfOrder(from[left], from[right]));
                const pos = if (take_right) &right else &left;
                out.* = from[pos.*];
                pos.* += 1;
            }
        }
        std.mem.swap([]T, &from, &to);
    }
    if (from.ptr != items.ptr) @memcpy(items, from);
}
