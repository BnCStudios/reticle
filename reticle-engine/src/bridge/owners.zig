//! Which window the objects belong to that are not nodes but show something of one, such as a list, a
//! style or a sheet. They go with the node when it moves to the document of another window. All others
//! belong to the window that made them.

const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const attribute_nodes = @import("attribute_nodes.zig");
const class_list = @import("class_list.zig");
const css_rules = @import("css_rules.zig");
const dataset = @import("dataset.zig");
const media_list = @import("media_list.zig");
const node_lists = @import("node_lists.zig");
const range = @import("range.zig");
const selection = @import("selection.zig");
const shared = @import("shared.zig");
const sheet_lists = @import("sheet_lists.zig");
const style_declaration = @import("style_declaration.zig");
const style_sheets = @import("style_sheets.zig");

const Bridge = @import("../bridge.zig").Bridge;
const JsObject = js_mod.value.JsObject;
const Value = js_mod.Value;

const finders = [_]*const fn (Value) ?dom_runtime_mod.NodeId{
    node_lists.nodeOf,
    style_declaration.ownerNode,
    class_list.nodeOf,
    dataset.nodeOf,
    attribute_nodes.nodeOf,
    css_rules.nodeOf,
    style_sheets.nodeOf,
    sheet_lists.nodeOf,
    media_list.nodeOf,
    range.nodeOf,
    selection.nodeOf,
};

/// The window of `val`, for a function that belongs to `bridge`.
pub fn windowOf(bridge: *Bridge, val: Value) *Bridge {
    if (bridge.shared.isSingle()) return bridge;
    return other(bridge, val);
}

noinline fn other(bridge: *Bridge, val: Value) *Bridge {
    if (shared.ofWindow(bridge, val)) |window| return window;
    for (finders) |find| if (find(val)) |id| return bridge.at(id);
    return bridge;
}

/// The same as `windowOf` where no function of the object runs, but a property of it is asked for.
pub fn bridgeOf(vm: *js_mod.vm.Vm, obj: *const JsObject) *Bridge {
    const val: Value = .{ .object = @constCast(obj) };
    return windowOf(@ptrCast(@alignCast(vm.realmOf(val).host.?.ctx)), val);
}
