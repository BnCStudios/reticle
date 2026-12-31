//! What a `select` says of its options, and `HTMLOptionsCollection`.

const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const members = @import("members.zig");
const node_lists = @import("node_lists.zig");
const nodes = @import("nodes.zig");
const chargeSelect = @import("option_element.zig").chargeSelect;

const Call = members.Call;
const NodeId = dom_runtime_mod.NodeId;
const Value = @import("js").Value;
const forms = dom_runtime_mod.forms;
const none = dom_runtime_mod.none;

pub const element: []const members.Member = &.{
    members.getter("options", options),
    members.getter("selectedOptions", selectedOptions),
    members.accessor("selectedIndex", selectedIndex, setSelectedIndex),
    members.method("add", 1, add),
    members.method("remove", 0, remove),
};

pub const collection: []const members.Member = &.{
    members.accessor("selectedIndex", collectionIndex, setCollectionIndex),
    members.method("add", 1, addToCollection),
    members.method("remove", 1, removeFromCollection),
};

fn options(it: *Call) !Value {
    return try node_lists.below(it, .options);
}

fn selectedOptions(it: *Call) !Value {
    return try node_lists.below(it, .selected_options);
}

fn selectedIndex(it: *Call) !Value {
    return read(it, it.id);
}

fn setSelectedIndex(it: *Call) !Value {
    return try write(it, it.id);
}

fn collectionIndex(it: *Call) !Value {
    return read(it, node_lists.optionsOwner(it.this) orelse return it.illegal());
}

fn setCollectionIndex(it: *Call) !Value {
    return try write(it, node_lists.optionsOwner(it.this) orelse return it.illegal());
}

fn read(it: *Call, id: NodeId) Value {
    const i = forms.getSelectedIndex(it.dom(), id) orelse return members.number(-1);
    return if (forms.hasChosenOption(it.dom(), id)) members.number(i) else members.number(-1);
}

fn write(it: *Call, id: NodeId) !Value {
    const i = (Value{ .number = try it.vm.toNumber(it.arg(0)) }).toInt32();
    if (i < 0 or !forms.setSelectedIndex(it.dom(), id, @intCast(i))) forms.chooseNothing(it.dom(), id);
    return .undefined;
}

fn add(it: *Call) !Value {
    return try insert(it, it.id);
}

fn addToCollection(it: *Call) !Value {
    return try insert(it, node_lists.optionsOwner(it.this) orelse return it.illegal());
}

/// Without an argument this is the `remove` that every element has.
fn remove(it: *Call) !Value {
    if (it.args.len > 0) return try removeAt(it, it.id);
    try nodes.detach(it, it.id);
    it.dom().refreshLandmarks();
    return .undefined;
}

fn removeFromCollection(it: *Call) !Value {
    return try removeAt(it, node_lists.optionsOwner(it.this) orelse return it.illegal());
}

/// Puts an option or a group before another one, before the option with a number, or at the end.
fn insert(it: *Call, select: NodeId) !Value {
    const new = it.optionalNode(0);
    if (new == null or !(isTag(it, new.?, "option") or isTag(it, new.?, "optgroup")))
        return it.fail("TypeError", "The provided value is not of type '(HTMLOptGroupElement or HTMLOptionElement)'.", .{});

    const next = try placeOf(it, select);
    if (next == new.?) return .undefined;
    const top = if (next == none or it.optionalNode(1) != null) select else it.dom().get(next).?.parent;
    const brings_choice = isTag(it, new.?, "option") and forms.isOptionChosen(it.dom(), new.?);
    const chosen = if (brings_choice) new else forms.nextChosen(it.dom(), select, null);
    try nodes.insert(it, top, new.?, next);
    keepChoice(it, select, chosen);
    it.dom().refreshLandmarks();
    return .undefined;
}

/// What the second argument of `add` stands for, or none for the end.
fn placeOf(it: *Call, select: NodeId) !NodeId {
    const given = it.arg(1);
    const before = it.optionalNode(1);
    if (given.isNullish() or (before != null and it.dom().get(before.?).?.kind == .element)) {
        try chargeSelect(it, select);
        return before orelse none;
    }
    // Converting the index can itself change the options.
    const index = (Value{ .number = try it.vm.toNumber(given) }).toInt32();
    try chargeSelect(it, select);
    return optionAt(it, select, index) orelse none;
}

fn removeAt(it: *Call, select: NodeId) !Value {
    const index = (Value{ .number = try it.vm.toNumber(it.arg(0)) }).toInt32();
    try chargeSelect(it, select);
    const old = optionAt(it, select, index) orelse return .undefined;
    const chosen = forms.nextChosen(it.dom(), select, null);
    try nodes.detach(it, old);
    keepChoice(it, select, if (chosen == old) null else chosen);
    it.dom().refreshLandmarks();
    return .undefined;
}

/// A `select` with one choice remembers its number, which changes with the options before it.
/// Null stands for a choice that is gone, after which the first option is it.
fn keepChoice(it: *Call, select: NodeId, chosen: ?NodeId) void {
    const doc = it.dom();
    if (forms.hasSeveral(doc, select)) return;
    const index = forms.optionIndex(doc, select, chosen orelse none) orelse 0;
    _ = forms.setSelectedIndex(doc, select, index);
}

fn optionAt(it: *Call, select: NodeId, index: i32) ?NodeId {
    if (index < 0) return null;
    var next = forms.nextOption(it.dom(), select, null);
    for (0..@intCast(index)) |_| next = forms.nextOption(it.dom(), select, next orelse return null);
    return next;
}

fn isTag(it: *Call, id: NodeId, tag: []const u8) bool {
    const node = it.dom().get(id).?;
    return node.kind == .element and std.mem.eql(u8, node.tag, tag);
}
