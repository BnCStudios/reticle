//! Host functions whose engine failures script cannot hide. The VM turns most errors of the host into
//! exceptions, which script may catch, so the dispatch in progress is told about them here.

const js_mod = @import("js");

const Value = js_mod.Value;

/// How a set of bindings tells the bridge that the engine failed.
pub const FailureSink = struct {
    ctx: ?*anyopaque = null,
    note_fn: ?*const fn (?*anyopaque, anyerror) void = null,
};

/// The state in `Slot` of the object that a method was called on. As in Chrome, any other object
/// makes the method throw.
pub fn receiver(vm: *js_mod.vm.Vm, comptime Slot: type, this_val: Value) !@TypeOf(Slot.of(this_val).?) {
    return Slot.of(this_val) orelse vm.throwJsError("TypeError", "Illegal invocation");
}

/// `func` as the VM calls it for a `Host` that has a `failures: FailureSink`.
pub fn guarded(comptime Host: type, comptime func: js_mod.NativeFnPtr) js_mod.NativeFnPtr {
    return struct {
        fn call(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
            return func(vm_p, ctx, this_val, args) catch |err| {
                const host: *const Host = @ptrCast(@alignCast(ctx.?));
                if (host.failures.note_fn) |note| note(host.failures.ctx, err);
                return err;
            };
        }
    }.call;
}
