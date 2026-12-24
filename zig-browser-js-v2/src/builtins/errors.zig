const std = @import("std");
const common = @import("common.zig");
const install_fn = @import("install.zig");
const promise = @import("promise.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Value = value.Value;
const Vm = vm_mod.Vm;
const vmFromOpaque = common.vmFromOpaque;

pub fn install(vm: *Vm) vm_mod.Error!void {
    // Error constructors (with prototype chain for instanceof)
    try install_fn.method(vm, vm.error_proto, "toString", 0, errorToString);
    _ = try install_fn.constructor(vm, "Error", 1, errorCtor, vm.error_proto);

    _ = try install_fn.constructor(vm, "TypeError", 1, typeErrorCtor, vm.type_error_proto);

    _ = try install_fn.constructor(vm, "RangeError", 1, rangeErrorCtor, vm.range_error_proto);

    _ = try install_fn.constructor(vm, "ReferenceError", 1, referenceErrorCtor, vm.reference_error_proto);

    _ = try install_fn.constructor(vm, "SyntaxError", 1, syntaxErrorCtor, vm.syntax_error_proto);

    _ = try install_fn.constructor(vm, "EvalError", 1, evalErrorCtor, vm.eval_error_proto);
    _ = try install_fn.constructor(vm, "URIError", 1, uriErrorCtor, vm.uri_error_proto);
    _ = try install_fn.constructor(vm, "AggregateError", 2, aggregateErrorCtor, vm.aggregate_error_proto);

    const error_classes = [_]struct { []const u8, *value.JsObject }{
        .{ "Error", vm.error_proto },
        .{ "TypeError", vm.type_error_proto },
        .{ "RangeError", vm.range_error_proto },
        .{ "ReferenceError", vm.reference_error_proto },
        .{ "SyntaxError", vm.syntax_error_proto },
        .{ "EvalError", vm.eval_error_proto },
        .{ "URIError", vm.uri_error_proto },
        .{ "AggregateError", vm.aggregate_error_proto },
    };
    const error_ctor = vm.getGlobal("Error").?.native_fn;
    for (error_classes) |class| {
        const name, const proto = class;
        try proto.defineHidden(vm.heap.alloc(), "name", .{ .string = try vm.heap.newString(name) });
        try proto.defineHidden(vm.heap.alloc(), "message", .{ .string = try vm.heap.newString("") });
        // The specific constructors inherit from `Error`.
        const ctor = vm.getGlobal(name).?.native_fn;
        if (ctor != error_ctor) ctor.props.?.proto = error_ctor.props;
    }
}

fn installErrorCause(vm: *Vm, err_obj: *value.JsError, opts: Value) vm_mod.Error!void {
    if (!opts.isObjectLike()) return;
    const cause_key = Value{ .string = try vm.heap.newString("cause") };
    if (try vm.hasProperty(opts, cause_key)) {
        err_obj.cause = try vm.getProperty(opts, cause_key);
    }
}

fn makeError(vm: *Vm, name: []const u8, args: []const Value) vm_mod.Error!Value {
    const msg: []const u8 = if (args.len > 0 and args[0] != .undefined)
        (try vm.valueToString(args[0])).bytes
    else
        "";
    const err_obj = try vm.heap.newError(name, msg);
    if (args.len > 1) {
        try installErrorCause(vm, err_obj, args[1]);
    }
    return .{ .err = err_obj };
}

fn errorCtor(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    return makeError(vmFromOpaque(vm_ptr), "Error", args);
}

fn typeErrorCtor(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    return makeError(vmFromOpaque(vm_ptr), "TypeError", args);
}

fn rangeErrorCtor(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    return makeError(vmFromOpaque(vm_ptr), "RangeError", args);
}

fn referenceErrorCtor(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    return makeError(vmFromOpaque(vm_ptr), "ReferenceError", args);
}

fn syntaxErrorCtor(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    return makeError(vmFromOpaque(vm_ptr), "SyntaxError", args);
}

fn evalErrorCtor(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    return makeError(vmFromOpaque(vm_ptr), "EvalError", args);
}

fn uriErrorCtor(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    return makeError(vmFromOpaque(vm_ptr), "URIError", args);
}

fn aggregateErrorCtor(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const iterable = if (args.len > 0) args[0] else .undefined;
    const errors_arr = (try promise.collectIterableToArray(vm, iterable)) orelse {
        return vm.throwJsError("TypeError", "AggregateError errors argument is not iterable");
    };
    if (errors_arr.items.items.len > vm.limits.max_collection_entries) {
        return vm.throwJsError("RangeError", "AggregateError errors exceeds collection limit");
    }
    const msg: []const u8 = if (args.len > 1 and args[1] != .undefined)
        (try vm.valueToString(args[1])).bytes
    else
        "";
    const err_obj = try vm.heap.newAggregateError(errors_arr, msg);
    if (args.len > 2) {
        try installErrorCause(vm, err_obj, args[2]);
    }
    return .{ .err = err_obj };
}

fn errorToString(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (!this_val.isObjectLike()) return vm.throwJsError("TypeError", "Error.prototype.toString requires an object");
    const name_val = try vm.getNamed(this_val, "name");
    const name = if (name_val == .undefined) "Error" else (try vm.valueToString(name_val)).bytes;
    const message_val = try vm.getNamed(this_val, "message");
    const message = if (message_val == .undefined) "" else (try vm.valueToString(message_val)).bytes;
    const sep = if (name.len > 0 and message.len > 0) ": " else "";
    const text = try std.mem.concat(vm.backing, u8, &.{ name, sep, message });
    defer vm.backing.free(text);
    return .{ .string = try vm.heap.newString(text) };
}
