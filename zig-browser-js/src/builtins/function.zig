const std = @import("std");
const common = @import("common.zig");
const install_fn = @import("install.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Value = value.Value;
const Vm = vm_mod.Vm;
const vmFromOpaque = common.vmFromOpaque;

pub fn install(vm: *Vm) vm_mod.Error!void {
    // Function constructor and prototype
    _ = try install_fn.constructor(vm, "Function", 1, functionCtor, vm.function_proto);
    try install_fn.method(vm, vm.function_proto, "bind", 1, functionBind);
    try install_fn.method(vm, vm.function_proto, "toString", 0, functionToString);
    _ = try vm.function_proto.defineProperty(vm.heap.alloc(), "name", .readOnly(.{ .string = try vm.heap.newString("") }));
    _ = try vm.function_proto.defineProperty(vm.heap.alloc(), "length", .readOnly(.{ .number = 0 }));
    try install_fn.method(vm, vm.function_proto, "call", 1, functionCall);
    try install_fn.method(vm, vm.function_proto, "apply", 2, functionApply);
}

/// ECMA-262 `CreateListFromArrayLike`, as a new array.
pub fn listFromArrayLike(vm: *Vm, val: Value) vm_mod.Error!*value.JsArray {
    const out = try vm.heap.newArray();
    if (val == .array and val.array.isDense()) {
        vm.noteElements(val.array.items.items.len);
        try out.items.appendSlice(vm.heap.alloc(), val.array.items.items);
        return out;
    }
    const n = try vm.toIntegerOrInfinity(try vm.getNamed(val, "length"));
    if (n > @as(f64, @floatFromInt(vm.limits.max_collection_entries))) return error.HeapLimitExceeded;
    for (0..value.saturatingInt(usize, n)) |i| {
        if (vm.instruction_count >= vm.limits.max_instructions) return error.InstructionLimitExceeded;
        vm.instruction_count += 1;
        try out.items.append(vm.heap.alloc(), try vm.getProperty(val, .{ .number = @floatFromInt(i) }));
    }
    return out;
}

/// `Function("...")` compiles text into code. Pages have no other way to do that
/// here: there is no `eval`, and no policy setting that could allow it.
fn functionCtor(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, _: []const Value) anyerror!Value {
    return vmFromOpaque(vm_ptr).throwJsError("EvalError", "Code generation from strings is not allowed");
}

fn functionToString(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (!this_val.isCallable()) return vm.throwJsError("TypeError", "Function.prototype.toString requires a function");
    if (this_val == .function) {
        const source = vm.chunks.items[this_val.function.chunk_index].source;
        if (source.len > 0) return .{ .string = try vm.heap.newString(source) };
    }
    const name = switch (this_val) {
        .function => |f| f.name,
        .native_fn => |nf| nf.name,
        else => "",
    };
    const text = try std.fmt.allocPrint(vm.backing, "function {s}() {{ [native code] }}", .{name});
    defer vm.backing.free(text);
    return .{ .string = try vm.heap.newString(text) };
}

const BoundFunction = struct {
    target: Value,
    this_val: Value,
    args: []const Value,
};

fn functionBind(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (!this_val.isCallable()) return vm.throwJsError("TypeError", "Function.prototype.bind requires a function");
    const alloc = vm.heap.alloc();
    const bound = try alloc.create(BoundFunction);
    bound.* = .{
        .target = this_val,
        .this_val = if (args.len > 0) args[0] else .undefined,
        .args = if (args.len > 1) try alloc.dupe(Value, args[1..]) else &.{},
    };
    const length = (try vm.getNamed(this_val, "length"));
    const name = try vm.getNamed(this_val, "name");
    const full_name = try std.mem.concat(vm.backing, u8, &.{ "bound ", if (name == .string) name.string.bytes else "" });
    defer vm.backing.free(full_name);
    const nf = try vm.heap.newBuiltin(full_name, callBound, @ptrCast(bound), 0);
    if (length == .number) nf.length = value.saturatingInt(u8, length.number - @as(f64, @floatFromInt(bound.args.len)));
    nf.is_constructor = this_val.isConstructor();
    return .{ .native_fn = nf };
}

/// What a function made by `bind` calls.
pub fn boundTarget(func: Value) ?Value {
    if (func != .native_fn or func.native_fn.func != &callBound) return null;
    const bound: *const BoundFunction = @ptrCast(@alignCast(func.native_fn.ctx.?));
    return bound.target;
}

pub fn functionHasInstance(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    return .{ .bool_val = try vmFromOpaque(vm_ptr).ordinaryHasInstance(this_val, if (args.len > 0) args[0] else .undefined) };
}

fn callBound(vm_ptr: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const bound: *const BoundFunction = @ptrCast(@alignCast(ctx.?));
    const all_args = try std.mem.concat(vm.backing, Value, &.{ bound.args, args });
    defer vm.backing.free(all_args);
    try vm.chargeElements(all_args.len);
    if (vm.in_construct_call) return try vm.constructValue(bound.target, all_args);
    return try vm.callValue(bound.target, bound.this_val, all_args);
}

fn functionCall(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const recv = if (args.len > 0) args[0] else .undefined;
    const call_args = if (args.len > 1) args[1..] else &[_]Value{};
    return try vm.callValue(this_val, recv, call_args);
}

fn functionApply(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const recv = if (args.len > 0) args[0] else .undefined;
    if (args.len <= 1 or args[1].isNullish()) {
        return try vm.callValue(this_val, recv, &.{});
    }
    if (!args[1].isObjectLike()) return vm.throwJsError("TypeError", "CreateListFromArrayLike called on non-object");
    // The callee can change an array while it still reads its arguments.
    const list = try listFromArrayLike(vm, args[1]);
    return try vm.callValue(this_val, recv, list.items.items);
}
