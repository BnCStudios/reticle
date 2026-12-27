//! Evaluation: every module runs once, after those that it imports. A module with
//! an `await` outside functions lets those that import it wait, while others run.

const std = @import("std");
const dynamic_import = @import("dynamic_import.zig");
const loading = @import("loading.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");
const Module = @import("../modules.zig").Module;

const Error = vm_mod.Error;
const JsPromise = value.JsPromise;
const Microtask = @import("../vm/promises.zig").Microtask;
const Value = value.Value;
const Vm = vm_mod.Vm;

const Walk = struct {
    vm: *Vm,
    /// Modules being visited, each with the next of its requests.
    path: std.ArrayListUnmanaged(struct { module: *Module, next: u32 = 0 }) = .empty,
    /// Modules whose cycle is not complete.
    open: std.ArrayListUnmanaged(*Module) = .empty,
    count: usize = 0,

    fn enter(self: *Walk, module: *Module) Error!void {
        try self.path.append(self.vm.backing, .{ .module = module });
        try self.open.append(self.vm.backing, module);
        module.status = .evaluating;
        module.index = self.count;
        module.lowest = self.count;
        module.pending = 0;
        self.count += 1;
    }

    /// `InnerModuleEvaluation`.
    fn run(self: *Walk, root: *Module) Error!void {
        try self.enter(root);
        while (self.path.items.len > 0) {
            try self.vm.chargeElements(4);
            const at = &self.path.items[self.path.items.len - 1];
            const module = at.module;
            if (at.next < module.loaded.len) {
                const required = module.loaded[at.next].?;
                if (required.status == .linked) {
                    // It is looked at again when it is done.
                    try self.enter(required);
                    continue;
                }
                at.next += 1;
                try self.depend(module, required);
                continue;
            }
            if (module.pending > 0 or module.entries.is_async) {
                module.wait = self.vm.realm.modules.waits;
                self.vm.realm.modules.waits += 1;
                if (module.pending == 0) try startAsync(self.vm, module);
            } else try execute(self.vm, module);
            if (module.lowest == module.index) while (true) {
                const last = self.open.pop().?;
                last.status = if (last.wait == null) .evaluated else .evaluating_async;
                last.cycle_root = module;
                if (last == module) break;
            };
            _ = self.path.pop();
        }
    }

    fn depend(self: *Walk, module: *Module, required: *Module) Error!void {
        var on = required;
        if (on.status == .evaluating) {
            module.lowest = @min(module.lowest, on.lowest);
        } else {
            try check(self.vm, on);
            on = on.cycle_root.?;
            try check(self.vm, on);
        }
        if (on.wait == null) return;
        module.pending += 1;
        try on.parents.append(self.vm.heap.alloc(), module);
    }
};

fn check(vm: *Vm, module: *const Module) Error!void {
    vm.thrown = module.failure orelse return;
    return error.JsException;
}

/// `Evaluate`. The promise that this returns is that of the whole cycle.
pub fn evaluate(vm: *Vm, requested: *Module) Error!*JsPromise {
    const module = switch (requested.status) {
        .linked => requested,
        .evaluating_async, .evaluated => requested.cycle_root orelse requested,
        .new, .unlinked, .linking, .evaluating => return vm.throwJsError("TypeError", "Module is not linked"),
    };
    if (module.promise) |promise| return promise;
    const promise = try vm.heap.newPromise();
    module.promise = promise;
    if (module.status != .linked) {
        // It ran as part of another module.
        if (module.failure) |reason| {
            try vm.settlePromise(promise, false, reason);
        } else if (module.wait == null) try vm.settlePromise(promise, true, .undefined);
        return promise;
    }
    var walk: Walk = .{ .vm = vm };
    defer {
        walk.path.deinit(vm.backing);
        walk.open.deinit(vm.backing);
    }
    walk.run(module) catch |err| {
        if (module.status == .linked) {
            // Nothing has begun, so that it can be tried again.
            module.promise = null;
            return err;
        }
        const reason = reasonOf(vm, err);
        for (walk.open.items) |m| {
            m.status = .evaluated;
            m.failure = reason;
            m.wait = null;
        }
        if (err != error.JsException) {
            // The caller learns of it now, others from the promise.
            promise.handled = true;
            vm.settlePromise(promise, false, reason) catch {};
            return err;
        }
        try vm.settlePromise(promise, false, reason);
        return promise;
    };
    if (module.wait == null) try vm.settlePromise(promise, true, .undefined);
    return promise;
}

/// What a module fails with. An error that is not an exception, as when a limit is reached, becomes one.
fn reasonOf(vm: *Vm, err: Error) Value {
    if (err == error.JsException) return loading.takeThrown(vm);
    var buf: [100]u8 = undefined;
    const message = std.fmt.bufPrint(&buf, "The module was stopped: {s}", .{@errorName(err)}) catch "The module was stopped";
    return .{ .err = vm.heap.newError("Error", message) catch return .undefined };
}

/// The code of `module` ended with `err`, which is not an exception. Nothing is to wait for it any more.
pub fn stopped(vm: *Vm, module: *Module, err: Error) void {
    failed(vm, module, reasonOf(vm, err)) catch {};
}

/// `task` will not run, because of `err`. A module that it would have continued ends.
pub fn dropped(vm: *Vm, task: Microtask, err: Error) void {
    if (task.reaction.kind == .async_resume) {
        if (codeOf(vm, task.reaction.async_frame.?)) |module| stopped(vm, module, err);
        return;
    }
    const callback = task.reaction.on_fulfilled;
    if (callback != .native_fn or callback.native_fn.func != &onFinished) return;
    const module: *Module = @ptrCast(@alignCast(callback.native_fn.ctx.?));
    if (task.fulfilled) stopped(vm, module, err) else failed(vm, module, task.arg) catch {};
}

/// The module whose statements `frame` runs, if it is not that of a function.
pub fn codeOf(vm: *Vm, frame: *const value.AsyncFrame) ?*Module {
    return if (frame.current_fn == null) vm.chunks.items[frame.chunk_index].module else null;
}

/// Run the code of a module that does not wait.
fn execute(vm: *Vm, module: *Module) Error!void {
    if (module.chunk == null) {
        module.env.?.bindings.items[0].val = module.default;
        return;
    }
    const promise = try vm.heap.newPromise();
    promise.handled = true;
    const record = vm.hold(&promise);
    vm.holds = &record;
    defer vm.holds = record.outer;
    try run(vm, module, promise);
    if (promise.state != .rejected) return;
    vm.thrown = promise.result;
    return error.JsException;
}

/// Run the statements of a module until the first `await`.
fn run(vm: *Vm, module: *Module, promise: *JsPromise) Error!void {
    if (vm.call_depth >= vm.limits.max_call_depth) return error.CallDepthExceeded;
    vm.call_depth += 1;
    defer vm.call_depth -= 1;
    const frame = try vm.heap.newAsyncFrame(.{
        .chunk_index = module.chunk.?,
        .ip = vm.chunks.items[module.chunk.?].body_ip,
        .env = module.env.?,
        .this_val = .undefined,
        .current_fn = null,
        .result_promise = promise,
    });
    try vm.stepAsyncFrame(frame, .start, .undefined);
}

/// `ExecuteAsyncModule`.
fn startAsync(vm: *Vm, module: *Module) Error!void {
    const promise = try vm.heap.newPromise();
    try dynamic_import.then(vm, promise, module, onFinished, onFailed);
    try run(vm, module, promise);
}

fn onFinished(vm_ptr: *anyopaque, ctx: ?*anyopaque, _: Value, _: []const Value) anyerror!Value {
    const vm: *Vm = @ptrCast(@alignCast(vm_ptr));
    // Modules are always reachable, and nothing else is needed here.
    vm.blind -= 1;
    defer vm.blind += 1;
    try finished(vm, @ptrCast(@alignCast(ctx.?)));
    return .undefined;
}

fn onFailed(vm_ptr: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    try failed(@ptrCast(@alignCast(vm_ptr)), @ptrCast(@alignCast(ctx.?)), args[0]);
    return .undefined;
}

fn complete(vm: *Vm, module: *Module) Error!void {
    module.wait = null;
    module.status = .evaluated;
    if (module.promise) |promise| try vm.settlePromise(promise, true, .undefined);
}

/// `AsyncModuleExecutionFulfilled`: run the modules that waited only for this one. When that
/// is cut short, all those end that would have run now or later because of it.
fn finished(vm: *Vm, module: *Module) Error!void {
    if (module.status == .evaluated) return; // Another part of its cycle failed.
    var ready: std.ArrayListUnmanaged(*Module) = .empty;
    defer ready.deinit(vm.backing);
    prepare(vm, module, &ready) catch |err| {
        for (module.parents.items) |parent| stopped(vm, parent, err);
        return err;
    };
    for (ready.items, 0..) |m, i| runReady(vm, m) catch |err| {
        // Those before it have finished, or go on by themselves.
        for (ready.items[i..]) |left| stopped(vm, left, err);
        return err;
    };
}

fn prepare(vm: *Vm, module: *Module, ready: *std.ArrayListUnmanaged(*Module)) Error!void {
    try complete(vm, module);
    try gatherReady(vm, module, ready);
    std.mem.sortUnstable(*Module, ready.items, {}, struct {
        fn lessThan(_: void, a: *Module, b: *Module) bool {
            return a.wait.? < b.wait.?;
        }
    }.lessThan);
}

fn runReady(vm: *Vm, module: *Module) Error!void {
    if (module.status == .evaluated) return; // One that it needs has failed.
    if (module.entries.is_async) return try startAsync(vm, module);
    execute(vm, module) catch |err| {
        if (err != error.JsException) return err;
        return try failed(vm, module, loading.takeThrown(vm));
    };
    try complete(vm, module);
}

/// `GatherAvailableAncestors`.
fn gatherReady(vm: *Vm, module: *Module, ready: *std.ArrayListUnmanaged(*Module)) Error!void {
    var from: ?*Module = module;
    var next: usize = 0;
    while (from) |m| {
        try vm.chargeElements(m.parents.items.len);
        for (m.parents.items) |parent| {
            const root = parent.cycle_root orelse parent;
            if (parent.is_ready or root.failure != null or parent.failure != null) continue;
            parent.pending -= 1;
            if (parent.pending > 0) continue;
            parent.is_ready = true;
            try ready.append(vm.backing, parent);
        }
        // Those that do not wait themselves finish at once, so go on to theirs.
        from = while (next < ready.items.len) {
            next += 1;
            if (!ready.items[next - 1].entries.is_async) break ready.items[next - 1];
        } else null;
    }
}

/// `AsyncModuleExecutionRejected`: all that wait for this module fail like it. This needs no
/// memory and goes on after errors, so that nothing is left waiting. Its steps were paid when
/// the modules began to wait.
fn failed(vm: *Vm, module: *Module, reason: Value) Error!void {
    if (module.status == .evaluated) return;
    var result = end(vm, module, reason);
    module.failed_from = null;
    var at = module;
    while (true) {
        if (at.next_parent == at.parents.items.len) {
            at = at.failed_from orelse return result;
            continue;
        }
        const parent = at.parents.items[at.next_parent];
        at.next_parent += 1;
        if (parent.status == .evaluated) continue;
        end(vm, parent, reason) catch |err| {
            result = err;
        };
        parent.failed_from = at;
        at = parent;
    }
}

fn end(vm: *Vm, module: *Module, reason: Value) Error!void {
    module.status = .evaluated;
    module.failure = reason;
    module.wait = null;
    if (module.promise) |promise| try vm.settlePromise(promise, false, reason);
}
