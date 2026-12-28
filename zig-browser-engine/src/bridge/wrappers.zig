//! The script object of each node. It holds nothing of the document itself: what script reads and
//! sets are accessors on the prototypes of its interfaces.

const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const collection_mod = @import("collection.zig");
const content_mod = @import("content.zig");
const host_fn_mod = @import("host_fn.zig");
const interface_names = @import("interface_names.zig");
const location = @import("location.zig");
const mutation_observer = @import("mutation_observer.zig");
const strings_mod = @import("strings.zig");

const Node = dom_runtime_mod.Node;
const NodeId = dom_runtime_mod.NodeId;
const Value = js_mod.Value;
const JsObject = js_mod.value.JsObject;
const JsString = js_mod.value.JsString;
const Bridge = bridge_mod.Bridge;
const bridgeFromCtx = host_fn_mod.bridgeFromCtx;

/// A node as one world sees it.
pub const Key = packed struct(u64) {
    node: NodeId,
    world: u32,

    pub fn of(self: *const Bridge, node: NodeId) Key {
        return .{ .node = node, .world = self.world };
    }
};

pub const WrapperEntry = struct {
    obj: *JsObject,
    content: std.EnumArray(content_mod.ContentProperty, content_mod.ContentText) = .initFill(.{}),
    /// The string that the last read of `value` gave.
    value: strings_mod.SharedText = .{},
    /// For the current collection.
    place: collection_mod.Place = .{},
};

/// `result` is what the change is about to return. Scripts that it inserted run before that.
pub fn documentChanged(self: *Bridge, result: Value) !void {
    self.dom.refreshLandmarks();
    collection_mod.hurryForNodes(self);
    if (self.dom.first_changed_script == dom_runtime_mod.none and self.main().decodes.items.len == 0) {
        try noteObservers(self);
        return tellHost(self);
    }
    const vm = &self.js.inner;
    const held = .{result};
    const record = vm.hold(&held);
    vm.holds = &record;
    defer vm.holds = record.outer;
    try noteObservers(self);
    try tellHost(self);
}

fn noteObservers(self: *Bridge) !void {
    mutation_observer.noteChange(self) catch |err| return self.noteFailure(err);
}

fn tellHost(self: *Bridge) !void {
    if (self.host.document_changed) |f| f(self.host.ctx) catch |err| return self.noteFailure(err);
}

/// The value of a control for scripts, which share one string of it until it changes.
pub fn valueString(self: *Bridge, node_id: NodeId, text: []const u8) !*JsString {
    if (self.shared.wrappers.getPtr(.of(self, node_id))) |w| return w.value.string(&self.js.inner.heap, text);
    return self.internString(text);
}

pub fn wrapNode(self: *Bridge, node_id: NodeId) anyerror!Value {
    const node = self.dom.get(node_id) orelse return .null_val;
    if (self.shared.wrappers.getPtr(.of(self, node_id))) |w| return .{ .object = w.obj };
    collection_mod.hurryForNodes(self);
    try self.shared.wrappers.ensureUnusedCapacity(self.allocator, 1);
    const own = self.at(node_id);
    const before = own.enter();
    defer own.leave(before);
    const interface = if (self.dom.isDocument(node_id)) interface_names.ofDocument(self.dom, node_id) else interface_names.ofNode(node);
    const proto = try own.interfacePrototype(interface);
    const obj = (try host_fn_mod.NodeObject.create(&self.js.inner, proto, .{ .node = node_id })).object;
    if (node.extendedKind() == .document) try location.addTo(own, obj);
    self.shared.wrappers.putAssumeCapacityNoClobber(.of(self, node_id), .{ .obj = obj });
    return .{ .object = obj };
}

pub fn install(self: *Bridge) !void {
    inline for (.{
        .{ "shadowRoot", shadowRoot },
        .{ "host", shadowHost },
        .{ "mode", shadowMode },
        .{ "delegatesFocus", delegatesFocus },
        .{ "clonable", clonable },
        .{ "serializable", serializable },
    }) |property| {
        const name, const read = property;
        try host_fn_mod.addNodeAccessor(self, name, NodeGetter(read).get, null);
    }
}

fn NodeGetter(comptime read: fn (*Bridge, NodeId, *const Node) anyerror!Value) type {
    return struct {
        fn get(_: *anyopaque, ctx: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
            const bridge = bridgeFromCtx(ctx);
            const id = host_fn_mod.extractNodeId(this_val).?;
            return read(bridge, id, bridge.dom.get(id).?);
        }
    };
}

/// Null for a closed one, which the document does not give out.
fn shadowRoot(self: *Bridge, id: NodeId, _: *const Node) !Value {
    return self.wrapNode(self.dom.shadowRoot(id) orelse return .null_val);
}

fn shadowHost(self: *Bridge, _: NodeId, node: *const Node) !Value {
    return self.wrapNode(node.shadow_host);
}

fn shadowMode(self: *Bridge, _: NodeId, node: *const Node) !Value {
    return .{ .string = try self.internString(@tagName(node.shadow_mode)) };
}

fn delegatesFocus(_: *Bridge, _: NodeId, node: *const Node) !Value {
    return .{ .bool_val = node.shadow_delegates_focus };
}

fn clonable(_: *Bridge, _: NodeId, node: *const Node) !Value {
    return .{ .bool_val = node.shadow_clonable };
}

fn serializable(_: *Bridge, _: NodeId, node: *const Node) !Value {
    return .{ .bool_val = node.shadow_serializable };
}
