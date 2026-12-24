const common = @import("common.zig");
const install_fn = @import("install.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Value = value.Value;
const Vm = vm_mod.Vm;
const vmFromOpaque = common.vmFromOpaque;

pub fn install(vm: *Vm) vm_mod.Error!void {
    // Date (deterministic virtual-clock hook)
    const date_obj = try vm.heap.newObject(vm.object_proto);
    try install_fn.method(vm, date_obj, "now", 0, dateNow);
    try vm.setGlobal("Date", .{ .object = date_obj });
}

fn dateNow(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    return .{ .number = @floatFromInt(vm.virtual_now_ms) };
}
