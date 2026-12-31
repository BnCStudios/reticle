//! How promises settle, and the queue of microtasks.

const std = @import("std");
const atomics = @import("../builtins/atomics.zig");
const async_functions = @import("async_functions.zig");
const evaluating = @import("../modules/evaluating.zig");
const muting = @import("muting.zig");
const origins = @import("origins.zig");
const realms = @import("../realm.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");
const weak_references = @import("../builtins/weak_references.zig");

const AsyncResumeMode = async_functions.AsyncResumeMode;
const Error = vm_mod.Error;
const JsPromise = value.JsPromise;
const Reaction = value.PromiseReaction;
const Value = value.Value;
const Vm = vm_mod.Vm;

pub const Microtask = struct {
    reaction: Reaction,
    fulfilled: bool,
    arg: Value,
};

/// What a job costs apart from the script it runs, in instructions.
const job_cost = 4;

pub fn unhandledRejections(self: *const Vm) []const Value {
    return self.unhandled_rejections.items;
}

pub fn clearUnhandledRejections(self: *Vm) void {
    self.unhandled_rejections.items.len = 0;
}

/// What script threw. Any other error goes on.
pub fn caught(self: *Vm, err: Error) Error!Value {
    if (err != error.JsException) return err;
    defer self.thrown = null;
    return self.thrown orelse .undefined;
}

/// Resolve a promise that script has no functions for. Only the first call counts.
pub fn resolvePromise(self: *Vm, p: *JsPromise, val: Value) Error!void {
    if (p.state != .pending or p.resolving) return;
    try resolveWith(self, p, val);
}

/// ECMA-262 `Promise Resolve Functions`, without the check that it is the first call.
fn resolveWith(self: *Vm, p: *JsPromise, val: Value) Error!void {
    p.resolving = true;
    if (!val.isObjectLike()) return try self.settlePromise(p, true, val);
    if (val == .promise and val.promise == p) {
        return try self.settlePromise(p, false, .{ .err = try self.heap.newError("TypeError", "Chaining cycle detected for promise") });
    }
    const then = self.getNamed(val, "then") catch |err| return try self.settlePromise(p, false, try caught(self, err));
    if (!then.isCallable()) return try self.settlePromise(p, true, val);
    try self.enqueueMicrotask(.{
        .reaction = .{ .kind = .thenable, .on_fulfilled = then, .next_promise = p },
        .fulfilled = true,
        .arg = val,
    });
}

const Resolvers = struct { resolve: Value, reject: Value };

/// What both functions for a promise know. Only the first call of one counts.
const Resolving = struct { promise: *JsPromise, done: bool = false };

/// ECMA-262 `CreateResolvingFunctions`.
pub fn newResolvers(self: *Vm, p: *JsPromise) Error!Resolvers {
    const state = try self.heap.alloc().create(Resolving);
    state.* = .{ .promise = p };
    return .{
        .resolve = .{ .native_fn = try self.heap.newClosure("", resolver(true), state, 1) },
        .reject = .{ .native_fn = try self.heap.newClosure("", resolver(false), state, 1) },
    };
}

fn resolver(comptime fulfilled: bool) value.NativeFnPtr {
    return struct {
        fn call(vm_ptr: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
            const self: *Vm = @ptrCast(@alignCast(vm_ptr));
            const state: *Resolving = @ptrCast(@alignCast(ctx.?));
            if (state.done) return .undefined;
            state.done = true;
            const val = if (args.len > 0) args[0] else .undefined;
            if (fulfilled) try resolveWith(self, state.promise, val) else try self.settlePromise(state.promise, false, val);
            return .undefined;
        }
    }.call;
}

pub fn settlePromise(self: *Vm, p: *JsPromise, fulfilled: bool, val: Value) Error!void {
    if (p.state != .pending) return;
    p.state = if (fulfilled) .fulfilled else .rejected;
    p.result = val;
    if (!fulfilled and !p.handled and p.reactions.items.len == 0 and !muting.isMuted(self, val)) try noteRejected(self, p);
    // Also after an error, so that no module is left waiting for this.
    var result: Error!void = {};
    for (p.reactions.items) |reaction| {
        self.enqueueMicrotask(.{ .reaction = reaction, .fulfilled = fulfilled, .arg = val }) catch |err| {
            result = err;
        };
    }
    p.reactions.items.len = 0;
    return result;
}

fn noteRejected(self: *Vm, p: *JsPromise) Error!void {
    if (self.rejected_promises.items.len >= self.limits.max_unhandled_rejections) {
        self.noteElements(self.rejected_promises.items.len);
        dropHandled(self);
        if (self.rejected_promises.items.len >= self.limits.max_unhandled_rejections) {
            self.lost_rejections += 1;
            return;
        }
    }
    try self.rejected_promises.append(self.backing, p);
}

fn dropHandled(self: *Vm) void {
    const list = &self.rejected_promises;
    var kept: usize = 0;
    for (list.items) |p| if (!p.handled) {
        list.items[kept] = p;
        kept += 1;
    };
    list.items.len = kept;
}

/// ECMA-262 `HostPromiseRejectionTracker` for a promise that something handles now.
fn noteHandled(self: *Vm, p: *JsPromise) Error!void {
    if (p.handled) return;
    p.handled = true;
    if (!p.is_reported or origins.ofNow(self).has_muted_errors) return;
    const host = self.realmAt(p.realm).host orelse return;
    if (host.handled_late) |tell| try tell(host.ctx, p);
}

/// HTML, "notify about rejected promises".
fn tellRejected(self: *Vm) Error!void {
    if (self.rejected_promises.items.len == 0) return;
    dropHandled(self);
    defer {
        self.rejected_promises.items.len = 0;
        self.lost_rejections = 0;
    }
    // Each window hears of its own.
    std.mem.sort(*JsPromise, self.rejected_promises.items, {}, isOfEarlierRealm);
    var left: []const *JsPromise = self.rejected_promises.items;
    while (left.len > 0) {
        const realm = left[0].realm;
        var count: usize = 1;
        while (count < left.len and left[count].realm == realm) count += 1;
        try tellOne(self, self.realmAt(realm).host, left[0..count]);
        left = left[count..];
    }
}

fn isOfEarlierRealm(_: void, one: *JsPromise, other: *JsPromise) bool {
    return one.realm < other.realm;
}

fn tellOne(self: *Vm, realm_host: ?realms.Host, promises: []const *JsPromise) Error!void {
    if (realm_host) |host| if (host.rejected) |tell| {
        // Nobody knows which windows the others belong to.
        defer self.lost_rejections = 0;
        return try tell(host.ctx, promises, self.lost_rejections);
    };
    for (promises) |p| {
        if (self.unhandled_rejections.items.len >= self.limits.max_unhandled_rejections) break;
        try self.unhandled_rejections.append(self.backing, p.result);
    }
}

/// ECMA-262 `PerformPromiseThen`.
pub fn performThen(self: *Vm, p: *JsPromise, reaction: Reaction) Error!void {
    try noteHandled(self, p);
    if (p.state == .pending) return try p.reactions.append(self.heap.alloc(), reaction);
    try self.enqueueMicrotask(.{ .reaction = reaction, .fulfilled = p.state == .fulfilled, .arg = p.result });
}

/// ECMA-262 `Await`: go on with `reaction` once `val` is settled. What this throws,
/// script gets where it awaits.
pub fn awaitValue(self: *Vm, val: Value, reaction: Reaction) Error!void {
    try goOnAfter(self, try promiseToAwait(self, val), val, reaction);
}

/// The part of `awaitValue` that can throw. Null when `val` is no object, which needs
/// no promise.
pub fn promiseToAwait(self: *Vm, val: Value) Error!?*JsPromise {
    return if (val.isObjectLike()) try promiseFor(self, val) else null;
}

/// The other part, for code that must not suspend before it knows that nothing throws.
pub fn goOnAfter(self: *Vm, promise: ?*JsPromise, val: Value, reaction: Reaction) Error!void {
    if (promise) |p| return try performThen(self, p, reaction);
    try self.enqueueMicrotask(.{ .reaction = reaction, .fulfilled = true, .arg = val });
}

/// ECMA-262 `PromiseResolve` with the built-in constructor.
pub fn promiseFor(self: *Vm, val: Value) Error!*JsPromise {
    if (val == .promise) {
        const ctor = try self.getNamed(val, "constructor");
        if (ctor == .native_fn and ctor.native_fn == self.realm.promise_ctor) return val.promise;
    }
    const p = try self.heap.newPromise();
    try resolveWith(self, p, val);
    return p;
}

pub fn enqueueMicrotask(self: *Vm, task: Microtask) Error!void {
    // Not those that are over or running.
    const waiting = self.microtasks.items.len -| (self.microtasks_done + @intFromBool(self.draining_microtasks));
    if (waiting >= self.limits.max_microtasks) return error.MicrotaskLimitExceeded;
    try self.microtasks.append(self.backing, task);
    try self.chargeBigInt(job_cost);
}

/// To be called whenever the host has called script. Jobs run once no script is on the
/// stack, so that this does nothing where script made the host do that.
pub fn drainMicrotasks(self: *Vm) Error!void {
    if (self.isRunning()) return;
    self.draining_microtasks = true;
    defer {
        self.draining_microtasks = false;
        self.microtasks.items.len = 0;
        self.microtasks_done = 0;
        self.kept_during_job.clearRetainingCapacity();
        self.job_number += 1;
    }

    runAll(self) catch |err| {
        self.microtask_drops += 1;
        // Ending modules can add more, which will not run either.
        const done = &self.microtasks_done;
        while (done.* < self.microtasks.items.len) : (done.* += 1) {
            const task = self.microtasks.items[done.*];
            weak_references.dropped(task);
            evaluating.dropped(self, task, err);
        }
        try tellRejected(self);
        return err;
    };
    try tellRejected(self);
}

/// Whether no other job waits behind the one that runs.
pub fn isLastMicrotask(self: *const Vm) bool {
    return self.microtasks.items.len == self.microtasks_done + 1;
}

fn runAll(self: *Vm) Error!void {
    if (self.waiters.items.len > 0) atomics.expire(self) catch |err| return self.heap.reasonFor(err);
    try runJobs(self);
}

fn runJobs(self: *Vm) Error!void {
    const list = &self.microtasks;
    const done = &self.microtasks_done;
    while (done.* < list.items.len) {
        // Its values stay on the list until it is over.
        const task = list.items[done.*];
        self.safePoint();
        run(self, task) catch |err| return self.heap.reasonFor(err);
        done.* += 1;
        if (done.* * 2 >= list.items.len) {
            list.replaceRangeAssumeCapacity(0, done.*, &.{});
            done.* = 0;
        }
    }
}

fn run(self: *Vm, task: Microtask) Error!void {
    const reaction = task.reaction;
    switch (reaction.kind) {
        .async_resume => {
            const mode: AsyncResumeMode = if (task.fulfilled) .resume_ok else .resume_err;
            try self.stepAsyncFrame(reaction.async_frame.?, mode, task.arg);
        },
        .async_gen_resume => try self.resumeAsyncGenFromAwait(reaction.async_gen.?, task.fulfilled, task.arg),
        .thenable => {
            const made = try newResolvers(self, reaction.next_promise.?);
            const record = self.hold(&made);
            self.holds = &record;
            defer self.holds = record.outer;
            _ = self.callVisible(reaction.on_fulfilled, task.arg, &.{ made.resolve, made.reject }) catch |err| {
                _ = try self.callValue(made.reject, .undefined, &.{try caught(self, err)});
            };
        },
        .then => {
            const handler = if (task.fulfilled) reaction.on_fulfilled else reaction.on_rejected;
            if (!handler.isCallable()) return try finish(self, reaction, task.fulfilled, task.arg);
            if (self.callVisible(handler, .undefined, &.{task.arg})) |res| {
                try finish(self, reaction, true, res);
            } else |err| {
                try finish(self, reaction, false, try caught(self, err));
            }
        },
    }
}

fn finish(self: *Vm, reaction: Reaction, fulfilled: bool, val: Value) Error!void {
    if (reaction.next_promise) |p| {
        return if (fulfilled) try self.resolvePromise(p, val) else try self.settlePromise(p, false, val);
    }
    // Native code goes on in `on_fulfilled` or `on_rejected`.
    if (reaction.resolve == .undefined) return;
    // Nobody can catch what these throw.
    _ = self.callVisible(if (fulfilled) reaction.resolve else reaction.reject, .undefined, &.{val}) catch |err| {
        _ = try caught(self, err);
    };
}
