//! Source-only language witness for the exact ordinary stock default font
//! profile and for one measured flex word. A missing HTML language is not an authored non-English choice.
//! This does not change State.english_default_latin or authorize any other
//! shaper. Keep the first explicit nearest lang, and reject XML provenance
//! anywhere on the admitted ordinary HTML ancestry.
const std = @import("std");

pub const Lane = struct {
    nearest: Language = .omitted,

    pub const Language = enum { omitted, english_default, explicit_other };
    pub const ReadError = error{OrdinaryStockLanguageUnproved};

    pub fn observeElement(self: *Lane, attributes: anytype) ReadError!void {
        var own: ?[]const u8 = null;
        for (attributes) |attr| {
            if (std.ascii.eqlIgnoreCase(attr.name, "xml:lang"))
                return error.OrdinaryStockLanguageUnproved;
            if (!std.ascii.eqlIgnoreCase(attr.name, "lang")) continue;
            if (own != null) return error.OrdinaryStockLanguageUnproved;
            own = attr.value;
        }
        // Walk closest first. An explicit empty or unsupported tag is
        // distinct from the complete absence of a declaration.
        if (self.nearest == .omitted) if (own) |lang| {
            self.nearest = if (std.ascii.eqlIgnoreCase(lang, "en") or std.ascii.eqlIgnoreCase(lang, "en-US"))
                .english_default
            else
                .explicit_other;
        };
    }

    pub fn allowed(self: Lane) bool {
        return self.nearest != .explicit_other;
    }
};

test "omission is distinct from explicit other, empty, duplicate, XML and whitespace language" {
    const Attr = struct { name: []const u8, value: []const u8 };
    var absent: Lane = .{};
    try absent.observeElement(&[_]Attr{.{ .name = "class", .value = "plain" }});
    try std.testing.expectEqual(Lane.Language.omitted, absent.nearest);
    try std.testing.expect(absent.allowed());

    var english: Lane = .{};
    try english.observeElement(&[_]Attr{.{ .name = "LANG", .value = "en-us" }});
    try english.observeElement(&[_]Attr{.{ .name = "lang", .value = "fr" }});
    try std.testing.expectEqual(Lane.Language.english_default, english.nearest);
    try std.testing.expect(english.allowed());
    try std.testing.expectError(error.OrdinaryStockLanguageUnproved, english.observeElement(&[_]Attr{
        .{ .name = "xml:lang", .value = "en" },
    }));
    try std.testing.expectError(error.OrdinaryStockLanguageUnproved, english.observeElement(&[_]Attr{
        .{ .name = "lang", .value = "en" },
        .{ .name = "LANG", .value = "fr" },
    }));
    for ([_][]const u8{ "", "fr", "en-GB", " en", "es" }) |from_source| {
        var other: Lane = .{};
        try other.observeElement(&[_]Attr{.{ .name = "lang", .value = from_source }});
        try other.observeElement(&[_]Attr{.{ .name = "lang", .value = "en" }});
        try std.testing.expect(!other.allowed());
    }
}
