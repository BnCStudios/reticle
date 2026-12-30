//! Finding nodes: by id, name, tag and class, and with selectors.

const std = @import("std");
const NodeId = @import("dom_runtime").NodeId;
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
    try it.vm.chargeText(known.len);
    return known;
}

fn firstMatch(it: *Call, outwards: bool) !?NodeId {
    const allocator = it.bridge.allocator;
    const selector = try it.text(0);
    try it.vm.chargeText(selector.len);
    var visited: usize = 0;
    const found = it.dom().firstSelectorMatch(allocator, it.id, selector, outwards, &visited) catch |err| again: {
        const known = try usable(it, selector, err) orelse return null;
        defer allocator.free(known);
        break :again try it.dom().firstSelectorMatch(allocator, it.id, known, outwards, &visited);
    };
    try it.vm.chargeElements(64 * visited);
    return found;
}

fn matches(it: *Call) !Value {
    return boolean(try firstMatch(it, false) != null);
}

fn closest(it: *Call) !Value {
    return try it.wrap(try firstMatch(it, true) orelse return .null_val);
}

fn find(it: *Call, limit: usize) ![]NodeId {
    const allocator = it.bridge.allocator;
    const selector = try it.text(0);
    try it.vm.chargeText(selector.len);
    var visited: usize = 0;
    const ids = it.dom().findBySelector(allocator, it.id, selector, limit, &visited) catch |err| again: {
        const known = try usable(it, selector, err) orelse return &.{};
        defer allocator.free(known);
        break :again try it.dom().findBySelector(allocator, it.id, known, limit, &visited);
    };
    errdefer allocator.free(ids);
    try it.vm.chargeElements(64 * visited);
    return ids;
}

fn querySelector(it: *Call) !Value {
    const ids = try find(it, 1);
    defer it.bridge.allocator.free(ids);
    return if (ids.len == 0) .null_val else try it.wrap(ids[0]);
}

fn querySelectorAll(it: *Call) !Value {
    const ids = try find(it, it.dom().limits.max_selector_results);
    defer it.bridge.allocator.free(ids);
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
    const namespace = try it.nullableText(0);
    const local = try it.text(1);
    return try node_lists.below(it, .{ .tag_ns = .{ .namespace = if (namespace.len == 0) null else namespace, .local = local } });
}

fn getElementsByClassName(it: *Call) !Value {
    return try node_lists.below(it, .{ .classes = try it.text(0) });
}

fn getElementsByName(it: *Call) !Value {
    return try node_lists.below(it, .{ .name = try it.text(0) });
}
