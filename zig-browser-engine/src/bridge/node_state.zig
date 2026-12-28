//! What the object of a node has beside its properties: which node it stands for, and what it keeps
//! for later reads, as script gets the same list or class list from a node each time.

const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");

const Bridge = bridge_mod.Bridge;
const JsObject = js_mod.value.JsObject;

pub const NodeState = struct {
    node: dom_runtime_mod.NodeId,
    /// Most objects never need it.
    kept: ?*Kept = null,

    pub fn trace(self: *NodeState, visitor: *js_mod.Tracer) void {
        visitor.noteForHost(self.node);
    }
};

pub const Kept = struct {
    child_nodes: ?*JsObject = null,
    children: ?*JsObject = null,
    attributes: ?*JsObject = null,
    /// Of a form control.
    labels: ?*JsObject = null,
    /// `classList`, and `relList` or `sandbox`, which no element has together.
    token_lists: [2]?*JsObject = @splat(null),
    dataset: ?*JsObject = null,
    style: ?*JsObject = null,
    /// Its style sheet, which it can have had before another one.
    sheet: ?*@import("style_sheets.zig").Sheet = null,
    /// `styleSheets` of a document or a shadow root.
    style_sheets: ?*JsObject = null,
    handlers: @import("handlers.zig").List = .empty,
    /// The `Attr` objects of its attributes that script has got.
    attribute_nodes: std.ArrayListUnmanaged(*JsObject) = .empty,
    /// The latest lists that `getElementsByTagName` and the like gave.
    lists: [12]?*JsObject = @splat(null),
    next_list: u8 = 0,
    /// Its `click()` runs, and does nothing until it is over.
    is_clicking: bool = false,
    /// Only for a document.
    of_document: ?*@import("documents.zig").Kept = null,
};

pub const Slot = js_mod.internal.Slot(NodeState, "Node");

/// `obj` is the object of a node.
pub fn stateOf(bridge: *Bridge, obj: *JsObject) !*Kept {
    const state = Slot.of(.{ .object = obj }).?;
    if (state.kept) |kept| return kept;
    const kept = try bridge.js.inner.heap.alloc().create(Kept);
    kept.* = .{};
    state.kept = kept;
    return kept;
}

pub fn existing(obj: *JsObject) ?*Kept {
    return (Slot.of(.{ .object = obj }) orelse return null).kept;
}
