//! Properties of elements that show an attribute, such as `type` and `disabled`. All elements share
//! one prototype, so each property says which elements have it; on others it is a plain one.

const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const host_fn_mod = @import("host_fn.zig");
const strings_mod = @import("strings.zig");

const NodeId = dom_runtime_mod.NodeId;
const InputType = dom_runtime_mod.input_value.Type;
const Value = js_mod.Value;
const Vm = js_mod.vm.Vm;
const Bridge = bridge_mod.Bridge;
const addNodeAccessor = host_fn_mod.addNodeAccessor;
const bridgeFromCtx = host_fn_mod.bridgeFromCtx;
const extractNodeId = host_fn_mod.extractNodeId;
const vmFromOpaque = host_fn_mod.vmFromOpaque;

const Reflected = struct {
    property: []const u8,
    attribute: []const u8,
    kind: enum { text, flag, type, default_value } = .text,
    /// Empty for all of them.
    tags: []const []const u8 = &.{},

    fn isOn(comptime self: Reflected, tag: []const u8) bool {
        if (self.tags.len == 0) return true;
        inline for (self.tags) |other| {
            if (std.mem.eql(u8, tag, other)) return true;
        }
        return false;
    }
};

const properties = [_]Reflected{
    .{ .property = "id", .attribute = "id" },
    .{ .property = "className", .attribute = "class" },
    .{ .property = "type", .attribute = "type", .kind = .type, .tags = &.{ "input", "button", "select", "textarea" } },
    .{ .property = "disabled", .attribute = "disabled", .kind = .flag, .tags = &.{ "input", "button", "select", "textarea", "option", "fieldset" } },
    .{ .property = "hidden", .attribute = "hidden", .kind = .flag },
    .{ .property = "name", .attribute = "name", .tags = &.{ "input", "button", "select", "textarea", "form", "fieldset", "a", "iframe", "meta", "slot" } },
    .{ .property = "readOnly", .attribute = "readonly", .kind = .flag, .tags = &.{ "input", "textarea" } },
    .{ .property = "required", .attribute = "required", .kind = .flag, .tags = &.{ "input", "select", "textarea" } },
    .{ .property = "placeholder", .attribute = "placeholder", .tags = &.{ "input", "textarea" } },
    .{ .property = "defaultValue", .attribute = "value", .kind = .default_value, .tags = &.{ "input", "textarea" } },
    .{ .property = "min", .attribute = "min", .tags = &.{"input"} },
    .{ .property = "max", .attribute = "max", .tags = &.{"input"} },
    .{ .property = "step", .attribute = "step", .tags = &.{"input"} },
};

pub fn install(self: *Bridge) !void {
    inline for (properties) |property| {
        const Accessor = ReflectedAccessor(property);
        try addNodeAccessor(self, property.property, Accessor.get, Accessor.set);
    }
}

fn ReflectedAccessor(comptime property: Reflected) type {
    return struct {
        /// The element that `this_val` stands for, if it has the property.
        fn elementOf(bridge: *Bridge, this_val: Value) ?NodeId {
            const id = extractNodeId(this_val) orelse return null;
            const n = bridge.dom.get(id) orelse return null;
            return if (n.kind == .element and property.isOn(n.tag)) id else null;
        }

        fn get(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
            const vm = vmFromOpaque(vm_p);
            const bridge = bridgeFromCtx(ctx);
            const id = elementOf(bridge, this_val) orelse return .undefined;
            const attribute = bridge.dom.getAttribute(id, property.attribute);
            const text = switch (property.kind) {
                .flag => return .{ .bool_val = attribute != null },
                .text => attribute orelse "",
                .type => return .{ .string = try bridge.internString(typeName(bridge, id)) },
                .default_value => blk: {
                    if (!std.mem.eql(u8, bridge.dom.get(id).?.tag, "textarea")) break :blk attribute orelse "";
                    const content = try bridge.dom.getTextContent(bridge.allocator, id);
                    defer bridge.allocator.free(content);
                    return .{ .string = try strings_mod.newCharged(vm, content) };
                },
            };
            return .{ .string = try strings_mod.newCharged(vm, text) };
        }

        fn set(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
            const vm = vmFromOpaque(vm_p);
            const bridge = bridgeFromCtx(ctx);
            const val: Value = if (args.len > 0) args[0] else .undefined;
            const id = elementOf(bridge, this_val) orelse {
                if (this_val == .object) try this_val.object.set(vm.heap.alloc(), property.property, val);
                return .undefined;
            };
            const text = if (property.kind == .flag) "" else (try vm.valueToString(val)).bytes;
            try vm.chargeElements(text.len / 4);
            if (property.kind == .type and InputType.of(bridge.dom, id) == null and !std.mem.eql(u8, bridge.dom.get(id).?.tag, "button")) return .undefined;
            if (property.kind == .flag and !val.isTruthy()) {
                _ = bridge.dom.removeAttribute(id, property.attribute);
            } else if (property.kind == .default_value and std.mem.eql(u8, bridge.dom.get(id).?.tag, "textarea")) {
                bridge.dom.setTextContent(id, text) catch |err| return bridge.refused(err, .undefined);
            } else {
                bridge.dom.setAttribute(id, property.attribute, text) catch |err| return bridge.refused(err, .undefined);
            }
            try bridge.leaveHidden();
            return .undefined;
        }
    };
}

fn typeName(bridge: *Bridge, id: NodeId) []const u8 {
    const doc = bridge.dom;
    if (InputType.of(doc, id)) |kind| return @tagName(kind);
    const tag = doc.get(id).?.tag;
    if (std.mem.eql(u8, tag, "textarea")) return "textarea";
    if (std.mem.eql(u8, tag, "select")) return if (doc.hasAttribute(id, "multiple")) "select-multiple" else "select-one";
    const named = doc.getAttribute(id, "type") orelse return "submit";
    for ([_][]const u8{ "reset", "button" }) |other| {
        if (std.ascii.eqlIgnoreCase(named, other)) return other;
    }
    return "submit";
}
