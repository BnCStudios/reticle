//! `contentEditable` of an element, and whether a person can edit it: HTML, "editing host".

const std = @import("std");
const members = @import("members.zig");
const Value = @import("js").Value;

const Call = members.Call;

pub const element: []const members.Member = &.{
    members.accessor("contentEditable", contentEditable, setContentEditable),
    members.getter("isContentEditable", isContentEditable),
};

const State = enum {
    true,
    false,
    @"plaintext-only",
    inherit,

    fn of(text: ?[]const u8) State {
        const given = text orelse return .inherit;
        if (given.len == 0) return .true;
        inline for (.{ State.true, State.false, State.@"plaintext-only" }) |state| if (std.ascii.eqlIgnoreCase(given, @tagName(state))) return state;
        return .inherit;
    }
};

fn contentEditable(it: *Call) !Value {
    return try it.shared(@tagName(State.of(it.dom().getAttribute(it.id, "contenteditable"))));
}

fn setContentEditable(it: *Call) !Value {
    const given = try it.text(0);
    if (std.ascii.eqlIgnoreCase(given, "inherit")) {
        _ = it.dom().removeAttribute(it.id, "contenteditable");
        return .undefined;
    }
    const state = State.of(given);
    if (given.len == 0 or state == .inherit) return it.fail("SyntaxError", "The value provided ('{s}') is not one of 'true', 'false', 'plaintext-only', or 'inherit'.", .{given});
    try it.dom().setAttribute(it.id, "contenteditable", @tagName(state));
    return .undefined;
}

/// What the closest element that says something of it says.
fn isContentEditable(it: *Call) !Value {
    const doc = it.dom();
    var id = it.id;
    var steps: usize = 1;
    while (doc.get(id)) |n| : (steps += 1) {
        const state: State = if (n.kind == .element) .of(doc.getAttribute(id, "contenteditable")) else .inherit;
        if (state != .inherit) {
            try it.vm.chargeElements(8 * steps);
            return members.boolean(state != .false);
        }
        id = n.parent;
    }
    try it.vm.chargeElements(8 * steps);
    return members.boolean(false);
}
