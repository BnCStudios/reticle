//! What a document may not do because its frame has a `sandbox` attribute, a frame around it has one, or
//! its own policy says so: HTML, "active sandboxing flag set". It is fixed when the document begins.

const std = @import("std");

/// What an attribute can allow.
pub const words = [_][]const u8{ "allow-same-origin", "allow-scripts", "allow-forms", "allow-top-navigation", "allow-modals", "allow-popups", "allow-downloads", "allow-popups-to-escape-sandbox" };
const allowed = [words.len][]const u8{ "origin", "scripts", "forms", "top_navigation", "modals", "popups", "downloads", "escaping_popups" };

/// Each field is something that is forbidden.
pub const Sandbox = packed struct(u9) {
    /// To be of the origin that its address says. It gets one that no other document has.
    origin: bool = false,
    scripts: bool = false,
    forms: bool = false,
    /// To send other windows than its own and those in it to another address.
    navigation: bool = false,
    top_navigation: bool = false,
    modals: bool = false,
    popups: bool = false,
    downloads: bool = false,
    /// That the windows it opens are without a sandbox.
    escaping_popups: bool = false,

    const all: Sandbox = .{ .origin = true, .scripts = true, .forms = true, .navigation = true, .top_navigation = true, .modals = true, .popups = true, .downloads = true, .escaping_popups = true };

    /// The value of the attribute or of the directive.
    pub fn parse(text: []const u8) Sandbox {
        var left = all;
        var given = std.mem.tokenizeAny(u8, text, " \t\r\n\x0c");
        while (given.next()) |word| {
            inline for (words, allowed) |known, field| if (std.ascii.eqlIgnoreCase(word, known)) {
                @field(left, field) = false;
            };
        }
        return left;
    }

    /// What the `sandbox` directives of a `Content-Security-Policy` header forbid together.
    pub fn ofHeader(header: []const u8) Sandbox {
        var found: Sandbox = .{};
        var policies = std.mem.splitScalar(u8, header, ',');
        while (policies.next()) |policy| {
            var directives = std.mem.splitScalar(u8, policy, ';');
            while (directives.next()) |text| {
                const directive = std.mem.trim(u8, text, " \t\r\n\x0c");
                const end = std.mem.indexOfAny(u8, directive, " \t\r\n\x0c") orelse directive.len;
                if (!std.ascii.eqlIgnoreCase(directive[0..end], "sandbox")) continue;
                found = found.with(parse(directive[end..]));
                // A second one in the same policy counts for nothing.
                break;
            }
        }
        return found;
    }

    pub fn with(self: Sandbox, other: Sandbox) Sandbox {
        return @bitCast(@as(u9, @bitCast(self)) | @as(u9, @bitCast(other)));
    }
};

test "a sandbox forbids all that it does not allow" {
    try std.testing.expectEqual(Sandbox.all, Sandbox.parse(""));
    const some = Sandbox.parse(" Allow-Scripts\tallow-same-origin unknown");
    try std.testing.expect(!some.scripts and !some.origin and some.forms and some.navigation and some.top_navigation);
    try std.testing.expectEqual(Sandbox{}, Sandbox.ofHeader("default-src 'none'; not-sandbox"));
    const both = Sandbox.ofHeader("sandbox allow-scripts allow-forms; sandbox, img-src *;SANDBOX allow-scripts");
    try std.testing.expect(!both.scripts and both.forms and both.origin);
}
