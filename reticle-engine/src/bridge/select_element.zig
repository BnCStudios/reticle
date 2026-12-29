//! What a `select` says of its options, and `HTMLOptionsCollection`.

const dom_runtime_mod = @import("dom_runtime");
const members = @import("members.zig");
const node_lists = @import("node_lists.zig");

const Call = members.Call;
const NodeId = dom_runtime_mod.NodeId;
const Value = @import("js").Value;
const forms = dom_runtime_mod.forms;

pub const element: []const members.Member = &.{
    members.getter("options", options),
    members.getter("selectedOptions", selectedOptions),
    members.accessor("selectedIndex", selectedIndex, setSelectedIndex),
};

pub const collection: []const members.Member = &.{
    members.accessor("selectedIndex", collectionIndex, setCollectionIndex),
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
