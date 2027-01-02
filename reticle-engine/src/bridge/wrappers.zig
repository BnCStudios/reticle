//! The script object of each node. It holds nothing of the document itself: what script reads and
//! sets are accessors on the prototypes of its interfaces.

const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const collection_mod = @import("collection.zig");
const content_mod = @import("content.zig");
const custom_elements = @import("custom_elements.zig");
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
    content: ContentCache = .{},
    /// The string that the last read of `value` gave.
    value: strings_mod.SharedText = .{},
    /// For the current collection.
    place: collection_mod.Place = .{},
};

/// Keep the last serialization. Most nodes never have their contents read,
/// and a read of another property can always compute its own text.
const ContentCache = struct {
    property: content_mod.ContentProperty = .textContent,
    last: content_mod.ContentText = .{},

    pub fn getPtr(self: *ContentCache, property: content_mod.ContentProperty) *content_mod.ContentText {
        if (self.property != property) self.* = .{ .property = property };
        return &self.last;
    }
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
    const nodes = self.dom.nodes;
    if (!nodes.mutation_microtask_pending and nodes.observer_steps == 0 and nodes.late_error == null) return;
    mutation_observer.noteChange(self) catch |err| return self.noteFailure(err);
}

fn tellHost(self: *Bridge) !void {
    const f = self.host.document_changed orelse return;
    const custom = &self.dom.nodes.custom;
    {
        // The scripts that it runs are not what custom elements wait for.
        const outer = custom.open();
        defer custom.close(outer);
        f(self.host.ctx) catch |err| return self.noteFailure(err);
    }
    // No function of script is there to do it at its end.
    if (custom.isDue() and !self.js.inner.isRunning()) try custom_elements.settle(self, .undefined, .between);
}

/// The value of a control for scripts, which share one string of it until it changes.
pub fn valueString(self: *Bridge, node_id: NodeId, text: []const u8) !*JsString {
    if (self.shared.wrappers.getPtr(.of(self, node_id))) |w| return w.value.string(&self.js.inner.heap, text);
    return self.internString(text);
}

pub fn wrapNode(self: *Bridge, node_id: NodeId) anyerror!Value {
    const node = self.dom.get(node_id) orelse return .null_val;
    const key = Key.of(self, node_id);
    const wrappers = &self.shared.wrappers;
    if (wrappers.getPtr(key)) |w| return .{ .object = w.obj };
    collection_mod.hurryForNodes(self);
    if (wrappers.count() == wrappers.capacity()) try wrappers.ensureUnusedCapacity(self.allocator, 1);
    const own = self.at(node_id);
    const before = own.enter();
    defer own.leave(before);
    const is_document = node.extendedKind() == .document;
    const interface = if (is_document) interface_names.ofDocument(self.dom, node_id) else interface_names.ofNode(node);
    const proto = try own.interfacePrototype(interface);
    const obj = (try host_fn_mod.NodeObject.create(&self.js.inner, proto, .{ .node = node_id })).object;
    if (is_document) try location.addTo(own, obj);
    wrappers.putAssumeCapacityNoClobber(key, .{ .obj = obj });
    return .{ .object = obj };
}

pub fn install(self: *Bridge) !void {
    inline for (.{
        .{ "shadowRoot", shadowRoot },
        .{ "host", shadowHost },
        .{ "mode", shadowMode },
        .{ "delegatesFocus", delegatesFocus },
        .{ "slotAssignment", slotAssignment },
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

fn slotAssignment(self: *Bridge, _: NodeId, node: *const Node) !Value {
    return .{ .string = try self.internString(@tagName(node.shadow_slot_assignment)) };
}

fn clonable(_: *Bridge, _: NodeId, node: *const Node) !Value {
    return .{ .bool_val = node.shadow_clonable };
}

fn serializable(_: *Bridge, _: NodeId, node: *const Node) !Value {
    return .{ .bool_val = node.shadow_serializable };
}
