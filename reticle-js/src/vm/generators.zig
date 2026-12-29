const std = @import("std");
const collect = @import("collect.zig");
const fast = @import("fast.zig");
const interpreter = @import("interpreter.zig");
const muting = @import("muting.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Error = vm_mod.Error;
const Frame = collect.Frame;
const TryHandler = interpreter.TryHandler;
const Value = value.Value;
const Vm = vm_mod.Vm;

pub const GeneratorResumeMode = enum {
    next,
    return_val,
    throw_err,
};

pub fn stepGenerator(self: *Vm, gen: *value.JsGenerator, mode: GeneratorResumeMode, arg: Value) Error!Value {
    return resumeGenerator(self, gen, mode, arg) catch |err| {
        if (err != error.JsException) return err;
        if (!self.isReturning()) {
            muting.noteLeaving(self, gen.chunk_index);
            return err;
        }
        self.thrown = null;
        return try self.makeIterResult(gen.return_value, true);
    };
}

fn resumeGenerator(
    self: *Vm,
    gen: *value.JsGenerator,
    mode_in: GeneratorResumeMode,
    arg_in: Value,
) Error!Value {
    if (gen.state == .executing) {
        return self.throwJsError("TypeError", "Generator is already running");
    }
    if (gen.state == .completed) {
        return switch (mode_in) {
            .next => try self.makeIterResult(.undefined, true),
            .return_val => try self.makeIterResult(arg_in, true),
            .throw_err => {
                self.thrown = arg_in;
                return error.JsException;
            },
        };
    }
    if (gen.state == .suspended_start) {
        switch (mode_in) {
            .next => {},
            .return_val => {
                gen.state = .completed;
                return try self.makeIterResult(arg_in, true);
            },
            .throw_err => {
                gen.state = .completed;
                self.thrown = arg_in;
                return error.JsException;
            },
        }
    }

    const was_start = gen.state == .suspended_start;
    gen.state = .executing;
    var finished_cleanly = false;
    defer {
        if (!finished_cleanly and gen.state == .executing) {
            gen.state = .completed;
            gen.delegated_iter = null;
        }
    }

    var mode = mode_in;
    var arg = arg_in;

    // If currently delegated via `yield*`, forward to the inner iterator first.
    if (gen.delegated_iter) |inner_iter| {
        switch (mode) {
            .next => {
                const next_fn = try self.getNamed(inner_iter, "next");
                if (!next_fn.isCallable()) {
                    return self.throwJsError("TypeError", "Delegated iterator next is not a function");
                }
                if (self.callValue(next_fn, inner_iter, &.{arg})) |step| {
                    if (!step.isObjectLike()) {
                        return self.throwJsError("TypeError", "Iterator result is not an object");
                    }
                    const done_v = try self.getNamed(step, "done");
                    const val_v = try self.getNamed(step, "value");
                    if (!done_v.isTruthy()) {
                        gen.state = .suspended_yield;
                        finished_cleanly = true;
                        return try self.makeIterResult(val_v, false);
                    }
                    gen.delegated_iter = null;
                    mode = .next;
                    arg = val_v;
                } else |err| {
                    if (err == error.JsException) {
                        gen.delegated_iter = null;
                        mode = .throw_err;
                        arg = self.thrown orelse .undefined;
                        self.thrown = null;
                    } else {
                        return err;
                    }
                }
            },
            .return_val => {
                const ret_fn = try self.getNamed(inner_iter, "return");
                if (ret_fn.isNullish()) {
                    gen.delegated_iter = null;
                    gen.state = .completed;
                    finished_cleanly = true;
                    return try self.makeIterResult(arg, true);
                }
                if (!ret_fn.isCallable()) {
                    return self.throwJsError("TypeError", "Delegated iterator return is not a function");
                }
                const step = try self.callValue(ret_fn, inner_iter, &.{arg});
                if (!step.isObjectLike()) {
                    return self.throwJsError("TypeError", "Iterator result is not an object");
                }
                const done_v = try self.getNamed(step, "done");
                const val_v = try self.getNamed(step, "value");
                if (!done_v.isTruthy()) {
                    gen.state = .suspended_yield;
                    finished_cleanly = true;
                    return try self.makeIterResult(val_v, false);
                }
                gen.delegated_iter = null;
                gen.state = .completed;
                finished_cleanly = true;
                return try self.makeIterResult(val_v, true);
            },
            .throw_err => {
                const throw_fn = try self.getNamed(inner_iter, "throw");
                if (throw_fn.isNullish()) {
                    const ret_fn = try self.getNamed(inner_iter, "return");
                    if (ret_fn.isCallable()) {
                        _ = try self.callValue(ret_fn, inner_iter, &.{});
                    }
                    gen.delegated_iter = null;
                    const te = try self.heap.newError("TypeError", "Delegated iterator does not provide a 'throw' method");
                    mode = .throw_err;
                    arg = .{ .err = te };
                } else if (!throw_fn.isCallable()) {
                    return self.throwJsError("TypeError", "Delegated iterator throw is not a function");
                } else {
                    if (self.callValue(throw_fn, inner_iter, &.{arg})) |step| {
                        if (!step.isObjectLike()) {
                            return self.throwJsError("TypeError", "Iterator result is not an object");
                        }
                        const done_v = try self.getNamed(step, "done");
                        const val_v = try self.getNamed(step, "value");
                        if (!done_v.isTruthy()) {
                            gen.state = .suspended_yield;
                            finished_cleanly = true;
                            return try self.makeIterResult(val_v, false);
                        }
                        gen.delegated_iter = null;
                        mode = .next;
                        arg = val_v;
                    } else |err| {
                        if (err == error.JsException) {
                            gen.delegated_iter = null;
                            mode = .throw_err;
                            arg = self.thrown orelse .undefined;
                            self.thrown = null;
                        } else {
                            return err;
                        }
                    }
                }
            },
        }
    }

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

    // Restore saved operand stack and try handlers.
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

    if (!was_start) {
        switch (mode) {
            .next => try self.push(arg),
            .return_val => {
                gen.return_value = arg;
                self.thrown = .{ .symbol = self.return_marker };
                if (self.takeHandler(&try_stack)) |handler| {
                    self.stack.items.len = handler.stack_height;
                    env = handler.env;
                    ip = handler.catch_ip;
                } else {
                    self.stack.items.len = base_stack;
                    return error.JsException;
                }
            },
            .throw_err => {
                self.thrown = arg;
                if (self.takeHandler(&try_stack)) |handler| {
                    self.stack.items.len = handler.stack_height;
                    env = handler.env;
                    ip = handler.catch_ip;
                } else {
                    self.stack.items.len = base_stack;
                    gen.state = .completed;
                    self.thrown = arg;
                    return error.JsException;
                }
            },
        }
    }

    const frame: Frame = .{ .outer = self.frames, .env = &env, .handlers = &try_stack, .this_val = gen.this_val, .function = gen.current_fn, .chunk_index = gen.chunk_index, .base = base_stack, .owner = .{ .generator = gen } };
    self.frames = &frame;
    defer self.frames = frame.outer;
    muting.forget(self);

    while (ip < chunk.code.len) {
        if (chunk.is_closed) ip = fast.run(self, &chunk, ip, base_stack, env, &gen.this_val);
        if (self.instruction_count >= self.limits.max_instructions) {
            self.stack.items.len = base_stack;
            return error.InstructionLimitExceeded;
        }
        self.instruction_count += 1;

        const inst = chunk.code[ip];
        ip += 1;

        if (inst.op == .yield_op) {
            const yielded = try self.pop();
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
            finished_cleanly = true;
            return try self.makeIterResult(yielded, false);
        }

        if (inst.op == .yield_star_op) {
            const iterable = try self.pop();
            const iter_res = self.getIterator(iterable);
            if (iter_res) |inner_iter| {
                const next_fn = try self.getNamed(inner_iter, "next");
                if (!next_fn.isCallable()) {
                    self.stack.items.len = base_stack;
                    return self.throwJsError("TypeError", "Delegated iterator next is not a function");
                }
                if (self.callValue(next_fn, inner_iter, &.{})) |step| {
                    if (!step.isObjectLike()) {
                        self.stack.items.len = base_stack;
                        return self.throwJsError("TypeError", "Iterator result is not an object");
                    }
                    const done_v = try self.getNamed(step, "done");
                    const val_v = try self.getNamed(step, "value");
                    if (done_v.isTruthy()) {
                        try self.push(val_v);
                        continue;
                    }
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
                    finished_cleanly = true;
                    return try self.makeIterResult(val_v, false);
                } else |err| {
                    if (self.handlerFor(err, &try_stack)) |handler| {
                        self.stack.items.len = handler.stack_height;
                        env = handler.env;
                        ip = handler.catch_ip;
                        continue;
                    }
                    self.stack.items.len = base_stack;
                    return err;
                }
            } else |err| {
                if (self.handlerFor(err, &try_stack)) |handler| {
                    self.stack.items.len = handler.stack_height;
                    env = handler.env;
                    ip = handler.catch_ip;
                    continue;
                }
                self.stack.items.len = base_stack;
                return err;
            }
        }

        const step_res = step: {
            // The caller is the native function that resumes `gen`, and needs nothing else.
            self.blind -= 1;
            defer self.blind += 1;
            break :step self.execInstruction(
                &chunk,
                inst,
                &ip,
                &env,
                gen.this_val,
                gen.current_fn,
                &try_stack,
            );
        };
        if (step_res) |maybe_ret| {
            if (maybe_ret) |ret_val| {
                self.stack.items.len = base_stack;
                gen.state = .completed;
                finished_cleanly = true;
                return try self.makeIterResult(ret_val, true);
            }
        } else |err| {
            if (self.handlerFor(err, &try_stack)) |handler| {
                self.stack.items.len = handler.stack_height;
                env = handler.env;
                ip = handler.catch_ip;
                continue;
            }
            self.stack.items.len = base_stack;
            return err;
        }
    }

    self.stack.items.len = base_stack;
    gen.state = .completed;
    finished_cleanly = true;
    return try self.makeIterResult(.undefined, true);
}
