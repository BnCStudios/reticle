const common = @import("common.zig");
const install_fn = @import("install.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Value = value.Value;
const Vm = vm_mod.Vm;
const vmFromOpaque = common.vmFromOpaque;

pub fn install(vm: *Vm) vm_mod.Error!void {
    // Promise
    try install_fn.method(vm, vm.promise_proto, "then", 2, promiseThen);
    try install_fn.method(vm, vm.promise_proto, "catch", 1, promiseCatch);
    try install_fn.method(vm, vm.promise_proto, "finally", 1, promiseFinally);
    const promise_ctor = try install_fn.constructor(vm, "Promise", 1, promiseCtor, vm.promise_proto);
    try install_fn.species(vm, promise_ctor);
    try install_fn.method(vm, promise_ctor.props.?, "resolve", 1, promiseResolve);
    try install_fn.method(vm, promise_ctor.props.?, "reject", 1, promiseReject);
    try install_fn.method(vm, promise_ctor.props.?, "all", 1, promiseAll);
    try install_fn.method(vm, promise_ctor.props.?, "allSettled", 1, promiseAllSettled);
    try install_fn.method(vm, promise_ctor.props.?, "race", 1, promiseRace);
    try install_fn.method(vm, promise_ctor.props.?, "any", 1, promiseAny);
}

fn promiseResolveCb(vm_ptr: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const p: *value.JsPromise = @ptrCast(@alignCast(ctx.?));
    const val = if (args.len > 0) args[0] else .undefined;
    try vm.resolvePromise(p, val);
    return .undefined;
}

fn promiseRejectCb(vm_ptr: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const p: *value.JsPromise = @ptrCast(@alignCast(ctx.?));
    if (p.state != .pending or p.resolving) return .undefined;
    const reason = if (args.len > 0) args[0] else .undefined;
    try vm.settlePromise(p, false, reason);
    return .undefined;
}

fn promiseCtor(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (args.len == 0 or (args[0] != .function and args[0] != .native_fn)) {
        return vm.throwJsError("TypeError", "Promise resolver must be a function");
    }
    const p = try vm.heap.newPromise();
    const resolve_fn = try vm.heap.newBuiltin("", promiseResolveCb, @ptrCast(p), 1);
    const reject_fn = try vm.heap.newBuiltin("", promiseRejectCb, @ptrCast(p), 1);
    _ = vm.callValue(args[0], .undefined, &.{
        .{ .native_fn = resolve_fn },
        .{ .native_fn = reject_fn },
    }) catch |err| {
        if (err == error.JsException) {
            const exc = vm.thrown orelse .undefined;
            vm.thrown = null;
            if (p.state == .pending and !p.resolving) {
                try vm.settlePromise(p, false, exc);
            }
            return .{ .promise = p };
        }
        return err;
    };
    return .{ .promise = p };
}

fn promiseResolve(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const val = if (args.len > 0) args[0] else .undefined;
    if (val == .promise) return val;
    const p = try vm.heap.newPromise();
    try vm.settlePromise(p, true, val);
    return .{ .promise = p };
}

fn promiseReject(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const reason = if (args.len > 0) args[0] else .undefined;
    const p = try vm.heap.newPromise();
    try vm.settlePromise(p, false, reason);
    return .{ .promise = p };
}

pub fn collectIterableToArray(vm: *Vm, val: Value) vm_mod.Error!?*value.JsArray {
    return vm.collectIterable(val) catch |err| switch (err) {
        error.JsException => {
            vm.thrown = null;
            return null;
        },
        else => return err,
    };
}

const PromiseAllState = struct {
    out_p: *value.JsPromise,
    results: *value.JsArray,
    remaining: usize,
    settled: bool = false,
};

const PromiseAllSlot = struct {
    state: *PromiseAllState,
    index: usize,
};

fn promiseAllFulfillCb(vm_ptr: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const slot: *PromiseAllSlot = @ptrCast(@alignCast(ctx.?));
    const st = slot.state;
    if (st.settled) return .undefined;
    st.results.items.items[slot.index] = if (args.len > 0) args[0] else .undefined;
    st.remaining -= 1;
    if (st.remaining == 0) {
        st.settled = true;
        try vm.settlePromise(st.out_p, true, .{ .array = st.results });
    }
    return .undefined;
}

fn promiseAllRejectCb(vm_ptr: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const st: *PromiseAllState = @ptrCast(@alignCast(ctx.?));
    if (st.settled) return .undefined;
    st.settled = true;
    const reason = if (args.len > 0) args[0] else .undefined;
    try vm.settlePromise(st.out_p, false, reason);
    return .undefined;
}

fn promiseAll(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const out_p = try vm.heap.newPromise();
    const iterable = if (args.len > 0) args[0] else .undefined;
    const collected = (try collectIterableToArray(vm, iterable)) orelse {
        const err_obj = try vm.heap.newError("TypeError", "Promise.all argument is not iterable");
        try vm.settlePromise(out_p, false, .{ .err = err_obj });
        return .{ .promise = out_p };
    };
    const items = collected.items.items;
    const results = try vm.heap.newArray();
    if (items.len == 0) {
        try vm.settlePromise(out_p, true, .{ .array = results });
        return .{ .promise = out_p };
    }
    try results.items.appendNTimes(vm.heap.alloc(), .undefined, items.len);

    const st = try vm.heap.alloc().create(PromiseAllState);
    st.* = .{
        .out_p = out_p,
        .results = results,
        .remaining = items.len,
        .settled = false,
    };
    const on_rej = try vm.heap.newBuiltin("", promiseAllRejectCb, @ptrCast(st), 1);

    for (items, 0..) |it, idx| {
        const slot = try vm.heap.alloc().create(PromiseAllSlot);
        slot.* = .{ .state = st, .index = idx };
        const on_ful = try vm.heap.newBuiltin("", promiseAllFulfillCb, @ptrCast(slot), 1);
        const p = if (it == .promise) it.promise else blk: {
            const wrapped = try vm.heap.newPromise();
            try vm.settlePromise(wrapped, true, it);
            break :blk wrapped;
        };
        _ = try attachReaction(vm, p, .{ .native_fn = on_ful }, .{ .native_fn = on_rej });
    }
    return .{ .promise = out_p };
}

fn promiseAnyFulfillCb(vm_ptr: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const st: *PromiseAllState = @ptrCast(@alignCast(ctx.?));
    if (st.settled) return .undefined;
    st.settled = true;
    const val = if (args.len > 0) args[0] else .undefined;
    try vm.settlePromise(st.out_p, true, val);
    return .undefined;
}

fn promiseAnyRejectCb(vm_ptr: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const slot: *PromiseAllSlot = @ptrCast(@alignCast(ctx.?));
    const st = slot.state;
    if (st.settled) return .undefined;
    st.results.items.items[slot.index] = if (args.len > 0) args[0] else .undefined;
    st.remaining -= 1;
    if (st.remaining == 0) {
        st.settled = true;
        const agg = try vm.heap.newAggregateError(st.results, "All promises were rejected");
        try vm.settlePromise(st.out_p, false, .{ .err = agg });
    }
    return .undefined;
}

fn promiseAny(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const out_p = try vm.heap.newPromise();
    const iterable = if (args.len > 0) args[0] else .undefined;
    const collected = (try collectIterableToArray(vm, iterable)) orelse {
        const err_obj = try vm.heap.newError("TypeError", "Promise.any argument is not iterable");
        try vm.settlePromise(out_p, false, .{ .err = err_obj });
        return .{ .promise = out_p };
    };
    const items = collected.items.items;
    if (items.len > vm.limits.max_collection_entries) {
        const err_obj = try vm.heap.newError("RangeError", "Promise.any iterable exceeds collection limit");
        try vm.settlePromise(out_p, false, .{ .err = err_obj });
        return .{ .promise = out_p };
    }
    const errors_arr = try vm.heap.newArray();
    if (items.len == 0) {
        const agg = try vm.heap.newAggregateError(errors_arr, "All promises were rejected");
        try vm.settlePromise(out_p, false, .{ .err = agg });
        return .{ .promise = out_p };
    }
    try errors_arr.items.appendNTimes(vm.heap.alloc(), .undefined, items.len);

    const st = try vm.heap.alloc().create(PromiseAllState);
    st.* = .{
        .out_p = out_p,
        .results = errors_arr,
        .remaining = items.len,
        .settled = false,
    };
    const on_ful = try vm.heap.newBuiltin("", promiseAnyFulfillCb, @ptrCast(st), 1);

    for (items, 0..) |it, idx| {
        const slot = try vm.heap.alloc().create(PromiseAllSlot);
        slot.* = .{ .state = st, .index = idx };
        const on_rej = try vm.heap.newBuiltin("", promiseAnyRejectCb, @ptrCast(slot), 1);
        const p = if (it == .promise) it.promise else blk: {
            const wrapped = try vm.heap.newPromise();
            try vm.settlePromise(wrapped, true, it);
            break :blk wrapped;
        };
        _ = try attachReaction(vm, p, .{ .native_fn = on_ful }, .{ .native_fn = on_rej });
    }
    return .{ .promise = out_p };
}

fn promiseAllSettledFulfillCb(vm_ptr: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const slot: *PromiseAllSlot = @ptrCast(@alignCast(ctx.?));
    const st = slot.state;
    const entry = try vm.heap.newObject(vm.object_proto);
    try entry.set(vm.heap.alloc(), "status", .{ .string = try vm.heap.newString("fulfilled") });
    try entry.set(vm.heap.alloc(), "value", if (args.len > 0) args[0] else .undefined);
    st.results.items.items[slot.index] = .{ .object = entry };
    st.remaining -= 1;
    if (st.remaining == 0) {
        try vm.settlePromise(st.out_p, true, .{ .array = st.results });
    }
    return .undefined;
}

fn promiseAllSettledRejectCb(vm_ptr: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const slot: *PromiseAllSlot = @ptrCast(@alignCast(ctx.?));
    const st = slot.state;
    const entry = try vm.heap.newObject(vm.object_proto);
    try entry.set(vm.heap.alloc(), "status", .{ .string = try vm.heap.newString("rejected") });
    try entry.set(vm.heap.alloc(), "reason", if (args.len > 0) args[0] else .undefined);
    st.results.items.items[slot.index] = .{ .object = entry };
    st.remaining -= 1;
    if (st.remaining == 0) {
        try vm.settlePromise(st.out_p, true, .{ .array = st.results });
    }
    return .undefined;
}

fn promiseAllSettled(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const out_p = try vm.heap.newPromise();
    const iterable = if (args.len > 0) args[0] else .undefined;
    const collected = (try collectIterableToArray(vm, iterable)) orelse {
        const err_obj = try vm.heap.newError("TypeError", "Promise.allSettled argument is not iterable");
        try vm.settlePromise(out_p, false, .{ .err = err_obj });
        return .{ .promise = out_p };
    };
    const items = collected.items.items;
    const results = try vm.heap.newArray();
    if (items.len == 0) {
        try vm.settlePromise(out_p, true, .{ .array = results });
        return .{ .promise = out_p };
    }
    try results.items.appendNTimes(vm.heap.alloc(), .undefined, items.len);

    const st = try vm.heap.alloc().create(PromiseAllState);
    st.* = .{
        .out_p = out_p,
        .results = results,
        .remaining = items.len,
        .settled = false,
    };

    for (items, 0..) |it, idx| {
        const slot = try vm.heap.alloc().create(PromiseAllSlot);
        slot.* = .{ .state = st, .index = idx };
        const on_ful = try vm.heap.newBuiltin("", promiseAllSettledFulfillCb, @ptrCast(slot), 1);
        const on_rej = try vm.heap.newBuiltin("", promiseAllSettledRejectCb, @ptrCast(slot), 1);
        const p = if (it == .promise) it.promise else blk: {
            const wrapped = try vm.heap.newPromise();
            try vm.settlePromise(wrapped, true, it);
            break :blk wrapped;
        };
        _ = try attachReaction(vm, p, .{ .native_fn = on_ful }, .{ .native_fn = on_rej });
    }
    return .{ .promise = out_p };
}

fn promiseRace(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const out_p = try vm.heap.newPromise();
    const iterable = if (args.len > 0) args[0] else .undefined;
    const collected = (try collectIterableToArray(vm, iterable)) orelse {
        const err_obj = try vm.heap.newError("TypeError", "Promise.race argument is not iterable");
        try vm.settlePromise(out_p, false, .{ .err = err_obj });
        return .{ .promise = out_p };
    };
    const items = collected.items.items;
    if (items.len == 0) return .{ .promise = out_p };

    const on_ful = try vm.heap.newBuiltin("", promiseResolveCb, @ptrCast(out_p), 1);
    const on_rej = try vm.heap.newBuiltin("", promiseRejectCb, @ptrCast(out_p), 1);
    for (items) |it| {
        const p = if (it == .promise) it.promise else blk: {
            const wrapped = try vm.heap.newPromise();
            try vm.settlePromise(wrapped, true, it);
            break :blk wrapped;
        };
        _ = try attachReaction(vm, p, .{ .native_fn = on_ful }, .{ .native_fn = on_rej });
    }
    return .{ .promise = out_p };
}

fn attachReactionKind(
    vm: *Vm,
    p: *value.JsPromise,
    kind: value.PromiseReactionKind,
    on_ful: Value,
    on_rej: Value,
) vm_mod.Error!Value {
    p.handled = true;
    const next_p = try vm.heap.newPromise();
    const reaction = value.PromiseReaction{
        .kind = kind,
        .on_fulfilled = on_ful,
        .on_rejected = on_rej,
        .next_promise = next_p,
    };
    if (p.state == .pending) {
        try p.reactions.append(vm.heap.alloc(), reaction);
    } else {
        try vm.enqueueMicrotask(.{
            .reaction = reaction,
            .fulfilled = p.state == .fulfilled,
            .arg = p.result,
        });
    }
    return .{ .promise = next_p };
}

fn attachReaction(vm: *Vm, p: *value.JsPromise, on_ful: Value, on_rej: Value) vm_mod.Error!Value {
    return try attachReactionKind(vm, p, .then, on_ful, on_rej);
}

fn promiseThen(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .promise) return vm.throwJsError("TypeError", "Expected Promise receiver");
    const on_ful = if (args.len > 0) args[0] else .undefined;
    const on_rej = if (args.len > 1) args[1] else .undefined;
    return try attachReaction(vm, this_val.promise, on_ful, on_rej);
}

fn promiseCatch(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .promise) return vm.throwJsError("TypeError", "Expected Promise receiver");
    const on_rej = if (args.len > 0) args[0] else .undefined;
    return try attachReaction(vm, this_val.promise, .undefined, on_rej);
}

fn promiseFinally(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .promise) return vm.throwJsError("TypeError", "Expected Promise receiver");
    const cb = if (args.len > 0) args[0] else .undefined;
    return try attachReactionKind(vm, this_val.promise, .finally, cb, .undefined);
}
