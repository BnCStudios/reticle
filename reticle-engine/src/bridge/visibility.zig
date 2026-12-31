//! `checkVisibility` (CSSOM View): whether an element is rendered, from the styles of the elements
//! around it. It needs no layout.

const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const Bridge = @import("../bridge.zig").Bridge;
const members = @import("members.zig");
const style_api = @import("style_api.zig");

const Call = members.Call;
const Dom = dom_runtime_mod.Dom;
const NodeId = dom_runtime_mod.NodeId;
const Value = js_mod.Value;
const none = dom_runtime_mod.none;

pub const element: []const members.Member = &.{members.method("checkVisibility", 0, checkVisibility)};

fn checkVisibility(it: *Call) !Value {
    const options = it.arg(0);
    switch (options) {
        .undefined, .null_val => {},
        .bool_val, .number, .string, .symbol, .bigint => return it.fail("TypeError", "The provided value is not of type 'CheckVisibilityOptions'.", .{}),
        else => {},
    }
    // Reading them can run script, so all are read before anything is looked at.
    const old_opacity = try option(it, options, "checkOpacity");
    const old_visibility = try option(it, options, "checkVisibilityCSS");
    const has_opacity = try option(it, options, "opacityProperty") or old_opacity;
    const has_visibility = try option(it, options, "visibilityProperty") or old_visibility;

    const is_rendered = isRendered(it, has_opacity, has_visibility) catch |err| return it.bridge.refused(err, members.boolean(false));
    return members.boolean(is_rendered);
}

fn isRendered(it: *Call, has_opacity: bool, has_visibility: bool) !bool {
    const dom = it.dom();
    if (!dom.isConnected(it.id)) return false;
    var arena: std.heap.ArenaAllocator = .init(it.bridge.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    if (std.mem.eql(u8, try style_api.resolvedValue(a, it.bridge, it.id, "display"), "contents")) return false;
    if (has_visibility and !std.mem.eql(u8, try style_api.resolvedValue(a, it.bridge, it.id, "visibility"), "visible")) return false;
    var cur = it.id;
    while (true) {
        _ = arena.reset(.retain_capacity);
        if (std.mem.eql(u8, try style_api.resolvedValue(a, it.bridge, cur, "display"), "none")) return false;
        if (has_opacity and std.mem.eql(u8, try style_api.resolvedValue(a, it.bridge, cur, "opacity"), "0")) return false;
        if (cur == dom.html_id) return true;
        cur = try renderedParent(it.bridge, cur) orelse return false;
    }
}

fn option(it: *Call, options: Value, name: []const u8) !bool {
    if (options == .undefined or options == .null_val) return false;
    return (try it.vm.getNamed(options, name)).isTruthy();
}

/// The element in whose box this one lies. Null when that shows no children, or not this one.
pub fn renderedParent(bridge: *Bridge, id: NodeId) !?NodeId {
    const dom = bridge.dom;
    const parent_id = (dom.get(id) orelse return null).parent;
    const parent = dom.get(parent_id) orelse return null;
    if (parent.isShadowRoot()) return dom.shadowHost(parent_id);
    if (parent.kind != .element) return null;
    if (dom.internalShadowRoot(parent_id) != null) {
        // The slot is looked for in the whole shadow tree.
        try bridge.js.inner.chargeElements(1 + dom.nodes.count / 8);
        return dom_runtime_mod.shadow.assignedSlot(dom, id, false);
    }
    for ([_][]const u8{ "canvas", "audio", "video" }) |replaced| {
        if (std.mem.eql(u8, parent.tag, replaced)) return null;
    }
    if (isDropDown(dom, parent_id)) return null;
    if (std.mem.eql(u8, parent.tag, "details") and dom.getAttribute(parent_id, "open") == null and id != firstSummary(dom, parent_id)) return null;
    return parent_id;
}

/// Whether an element is a `select` that opens a list. Its options are in no box, as that is closed.
fn isDropDown(dom: *const Dom, id: NodeId) bool {
    if (!std.mem.eql(u8, dom.get(id).?.tag, "select") or dom.hasAttribute(id, "multiple")) return false;
    const size = std.fmt.parseInt(u32, std.mem.trim(u8, dom.getAttribute(id, "size") orelse "", " \t\r\n\x0c"), 10) catch 0;
    return size <= 1;
}

fn firstSummary(dom: *const Dom, details: NodeId) NodeId {
    var cur = (dom.get(details) orelse return none).first_child;
    while (dom.get(cur)) |node| : (cur = node.next_sibling) {
        if (std.mem.eql(u8, node.tag, "summary")) return cur;
    }
    return none;
}
