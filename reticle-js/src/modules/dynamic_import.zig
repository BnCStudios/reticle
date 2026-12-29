//! `import()`.

const std = @import("std");
const evaluating = @import("evaluating.zig");
const linking = @import("linking.zig");
const loading = @import("loading.zig");
const namespaces = @import("namespaces.zig");
const objects = @import("../vm/objects.zig");
const origins = @import("../vm/origins.zig");
const promises = @import("../vm/promises.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");
const Module = @import("../modules.zig").Module;

const Error = vm_mod.Error;
const JsPromise = value.JsPromise;
const Value = value.Value;
const Vm = vm_mod.Vm;

/// Everything that goes wrong rejects the promise that this returns.
pub fn start(vm: *Vm, referrer: ?*Module, specifier: Value, options: Value, has_phase: bool) Error!Value {
    const promise = try vm.heap.newPromise();
    ask(vm, referrer, specifier, options, has_phase, promise) catch |err| try reject(vm, promise, err);
    return .{ .promise = promise };
}

fn ask(vm: *Vm, referrer: ?*Module, specifier: Value, options: Value, has_phase: bool, promise: *JsPromise) Error!void {
    const text = (try vm.valueToString(specifier)).bytes;
    const attribute_type = try readType(vm, options);
    // Modules of source text have no source object, and none is evaluated late.
    if (has_phase) return vm.throwJsError("SyntaxError", "This kind of import is not supported");
    try loading.ask(vm, .{ .specifier = text, .type = attribute_type, .referrer = referrer, .host = try origins.activeHost(vm), .waiting = .{ .import = promise } });
}

/// The attribute `type` in the second argument.
fn readType(vm: *Vm, options: Value) Error!?[]const u8 {
    if (options == .undefined) return null;
    if (!options.isObjectLike()) return vm.throwJsError("TypeError", "The options of import() must be an object");
    const attributes = try vm.getNamed(options, "with");
    if (attributes == .undefined) return null;
    if (!attributes.isObjectLike()) return vm.throwJsError("TypeError", "Import attributes must be an object");
    const keys = try vm.heap.newArray();
    try objects.enumerableKeys(vm, attributes, keys);
    var found: ?[]const u8 = null;
    var is_known = true;
    var all_strings = true;
    // Every getter runs before the values are checked.
    for (keys.items.items) |key| {
        const val = try vm.getProperty(attributes, key);
        if (val != .string) {
            all_strings = false;
        } else if (std.mem.eql(u8, key.string.bytes, "type")) {
            found = val.string.bytes;
        } else is_known = false;
    }
    if (!all_strings) return vm.throwJsError("TypeError", "The value of an import attribute must be a string");
    if (!is_known) return vm.throwJsError("TypeError", "Unsupported import attribute");
    return found;
}

fn reject(vm: *Vm, promise: *JsPromise, err: Error) Error!void {
    if (err != error.JsException) return err;
    try vm.settlePromise(promise, false, loading.takeThrown(vm));
}

/// An import whose module is there.
const Job = struct { promise: *JsPromise, module: *Module };

/// `ContinueDynamicImport`.
pub fn proceed(vm: *Vm, promise: *JsPromise, result: loading.Loaded) Error!void {
    const module = switch (result) {
        .module => |m| m,
        .failed => |reason| return try vm.settlePromise(promise, false, reason),
    };
    const job = try vm.heap.alloc().create(Job);
    job.* = .{ .promise = promise, .module = module };
    try then(vm, try loading.loadRequested(vm, module), job, linkAndEvaluate, onFailure);
}

/// Call one of two functions with `ctx`, an object of the heap, once `promise` is settled.
pub fn then(vm: *Vm, promise: *JsPromise, ctx: anytype, on_value: value.NativeFnPtr, on_error: value.NativeFnPtr) Error!void {
    try promises.performThen(vm, promise, .{
        .on_fulfilled = .{ .native_fn = try vm.heap.newClosure("", on_value, ctx, 1) },
        .on_rejected = .{ .native_fn = try vm.heap.newClosure("", on_error, ctx, 1) },
        .next_promise = try vm.heap.newPromise(),
    });
}

fn linkAndEvaluate(vm_ptr: *anyopaque, ctx: ?*anyopaque, _: Value, _: []const Value) anyerror!Value {
    const vm: *Vm = @ptrCast(@alignCast(vm_ptr));
    const job: *Job = @ptrCast(@alignCast(ctx.?));
    // Of this function only the job is needed later, which it keeps itself.
    vm.blind -= 1;
    defer vm.blind += 1;
    linking.link(vm, job.module) catch |err| {
        try reject(vm, job.promise, err);
        return .undefined;
    };
    try then(vm, try evaluating.evaluate(vm, job.module), job, onEvaluated, onFailure);
    return .undefined;
}

fn onEvaluated(vm_ptr: *anyopaque, ctx: ?*anyopaque, _: Value, _: []const Value) anyerror!Value {
    const vm: *Vm = @ptrCast(@alignCast(vm_ptr));
    const job: *Job = @ptrCast(@alignCast(ctx.?));
    try vm.resolvePromise(job.promise, .{ .object = try namespaces.namespaceOf(vm, job.module) });
    return .undefined;
}

fn onFailure(vm_ptr: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm: *Vm = @ptrCast(@alignCast(vm_ptr));
    const job: *Job = @ptrCast(@alignCast(ctx.?));
    try vm.settlePromise(job.promise, false, args[0]);
    return .undefined;
}
