//! HTML, "unhandled promise rejections": what the window hears of promises that nothing handles.
//!
//! A checkpoint for microtasks leaves the promises here, as one task. That fires `unhandledrejection`
//! at each one that still nobody handles. When something handles such a promise later, a task of its
//! own fires `rejectionhandled`. The queue in `engine/loads.zig` runs these tasks between its own.

const std = @import("std");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const window = @import("window.zig");

const Bridge = bridge_mod.Bridge;
const JsPromise = js_mod.value.JsPromise;

/// The host may run script again and again without giving these tasks a turn.
const max_waiting = 4096;

const Item = struct {
    /// Those of one task have the same.
    task: u64,
    promise: *JsPromise,
    kind: enum { unhandled, handled_late },
};

pub const Queue = struct {
    items: std.ArrayList(Item) = .empty,
    /// How many at the start of `items` are over.
    done: usize = 0,

    pub fn waiting(self: *const Queue) []const Item {
        return self.items.items[self.done..];
    }

    pub fn nextId(self: *const Queue) ?u64 {
        const left = self.waiting();
        return if (left.len > 0) left[0].task else null;
    }

    pub fn clear(self: *Queue) void {
        self.items.clearRetainingCapacity();
        self.done = 0;
    }

    pub fn deinit(self: *Queue, allocator: std.mem.Allocator) void {
        self.items.deinit(allocator);
    }

    fn take(self: *Queue, task: u64) ?Item {
        const left = self.waiting();
        if (left.len == 0 or left[0].task != task) return null;
        const item = left[0];
        self.done += 1;
        if (self.done == self.items.items.len) self.clear();
        return item;
    }
};

fn bridgeOf(ctx: *anyopaque) *Bridge {
    return @ptrCast(@alignCast(ctx));
}

pub fn rejected(ctx: *anyopaque, promises: []const *JsPromise, lost: usize) js_mod.Error!void {
    const self = bridgeOf(ctx);
    if (self.dom.is_closed) return;
    const queue = &self.rejections;
    const room = max_waiting -| queue.waiting().len;
    const heard = promises[0..@min(promises.len, room)];
    try makeRoom(self, heard.len);
    const task = self.devtools.nextRequestId();
    for (heard) |promise| queue.items.appendAssumeCapacity(.{ .task = task, .promise = promise, .kind = .unhandled });
    try noteLost(self, lost + promises.len - heard.len);
}

pub fn handledLate(ctx: *anyopaque, promise: *JsPromise) js_mod.Error!void {
    const self = bridgeOf(ctx);
    promise.is_reported = false;
    if (self.dom.is_closed) return;
    if (self.rejections.waiting().len >= max_waiting) return noteLost(self, 1);
    try makeRoom(self, 1);
    self.rejections.items.appendAssumeCapacity(.{ .task = self.devtools.nextRequestId(), .promise = promise, .kind = .handled_late });
}

fn makeRoom(self: *Bridge, count: usize) !void {
    const queue = &self.rejections;
    if (queue.done >= max_waiting) {
        queue.items.replaceRangeAssumeCapacity(0, queue.done, &.{});
        queue.done = 0;
    }
    try queue.items.ensureUnusedCapacity(self.allocator, count);
}

fn noteLost(self: *Bridge, count: usize) !void {
    if (count == 0) return;
    var buf: [96]u8 = undefined;
    const message = std.fmt.bufPrint(&buf, "too many rejected promises: the page does not hear of {d}", .{count}) catch unreachable;
    try self.console.push(.warn, message);
}

/// Runs the next task. No script may be running. When the engine runs out of something, the page hears
/// of none of the other promises of the task.
pub fn run(self: *Bridge) !void {
    const queue = &self.rejections;
    const task = queue.nextId() orelse return;
    self.js.resetInstructionCount();
    errdefer while (queue.take(task)) |item| noteReported(item.promise);
    while (queue.take(task)) |item| {
        const held = .{item.promise};
        const record = self.js.inner.hold(&held);
        self.js.inner.holds = &record;
        defer self.js.inner.holds = record.outer;
        switch (item.kind) {
            .unhandled => {
                if (item.promise.handled) continue;
                defer noteReported(item.promise);
                if (self.world != 0 or !try window.dispatchRejection(self, .unhandledrejection, item.promise)) try log(self, item.promise);
            },
            .handled_late => if (self.world == 0) {
                _ = try window.dispatchRejection(self, .rejectionhandled, item.promise);
            },
        }
    }
}

fn noteReported(promise: *JsPromise) void {
    if (!promise.handled) promise.is_reported = true;
}

fn log(self: *Bridge, promise: *const JsPromise) !void {
    const reason = try promise.result.formatAlloc(self.allocator);
    defer self.allocator.free(reason);
    const message = try std.fmt.allocPrint(self.allocator, "script error: Uncaught (in promise) {s}", .{reason});
    defer self.allocator.free(message);
    try self.console.push(.err, message);
    if (self.host.exception_thrown) |tell| try tell(self.host.ctx, self, .{ .rejected = promise.result }, null);
    try self.js.inner.chargeElements(reason.len);
}
