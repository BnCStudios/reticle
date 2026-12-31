//! What an `<option>` says of itself, and which options of a `select` are chosen.

const dom_runtime_mod = @import("dom_runtime");
const members = @import("members.zig");
const reflection = @import("reflection.zig");
const Value = @import("js").Value;

const Call = members.Call;
const forms = dom_runtime_mod.forms;
const none = dom_runtime_mod.none;

pub const element: []const members.Member = &.{
    members.accessor("text", text, setText),
    members.accessor("label", label, reflection.Text("label").set),
    members.accessor("selected", selected, setSelected),
    reflection.flag("defaultSelected", "selected"),
    members.getter("index", index),
    members.getter("form", form),
};

fn text(it: *Call) !Value {
    const shown = try forms.optionText(it.dom(), it.bridge.allocator, it.id);
    defer it.bridge.allocator.free(shown);
    return try it.string(shown);
}

fn setText(it: *Call) !Value {
    try it.dom().setTextContent(it.id, try it.text(0));
    return .undefined;
}

fn label(it: *Call) !Value {
    const given = it.dom().getAttribute(it.id, "label") orelse "";
    return if (given.len > 0) try it.string(given) else try text(it);
}

fn selected(it: *Call) !Value {
    try chargeOptions(it);
    return members.boolean(forms.isOptionChosen(it.dom(), it.id));
}

fn setSelected(it: *Call) !Value {
    try chargeOptions(it);
    forms.chooseOption(it.dom(), it.id, it.arg(0).isTruthy());
    return .undefined;
}

fn index(it: *Call) !Value {
    const select = forms.selectOf(it.dom(), it.id) orelse return members.number(0);
    try chargeOptions(it);
    return members.number(forms.optionIndex(it.dom(), select, it.id) orelse 0);
}

fn form(it: *Call) !Value {
    const select = forms.selectOf(it.dom(), it.id) orelse return .null_val;
    return try it.wrap(forms.formOwner(it.dom(), select) orelse none);
}

/// Finding out its place takes a look at the options before it.
fn chargeOptions(it: *Call) !void {
    const select = forms.selectOf(it.dom(), it.id) orelse return;
    try chargeSelect(it, select);
}

pub fn chargeSelect(it: *Call, select: dom_runtime_mod.NodeId) !void {
    var count: usize = 0;
    var next = forms.nextOption(it.dom(), select, null);
    while (next) |id| : (next = forms.nextOption(it.dom(), select, id)) count += 1;
    try it.vm.chargeElements(8 * count);
}
