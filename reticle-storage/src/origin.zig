const std = @import("std");

pub const max_url_bytes: usize = 2 * 1024 * 1024;
pub const max_scheme_bytes: usize = 32;
pub const max_host_bytes: usize = 255;

pub const UrlError = error{
    UrlTooLong,
    InvalidUrl,
    InvalidPort,
    InvalidHost,
};

/// Of a URL such as `data:` or `blob:` only the scheme with its colon, whatever its length. Others stay
/// as they are.
pub fn withoutOpaquePath(url: []const u8) []const u8 {
    const start = std.mem.trimStart(u8, url, " \t\r\n");
    const end = 1 + (std.mem.indexOfScalar(u8, start, ':') orelse return url);
    const is_data = std.ascii.eqlIgnoreCase(start[0..end], "data:");
    return if (is_data or !std.mem.startsWith(u8, start[end..], "//")) start[0..end] else url;
}

pub const ParsedUrl = struct {
    scheme: []u8,
    host: []u8,
    port: u16,
    path: []const u8,
    owns_path: bool = true,
    is_ipv4: bool = false,
    is_ipv6: bool = false,

    pub fn deinit(self: *ParsedUrl, allocator: std.mem.Allocator) void {
        allocator.free(self.scheme);
        allocator.free(self.host);
        if (self.owns_path) allocator.free(self.path);
    }

    pub fn parse(allocator: std.mem.Allocator, raw: []const u8) (UrlError || std.mem.Allocator.Error)!ParsedUrl {
        return parseParts(allocator, raw, true);
    }

    /// Scheme and host use scratch storage. The path borrows from raw.
    pub fn parseBorrowingPath(allocator: std.mem.Allocator, raw: []const u8) !ParsedUrl {
        return parseParts(allocator, raw, false);
    }

    fn parseParts(allocator: std.mem.Allocator, raw: []const u8, own: bool) !ParsedUrl {
        const trimmed = std.mem.trim(u8, raw, " \t\r\n");
        if (trimmed.len == 0) return error.InvalidUrl;
        if (trimmed.len > max_url_bytes) return error.UrlTooLong;

        const colon = std.mem.indexOfScalar(u8, trimmed, ':') orelse return error.InvalidUrl;
        if (colon == 0 or colon > max_scheme_bytes) return error.InvalidUrl;

        const raw_scheme = trimmed[0..colon];
        if (!std.ascii.isAlphabetic(raw_scheme[0])) return error.InvalidUrl;
        for (raw_scheme[1..]) |c| {
            if (!std.ascii.isAlphanumeric(c) and c != '+' and c != '-' and c != '.') {
                return error.InvalidUrl;
            }
        }

        const scheme = try lowerDup(allocator, raw_scheme);
        errdefer allocator.free(scheme);

        const after_colon = trimmed[colon + 1 ..];
        if (!std.mem.startsWith(u8, after_colon, "//")) {
            // Non-hierarchical scheme (e.g. data:, about:, blob:, javascript:)
            const host = try allocator.dupe(u8, "");
            errdefer allocator.free(host);
            const path = if (own) try allocator.dupe(u8, after_colon) else after_colon;
            return .{
                .scheme = scheme,
                .host = host,
                .port = 0,
                .path = path,
                .owns_path = own,
            };
        }

        const rest = after_colon[2..];
        const auth_end = std.mem.indexOfAny(u8, rest, "/?#") orelse rest.len;
        const authority = rest[0..auth_end];
        const path_part = if (auth_end < rest.len) blk: {
            const tail = rest[auth_end..];
            const q_or_h = std.mem.indexOfAny(u8, tail, "?#") orelse tail.len;
            const p = tail[0..q_or_h];
            break :blk if (p.len == 0 or p[0] != '/') "/" else p;
        } else "/";

        // Strip optional userinfo@
        const hostport = if (std.mem.lastIndexOfScalar(u8, authority, '@')) |at|
            authority[at + 1 ..]
        else
            authority;

        var raw_host: []const u8 = "";
        var port_str: ?[]const u8 = null;
        var is_ipv6 = false;

        if (hostport.len > 0 and hostport[0] == '[') {
            const close_bracket = std.mem.indexOfScalar(u8, hostport, ']') orelse return error.InvalidHost;
            raw_host = hostport[0 .. close_bracket + 1];
            is_ipv6 = true;
            const after_bracket = hostport[close_bracket + 1 ..];
            if (after_bracket.len > 0) {
                if (after_bracket[0] != ':') return error.InvalidHost;
                port_str = after_bracket[1..];
            }
        } else {
            if (std.mem.lastIndexOfScalar(u8, hostport, ':')) |pcol| {
                raw_host = hostport[0..pcol];
                port_str = hostport[pcol + 1 ..];
            } else {
                raw_host = hostport;
            }
        }

        if (raw_host.len > max_host_bytes) return error.InvalidHost;
        // Trim trailing dot on DNS hostnames if present.
        const norm_raw_host = if (!is_ipv6 and raw_host.len > 1 and raw_host[raw_host.len - 1] == '.')
            raw_host[0 .. raw_host.len - 1]
        else
            raw_host;

        if (!is_ipv6) {
            for (norm_raw_host) |c| {
                if (c <= 0x20 or c == '/' or c == '\\' or c == '@' or c == '?' or c == '#') {
                    return error.InvalidHost;
                }
            }
        }

        const port: u16 = if (port_str) |ps| blk: {
            if (ps.len == 0) break :blk defaultPort(scheme);
            break :blk std.fmt.parseInt(u16, ps, 10) catch return error.InvalidPort;
        } else defaultPort(scheme);

        const host = try lowerDup(allocator, norm_raw_host);
        errdefer allocator.free(host);
        const path = if (own) try allocator.dupe(u8, path_part) else path_part;

        return .{
            .scheme = scheme,
            .host = host,
            .port = port,
            .path = path,
            .owns_path = own,
            .is_ipv4 = !is_ipv6 and isIpv4Literal(host),
            .is_ipv6 = is_ipv6,
        };
    }

    pub fn isSecureScheme(self: *const ParsedUrl) bool {
        return std.mem.eql(u8, self.scheme, "https") or std.mem.eql(u8, self.scheme, "wss");
    }
};

pub fn defaultPort(scheme: []const u8) u16 {
    if (std.mem.eql(u8, scheme, "http") or std.mem.eql(u8, scheme, "ws")) return 80;
    if (std.mem.eql(u8, scheme, "https") or std.mem.eql(u8, scheme, "wss")) return 443;
    if (std.mem.eql(u8, scheme, "ftp")) return 21;
    return 0;
}

pub const Origin = struct {
    is_opaque: bool,
    scheme: []u8,
    host: []u8,
    port: u16,

    pub fn initOpaque(allocator: std.mem.Allocator) !Origin {
        const s = try allocator.dupe(u8, "");
        errdefer allocator.free(s);
        const h = try allocator.dupe(u8, "");
        return .{
            .is_opaque = true,
            .scheme = s,
            .host = h,
            .port = 0,
        };
    }

    pub fn fromUrl(allocator: std.mem.Allocator, raw_url: []const u8) (UrlError || std.mem.Allocator.Error)!Origin {
        var parsed = try ParsedUrl.parse(allocator, raw_url);
        defer parsed.deinit(allocator);
        return fromParsedUrl(allocator, &parsed);
    }

    pub fn fromParsedUrl(allocator: std.mem.Allocator, parsed: *const ParsedUrl) !Origin {
        const is_tuple_scheme = std.mem.eql(u8, parsed.scheme, "http") or
            std.mem.eql(u8, parsed.scheme, "https") or
            std.mem.eql(u8, parsed.scheme, "ws") or
            std.mem.eql(u8, parsed.scheme, "wss") or
            std.mem.eql(u8, parsed.scheme, "ftp");

        if (!is_tuple_scheme or parsed.host.len == 0) {
            return Origin.initOpaque(allocator);
        }

        const scheme = try allocator.dupe(u8, parsed.scheme);
        errdefer allocator.free(scheme);
        const host = try allocator.dupe(u8, parsed.host);
        return .{
            .is_opaque = false,
            .scheme = scheme,
            .host = host,
            .port = parsed.port,
        };
    }

    pub fn clone(self: *const Origin, allocator: std.mem.Allocator) !Origin {
        const s = try allocator.dupe(u8, self.scheme);
        errdefer allocator.free(s);
        const h = try allocator.dupe(u8, self.host);
        return .{
            .is_opaque = self.is_opaque,
            .scheme = s,
            .host = h,
            .port = self.port,
        };
    }

    pub fn deinit(self: *Origin, allocator: std.mem.Allocator) void {
        allocator.free(self.scheme);
        allocator.free(self.host);
    }

    /// RFC 6454 Section 6.2 ASCII serialization of an origin.
    pub fn serialize(self: *const Origin, allocator: std.mem.Allocator) ![]u8 {
        if (self.is_opaque) return allocator.dupe(u8, "null");
        const def = defaultPort(self.scheme);
        if (self.port != 0 and self.port != def) {
            return std.fmt.allocPrint(allocator, "{s}://{s}:{d}", .{ self.scheme, self.host, self.port });
        }
        return std.fmt.allocPrint(allocator, "{s}://{s}", .{ self.scheme, self.host });
    }

    /// RFC 6454 Section 5 same-origin check. Opaque origins are never same-origin.
    pub fn isSameOrigin(self: *const Origin, other: *const Origin) bool {
        if (self.is_opaque or other.is_opaque) return false;
        return self.port == other.port and
            std.mem.eql(u8, self.scheme, other.scheme) and
            std.mem.eql(u8, self.host, other.host);
    }

    /// Schemeful same-site check (HTML/Fetch spec): same scheme and same registrable domain (eTLD+1).
    pub fn isSameSite(self: *const Origin, other: *const Origin) bool {
        if (self.is_opaque or other.is_opaque) return false;
        if (!std.mem.eql(u8, self.scheme, other.scheme)) return false;
        if (std.mem.eql(u8, self.host, other.host)) return true;

        const a_reg = registrableDomain(self.host) orelse return false;
        const b_reg = registrableDomain(other.host) orelse return false;
        return std.mem.eql(u8, a_reg, b_reg);
    }

    pub fn isPotentiallyTrustworthy(self: *const Origin) bool {
        if (self.is_opaque) return false;
        if (std.mem.eql(u8, self.scheme, "https") or std.mem.eql(u8, self.scheme, "wss")) return true;
        if (std.mem.eql(u8, self.host, "localhost") or
            std.mem.endsWith(u8, self.host, ".localhost") or
            std.mem.eql(u8, self.host, "127.0.0.1") or
            std.mem.eql(u8, self.host, "[::1]"))
        {
            return true;
        }
        return false;
    }
};

const multi_label_public_suffixes = [_][]const u8{
    "co.uk",  "org.uk", "ac.uk",  "gov.uk",  "me.uk",
    "com.au", "net.au", "org.au", "edu.au",  "gov.au",
    "co.jp",  "ne.jp",  "or.jp",  "go.jp",   "ac.jp",
    "co.nz",  "org.nz", "net.nz", "govt.nz", "com.br",
    "net.br", "org.br", "gov.br", "com.cn",  "net.cn",
    "org.cn", "gov.cn", "co.kr",  "or.kr",   "go.kr",
    "co.in",  "net.in", "org.in", "gov.in",  "com.mx",
    "org.mx", "gob.mx", "co.za",  "org.za",  "gov.za",
    "com.sg", "org.sg", "gov.sg", "com.hk",  "org.hk",
    "gov.hk", "com.tw", "org.tw", "gov.tw",  "github.io",
};

pub fn isPublicSuffix(host: []const u8) bool {
    if (host.len == 0) return true;
    if (std.mem.indexOfScalar(u8, host, '.') == null) return true;
    for (multi_label_public_suffixes) |sfx| {
        if (std.mem.eql(u8, host, sfx)) return true;
    }
    return false;
}

/// Computes eTLD+1 (registrable domain) for a lowercase DNS hostname.
/// Returns null for IP literals, single-label hosts (e.g. localhost), or bare public suffixes.
pub fn registrableDomain(host: []const u8) ?[]const u8 {
    if (host.len == 0) return null;
    if (host[0] == '[' or isIpv4Literal(host)) return null;
    if (isPublicSuffix(host)) return null;

    // Check multi-label public suffixes first.
    for (multi_label_public_suffixes) |sfx| {
        if (host.len > sfx.len + 1 and
            std.mem.endsWith(u8, host, sfx) and
            host[host.len - sfx.len - 1] == '.')
        {
            const prefix = host[0 .. host.len - sfx.len - 1];
            if (std.mem.lastIndexOfScalar(u8, prefix, '.')) |dot| {
                return host[dot + 1 ..];
            }
            return host;
        }
    }

    // Standard single-label TLD: find the second-to-last dot.
    const last_dot = std.mem.lastIndexOfScalar(u8, host, '.') orelse return null;
    const before_tld = host[0..last_dot];
    if (before_tld.len == 0) return null;
    if (std.mem.lastIndexOfScalar(u8, before_tld, '.')) |prev_dot| {
        return host[prev_dot + 1 ..];
    }
    return host;
}

pub fn isIpv4Literal(host: []const u8) bool {
    var parts: usize = 0;
    var it = std.mem.splitScalar(u8, host, '.');
    while (it.next()) |seg| {
        if (seg.len == 0 or seg.len > 3) return false;
        _ = std.fmt.parseInt(u8, seg, 10) catch return false;
        parts += 1;
    }
    return parts == 4;
}

fn lowerDup(allocator: std.mem.Allocator, s: []const u8) ![]u8 {
    const out = try allocator.alloc(u8, s.len);
    for (s, 0..) |c, i| out[i] = std.ascii.toLower(c);
    return out;
}
