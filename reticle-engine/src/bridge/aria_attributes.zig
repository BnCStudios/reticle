//! The accessibility attributes as properties of elements: ARIA, "interface mixin ARIAMixin".

const std = @import("std");
const members = @import("members.zig");
const Value = @import("js").Value;

const Call = members.Call;

pub const element: []const members.Member = blk: {
    const after_aria = [_][]const u8{
        "Atomic",    "AutoComplete", "BrailleLabel",    "BrailleRoleDescription", "Busy",        "Checked",  "ColCount",
        "ColIndex",  "ColIndexText", "ColSpan",         "Current",                "Description", "Disabled", "Expanded",
        "HasPopup",  "Hidden",       "Invalid",         "KeyShortcuts",           "Label",       "Level",    "Live",
        "Modal",     "MultiLine",    "MultiSelectable", "Orientation",            "Placeholder", "PosInSet", "Pressed",
        "ReadOnly",  "Relevant",     "Required",        "RoleDescription",        "RowCount",    "RowIndex", "RowIndexText",
        "RowSpan",   "Selected",     "SetSize",         "Sort",                   "ValueMax",    "ValueMin", "ValueNow",
        "ValueText",
    };
    var list: []const members.Member = &.{members.accessor("role", Shown("role").get, Shown("role").set)};
    @setEvalBranchQuota(10_000);
    for (after_aria) |name| {
        var lower: [name.len]u8 = undefined;
        _ = std.ascii.lowerString(&lower, name);
        const attribute = "aria-" ++ lower;
        list = list ++ .{members.accessor("aria" ++ name, Shown(attribute).get, Shown(attribute).set)};
    }
    break :blk list;
};

/// The text of an attribute, or null without one. Null takes it away.
fn Shown(comptime attribute: []const u8) type {
    return struct {
        fn get(it: *Call) !Value {
            return try it.string(it.dom().getAttribute(it.id, attribute) orelse return .null_val);
        }

        fn set(it: *Call) !Value {
            if (it.arg(0).isNullish()) {
                _ = it.dom().removeAttribute(it.id, attribute);
            } else {
                try it.dom().setAttribute(it.id, attribute, try it.text(0));
            }
            return .undefined;
        }
    };
}
