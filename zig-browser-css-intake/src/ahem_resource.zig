//! Opt-in static WPT font resource receipt. Ownership of the authored
//! stylesheet and font bytes is external to this module. A document link
//! can never select a local file path or initiate I/O here.
const std = @import("std");

pub const stylesheet_route = "/fonts/ahem.css";
pub const font_route = "/fonts/Ahem.ttf";
pub const family = "Ahem";
const stylesheet_pin = "5d8b9526d7be573871022125d5ec44f4893e4d851c26ab3fb6df44219422111c";
const font_pin = "b719ecb31c5b21fc573c03f6421c74ac63c271a5a3ff841e34f9705fb94b8448";

fn matches(bytes: []const u8, comptime pin: []const u8) bool {
    var hash: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(bytes, &hash, .{});
    return std.mem.eql(u8, &std.fmt.bytesToHex(hash, .lower), pin);
}

/// Binds the contents of the stock pinned @font-face descriptor to one
/// real font. It cannot open stylesheets, validate other @font-face rules,
/// resolve a redirect, or infer an alternate MIME or URL.
pub const Registration = struct {
    stylesheet: []const u8,
    font: []const u8,

    pub fn init(stylesheet: []const u8, font: []const u8) !Registration {
        if (stylesheet.len != 74 or !matches(stylesheet, stylesheet_pin)) return error.AhemStylesheetIdentityMismatch;
        if (font.len != 21768 or !matches(font, font_pin)) return error.AhemFontIdentityMismatch;
        return .{ .stylesheet = stylesheet, .font = font };
    }

    pub fn load(self: *const Registration, route: []const u8) ![]const u8 {
        if (std.mem.eql(u8, route, stylesheet_route)) return self.stylesheet;
        if (std.mem.eql(u8, route, font_route)) return self.font;
        return error.UnregisteredStaticResource;
    }
};

test "altered descriptors and unregistered URLs are never accepted" {
    try std.testing.expectError(error.AhemStylesheetIdentityMismatch, Registration.init("", ""));
    const r: Registration = .{ .stylesheet = "untouched bytes from host", .font = "fixture" };
    for ([_][]const u8{ "https://example.invalid/fonts/ahem.css", "/fonts/ahem.css?new", "../fonts/ahem.css", "/fonts/Ahem.ttf#fake" }) |route|
        try std.testing.expectError(error.UnregisteredStaticResource, r.load(route));
}
