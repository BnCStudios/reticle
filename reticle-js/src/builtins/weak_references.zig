//! WeakRef and FinalizationRegistry, and what can be the key of a weak collection.

const std = @import("std");
const common = @import("common.zig");
const install_fn = @import("install.zig");
const instances = @import("../vm/instances.zig");
const internal = @import("../value/internal.zig");
const realms = @import("../realm.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Error = vm_mod.Error;
const Microtask = @import("../vm/promises.zig").Microtask;
const Value = value.Value;
const Vm = vm_mod.Vm;
const arg = common.arg;
const native = common.native;

/// ECMA-262 `CanBeHeldWeakly`: an object, or a symbol that `Symbol.for` does not return.
pub fn canBeHeld(vm: *Vm, val: Value) Error!bool {
    if (val != .symbol) return val.isObjectLike();
    try vm.chargeSearch(vm.symbol_registry.items.len, 0);
    return for (vm.symbol_registry.items) |entry| {
        if (entry.sym == val.symbol) break false;
    } else true;
}

// ---- WeakRef ----

const WeakRef = internal.Slot(struct {
    target: internal.Weak,
    /// The job that keeps the target alive already.
    kept_in: ?u64 = null,
}, "WeakRef");

pub fn makeWeakRef(vm: *Vm) Error!Value {
    const proto = try vm.heap.newObject(vm.realm.object_proto);
    vm.realm.weak_ref_proto = proto;
    const ctor = try install_fn.hiddenConstructor(vm, "WeakRef", 1, native(constructWeakRef), null, proto);
    try install_fn.method(vm, proto, "deref", 0, native(deref));
    try install_fn.toStringTag(vm, proto, "WeakRef");
    return .{ .native_fn = ctor };
}

fn constructWeakRef(vm: *Vm, _: Value, args: []const Value) Error!Value {
    const new_target = try instances.needNewTarget(vm, "WeakRef");
    const target = arg(args, 0);
    if (!try canBeHeld(vm, target)) return vm.throwJsError("TypeError", "Invalid target of a WeakRef");
    const made = try WeakRef.create(vm, try instances.instanceProto(vm, new_target, .weak_ref_proto), .{ .target = .{ .target = target } });
    _ = try deref(vm, made, &.{});
    return made;
}

fn deref(vm: *Vm, this_val: Value, _: []const Value) Error!Value {
    const ref = try WeakRef.need(vm, this_val);
    const target = ref.target.target orelse return .undefined;
    if (ref.kept_in != vm.job_number) {
        try vm.keepDuringJob(target);
        ref.kept_in = vm.job_number;
    }
    return target;
}

// ---- FinalizationRegistry ----

const Registry = struct {
    cleanup: Value,
    cells: std.ArrayListUnmanaged(Cell) = .empty,
    /// A job for the targets that are gone is waiting.
    is_due: bool = false,

    const Cell = struct {
        target: internal.Weak,
        held: Value,
        /// What `unregister` takes.
        token: internal.Weak,
    };

    pub fn collected(self: *Registry, vm: *Vm) void {
        if (self.is_due) return;
        const has_dead = for (self.cells.items) |cell| {
            if (cell.target.target == null) break true;
        } else false;
        if (!has_dead) return;
        // Without memory for the job the next collection tries again.
        self.is_due = if (self.schedule(vm)) true else |_| false;
    }

    /// What the callback throws rejects a promise that nothing handles.
    fn schedule(self: *Registry, vm: *Vm) Error!void {
        // The window of the callback hears of that, not the one whose script ran when the
        // collection came, which can be of another origin.
        const before = vm.enter(realms.ofFunction(vm, self.cleanup));
        defer _ = vm.enter(before);
        try vm.enqueueMicrotask(.{
            .reaction = .{
                .on_fulfilled = .{ .native_fn = try vm.heap.newClosure("", cleanUp, self, 0) },
                .next_promise = try vm.heap.newPromise(),
            },
            .fulfilled = true,
            .arg = .undefined,
        });
    }

    fn cleanUp(vm_ptr: *anyopaque, ctx: ?*anyopaque, _: Value, _: []const Value) anyerror!Value {
        const vm = common.vmFromOpaque(vm_ptr);
        const self: *Registry = @ptrCast(@alignCast(ctx.?));
        self.is_due = false;
        var i: usize = 0;
        var has_called = false;
        while (true) {
            if (i >= self.cells.items.len) {
                // The callback can have moved others to where this has been.
                if (!has_called) return .undefined;
                has_called = false;
                i = 0;
                continue;
            }
            try vm.chargeElements(1);
            if (self.cells.items[i].target.target != null) {
                i += 1;
                continue;
            }
            const held = self.cells.swapRemove(i).held;
            has_called = true;
            _ = vm.callHolding(.{self}, self.cleanup, .undefined, &.{held}) catch |err| {
                // The others get a job of their own.
                const thrown = vm.thrown;
                self.collected(vm);
                vm.thrown = thrown;
                return err;
            };
        }
    }
};

/// `task` will not run. The next collection makes another job if it was one of a registry.
pub fn dropped(task: Microtask) void {
    const callback = task.reaction.on_fulfilled;
    if (callback != .native_fn or callback.native_fn.func != &Registry.cleanUp) return;
    const registry: *Registry = @ptrCast(@alignCast(callback.native_fn.ctx.?));
    registry.is_due = false;
}

const RegistrySlot = internal.Slot(Registry, "FinalizationRegistry");

pub fn makeRegistry(vm: *Vm) Error!Value {
    const proto = try vm.heap.newObject(vm.realm.object_proto);
    vm.realm.finalization_registry_proto = proto;
    const ctor = try install_fn.hiddenConstructor(vm, "FinalizationRegistry", 1, native(constructRegistry), null, proto);
    try install_fn.method(vm, proto, "register", 2, native(register));
    try install_fn.method(vm, proto, "unregister", 1, native(unregister));
    try install_fn.toStringTag(vm, proto, "FinalizationRegistry");
    return .{ .native_fn = ctor };
}

fn constructRegistry(vm: *Vm, _: Value, args: []const Value) Error!Value {
    const new_target = try instances.needNewTarget(vm, "FinalizationRegistry");
    const cleanup = try common.callbackArg(vm, args);
    return try RegistrySlot.create(vm, try instances.instanceProto(vm, new_target, .finalization_registry_proto), .{ .cleanup = cleanup });
}

fn register(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
    const registry = try RegistrySlot.need(vm, this_val);
    const target = arg(args, 0);
    const token = arg(args, 2);
    if (!try canBeHeld(vm, target)) return vm.throwJsError("TypeError", "Invalid target of a FinalizationRegistry");
    if (target.strictEquals(arg(args, 1))) return vm.throwJsError("TypeError", "The held value must not be the target");
    if (token != .undefined and !try canBeHeld(vm, token)) return vm.throwJsError("TypeError", "Invalid unregister token");
    if (registry.cells.items.len >= vm.limits.max_collection_entries) return vm.throwJsError("RangeError", "FinalizationRegistry maximum size exceeded");
    vm.heap.noteWeak();
    try vm.chargeElements(common.insert_cost);
    try vm.heap.checkGrowth(&registry.cells);
    try registry.cells.append(vm.heap.alloc(), .{
        .target = .{ .target = target },
        .held = arg(args, 1),
        .token = .{ .target = if (token == .undefined) null else token },
    });
    return .undefined;
}

fn unregister(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
    const registry = try RegistrySlot.need(vm, this_val);
    const token = arg(args, 0);
    if (!try canBeHeld(vm, token)) return vm.throwJsError("TypeError", "Invalid unregister token");
    const cells = &registry.cells;
    try vm.chargeElements(cells.items.len);
    var kept: usize = 0;
    for (cells.items) |cell| {
        if (cell.token.target) |own| if (own.strictEquals(token)) continue;
        cells.items[kept] = cell;
        kept += 1;
    }
    defer cells.items.len = kept;
    return .{ .bool_val = kept < cells.items.len };
}
