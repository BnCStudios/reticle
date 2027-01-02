//! `open`, `write`, `writeln` and `close` of documents. `engine/document_writing.zig` does it.

const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const collection = @import("collection.zig");
const document_mod = @import("document.zig");
const documents = @import("documents.zig");
const event_target = @import("event_target.zig");
const handlers = @import("handlers.zig");
const members = @import("members.zig");

const Bridge = bridge_mod.Bridge;
const Call = members.Call;
const NodeId = dom_runtime_mod.NodeId;
const Value = js_mod.Value;
const method = members.method;

pub const document: []const members.Member = &.{
    method("close", 0, close),
    method("open", 0, open),
    method("write", 0, write),
    method("writeln", 0, writeln),
};

pub const Step = union(enum) { open, close, write: []const u8 };

/// The end of the parsing of a document without a window.
pub fn end(self: *Bridge, id: NodeId) !void {
    try document_mod.setReadyStateOf(self, id, "interactive");
    var event: dom_runtime_mod.Event = .{ .type_name = "DOMContentLoaded", .bubbles = true, .cancelable = false, .is_trusted = true };
    _ = try self.events.dispatch(self.dom, id, &event);
    try document_mod.setReadyStateOf(self, id, "complete");
}

fn tell(it: *Call, step: Step) !void {
    if (documents.isXml(it.dom(), it.id)) return it.fail("InvalidStateError", "Only HTML documents support {s}().", .{if (step == .write) "write" else it.place.name});
    // Only while the parser makes elements: see `settleParsed` in custom_elements.zig.
    if (it.dom().defined.no_writing > 0 and it.id == it.dom().root) return it.fail("InvalidStateError", "Custom element constructors and callbacks may not use {s}() while the parser makes the element.", .{it.place.name});
    if (it.bridge.host.write_document) |ask| try ask(it.bridge.host.ctx, it.id, step);
}

/// With three arguments it is that of the window, and nothing opens one here.
fn open(it: *Call) !Value {
    if (it.args.len > 2) return .null_val;
    try tell(it, .open);
    // The new content may need the room of the old one.
    collection.collectWhenDue(it.bridge, .{it.this});
    return it.this;
}

fn close(it: *Call) !Value {
    try tell(it, .close);
    return .undefined;
}

fn write(it: *Call) !Value {
    try writeAll(it, "");
    return .undefined;
}

fn writeln(it: *Call) !Value {
    try writeAll(it, "\n");
    return .undefined;
}

fn writeAll(it: *Call, last: []const u8) !void {
    const allocator = it.bridge.allocator;
    var text: std.ArrayList(u8) = .empty;
    defer text.deinit(allocator);
    for (0..it.args.len) |i| {
        const part = try it.text(i);
        try it.vm.chargeBytes(part.len);
        try text.appendSlice(allocator, part);
    }
    try text.appendSlice(allocator, last);
    try tell(it, .{ .write = text.items });
}

/// Drops every listener and handler of a document and what is in it, and of the window with
/// its document.
pub fn eraseListeners(self: *Bridge, id: NodeId) !void {
    event_target.dropWithin(self, id);
    if (id == self.dom.root) try handlers.erase(self, self.dom.window_id);
    try eraseIn(self, id);
}

fn eraseIn(self: *Bridge, id: NodeId) !void {
    try handlers.erase(self, id);
    const n = self.dom.get(id).?;
    const shadow_root = n.shadow_root;
    var child = n.first_child;
    if (shadow_root != dom_runtime_mod.none) try eraseIn(self, shadow_root);
    while (self.dom.get(child)) |inner| {
        const next = inner.next_sibling;
        try eraseIn(self, child);
        child = next;
    }
}
