//! What the most called functions do for the usual arguments; `JsNativeFn.quick`.

const std = @import("std");
const arrays = @import("arrays.zig");
const common = @import("common.zig");
const value = @import("../value.zig");

const Value = value.Value;
const Quick = *const fn (vm: *anyopaque, this: Value, args: []const Value) ?Value;

/// Give the method `name` of `obj`, which is there, a quick way.
pub fn install(obj: *value.JsObject, name: []const u8, func: Quick) void {
    obj.getOwn(name).?.native_fn.quick = func;
}

/// A function of one number.
pub fn unary(comptime func: fn (f64) f64) Quick {
    return struct {
        fn call(_: *anyopaque, _: Value, args: []const Value) ?Value {
            if (args.len == 0 or args[0] != .number) return null;
            return .{ .number = func(args[0].number) };
        }
    }.call;
}

/// A function of two numbers.
pub fn binary(comptime func: fn (f64, f64) f64) Quick {
    return struct {
        fn call(_: *anyopaque, _: Value, args: []const Value) ?Value {
            if (args.len != 2 or args[0] != .number or args[1] != .number) return null;
            return .{ .number = func(args[0].number, args[1].number) };
        }
    }.call;
}

pub fn charCodeAt(_: *anyopaque, this: Value, args: []const Value) ?Value {
    return common.number(unitAt(this, args) orelse return null);
}

pub fn charAt(vm: *anyopaque, this: Value, args: []const Value) ?Value {
    return common.vmFromOpaque(vm).heap.knownChar(unitAt(this, args) orelse return null);
}

pub fn fromCharCode(vm: *anyopaque, _: Value, args: []const Value) ?Value {
    if (args.len != 1 or args[0] != .number) return null;
    const n = args[0].number;
    return if (n >= 0 and n < 256) common.vmFromOpaque(vm).heap.knownChar(@intFromFloat(n)) else null;
}

/// The unit that `args` ask for, if the string `this` has it.
fn unitAt(this: Value, args: []const Value) ?u16 {
    if (this != .string or args.len == 0 or args[0] != .number) return null;
    const n = args[0].number;
    if (!(n >= 0 and n < @as(f64, @floatFromInt(this.string.len)))) return null;
    const i: usize = @intFromFloat(n);
    if (this.string.isAscii()) return this.string.bytes[i];
    return if (this.string.wide) |wide| wide[i] else null;
}

/// While there is room for one more.
pub fn push(vm: *anyopaque, this: Value, args: []const Value) ?Value {
    if (args.len != 1 or !arrays.isPlain(this)) return null;
    const items = &this.array.items;
    if (items.items.len == items.capacity or items.items.len >= common.vmFromOpaque(vm).limits.heap.max_heap_objects) return null;
    items.appendAssumeCapacity(args[0]);
    return common.number(items.items.len);
}

pub fn pop(_: *anyopaque, this: Value, _: []const Value) ?Value {
    return if (arrays.isPlain(this)) this.array.items.pop() orelse .undefined else null;
}
