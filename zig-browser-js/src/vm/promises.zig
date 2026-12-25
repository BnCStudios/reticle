const async_functions = @import("async_functions.zig");
const evaluating = @import("../modules/evaluating.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const AsyncResumeMode = async_functions.AsyncResumeMode;
const Error = vm_mod.Error;
const Value = value.Value;
const Vm = vm_mod.Vm;

pub const Microtask = struct {
    reaction: value.PromiseReaction,
    fulfilled: bool,
    arg: Value,
    depth: usize = 0,
};

pub fn unhandledRejections(self: *const Vm) []const Value {
    return self.unhandled_rejections.items;
}

pub fn clearUnhandledRejections(self: *Vm) void {
    self.unhandled_rejections.items.len = 0;
}

pub fn resolvePromise(self: *Vm, p: *value.JsPromise, val: Value) Error!void {
    if (p.state != .pending or p.resolving) return;
    if (val == .promise) {
        const rp = val.promise;
        if (rp == p) {
            const err_obj = try self.heap.newError("TypeError", "Chaining cycle detected for promise");
            try self.settlePromise(p, false, .{ .err = err_obj });
            return;
        }
        p.resolving = true;
        rp.handled = true;
        const reaction = value.PromiseReaction{
            .kind = .then,
            .on_fulfilled = .undefined,
            .on_rejected = .undefined,
            .next_promise = p,
        };
        if (rp.state == .pending) {
            try rp.reactions.append(self.heap.alloc(), reaction);
        } else {
            try self.enqueueMicrotask(.{
                .reaction = reaction,
                .fulfilled = rp.state == .fulfilled,
                .arg = rp.result,
            });
        }
        return;
    }
    try self.settlePromise(p, true, val);
}

pub fn settlePromise(self: *Vm, p: *value.JsPromise, fulfilled: bool, val: Value) Error!void {
    if (p.state != .pending) return;
    p.state = if (fulfilled) .fulfilled else .rejected;
    p.result = val;
    if (!fulfilled and !p.handled and p.reactions.items.len == 0) {
        if (self.rejected_promises.items.len < self.limits.max_unhandled_rejections) {
            try self.rejected_promises.append(self.backing, p);
        }
    }
    for (p.reactions.items) |reaction| {
        try self.enqueueMicrotask(.{
            .reaction = reaction,
            .fulfilled = fulfilled,
            .arg = val,
        });
    }
    p.reactions.items.len = 0;
}

pub fn enqueueMicrotask(self: *Vm, task: Microtask) Error!void {
    if (self.microtasks.items.len >= self.limits.max_microtasks) {
        return error.MicrotaskLimitExceeded;
    }
    var queued = task;
    queued.depth = if (self.draining_microtasks) self.current_microtask_depth + 1 else 0;
    if (queued.depth > self.limits.max_microtask_depth) {
        return error.MicrotaskLimitExceeded;
    }
    try self.microtasks.append(self.backing, queued);
}

pub fn drainMicrotasks(self: *Vm) Error!void {
    const prev_draining = self.draining_microtasks;
    const prev_depth = self.current_microtask_depth;
    self.draining_microtasks = true;
    defer {
        self.draining_microtasks = prev_draining;
        self.current_microtask_depth = prev_depth;
        self.microtasks.items.len = 0;
        if (!prev_draining) self.kept_during_job.clearRetainingCapacity();
    }

    var idx: usize = 0;
    runMicrotasks(self, &idx) catch |err| {
        // Ending modules can add more, which will not run either.
        while (idx < self.microtasks.items.len) : (idx += 1) evaluating.dropped(self, self.microtasks.items[idx], err);
        return err;
    };
}

fn runMicrotasks(self: *Vm, idx: *usize) Error!void {
    var executed: usize = 0;
    while (idx.* < self.microtasks.items.len) : (idx.* += 1) {
        if (executed >= self.limits.max_microtasks) return error.MicrotaskLimitExceeded;
        executed += 1;
        const task = self.microtasks.items[idx.*];
        if (task.depth > self.limits.max_microtask_depth) return error.MicrotaskLimitExceeded;
        self.current_microtask_depth = task.depth;
        // Its values stay on the list until all are done.
        self.safePoint();

        const next_p = task.reaction.next_promise;
        switch (task.reaction.kind) {
            .async_resume => {
                const frame = task.reaction.async_frame.?;
                const mode: AsyncResumeMode = if (task.fulfilled) .resume_ok else .resume_err;
                self.stepAsyncFrame(frame, mode, task.arg) catch |err| {
                    if (evaluating.codeOf(self, frame)) |module| evaluating.stopped(self, module, err);
                    return err;
                };
            },
            .async_gen_resume => {
                const ag = task.reaction.async_gen.?;
                try self.resumeAsyncGenFromAwait(ag, task.fulfilled, task.arg);
            },
            .pass_through => {
                if (task.fulfilled) {
                    try self.settlePromise(next_p, task.reaction.pass_fulfilled, task.reaction.pass_arg);
                } else {
                    try self.settlePromise(next_p, false, task.arg);
                }
            },
            .finally => {
                const cb = task.reaction.on_fulfilled;
                if (cb == .function or cb == .native_fn) {
                    const res = self.callVisible(cb, .undefined, &.{}) catch |err| {
                        if (err == error.JsException) {
                            const exc = self.thrown orelse .undefined;
                            self.thrown = null;
                            try self.settlePromise(next_p, false, exc);
                            continue;
                        }
                        return err;
                    };
                    if (res == .promise) {
                        const rp = res.promise;
                        if (rp == next_p) {
                            const err_obj = try self.heap.newError("TypeError", "Chaining cycle detected for promise");
                            try self.settlePromise(next_p, false, .{ .err = err_obj });
                            continue;
                        }
                        rp.handled = true;
                        const pt = value.PromiseReaction{
                            .kind = .pass_through,
                            .on_fulfilled = .undefined,
                            .on_rejected = .undefined,
                            .next_promise = next_p,
                            .pass_fulfilled = task.fulfilled,
                            .pass_arg = task.arg,
                        };
                        if (rp.state == .pending) {
                            try rp.reactions.append(self.heap.alloc(), pt);
                        } else {
                            try self.enqueueMicrotask(.{
                                .reaction = pt,
                                .fulfilled = rp.state == .fulfilled,
                                .arg = rp.result,
                            });
                        }
                    } else {
                        try self.settlePromise(next_p, task.fulfilled, task.arg);
                    }
                } else {
                    try self.settlePromise(next_p, task.fulfilled, task.arg);
                }
            },
            .then => {
                const handler = if (task.fulfilled) task.reaction.on_fulfilled else task.reaction.on_rejected;
                if (handler == .function or handler == .native_fn) {
                    const res = self.callVisible(handler, .undefined, &.{task.arg}) catch |err| {
                        if (err == error.JsException) {
                            const exc = self.thrown orelse .undefined;
                            self.thrown = null;
                            try self.settlePromise(next_p, false, exc);
                            continue;
                        }
                        return err;
                    };
                    if (res == .promise) {
                        const rp = res.promise;
                        if (rp == next_p) {
                            const err_obj = try self.heap.newError("TypeError", "Chaining cycle detected for promise");
                            try self.settlePromise(next_p, false, .{ .err = err_obj });
                            continue;
                        }
                        rp.handled = true;
                        if (rp.state == .pending) {
                            try rp.reactions.append(self.heap.alloc(), .{
                                .kind = .then,
                                .on_fulfilled = .undefined,
                                .on_rejected = .undefined,
                                .next_promise = next_p,
                            });
                        } else {
                            try self.settlePromise(next_p, rp.state == .fulfilled, rp.result);
                        }
                    } else {
                        try self.settlePromise(next_p, true, res);
                    }
                } else {
                    try self.settlePromise(next_p, task.fulfilled, task.arg);
                }
            },
        }
    }

    // Record any rejected promises that remained unhandled after draining.
    for (self.rejected_promises.items) |rp| {
        if (!rp.handled and self.unhandled_rejections.items.len < self.limits.max_unhandled_rejections) {
            try self.unhandled_rejections.append(self.backing, rp.result);
        }
    }
    self.rejected_promises.items.len = 0;
}
