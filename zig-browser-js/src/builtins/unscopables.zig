//! What a `with` statement does not take from an object.

const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Vm = vm_mod.Vm;

/// Called when `Array` is there.
pub fn install(vm: *Vm) vm_mod.Error!void {
    const names = [_][]const u8{
        "at",   "copyWithin", "entries",  "fill", "find",       "findIndex", "findLast",  "findLastIndex",
        "flat", "flatMap",    "includes", "keys", "toReversed", "toSorted",  "toSpliced", "values",
    };
    const list = try vm.heap.newObject(null);
    for (names) |name| try list.set(vm.heap.alloc(), name, .{ .bool_val = true });
    _ = try vm.realm.array_proto.defineSymbolProperty(vm.heap.alloc(), vm.sym_unscopables, .readOnly(.{ .object = list }));
}
