//! Who may talk to the server. Every page in every browser of this computer can send requests to it, so
//! it looks at the two headers that a page cannot choose, as Chrome does.

const std = @import("std");

/// Whether `Host` names an address or this computer. The name of a site that somebody else has pointed at
/// this address (DNS rebinding) does not.
pub fn isHostAllowed(host: []const u8) bool {
    if (std.mem.startsWith(u8, host, "[")) {
        const end = std.mem.indexOfScalar(u8, host, ']') orelse return false;
        if (!isPort(host[end + 1 ..])) return false;
        _ = std.Io.net.Ip6Address.parse(host[1..end], 0) catch return false;
        return true;
    }
    const colon = std.mem.indexOfScalar(u8, host, ':') orelse host.len;
    if (!isPort(host[colon..])) return false;
    const name = host[0..colon];
    if (std.ascii.eqlIgnoreCase(name, "localhost")) return true;
    _ = std.Io.net.Ip4Address.parse(name, 0) catch return false;
    return true;
}

fn isPort(text: []const u8) bool {
    if (text.len == 0) return true;
    if (text[0] != ':') return false;
    _ = std.fmt.parseInt(u16, text[1..], 10) catch return false;
    return true;
}

/// `origin` is there when a page sent the request. `allowed` has whole origins, or `*`.
pub fn isOriginAllowed(origin: ?[]const u8, allowed: []const []const u8) bool {
    const given = origin orelse return true;
    for (allowed) |one| if (std.mem.eql(u8, one, "*") or std.ascii.eqlIgnoreCase(one, given)) return true;
    return false;
}

test isHostAllowed {
    for ([_][]const u8{ "localhost", "LocalHost:9222", "127.0.0.1:9222", "192.168.1.2", "[::1]:9222", "[::1]" }) |host| try std.testing.expect(isHostAllowed(host));
    for ([_][]const u8{ "", "site.example", "site.example:9222", "localhost.site.example", "127.0.0.1.site.example", "localhost:x", "localhost:9222:1", "[::1", "[::1]x", "[site]", "127.0.0.1@site.example" }) |host| try std.testing.expect(!isHostAllowed(host));
}

test isOriginAllowed {
    try std.testing.expect(isOriginAllowed(null, &.{}));
    try std.testing.expect(!isOriginAllowed("null", &.{}));
    try std.testing.expect(!isOriginAllowed("http://localhost:9222", &.{}));
    try std.testing.expect(isOriginAllowed("https://tool.example", &.{"https://tool.example"}));
    try std.testing.expect(!isOriginAllowed("https://tool.example.org", &.{"https://tool.example"}));
    try std.testing.expect(isOriginAllowed("https://any.example", &.{"*"}));
}
