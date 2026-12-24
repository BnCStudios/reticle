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
    const proto = self.element_proto.?;
    try addHostMethod(vm, proto, "getElementById", self, jsDocGetElementById);
    try addHostMethod(vm, proto, "querySelector", self, jsDocQuerySelector);
    try addHostMethod(vm, proto, "querySelectorAll", self, jsDocQuerySelectorAll);
}

pub fn jsDocGetElementById(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = bridgeFromCtx(ctx);
    try bridge.syncWrappersToDom();
    if (args.len == 0) return .null_val;
    const id_s = try vm.valueToString(args[0]);
    const scope_id = extractNodeId(this_val) orelse bridge.dom.root;
    const nid = (if (scope_id == bridge.dom.root)
        bridge.dom.getElementById(id_s.bytes)
    else
        bridge.dom.getElementByIdIn(scope_id, id_s.bytes)) orelse return .null_val;
    return try bridge.wrapNode(nid);
}

pub fn jsDocQuerySelector(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = bridgeFromCtx(ctx);
    try bridge.syncWrappersToDom();
    if (args.len == 0) return .null_val;
    const sel_s = try vm.valueToString(args[0]);
    const scope_id = extractNodeId(this_val) orelse bridge.dom.root;
    const nid = (if (scope_id == bridge.dom.root)
        bridge.dom.querySelector(bridge.allocator, sel_s.bytes)
    else
        bridge.dom.querySelectorIn(bridge.allocator, scope_id, sel_s.bytes)) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return .null_val,
    } orelse return .null_val;
    return try bridge.wrapNode(nid);
}

pub fn jsDocQuerySelectorAll(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = bridgeFromCtx(ctx);
    try bridge.syncWrappersToDom();
    const arr = try vm.heap.newArray();
    if (args.len == 0) return .{ .array = arr };
    const sel_s = try vm.valueToString(args[0]);
    const scope_id = extractNodeId(this_val) orelse bridge.dom.root;
    const ids = (if (scope_id == bridge.dom.root)
        bridge.dom.querySelectorAll(bridge.allocator, sel_s.bytes)
    else
        bridge.dom.querySelectorAllIn(bridge.allocator, scope_id, sel_s.bytes)) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return .{ .array = arr },
    };
    defer bridge.allocator.free(ids);
    for (ids) |nid| {
        const w = try bridge.wrapNode(nid);
        try arr.items.append(vm.heap.alloc(), w);
    }
    return .{ .array = arr };
}
