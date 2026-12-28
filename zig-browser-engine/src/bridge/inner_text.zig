//! `innerText` and `outerText`.

const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const members = @import("members.zig");
const rendered_text = @import("rendered_text.zig");

const Call = members.Call;
const NodeId = dom_runtime_mod.NodeId;
const Value = js_mod.Value;
const accessor = members.accessor;
const none = dom_runtime_mod.none;

pub const element: []const members.Member = &.{
    accessor("innerText", get, setInnerText),
    accessor("outerText", get, setOuterText),
};

fn get(it: *Call) !Value {
    const allocator = it.bridge.allocator;
    const text = read(it) catch |err| return it.bridge.refused(err, try it.shared(""));
    defer allocator.free(text);
    return it.string(text);
}

fn read(it: *Call) ![]u8 {
    if (try rendered_text.of(it.bridge, it.id)) |text| return text;
    const all = try it.dom().getTextContent(it.bridge.allocator, it.id);
    errdefer it.bridge.allocator.free(all);
    try it.vm.chargeElements(all.len / 4);
    return all;
}

fn setInnerText(it: *Call) !Value {
    const text = try it.textOrEmpty(0);
    try it.bridge.leaveFocus(it.id, .children);
    try it.vm.chargeElements(text.len / 4);
    if (std.mem.indexOfAny(u8, text, "\r\n") == null) {
        try it.dom().setTextContent(it.id, text);
        return .undefined;
    }
    while (it.node().first_child != none) {
        try it.vm.chargeElements(4);
        _ = try it.dom().removeChild(it.id, it.node().first_child);
    }
    _ = try insertLines(it, it.id, none, text);
    it.dom().findLandmarks();
    return .undefined;
}

/// Puts `text` into `top` before `next`, with a `<br>` for each line break. Returns whether there was any.
fn insertLines(it: *Call, top: NodeId, next: NodeId, text: []const u8) !bool {
    const doc = it.dom();
    var rest = text;
    while (true) {
        const end = std.mem.indexOfAny(u8, rest, "\r\n") orelse rest.len;
        if (end > 0) try doc.insertBefore(top, try doc.createTextNode(rest[0..end]), next);
        if (end == rest.len) return text.len > 0;
        try it.vm.chargeElements(16);
        try doc.insertBefore(top, try doc.createElement("br"), next);
        rest = rest[end + @as(usize, if (std.mem.startsWith(u8, rest[end..], "\r\n")) 2 else 1) ..];
    }
}

fn setOuterText(it: *Call) !Value {
    const text = try it.textOrEmpty(0);
    if (it.node().parent != none) try it.bridge.leaveFocus(it.id, .itself);
    const doc = it.dom();
    const top = it.node().parent;
    // A listener that heard of the focus can have taken the element out, too.
    if (top == none) return it.fail("NoModificationAllowedError", "The element has no parent.", .{});
    try it.vm.chargeElements(16 + text.len / 4);
    const before = it.node().prev_sibling;
    const after = it.node().next_sibling;
    if (!try insertLines(it, top, it.id, text)) try doc.insertBefore(top, try doc.createTextNode(""), it.id);
    _ = try doc.removeChild(top, it.id);
    if (doc.get(after)) |node| try joinNext(it, node.prev_sibling);
    try joinNext(it, before);
    doc.findLandmarks();
    return .undefined;
}

/// Makes one text of `id` and the text after it, if both are texts.
fn joinNext(it: *Call, id: NodeId) !void {
    const doc = it.dom();
    const first = doc.get(id) orelse return;
    const second = doc.get(first.next_sibling) orelse return;
    if (first.kind != .text or first.is_cdata or second.kind != .text or second.is_cdata) return;
    const next = first.next_sibling;
    const joined = try std.mem.concat(it.bridge.allocator, u8, &.{ first.text, second.text });
    defer it.bridge.allocator.free(joined);
    try it.vm.chargeBytes(joined.len);
    try doc.setTextContent(id, joined);
    _ = try doc.removeChild(doc.get(id).?.parent, next);
}
