const std = @import("std");
const common = @import("common.zig");
const disposal = @import("../vm/disposal.zig");
const install_fn = @import("install.zig");
const instances = @import("../vm/instances.zig");
const objects = @import("../vm/objects.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Value = value.Value;
const Vm = vm_mod.Vm;
const vmFromOpaque = common.vmFromOpaque;

pub fn install(vm: *Vm) vm_mod.Error!void {
    try install_fn.method(vm, vm.realm.error_proto, "toString", 0, errorToString);
    const classes = .{
        .{ "Error", instances.Intrinsic.error_proto },
        .{ "TypeError", instances.Intrinsic.type_error_proto },
        .{ "RangeError", instances.Intrinsic.range_error_proto },
        .{ "ReferenceError", instances.Intrinsic.reference_error_proto },
        .{ "SyntaxError", instances.Intrinsic.syntax_error_proto },
        .{ "EvalError", instances.Intrinsic.eval_error_proto },
        .{ "URIError", instances.Intrinsic.uri_error_proto },
        .{ "AggregateError", instances.Intrinsic.aggregate_error_proto },
        .{ "SuppressedError", instances.Intrinsic.suppressed_error_proto },
    };
    inline for (classes) |class| {
        const name, const field = class;
        const proto = @field(vm.realm, @tagName(field));
        const length = switch (field) {
            .aggregate_error_proto => 2,
            .suppressed_error_proto => 3,
            else => 1,
        };
        const ctor = try install_fn.constructor(vm, name, length, constructor(name, field), proto);
        try proto.defineHidden(vm.heap.alloc(), "name", .{ .string = try vm.heap.newString(name) });
        try proto.defineHidden(vm.heap.alloc(), "message", .{ .string = try vm.heap.newString("") });
        // The specific constructors inherit from `Error`.
        if (field != .error_proto) {
            ctor.props.?.proto = (try vm.getGlobal("Error")).?.native_fn.props;
        } else try install_fn.method(vm, ctor.props.?, "isError", 1, common.native(isError));
    }
    try install_fn.getter(vm, vm.realm.error_proto, "stack", common.native(getStack));
    _ = try vm.realm.error_proto.defineProperty(vm.heap.alloc(), "stack", .{
        .has_set = true,
        .setter = .{ .native_fn = try vm.heap.newBuiltin("set stack", common.native(setStack), null, 1) },
    });
}

fn isError(_: *Vm, _: Value, args: []const Value) vm_mod.Error!Value {
    return .{ .bool_val = common.arg(args, 0) == .err };
}

fn getStack(vm: *Vm, this_val: Value, _: []const Value) vm_mod.Error!Value {
    if (!this_val.isObjectLike()) return vm.throwJsError("TypeError", "Error.prototype.stack requires an object");
    if (this_val != .err) return .undefined;
    const err = this_val.err;
    // The calls that led to the error are not recorded.
    const text = try std.mem.concat(vm.backing, u8, &.{ err.name, if (err.message.len > 0) ": " else "", err.message });
    defer vm.backing.free(text);
    return .{ .string = try vm.heap.newString(text) };
}

/// Writing `stack` makes it an ordinary property of the error.
fn setStack(vm: *Vm, this_val: Value, args: []const Value) vm_mod.Error!Value {
    const stack = common.arg(args, 0);
    if (!this_val.isObjectLike() or stack != .string) return vm.throwJsError("TypeError", "Error.prototype.stack takes a string");
    if (this_val == .object and this_val.object == vm.realm.error_proto) return vm.throwJsError("TypeError", "Cannot assign to the stack of Error.prototype");
    const key = Value{ .string = try vm.heap.newString("stack") };
    const done = if (try objects.getOwnProperty(vm, this_val, key) == null)
        try vm.createData(this_val, key, stack)
    else
        try vm.setPropertyChecked(this_val, key, stack, this_val);
    return if (done) .undefined else vm.throwJsError("TypeError", "Cannot assign to a read-only property");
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
            // An AggregateError gets the errors first, a SuppressedError the two that it is about.
            const before_message: usize = switch (default) {
                .aggregate_error_proto => 1,
                .suppressed_error_proto => 2,
                else => 0,
            };
            const rest = args[@min(args.len, before_message)..];
            const message = common.arg(rest, 0);
            const text = if (message == .undefined) "" else (try vm.valueToString(message)).bytes;
            const err = try vm.heap.newError(name, text);
            if (default != .suppressed_error_proto) try installErrorCause(vm, err, common.arg(rest, 1));
            if (default == .aggregate_error_proto) {
                const errors = try vm.collectIterable(common.arg(args, 0));
                if (errors.items.items.len > vm.limits.max_collection_entries) return vm.throwJsError("RangeError", "AggregateError errors exceeds collection limit");
                err.errors = errors;
            }
            try instances.setInstanceProto(vm, .{ .err = err }, proto);
            if (message != .undefined and text.len == 0) {
                try (try objects.ensureProps(vm, .{ .err = err })).?.defineHidden(vm.heap.alloc(), "message", .{ .string = try vm.heap.newString("") });
            }
            if (default == .suppressed_error_proto) try disposal.defineSuppressed(vm, .{ .err = err }, common.arg(args, 0), common.arg(args, 1));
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
