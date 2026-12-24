const js_v2 = @import("js_v2");
const bridge_mod = @import("../bridge.zig");
const host_fn_mod = @import("host_fn.zig");

const Value = js_v2.Value;
const Bridge = bridge_mod.Bridge;
const addHostMethod = host_fn_mod.addHostMethod;
const bridgeFromCtx = host_fn_mod.bridgeFromCtx;
const extractNodeId = host_fn_mod.extractNodeId;
const vmFromOpaque = host_fn_mod.vmFromOpaque;

pub fn install(self: *Bridge) !void {
    const vm = &self.js.inner;
    const class_list_proto = try vm.heap.newObject(vm.object_proto);
    try addHostMethod(vm, class_list_proto, "add", self, jsClassListAdd);
    try addHostMethod(vm, class_list_proto, "remove", self, jsClassListRemove);
    try addHostMethod(vm, class_list_proto, "toggle", self, jsClassListToggle);
    try addHostMethod(vm, class_list_proto, "contains", self, jsClassListContains);
    self.class_list_proto = class_list_proto;
}

fn jsClassListAdd(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = bridgeFromCtx(ctx);
    try bridge.syncWrappersToDom();
    const nid = extractNodeId(this_val) orelse return .undefined;
    for (args) |a| {
        const s = try vm.valueToString(a);
        if (bridge.dom.classListAdd(nid, s.bytes)) |_| {} else |err| _ = try bridge.refused(err, .undefined);
    }
    try bridge.refreshAllWrappers();
    return .undefined;
}

fn jsClassListRemove(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = bridgeFromCtx(ctx);
    try bridge.syncWrappersToDom();
    const nid = extractNodeId(this_val) orelse return .undefined;
    for (args) |a| {
        const s = try vm.valueToString(a);
        if (bridge.dom.classListRemove(nid, s.bytes)) |_| {} else |err| _ = try bridge.refused(err, .undefined);
    }
    try bridge.refreshAllWrappers();
    return .undefined;
}

fn jsClassListToggle(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = bridgeFromCtx(ctx);
    try bridge.syncWrappersToDom();
    const nid = extractNodeId(this_val) orelse return .{ .bool_val = false };
    if (args.len == 0) return .{ .bool_val = false };
    const s = try vm.valueToString(args[0]);
    const added = bridge.dom.classListToggle(nid, s.bytes) catch |err| return bridge.refused(err, .{ .bool_val = false });
    try bridge.refreshAllWrappers();
    return .{ .bool_val = added };
}

fn jsClassListContains(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = bridgeFromCtx(ctx);
    try bridge.syncWrappersToDom();
    const nid = extractNodeId(this_val) orelse return .{ .bool_val = false };
    if (args.len == 0) return .{ .bool_val = false };
    const s = try vm.valueToString(args[0]);
    return .{ .bool_val = bridge.dom.classListContains(nid, s.bytes) };
}
