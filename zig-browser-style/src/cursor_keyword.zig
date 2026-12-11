const std = @import("std");

pub const Keyword = enum {
    auto,
    default,
    none,
    context_menu,
    help,
    pointer,
    progress,
    wait,
    cell,
    crosshair,
    text,
    vertical_text,
    alias,
    copy,
    move,
    no_drop,
    not_allowed,
    grab,
    grabbing,
    all_scroll,
    col_resize,
    row_resize,
    n_resize,
    e_resize,
    s_resize,
    w_resize,
    ne_resize,
    nw_resize,
    se_resize,
    sw_resize,
    ew_resize,
    ns_resize,
    nesw_resize,
    nwse_resize,
    zoom_in,
    zoom_out,
};

pub const Value = union(enum) { keyword: Keyword, initial, inherit, invalid };
pub const Error = error{UnsupportedCursor};

pub fn parse(raw: []const u8) Error!Value {
    const value = std.mem.trim(u8, raw, " \t\r\n\x0c");
    // A pair of CSS delim tokens enclosing an identifier is not a cursor
    // value. It cannot request a resource. Discard it instead of replacing
    // an earlier winning declaration with the inherited/default cursor.
    if (value.len >= 3 and value[0] == '<' and value[value.len - 1] == '>') {
        for (value[1 .. value.len - 1]) |byte| {
            if (!std.ascii.isAlphanumeric(byte) and byte != '_' and byte != '-') return error.UnsupportedCursor;
        }
        return .invalid;
    }
    if (std.ascii.eqlIgnoreCase(value, "inherit") or std.ascii.eqlIgnoreCase(value, "unset") or std.ascii.eqlIgnoreCase(value, "revert")) return .inherit;
    if (std.ascii.eqlIgnoreCase(value, "initial")) return .initial;
    for (std.enums.values(Keyword)) |member| {
        if (sameKeyword(value, @tagName(member))) return .{ .keyword = member };
    }
    // No URL, image-set, vendor alias, unresolved var(), or revert-layer
    // without a matching computed/cascade implementation.
    return error.UnsupportedCursor;
}

fn sameKeyword(input: []const u8, name: []const u8) bool {
    if (input.len != name.len) return false;
    for (input, name) |a, b| {
        if (std.ascii.toLower(a) != (if (b == '_') @as(u8, '-') else b)) return false;
    }
    return true;
}

test "static cursor grammar has typed values and conservative refusal" {
    try std.testing.expectEqual(Value{ .keyword = .zoom_in }, try parse(" ZoOm-In\n"));
    try std.testing.expectEqual(Value{ .keyword = .nesw_resize }, try parse("nesw-resize"));
    try std.testing.expectEqual(Value.invalid, try parse("<value>"));
    try std.testing.expectEqual(Value.inherit, try parse("unset"));
    try std.testing.expectEqual(Value.initial, try parse("initial"));
    try std.testing.expectError(error.UnsupportedCursor, parse("url(https://example.test/cursor), auto"));
    try std.testing.expectError(error.UnsupportedCursor, parse("revert-layer"));
}
