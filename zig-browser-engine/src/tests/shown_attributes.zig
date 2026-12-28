//! Properties of elements that show an attribute.

const std = @import("std");
const recorded_mod = @import("recorded.zig");

const testing = std.testing;

test "forms, buttons and tracks show their attributes as in Chrome" {
    var engine = try recorded_mod.open(.{}, recorded_mod.page);
    defer engine.deinit();
    try testing.expectEqual(0, try recorded_mod.replay(&engine, @embedFile("shown_attributes.txt"), 1));
}
