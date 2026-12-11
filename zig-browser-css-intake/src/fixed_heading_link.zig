const std = @import("std");

pub const Policy = struct {
    profile_inert: bool = false,
    saw_target: bool = false,
    blank_target: bool = false,
    saw_rel: bool = false,

    pub fn note(self: *Policy, name: []const u8, value: []const u8) bool {
        if (!self.profile_inert) return false;
        if (std.ascii.eqlIgnoreCase(name, "target")) {
            if (self.saw_target) return false;
            self.saw_target = true;
            if (value.len == 0 or std.ascii.eqlIgnoreCase(value, "_self")) return true;
            if (std.ascii.eqlIgnoreCase(value, "_blank")) {
                self.blank_target = true;
                return true;
            }
            return false;
        }
        if (std.ascii.eqlIgnoreCase(name, "rel")) {
            if (self.saw_rel) return false;
            self.saw_rel = true;
            return validRel(value);
        }
        return false;
    }

    pub fn finish(self: *const Policy, href: []const u8) bool {
        if (!self.profile_inert) return false;
        const trimmed = std.mem.trim(u8, href, " \t\r\n\x0c");
        if (trimmed.len == 0) return false;
        if (hasUnsafeScheme(trimmed)) return false;
        if (self.blank_target and !self.saw_rel) return false;
        return true;
    }
};

fn validRel(raw: []const u8) bool {
    var tokens = std.mem.tokenizeAny(u8, raw, " \t\r\n\x0c");
    var count: usize = 0;
    while (tokens.next()) |token| {
        count += 1;
        if (count > 8) return false;
        if (!std.ascii.eqlIgnoreCase(token, "noopener") and
            !std.ascii.eqlIgnoreCase(token, "noreferrer") and
            !std.ascii.eqlIgnoreCase(token, "nofollow") and
            !std.ascii.eqlIgnoreCase(token, "external"))
            return false;
    }
    return count > 0;
}

fn hasUnsafeScheme(href: []const u8) bool {
    const colon = std.mem.indexOfScalar(u8, href, ':') orelse return false;
    const scheme = href[0..colon];
    if (std.ascii.eqlIgnoreCase(scheme, "http") or std.ascii.eqlIgnoreCase(scheme, "https")) {
        return !(href.len > colon + 2 and href[colon + 1] == '/' and href[colon + 2] == '/');
    }
    return true;
}

test "fixed heading link policy accepts inert passive links and refuses active or unsafe metadata" {
    var ok: Policy = .{ .profile_inert = true };
    try std.testing.expect(ok.note("target", "_blank"));
    try std.testing.expect(ok.note("rel", "noopener noreferrer"));
    try std.testing.expect(ok.finish("https://example.com/docs"));

    var inert_false: Policy = .{ .profile_inert = false };
    try std.testing.expect(!inert_false.finish("/docs/installation/using-vite"));

    var dup_target: Policy = .{ .profile_inert = true };
    try std.testing.expect(dup_target.note("target", "_blank"));
    try std.testing.expect(!dup_target.note("target", "_self"));

    var missing_rel: Policy = .{ .profile_inert = true };
    try std.testing.expect(missing_rel.note("target", "_blank"));
    try std.testing.expect(!missing_rel.finish("https://example.com/docs"));

    var bad_scheme: Policy = .{ .profile_inert = true };
    try std.testing.expect(!bad_scheme.finish("javascript:alert(1)"));

    var bad_attr: Policy = .{ .profile_inert = true };
    try std.testing.expect(!bad_attr.note("onclick", "x()"));
}
