//! HTML in and out of elements, apart from the properties in content.zig.

const std = @import("std");
const html_mod = @import("html");
const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const content = @import("content.zig");
const dom_markup = @import("../dom_markup.zig");
const interfaces = @import("interfaces.zig");
const members = @import("members.zig");
const nodes = @import("nodes.zig");
const xml = @import("xml.zig");

const NodeId = dom_runtime_mod.NodeId;
const none = dom_runtime_mod.none;
const Value = js_mod.Value;
const Call = members.Call;

pub const element: []const members.Member = &.{members.method("insertAdjacentHTML", 2, insertAdjacentHtml)};

/// Of elements and shadow roots.
pub const with_inside: []const members.Member = &.{
    members.method("setHTMLUnsafe", 1, setHtmlUnsafe),
    members.method("getHTML", 0, getHtml),
};

fn insertAdjacentHtml(it: *Call) !Value {
    const where_text = try it.text(0);
    const html = try it.text(1);
    const where = try nodes.position(it, where_text);
    if (where == .beforebegin or where == .afterend) {
        const parent = it.dom().get(it.node().parent);
        if (parent == null or parent.?.extendedKind() == .document) return it.fail("NoModificationAllowedError", "The element has no parent.", .{});
    }
    if (xml.isUsedFor(it.bridge, it.id)) {
        const n = it.node();
        switch (where) {
            .beforebegin => try xml.insert(it.bridge, n.parent, it.id, html),
            .afterbegin => try xml.insert(it.bridge, it.id, n.first_child, html),
            .beforeend => try xml.insert(it.bridge, it.id, none, html),
            .afterend => try xml.insert(it.bridge, n.parent, n.next_sibling, html),
        }
        return .undefined;
    }
    try it.vm.chargeText(html.len);
    try dom_markup.insertAdjacentHtmlWithFragment(it.bridge.allocator, it.dom(), it.id, where_text, html);
    return .undefined;
}

/// `innerHTML`, but templates in it can make shadow roots.
fn setHtmlUnsafe(it: *Call) !Value {
    try content.replaceInside(it.bridge, it.id, try it.text(0), true);
    return .undefined;
}

fn getHtml(it: *Call) !Value {
    const given = it.arg(0);
    if (!given.isNullish() and !given.isObjectLike()) return it.fail("TypeError", "The provided value is not of type 'GetHTMLOptions'.", .{});
    const allocator = it.bridge.allocator;
    var options: html_mod.SerializeOptions = .{ .scripting = !it.dom().isInert(it.id) };
    var roots: std.ArrayList(NodeId) = .empty;
    defer roots.deinit(allocator);
    if (!given.isNullish()) {
        options.serializable_shadow_roots = (try it.vm.getNamed(given, "serializableShadowRoots")).isTruthy();
        const listed = try it.vm.getNamed(given, "shadowRoots");
        if (listed != .undefined) {
            const method = try members.iteratorMethod(it.vm, listed) orelse
                return it.fail("TypeError", "Failed to read the 'shadowRoots' property from 'GetHTMLOptions': The provided value cannot be converted to a sequence.", .{});
            const items = try it.vm.iterateWith(listed, method);
            defer items.deinit();
            // Each is checked before the iterator goes on, which it does not after a wrong one.
            while (try items.next()) |item| {
                if (!interfaces.isNodeOf(it.bridge, item, .ShadowRoot)) {
                    const err = it.fail("TypeError", "Failed to read the 'shadowRoots' property from 'GetHTMLOptions': Failed to convert value to 'ShadowRoot'.", .{});
                    if (err == error.JsException) return items.fail(error.JsException);
                    return err;
                }
                try roots.append(allocator, members.nodeOf(item));
            }
        }
    }
    const html = dom_markup.serializeInnerHtmlAlloc(allocator, it.dom(), it.id, options, roots.items) catch |err|
        return it.bridge.refused(err, try it.shared(""));
    defer allocator.free(html);
    try it.vm.chargeElements(content.markup_cost *| html.len);
    return .{ .string = try it.vm.heap.newString(html) };
}
