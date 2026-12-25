//! The script object of each node. It holds nothing of the document itself: what script reads and
//! sets are accessors on the prototype that all nodes share.

const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const content_mod = @import("content.zig");
const host_fn_mod = @import("host_fn.zig");
const strings_mod = @import("strings.zig");

const Node = dom_runtime_mod.Node;
const NodeId = dom_runtime_mod.NodeId;
const Value = js_mod.Value;
const JsObject = js_mod.value.JsObject;
const JsString = js_mod.value.JsString;
const Bridge = bridge_mod.Bridge;
const bridgeFromCtx = host_fn_mod.bridgeFromCtx;
const vmFromOpaque = host_fn_mod.vmFromOpaque;

pub const WrapperEntry = struct {
    obj: *JsObject,
    class_list: ?*JsObject = null,
    content: std.EnumArray(content_mod.ContentProperty, content_mod.ContentText) = .initFill(.{}),
    /// The string that the last read of `value` gave.
    value: strings_mod.SharedText = .{},
    /// The root of its tree and whether it stays, as the current collection found.
    tree: NodeId = dom_runtime_mod.none,
    kept: bool = false,
};

pub fn documentChanged(self: *Bridge) !void {
    if (self.host.document_changed) |f| f(self.host.ctx) catch |err| return self.noteFailure(err);
}

/// The value of a control for scripts, which share one string of it until it changes.
pub fn valueString(self: *Bridge, node_id: NodeId, text: []const u8) !*JsString {
    if (self.wrappers.getPtr(node_id)) |w| return w.value.string(&self.js.inner.heap, text);
    return self.internString(text);
}

pub fn wrapNode(self: *Bridge, node_id: NodeId) anyerror!Value {
    if (self.dom.get(node_id) == null) return .null_val;
    if (self.wrappers.getPtr(node_id)) |w| return .{ .object = w.obj };
    self.hurryWhenFull(self.wrappers.count(), self.wrappers_due);
    if (self.wrappers.count() >= self.max_wrappers) return error.HeapLimitExceeded;

    try self.wrappers.ensureUnusedCapacity(self.allocator, 1);
    const obj = try objectOf(self, self.element_proto.?, node_id);
    self.wrappers.putAssumeCapacityNoClobber(node_id, .{ .obj = obj });
    return .{ .object = obj };
}

fn objectOf(self: *Bridge, proto: *JsObject, node_id: NodeId) !*JsObject {
    const heap = &self.js.inner.heap;
    const obj = try heap.newObject(proto);
    try obj.set(heap.alloc(), "__zbe_nid", .{ .number = @floatFromInt(node_id) });
    return obj;
}

pub fn install(self: *Bridge) !void {
    inline for (.{
        .{ "tagName", elements, tagName, null },
        .{ "classList", elements, classList, setClassList },
        .{ "shadowRoot", elements, shadowRoot, null },
        .{ "host", shadowRoots, shadowHost, keep },
        .{ "mode", shadowRoots, shadowMode, keep },
        .{ "delegatesFocus", shadowRoots, delegatesFocus, keep },
        .{ "clonable", shadowRoots, clonable, keep },
        .{ "serializable", shadowRoots, serializable, keep },
    }) |property| {
        const name, const on, const read, const write = property;
        const Accessor = NodeAccessor(name, on, read, write);
        try host_fn_mod.addHostAccessor(&self.js.inner, self.element_proto.?, name, self, Accessor.get, if (Accessor.writes) Accessor.set else null);
    }
}

/// All nodes share one prototype, so a property says which of them have it. On the others it is one
/// that the page can add.
fn NodeAccessor(
    comptime name: []const u8,
    comptime has: fn (*const Node) bool,
    comptime read: fn (*Bridge, NodeId, *const Node) anyerror!Value,
    comptime write: anytype,
) type {
    return struct {
        const writes = @TypeOf(write) != @TypeOf(null);

        fn get(_: *anyopaque, ctx: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
            const bridge = bridgeFromCtx(ctx);
            const id = host_fn_mod.extractNodeId(this_val) orelse return .undefined;
            const node = bridge.dom.get(id) orelse return .undefined;
            return if (has(node)) read(bridge, id, node) else .undefined;
        }

        fn set(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
            const bridge = bridgeFromCtx(ctx);
            if (this_val != .object) return .undefined;
            if (host_fn_mod.extractNodeId(this_val)) |id| if (bridge.dom.get(id)) |node| if (has(node)) {
                try write(bridge, id, host_fn_mod.assigned(args));
                return .undefined;
            };
            try this_val.object.set(vmFromOpaque(vm_p).heap.alloc(), name, host_fn_mod.assigned(args));
            return .undefined;
        }
    };
}

fn elements(node: *const Node) bool {
    return node.kind == .element;
}

fn shadowRoots(node: *const Node) bool {
    return node.isShadowRoot();
}

fn keep(_: *Bridge, _: NodeId, _: Value) !void {}

fn tagName(self: *Bridge, _: NodeId, node: *const Node) !Value {
    const upper = try std.ascii.allocUpperString(self.allocator, node.tag);
    defer self.allocator.free(upper);
    return .{ .string = try self.internString(upper) };
}

fn classList(self: *Bridge, id: NodeId, _: *const Node) !Value {
    const entry = self.wrappers.getPtr(id) orelse return .undefined;
    if (entry.class_list == null) entry.class_list = try objectOf(self, self.class_list_proto.?, id);
    return .{ .object = entry.class_list.? };
}

fn setClassList(self: *Bridge, id: NodeId, val: Value) !void {
    const text = try self.js.inner.valueToString(val);
    self.dom.setAttribute(id, "class", text.bytes) catch |err| {
        _ = try self.refused(err, .undefined);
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
