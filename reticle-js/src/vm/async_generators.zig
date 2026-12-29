//! Async generators: the queue of what script asked of one, and its body, which
//! runs until it has to wait.

const std = @import("std");
const collect = @import("collect.zig");
const fast = @import("fast.zig");
const interpreter = @import("interpreter.zig");
const muting = @import("muting.zig");
const promises = @import("promises.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Error = vm_mod.Error;
const Frame = collect.Frame;
const JsAsyncGenerator = value.JsAsyncGenerator;
const TryHandler = interpreter.TryHandler;
const Value = value.Value;
const Vm = vm_mod.Vm;

/// How the body goes on.
const Completion = union(enum) {
    start,
    normal: Value,
    throws: Value,
    returns: Value,
};

pub fn enqueueAsyncGenRequest(self: *Vm, gen: *JsAsyncGenerator, kind: value.AsyncGenRequestKind, arg: Value) Error!Value {
    if (gen.queue.items.len >= self.limits.max_microtasks) return error.MicrotaskLimitExceeded;
    const p = try self.heap.newPromise();
    try gen.queue.append(self.heap.alloc(), .{ .kind = kind, .arg = arg, .promise = p });
    switch (gen.state) {
        .executing => {},
        .suspended_start => if (kind == .next) try run(self, gen, .start) else try drainQueue(self, gen),
        .suspended_yield => try run(self, gen, try takeRequest(self, gen)),
        .completed => try drainQueue(self, gen),
    }
    return .{ .promise = p };
}

/// Answer the oldest request.
fn answer(self: *Vm, gen: *JsAsyncGenerator, outcome: union(enum) { yields: Value, ends: Value, throws: Value }) Error!void {
    // Those after it move up.
    try self.chargeScan(gen.queue.items.len);
    const p = gen.queue.orderedRemove(0).promise;
    switch (outcome) {
        .yields => |val| try self.resolvePromise(p, try self.makeIterResult(val, false)),
        .ends => |val| try self.resolvePromise(p, try self.makeIterResult(val, true)),
        .throws => |val| try self.settlePromise(p, false, val),
    }
}

/// ECMA-262 `AsyncGeneratorDrainQueue`: answer requests that the body does not see.
fn drainQueue(self: *Vm, gen: *JsAsyncGenerator) Error!void {
    gen.state = .executing;
    while (gen.queue.items.len > 0) {
        const req = gen.queue.items[0];
        switch (req.kind) {
            .next => try answer(self, gen, .{ .ends = .undefined }),
            .throw_err => try answer(self, gen, .{ .throws = req.arg }),
            .return_val => return wait(self, gen, .last_return, req.arg) catch |err| {
                try answer(self, gen, .{ .throws = try promises.caught(self, err) });
                continue;
            },
        }
    }
    gen.state = .completed;
}

fn wait(self: *Vm, gen: *JsAsyncGenerator, phase: value.AsyncGenAwaitPhase, awaited: Value) Error!void {
    try waitFor(self, gen, phase, try promises.promiseToAwait(self, awaited), awaited);
}

fn waitFor(self: *Vm, gen: *JsAsyncGenerator, phase: value.AsyncGenAwaitPhase, promise: ?*value.JsPromise, awaited: Value) Error!void {
    gen.await_phase = phase;
    try promises.goOnAfter(self, promise, awaited, .{ .kind = .async_gen_resume, .async_gen = gen });
}

/// What the oldest request does to a body that is at a `yield`, or null when that
/// has to wait.
fn takeRequest(self: *Vm, gen: *JsAsyncGenerator) Error!?Completion {
    gen.state = .executing;
    const req = gen.queue.items[0];
    switch (req.kind) {
        .next => return try receive(self, gen, .{ .normal = req.arg }),
        .throw_err => return try receive(self, gen, .{ .throws = req.arg }),
        .return_val => {
            wait(self, gen, .returned, req.arg) catch |err| {
                return try receive(self, gen, .{ .throws = try promises.caught(self, err) });
            };
            return null;
        },
    }
}

fn receive(self: *Vm, gen: *JsAsyncGenerator, got: Completion) Error!?Completion {
    if (gen.delegated_iter == null) return got;
    delegate(self, gen, got) catch |err| return try failed(self, gen, err);
    return null;
}

fn failed(self: *Vm, gen: *JsAsyncGenerator, err: Error) Error!Completion {
    const val = try promises.caught(self, err);
    gen.delegated_iter = null;
    return .{ .throws = val };
}

/// Hand what a `yield*` received to its iterator.
fn delegate(self: *Vm, gen: *JsAsyncGenerator, got: Completion) Error!void {
    const iter = gen.delegated_iter.?;
    switch (got) {
        .start => unreachable,
        .normal => |val| try wait(self, gen, .inner_step, try self.callValue(gen.delegated_next, iter, &.{val})),
        .throws => |val| {
            const throw_fn = try self.getNamed(iter, "throw");
            if (!throw_fn.isNullish()) return try wait(self, gen, .inner_step, try self.callValue(throw_fn, iter, &.{val}));
            const return_fn = try self.getNamed(iter, "return");
            if (return_fn.isNullish()) return noThrow(self);
            try wait(self, gen, .inner_close, try self.callValue(return_fn, iter, &.{}));
        },
        .returns => |val| {
            const return_fn = try self.getNamed(iter, "return");
            if (!return_fn.isNullish()) return try wait(self, gen, .inner_return, try self.callValue(return_fn, iter, &.{val}));
            gen.delegated_iter = null;
            try wait(self, gen, .returned, val);
        },
    }
}

fn noThrow(self: *Vm) Error {
    return self.throwJsError("TypeError", "The iterator does not provide a 'throw' method");
}

/// Give `val` to script and take the next request if there is one.
fn yields(self: *Vm, gen: *JsAsyncGenerator, val: Value) Error!?Completion {
    try answer(self, gen, .{ .yields = val });
    if (gen.queue.items.len > 0) return try takeRequest(self, gen);
    gen.state = .suspended_yield;
    return null;
}

pub fn resumeAsyncGenFromAwait(self: *Vm, gen: *JsAsyncGenerator, fulfilled: bool, arg: Value) Error!void {
    const phase = gen.await_phase;
    gen.await_phase = .none;
    if (phase == .last_return) {
        try answer(self, gen, if (fulfilled) .{ .ends = arg } else .{ .throws = arg });
        return try drainQueue(self, gen);
    }
    try run(self, gen, try settled(self, gen, phase, fulfilled, arg));
}

fn settled(self: *Vm, gen: *JsAsyncGenerator, phase: value.AsyncGenAwaitPhase, fulfilled: bool, arg: Value) Error!?Completion {
    switch (phase) {
        .none, .last_return => unreachable,
        .body => return if (fulfilled) .{ .normal = arg } else .{ .throws = arg },
        .yielded => return if (fulfilled) try yields(self, gen, arg) else .{ .throws = arg },
        .returned => return try receive(self, gen, if (fulfilled) .{ .returns = arg } else .{ .throws = arg }),
        .inner_step, .inner_return, .inner_close => {},
    }
    if (!fulfilled) {
        gen.delegated_iter = null;
        return .{ .throws = arg };
    }
    const step = innerResult(self, phase, arg) catch |err| return try failed(self, gen, err);
    if (!step.done) return try yields(self, gen, step.val);
    gen.delegated_iter = null;
    return if (phase == .inner_return) .{ .returns = step.val } else .{ .normal = step.val };
}

fn innerResult(self: *Vm, phase: value.AsyncGenAwaitPhase, res: Value) Error!struct { done: bool, val: Value } {
    if (!res.isObjectLike()) return self.throwJsError("TypeError", "Iterator result is not an object");
    if (phase == .inner_close) return noThrow(self);
    const done = (try self.getNamed(res, "done")).isTruthy();
    return .{ .done = done, .val = try self.getNamed(res, "value") };
}

fn run(self: *Vm, gen: *JsAsyncGenerator, how: ?Completion) Error!void {
    errdefer {
        gen.state = .completed;
        gen.delegated_iter = null;
    }
    var next = how;
    while (next) |completion| next = try runBody(self, gen, completion);
}

/// The body is over.
fn finish(self: *Vm, gen: *JsAsyncGenerator, how: Completion) Error!?Completion {
    try answer(self, gen, switch (how) {
        .start => unreachable,
        .normal, .returns => |val| .{ .ends = val },
        .throws => |val| .{ .throws = val },
    });
    try drainQueue(self, gen);
    return null;
}

/// Run the body until it waits, which gives null, or until a `yield*` failed.
fn runBody(self: *Vm, gen: *JsAsyncGenerator, how: Completion) Error!?Completion {
    gen.state = .executing;
    const chunk = self.chunks.items[gen.chunk_index];
    const before = self.enter(self.realmAt(chunk.realm));
    defer _ = self.enter(before);
    var env = gen.env;
    var ip: usize = gen.ip;
    var try_stack: std.ArrayListUnmanaged(TryHandler) = .empty;
    defer try_stack.deinit(self.backing);
    const base_stack = self.stack.items.len;
    const room = self.stack_room;
    defer self.stack_room = room;
    try self.addRoom(gen.saved_stack.items.len);
    defer self.stack.items.len = base_stack;

    for (gen.saved_stack.items) |v| try self.push(v);
    gen.saved_stack.items.len = 0;
    for (gen.saved_try_stack.items) |saved| {
        try try_stack.append(self.backing, .{
            .is_finally = saved.is_finally,
            .catch_ip = saved.catch_ip,
            .stack_height = base_stack + saved.rel_stack_height,
            .env = saved.env,
        });
    }
    gen.saved_try_stack.items.len = 0;

    var failure: ?Error = null;
    switch (how) {
        .start => {},
        .normal => |val| try self.push(val),
        .throws => |val| {
            self.thrown = val;
            failure = error.JsException;
        },
        .returns => |val| {
            gen.return_value = val;
            self.thrown = .{ .symbol = self.return_marker };
            failure = error.JsException;
        },
    }

    const running: Frame = .{ .outer = self.frames, .env = &env, .handlers = &try_stack, .this_val = gen.this_val, .function = gen.current_fn, .chunk_index = gen.chunk_index, .base = base_stack, .owner = .{ .async_generator = gen } };
    self.frames = &running;
    defer self.frames = running.outer;
    muting.forget(self);
    self.safePoint();

    while (true) {
        if (failure) |err| {
            failure = null;
            if (self.handlerFor(err, &try_stack)) |handler| {
                self.stack.items.len = handler.stack_height;
                env = handler.env;
                ip = handler.catch_ip;
            } else {
                const returning = self.isReturning();
                if (err == error.JsException) muting.noteLeaving(self, gen.chunk_index);
                const val = try promises.caught(self, err);
                return try finish(self, gen, if (returning) .{ .returns = gen.return_value } else .{ .throws = val });
            }
        }
        if (chunk.is_closed) ip = fast.run(self, &chunk, ip, base_stack, env, &gen.this_val);
        if (self.instruction_count >= self.limits.max_instructions) return error.InstructionLimitExceeded;
        self.instruction_count += 1;

        const inst = chunk.code[ip];
        ip += 1;
        switch (inst.op) {
            .await_op, .yield_op, .yield_star_op => {},
            else => {
                const ended = self.execInstruction(&chunk, inst, &ip, &env, gen.this_val, gen.current_fn, &try_stack) catch |err| {
                    failure = err;
                    continue;
                };
                if (ended) |val| return try finish(self, gen, .{ .returns = val });
                continue;
            },
        }

        const operand = try self.pop();
        const promise = if (inst.op == .yield_star_op) null else promises.promiseToAwait(self, operand) catch |err| {
            failure = err;
            continue;
        };
        gen.ip = ip;
        gen.env = env;
        try gen.saved_stack.appendSlice(self.heap.alloc(), self.stack.items[base_stack..]);
        for (try_stack.items) |handler| {
            try gen.saved_try_stack.append(self.heap.alloc(), .{
                .is_finally = handler.is_finally,
                .catch_ip = handler.catch_ip,
                .rel_stack_height = handler.stack_height - base_stack,
                .env = handler.env,
            });
        }
        if (inst.op == .yield_star_op) {
            open(self, gen, operand) catch |err| return try failed(self, gen, err);
            return try receive(self, gen, .{ .normal = .undefined });
        }
        try waitFor(self, gen, if (inst.op == .await_op) .body else .yielded, promise, operand);
        return null;
    }
}

fn open(self: *Vm, gen: *JsAsyncGenerator, iterable: Value) Error!void {
    const iter = try self.getAsyncIterator(iterable);
    gen.delegated_next = try self.getNamed(iter, "next");
    gen.delegated_iter = iter;
}
