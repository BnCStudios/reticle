//! HTML source hints sit below author style. They never edit the DOM or
//! selector tree, and this scope does not implement content visibility.
const std = @import("std");
const cascade = @import("cascade");

pub const Source = enum {
    absent,
    ordinary,
    until_found,
    unproved,

    pub fn firstAttribute(attrs: []const cascade.Attribute) Source {
        for (attrs) |attr| {
            if (!std.ascii.eqlIgnoreCase(attr.name, "hidden")) continue;
            if (std.ascii.eqlIgnoreCase(attr.value, "until-found")) return .until_found;
            // The HTML tokenizer may already have decoded an entity. Do
            // not decode a second time, nor guess from an escaped raw value
            // that the less strict source projection could not establish.
            if (std.mem.indexOfAny(u8, attr.value, "&\r\x00") != null) return .unproved;
            return .ordinary;
        }
        return .absent;
    }
};

/// Only a concrete cascade winner in the native ordinary block path can
/// remove this presentational hint. Unsupported wide directives and
/// layer rollback belong to the display cascade, not the HTML owner.
/// A null *authored* display is not the same as no author declaration.
pub fn apply(computed: *cascade.Computed) !void {
    if (!computed.display_authored) {
        computed.style.display = .none;
        return;
    }
    switch (computed.style.display orelse return error.UnprovedHtmlHiddenDisplay) {
        .none, .block => {},
        else => return error.UnprovedHtmlHiddenDisplay,
    }
}

test "first hidden value wins; empty and invalid keywords are Hidden, not Until Found" {
    const expect = std.testing.expectEqual;
    try expect(Source.absent, Source.firstAttribute(&.{}));
    try expect(Source.ordinary, Source.firstAttribute(&.{.{ .name = "hidden", .value = "" }}));
    try expect(Source.ordinary, Source.firstAttribute(&.{.{ .name = "HIDDEN", .value = "false" }}));
    try expect(Source.ordinary, Source.firstAttribute(&.{.{ .name = "hidden", .value = " until-found " }}));
    try expect(Source.until_found, Source.firstAttribute(&.{.{ .name = "hidden", .value = "Until-Found" }}));
    try expect(Source.unproved, Source.firstAttribute(&.{.{ .name = "hidden", .value = "until&#45;found" }}));
    try expect(Source.ordinary, Source.firstAttribute(&.{
        .{ .name = "hidden", .value = "hidden" },
        .{ .name = "HIDDEN", .value = "until-found" },
    }));
}

test "only an admitted computed display can outrank the ordinary HTML hint" {
    var no_author: cascade.Computed = .{};
    try apply(&no_author);
    try std.testing.expectEqual(@as(?cascade.Display, .none), no_author.style.display);
    try std.testing.expect(!no_author.display_authored);
    var visible: cascade.Computed = .{ .style = .{ .display = .block }, .display_authored = true };
    try apply(&visible);
    try std.testing.expectEqual(@as(?cascade.Display, .block), visible.style.display);
    var explicitly_hidden: cascade.Computed = .{ .style = .{ .display = .none }, .display_authored = true };
    try apply(&explicitly_hidden);
    try std.testing.expectEqual(@as(?cascade.Display, .none), explicitly_hidden.style.display);
    var invalid: cascade.Computed = .{ .display_authored = true };
    try std.testing.expectError(error.UnprovedHtmlHiddenDisplay, apply(&invalid));
    var contents: cascade.Computed = .{ .style = .{ .display = .contents }, .display_authored = true };
    try std.testing.expectError(error.UnprovedHtmlHiddenDisplay, apply(&contents));
}
