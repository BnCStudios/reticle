const std = @import("std");
const Realm = @import("../realm.zig").Realm;
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Error = vm_mod.Error;
const Value = value.Value;
const Vm = vm_mod.Vm;

pub fn throwJsError(self: *Vm, name: []const u8, message: []const u8) Error {
    const e = self.heap.newError(name, message) catch |err| return err;
    if (self.realm.host) |host| if (host.dress_error) |dress| if (self.isUnlistedErrorName(name)) try dress(host.ctx, e);
    self.thrown = .{ .err = e };
    return error.JsException;
}

/// `format` has one place for `text`, which comes from the script and is cut if it is long.
pub fn throwNamedError(self: *Vm, name: []const u8, comptime format: []const u8, text: []const u8) Error {
    var buf: [format.len + 128]u8 = undefined;
    var len = @min(text.len, 128);
    // Never within a character.
    while (len > 0 and len < text.len and text[len] & 0xc0 == 0x80) len -= 1;
    return self.throwJsError(name, std.fmt.bufPrint(&buf, format, .{text[0..len]}) catch unreachable);
}

/// The method that a call is about to look for and that is not there.
pub const Missing = struct {
    /// Where the stack holds the value in its place.
    slot: usize = std.math.maxInt(usize),
    buf: [64]u8 = undefined,
    len: usize = 0,

    pub fn note(self: *Missing, slot: usize, key: Value) void {
        self.slot = std.math.maxInt(usize);
        if (key != .string or key.string.bytes.len > self.buf.len) return;
        self.slot = slot;
        self.len = key.string.bytes.len;
        @memcpy(self.buf[0..self.len], key.string.bytes);
    }
};

pub fn throwUninit(self: *Vm) Error {
    return self.throwJsError("ReferenceError", "Cannot access variable before initialization");
}

/// The prototype of errors with this name. Names of no standard class, such as
/// those of DOM exceptions, belong to plain errors.
pub fn errorProtoForName(self: *const Vm, name: []const u8) *value.JsObject {
    return errorProtoIn(self.realm, name);
}

pub fn errorProtoIn(realm: *const Realm, name: []const u8) *value.JsObject {
    const named = [_]struct { []const u8, *value.JsObject }{
        .{ "TypeError", realm.type_error_proto },
        .{ "RangeError", realm.range_error_proto },
        .{ "ReferenceError", realm.reference_error_proto },
        .{ "SyntaxError", realm.syntax_error_proto },
        .{ "AggregateError", realm.aggregate_error_proto },
        .{ "SuppressedError", realm.suppressed_error_proto },
        .{ "EvalError", realm.eval_error_proto },
        .{ "URIError", realm.uri_error_proto },
    };
    for (named) |class| {
        if (std.mem.eql(u8, name, class[0])) return class[1];
    }
    return realm.error_proto;
}

/// Whether errors with this name need a `name` property of their own.
pub fn isUnlistedErrorName(self: *const Vm, name: []const u8) bool {
    return self.errorProtoForName(name) == self.realm.error_proto and !std.mem.eql(u8, name, "Error");
}

pub noinline fn throwTooDeep(self: *Vm) Error {
    return self.throwJsError("RangeError", "Maximum call stack size exceeded");
}

pub fn throwRestricted(vm_opaque: *anyopaque, _: ?*anyopaque, _: Value, _: []const Value) anyerror!Value {
    const vm: *Vm = @ptrCast(@alignCast(vm_opaque));
    return vm.throwJsError("TypeError", "This property cannot be accessed in strict mode");
}

pub fn mapNativeError(self: *Vm, native: anyerror) Error {
    const err = self.heap.reasonFor(native);
    return switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        error.HeapLimitExceeded => error.HeapLimitExceeded,
        error.StringLimitExceeded => error.StringLimitExceeded,
        error.ArrayBufferLimitExceeded => error.ArrayBufferLimitExceeded,
        error.InstructionLimitExceeded => error.InstructionLimitExceeded,
        error.StackOverflow => self.throwTooDeep(),
        error.StackUnderflow => error.StackUnderflow,
        error.MicrotaskLimitExceeded => error.MicrotaskLimitExceeded,
        error.JsException => error.JsException,
        // An error of the host, for script to catch.
        else => self.throwJsError("Error", @errorName(err)),
    };
}
