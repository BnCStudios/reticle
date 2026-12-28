//! What `element.style` reads and writes. The declarations come from the style attribute and are
//! kept until it changes; what script sets goes into the attribute at once.

const std = @import("std");
const css_mod = @import("css");
const dom_runtime_mod = @import("dom_runtime");
const bridge_mod = @import("../bridge.zig");
const members = @import("members.zig");

const Bridge = bridge_mod.Bridge;
const Call = members.Call;
const NodeId = dom_runtime_mod.NodeId;
const block = css_mod.block;

pub const State = struct {
    items: []const block.Item = &.{},
    /// The declarations as text, as of `version` of the attributes in the document.
    text: []const u8 = "",
    version: ?u64 = null,
};

// What work on declarations costs, in elements of a budget. Measured like those in `js`.
const byte_cost = 16;
/// More for each byte that ends a word, as most of the work is done once for every part.
const part_cost = 256;
const start_cost = 256;
const item_cost = 64;
/// More for a longhand, as it may be a part of several shorthands.
const longhand_cost = 128;

/// What reading CSS costs.
pub fn parseCost(text: []const u8) usize {
    var parts: usize = 0;
    for (text) |c| parts += @intFromBool(c == ' ' or c == ',' or c == '(' or c == '[' or c == ';' or c == '{');
    return start_cost +| byte_cost *| text.len +| part_cost *| parts;
}

/// What going through all of `items` to say them as text costs.
pub fn itemsCost(items: []const block.Item) usize {
    var cost: usize = start_cost;
    var whole: []const u8 = "";
    for (items) |item| {
        cost +|= item_cost + (item.name.len + item.value.len) / 4;
        if (!std.mem.startsWith(u8, item.name, "--")) cost +|= longhand_cost;
        // Looks for the other parts of the shorthand.
        if (item.pending.len == 0 or std.mem.eql(u8, item.pending, whole)) continue;
        whole = item.pending;
        cost +|= 4 *| items.len;
    }
    return cost;
}

/// What setting one property among `items` costs.
pub fn setCost(name: []const u8, value: []const u8, items: []const block.Item) usize {
    return parseCost(value) +| byte_cost *| name.len +| 4 *| items.len;
}

/// The declarations that the element's style attribute sets. They stay until script runs.
pub fn read(bridge: *Bridge, state: *State, id: NodeId) ![]const block.Item {
    const doc = bridge.dom;
    // The policies of the page may not have been asked about the attribute yet.
    if (doc.firstChangedStyle() != null) try bridge.documentChanged(.undefined);
    if (state.version == doc.nodes.attribute_changes) return state.items;
    const vm = &bridge.js.inner;
    const text = doc.styleText(id) orelse "";
    try vm.chargeBytes(text.len);
    if (!std.mem.eql(u8, text, state.text)) {
        try vm.chargeElements(parseCost(text));
        var arena: std.heap.ArenaAllocator = .init(bridge.allocator);
        defer arena.deinit();
        try keep(bridge, state, try block.parse(arena.allocator(), text), text);
    }
    state.version = doc.nodes.attribute_changes;
    return state.items;
}

fn keep(bridge: *Bridge, state: *State, items: []const block.Item, text: []const u8) !void {
    const alloc = bridge.js.inner.heap.alloc();
    const own_text = try alloc.dupe(u8, text);
    state.items = try block.copy(alloc, items);
    state.text = own_text;
    state.version = null;
}

/// Makes `items` the declarations of the element. `a` is for what only this call needs.
fn write(it: *Call, a: std.mem.Allocator, state: *State, id: NodeId, items: []const block.Item) !void {
    const doc = it.dom();
    try it.vm.chargeElements(itemsCost(items));
    const text = try block.serialize(a, items);
    // Script can have taken a part out of a shorthand that no text can say without the part.
    const applied = if (try block.hasBrokenShorthand(a, items)) try block.effective(a, items) else text;
    try it.vm.chargeBytes(text.len +| applied.len);
    try keep(it.bridge, state, items, applied);
    try doc.setAttribute(id, "style", text);
    if (applied.ptr == text.ptr) doc.allowStyleAttribute(id) else try doc.setStyleText(id, applied);
    state.version = doc.nodes.attribute_changes;
    try it.bridge.leaveHidden();
}

/// Sets a property, or removes it when `value` is empty. What is not valid changes nothing.
pub fn set(it: *Call, state: *State, id: NodeId, name: []const u8, value: []const u8, important: bool) !void {
    if (value.len == 0) return remove(it, state, id, name);
    const items = try read(it.bridge, state, id);
    try it.vm.chargeElements(setCost(name, value, items));
    var arena: std.heap.ArenaAllocator = .init(it.bridge.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    if (try block.set(a, items, name, value, important)) |changed| try write(it, a, state, id, changed);
}

pub fn remove(it: *Call, state: *State, id: NodeId, name: []const u8) !void {
    const items = try read(it.bridge, state, id);
    try it.vm.chargeElements(4 * items.len);
    var arena: std.heap.ArenaAllocator = .init(it.bridge.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    if (try block.remove(a, items, name)) |changed| try write(it, a, state, id, changed);
}

/// Replaces all declarations.
pub fn setText(it: *Call, state: *State, id: NodeId, text: []const u8) !void {
    try it.vm.chargeElements(parseCost(text));
    var arena: std.heap.ArenaAllocator = .init(it.bridge.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try write(it, a, state, id, try block.parse(a, text));
}
