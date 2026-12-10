//! Narrow stock HTML host absence facts for an already verified, frozen
//! document. These attributes cannot appear from pointer/offset changes.
//! The caller, not these lexical readers, owns the immutable-source proof.
const std = @import("std");
const reach = @import("selector_reach.zig");
const datetime = @import("datetime_hosts.zig");
const types = @import("search_type_absence.zig");

pub const Facts = struct {
    list_absent: bool = false,
    disabled_absent: bool = false,
    aria_disabled_absent: bool = false,
    datetime_absent: bool = false,
    inner_spin_absent: bool = false,
    search_absent: bool = false,
    color_absent: bool = false,
    file_absent: bool = false,
    range_absent: bool = false,

    pub fn fromImmutable(source: []const u8) Facts {
        if (source.len == 0 or source.len > 64 * 1024 or !std.unicode.utf8ValidateSlice(source) or
            std.mem.indexOfScalar(u8, source, 0) != null or std.ascii.findIgnoreCase(source, "shadowroot") != null)
            return .{};
        return .{
            .list_absent = !reach.staticHtmlMayContainAttribute(source, "list"),
            .disabled_absent = !reach.staticHtmlMayContainAttribute(source, "disabled"),
            .aria_disabled_absent = !reach.staticHtmlMayContainAttribute(source, "aria-disabled"),
            .datetime_absent = datetime.definitelyNoDatetimeHosts(source),
            .inner_spin_absent = datetime.definitelyNoInnerSpinHosts(source),
            .search_absent = types.definitelyAbsentForControl(source, .search),
            .color_absent = types.definitelyAbsentForControl(source, .color),
            .file_absent = types.definitelyAbsentForControl(source, .file),
            .range_absent = types.definitelyAbsentForControl(source, .range),
        };
    }
};

test "literal list and encoded neighbors retain actual UA hosts instead of simulating them" {
    const stock = Facts.fromImmutable("<!doctype html><input type=text id=search>");
    try std.testing.expect(stock.list_absent and stock.datetime_absent and stock.inner_spin_absent);
    const real = Facts.fromImmutable("<!doctype html><input type=text LiSt=suggestions><datalist id=suggestions><option></datalist>");
    try std.testing.expect(!real.list_absent and real.datetime_absent);
    const temporal = Facts.fromImmutable("<!doctype html><input type='d&#97;te'>");
    try std.testing.expect(!temporal.datetime_absent and !temporal.inner_spin_absent);
}

test "fieldsets, optgroups and aria are not conflated with each other or quiet input" {
    const fieldset = Facts.fromImmutable("<!doctype html><fieldset DISABLED><input></fieldset>");
    try std.testing.expect(!fieldset.disabled_absent and fieldset.aria_disabled_absent);
    const opt = Facts.fromImmutable("<!doctype html><select><optgroup disabled><option></option></optgroup></select>");
    try std.testing.expect(!opt.disabled_absent);
    const aria = Facts.fromImmutable("<!doctype html><button aria-disabled=true></button>");
    try std.testing.expect(!aria.aria_disabled_absent and !aria.disabled_absent);
}

test "genuine type and uncertain values keep stock form parts in scope" {
    const real = Facts.fromImmutable("<!doctype html><input type=search><input type=color><input type=file><input type=range>");
    try std.testing.expect(!real.search_absent and !real.color_absent and !real.file_absent and !real.range_absent);
    const uncertain = Facts.fromImmutable("<!doctype html><input type='ra&#110;ge'>");
    try std.testing.expect(!uncertain.range_absent);
    const shadow = Facts.fromImmutable("<!doctype html><template shadowrootmode=open><input></template>");
    try std.testing.expect(!shadow.range_absent and !shadow.list_absent);
}
