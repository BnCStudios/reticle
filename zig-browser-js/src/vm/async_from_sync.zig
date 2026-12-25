//! ECMA-262 `CreateAsyncFromSyncIterator`: a sync iterator where an async one is
//! needed. Script never sees the object itself.

const promises = @import("promises.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Error = vm_mod.Error;
const JsPromise = value.JsPromise;
const Value = value.Value;
const Vm = vm_mod.Vm;

const Source = struct { iter: Value, next: Value };

const Method = enum { next, @"return", throw };

pub fn create(self: *Vm, iter: Value) Error!Value {
    const alloc = self.heap.alloc();
    const source = try alloc.create(Source);
    source.* = .{ .iter = iter, .next = try self.getNamed(iter, "next") };
    const obj = try self.heap.newObject(null);
    inline for (comptime [_]Method{ .next, .@"return", .throw }) |method| {
        try obj.set(alloc, @tagName(method), .{ .native_fn = try self.heap.newClosure("", caller(method), source, 1) });
    }
    return .{ .object = obj };
}

fn caller(comptime method: Method) value.NativeFnPtr {
    return struct {
        fn call(vm_ptr: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
            const self: *Vm = @ptrCast(@alignCast(vm_ptr));
            const source: *Source = @ptrCast(@alignCast(ctx.?));
            const p = try self.heap.newPromise();
            step(self, source, method, args, p) catch |err| try self.settlePromise(p, false, try promises.caught(self, err));
            return .{ .promise = p };
        }
    }.call;
}

fn step(self: *Vm, source: *Source, method: Method, args: []const Value, p: *JsPromise) Error!void {
    const step_fn = if (method == .next) source.next else try self.getNamed(source.iter, @tagName(method));
    if (method != .next and step_fn.isNullish()) {
        if (method == .@"return") {
            return try self.resolvePromise(p, try self.makeIterResult(if (args.len > 0) args[0] else .undefined, true));
        }
        try close(self, source.iter);
        return self.throwJsError("TypeError", "The iterator does not provide a 'throw' method");
    }
    const res = try self.callValue(step_fn, source.iter, args);
    if (!res.isObjectLike()) return self.throwJsError("TypeError", "Iterator result is not an object");
    const done = (try self.getNamed(res, "done")).isTruthy();
    const val = try self.getNamed(res, "value");
    const closes = !done and method != .@"return";
    const settled = promises.promiseFor(self, val) catch |err| {
        const thrown = try promises.caught(self, err);
        if (closes) try closeAfterThrow(self, source.iter);
        self.thrown = thrown;
        return error.JsException;
    };
    try promises.performThen(self, settled, .{
        .on_fulfilled = .{ .native_fn = try self.heap.newBuiltin("", if (done) result(true) else result(false), null, 1) },
        .on_rejected = if (closes) .{ .native_fn = try self.heap.newClosure("", closeAndThrow, source, 1) } else .undefined,
        .next_promise = p,
    });
}

fn result(comptime done: bool) value.NativeFnPtr {
    return struct {
        fn call(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
            const self: *Vm = @ptrCast(@alignCast(vm_ptr));
            return try self.makeIterResult(args[0], done);
        }
    }.call;
}

fn closeAndThrow(vm_ptr: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const self: *Vm = @ptrCast(@alignCast(vm_ptr));
    const source: *Source = @ptrCast(@alignCast(ctx.?));
    try closeAfterThrow(self, source.iter);
    self.thrown = args[0];
    return error.JsException;
}

/// ECMA-262 `IteratorClose`.
fn close(self: *Vm, iter: Value) Error!void {
    const return_fn = try self.getNamed(iter, "return");
    if (return_fn.isNullish()) return;
    if (!(try self.callValue(return_fn, iter, &.{})).isObjectLike()) {
        return self.throwJsError("TypeError", "Iterator result is not an object");
    }
}

/// What closing throws does not replace what was thrown before.
fn closeAfterThrow(self: *Vm, iter: Value) Error!void {
    close(self, iter) catch |err| {
        _ = try promises.caught(self, err);
    };
}
