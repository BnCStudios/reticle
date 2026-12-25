//! The constructors of Map, Set, WeakMap and WeakSet.

const common = @import("common.zig");
const instances = @import("../vm/instances.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Error = vm_mod.Error;
const Value = value.Value;
const Vm = vm_mod.Vm;

pub const map = common.native(construct(.map));
pub const set = common.native(construct(.set));
pub const weak_map = common.native(construct(.weak_map));
pub const weak_set = common.native(construct(.weak_set));

const Kind = enum { map, set, weak_map, weak_set };

fn construct(comptime kind: Kind) common.Method {
    const name, const default, const adder_name = switch (kind) {
        .map => .{ "Map", .map_proto, "set" },
        .set => .{ "Set", .set_proto, "add" },
        .weak_map => .{ "WeakMap", .weak_map_proto, "set" },
        .weak_set => .{ "WeakSet", .weak_set_proto, "add" },
    };
    return struct {
        fn call(vm: *Vm, _: Value, args: []const Value) Error!Value {
            const new_target = try instances.needNewTarget(vm, name);
            const proto = try instances.instanceProto(vm, new_target, default);
            const made: Value = switch (kind) {
                .map => .{ .map = try vm.heap.newMap() },
                .set => .{ .set = try vm.heap.newSet() },
                .weak_map => .{ .weak_map = try vm.heap.newWeakMap() },
                .weak_set => .{ .weak_set = try vm.heap.newWeakSet() },
            };
            try instances.setInstanceProto(vm, made, proto);

            const iterable = common.arg(args, 0);
            if (iterable.isNullish()) return made;
            const adder = try vm.getNamed(made, adder_name);
            if (!adder.isCallable()) return vm.throwJsError("TypeError", "The '" ++ adder_name ++ "' of a new " ++ name ++ " is not a function");
            const method = try vm.getProperty(iterable, .{ .symbol = vm.sym_iterator });
            if (!method.isCallable()) return vm.throwJsError("TypeError", "Value is not iterable");
            const iteration = try vm.iterateWith(iterable, method);
            defer iteration.deinit();
            while (try iteration.next()) |item| {
                const added = switch (kind) {
                    .map, .weak_map => addEntry(vm, adder, made, item),
                    .set, .weak_set => vm.callValue(adder, made, &.{item}),
                };
                _ = added catch |err| return iteration.fail(err);
            }
            return made;
        }
    }.call;
}

fn addEntry(vm: *Vm, adder: Value, made: Value, entry: Value) Error!Value {
    if (!entry.isObjectLike()) return vm.throwJsError("TypeError", "Iterator value is not an entry object");
    const key = try vm.getProperty(entry, common.number(0));
    return try vm.callValue(adder, made, &.{ key, try vm.getProperty(entry, common.number(1)) });
}
