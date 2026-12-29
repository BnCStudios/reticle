const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const host_fn_mod = @import("host_fn.zig");
const members = @import("members.zig");
const node_lists = @import("node_lists.zig");

const Call = members.Call;
const Value = js_mod.Value;
const Bridge = bridge_mod.Bridge;
const addNodeMethod = host_fn_mod.addNodeMethod;
const bridgeFromCtx = host_fn_mod.bridgeFromCtx;
const extractNodeId = host_fn_mod.extractNodeId;
const vmFromOpaque = host_fn_mod.vmFromOpaque;

pub const slot: []const members.Member = &.{
    members.method("assignedNodes", 0, Assigned(.nodes).call),
    members.method("assignedElements", 0, Assigned(.elements).call),
};

/// What can be put in a slot has these.
pub const slottable: []const members.Member = &.{members.getter("assignedSlot", assignedSlot)};

fn Assigned(comptime which: enum { nodes, elements }) type {
    return struct {
        fn call(it: *Call) !Value {
            const options = it.arg(0);
            if (!options.isNullish() and !options.isObjectLike()) return it.fail("TypeError", "The provided value is not of type 'AssignedNodesOptions'.", .{});
            const flatten = !options.isNullish() and (try it.vm.getNamed(options, "flatten")).isTruthy();
            const allocator = it.bridge.allocator;
            const find = if (which == .nodes) dom_runtime_mod.shadow.assignedNodes else dom_runtime_mod.shadow.assignedElements;
            const ids = try find(allocator, it.dom(), it.id, .{ .flatten = flatten });
            defer allocator.free(ids);
            // Finding them takes a look at the whole shadow tree and at what its host has.
            try it.vm.chargeElements(8 * (ids.len + it.dom().nodes.count));
            const list = try it.vm.heap.newArray();
            for (ids) |id| try list.items.append(it.vm.heap.alloc(), try it.wrap(id));
            return .{ .array = list };
        }
    };
}

fn assignedSlot(it: *Call) !Value {
    const doc = it.dom();
    const parent = doc.get(it.node().parent) orelse return .null_val;
    if (parent.shadow_root == dom_runtime_mod.none) return .null_val;
    try it.vm.chargeElements(4 * doc.nodes.count);
    return try it.wrap(dom_runtime_mod.shadow.assignedSlot(doc, it.id, true) orelse return .null_val);
}

pub fn install(self: *Bridge) !void {
    try addNodeMethod(self, "attachShadow", jsElemAttachShadow);
}

fn jsElemAttachShadow(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = bridgeFromCtx(ctx);
    const nid = extractNodeId(this_val) orelse return .null_val;

    var mode: dom_runtime_mod.shadow.ShadowMode = .open;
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
    return try bridge.wrapNode(sr_id);
}
