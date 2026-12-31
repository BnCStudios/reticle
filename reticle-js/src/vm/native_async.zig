//! Built-ins that wait as async functions do.

const promises = @import("promises.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Error = vm_mod.Error;
const Value = value.Value;
const Vm = vm_mod.Vm;

/// Why `step` runs.
pub const Input = union(enum) {
    start,
    /// What was awaited.
    value: Value,
    /// The reason why what was awaited is rejected.
    thrown: Value,
};

pub const Output = union(enum) {
    awaits: Value,
    returns: Value,
};

/// Run `T.step(*T, *Vm, Input) Error!Output` until it returns, again after each value that it
/// awaits. What it throws rejects the promise, which is the result.
pub fn start(vm: *Vm, state: anytype) Error!Value {
    const T = @TypeOf(state);
    const task = try vm.heap.alloc().create(Task(T));
    task.* = .{ .state = state, .promise = try vm.heap.newPromise() };
    const promise = task.promise;
    try task.run(vm, .start);
    return .{ .promise = promise };
}

fn Task(comptime T: type) type {
    return struct {
        state: T,
        promise: *value.JsPromise,

        const Self = @This();

        fn run(self: *Self, vm: *Vm, first: Input) Error!void {
            const record = vm.hold(&self);
            vm.holds = &record;
            defer vm.holds = record.outer;
            var input = first;
            while (true) {
                const output = self.state.step(vm, input) catch |err| return try vm.settlePromise(self.promise, false, try promises.caught(vm, err));
                switch (output) {
                    .returns => |val| return try vm.resolvePromise(self.promise, val),
                    .awaits => |val| {
                        const promise = promises.promiseToAwait(vm, val) catch |err| {
                            input = .{ .thrown = try promises.caught(vm, err) };
                            continue;
                        };
                        return try promises.goOnAfter(vm, promise, val, .{
                            .on_fulfilled = .{ .native_fn = try vm.heap.newClosure("", resumed(true), self, 1) },
                            .on_rejected = .{ .native_fn = try vm.heap.newClosure("", resumed(false), self, 1) },
                        });
                    },
                }
            }
        }

        fn resumed(comptime fulfilled: bool) value.NativeFnPtr {
            return struct {
                fn call(vm: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
                    const self: *Self = @ptrCast(@alignCast(ctx.?));
                    try self.run(@ptrCast(@alignCast(vm)), if (fulfilled) .{ .value = args[0] } else .{ .thrown = args[0] });
                    return .undefined;
                }
            }.call;
        }
    };
}
