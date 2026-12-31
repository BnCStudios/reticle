//! ECMA-262 `DisposeCapability`: what `using`, DisposableStack and AsyncDisposableStack
//! dispose of, and how. The last resource goes first, and what one throws does not keep
//! the others from being disposed of.

const std = @import("std");
const internal = @import("../value/internal.zig");
const promises = @import("promises.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Error = vm_mod.Error;
const Value = value.Value;
const Vm = vm_mod.Vm;

pub const Hint = enum { sync, async };

const Resource = struct {
    value: Value,
    /// Undefined for `await using` of null, which only waits.
    method: Value = .undefined,
    hint: Hint,
    how: enum {
        method_of_value,
        takes_value,
        /// `Symbol.dispose` where `Symbol.asyncDispose` is missing. Its result is not awaited.
        sync_method,
    } = .method_of_value,
};

/// `next` is called until it returns null, and then `end`.
pub const Capability = struct {
    resources: std.ArrayListUnmanaged(Resource) = .empty,
    needs_await: bool = false,
    has_awaited: bool = false,
    failure: ?Value = null,

    /// `AddDisposableResource` for a value with a method of its own.
    pub fn add(self: *Capability, vm: *Vm, val: Value, hint: Hint) Error!void {
        if (val.isNullish()) {
            if (hint == .async) try self.append(vm, .{ .value = .undefined, .hint = hint });
            return;
        }
        if (!val.isObjectLike()) return vm.throwJsError("TypeError", "A resource must be an object, null or undefined");
        var resource: Resource = .{ .value = val, .hint = hint };
        if (hint == .async) resource.method = try methodOf(vm, val, vm.sym_async_dispose);
        if (resource.method == .undefined) {
            resource.method = try methodOf(vm, val, vm.sym_dispose);
            if (hint == .async) resource.how = .sync_method;
        }
        if (resource.method == .undefined) return vm.throwJsError("TypeError", "The resource has no method to dispose of it");
        try self.append(vm, resource);
    }

    /// Call `callback` with `val`, or with nothing, in the place of a resource.
    pub fn addCallback(self: *Capability, vm: *Vm, callback: Value, val: ?Value, hint: Hint) Error!void {
        try self.append(vm, .{
            .value = val orelse .undefined,
            .method = callback,
            .hint = hint,
            .how = if (val == null) .method_of_value else .takes_value,
        });
    }

    fn append(self: *Capability, vm: *Vm, resource: Resource) Error!void {
        if (self.resources.items.len >= vm.limits.heap.max_heap_objects) return error.HeapLimitExceeded;
        try vm.heap.checkGrowth(&self.resources);
        try self.resources.append(vm.heap.alloc(), resource);
    }

    /// Dispose of resources up to one that has to be awaited. Returns what to await, or null
    /// when all are gone. When that is rejected, `fail` takes the reason.
    pub fn next(self: *Capability, vm: *Vm) Error!?Value {
        while (self.resources.items.len > 0) {
            const last = self.resources.items[self.resources.items.len - 1];
            if (last.hint == .sync and self.needs_await and !self.has_awaited) {
                self.needs_await = false;
                return .undefined;
            }
            self.resources.items.len -= 1;
            try vm.chargeElements(1);
            if (last.method == .undefined) {
                self.needs_await = true;
                continue;
            }
            const args: []const Value = if (last.how == .takes_value) &.{last.value} else &.{};
            const result = vm.callValue(last.method, if (last.how == .takes_value) .undefined else last.value, args) catch |err| {
                const thrown = try promises.caught(vm, err);
                if (last.how != .sync_method) {
                    try self.fail(vm, thrown);
                    continue;
                }
                const rejected = try vm.heap.newPromise();
                try vm.settlePromise(rejected, false, thrown);
                self.has_awaited = true;
                return .{ .promise = rejected };
            };
            if (last.hint == .sync) continue;
            self.has_awaited = true;
            return if (last.how == .sync_method) .undefined else result;
        }
        if (!self.needs_await or self.has_awaited) return null;
        self.needs_await = false;
        return .undefined;
    }

    /// Note what was thrown before the resources are disposed of, or by one of them.
    pub fn fail(self: *Capability, vm: *Vm, thrown: Value) Error!void {
        const before = self.failure orelse {
            self.failure = thrown;
            return;
        };
        // A generator that is made to return has not failed yet.
        const is_return = before == .symbol and before.symbol == vm.return_marker;
        self.failure = if (is_return) thrown else try suppressed(vm, thrown, before);
    }

    pub fn end(self: *const Capability, vm: *Vm) Error!void {
        vm.thrown = self.failure orelse return;
        return error.JsException;
    }

    /// `next` and `end` where nothing is awaited.
    pub fn finish(self: *Capability, vm: *Vm) Error!void {
        while (try self.next(vm)) |_| {}
        try self.end(vm);
    }
};

/// ECMA-262 `GetMethod`.
fn methodOf(vm: *Vm, val: Value, name: *value.JsSymbol) Error!Value {
    const method = try vm.getSymbolProperty(val, name);
    if (method.isNullish()) return .undefined;
    if (!method.isCallable()) return vm.throwJsError("TypeError", "The method to dispose of a resource is not a function");
    return method;
}

fn suppressed(vm: *Vm, thrown: Value, before: Value) Error!Value {
    const err: Value = .{ .err = try vm.heap.newError("SuppressedError", "") };
    try defineSuppressed(vm, err, thrown, before);
    return err;
}

pub fn defineSuppressed(vm: *Vm, err: Value, thrown: Value, before: Value) Error!void {
    const props = (try @import("objects.zig").ensureProps(vm, err)).?;
    try props.defineHidden(vm.heap.alloc(), "error", thrown);
    try props.defineHidden(vm.heap.alloc(), "suppressed", before);
}

/// The resources of a block. The compiler keeps them in a variable that script cannot see.
pub const Scope = internal.Slot(Capability, "scope of using");

pub fn openScope(vm: *Vm) Error!Value {
    return try Scope.create(vm, vm.realm.object_proto, .{});
}
