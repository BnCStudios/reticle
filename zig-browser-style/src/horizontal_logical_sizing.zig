//! Render-side flow-relative sizes for a proved horizontal-tb context.
//! Do not use this mapping for specified CSSOM, feature queries, or a
//! future vertical layout profile. RTL does not exchange dimensions.
const std = @import("std");

const pair = [_]struct { logical: []const u8, physical: []const u8 }{
    .{ .logical = "inline-size", .physical = "width" },
    .{ .logical = "block-size", .physical = "height" },
    .{ .logical = "min-inline-size", .physical = "min-width" },
    .{ .logical = "min-block-size", .physical = "min-height" },
    .{ .logical = "max-inline-size", .physical = "max-width" },
    .{ .logical = "max-block-size", .physical = "max-height" },
};

/// Every admitted CSS source in this renderer must preserve the one
/// supported writing-mode. A declared vertical/sideways or deferred mode
/// is not ignored or guessed horizontal, even if the value looks neutral.
pub fn preservesMode(mode: []const u8) bool {
    for ([_][]const u8{ "horizontal-tb", "initial", "inherit", "unset" }) |known|
        if (std.ascii.eqlIgnoreCase(mode, known)) return true;
    return false;
}

pub fn physicalProperty(name: []const u8) []const u8 {
    for (pair) |alias| if (std.ascii.eqlIgnoreCase(name, alias.logical)) return alias.physical;
    return name;
}

test "only declaration names and proven horizontal mode enter the used size aliases" {
    try std.testing.expectEqualStrings("width", physicalProperty("InLiNe-SiZe"));
    try std.testing.expectEqualStrings("height", physicalProperty("block-size"));
    try std.testing.expectEqualStrings("min-width", physicalProperty("min-inline-size"));
    try std.testing.expectEqualStrings("max-height", physicalProperty("max-block-size"));
    try std.testing.expectEqualStrings("--inline-size", physicalProperty("--inline-size"));
    try std.testing.expectEqualStrings("overflow-inline", physicalProperty("overflow-inline"));
    try std.testing.expect(preservesMode("Horizontal-TB"));
    try std.testing.expect(preservesMode("inherit"));
    try std.testing.expect(!preservesMode("vertical-rl"));
    try std.testing.expect(!preservesMode("sideways-lr"));
    try std.testing.expect(!preservesMode("var(--direction)"));
}
