//! Attributes of elements by their names.

const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const attribute_nodes = @import("attribute_nodes.zig");
const handlers = @import("handlers.zig");
const members = @import("members.zig");

const Call = members.Call;
const Value = js_mod.Value;
const boolean = members.boolean;
const find = dom_runtime_mod.attributes.find;
const findNs = dom_runtime_mod.attributes.findNs;
const method = members.method;
const names = dom_runtime_mod.names;

pub const element: []const members.Member = &.{
    method("getAttribute", 1, getAttribute),
    method("getAttributeNS", 2, getAttributeNs),
    method("getAttributeNames", 0, getAttributeNames),
    method("hasAttribute", 1, hasAttribute),
    method("hasAttributeNS", 2, hasAttributeNs),
    method("hasAttributes", 0, hasAttributes),
    method("removeAttribute", 1, removeAttribute),
    method("removeAttributeNS", 2, removeAttributeNs),
    method("setAttribute", 2, setAttribute),
    method("setAttributeNS", 3, setAttributeNs),
    method("toggleAttribute", 1, toggleAttribute),
};

pub fn checkName(it: *Call, name: []const u8) !void {
    if (!names.isValidAttributeName(name)) return it.fail("InvalidCharacterError", "'{s}' is not a valid attribute name.", .{name});
}

/// Checks a name that can have a prefix.
pub fn checkQualified(it: *Call, namespace: ?[]const u8, name: []const u8) !void {
    const kind = "InvalidCharacterError";
    const given = "The qualified name provided ('{s}') ";
    if (std.mem.indexOfScalar(u8, name, ':')) |colon| {
        if (colon == 0) return it.fail(kind, given ++ "has an empty namespace prefix.", .{name});
        if (colon + 1 == name.len) return it.fail(kind, given ++ "has an empty local name.", .{name});
    }
    if (name.len == 0) return it.fail(kind, "The qualified name provided is empty.", .{});
    for (0..name.len) |i| if (!names.isValidAttributeName(name[i..][0..1])) {
        return it.fail(kind, given ++ "contains the invalid character '{c}'.", .{ name, name[i] });
    };
    if (names.mayBeIn(namespace, name)) return;
    if (it.place.interface == .Element) return it.fail("NamespaceError", "'{s}' is an invalid namespace for attributes.", .{namespace orelse ""});
    return it.fail("NamespaceError", "The namespace URI provided ('{s}') is not valid for the qualified name provided ('{s}').", .{ namespace orelse "", name });
}

/// Argument 0 of a method for names with a namespace. Null for none.
pub fn namespaceArg(it: *Call) !?[]const u8 {
    const uri = try it.nullableText(0);
    return if (uri.len > 0) uri else null;
}

/// The place of the attribute that the first arguments name.
fn named(it: *Call) !?usize {
    const name = try it.text(0);
    return find(it.node(), name);
}

fn namedNs(it: *Call) !?usize {
    const namespace = try namespaceArg(it);
    const local = try it.text(1);
    return findNs(it.node(), namespace, local);
}

fn valueAt(it: *Call, place: ?usize) !Value {
    const val = it.node().attrs.items[place orelse return .null_val].value;
    try it.vm.chargeBytes(val.len);
    return try it.string(val);
}

fn getAttribute(it: *Call) !Value {
    return try valueAt(it, try named(it));
}

fn getAttributeNs(it: *Call) !Value {
    return try valueAt(it, try namedNs(it));
}

fn hasAttribute(it: *Call) !Value {
    return boolean(try named(it) != null);
}

fn hasAttributeNs(it: *Call) !Value {
    return boolean(try namedNs(it) != null);
}

fn hasAttributes(it: *Call) !Value {
    return boolean(it.node().attrs.items.len > 0);
}

fn getAttributeNames(it: *Call) !Value {
    const out = try it.vm.heap.newArray();
    for (it.node().attrs.items) |attribute| try out.items.append(it.vm.heap.alloc(), try it.shared(attribute.name));
    return .{ .array = out };
}

fn setAttribute(it: *Call) !Value {
    const name = try it.text(0);
    const val = try it.text(1);
    try checkName(it, name);
    try write(it, name, val);
    return .undefined;
}

fn write(it: *Call, name: []const u8, val: []const u8) !void {
    try it.vm.chargeBytes(val.len);
    const known = find(it.node(), name);
    if (known) |place| {
        try it.dom().setAttributeAt(it.id, place, val);
    } else if (names.foldsCase(it.node())) {
        const lower = try std.ascii.allocLowerString(it.bridge.allocator, name);
        defer it.bridge.allocator.free(lower);
        try it.dom().setAttributeNs(it.id, null, lower, val);
    } else try it.dom().setAttributeNs(it.id, null, name, val);
    if (find(it.node(), name)) |place| try handlers.attributeSet(it.bridge, it.id, it.node().attrs.items[place], val, known != null);
    try it.bridge.leaveHidden();
}

fn setAttributeNs(it: *Call) !Value {
    const namespace = try namespaceArg(it);
    const name = try it.text(1);
    const val = try it.text(2);
    try checkQualified(it, namespace, name);
    try it.vm.chargeBytes(val.len);
    const known = findNs(it.node(), namespace, name) != null;
    try it.dom().setAttributeNs(it.id, namespace, name, val);
    if (namespace == null) if (findNs(it.node(), null, name)) |place| try handlers.attributeSet(it.bridge, it.id, it.node().attrs.items[place], val, known);
    try it.bridge.leaveHidden();
    return .undefined;
}

fn removeAttribute(it: *Call) !Value {
    try erase(it, try named(it) orelse return .undefined);
    return .undefined;
}

fn removeAttributeNs(it: *Call) !Value {
    try erase(it, try namedNs(it) orelse return .undefined);
    return .undefined;
}

fn erase(it: *Call, place: usize) !void {
    try attribute_nodes.release(it, it.object(), place);
    handlers.attributeGone(it.bridge, it.id, it.node().attrs.items[place]);
    _ = it.dom().removeAttributeAt(it.id, place);
}

fn toggleAttribute(it: *Call) !Value {
    const name = try it.text(0);
    const force: ?bool = if (it.args.len > 1 and it.args[1] != .undefined) it.args[1].isTruthy() else null;
    try checkName(it, name);
    const place = find(it.node(), name);
    const wanted = force orelse (place == null);
    if (wanted and place == null) try write(it, name, "") else if (!wanted) if (place) |i| try erase(it, i);
    return boolean(wanted);
}
