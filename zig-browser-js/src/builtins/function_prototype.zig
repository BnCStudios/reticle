//! `Function.prototype`, which is a function itself, and its methods.

const std = @import("std");
const common = @import("common.zig");
const install_fn = @import("install.zig");
const instances = @import("../vm/instances.zig");
const objects = @import("../vm/objects.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Error = vm_mod.Error;
const Value = value.Value;
const Vm = vm_mod.Vm;
const arg = common.arg;
const native = common.native;

pub fn install(vm: *Vm) Error!void {
    const alloc = vm.heap.alloc();
    const proto = vm.function_proto;
    const itself = Value{ .native_fn = try vm.heap.newBuiltin("", native(doNothing), null, 0) };
    itself.native_fn.props = proto;
    (try proto.ensureRare(alloc)).owner = itself;
    // `length` and `name` come first.
    _ = try objects.ensureProps(vm, itself);
    const thrower = Value{ .native_fn = vm.throw_type_error };
    for ([_][]const u8{ "arguments", "caller" }) |name| {
        _ = try proto.defineProperty(alloc, name, .{ .has_get = true, .getter = thrower, .has_set = true, .setter = thrower, .has_configurable = true, .configurable = true });
    }
    try install_fn.method(vm, proto, "apply", 2, native(apply));
    try install_fn.method(vm, proto, "bind", 1, native(bind));
    try install_fn.method(vm, proto, "call", 1, native(call));
    try install_fn.method(vm, proto, "toString", 0, native(toString));
}

fn doNothing(_: *Vm, _: Value, _: []const Value) Error!Value {
    return .undefined;
}

/// ECMA-262 `CreateListFromArrayLike`, as a new array.
pub fn listFromArrayLike(vm: *Vm, val: Value) Error!*value.JsArray {
    return try listOf(vm, val, false);
}

/// `listFromArrayLike` that stops at the first entry that is not a property key.
pub fn keysFromArrayLike(vm: *Vm, val: Value) Error!*value.JsArray {
    return try listOf(vm, val, true);
}

fn listOf(vm: *Vm, val: Value, only_keys: bool) Error!*value.JsArray {
    if (!val.isObjectLike()) return vm.throwJsError("TypeError", "CreateListFromArrayLike called on non-object");
    const out = try vm.heap.newArray();
    if (val == .array and val.array.isDense() and !only_keys) {
        vm.noteElements(val.array.items.items.len);
        try out.items.appendSlice(vm.heap.alloc(), val.array.items.items);
        return out;
    }
    const n = try vm.toIntegerOrInfinity(try vm.getNamed(val, "length"));
    if (n > @as(f64, @floatFromInt(vm.limits.max_collection_entries))) return error.HeapLimitExceeded;
    for (0..value.saturatingInt(usize, n)) |i| {
        if (vm.instruction_count >= vm.limits.max_instructions) return error.InstructionLimitExceeded;
        vm.instruction_count += 1;
        const item = try vm.getProperty(val, common.number(i));
        if (only_keys and item != .string and item != .symbol) return vm.throwJsError("TypeError", "A key is neither a string nor a symbol");
        try out.items.append(vm.heap.alloc(), item);
    }
    return out;
}

fn call(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
    return try vm.callHolding(.{}, this_val, arg(args, 0), args[@min(args.len, 1)..]);
}

fn apply(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
    if (!this_val.isCallable()) return vm.throwJsError("TypeError", "Function.prototype.apply requires a function");
    if (arg(args, 1).isNullish()) return try vm.callHolding(.{}, this_val, arg(args, 0), &.{});
    // The callee can change an array while it still reads its arguments.
    const list = try listFromArrayLike(vm, args[1]);
    return try vm.callHolding(.{}, this_val, args[0], list.items.items);
}

/// The source text of a function written in script, or a text that is not valid
/// source, as the standard asks for.
fn toString(vm: *Vm, this_val: Value, _: []const Value) Error!Value {
    if (!this_val.isCallable()) return vm.throwJsError("TypeError", "Function.prototype.toString requires a function");
    if (this_val == .function) {
        const source = vm.chunks.items[this_val.function.chunk_index].source;
        if (source.len > 0) return .{ .string = try vm.heap.newString(source) };
    }
    const name = switch (this_val) {
        .function => |f| f.name,
        // The name of a bound function is more than an identifier.
        .native_fn => |nf| if (boundTarget(this_val) == null) nf.name else "",
        else => "",
    };
    try vm.chargeText(name.len);
    const text = try std.fmt.allocPrint(vm.backing, "function {s}() {{ [native code] }}", .{name});
    defer vm.backing.free(text);
    return .{ .string = try vm.heap.newString(text) };
}

const BoundFunction = struct {
    itself: *value.JsNativeFn,
    target: Value,
    this_val: Value,
    args: []const Value,
};

fn bind(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
    if (!this_val.isCallable()) return vm.throwJsError("TypeError", "Function.prototype.bind requires a function");
    const alloc = vm.heap.alloc();
    const proto = try objects.getProto(vm, this_val);
    const bound_args = args[@min(args.len, 1)..];
    try vm.chargeElements(bound_args.len);
    var length: f64 = 0;
    if (try objects.getOwnProperty(vm, this_val, .{ .string = try vm.heap.newString("length") }) != null) {
        const target_length = try vm.getNamed(this_val, "length");
        if (target_length == .number) length = @max(try vm.toIntegerOrInfinity(target_length) - @as(f64, @floatFromInt(bound_args.len)), 0);
    }
    const target_name = try vm.getNamed(this_val, "name");
    const name = try std.mem.concat(vm.backing, u8, &.{ "bound ", if (target_name == .string) target_name.string.bytes else "" });
    defer vm.backing.free(name);
    try vm.chargeText(name.len);

    const bound = try alloc.create(BoundFunction);
    const nf = try vm.heap.newClosure(name, callBound, bound, value.saturatingInt(u8, length));
    bound.* = .{ .itself = nf, .target = this_val, .this_val = arg(args, 0), .args = try alloc.dupe(Value, bound_args) };
    nf.is_constructor = this_val.isConstructor();
    const res = Value{ .native_fn = nf };
    if (length > std.math.maxInt(u8)) {
        _ = try (try objects.ensureProps(vm, res)).?.defineProperty(alloc, "length", .readOnly(.{ .number = length }));
    }
    if (proto != vm.function_proto) (try objects.functionProps(vm, res)).proto = proto;
    return res;
}

fn callBound(vm_ptr: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = common.vmFromOpaque(vm_ptr);
    const new_target = instances.takeNewTarget(vm);
    const bound: *const BoundFunction = @ptrCast(@alignCast(ctx.?));
    const all_args = try std.mem.concat(vm.backing, Value, &.{ bound.args, args });
    defer vm.backing.free(all_args);
    try vm.chargeElements(all_args.len);
    if (new_target == .undefined) return try vm.callHolding(.{}, bound.target, bound.this_val, all_args);
    const same = new_target == .native_fn and new_target.native_fn == bound.itself;
    return try vm.constructValueWithNewTarget(bound.target, all_args, if (same) bound.target else new_target);
}

/// What a function made by `bind` calls.
pub fn boundTarget(func: Value) ?Value {
    if (func != .native_fn or func.native_fn.func != &callBound) return null;
    const bound: *const BoundFunction = @ptrCast(@alignCast(func.native_fn.ctx.?));
    return bound.target;
}

pub const hasInstance = native(struct {
    fn call(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
        return .{ .bool_val = try vm.ordinaryHasInstance(this_val, arg(args, 0)) };
    }
}.call);
