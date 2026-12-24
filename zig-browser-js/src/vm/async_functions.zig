const std = @import("std");
const collect = @import("collect.zig");
const interpreter = @import("interpreter.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Error = vm_mod.Error;
const Frame = collect.Frame;
const TryHandler = interpreter.TryHandler;
const Value = value.Value;
const Vm = vm_mod.Vm;

pub const AsyncResumeMode = enum {
    start,
    resume_ok,
    resume_err,
};

pub fn stepAsyncFrame(
    self: *Vm,
    frame: *value.AsyncFrame,
    mode: AsyncResumeMode,
    resume_val: Value,
) Error!void {
    const chunk = self.chunks.items[frame.chunk_index];
    var env = frame.env;
    var ip: usize = frame.ip;
    var try_stack: std.ArrayListUnmanaged(TryHandler) = .empty;
    defer try_stack.deinit(self.backing);
    const base_stack = self.stack.items.len;

    // Restore saved operand stack and try handlers.
    for (frame.saved_stack.items) |v| {
        try self.push(v);
    }
    frame.saved_stack.items.len = 0;

    for (frame.saved_try_stack.items) |sh| {
        try try_stack.append(self.backing, .{
            .is_finally = sh.is_finally,
            .catch_ip = sh.catch_ip,
            .stack_height = base_stack + sh.rel_stack_height,
            .env = sh.env,
        });
    }
    frame.saved_try_stack.items.len = 0;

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
                try self.settlePromise(frame.result_promise, false, resume_val);
                return;
            }
        },
    }

    const running: Frame = .{ .outer = self.frames, .env = &env, .handlers = &try_stack, .this_val = frame.this_val, .function = frame.current_fn, .chunk_index = frame.chunk_index, .owner = .{ .async_function = frame } };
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

        if (inst.op == .await_op) {
            const awaited = try self.pop();
            // Snapshot frame state for resumption.
            frame.ip = ip;
            frame.env = env;
            for (self.stack.items[base_stack..]) |v| {
                try frame.saved_stack.append(self.heap.alloc(), v);
            }
            for (try_stack.items) |h| {
                try frame.saved_try_stack.append(self.heap.alloc(), .{
                    .is_finally = h.is_finally,
                    .catch_ip = h.catch_ip,
                    .rel_stack_height = h.stack_height - base_stack,
                    .env = h.env,
                });
            }
            self.stack.items.len = base_stack;

            const reaction = value.PromiseReaction{
                .kind = .async_resume,
                .on_fulfilled = .undefined,
                .on_rejected = .undefined,
                .next_promise = frame.result_promise,
                .async_frame = frame,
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
            return;
        }

        const step_res = self.execInstruction(
            chunk,
            inst,
            &ip,
            &env,
            frame.this_val,
            frame.current_fn,
            &try_stack,
        );
        if (step_res) |ret_opt| {
            if (ret_opt) |ret_val| {
                self.stack.items.len = base_stack;
                try self.resolvePromise(frame.result_promise, ret_val);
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
                try self.settlePromise(frame.result_promise, false, exc);
                return;
            }
            self.stack.items.len = base_stack;
            return err;
        }
    }

    self.stack.items.len = base_stack;
    try self.resolvePromise(frame.result_promise, .undefined);
}
