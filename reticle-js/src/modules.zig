//! Modules as in ECMA-262, section 16.2. The embedder makes a module from source
//! text or from a value, finds the modules that it imports through a `Loader`,
//! links it and evaluates it.
//!
//! Modules live as long as their realm, which has them all in `Realm.modules`.

const std = @import("std");
const entries = @import("modules/entries.zig");
const json = @import("builtins/json.zig");
const parser = @import("parser.zig");
const references = @import("modules/references.zig");
const value = @import("value.zig");
const vm_mod = @import("vm.zig");

const Error = vm_mod.Error;
const Value = value.Value;
const Vm = vm_mod.Vm;

pub const Load = @import("modules/loading.zig").Load;
pub const Loaded = @import("modules/loading.zig").Loaded;
pub const loadRequested = @import("modules/loading.zig").loadRequested;
pub const finishLoad = @import("modules/loading.zig").finishLoad;
pub const link = @import("modules/linking.zig").link;
pub const evaluate = @import("modules/evaluating.zig").evaluate;
pub const namespaceOf = @import("modules/namespaces.zig").namespaceOf;

/// What the embedder does for modules.
pub const Loader = struct {
    ctx: *anyopaque,
    /// Find the module that `load` asks for and pass it to `finishLoad`, at once or
    /// later. The same request of the same module must get the same answer. What
    /// this throws is the answer too.
    load: *const fn (ctx: *anyopaque, load: *Load) Error!void,
    /// The number in this realm for the script or module that has the number `host` in the realm whose
    /// loader has the context `owner`. Without it, such a script has none here.
    adopt: ?*const fn (ctx: *anyopaque, owner: *anyopaque, host: usize) Error!?usize = null,
    /// Give the new `import.meta` of `module` its properties.
    meta: ?*const fn (ctx: *anyopaque, module: *Module, meta: *value.JsObject) Error!void = null,
};

pub const State = struct {
    all: std.ArrayListUnmanaged(*Module) = .empty,
    /// Requests that the embedder has not answered.
    loads: std.ArrayListUnmanaged(*Load) = .empty,
    /// How many modules have begun to wait for something.
    waits: u64 = 0,
};

pub const Status = enum { new, unlinked, linking, linked, evaluating, evaluating_async, evaluated };

pub const Module = struct {
    /// Where it is in `State.all`.
    id: usize,
    /// A number for the embedder's own use.
    host: usize,
    entries: entries.Entries = .{},
    /// Places in `entries.exports`.
    exports: std.StringHashMapUnmanaged(u32) = .empty,
    /// The answers to `entries.requests`.
    loaded: []?*Module = &.{},
    /// Null for a module that is only a value.
    chunk: ?u32 = null,
    /// The default export of such a module.
    default: Value = .undefined,
    env: ?*value.Env = null,
    imports: []*references.Reference = &.{},
    namespace: ?*value.JsObject = null,
    meta: ?*value.JsObject = null,
    /// What `loadRequested` returned last.
    loading: ?*value.JsPromise = null,

    status: Status = .new,
    /// Set when evaluation has failed.
    failure: ?Value = null,
    /// Of the search for cycles while linking or evaluating.
    index: usize = 0,
    lowest: usize = 0,
    /// The first module of its cycle to be evaluated.
    cycle_root: ?*Module = null,
    /// Set in a cycle root: what `evaluate` returns.
    promise: ?*value.JsPromise = null,
    /// The place in the order of waiting modules, while it waits.
    wait: ?u64 = null,
    /// Dependencies that are not finished, and modules that wait for this one.
    pending: usize = 0,
    parents: std.ArrayListUnmanaged(*Module) = .empty,
    is_ready: bool = false,
    /// While failing passes to `parents`: which is next, and where this one got it from.
    next_parent: usize = 0,
    failed_from: ?*Module = null,

    pub fn required(self: *const Module, vm: *Vm, request: u32) Error!*Module {
        return self.loaded[request] orelse vm.throwJsError("TypeError", "Module is not loaded");
    }

    /// The code that is still to be run.
    pub fn waitingCode(self: *const Module) ?u32 {
        return if (self.status == .evaluated) null else self.chunk;
    }
};

fn create(vm: *Vm, host: usize) Error!*Module {
    const alloc = vm.heap.alloc();
    try vm.heap.countObj();
    const module = try alloc.create(Module);
    module.* = .{ .id = vm.realm.modules.all.items.len, .host = host };
    try vm.realm.modules.all.append(alloc, module);
    return module;
}

/// A module with this text. An error in its syntax is thrown.
pub fn fromSource(vm: *Vm, source: []const u8, host: usize) Error!*Module {
    return compile(vm, source, host) catch |err| switch (err) {
        error.InvalidSyntax, error.CompileError => vm.throwJsError("SyntaxError", "Invalid module"),
        else => err,
    };
}

fn compile(vm: *Vm, source: []const u8, host: usize) Error!*Module {
    const shape = value.string.shapeOf(source);
    const text = try vm.backing.alloc(u8, shape.len);
    defer vm.backing.free(text);
    value.string.writeText(text, source);
    var program = try parser.parseModule(vm.backing, text, vm.limits.parser);
    defer program.deinit();
    const module = try create(vm, host);
    const added = try vm.units.add(&vm.chunks, vm.heap.cells, &program, .script);
    for (vm.chunks.items[added.base..][0..added.len]) |*chunk| {
        chunk.module = module;
        chunk.origin.host = host;
        chunk.realm = vm.realm.id;
    }
    module.chunk = added.base;
    try setEntries(vm, module, program.module.?.*);
    return module;
}

pub fn fromJson(vm: *Vm, text: []const u8, host: usize) Error!*Module {
    const source: Value = .{ .string = try vm.heap.newString(text) };
    const val = json.parse(@ptrCast(vm), null, .undefined, &.{source}) catch |err| return vm.mapNativeError(err);
    return try fromValue(vm, val, host);
}

/// A module whose only export, `default`, is `val`.
pub fn fromValue(vm: *Vm, val: Value, host: usize) Error!*Module {
    const module = try create(vm, host);
    module.default = val;
    try setEntries(vm, module, .{ .exports = &.{.{ .name = "default", .what = .{ .local = entries.default_name } }} });
    return module;
}

fn setEntries(vm: *Vm, module: *Module, declared: entries.Entries) Error!void {
    const alloc = vm.heap.alloc();
    module.entries = try declared.clone(alloc);
    for (module.entries.exports, 0..) |e, i| try module.exports.put(alloc, e.name, @intCast(i));
    module.loaded = try alloc.alloc(?*Module, module.entries.requests.len);
    @memset(module.loaded, null);
}

pub fn importMeta(vm: *Vm, module: *Module) Error!Value {
    if (module.meta == null) {
        const meta = try vm.heap.newObject(null);
        vm.blind += 1;
        defer vm.blind -= 1;
        if (vm.realm.module_loader) |loader| if (loader.meta) |fill| try fill(loader.ctx, module, meta);
        module.meta = meta;
    }
    return .{ .object = module.meta.? };
}
