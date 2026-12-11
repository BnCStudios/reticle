//! Discharge a bounded HTML link metadata pair only in a certified fixed
//! snapshot that cannot invoke navigation. Never alters the source DOM or
//! the attribute selectors seen by the real cascade.
const std = @import("std");

pub const Policy = struct {
    profile_inert: bool,
    target: bool = false,
    rel: bool = false,

    pub fn note(self: *Policy, name: []const u8, value: []const u8) bool {
        if (!self.profile_inert) return false;
        if (std.ascii.eqlIgnoreCase(name, "target")) {
            if (self.target or !std.ascii.eqlIgnoreCase(value, "_blank")) return false;
            self.target = true;
            return true;
        }
        if (!std.ascii.eqlIgnoreCase(name, "rel") or self.rel) return false;
        var external = false;
        var noopener = false;
        var words = std.mem.tokenizeAny(u8, value, " \t\r\n\x0c");
        while (words.next()) |word| {
            if (std.ascii.eqlIgnoreCase(word, "external") and !external) external = true else if (std.ascii.eqlIgnoreCase(word, "noopener") and !noopener) noopener = true else return false;
        }
        self.rel = external and noopener;
        return self.rel;
    }

    pub fn finish(self: Policy, href: []const u8) bool {
        // Absence is the existing path, not an additional navigation mode.
        if (!self.target and !self.rel) return true;
        if (!self.profile_inert or !self.target or !self.rel) return false;
        const url = std.Uri.parse(href) catch return false;
        // Only the observed HTTPS case. This is not URL authorization or a
        // general representation of target/rel when navigation is enabled.
        return std.ascii.eqlIgnoreCase(url.scheme, "https") and url.host != null and
            url.user == null and url.password == null and url.fragment == null;
    }
};

test "only the complete unique external noopener HTTPS pair is inert" {
    var no: Policy = .{ .profile_inert = false };
    try std.testing.expect(!no.note("target", "_blank"));
    try std.testing.expect(!no.note("rel", "external noopener"));
    var p: Policy = .{ .profile_inert = true };
    try std.testing.expect(p.finish("/old"));
    try std.testing.expect(p.note("TARGET", "_BLANK"));
    try std.testing.expect(!p.finish("https://example.test/page"));
    try std.testing.expect(!p.note("target", "_blank"));
    try std.testing.expect(p.note("rel", "\tNoOpEnEr  ExTeRnAl\r\n"));
    try std.testing.expect(!p.note("rel", "external noopener"));
    try std.testing.expect(p.finish("https://example.test/page?q=1"));
    for ([_][]const u8{ "http://example.test/", "/old", "javascript:0", "https://u@host/", "https://host/#id" }) |url|
        try std.testing.expect(!p.finish(url));
}

test "unknown, opener, download-related attributes and incomplete rel are held" {
    for ([_][]const u8{ "noopener", "external external noopener", "noopener external opener", "noopener external noreferrer" }) |rel| {
        var p: Policy = .{ .profile_inert = true };
        try std.testing.expect(!p.note("rel", rel));
        try std.testing.expect(!p.note("download", ""));
        try std.testing.expect(!p.note("target", "_self"));
        try std.testing.expect(!p.note("target", " _blank"));
    }
}
