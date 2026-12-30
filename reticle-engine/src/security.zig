const std = @import("std");
const FetchHeader = @import("fetch/state.zig").FetchHeader;
const net_mod = @import("net");
const storage_mod = @import("storage");

pub const SsrfMode = enum {
    /// No SSRF host/scheme restriction (backwards-compatible default for local tests).
    disabled,
    /// Public web mode: blocks loopback, RFC1918, link-local/cloud metadata
    /// (169.254.0.0/16), CGNAT, ULA (fc00::/7), multicast, localhost, and non-HTTP(S) schemes.
    public_web,
    /// Fail-closed loopback-only mode: allows only loopback destinations and `about:blank`.
    loopback_only,
};

pub const SecurityError = error{
    SsrfBlocked,
    InvalidUrl,
    OutOfMemory,
};

pub const ResponseHeaders = struct {
    set_cookies: []const []const u8 = &.{},
    content_security_policy: ?[]const u8 = null,
    /// Says whether the document is one of XML. Without it, and for anything else, it is HTML.
    content_type: ?[]const u8 = null,
    /// What the text of the document was read from, for its forms and links.
    encoding: net_mod.charset.Encoding = .utf8,
    /// What follows is only for clients that watch the network.
    status: u16 = 200,
    status_text: []const u8 = "OK",
    all: []const FetchHeader = &.{},
    /// What came, when the document was made of something else.
    body: ?[]const u8 = null,
};

pub fn typeIn(headers: []const FetchHeader) ?[]const u8 {
    for (headers) |header| if (std.ascii.eqlIgnoreCase(header.name, "content-type")) return header.value;
    return null;
}

/// Mixed content: whether a document that came over a safe connection asks for what anybody on the way
/// could read and change.
pub fn isMixed(document: *const storage_mod.Origin, target: *const storage_mod.Origin) bool {
    return !document.is_opaque and std.mem.eql(u8, document.scheme, "https") and !target.isPotentiallyTrustworthy();
}

pub fn checkResolvedIpv4(mode: SsrfMode, octets: [4]u8) SecurityError!void {
    switch (mode) {
        .disabled => return,
        .public_web => {
            if (net_mod.policy.isBlockedPublicIpv4(octets)) return error.SsrfBlocked;
        },
        .loopback_only => {
            if (!net_mod.policy.isLoopbackIpv4(octets)) return error.SsrfBlocked;
        },
    }
}

pub fn checkResolvedIpv6(mode: SsrfMode, bytes: [16]u8) SecurityError!void {
    switch (mode) {
        .disabled => return,
        .public_web => {
            if (net_mod.policy.isBlockedPublicIpv6(bytes)) return error.SsrfBlocked;
        },
        .loopback_only => {
            if (!net_mod.policy.isLoopbackIpv6(bytes)) return error.SsrfBlocked;
        },
    }
}

/// Validates a navigation or subresource URL against the active SSRF policy.
/// Pure-Zig and freestanding-safe (no OS sockets or DNS required).
pub fn checkUrl(allocator: std.mem.Allocator, mode: SsrfMode, raw_url: []const u8) SecurityError!void {
    if (mode == .disabled) return;
    if (std.mem.eql(u8, raw_url, "about:blank")) return;

    var parsed = storage_mod.ParsedUrl.parse(allocator, raw_url) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return error.InvalidUrl,
    };
    defer parsed.deinit(allocator);

    if (!std.mem.eql(u8, parsed.scheme, "http") and !std.mem.eql(u8, parsed.scheme, "https")) {
        return error.SsrfBlocked;
    }

    const host = trimTrailingDot(stripBrackets(parsed.host));
    if (host.len == 0) return error.InvalidUrl;

    switch (mode) {
        .disabled => return,
        .public_web => {
            if (isBlockedPublicHostname(host)) return error.SsrfBlocked;

            if (parseIpv4Literal(host)) |octets| {
                return checkResolvedIpv4(.public_web, octets);
            }
            if (isObfuscatedNumericHost(host)) return error.SsrfBlocked;

            if (std.mem.indexOfScalar(u8, host, ':') != null) {
                const v6 = parseIpv6Literal(host) orelse return error.SsrfBlocked;
                return checkResolvedIpv6(.public_web, v6);
            }
        },
        .loopback_only => {
            if (std.ascii.eqlIgnoreCase(host, "localhost") or endsWithIgnoreCase(host, ".localhost")) {
                return;
            }
            if (parseIpv4Literal(host)) |octets| {
                return checkResolvedIpv4(.loopback_only, octets);
            }
            if (std.mem.indexOfScalar(u8, host, ':') != null) {
                const v6 = parseIpv6Literal(host) orelse return error.SsrfBlocked;
                return checkResolvedIpv6(.loopback_only, v6);
            }
            return error.SsrfBlocked;
        },
    }
}

fn hasUriScheme(ref: []const u8) bool {
    const colon = std.mem.indexOfScalar(u8, ref, ':') orelse return false;
    if (colon == 0) return false;
    if (!std.ascii.isAlphabetic(ref[0])) return false;
    for (ref[1..colon]) |c| {
        if (!std.ascii.isAlphanumeric(c) and c != '+' and c != '-' and c != '.') {
            return false;
        }
    }
    return true;
}

/// Resolves a relative or absolute reference against `base_url` for CSP/SSRF checks.
pub fn resolveUrlAlloc(
    allocator: std.mem.Allocator,
    base_url: []const u8,
    raw_ref: []const u8,
) ![]u8 {
    const ref = std.mem.trim(u8, raw_ref, " \t\r\n");
    if (ref.len == 0) return allocator.dupe(u8, base_url);

    if (hasUriScheme(ref)) {
        return allocator.dupe(u8, ref);
    }
    // A fragment or query replaces the same part of the base and keeps its path.
    if (ref[0] == '#' or ref[0] == '?') {
        const cut = std.mem.indexOfAny(u8, base_url, if (ref[0] == '#') "#" else "?#") orelse base_url.len;
        return std.mem.concat(allocator, u8, &.{ base_url[0..cut], ref });
    }

    var parsed = storage_mod.ParsedUrl.parse(allocator, base_url) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return allocator.dupe(u8, ref),
    };
    defer parsed.deinit(allocator);

    if (std.mem.startsWith(u8, ref, "//")) {
        return std.fmt.allocPrint(allocator, "{s}:{s}", .{ parsed.scheme, ref });
    }

    var origin_buf: std.ArrayList(u8) = .empty;
    defer origin_buf.deinit(allocator);
    try origin_buf.appendSlice(allocator, parsed.scheme);
    try origin_buf.appendSlice(allocator, "://");
    const is_v6 = std.mem.indexOfScalar(u8, parsed.host, ':') != null and
        !std.mem.startsWith(u8, parsed.host, "[");
    if (is_v6) try origin_buf.append(allocator, '[');
    try origin_buf.appendSlice(allocator, parsed.host);
    if (is_v6) try origin_buf.append(allocator, ']');
    const def_port: ?u16 = if (std.mem.eql(u8, parsed.scheme, "https")) 443 else if (std.mem.eql(u8, parsed.scheme, "http")) 80 else null;
    if (parsed.port != 0 and (def_port == null or parsed.port != def_port.?)) {
        var pbuf: [8]u8 = undefined;
        const pstr = std.fmt.bufPrint(&pbuf, ":{d}", .{parsed.port}) catch unreachable;
        try origin_buf.appendSlice(allocator, pstr);
    }

    if (ref[0] == '/') {
        try origin_buf.appendSlice(allocator, ref);
        return origin_buf.toOwnedSlice(allocator);
    }

    const base_path = parsed.path;
    const slash_idx = std.mem.lastIndexOfScalar(u8, base_path, '/');
    const dir = if (slash_idx) |i| base_path[0 .. i + 1] else "/";
    try origin_buf.appendSlice(allocator, dir);
    try origin_buf.appendSlice(allocator, ref);
    return origin_buf.toOwnedSlice(allocator);
}

fn stripBrackets(host: []const u8) []const u8 {
    if (host.len >= 2 and host[0] == '[' and host[host.len - 1] == ']') {
        return host[1 .. host.len - 1];
    }
    return host;
}

fn trimTrailingDot(host: []const u8) []const u8 {
    var end = host.len;
    while (end > 0 and host[end - 1] == '.') : (end -= 1) {}
    return host[0..end];
}

fn endsWithIgnoreCase(haystack: []const u8, suffix: []const u8) bool {
    if (haystack.len < suffix.len) return false;
    return std.ascii.eqlIgnoreCase(haystack[haystack.len - suffix.len ..], suffix);
}

fn isBlockedPublicHostname(host: []const u8) bool {
    if (std.ascii.eqlIgnoreCase(host, "localhost") or endsWithIgnoreCase(host, ".localhost")) return true;
    if (std.ascii.eqlIgnoreCase(host, "metadata.google.internal") or endsWithIgnoreCase(host, ".metadata.google.internal")) return true;
    if (std.ascii.eqlIgnoreCase(host, "metadata.goog")) return true;
    if (std.ascii.eqlIgnoreCase(host, "ip6-localhost") or std.ascii.eqlIgnoreCase(host, "ip6-loopback")) return true;
    return false;
}

/// Rejects single-integer, hex (`0x7f000001`), or octal IPv4 obfuscation hosts.
fn isObfuscatedNumericHost(host: []const u8) bool {
    if (host.len == 0) return false;
    if (std.mem.startsWith(u8, host, "0x") or std.mem.startsWith(u8, host, "0X")) {
        for (host[2..]) |c| {
            if (!std.ascii.isHex(c)) return false;
        }
        return host.len > 2;
    }
    var all_digits_or_dots = true;
    for (host) |c| {
        if (!std.ascii.isDigit(c) and c != '.') {
            all_digits_or_dots = false;
            break;
        }
    }
    return all_digits_or_dots;
}

pub fn parseIpv4Literal(host: []const u8) ?[4]u8 {
    var octets: [4]u8 = undefined;
    var it = std.mem.splitScalar(u8, host, '.');
    var idx: usize = 0;
    while (it.next()) |part| {
        if (idx >= 4 or part.len == 0 or part.len > 3) return null;
        if (part.len > 1 and part[0] == '0') return null;
        const val = std.fmt.parseInt(u16, part, 10) catch return null;
        if (val > 255) return null;
        octets[idx] = @intCast(val);
        idx += 1;
    }
    if (idx != 4) return null;
    return octets;
}

pub fn parseIpv6Literal(host: []const u8) ?[16]u8 {
    // Strip optional zone id (%eth0).
    const clean = if (std.mem.indexOfScalar(u8, host, '%')) |z| host[0..z] else host;
    if (clean.len < 2) return null;

    var groups: [8]u16 = .{ 0, 0, 0, 0, 0, 0, 0, 0 };
    const dbl = std.mem.indexOf(u8, clean, "::");

    if (dbl) |pos| {
        // Only one "::" is valid.
        if (std.mem.indexOf(u8, clean[pos + 2 ..], "::") != null) return null;

        const left = clean[0..pos];
        const right = clean[pos + 2 ..];

        var left_vals: [8]u16 = undefined;
        const left_count = parseIpv6Part(left, &left_vals, false) orelse return null;

        var right_vals: [8]u16 = undefined;
        const right_count = parseIpv6Part(right, &right_vals, true) orelse return null;

        if (left_count + right_count > 7) return null;
        for (0..left_count) |i| groups[i] = left_vals[i];
        const right_start = 8 - right_count;
        for (0..right_count) |i| groups[right_start + i] = right_vals[i];
    } else {
        const count = parseIpv6Part(clean, &groups, true) orelse return null;
        if (count != 8) return null;
    }

    var out: [16]u8 = undefined;
    for (groups, 0..) |g, i| {
        out[i * 2] = @intCast((g >> 8) & 0xff);
        out[i * 2 + 1] = @intCast(g & 0xff);
    }
    return out;
}

fn parseIpv6Part(part: []const u8, out: *[8]u16, allow_ipv4_tail: bool) ?usize {
    if (part.len == 0) return 0;
    var it = std.mem.splitScalar(u8, part, ':');
    var count: usize = 0;
    while (it.next()) |seg| {
        if (seg.len == 0) return null;
        if (allow_ipv4_tail and std.mem.indexOfScalar(u8, seg, '.') != null) {
            // Embedded IPv4 must be the final segment.
            if (it.next() != null) return null;
            if (count + 2 > 8) return null;
            const v4 = parseIpv4Literal(seg) orelse return null;
            out[count] = (@as(u16, v4[0]) << 8) | @as(u16, v4[1]);
            out[count + 1] = (@as(u16, v4[2]) << 8) | @as(u16, v4[3]);
            count += 2;
            break;
        }
        if (count >= 8 or seg.len > 4) return null;
        const val = std.fmt.parseInt(u16, seg, 16) catch return null;
        out[count] = val;
        count += 1;
    }
    return count;
}
