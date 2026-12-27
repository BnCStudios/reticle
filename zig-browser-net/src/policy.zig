const std = @import("std");

pub const Policy = enum {
    /// Fail-closed default: only loopback destinations (127.0.0.0/8, ::1) are allowed.
    loopback_only,
    /// Explicit opt-in for public internet fetches: blocks loopback, RFC1918,
    /// link-local/metadata (169.254.0.0/16), CGNAT, ULA (fc00::/7), multicast, and reserved IPs.
    public_web,
    /// Whatever is not this machine. For what a page of the local network asks for.
    not_loopback,
    /// Everything. For an address that a person named, and for what a page of this machine asks for.
    any,
};

/// How near a server is. A page may reach what is no nearer than its own server is, so that a page of
/// the public web cannot act on the home network or this machine with the user's rights.
pub const AddressSpace = enum(u2) {
    public,
    local,
    loopback,

    pub fn of(addr: std.Io.net.IpAddress) AddressSpace {
        switch (addr) {
            .ip4 => |v4| return ofIpv4(v4.bytes),
            .ip6 => |v6| {
                var nearest: AddressSpace = .public;
                for (carriedIpv4(v6.bytes)) |inner| {
                    const space = ofIpv4(inner orelse continue);
                    if (space.farther(nearest) == nearest) nearest = space;
                }
                if (nearest != .public) return nearest;
                return if (isBlockedPublicIpv6(v6.bytes)) .local else .public;
            },
        }
    }

    /// Connecting to 0.0.0.0 reaches this machine too.
    fn ofIpv4(octets: [4]u8) AddressSpace {
        if (isLoopbackIpv4(octets) or octets[0] == 0) return .loopback;
        return if (isBlockedPublicIpv4(octets)) .local else .public;
    }

    /// What a page whose own server is here may reach.
    pub fn reach(self: AddressSpace) Policy {
        return switch (self) {
            .public => .public_web,
            .local => .not_loopback,
            .loopback => .any,
        };
    }

    /// The one that allows less.
    pub fn farther(self: AddressSpace, other: AddressSpace) AddressSpace {
        return @fromBackingInt(@intCast(@min(@backingInt(self), @backingInt(other))));
    }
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

/// The IPv4 addresses that a gateway or tunnel would reach over an IPv6 one.
fn carriedIpv4(bytes: [16]u8) [2]?[4]u8 {
    const eql = std.mem.eql;
    const zero = std.mem.allEqual(u8, bytes[0..8], 0);
    const last: [4]u8 = bytes[12..16].*;
    // ::/96, which has ::, ::1 and the old IPv4-compatible addresses
    if (zero and eql(u8, bytes[8..12], &.{ 0, 0, 0, 0 })) return .{ last, null };
    // ::ffff:a.b.c.d (IPv4-mapped) and ::ffff:0:a.b.c.d (translated)
    if (zero and eql(u8, bytes[8..12], &.{ 0, 0, 0xff, 0xff })) return .{ last, null };
    if (zero and eql(u8, bytes[8..12], &.{ 0xff, 0xff, 0, 0 })) return .{ last, null };
    // 64:ff9b::/96 (NAT64)
    if (eql(u8, bytes[0..4], &.{ 0, 0x64, 0xff, 0x9b }) and std.mem.allEqual(u8, bytes[4..12], 0)) return .{ last, null };
    // 2002::/16 (6to4)
    if (bytes[0] == 0x20 and bytes[1] == 0x02) return .{ bytes[2..6].*, null };
    // 2001::/32 (Teredo): the server, and the client with inverted bits
    if (eql(u8, bytes[0..4], &.{ 0x20, 0x01, 0, 0 })) return .{ bytes[4..8].*, .{ ~last[0], ~last[1], ~last[2], ~last[3] } };
    return .{ null, null };
}

/// Also refuses an IPv4 address that must not be reached when a gateway or
/// tunnel would carry it inside an IPv6 one.
pub fn isBlockedPublicIpv6(bytes: [16]u8) bool {
    const carried = carriedIpv4(bytes);
    for (carried) |inner| if (isBlockedPublicIpv4(inner orelse continue)) return true;
    if (carried[0] != null) return false;
    // 64:ff9b:1::/48 (NAT64 inside a network): the IPv4 address has no fixed place
    if (std.mem.eql(u8, bytes[0..6], &.{ 0, 0x64, 0xff, 0x9b, 0, 1 })) return true;

    // fc00::/7 (Unique Local Addresses)
    if ((bytes[0] & 0xfe) == 0xfc) return true;
    // fe80::/10 (link-local) and fec0::/10 (site-local)
    if (bytes[0] == 0xfe and bytes[1] >= 0x80) return true;
    // ff00::/8 (Multicast)
    return bytes[0] == 0xff;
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
        .not_loopback => if (AddressSpace.of(addr) == .loopback) return error.PrivateIpBlocked,
        .any => {},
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

test "a server is as near as its address, however that is written" {
    const cases = [_]struct { [16]u8, AddressSpace }{
        .{ @as([15]u8, @splat(0)) ++ [_]u8{1}, .loopback },
        .{ @splat(0), .loopback },
        .{ (@as([10]u8, @splat(0)) ++ [_]u8{ 0xff, 0xff, 127, 0, 0, 9 }), .loopback },
        .{ (@as([10]u8, @splat(0)) ++ [_]u8{ 0xff, 0xff, 192, 168, 0, 9 }), .local },
        .{ [_]u8{ 0xfd, 1 } ++ @as([14]u8, @splat(0)), .local },
        .{ [_]u8{ 0x26, 6 } ++ @as([14]u8, @splat(0)), .public },
    };
    for (cases) |case| try std.testing.expectEqual(case[1], AddressSpace.of(.{ .ip6 = .{ .bytes = case[0], .port = 1 } }));
    for ([_]struct { [4]u8, AddressSpace }{
        .{ .{ 127, 9, 9, 9 }, .loopback },
        .{ .{ 0, 0, 0, 0 }, .loopback },
        .{ .{ 10, 0, 0, 1 }, .local },
        .{ .{ 169, 254, 169, 254 }, .local },
        .{ .{ 1, 1, 1, 1 }, .public },
    }) |case| {
        const addr: std.Io.net.IpAddress = .{ .ip4 = .{ .bytes = case[0], .port = 1 } };
        try std.testing.expectEqual(case[1], AddressSpace.of(addr));
        // What is as far as the page or farther can be reached, and nothing nearer.
        for (std.enums.values(AddressSpace)) |page| {
            const is_refused = std.meta.isError(checkAddress(page.reach(), addr));
            try std.testing.expectEqual(@backingInt(case[1]) > @backingInt(page), is_refused);
        }
    }
    try std.testing.expectEqual(.local, AddressSpace.loopback.farther(.local));
}

test "an IPv4 address inside an IPv6 one is judged as itself" {
    const Place = struct { address: [16]u8, at: usize, inverted: bool = false };
    const zero: [16]u8 = @splat(0);
    var mapped = zero;
    mapped[10..12].* = .{ 0xff, 0xff };
    var translated = zero;
    translated[8..10].* = .{ 0xff, 0xff };
    var nat64 = zero;
    nat64[0..4].* = .{ 0, 0x64, 0xff, 0x9b };
    var six_to_four = zero;
    six_to_four[0..2].* = .{ 0x20, 0x02 };
    // Its other IPv4 address is a public one.
    var teredo_server = zero;
    teredo_server[0..4].* = .{ 0x20, 0x01, 0, 0 };
    teredo_server[12..16].* = .{ ~@as(u8, 8), ~@as(u8, 8), ~@as(u8, 8), ~@as(u8, 8) };
    var teredo_client = teredo_server;
    teredo_client[4..8].* = .{ 8, 8, 8, 8 };

    for ([_]Place{
        .{ .address = zero, .at = 12 },
        .{ .address = mapped, .at = 12 },
        .{ .address = translated, .at = 12 },
        .{ .address = nat64, .at = 12 },
        .{ .address = six_to_four, .at = 2 },
        .{ .address = teredo_server, .at = 4 },
        .{ .address = teredo_client, .at = 12, .inverted = true },
    }) |place| {
        for ([_][4]u8{ .{ 127, 0, 0, 1 }, .{ 10, 0, 0, 1 }, .{ 169, 254, 169, 254 }, .{ 1, 1, 1, 1 } }) |v4| {
            var address = place.address;
            for (address[place.at..][0..4], v4) |*byte, given| byte.* = if (place.inverted) ~given else given;
            try std.testing.expectEqual(isBlockedPublicIpv4(v4), isBlockedPublicIpv6(address));
            try std.testing.expectEqual(AddressSpace.ofIpv4(v4), AddressSpace.of(.{ .ip6 = .{ .bytes = address, .port = 1 } }));
        }
    }

    var local_nat64 = nat64;
    local_nat64[4..6].* = .{ 0, 1 };
    local_nat64[12..16].* = .{ 1, 1, 1, 1 };
    try std.testing.expect(isBlockedPublicIpv6(local_nat64));
    var site_local = zero;
    site_local[0..2].* = .{ 0xfe, 0xc0 };
    try std.testing.expect(isBlockedPublicIpv6(site_local));
}
