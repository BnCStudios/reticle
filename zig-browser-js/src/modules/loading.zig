//! Getting the modules that a module needs, and those that they need, from the
//! embedder.

const std = @import("std");
const dynamic_import = @import("dynamic_import.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");
const Module = @import("../modules.zig").Module;

const Error = vm_mod.Error;
const Value = value.Value;
const Vm = vm_mod.Vm;

/// A request to the embedder. It stays valid until it is answered or script runs after that.
pub const Load = struct {
    specifier: []const u8,
    /// The import attribute `type`.
    type: ?[]const u8,
    /// The module that asks; null for a script.
    referrer: ?*Module,
    /// The embedder's number for the script or module that asks, if it has one.
    host: ?usize,
    waiting: union(enum) {
        graph: struct { graph: *Graph, request: u32 },
        import: *value.JsPromise,
        nothing,
    },
    /// Where it is in `State.loads`.
    index: usize = 0,
};

pub const Loaded = union(enum) { module: *Module, failed: Value };

/// The modules that `loadRequested` was called for.
const Graph = struct {
    promise: *value.JsPromise,
    seen: std.AutoHashMapUnmanaged(usize, void) = .empty,
    modules: std.ArrayListUnmanaged(*Module) = .empty,
    /// How many of `modules` have been asked for what they need.
    asked: usize = 0,
    is_asking: bool = false,
    /// Requests without an answer.
    pending: usize = 0,

    fn add(self: *Graph, vm: *Vm, module: *Module) Error!void {
        // Everything that a module needs is there once it is no longer new.
        if (module.status != .new) return;
        if ((try self.seen.getOrPut(vm.heap.alloc(), module.id)).found_existing) return;
        try self.modules.append(vm.heap.alloc(), module);
    }

    /// Ask for what the added modules need. An embedder that answers at once gets
    /// here again; the first call does all the work, so that this does not nest.
    fn proceed(self: *Graph, vm: *Vm) Error!void {
        if (self.is_asking) return;
        self.is_asking = true;
        defer self.is_asking = false;
        while (self.asked < self.modules.items.len) {
            const module = self.modules.items[self.asked];
            self.asked += 1;
            for (module.entries.requests, 0..) |request, i| {
                if (self.promise.state != .pending) return;
                try vm.chargeElements(8);
                if (!request.isSupported()) return try self.fail(vm, .{ .err = try vm.heap.newError("SyntaxError", "Unsupported import attribute") });
                if (module.loaded[i]) |known| {
                    try self.add(vm, known);
                    continue;
                }
                self.pending += 1;
                try ask(vm, .{
                    .specifier = request.specifier,
                    .type = request.kind(),
                    .referrer = module,
                    .host = module.host,
                    .waiting = .{ .graph = .{ .graph = self, .request = @intCast(i) } },
                });
            }
        }
        if (self.pending > 0 or self.promise.state != .pending) return;
        for (self.modules.items) |m| if (m.status == .new) {
            m.status = .unlinked;
        };
        try vm.resolvePromise(self.promise, .undefined);
    }

    fn fail(self: *Graph, vm: *Vm, reason: Value) Error!void {
        try vm.settlePromise(self.promise, false, reason);
    }
};

/// `LoadRequestedModules`. The module keeps the promise.
pub fn loadRequested(vm: *Vm, module: *Module) Error!*value.JsPromise {
    const graph = try vm.heap.alloc().create(Graph);
    graph.* = .{ .promise = try vm.heap.newPromise() };
    module.loading = graph.promise;
    try graph.add(vm, module);
    try graph.proceed(vm);
    return graph.promise;
}

/// `HostLoadImportedModule`.
pub fn ask(vm: *Vm, request: Load) Error!void {
    const load = try vm.heap.alloc().create(Load);
    load.* = request;
    load.index = vm.realm.modules.loads.items.len;
    try vm.realm.modules.loads.append(vm.heap.alloc(), load);
    const loader = vm.realm.module_loader orelse {
        return try finishLoad(vm, load, .{ .failed = .{ .err = try vm.heap.newError("TypeError", "Module loading is not supported") } });
    };
    vm.blind += 1;
    defer vm.blind -= 1;
    loader.load(loader.ctx, load) catch |err| {
        if (err != error.JsException) return err;
        try finishLoad(vm, load, .{ .failed = takeThrown(vm) });
    };
}

/// `FinishLoadingImportedModule`. Only the first answer counts.
pub fn finishLoad(vm: *Vm, load: *Load, result: Loaded) Error!void {
    const waiting = load.waiting;
    if (waiting == .nothing) return;
    load.waiting = .nothing;
    const loads = &vm.realm.modules.loads;
    _ = loads.swapRemove(load.index);
    if (load.index < loads.items.len) loads.items[load.index].index = load.index;
    switch (waiting) {
        .nothing => unreachable,
        .import => |promise| try dynamic_import.proceed(vm, promise, result),
        .graph => |w| {
            w.graph.pending -= 1;
            switch (result) {
                .failed => |reason| try w.graph.fail(vm, reason),
                .module => |m| {
                    load.referrer.?.loaded[w.request] = m;
                    try w.graph.add(vm, m);
                    try w.graph.proceed(vm);
                },
            }
        },
    }
}

pub fn takeThrown(vm: *Vm) Value {
    defer vm.thrown = null;
    return vm.thrown orelse .undefined;
}
