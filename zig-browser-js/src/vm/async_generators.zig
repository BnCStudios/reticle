const std = @import("std");
const async_functions = @import("async_functions.zig");
const collect = @import("collect.zig");
const interpreter = @import("interpreter.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const AsyncResumeMode = async_functions.AsyncResumeMode;
const Error = vm_mod.Error;
const Frame = collect.Frame;
const TryHandler = interpreter.TryHandler;
const Value = value.Value;
const Vm = vm_mod.Vm;

pub fn enqueueAsyncGenRequest(
    self: *Vm,
    gen: *value.JsAsyncGenerator,
    kind: value.AsyncGenRequestKind,
    arg: Value,
) Error!Value {
    if (gen.queue.items.len >= self.limits.max_microtasks) {
        return error.MicrotaskLimitExceeded;
    }
    const p = try self.heap.newPromise();
    try gen.queue.append(self.heap.alloc(), .{
        .kind = kind,
        .arg = arg,
        .promise = p,
    });
    if (gen.state != .executing and gen.await_phase == .none and gen.queue.items.len == 1) {
        try drainAsyncGenQueue(self, gen);
    }
    return .{ .promise = p };
}

fn completeAsyncGenRequest(self: *Vm, gen: *value.JsAsyncGenerator, fulfilled: bool, val: Value) Error!void {
    if (gen.queue.items.len == 0) return;
    const req = gen.queue.orderedRemove(0);
    try self.settlePromise(req.promise, fulfilled, val);
}

fn awaitIntoAsyncGen(
    self: *Vm,
    gen: *value.JsAsyncGenerator,
    phase: value.AsyncGenAwaitPhase,
    awaited: Value,
) Error!void {
    gen.await_phase = phase;
    const target_p = if (gen.queue.items.len > 0) gen.queue.items[0].promise else try self.heap.newPromise();
    const reaction = value.PromiseReaction{
        .kind = .async_gen_resume,
        .on_fulfilled = .undefined,
        .on_rejected = .undefined,
        .next_promise = target_p,
        .async_gen = gen,
    };
    if (awaited == .promise) {
        const ap = awaited.promise;
        ap.handled = true;
        if (ap.state == .pending) {
            try ap.reactions.append(self.heap.alloc(), reaction);
        } else {
            try self.enqueueMicrotask(.{
                .reaction = reaction,
                .fulfilled = ap.state == .fulfilled,
                .arg = ap.result,
            });
        }
    } else {
        try self.enqueueMicrotask(.{
            .reaction = reaction,
            .fulfilled = true,
            .arg = awaited,
        });
    }
}

fn drainAsyncGenQueue(self: *Vm, gen: *value.JsAsyncGenerator) Error!void {
    while (gen.queue.items.len > 0 and gen.state != .executing and gen.await_phase == .none) {
        const req = gen.queue.items[0];
        if (gen.state == .completed) {
            switch (req.kind) {
                .next => {
                    const res_obj = try self.makeIterResult(.undefined, true);
                    try completeAsyncGenRequest(self, gen, true, res_obj);
                },
                .return_val => {
                    try awaitIntoAsyncGen(self, gen, .return_await, req.arg);
                    return;
                },
                .throw_err => {
                    try completeAsyncGenRequest(self, gen, false, req.arg);
                },
            }
            continue;
        }
        if (gen.state == .suspended_start) {
            switch (req.kind) {
                .next => {
                    try stepAsyncGenerator(self, gen, .start, .undefined);
                },
                .return_val => {
                    gen.state = .completed;
                    try awaitIntoAsyncGen(self, gen, .return_await, req.arg);
                    return;
                },
                .throw_err => {
                    gen.state = .completed;
                    try completeAsyncGenRequest(self, gen, false, req.arg);
                },
            }
            continue;
        }
        // suspended_yield
        if (gen.delegated_iter) |inner_iter| {
            switch (req.kind) {
                .next => {
                    const next_fn = self.getNamed(inner_iter, "next") catch |err| {
                        if (err == error.JsException) {
                            const exc = self.thrown orelse .undefined;
                            self.thrown = null;
                            gen.delegated_iter = null;
                            try stepAsyncGenerator(self, gen, .resume_err, exc);
                            continue;
                        }
                        return err;
                    };
                    if (!next_fn.isCallable()) {
                        gen.delegated_iter = null;
                        const te = try self.heap.newError("TypeError", "Delegated iterator next is not a function");
                        try stepAsyncGenerator(self, gen, .resume_err, .{ .err = te });
                        continue;
                    }
                    const step = self.callValue(next_fn, inner_iter, &.{req.arg}) catch |err| {
                        if (err == error.JsException) {
                            const exc = self.thrown orelse .undefined;
                            self.thrown = null;
                            gen.delegated_iter = null;
                            try stepAsyncGenerator(self, gen, .resume_err, exc);
                            continue;
                        }
                        return err;
                    };
                    try awaitIntoAsyncGen(self, gen, .yield_star_next, step);
                    return;
                },
                .return_val => {
                    const ret_fn = self.getNamed(inner_iter, "return") catch |err| {
                        if (err == error.JsException) {
                            const exc = self.thrown orelse .undefined;
                            self.thrown = null;
                            gen.delegated_iter = null;
                            try stepAsyncGenerator(self, gen, .resume_err, exc);
                            continue;
                        }
                        return err;
                    };
                    if (ret_fn.isNullish()) {
                        gen.delegated_iter = null;
                        gen.state = .completed;
                        try awaitIntoAsyncGen(self, gen, .return_await, req.arg);
                        return;
                    }
                    if (!ret_fn.isCallable()) {
                        gen.delegated_iter = null;
                        const te = try self.heap.newError("TypeError", "Delegated iterator return is not a function");
                        try stepAsyncGenerator(self, gen, .resume_err, .{ .err = te });
                        continue;
                    }
                    const step = self.callValue(ret_fn, inner_iter, &.{req.arg}) catch |err| {
                        if (err == error.JsException) {
                            const exc = self.thrown orelse .undefined;
                            self.thrown = null;
                            gen.delegated_iter = null;
                            try stepAsyncGenerator(self, gen, .resume_err, exc);
                            continue;
                        }
                        return err;
                    };
                    try awaitIntoAsyncGen(self, gen, .yield_star_return, step);
                    return;
                },
                .throw_err => {
                    const thr_fn = self.getNamed(inner_iter, "throw") catch |err| {
                        if (err == error.JsException) {
                            const exc = self.thrown orelse .undefined;
                            self.thrown = null;
                            gen.delegated_iter = null;
                            try stepAsyncGenerator(self, gen, .resume_err, exc);
                            continue;
                        }
                        return err;
                    };
                    if (thr_fn.isNullish()) {
                        gen.delegated_iter = null;
                        const te = try self.heap.newError("TypeError", "Delegated iterator has no throw method");
                        try stepAsyncGenerator(self, gen, .resume_err, .{ .err = te });
                        continue;
                    }
                    if (!thr_fn.isCallable()) {
                        gen.delegated_iter = null;
                        const te = try self.heap.newError("TypeError", "Delegated iterator throw is not a function");
                        try stepAsyncGenerator(self, gen, .resume_err, .{ .err = te });
                        continue;
                    }
                    const step = self.callValue(thr_fn, inner_iter, &.{req.arg}) catch |err| {
                        if (err == error.JsException) {
                            const exc = self.thrown orelse .undefined;
                            self.thrown = null;
                            gen.delegated_iter = null;
                            try stepAsyncGenerator(self, gen, .resume_err, exc);
                            continue;
                        }
                        return err;
                    };
                    try awaitIntoAsyncGen(self, gen, .yield_star_throw, step);
                    return;
                },
            }
        }
        switch (req.kind) {
            .next => try stepAsyncGenerator(self, gen, .resume_ok, req.arg),
            .return_val => {
                gen.state = .completed;
                try awaitIntoAsyncGen(self, gen, .return_await, req.arg);
                return;
            },
            .throw_err => try stepAsyncGenerator(self, gen, .resume_err, req.arg),
        }
    }
}

pub fn resumeAsyncGenFromAwait(
    self: *Vm,
    gen: *value.JsAsyncGenerator,
    fulfilled: bool,
    arg: Value,
) Error!void {
    const phase = gen.await_phase;
    gen.await_phase = .none;
    switch (phase) {
        .none => {},
        .expr_await => {
            const mode: AsyncResumeMode = if (fulfilled) .resume_ok else .resume_err;
            try stepAsyncGenerator(self, gen, mode, arg);
        },
        .yield_await => {
            if (fulfilled) {
                gen.state = .suspended_yield;
                const res_obj = try self.makeIterResult(arg, false);
                try completeAsyncGenRequest(self, gen, true, res_obj);
            } else {
                try stepAsyncGenerator(self, gen, .resume_err, arg);
            }
        },
        .return_await => {
            gen.state = .completed;
            gen.delegated_iter = null;
            if (fulfilled) {
                const res_obj = try self.makeIterResult(arg, true);
                try completeAsyncGenRequest(self, gen, true, res_obj);
            } else {
                try completeAsyncGenRequest(self, gen, false, arg);
            }
        },
        .yield_star_next, .yield_star_return, .yield_star_throw => {
            if (!fulfilled) {
                gen.delegated_iter = null;
                try stepAsyncGenerator(self, gen, .resume_err, arg);
            } else if (!arg.isObjectLike()) {
                gen.delegated_iter = null;
                const te = try self.heap.newError("TypeError", "Iterator result is not an object");
                try stepAsyncGenerator(self, gen, .resume_err, .{ .err = te });
            } else {
                const done_v = self.getNamed(arg, "done") catch |err| {
                    if (err == error.JsException) {
                        const exc = self.thrown orelse .undefined;
                        self.thrown = null;
                        gen.delegated_iter = null;
                        try stepAsyncGenerator(self, gen, .resume_err, exc);
                        try drainAsyncGenQueue(self, gen);
                        return;
                    }
                    return err;
                };
                const val_v = self.getNamed(arg, "value") catch |err| {
                    if (err == error.JsException) {
                        const exc = self.thrown orelse .undefined;
                        self.thrown = null;
                        gen.delegated_iter = null;
                        try stepAsyncGenerator(self, gen, .resume_err, exc);
                        try drainAsyncGenQueue(self, gen);
                        return;
                    }
                    return err;
                };
                if (done_v.isTruthy()) {
                    gen.delegated_iter = null;
                    if (phase == .yield_star_return) {
                        gen.state = .completed;
                        try awaitIntoAsyncGen(self, gen, .return_await, val_v);
                        return;
                    }
                    try stepAsyncGenerator(self, gen, .resume_ok, val_v);
                } else {
                    try awaitIntoAsyncGen(self, gen, .yield_await, val_v);
                    return;
                }
            }
        },
    }
    try drainAsyncGenQueue(self, gen);
}

fn stepAsyncGenerator(
    self: *Vm,
    gen: *value.JsAsyncGenerator,
    mode: AsyncResumeMode,
    resume_val: Value,
) Error!void {
    const chunk = self.chunks.items[gen.chunk_index];
    var env = gen.env;
    var ip: usize = gen.ip;
    var try_stack: std.ArrayListUnmanaged(TryHandler) = .empty;
    defer try_stack.deinit(self.backing);
    const base_stack = self.stack.items.len;

    gen.state = .executing;
    var suspended_or_completed = false;
    defer if (!suspended_or_completed) {
        gen.state = .completed;
        gen.delegated_iter = null;
    };

    for (gen.saved_stack.items) |v| {
        try self.push(v);
    }
    gen.saved_stack.items.len = 0;

    for (gen.saved_try_stack.items) |sh| {
        try try_stack.append(self.backing, .{
            .is_finally = sh.is_finally,
            .catch_ip = sh.catch_ip,
            .stack_height = base_stack + sh.rel_stack_height,
            .env = sh.env,
        });
    }
    gen.saved_try_stack.items.len = 0;

    switch (mode) {
        .start => {},
        .resume_ok => try self.push(resume_val),
        .resume_err => {
            self.thrown = resume_val;
            if (self.takeHandler(&try_stack)) |handler| {
                self.stack.items.len = handler.stack_height;
                env = handler.env;
                ip = handler.catch_ip;
            } else {
                self.stack.items.len = base_stack;
                gen.state = .completed;
                suspended_or_completed = true;
                try completeAsyncGenRequest(self, gen, false, resume_val);
                return;
            }
        },
    }

    const running: Frame = .{ .outer = self.frames, .env = &env, .handlers = &try_stack, .this_val = gen.this_val, .function = gen.current_fn, .chunk_index = gen.chunk_index, .owner = .{ .async_generator = gen } };
    self.frames = &running;
    defer self.frames = running.outer;
    self.safePoint();

    while (ip < chunk.code.len) {
        if (self.instruction_count >= self.limits.max_instructions) {
            self.stack.items.len = base_stack;
            return error.InstructionLimitExceeded;
        }
        self.instruction_count += 1;

        const inst = chunk.code[ip];
        ip += 1;

        if (inst.op == .await_op or inst.op == .yield_op) {
            const operand_val = try self.pop();
            gen.ip = ip;
            gen.env = env;
            for (self.stack.items[base_stack..]) |v| {
                try gen.saved_stack.append(self.heap.alloc(), v);
            }
            for (try_stack.items) |h| {
                try gen.saved_try_stack.append(self.heap.alloc(), .{
                    .is_finally = h.is_finally,
                    .catch_ip = h.catch_ip,
                    .rel_stack_height = h.stack_height - base_stack,
                    .env = h.env,
                });
            }
            self.stack.items.len = base_stack;
            gen.state = .suspended_yield;
            suspended_or_completed = true;
            const phase: value.AsyncGenAwaitPhase = if (inst.op == .await_op) .expr_await else .yield_await;
            try awaitIntoAsyncGen(self, gen, phase, operand_val);
            return;
        }

        if (inst.op == .yield_star_op) {
            const iterable = try self.pop();
            const inner_iter = self.getAsyncIterator(iterable) catch |err| {
                if (self.handlerFor(err, &try_stack)) |handler| {
                    self.stack.items.len = handler.stack_height;
                    env = handler.env;
                    ip = handler.catch_ip;
                    continue;
                }
                if (err == error.JsException) {
                    const exc = self.thrown orelse .undefined;
                    self.thrown = null;
                    self.stack.items.len = base_stack;
                    gen.state = .completed;
                    suspended_or_completed = true;
                    try completeAsyncGenRequest(self, gen, false, exc);
                    return;
                }
                self.stack.items.len = base_stack;
                return err;
            };
            const next_fn = self.getNamed(inner_iter, "next") catch |err| {
                if (self.handlerFor(err, &try_stack)) |handler| {
                    self.stack.items.len = handler.stack_height;
                    env = handler.env;
                    ip = handler.catch_ip;
                    continue;
                }
                if (err == error.JsException) {
                    const exc = self.thrown orelse .undefined;
                    self.thrown = null;
                    self.stack.items.len = base_stack;
                    gen.state = .completed;
                    suspended_or_completed = true;
                    try completeAsyncGenRequest(self, gen, false, exc);
                    return;
                }
                self.stack.items.len = base_stack;
                return err;
            };
            if (!next_fn.isCallable()) {
                const te = try self.heap.newError("TypeError", "Delegated iterator next is not a function");
                if (try_stack.items.len > 0) {
                    self.thrown = .{ .err = te };
                    const handler = try_stack.pop().?;
                    self.stack.items.len = handler.stack_height;
                    env = handler.env;
                    ip = handler.catch_ip;
                    continue;
                }
                self.stack.items.len = base_stack;
                gen.state = .completed;
                suspended_or_completed = true;
                try completeAsyncGenRequest(self, gen, false, .{ .err = te });
                return;
            }
            const step = self.callValue(next_fn, inner_iter, &.{}) catch |err| {
                if (self.handlerFor(err, &try_stack)) |handler| {
                    self.stack.items.len = handler.stack_height;
                    env = handler.env;
                    ip = handler.catch_ip;
                    continue;
                }
                if (err == error.JsException) {
                    const exc = self.thrown orelse .undefined;
                    self.thrown = null;
                    self.stack.items.len = base_stack;
                    gen.state = .completed;
                    suspended_or_completed = true;
                    try completeAsyncGenRequest(self, gen, false, exc);
                    return;
                }
                self.stack.items.len = base_stack;
                return err;
            };
            gen.delegated_iter = inner_iter;
            gen.ip = ip;
            gen.env = env;
            for (self.stack.items[base_stack..]) |v| {
                try gen.saved_stack.append(self.heap.alloc(), v);
            }
            for (try_stack.items) |h| {
                try gen.saved_try_stack.append(self.heap.alloc(), .{
                    .is_finally = h.is_finally,
                    .catch_ip = h.catch_ip,
                    .rel_stack_height = h.stack_height - base_stack,
                    .env = h.env,
                });
            }
            self.stack.items.len = base_stack;
            gen.state = .suspended_yield;
            suspended_or_completed = true;
            try awaitIntoAsyncGen(self, gen, .yield_star_next, step);
            return;
        }

        const step_res = self.execInstruction(
            chunk,
            inst,
            &ip,
            &env,
            gen.this_val,
            gen.current_fn,
            &try_stack,
        );
        if (step_res) |ret_opt| {
            if (ret_opt) |ret_val| {
                self.stack.items.len = base_stack;
                gen.state = .completed;
                suspended_or_completed = true;
                try awaitIntoAsyncGen(self, gen, .return_await, ret_val);
                return;
            }
        } else |err| {
            if (err == error.JsException) {
                if (try_stack.items.len > 0) {
                    const handler = try_stack.pop().?;
                    self.stack.items.len = handler.stack_height;
                    env = handler.env;
                    ip = handler.catch_ip;
                    continue;
                }
                const exc = self.thrown orelse .undefined;
                self.thrown = null;
                self.stack.items.len = base_stack;
                gen.state = .completed;
                suspended_or_completed = true;
                try completeAsyncGenRequest(self, gen, false, exc);
                return;
            }
            self.stack.items.len = base_stack;
            return err;
        }
    }

    self.stack.items.len = base_stack;
    gen.state = .completed;
    suspended_or_completed = true;
    const done_res = try self.makeIterResult(.undefined, true);
    try completeAsyncGenRequest(self, gen, true, done_res);
}
