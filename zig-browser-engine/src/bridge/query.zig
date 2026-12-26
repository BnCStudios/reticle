//! Finding nodes: by id, name, tag and class, and with selectors.

const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const members = @import("members.zig");
const node_lists = @import("node_lists.zig");
const unmatched = @import("unmatched_selectors.zig");

const Call = members.Call;
const Value = js_mod.Value;
const boolean = members.boolean;
const method = members.method;

pub const element: []const members.Member = &.{
    method("closest", 1, closest),
    method("matches", 1, matches),
    method("webkitMatchesSelector", 1, matches),
    method("getElementsByClassName", 1, getElementsByClassName),
    method("getElementsByTagName", 1, getElementsByTagName),
    method("getElementsByTagNameNS", 2, getElementsByTagNameNs),
};

/// Of nodes that have children.
pub const parent: []const members.Member = &.{
    method("querySelector", 1, querySelector),
    method("querySelectorAll", 1, querySelectorAll),
};

pub const by_id: []const members.Member = &.{method("getElementById", 1, getElementById)};

pub const document: []const members.Member = element[3..] ++ [_]members.Member{method("getElementsByName", 1, getElementsByName)};

/// What the engine can match of a selector that it refused with `err`, null for nothing. Throws if
/// the selector is wrong. The caller frees it.
fn usable(it: *Call, selector: []const u8, err: anyerror) !?[]const u8 {
    if (err == error.OutOfMemory) return err;
    if (std.mem.trim(u8, selector, " \t\n\r\x0c").len == 0) return it.fail("SyntaxError", "The provided selector is empty.", .{});
    if (!try unmatched.isValid(it, selector)) return it.fail("SyntaxError", "'{s}' is not a valid selector.", .{selector});
    const known = try unmatched.knownPart(it, selector) orelse return null;
    errdefer it.bridge.allocator.free(known);
    try chargeAll(it, known);
    return known;
}

/// The selector, to be called before it is matched with the elements of the document.
fn begin(it: *Call) ![]const u8 {
    const selector = try it.text(0);
    try chargeAll(it, selector);
    return selector;
}

fn chargeAll(it: *Call, selector: []const u8) !void {
    try it.vm.chargeText(selector.len);
    try it.vm.chargeElements(64 * it.dom().nodes.items.len);
}

/// The same for a question about one element, which often takes only its ancestors.
fn beginOne(it: *Call) ![]const u8 {
    const selector = try it.text(0);
    if (dom_runtime_mod.looksAround(selector)) {
        try chargeAll(it, selector);
        return selector;
    }
    try it.vm.chargeText(selector.len);
    var cur = it.id;
    var ancestors: usize = 0;
    while (it.dom().get(cur)) |node| : (cur = node.parent) ancestors += 1;
    try it.vm.chargeElements(64 * ancestors);
    return selector;
}

fn matches(it: *Call) !Value {
    const allocator = it.bridge.allocator;
    const selector = try beginOne(it);
    return boolean(it.dom().matches(allocator, it.id, selector) catch |err| again: {
        const known = try usable(it, selector, err) orelse return boolean(false);
        defer allocator.free(known);
        break :again try it.dom().matches(allocator, it.id, known);
    });
}

fn closest(it: *Call) !Value {
    const allocator = it.bridge.allocator;
    const selector = try beginOne(it);
    const found = it.dom().closest(allocator, it.id, selector) catch |err| again: {
        const known = try usable(it, selector, err) orelse return .null_val;
        defer allocator.free(known);
        break :again try it.dom().closest(allocator, it.id, known);
    };
    return try it.wrap(found orelse return .null_val);
}

fn querySelector(it: *Call) !Value {
    const allocator = it.bridge.allocator;
    const selector = try begin(it);
    const found = it.dom().querySelectorIn(allocator, it.id, selector) catch |err| again: {
        const known = try usable(it, selector, err) orelse return .null_val;
        defer allocator.free(known);
        break :again try it.dom().querySelectorIn(allocator, it.id, known);
    };
    return try it.wrap(found orelse return .null_val);
}

fn querySelectorAll(it: *Call) !Value {
    const allocator = it.bridge.allocator;
    const selector = try begin(it);
    const ids = it.dom().querySelectorAllIn(allocator, it.id, selector) catch |err| again: {
        const known = try usable(it, selector, err) orelse return try node_lists.fixedList(it.bridge, &.{});
        defer allocator.free(known);
        break :again try it.dom().querySelectorAllIn(allocator, it.id, known);
    };
    defer allocator.free(ids);
    const found = try it.vm.heap.alloc().alloc(Value, ids.len);
    for (ids, found) |id, *place| place.* = try it.wrap(id);
    return try node_lists.fixedList(it.bridge, found);
}

fn getElementById(it: *Call) !Value {
    const id = try it.text(0);
    var visited: usize = 0;
    const found = it.dom().findElementById(it.id, id, &visited);
    try it.vm.chargeElements(4 * visited);
    return try it.wrap(found orelse return .null_val);
}

fn getElementsByTagName(it: *Call) !Value {
    const name = try it.text(0);
    return try node_lists.below(it, .{ .tag = .{ .name = name, .lower = name } });
}

fn getElementsByTagNameNs(it: *Call) !Value {
    const namespace = try it.textOrEmpty(0);
    const local = try it.text(1);
    return try node_lists.below(it, .{ .tag_ns = .{ .namespace = if (namespace.len == 0) null else namespace, .local = local } });
}

fn getElementsByClassName(it: *Call) !Value {
    return try node_lists.below(it, .{ .classes = try it.text(0) });
}

fn getElementsByName(it: *Call) !Value {
    return try node_lists.below(it, .{ .name = try it.text(0) });
}
