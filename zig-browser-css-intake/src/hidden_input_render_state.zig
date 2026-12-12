//! Immutable ordinary HTML input state for the visual planner only.
//! Neither form ownership/values nor selector membership are rewritten.
const std = @import("std");
const source = @import("source_attributes.zig");

pub fn owns(raw: *const source.Attrs, ordinary_html_namespace: bool) bool {
    if (!ordinary_html_namespace or !raw.type_value_exact) return false;
    // An enumerated attribute is ASCII-insensitive, not whitespace
    // trimmed. Source opening already preserves the first attribute and
    // only exact decoded type values reach this inspection.
    return std.ascii.eqlIgnoreCase(raw.kind orelse return false, "hidden");
}

test "hidden input is an exact HTML type independently of other hidden hints" {
    for ([_][]const u8{ "hidden", "HiDdEn", "HIDDEN" }) |hidden| {
        try std.testing.expect(owns(&.{ .kind = hidden }, true));
        try std.testing.expect(!owns(&.{ .kind = hidden }, false));
        try std.testing.expect(!owns(&.{ .kind = hidden, .type_value_exact = false }, true));
    }
    for ([_][]const u8{ " hidden", "hidden ", "hidden\t", "", "text", "file", "hid&#100;en" }) |other| {
        try std.testing.expect(!owns(&.{ .kind = other, .hidden = true }, true));
    }
    try std.testing.expect(!owns(&.{ .hidden = true }, true));

    for ([_][]const u8{ "<input type='HiDdEn' TYPE=text>", "<input TYPE=hidden type=text>" }) |markup| {
        const opening = try source.opening(markup, markup[1..6], null);
        try std.testing.expect(owns(&opening.attrs, true));
    }
    for ([_][]const u8{ "<input type=text TYPE=hidden>", "<input type='' TYPE=hidden>", "<input type='hid&#100;en'>" }) |markup| {
        const opening = try source.opening(markup, markup[1..6], null);
        try std.testing.expect(!owns(&opening.attrs, true));
    }
}
