const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const host_fn_mod = @import("host_fn.zig");

const Value = js_mod.Value;
const Bridge = bridge_mod.Bridge;
const addHostMethod = host_fn_mod.addHostMethod;
const bridgeFromCtx = host_fn_mod.bridgeFromCtx;
const extractNodeId = host_fn_mod.extractNodeId;

pub fn install(self: *Bridge) !void {
    const vm = &self.js.inner;
    const proto = try vm.heap.newObject(vm.object_proto);
    try addHostMethod(vm, proto, "appendChild", self, jsElemAppendChild);
    try addHostMethod(vm, proto, "removeChild", self, jsElemRemoveChild);
    self.element_proto = proto;
}

fn jsElemAppendChild(_: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const bridge = bridgeFromCtx(ctx);
    try bridge.syncWrappersToDom();
    const parent_id = extractNodeId(this_val) orelse return .null_val;
    if (args.len == 0) return .null_val;
    const child_id = extractNodeId(args[0]) orelse return .null_val;
    try bridge.leaveFocus(child_id, .itself);
    bridge.dom.appendChild(parent_id, child_id) catch |err| return bridge.refused(err, .null_val);
    try bridge.refreshAllWrappers();
    return args[0];
}

fn jsElemRemoveChild(_: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const bridge = bridgeFromCtx(ctx);
    try bridge.syncWrappersToDom();
    const parent_id = extractNodeId(this_val) orelse return .null_val;
    if (args.len == 0) return .null_val;
    const child_id = extractNodeId(args[0]) orelse return .null_val;
    if (bridge.dom.get(child_id)) |child| if (child.parent == parent_id) try bridge.leaveFocus(child_id, .itself);
    _ = bridge.dom.removeChild(parent_id, child_id) catch |err| return bridge.refused(err, .null_val);
    try bridge.refreshAllWrappers();
    return args[0];
}
