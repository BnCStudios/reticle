const std = @import("std");
const common = @import("common.zig");
const install_fn = @import("install.zig");
const instances = @import("../vm/instances.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Value = value.Value;
const Vm = vm_mod.Vm;
const vmFromOpaque = common.vmFromOpaque;

pub fn install(vm: *Vm) vm_mod.Error!void {
    try install_fn.method(vm, vm.error_proto, "toString", 0, errorToString);
    const classes = .{
        .{ "Error", instances.Intrinsic.error_proto },
        .{ "TypeError", instances.Intrinsic.type_error_proto },
        .{ "RangeError", instances.Intrinsic.range_error_proto },
        .{ "ReferenceError", instances.Intrinsic.reference_error_proto },
        .{ "SyntaxError", instances.Intrinsic.syntax_error_proto },
        .{ "EvalError", instances.Intrinsic.eval_error_proto },
        .{ "URIError", instances.Intrinsic.uri_error_proto },
        .{ "AggregateError", instances.Intrinsic.aggregate_error_proto },
    };
    inline for (classes) |class| {
        const name, const field = class;
        const proto = @field(vm, @tagName(field));
        const length = if (field == .aggregate_error_proto) 2 else 1;
        const ctor = try install_fn.constructor(vm, name, length, constructor(name, field), proto);
        try proto.defineHidden(vm.heap.alloc(), "name", .{ .string = try vm.heap.newString(name) });
        try proto.defineHidden(vm.heap.alloc(), "message", .{ .string = try vm.heap.newString("") });
        // The specific constructors inherit from `Error`.
        if (field != .error_proto) ctor.props.?.proto = vm.getGlobal("Error").?.native_fn.props;
    }
}

fn installErrorCause(vm: *Vm, err_obj: *value.JsError, opts: Value) vm_mod.Error!void {
    if (!opts.isObjectLike()) return;
    const cause_key = Value{ .string = try vm.heap.newString("cause") };
    if (try vm.hasProperty(opts, cause_key)) {
        err_obj.cause = try vm.getProperty(opts, cause_key);
    }
}

fn constructor(comptime name: []const u8, comptime default: instances.Intrinsic) value.NativeFnPtr {
    return common.native(struct {
        fn call(vm: *Vm, _: Value, args: []const Value) vm_mod.Error!Value {
            const proto = try instances.instanceProto(vm, instances.takeNewTarget(vm), default);
            // An AggregateError gets the errors first.
            const rest = if (default == .aggregate_error_proto) args[@min(args.len, 1)..] else args;
            const message = common.arg(rest, 0);
            const text = if (message == .undefined) "" else (try vm.valueToString(message)).bytes;
            const err = try vm.heap.newError(name, text);
            try installErrorCause(vm, err, common.arg(rest, 1));
            if (default == .aggregate_error_proto) {
                const errors = try vm.collectIterable(common.arg(args, 0));
                if (errors.items.items.len > vm.limits.max_collection_entries) return vm.throwJsError("RangeError", "AggregateError errors exceeds collection limit");
                err.errors = errors;
            }
            try instances.setInstanceProto(vm, .{ .err = err }, proto);
            return .{ .err = err };
        }
    }.call);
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
