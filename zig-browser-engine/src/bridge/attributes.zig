const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const host_fn_mod = @import("host_fn.zig");

const Value = js_mod.Value;
const Bridge = bridge_mod.Bridge;
const addHostMethod = host_fn_mod.addHostMethod;
const bridgeFromCtx = host_fn_mod.bridgeFromCtx;
const extractNodeId = host_fn_mod.extractNodeId;
const vmFromOpaque = host_fn_mod.vmFromOpaque;

pub fn install(self: *Bridge) !void {
    const vm = &self.js.inner;
    const proto = self.element_proto.?;
    try addHostMethod(vm, proto, "getAttribute", self, jsElemGetAttribute);
    try addHostMethod(vm, proto, "setAttribute", self, jsElemSetAttribute);
    try addHostMethod(vm, proto, "removeAttribute", self, jsElemRemoveAttribute);
}

fn jsElemGetAttribute(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = bridgeFromCtx(ctx);
    try bridge.syncWrappersToDom();
    const nid = extractNodeId(this_val) orelse return .null_val;
    if (args.len == 0) return .null_val;
    const name_s = try vm.valueToString(args[0]);
    const val = bridge.dom.getAttribute(nid, name_s.bytes) orelse return .null_val;
    return .{ .string = try vm.heap.newString(val) };
}

fn jsElemSetAttribute(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = bridgeFromCtx(ctx);
    try bridge.syncWrappersToDom();
    const nid = extractNodeId(this_val) orelse return .undefined;
    if (args.len < 2) return .undefined;
    const name_s = try vm.valueToString(args[0]);
    const val_s = try vm.valueToString(args[1]);
    bridge.dom.setAttribute(nid, name_s.bytes, val_s.bytes) catch |err| return bridge.refused(err, .undefined);
    try bridge.leaveHidden();
    try bridge.refreshAllWrappers();
    return .undefined;
}

fn jsElemRemoveAttribute(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = bridgeFromCtx(ctx);
    try bridge.syncWrappersToDom();
    const nid = extractNodeId(this_val) orelse return .undefined;
    if (args.len == 0) return .undefined;
    const name_s = try vm.valueToString(args[0]);
    _ = bridge.dom.removeAttribute(nid, name_s.bytes);
    try bridge.refreshAllWrappers();
    return .undefined;
}
