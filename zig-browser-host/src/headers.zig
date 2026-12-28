//! What the requests of a page say.

const std = @import("std");
const net = @import("net");
const storage = @import("storage");
const engine = @import("engine");

const Url = net.url.Url;
const Header = @import("fetch").Header;

pub const document_accept = "text/html,application/xhtml+xml,application/xml;q=0.9,image/png,image/jpeg,*/*;q=0.8";

pub fn acceptOf(kind: engine.loads.Kind) []const u8 {
    return switch (kind) {
        .style => "text/css,*/*;q=0.1",
        .image => "image/png,image/jpeg,image/svg+xml,image/*,*/*;q=0.8",
        .frame => document_accept,
        .script, .font, .request, .other => "*/*",
    };
}

pub const ReferrerPolicy = enum {
    no_referrer,
    no_referrer_when_downgrade,
    origin,
    origin_when_cross_origin,
    same_origin,
    strict_origin,
    strict_origin_when_cross_origin,
    unsafe_url,

    /// The last one of the header that is known.
    pub fn parse(value: ?[]const u8) ReferrerPolicy {
        var found: ReferrerPolicy = .strict_origin_when_cross_origin;
        var it = std.mem.splitScalar(u8, value orelse "", ',');
        while (it.next()) |raw| {
            const text = std.mem.trim(u8, raw, " \t");
            inline for (comptime std.enums.values(ReferrerPolicy)) |policy| {
                const name = comptime name: {
                    var buf = @tagName(policy).*;
                    std.mem.replaceScalar(u8, &buf, '_', '-');
                    break :name buf;
                };
                if (std.ascii.eqlIgnoreCase(&name, text)) found = policy;
            }
        }
        return found;
    }

    /// The `Referer` of a request from the page at `from`, or null. It points into `buf`.
    pub fn referer(self: ReferrerPolicy, from: []const u8, to: []const u8, buf: *[net.url.max_url_bytes]u8) ?[]const u8 {
        const page = Url.parse(from) catch return null;
        const target = Url.parse(to) catch return null;
        const is_own = page.sameOrigin(&target);
        const is_downgrade = page.scheme == .https and target.scheme == .http;
        const what: enum { nothing, origin, whole } = switch (self) {
            .no_referrer => .nothing,
            .no_referrer_when_downgrade => if (is_downgrade) .nothing else .whole,
            .origin => .origin,
            .origin_when_cross_origin => if (is_own) .whole else .origin,
            .same_origin => if (is_own) .whole else .nothing,
            .strict_origin => if (is_downgrade) .nothing else .origin,
            .strict_origin_when_cross_origin => if (is_own) .whole else if (is_downgrade) .nothing else .origin,
            .unsafe_url => .whole,
        };
        if (what == .nothing) return null;
        if (what == .whole) if (page.formatHref(buf)) |href| {
            if (href.len <= 4096) return href;
        } else |_| {};
        const origin = page.formatOrigin(buf) catch return null;
        if (origin.len == buf.len) return null;
        buf[origin.len] = '/';
        return buf[0 .. origin.len + 1];
    }
};

/// Whether the servers of both addresses belong together.
pub fn isSameSite(arena: std.mem.Allocator, a: []const u8, b: []const u8) !bool {
    const one = originOf(arena, a) catch |err| return if (err == error.OutOfMemory) err else false;
    const other = originOf(arena, b) catch |err| return if (err == error.OutOfMemory) err else false;
    return one.isSameSite(&other);
}

pub fn originOf(arena: std.mem.Allocator, url: []const u8) !storage.Origin {
    return storage.Origin.fromUrl(arena, url);
}

test "a referrer tells no more than its policy allows" {
    const cases = [_]struct { ?[]const u8, []const u8, []const u8, ?[]const u8 }{
        .{ null, "https://a.b/c?d", "https://a.b/e", "https://a.b/c?d" },
        .{ null, "https://a.b/c?d", "https://e.f/", "https://a.b/" },
        .{ null, "https://a.b/c?d", "http://a.b/", null },
        .{ "no-referrer", "https://a.b/c", "https://a.b/", null },
        .{ "unsafe-url, unknown", "https://a.b/c", "http://e.f/", "https://a.b/c" },
        .{ "Same-Origin", "https://a.b/c", "https://e.f/", null },
        .{ "origin", "https://a.b/c", "http://a.b/", "https://a.b/" },
        .{ "strict-origin", "https://a.b/c", "http://a.b/", null },
        .{ "origin-when-cross-origin", "https://a.b/c", "http://a.b/", "https://a.b/" },
        .{ "no-referrer-when-downgrade", "https://a.b/c", "https://e.f/", "https://a.b/c" },
        .{ null, "file:///a", "https://e.f/", null },
    };
    for (cases) |case| {
        errdefer std.debug.print("{?s}: {s} to {s}\n", .{ case[0], case[1], case[2] });
        var buf: [net.url.max_url_bytes]u8 = undefined;
        const found = ReferrerPolicy.parse(case[0]).referer(case[1], case[2], &buf);
        try std.testing.expectEqual(case[3] == null, found == null);
        if (case[3]) |expected| try std.testing.expectEqualStrings(expected, found.?);
    }
}
