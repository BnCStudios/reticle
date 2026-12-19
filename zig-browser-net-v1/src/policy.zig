const std = @import("std");

pub const Policy = enum {
    /// Fail-closed default: only loopback destinations (127.0.0.0/8, ::1) are allowed.
    loopback_only,
    /// Explicit opt-in for public internet fetches: blocks loopback, RFC1918,
    /// link-local/metadata (169.254.0.0/16), CGNAT, ULA (fc00::/7), multicast, and reserved IPs.
    public_web,
};

pub const PolicyError = error{
    NonLoopbackBlocked,
    PrivateIpBlocked,
};

pub fn isLoopbackIpv4(octets: [4]u8) bool {
    return octets[0] == 127;
}

pub fn isBlockedPublicIpv4(octets: [4]u8) bool {
    const a = octets[0];
    const b = octets[1];
    // 0.0.0.0/8 (this network)
    if (a == 0) return true;
    // 10.0.0.0/8 (RFC 1918)
    if (a == 10) return true;
    // 100.64.0.0/10 (RFC 6598 CGNAT)
    if (a == 100 and (b >= 64 and b <= 127)) return true;
    // 127.0.0.0/8 (loopback)
    if (a == 127) return true;
    // 169.254.0.0/16 (link-local & cloud metadata 169.254.169.254)
    if (a == 169 and b == 254) return true;
    // 172.16.0.0/12 (RFC 1918)
    if (a == 172 and (b >= 16 and b <= 31)) return true;
    // 192.0.0.0/24 (IETF protocol assignments)
    if (a == 192 and b == 0 and octets[2] == 0) return true;
    // 192.168.0.0/16 (RFC 1918)
    if (a == 192 and b == 168) return true;
    // 198.18.0.0/15 (benchmarking)
    if (a == 198 and (b == 18 or b == 19)) return true;
    // 224.0.0.0/4 (multicast) and 240.0.0.0/4 (reserved / broadcast)
    if (a >= 224) return true;
    return false;
}

pub fn isLoopbackIpv6(bytes: [16]u8) bool {
    for (bytes[0..15]) |x| {
        if (x != 0) return false;
    }
    return bytes[15] == 1;
}

pub fn isBlockedPublicIpv6(bytes: [16]u8) bool {
    // :: (unspecified) and ::1 (loopback)
    var all_zero_prefix = true;
    for (bytes[0..15]) |x| {
        if (x != 0) {
            all_zero_prefix = false;
            break;
        }
    }
    if (all_zero_prefix and (bytes[15] == 0 or bytes[15] == 1)) return true;

    // IPv4-mapped IPv6 ::ffff:a.b.c.d
    var is_v4_mapped = true;
    for (bytes[0..10]) |x| {
        if (x != 0) {
            is_v4_mapped = false;
            break;
        }
    }
    if (is_v4_mapped and bytes[10] == 0xff and bytes[11] == 0xff) {
        return isBlockedPublicIpv4(.{ bytes[12], bytes[13], bytes[14], bytes[15] });
    }

    // fc00::/7 (Unique Local Addresses)
    if ((bytes[0] & 0xfe) == 0xfc) return true;
    // fe80::/10 (Link-local)
    if (bytes[0] == 0xfe and (bytes[1] & 0xc0) == 0x80) return true;
    // ff00::/8 (Multicast)
    if (bytes[0] == 0xff) return true;

    return false;
}

pub fn checkAddress(policy: Policy, addr: std.Io.net.IpAddress) PolicyError!void {
    switch (policy) {
        .loopback_only => switch (addr) {
            .ip4 => |v4| if (!isLoopbackIpv4(v4.bytes)) return error.NonLoopbackBlocked,
            .ip6 => |v6| if (!isLoopbackIpv6(v6.bytes)) return error.NonLoopbackBlocked,
        },
        .public_web => switch (addr) {
            .ip4 => |v4| if (isBlockedPublicIpv4(v4.bytes)) return error.PrivateIpBlocked,
            .ip6 => |v6| if (isBlockedPublicIpv6(v6.bytes)) return error.PrivateIpBlocked,
        },
    }
}

test "policy loopback_only fails closed on non-loopback and allows loopback" {
    const lo4: std.Io.net.IpAddress = .{ .ip4 = std.Io.net.Ip4Address.loopback(80) };
    const lo6: std.Io.net.IpAddress = .{ .ip6 = std.Io.net.Ip6Address.loopback(80) };
    const pub4: std.Io.net.IpAddress = .{ .ip4 = .{ .bytes = .{ 93, 184, 216, 34 }, .port = 443 } };

    try checkAddress(.loopback_only, lo4);
    try checkAddress(.loopback_only, lo6);
    try std.testing.expectError(error.NonLoopbackBlocked, checkAddress(.loopback_only, pub4));
}

test "policy public_web blocks ssrf ranges and allows public ipv4 and ipv6" {
    const blocked_v4 = [_][4]u8{
        .{ 0, 0, 0, 0 },
        .{ 10, 0, 0, 1 },
        .{ 100, 64, 0, 1 },
        .{ 127, 0, 0, 1 },
        .{ 169, 254, 169, 254 },
        .{ 172, 16, 0, 1 },
        .{ 172, 31, 255, 254 },
        .{ 192, 168, 1, 1 },
        .{ 224, 0, 0, 1 },
        .{ 255, 255, 255, 255 },
    };
    for (blocked_v4) |oct| {
        const a: std.Io.net.IpAddress = .{ .ip4 = .{ .bytes = oct, .port = 80 } };
        try std.testing.expectError(error.PrivateIpBlocked, checkAddress(.public_web, a));
    }

    const allowed_v4 = [_][4]u8{
        .{ 1, 1, 1, 1 },
        .{ 8, 8, 8, 8 },
        .{ 93, 184, 216, 34 },
        .{ 172, 32, 0, 1 },
    };
    for (allowed_v4) |oct| {
        const a: std.Io.net.IpAddress = .{ .ip4 = .{ .bytes = oct, .port = 443 } };
        try checkAddress(.public_web, a);
    }

    // IPv6 blocked: ::1, fc00::1, fd12::1, fe80::1, ::ffff:169.254.169.254
    const lo6: std.Io.net.IpAddress = .{ .ip6 = std.Io.net.Ip6Address.loopback(443) };
    try std.testing.expectError(error.PrivateIpBlocked, checkAddress(.public_web, lo6));

    const ula6: std.Io.net.IpAddress = .{ .ip6 = .{ .bytes = .{ 0xfd, 0x12, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1 }, .port = 443 } };
    try std.testing.expectError(error.PrivateIpBlocked, checkAddress(.public_web, ula6));

    const ll6: std.Io.net.IpAddress = .{ .ip6 = .{ .bytes = .{ 0xfe, 0x80, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1 }, .port = 443 } };
    try std.testing.expectError(error.PrivateIpBlocked, checkAddress(.public_web, ll6));

    const mapped_meta: std.Io.net.IpAddress = .{ .ip6 = .{ .bytes = .{ 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0xff, 0xff, 169, 254, 169, 254 }, .port = 80 } };
    try std.testing.expectError(error.PrivateIpBlocked, checkAddress(.public_web, mapped_meta));

    // Public IPv6 (2606:2800:220:1::) allowed
    const pub6: std.Io.net.IpAddress = .{ .ip6 = .{ .bytes = .{ 0x26, 0x06, 0x28, 0x00, 0x02, 0x20, 0x00, 0x01, 0, 0, 0, 0, 0, 0, 0, 1 }, .port = 443 } };
    try checkAddress(.public_web, pub6);
}
