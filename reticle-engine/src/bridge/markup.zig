//! HTML in and out of elements, apart from the properties in content.zig.

const std = @import("std");
const html_mod = @import("html");
const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const content = @import("content.zig");
const dom_markup = @import("../dom_markup.zig");
const host_fn_mod = @import("host_fn.zig");
const members = @import("members.zig");
const nodes = @import("nodes.zig");
const xml = @import("xml.zig");

const NodeId = dom_runtime_mod.NodeId;
const none = dom_runtime_mod.none;
const Value = js_mod.Value;
const Bridge = bridge_mod.Bridge;
const Call = members.Call;
const addNodeMethod = host_fn_mod.addNodeMethod;
const bridgeFromCtx = host_fn_mod.bridgeFromCtx;
const extractNodeId = host_fn_mod.extractNodeId;
const vmFromOpaque = host_fn_mod.vmFromOpaque;

pub const element: []const members.Member = &.{members.method("insertAdjacentHTML", 2, insertAdjacentHtml)};

/// Of elements and shadow roots.
pub const with_inside: []const members.Member = &.{members.method("setHTMLUnsafe", 1, setHtmlUnsafe)};

pub fn install(self: *Bridge) !void {
    try addNodeMethod(self, "getHTML", jsElemGetHtml);
}

fn insertAdjacentHtml(it: *Call) !Value {
    const where_text = try it.text(0);
    const html = try it.text(1);
    const where = try nodes.position(it, where_text);
    if (where == .beforebegin or where == .afterend) {
        const parent = it.dom().get(it.node().parent);
        if (parent == null or parent.?.extendedKind() == .document) return it.fail("NoModificationAllowedError", "The element has no parent.", .{});
    }
    if (xml.isUsedFor(it.bridge, it.id)) {
        const n = it.node();
        switch (where) {
            .beforebegin => try xml.insert(it.bridge, n.parent, it.id, html),
            .afterbegin => try xml.insert(it.bridge, it.id, n.first_child, html),
            .beforeend => try xml.insert(it.bridge, it.id, none, html),
            .afterend => try xml.insert(it.bridge, n.parent, n.next_sibling, html),
        }
        return .undefined;
    }
    try it.vm.chargeText(html.len);
    try dom_markup.insertAdjacentHtmlWithFragment(it.bridge.allocator, it.dom(), it.id, where_text, html);
    return .undefined;
}

/// `innerHTML`, but templates in it can make shadow roots.
fn setHtmlUnsafe(it: *Call) !Value {
    try content.replaceInside(it.bridge, it.id, try it.text(0), true);
    return .undefined;
}

fn jsElemGetHtml(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = bridgeFromCtx(ctx);
    const nid = extractNodeId(this_val) orelse return .{ .string = try vm.heap.newString("") };

    var opts: html_mod.SerializeOptions = .{ .scripting = !bridge.dom.isInert(nid) };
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
    try vm.chargeElements(content.markup_cost *| html.len);
    return .{ .string = try vm.heap.newString(html) };
}
