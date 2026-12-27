//! Variables of other modules. An importing module has them in its environment as
//! bindings that refer to the variable itself, so that both always see one value.

const std = @import("std");
const internal = @import("../value/internal.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");
const Module = @import("../modules.zig").Module;

const Binding = value.Binding;
const Error = vm_mod.Error;
const Value = value.Value;
const Vm = vm_mod.Vm;

pub const Reference = struct {
    module: *Module,
    name: []const u8,
    /// Where `module.env` has it; nothing is ever removed from there.
    index: ?usize = null,

    /// Find the variable, once its module has an environment.
    pub fn locate(self: *Reference, vm: *Vm) Error!void {
        if (self.index != null) return;
        const env = self.module.env orelse return;
        try vm.chargeSearch(env.bindings.items.len, self.name.len);
        for (env.bindings.items, 0..) |b, i| {
            if (std.mem.eql(u8, b.name, self.name)) self.index = i;
        }
    }

    pub fn binding(self: *const Reference) ?*Binding {
        const env = self.module.env orelse return null;
        return &env.bindings.items[self.index orelse return null];
    }
};

const Slot = internal.Slot(Reference, "Import");

/// A binding called `local` for the variable `name` of `module`.
pub fn import(vm: *Vm, local: []const u8, module: *Module, name: []const u8) Error!struct { Binding, *Reference } {
    const val = try Slot.create(vm, vm.realm.object_proto, .{ .module = module, .name = name });
    return .{ .{ .name = local, .val = val, .is_const = true, .is_uninit = true, .is_import = true }, Slot.of(val).? };
}

pub fn follow(val: Value) ?*Binding {
    return Slot.of(val).?.binding();
}
