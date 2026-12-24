const std = @import("std");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Error = vm_mod.Error;
const Value = value.Value;
const Vm = vm_mod.Vm;

pub fn throwJsError(self: *Vm, name: []const u8, message: []const u8) Error {
    const e = self.heap.newError(name, message) catch |err| return err;
    self.thrown = .{ .err = e };
    return error.JsException;
}

pub fn throwUninit(self: *Vm) Error {
    return self.throwJsError("ReferenceError", "Cannot access variable before initialization");
}

/// The prototype of errors with this name. Names of no standard class, such as
/// those of DOM exceptions, belong to plain errors.
pub fn errorProtoForName(self: *const Vm, name: []const u8) *value.JsObject {
    const named = [_]struct { []const u8, *value.JsObject }{
        .{ "TypeError", self.type_error_proto },
        .{ "RangeError", self.range_error_proto },
        .{ "ReferenceError", self.reference_error_proto },
        .{ "SyntaxError", self.syntax_error_proto },
        .{ "AggregateError", self.aggregate_error_proto },
        .{ "EvalError", self.eval_error_proto },
        .{ "URIError", self.uri_error_proto },
    };
    for (named) |class| {
        if (std.mem.eql(u8, name, class[0])) return class[1];
    }
    return self.error_proto;
}

/// Whether errors with this name need a `name` property of their own.
pub fn isUnlistedErrorName(self: *const Vm, name: []const u8) bool {
    return self.errorProtoForName(name) == self.error_proto and !std.mem.eql(u8, name, "Error");
}

pub fn throwRestricted(vm_opaque: *anyopaque, _: ?*anyopaque, _: Value, _: []const Value) anyerror!Value {
    const vm: *Vm = @ptrCast(@alignCast(vm_opaque));
    return vm.throwJsError("TypeError", "This property cannot be accessed in strict mode");
}

pub fn mapNativeError(self: *Vm, err: anyerror) Error {
    return switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        error.HeapLimitExceeded => error.HeapLimitExceeded,
        error.StringLimitExceeded => error.StringLimitExceeded,
        error.ArrayBufferLimitExceeded => error.ArrayBufferLimitExceeded,
        error.InstructionLimitExceeded => error.InstructionLimitExceeded,
        error.CallDepthExceeded => error.CallDepthExceeded,
        error.StackOverflow => error.StackOverflow,
        error.StackUnderflow => error.StackUnderflow,
        error.MicrotaskLimitExceeded => error.MicrotaskLimitExceeded,
        error.RegExpBudgetExceeded => error.RegExpBudgetExceeded,
        error.JsException => error.JsException,
        // An error of the host, for script to catch.
        else => self.throwJsError("Error", @errorName(err)),
    };
}
