const std = @import("std");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const console_mod = @import("../console.zig");
const host_fn_mod = @import("host_fn.zig");

const Value = js_mod.Value;
const Vm = js_mod.vm.Vm;
const Bridge = bridge_mod.Bridge;
const addHostMethod = host_fn_mod.addHostMethod;
const bridgeFromCtx = host_fn_mod.bridgeFromCtx;
const vmFromOpaque = host_fn_mod.vmFromOpaque;

pub fn install(self: *Bridge) !void {
    const vm = &self.js.inner;
    const console_obj = try vm.heap.newObject(vm.realm.object_proto);
    try addHostMethod(vm, console_obj, "log", self, jsConsoleLog);
    try addHostMethod(vm, console_obj, "info", self, jsConsoleInfo);
    try addHostMethod(vm, console_obj, "warn", self, jsConsoleWarn);
    try addHostMethod(vm, console_obj, "error", self, jsConsoleError);
    try vm.setGlobal("console", .{ .object = console_obj });
}

fn logConsoleArgs(vm: *Vm, bridge: *Bridge, level: console_mod.ConsoleLevel, args: []const Value) !Value {
    var buf: std.ArrayList(u8) = .empty;
    defer buf.deinit(bridge.allocator);
    for (args, 0..) |a, i| {
        if (i > 0) try buf.append(bridge.allocator, ' ');
        const s = try vm.valueToString(a);
        try buf.appendSlice(bridge.allocator, s.bytes);
    }
    try bridge.console.push(level, buf.items);
    return .undefined;
}

fn jsConsoleLog(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    return logConsoleArgs(vmFromOpaque(vm_p), bridgeFromCtx(ctx), .log, args);
}

fn jsConsoleInfo(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    return logConsoleArgs(vmFromOpaque(vm_p), bridgeFromCtx(ctx), .info, args);
}

fn jsConsoleWarn(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    return logConsoleArgs(vmFromOpaque(vm_p), bridgeFromCtx(ctx), .warn, args);
}

fn jsConsoleError(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    return logConsoleArgs(vmFromOpaque(vm_p), bridgeFromCtx(ctx), .err, args);
}
