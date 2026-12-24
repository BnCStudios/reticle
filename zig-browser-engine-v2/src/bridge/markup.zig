const std = @import("std");
const html_v2 = @import("html_v2");
const dom_runtime_v2 = @import("dom_runtime_v2");
const js_v2 = @import("js_v2");
const bridge_mod = @import("../bridge.zig");
const dom_markup = @import("../dom_markup.zig");
const host_fn_mod = @import("host_fn.zig");

const NodeId = dom_runtime_v2.NodeId;
const Value = js_v2.Value;
const Bridge = bridge_mod.Bridge;
const addHostMethod = host_fn_mod.addHostMethod;
const bridgeFromCtx = host_fn_mod.bridgeFromCtx;
const extractNodeId = host_fn_mod.extractNodeId;
const vmFromOpaque = host_fn_mod.vmFromOpaque;

pub fn install(self: *Bridge) !void {
    const vm = &self.js.inner;
    const proto = self.element_proto.?;
    try addHostMethod(vm, proto, "insertAdjacentHTML", self, jsElemInsertAdjacentHtml);
    try addHostMethod(vm, proto, "getHTML", self, jsElemGetHtml);
}

fn jsElemInsertAdjacentHtml(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = bridgeFromCtx(ctx);
    try bridge.syncWrappersToDom();
    const nid = extractNodeId(this_val) orelse return .undefined;
    if (args.len < 2) return .undefined;
    const pos_s = try vm.valueToString(args[0]);
    const html_s = try vm.valueToString(args[1]);
    dom_markup.insertAdjacentHtmlWithFragment(
        bridge.allocator,
        bridge.dom,
        nid,
        pos_s.bytes,
        html_s.bytes,
    ) catch |err| return bridge.noteFailure(err);
    try bridge.refreshAllWrappers();
    return .undefined;
}

fn jsElemGetHtml(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = bridgeFromCtx(ctx);
    try bridge.syncWrappersToDom();
    const nid = extractNodeId(this_val) orelse return .{ .string = try vm.heap.newString("") };

    var opts: html_v2.SerializeOptions = .{};
    var extra_roots: std.ArrayList(NodeId) = .empty;
    defer extra_roots.deinit(bridge.allocator);

    if (args.len > 0) {
        switch (args[0]) {
            .object => |opt_obj| {
                if (opt_obj.getOwn("serializableShadowRoots")) |ssr| {
                    opts.serializable_shadow_roots = ssr.isTruthy();
                }
                if (opt_obj.getOwn("shadowRoots")) |sr_list| {
                    switch (sr_list) {
                        .array => |arr| {
                            for (arr.items.items) |item| {
                                if (extractNodeId(item)) |sr_nid| {
                                    if (bridge.dom.get(sr_nid)) |sr_node| {
                                        if (sr_node.isShadowRoot()) {
                                            try extra_roots.append(bridge.allocator, sr_nid);
                                        }
                                    }
                                }
                            }
                        },
                        else => {},
                    }
                }
            },
            else => {},
        }
    }

    const html = dom_markup.serializeInnerHtmlAlloc(
        bridge.allocator,
        bridge.dom,
        nid,
        opts,
        extra_roots.items,
    ) catch |err| return bridge.refused(err, .{ .string = try vm.heap.newString("") });
    defer bridge.allocator.free(html);
    return .{ .string = try vm.heap.newString(html) };
}
