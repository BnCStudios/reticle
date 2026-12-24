const std = @import("std");
const dom_runtime_v2 = @import("dom_runtime_v2");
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
    try addHostMethod(vm, proto, "attachShadow", self, jsElemAttachShadow);
}

fn jsElemAttachShadow(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = bridgeFromCtx(ctx);
    try bridge.syncWrappersToDom();
    const nid = extractNodeId(this_val) orelse return .null_val;

    var mode: dom_runtime_v2.shadow.ShadowMode = .open;
    var serializable = false;
    var clonable = false;
    var delegates_focus = false;

    if (args.len > 0) {
        switch (args[0]) {
            .object => |init_obj| {
                if (init_obj.getOwn("mode")) |mv| {
                    const ms = try vm.valueToString(mv);
                    if (std.mem.eql(u8, ms.bytes, "closed")) {
                        mode = .closed;
                    } else if (std.mem.eql(u8, ms.bytes, "open")) {
                        mode = .open;
                    }
                }
                if (init_obj.getOwn("serializable")) |sv| serializable = sv.isTruthy();
                if (init_obj.getOwn("clonable")) |cv| clonable = cv.isTruthy();
                if (init_obj.getOwn("delegatesFocus")) |dv| delegates_focus = dv.isTruthy();
            },
            else => {},
        }
    }

    const sr_id = bridge.dom.attachShadow(nid, mode) catch |err| return bridge.noteFailure(err);
    if (bridge.dom.getMut(sr_id)) |sr_mut| {
        sr_mut.shadow_serializable = serializable;
        sr_mut.shadow_clonable = clonable;
        sr_mut.shadow_delegates_focus = delegates_focus;
    }
    try bridge.refreshAllWrappers();
    return try bridge.wrapNode(sr_id);
}
