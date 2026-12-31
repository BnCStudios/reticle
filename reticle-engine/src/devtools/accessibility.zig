//! `Accessibility.queryAXTree`: the nodes that assistive technology knows by a name or a role.

const std = @import("std");
const devtools_mod = @import("devtools");
const dom_runtime_mod = @import("dom_runtime");
const Bridge = @import("../bridge.zig").Bridge;
const style_api = @import("../bridge/style_api.zig");
const visibility = @import("../bridge/visibility.zig");
const nodes = @import("nodes.zig");
const Request = @import("request.zig").Request;
const runtime = @import("runtime.zig");

const a11y = devtools_mod.a11y;
const Names = devtools_mod.accessible_name.Names;
const NodeId = dom_runtime_mod.NodeId;
const none = dom_runtime_mod.none;
const Writer = devtools_mod.json_rpc.JsonWriter;

pub fn query(it: Request) ![]u8 {
    const root = switch (nodes.nodeOf(it)) {
        .node => |node| node,
        .wrong => |why| return it.refuse(why),
    };
    const st = it.engine.state;
    st.js.resetInstructionCount();
    const bridge = st.bridge.at(root);
    var names: Names = try .init(it.allocator, bridge.dom);
    defer names.deinit();
    var search: Search = .{
        .bridge = bridge,
        .first_node = st.devtools.first_node,
        .names = &names,
        .name = it.string("accessibleName"),
        .role = it.string("role"),
        .w = .init(it.allocator),
    };
    defer search.w.deinit();
    try search.w.raw("{\"nodes\":[");
    search.walk(root, 0) catch |err| return switch (err) {
        error.TooMuchToRead => it.refuse("The names of these elements are too much to read"),
        else => runtime.refusal(it, err),
    };
    try search.w.raw("]}");
    return devtools_mod.json_rpc.formatResponse(it.allocator, it.id, search.w.buf.items);
}

const Search = struct {
    bridge: *Bridge,
    /// What the client calls node 0.
    first_node: u64,
    names: *Names,
    name: ?[]const u8,
    role: ?[]const u8,
    w: Writer,
    count: usize = 0,

    fn walk(self: *Search, id: NodeId, depth: usize) anyerror!void {
        const dom = self.bridge.dom;
        if (depth > dom.limits.max_depth) return;
        const node = dom.get(id) orelse return;
        if (a11y.isIgnoredNode(dom, id, node)) return;
        try self.look(id);
        if (dom.internalShadowRoot(id)) |shadow| try self.below(shadow, depth);
        try self.below(id, depth);
    }

    fn below(self: *Search, id: NodeId, depth: usize) !void {
        const dom = self.bridge.dom;
        var child = (dom.get(id) orelse return).first_child;
        while (child != none) : (child = dom.nodes.at(child).next_sibling) try self.walk(child, depth + 1);
    }

    fn look(self: *Search, id: NodeId) !void {
        const dom = self.bridge.dom;
        const role = a11y.computeRole(dom, id, dom.get(id).?);
        if (self.role) |wanted| if (!std.mem.eql(u8, role, wanted)) return;
        const name = try self.names.of(id);
        defer self.names.allocator.free(name);
        if (self.name) |wanted| if (!std.mem.eql(u8, name, wanted)) return;
        if (!try isShown(self.bridge, id)) return;

        const w = &self.w;
        const number = self.first_node + id;
        if (self.count > 0) try w.byte(',');
        self.count += 1;
        try w.buf.print(w.allocator, "{{\"nodeId\":\"{d}\",\"ignored\":false,\"role\":{{\"type\":\"role\",\"value\":", .{number});
        try w.string(role);
        try w.raw("},\"name\":{\"type\":\"computedString\",\"value\":");
        try w.string(name);
        try w.buf.print(w.allocator, "}},\"backendDOMNodeId\":{d}}}", .{number});
    }
};

/// Whether styles leave a node on the page.
fn isShown(bridge: *Bridge, id: NodeId) !bool {
    const dom = bridge.dom;
    const node = dom.get(id).?;
    if (node.kind == .document) return true;
    if (!dom.isConnected(id)) return false;
    var arena: std.heap.ArenaAllocator = .init(bridge.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const nearest = if (node.kind == .element) id else try visibility.renderedParent(bridge, id) orelse return false;
    if (!std.mem.eql(u8, try style_api.resolvedValue(a, bridge, nearest, "visibility"), "visible")) return false;
    var cur = nearest;
    while (true) {
        _ = arena.reset(.retain_capacity);
        if (std.mem.eql(u8, try style_api.resolvedValue(a, bridge, cur, "display"), "none")) return false;
        if (cur == dom.html_id) return true;
        cur = try visibility.renderedParent(bridge, cur) orelse return false;
    }
}
