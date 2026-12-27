//! `Promise` and its methods. The jobs are in `vm/promises.zig`.

const common = @import("common.zig");
const install_fn = @import("install.zig");
const instances = @import("../vm/instances.zig");
const objects = @import("../vm/objects.zig");
const promises = @import("../vm/promises.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Error = vm_mod.Error;
const Value = value.Value;
const Vm = vm_mod.Vm;
const arg = common.arg;
const native = common.native;
const vmFromOpaque = common.vmFromOpaque;

pub fn install(vm: *Vm) Error!void {
    try install_fn.method(vm, vm.realm.promise_proto, "then", 2, native(then));
    try install_fn.method(vm, vm.realm.promise_proto, "catch", 1, native(catchMethod));
    try install_fn.method(vm, vm.realm.promise_proto, "finally", 1, native(finally));
    try install_fn.toStringTag(vm, vm.realm.promise_proto, "Promise");
    const ctor = try install_fn.constructor(vm, "Promise", 1, native(construct), vm.realm.promise_proto);
    vm.realm.promise_ctor = ctor;
    const statics = try install_fn.statics(vm, ctor);
    try install_fn.method(vm, statics, "all", 1, native(Combinator(.all).call));
    try install_fn.method(vm, statics, "allKeyed", 1, native(Combinator(.all_keyed).call));
    try install_fn.method(vm, statics, "allSettled", 1, native(Combinator(.all_settled).call));
    try install_fn.method(vm, statics, "allSettledKeyed", 1, native(Combinator(.all_settled_keyed).call));
    try install_fn.method(vm, statics, "any", 1, native(Combinator(.any).call));
    try install_fn.method(vm, statics, "race", 1, native(Combinator(.race).call));
    try install_fn.method(vm, statics, "reject", 1, native(reject));
    try install_fn.method(vm, statics, "resolve", 1, native(resolve));
    try install_fn.method(vm, statics, "try", 1, native(tryMethod));
    try install_fn.method(vm, statics, "withResolvers", 0, native(withResolvers));
    try install_fn.species(vm, ctor);
}

/// A promise and the functions that decide it. For the `Promise` of the engine
/// itself the functions are made only where something can call them.
const Capability = struct {
    promise: Value,
    resolve: Value = .undefined,
    reject: Value = .undefined,

    fn settle(self: Capability, vm: *Vm, fulfilled: bool, val: Value) Error!void {
        if (self.resolve != .undefined) {
            _ = try vm.callValue(if (fulfilled) self.resolve else self.reject, .undefined, &.{val});
        } else if (fulfilled) {
            try vm.resolvePromise(self.promise.promise, val);
        } else {
            try vm.settlePromise(self.promise.promise, false, val);
        }
    }
};

fn isIntrinsic(vm: *const Vm, ctor: Value) bool {
    return ctor == .native_fn and ctor.native_fn == vm.realm.promise_ctor;
}

/// ECMA-262 `NewPromiseCapability`.
fn newCapability(vm: *Vm, ctor: Value) Error!Capability {
    if (isIntrinsic(vm, ctor)) return .{ .promise = .{ .promise = try vm.heap.newPromise() } };
    if (!ctor.isConstructor()) return vm.throwJsError("TypeError", "Value is not a constructor");
    const got = try vm.heap.alloc().create(Executor);
    got.* = .{};
    const executor = try vm.heap.newClosure("", executorCalled, got, 2);
    const promise = try vm.constructValue(ctor, &.{.{ .native_fn = executor }});
    if (!got.resolve.isCallable() or !got.reject.isCallable()) return vm.throwJsError("TypeError", "The constructor gave no functions to resolve and reject");
    return .{ .promise = promise, .resolve = got.resolve, .reject = got.reject };
}

/// `newCapability` with functions that script can get.
fn newOpenCapability(vm: *Vm, ctor: Value) Error!Capability {
    var cap = try newCapability(vm, ctor);
    if (cap.resolve != .undefined) return cap;
    const made = try promises.newResolvers(vm, cap.promise.promise);
    cap.resolve = made.resolve;
    cap.reject = made.reject;
    return cap;
}

/// What the constructor called its executor with.
const Executor = struct { resolve: Value = .undefined, reject: Value = .undefined };

fn executorCalled(vm_ptr: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const got: *Executor = @ptrCast(@alignCast(ctx.?));
    if (got.resolve != .undefined or got.reject != .undefined) return vmFromOpaque(vm_ptr).throwJsError("TypeError", "The executor was called twice");
    got.* = .{ .resolve = arg(args, 0), .reject = arg(args, 1) };
    return .undefined;
}

fn construct(vm: *Vm, _: Value, args: []const Value) Error!Value {
    const new_target = try instances.needNewTarget(vm, "Promise");
    const executor = arg(args, 0);
    if (!executor.isCallable()) return vm.throwJsError("TypeError", "Promise resolver must be a function");
    const proto = try instances.instanceProto(vm, new_target, .promise_proto);
    const promise = Value{ .promise = try vm.heap.newPromise() };
    try instances.setInstanceProto(vm, promise, proto);
    const made = try promises.newResolvers(vm, promise.promise);
    _ = vm.callHolding(.{ promise, made }, executor, .undefined, &.{ made.resolve, made.reject }) catch |err| {
        _ = try vm.callValue(made.reject, .undefined, &.{try promises.caught(vm, err)});
    };
    return promise;
}

fn thisConstructor(vm: *Vm, this_val: Value) Error!Value {
    return if (this_val.isObjectLike()) this_val else vm.throwJsError("TypeError", "this is not a constructor");
}

fn resolve(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
    return try resolveWith(vm, try thisConstructor(vm, this_val), arg(args, 0));
}

/// ECMA-262 `PromiseResolve`.
fn resolveWith(vm: *Vm, ctor: Value, val: Value) Error!Value {
    if (val == .promise and (try vm.getNamed(val, "constructor")).strictEquals(ctor)) return val;
    const cap = try newCapability(vm, ctor);
    try cap.settle(vm, true, val);
    return cap.promise;
}

fn reject(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
    const cap = try newCapability(vm, try thisConstructor(vm, this_val));
    try cap.settle(vm, false, arg(args, 0));
    return cap.promise;
}

fn withResolvers(vm: *Vm, this_val: Value, _: []const Value) Error!Value {
    const cap = try newOpenCapability(vm, this_val);
    const res = try vm.heap.newObject(vm.realm.object_proto);
    const alloc = vm.heap.alloc();
    try res.append(alloc, .{ .key = "promise", .val = cap.promise });
    try res.append(alloc, .{ .key = "resolve", .val = cap.resolve });
    try res.append(alloc, .{ .key = "reject", .val = cap.reject });
    return .{ .object = res };
}

fn tryMethod(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
    const ctor = try thisConstructor(vm, this_val);
    if (vm.callHolding(.{}, arg(args, 0), .undefined, args[@min(args.len, 1)..])) |res| {
        return try resolveWith(vm, ctor, res);
    } else |err| {
        return try reject(vm, ctor, &.{try promises.caught(vm, err)});
    }
}

/// ECMA-262 `SpeciesConstructor` with `Promise` as the default.
fn speciesConstructor(vm: *Vm, obj: Value) Error!Value {
    const default = Value{ .native_fn = vm.realm.promise_ctor };
    const ctor = try vm.getNamed(obj, "constructor");
    if (ctor == .undefined) return default;
    if (!ctor.isObjectLike()) return vm.throwJsError("TypeError", "The constructor of a promise is not an object");
    return try common.speciesOf(vm, ctor) orelse default;
}

fn then(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
    if (this_val != .promise) return vm.throwJsError("TypeError", "Expected Promise receiver");
    const cap = try newCapability(vm, try speciesConstructor(vm, this_val));
    try promises.performThen(vm, this_val.promise, .{
        .on_fulfilled = arg(args, 0),
        .on_rejected = arg(args, 1),
        .next_promise = if (cap.resolve == .undefined) cap.promise.promise else null,
        .resolve = cap.resolve,
        .reject = cap.reject,
    });
    return cap.promise;
}

fn callThen(vm: *Vm, promise: Value, args: []const Value) Error!Value {
    return try vm.callValue(try vm.getNamed(promise, "then"), promise, args);
}

fn catchMethod(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
    return try callThen(vm, this_val, &.{ .undefined, arg(args, 0) });
}

/// What the functions that `finally` makes use.
const Finally = struct { callback: Value, ctor: Value };

/// The outcome that comes back after the callback of `finally`.
const Outcome = struct { fulfilled: bool, val: Value };

fn finally(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
    if (!this_val.isObjectLike()) return vm.throwJsError("TypeError", "Expected Promise receiver");
    const ctor = try speciesConstructor(vm, this_val);
    const callback = arg(args, 0);
    if (!callback.isCallable()) return try callThen(vm, this_val, &.{ callback, callback });
    const state = try vm.heap.alloc().create(Finally);
    state.* = .{ .callback = callback, .ctor = ctor };
    return try callThen(vm, this_val, &.{
        .{ .native_fn = try vm.heap.newClosure("", FinallyStep(true).call, state, 1) },
        .{ .native_fn = try vm.heap.newClosure("", FinallyStep(false).call, state, 1) },
    });
}

fn FinallyStep(comptime fulfilled: bool) type {
    return struct {
        fn call(vm_ptr: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
            const vm = vmFromOpaque(vm_ptr);
            const state: *const Finally = @ptrCast(@alignCast(ctx.?));
            const res = try vm.callHolding(.{}, state.callback, .undefined, &.{});
            const promise = try resolveWith(vm, state.ctor, res);
            const outcome = try vm.heap.alloc().create(Outcome);
            outcome.* = .{ .fulfilled = fulfilled, .val = arg(args, 0) };
            return try callThen(vm, promise, &.{.{ .native_fn = try vm.heap.newClosure("", giveOutcome, outcome, 0) }});
        }
    };
}

fn giveOutcome(vm_ptr: *anyopaque, ctx: ?*anyopaque, _: Value, _: []const Value) anyerror!Value {
    const outcome: *const Outcome = @ptrCast(@alignCast(ctx.?));
    if (outcome.fulfilled) return outcome.val;
    vmFromOpaque(vm_ptr).thrown = outcome.val;
    return error.JsException;
}

// ---- all, allSettled, any, race, allKeyed and allSettledKeyed ----

const Waiting = struct {
    cap: Capability,
    results: *value.JsArray,
    /// Where each result goes, for the methods that take an object.
    keys: ?*value.JsArray = null,
    /// Those that are not settled, and one until all are asked.
    remaining: usize = 1,
};

const Element = struct {
    waiting: *Waiting,
    index: usize,
    done: bool = false,
};

const What = enum { all, all_keyed, all_settled, all_settled_keyed, any, race };

fn Combinator(comptime what: What) type {
    const describes = what == .all_settled or what == .all_settled_keyed;
    return struct {
        fn call(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
            const ctor = try thisConstructor(vm, this_val);
            const cap = try newOpenCapability(vm, ctor);
            askAll(vm, ctor, cap, arg(args, 0)) catch |err| try cap.settle(vm, false, try promises.caught(vm, err));
            return cap.promise;
        }

        fn askAll(vm: *Vm, ctor: Value, cap: Capability, iterable: Value) Error!void {
            const resolve_fn = try vm.getNamed(ctor, "resolve");
            if (!resolve_fn.isCallable()) return vm.throwJsError("TypeError", "The resolve method is not a function");
            const waiting = try vm.heap.alloc().create(Waiting);
            waiting.* = .{ .cap = cap, .results = try vm.heap.newArray() };
            if (what == .all_keyed or what == .all_settled_keyed) return try askKeyed(vm, ctor, resolve_fn, waiting, iterable);
            const method = try vm.getSymbolProperty(iterable, vm.sym_iterator);
            if (!method.isCallable()) return vm.throwJsError("TypeError", "Value is not iterable");
            const it = try vm.iterateWith(iterable, method);
            defer it.deinit();
            while (try it.next()) |item| ask(vm, ctor, resolve_fn, waiting, item) catch |err| return it.fail(err);
            try oneLess(vm, waiting);
        }

        fn askKeyed(vm: *Vm, ctor: Value, resolve_fn: Value, waiting: *Waiting, obj: Value) Error!void {
            if (!obj.isObjectLike()) return vm.throwJsError("TypeError", "Value is not an object");
            const kept = try vm.heap.newArray();
            waiting.keys = kept;
            for ((try vm.ownKeys(obj)).items.items) |key| {
                const own = try objects.getOwnProperty(vm, obj, key) orelse continue;
                if (!own.enumerable) continue;
                const item = try vm.getProperty(obj, key);
                try kept.items.append(vm.heap.alloc(), key);
                try ask(vm, ctor, resolve_fn, waiting, item);
            }
            try oneLess(vm, waiting);
        }

        fn ask(vm: *Vm, ctor: Value, resolve_fn: Value, waiting: *Waiting, item: Value) Error!void {
            const cap = waiting.cap;
            if (what == .race) {
                _ = try callThen(vm, try vm.callValue(resolve_fn, ctor, &.{item}), &.{ cap.resolve, cap.reject });
                return;
            }
            const index = waiting.results.items.items.len;
            try waiting.results.items.append(vm.heap.alloc(), .undefined);
            const promise = try vm.callValue(resolve_fn, ctor, &.{item});
            const element = try vm.heap.alloc().create(Element);
            element.* = .{ .waiting = waiting, .index = index };
            const on_fulfilled = if (what == .any) cap.resolve else Value{ .native_fn = try vm.heap.newClosure("", settled(true), element, 1) };
            const on_rejected = if (what == .all or what == .all_keyed) cap.reject else Value{ .native_fn = try vm.heap.newClosure("", settled(false), element, 1) };
            waiting.remaining += 1;
            _ = try callThen(vm, promise, &.{ on_fulfilled, on_rejected });
        }

        fn settled(comptime fulfilled: bool) value.NativeFnPtr {
            return struct {
                fn call(vm_ptr: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
                    const vm = vmFromOpaque(vm_ptr);
                    const element: *Element = @ptrCast(@alignCast(ctx.?));
                    if (element.done) return .undefined;
                    element.done = true;
                    const waiting = element.waiting;
                    const res = if (describes) try describe(vm, fulfilled, arg(args, 0)) else arg(args, 0);
                    waiting.results.items.items[element.index] = res;
                    try oneLess(vm, waiting);
                    return .undefined;
                }
            }.call;
        }

        fn oneLess(vm: *Vm, waiting: *Waiting) Error!void {
            waiting.remaining -= 1;
            if (what == .race or waiting.remaining > 0) return;
            const res: Value = if (what == .any)
                .{ .err = try vm.heap.newAggregateError(waiting.results, "All promises were rejected") }
            else if (waiting.keys) |keys|
                try withKeys(vm, keys, waiting.results)
            else
                .{ .array = waiting.results };
            try waiting.cap.settle(vm, what != .any, res);
        }
    };
}

fn withKeys(vm: *Vm, keys: *value.JsArray, results: *value.JsArray) Error!Value {
    const res = Value{ .object = try vm.heap.newObject(null) };
    for (keys.items.items, results.items.items) |key, val| _ = try vm.createData(res, key, val);
    return res;
}

/// An element of what `allSettled` gives.
fn describe(vm: *Vm, fulfilled: bool, val: Value) Error!Value {
    const res = try vm.heap.newObject(vm.realm.object_proto);
    const alloc = vm.heap.alloc();
    try res.append(alloc, .{ .key = "status", .val = .{ .string = try vm.heap.newString(if (fulfilled) "fulfilled" else "rejected") } });
    try res.append(alloc, .{ .key = if (fulfilled) "value" else "reason", .val = val });
    return .{ .object = res };
}
