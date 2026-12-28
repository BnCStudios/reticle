//! `labels` of form controls and `control` of `<label>`.

const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const members_mod = @import("members.zig");
const node_lists = @import("node_lists.zig");
const node_state = @import("node_state.zig");
const reflection = @import("reflection.zig");

const Dom = dom_runtime_mod.Dom;
const NodeId = dom_runtime_mod.NodeId;
const Value = js_mod.Value;
const Call = members_mod.Call;
const dom_names = dom_runtime_mod.names;
const forms = dom_runtime_mod.forms;
const getter = members_mod.getter;
const none = dom_runtime_mod.none;

pub const label: []const members_mod.Member = &.{
    reflection.shown("htmlFor", "for"),
    getter("control", control),
};

pub const labelable: []const members_mod.Member = &.{getter("labels", labels)};

fn control(it: *Call) !Value {
    try it.vm.chargeElements(4 * it.dom().nodes.count);
    return try it.wrap(forms.labeledControl(it.dom(), it.id) orelse none);
}

/// The same live list each time, but null for a hidden input.
fn labels(it: *Call) !Value {
    if (!forms.isLabelable(it.dom(), it.id)) return .null_val;
    const state = try node_state.stateOf(it.bridge, it.object());
    if (state.labels == null) state.labels = try node_lists.labelsList(it.bridge, it.object(), it.id);
    return .{ .object = state.labels.? };
}

fn isLabel(doc: *const Dom, id: NodeId) bool {
    const n = doc.get(id).?;
    return n.kind == .element and dom_names.isHtml(n) and std.mem.eql(u8, n.tag, "label");
}

/// Adds the labels of the control `id` to `out` in the order of the tree. Returns how many nodes that
/// looked at.
pub fn find(doc: *const Dom, alloc: std.mem.Allocator, id: NodeId, out: *std.ArrayListUnmanaged(NodeId)) !usize {
    if (!forms.isLabelable(doc, id)) return 1;
    var steps: usize = 1;
    // Those without `for` that it is in, the outermost last.
    var around: std.ArrayListUnmanaged(NodeId) = .empty;
    defer around.deinit(alloc);
    var top = id;
    while (true) : (steps += 1) {
        const parent = doc.get(top).?.parent;
        if (parent == none) break;
        top = parent;
        if (isLabel(doc, top) and !doc.hasAttribute(top, "for")) try around.append(alloc, top);
    }

    // A label without `for` belongs to the first control in it. So another control may not come between.
    var other = top;
    var cur = top;
    while (cur != id) : (cur = node_lists.nextInTree(doc, top, cur)) {
        steps += 1;
        if (forms.isLabelable(doc, cur)) other = cur;
    }

    const own = doc.getAttribute(id, "id") orelse "";
    const is_named = own.len > 0 and doc.findElementById(top, own, &steps) == id;
    var is_after = other == top;
    cur = top;
    while (cur != none) : (cur = node_lists.nextInTree(doc, top, cur)) {
        steps += 1;
        if (cur == other) is_after = true;
        if (!isLabel(doc, cur)) continue;
        if (doc.getAttribute(cur, "for")) |target| {
            if (is_named and std.mem.eql(u8, target, own)) try out.append(alloc, cur);
        } else if (around.getLastOrNull() == cur) {
            _ = around.pop();
            if (is_after) try out.append(alloc, cur);
        }
    }
    return steps;
}
