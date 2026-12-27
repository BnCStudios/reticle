//! Linking: every module gets its environment, with its imports and functions.

const std = @import("std");
const bytecode = @import("../bytecode.zig");
const entries = @import("entries.zig");
const namespaces = @import("namespaces.zig");
const references = @import("references.zig");
const resolving = @import("resolving.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");
const Module = @import("../modules.zig").Module;

const Error = vm_mod.Error;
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
        module.status = .linking;
        module.index = self.count;
        module.lowest = self.count;
        self.count += 1;
    }

    fn run(self: *Walk) Error!void {
        while (self.path.items.len > 0) {
            try self.vm.chargeElements(4);
            const at = &self.path.items[self.path.items.len - 1];
            const module = at.module;
            if (at.next < module.loaded.len) {
                const required = try module.required(self.vm, at.next);
                switch (required.status) {
                    .new => return self.vm.throwJsError("TypeError", "Module is not loaded"),
                    // It is looked at again when it is done.
                    .unlinked => try self.enter(required),
                    .linking => {
                        module.lowest = @min(module.lowest, required.lowest);
                        at.next += 1;
                    },
                    .linked, .evaluating, .evaluating_async, .evaluated => at.next += 1,
                }
                continue;
            }
            try initialize(self.vm, module);
            if (module.lowest == module.index) try self.complete(module);
            _ = self.path.pop();
        }
    }

    /// The cycle that begins with `module` stays linked, also when another module fails later.
    fn complete(self: *Walk, module: *Module) Error!void {
        const first = std.mem.lastIndexOfScalar(*Module, self.open.items, module).?;
        const cycle = self.open.items[first..];
        for (cycle) |m| for (m.imports) |reference| try reference.locate(self.vm);
        for (cycle) |m| m.status = .linked;
        self.open.items.len = first;
    }
};

/// `Link`. When this fails it can be tried again.
pub fn link(vm: *Vm, module: *Module) Error!void {
    switch (module.status) {
        .unlinked => {},
        .linked, .evaluating_async, .evaluated => return,
        .new, .linking, .evaluating => return vm.throwJsError("TypeError", "Module is not loaded"),
    }
    // The references of a module are nowhere else while its functions are made.
    vm.blind += 1;
    defer vm.blind -= 1;
    var walk: Walk = .{ .vm = vm };
    defer {
        walk.path.deinit(vm.backing);
        walk.open.deinit(vm.backing);
    }
    errdefer for (walk.open.items) |m| {
        m.status = .unlinked;
    };
    try walk.enter(module);
    try walk.run();
}

/// `InitializeEnvironment`.
fn initialize(vm: *Vm, module: *Module) Error!void {
    for (module.entries.exports) |e| {
        if (e.what != .other) continue;
        _ = try need(vm, module, e.name);
    }
    const alloc = vm.heap.alloc();
    const env = try vm.heap.newEnv(vm.realm.global_env);
    module.env = env;
    const chunk = module.chunk orelse return try env.defineKept(alloc, entries.default_name, .undefined, false);
    try env.defineKept(alloc, bytecode.this_name, .undefined, true);
    const imports = module.entries.imports;
    try env.bindings.ensureUnusedCapacity(alloc, imports.len);
    var refs: std.ArrayListUnmanaged(*references.Reference) = .empty;
    for (imports) |i| {
        const source = try module.required(vm, i.from.request);
        const found: resolving.Resolution = if (i.from.name) |name| try need(vm, source, name) else .{ .namespace = source };
        env.bindings.appendAssumeCapacity(switch (found) {
            .variable => |v| binding: {
                const binding, const reference = try references.import(vm, i.local, v.module, v.name);
                try refs.append(alloc, reference);
                break :binding binding;
            },
            .namespace => |m| .{ .name = i.local, .val = .{ .object = try namespaces.namespaceOf(vm, m) }, .is_const = true },
            .none, .ambiguous => unreachable,
        });
        vm.noteScope(env, i.local);
    }
    module.imports = refs.items;
    var scope = env;
    const before = vm.enter(vm.realmAt(vm.chunks.items[chunk].realm));
    defer _ = vm.enter(before);
    _ = try vm.runCode(chunk, vm.chunks.items[chunk].body_ip, &scope, .undefined, null);
}

fn need(vm: *Vm, module: *Module, name: []const u8) Error!resolving.Resolution {
    return switch (try resolving.resolve(vm, module, name)) {
        .none => vm.throwJsError("SyntaxError", "A module does not have an export that is imported from it"),
        .ambiguous => vm.throwJsError("SyntaxError", "An imported name is exported by several modules"),
        else => |found| found,
    };
}
