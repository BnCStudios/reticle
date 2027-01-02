const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const custom_elements = @import("custom_elements.zig");
const members = @import("members.zig");

const Call = members.Call;
const Value = js_mod.Value;
const shadow = dom_runtime_mod.shadow;

pub const slot: []const members.Member = &.{
    members.method("assignedNodes", 0, Assigned(.nodes).call),
    members.method("assignedElements", 0, Assigned(.elements).call),
    members.method("assign", 0, assign),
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
            const find = if (which == .nodes) shadow.assignedNodes else shadow.assignedElements;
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

fn assign(it: *Call) !Value {
    try it.vm.chargeElements(4 * it.args.len);
    const allocator = it.bridge.allocator;
    const ids = try allocator.alloc(dom_runtime_mod.NodeId, it.args.len);
    defer allocator.free(ids);
    for (ids, 0..) |*id, i| {
        id.* = it.optionalNode(i) orelse return it.wrongType(i, "(Element or Text)");
        switch (it.dom().get(id.*).?.kind) {
            .element, .text => {},
            .document, .doctype, .comment, .processing_instruction => return it.wrongType(i, "(Element or Text)"),
        }
    }
    try shadow.assign(it.dom(), it.id, ids);
    return .undefined;
}

fn assignedSlot(it: *Call) !Value {
    const doc = it.dom();
    const parent = doc.get(it.node().parent) orelse return .null_val;
    if (parent.shadow_root == dom_runtime_mod.none) return .null_val;
    try it.vm.chargeElements(4 * doc.nodes.count);
    return try it.wrap(shadow.assignedSlot(doc, it.id, true) orelse return .null_val);
}

pub const host: []const members.Member = &.{members.method("attachShadow", 1, attachShadow)};

/// Members of the dictionary are read in the order of their names, as script can see that.
fn attachShadow(it: *Call) !Value {
    const init = it.arg(0);
    if (!init.isNullish() and !init.isObjectLike()) return it.fail("TypeError", "The provided value is not of type 'ShadowRootInit'.", .{});
    var options: shadow.Options = .{};
    options.clonable = try flag(it, init, "clonable");
    options.delegates_focus = try flag(it, init, "delegatesFocus");
    options.mode = try word(it, init, "mode", shadow.ShadowMode) orelse
        return it.fail("TypeError", "Failed to read the 'mode' property from 'ShadowRootInit': Required member is undefined.", .{});
    options.serializable = try flag(it, init, "serializable");
    options.slot_assignment = try word(it, init, "slotAssignment", shadow.SlotAssignment) orelse .named;
    if (!custom_elements.mayHaveShadow(it.bridge, it.id)) return it.fail("NotSupportedError", "attachShadow() is disabled by disabledFeatures static field.", .{});
    const has_one = it.node().shadow_root != dom_runtime_mod.none;
    const root = it.dom().attachShadowWith(it.id, options) catch |err| {
        if (err != error.NotSupportedError) return err;
        const why = if (has_one) "Shadow root cannot be created on a host which already hosts a shadow tree." else "This element does not support attachShadow";
        return it.fail("NotSupportedError", "{s}", .{why});
    };
    return try it.wrap(root);
}

fn member(it: *Call, init: Value, name: []const u8) !Value {
    return if (init.isNullish()) .undefined else try it.vm.getNamed(init, name);
}

fn flag(it: *Call, init: Value, name: []const u8) !bool {
    return (try member(it, init, name)).isTruthy();
}

/// Null for a member that is not there.
fn word(it: *Call, init: Value, name: []const u8, comptime Enum: type) !?Enum {
    const given = try member(it, init, name);
    if (given == .undefined) return null;
    const text = (try it.vm.valueToString(given)).bytes;
    return std.meta.stringToEnum(Enum, text) orelse
        it.fail("TypeError", "Failed to read the '{s}' property from 'ShadowRootInit': The provided value '{s}' is not a valid enum value of type {s}.", .{ name, text, if (Enum == shadow.ShadowMode) "ShadowRootMode" else "SlotAssignmentMode" });
}
