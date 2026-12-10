//! Audited declarations whose exact legacy spelling is not registered by
//! the pinned stock Chromium desktop comparator. This is a conservative
//! allowlist, not a vendor-prefix stripping, aliasing, or support policy.
const std = @import("std");

pub const Kind = enum {
    legacy_scroll_physics,
    legacy_gecko_appearance,
    legacy_gecko_selection,
};

const Declaration = struct {
    name: []const u8,
    audited_value: []const u8,
    kind: Kind,
};

const audited = [_]Declaration{
    .{ .name = "-webkit-overflow-scrolling", .audited_value = "touch", .kind = .legacy_scroll_physics },
    .{ .name = "-moz-appearance", .audited_value = "none", .kind = .legacy_gecko_appearance },
    .{ .name = "-moz-user-select", .audited_value = "none", .kind = .legacy_gecko_selection },
};

/// Takes a parsed, trimmed declaration name and literal value. Do not
/// rewrite references, escapes, comments, priority, or other grammar.
pub fn classify(name: []const u8, value: []const u8) ?Kind {
    for (audited) |entry| {
        if (std.ascii.eqlIgnoreCase(name, entry.name) and std.ascii.eqlIgnoreCase(value, entry.audited_value))
            return entry.kind;
    }
    return null;
}

/// Cheap negative filter only. Exact projection still requires classify().
pub fn mayContain(sheet: []const u8, kind: Kind) bool {
    for (audited) |entry| {
        if (entry.kind == kind and std.ascii.findIgnoreCase(sheet, entry.name) != null) return true;
    }
    return false;
}

test "known stock rejected declarations do not buy overflow or appearance support" {
    try std.testing.expectEqual(@as(?Kind, .legacy_scroll_physics), classify("-WEBKIT-OVERFLOW-SCROLLING", "TOUCH"));
    try std.testing.expectEqual(@as(?Kind, .legacy_gecko_appearance), classify("-moz-appearance", "none"));
    for ([_][]const u8{ "overflow", "overflow-x", "overscroll-behavior", "scroll-behavior", "touch-action", "-webkit-appearance", "--webkit-overflow-scrolling" }) |name|
        try std.testing.expect(classify(name, "touch") == null);
    for ([_][]const u8{ "auto", "var(--mode)", "touch !important", "touch/**/", "touch auto", "to\\75ch" }) |value|
        try std.testing.expect(classify("-webkit-overflow-scrolling", value) == null);
    try std.testing.expectEqual(@as(?Kind, .legacy_gecko_selection), classify("-Moz-User-Select", "NONE"));
    try std.testing.expect(classify("user-select", "none") == null);
    try std.testing.expect(classify("-webkit-user-select", "none") == null);
    for ([_][]const u8{ "auto", "var(--mode)", "none !important", "none/**/" }) |value|
        try std.testing.expect(classify("-moz-user-select", value) == null);
    try std.testing.expect(mayContain("p{-WebKit-Overflow-Scrolling:touch}", .legacy_scroll_physics));
    try std.testing.expect(!mayContain("p{overflow-x:auto}", .legacy_scroll_physics));
}
