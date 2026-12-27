const std = @import("std");
const common = @import("common.zig");
const install_fn = @import("install.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Value = value.Value;
const Vm = vm_mod.Vm;
const vmFromOpaque = common.vmFromOpaque;

pub fn install(vm: *Vm) vm_mod.Error!void {
    // console
    const console_obj = try vm.heap.newObject(vm.realm.object_proto);
    try install_fn.method(vm, console_obj, "log", 0, consoleLog);
    try install_fn.method(vm, console_obj, "info", 0, consoleLog);
    try install_fn.method(vm, console_obj, "warn", 0, consoleLog);
    try install_fn.method(vm, console_obj, "error", 0, consoleLog);
    try vm.setGlobal("console", .{ .object = console_obj });
}

fn consoleLog(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    var line: std.ArrayListUnmanaged(u8) = .empty;
    defer line.deinit(vm.backing);
    for (args, 0..) |a, i| {
        const s = try vm.valueToString(a);
        if (i > 0) try line.append(vm.backing, ' ');
        // A line that takes all the room is not logged.
        const part = s.bytes[0..@min(s.bytes.len, vm.limits.max_console_bytes -| line.items.len)];
        try vm.chargeScan(part.len);
        try line.appendSlice(vm.backing, part);
    }
    try vm.appendConsoleLine(line.items);
    return .undefined;
}
