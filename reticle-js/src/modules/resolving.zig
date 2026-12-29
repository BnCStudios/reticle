//! Finding what the name of an export stands for.

const std = @import("std");
const string = @import("../value/string.zig");
const vm_mod = @import("../vm.zig");
const Module = @import("../modules.zig").Module;

const Error = vm_mod.Error;
const Vm = vm_mod.Vm;

pub const Resolution = union(enum) {
    none,
    /// Different variables, by way of `export *`.
    ambiguous,
    variable: struct { module: *Module, name: []const u8 },
    namespace: *Module,

    fn eql(a: Resolution, b: Resolution) bool {
        return switch (a) {
            .variable => |x| b == .variable and b.variable.module == x.module and std.mem.eql(u8, x.name, b.variable.name),
            .namespace => |m| b == .namespace and b.namespace == m,
            else => false,
        };
    }
};

const Place = struct { module: *Module, name: []const u8 };

const Places = std.HashMapUnmanaged(Place, void, struct {
    pub fn hash(_: @This(), p: Place) u64 {
        return std.hash.Wyhash.hash(p.module.id, p.name);
    }
    pub fn eql(_: @This(), a: Place, b: Place) bool {
        return a.module == b.module and std.mem.eql(u8, a.name, b.name);
    }
}, std.hash_map.default_max_load_percentage);

/// `ResolveExport`. All the places that `export *` leads to are searched in one
/// go: the export is ambiguous when two of them have different answers.
pub fn resolve(vm: *Vm, module: *Module, name: []const u8) Error!Resolution {
    var arena = std.heap.ArenaAllocator.init(vm.backing);
    defer arena.deinit();
    var seen: Places = .empty;
    var todo: std.ArrayListUnmanaged(Place) = .empty;
    try todo.append(arena.allocator(), .{ .module = module, .name = name });
    var found: Resolution = .none;
    while (todo.pop()) |at| {
        try vm.chargeElements(4);
        const m = at.module;
        // Circles lead nowhere.
        if ((try seen.getOrPut(arena.allocator(), at)).found_existing) continue;
        const place = m.exports.get(at.name) orelse {
            if (std.mem.eql(u8, at.name, "default")) continue;
            for (m.entries.stars) |request| {
                try vm.chargeElements(1);
                try todo.append(arena.allocator(), .{ .module = try m.required(vm, request), .name = at.name });
            }
            continue;
        };
        const answer: Resolution = switch (m.entries.exports[place].what) {
            .local => |local| .{ .variable = .{ .module = m, .name = local } },
            .other => |from| answer: {
                const source = try m.required(vm, from.request);
                if (from.name) |n| {
                    try todo.append(arena.allocator(), .{ .module = source, .name = n });
                    continue;
                }
                break :answer .{ .namespace = source };
            },
        };
        if (found == .none) found = answer else if (!found.eql(answer)) return .ambiguous;
    }
    return found;
}

/// The names that `module` exports, also through `export *`, in the order of their
/// UTF-16 code units. The caller frees the list with `vm.backing`.
pub fn exportedNames(vm: *Vm, module: *Module) Error![][]const u8 {
    var arena = std.heap.ArenaAllocator.init(vm.backing);
    defer arena.deinit();
    const alloc = arena.allocator();
    var names: std.StringArrayHashMapUnmanaged(void) = .empty;
    var seen: std.AutoHashMapUnmanaged(usize, void) = .empty;
    var todo: std.ArrayListUnmanaged(*Module) = .empty;
    try todo.append(alloc, module);
    while (todo.pop()) |m| {
        if ((try seen.getOrPut(alloc, m.id)).found_existing) continue;
        try vm.chargeElements(4 * (m.entries.exports.len + m.entries.stars.len));
        for (m.entries.exports) |e| {
            if (m == module or !std.mem.eql(u8, e.name, "default")) try names.put(alloc, e.name, {});
        }
        for (m.entries.stars) |request| try todo.append(alloc, try m.required(vm, request));
    }
    const sorted = try vm.backing.dupe([]const u8, names.keys());
    std.mem.sortUnstable([]const u8, sorted, {}, comesBefore);
    return sorted;
}

fn comesBefore(_: void, a: []const u8, b: []const u8) bool {
    return string.order(a, b) == .lt;
}
