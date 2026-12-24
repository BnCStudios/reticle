//! Bounded pure-Zig RFC 3986 / WHATWG-compatible URL & URLSearchParams parser.

const std = @import("std");

pub const MAX_URL_BYTES: usize = 16 * 1024;
pub const MAX_QUERY_BYTES: usize = 64 * 1024;
pub const MAX_PARAMS: usize = 1024;

pub const Error = error{
    OutOfMemory,
    InvalidUrl,
    UrlTooLong,
    TooManyParams,
};

pub const ParsedUrl = struct {
    /// Lowercased scheme without trailing ':' (e.g. "https").
    scheme: []u8,
    username: []u8,
    password: []u8,
    hostname: []u8,
    /// Decimal port string, empty when omitted or equal to scheme default port.
    port: []u8,
    pathname: []u8,
    /// Query string without leading '?'.
    search: []u8,
    /// Fragment string without leading '#'.
    hash: []u8,

    pub fn deinit(self: *ParsedUrl, allocator: std.mem.Allocator) void {
        allocator.free(self.scheme);
        allocator.free(self.username);
        allocator.free(self.password);
        allocator.free(self.hostname);
        allocator.free(self.port);
        allocator.free(self.pathname);
        allocator.free(self.search);
        allocator.free(self.hash);
        self.* = undefined;
    }
};

pub const SearchParam = struct {
    key: []u8,
    val: []u8,
};

pub fn isSpecialScheme(scheme: []const u8) bool {
    return std.mem.eql(u8, scheme, "http") or
        std.mem.eql(u8, scheme, "https") or
        std.mem.eql(u8, scheme, "ws") or
        std.mem.eql(u8, scheme, "wss") or
        std.mem.eql(u8, scheme, "ftp");
}

pub fn defaultPort(scheme: []const u8) ?[]const u8 {
    if (std.mem.eql(u8, scheme, "http") or std.mem.eql(u8, scheme, "ws")) return "80";
    if (std.mem.eql(u8, scheme, "https") or std.mem.eql(u8, scheme, "wss")) return "443";
    if (std.mem.eql(u8, scheme, "ftp")) return "21";
    return null;
}

fn isSchemeChar(c: u8, first: bool) bool {
    if (std.ascii.isAlphabetic(c)) return true;
    if (first) return false;
    return std.ascii.isDigit(c) or c == '+' or c == '-' or c == '.';
}

fn hasControlOrTab(s: []const u8) bool {
    for (s) |c| {
        if (c < 0x20 or c == 0x7f) return true;
    }
    return false;
}

fn trimAsciiSpace(s: []const u8) []const u8 {
    return std.mem.trim(u8, s, " \t\r\n");
}

fn findSchemeEnd(input: []const u8) ?usize {
    if (input.len == 0 or !isSchemeChar(input[0], true)) return null;
    var i: usize = 1;
    while (i < input.len) : (i += 1) {
        const c = input[i];
        if (c == ':') return i;
        if (!isSchemeChar(c, false)) return null;
    }
    return null;
}

fn validatePort(port_str: []const u8, scheme: []const u8) Error![]const u8 {
    if (port_str.len == 0) return "";
    if (port_str.len > 5) return error.InvalidUrl;
    var val: u32 = 0;
    for (port_str) |c| {
        if (!std.ascii.isDigit(c)) return error.InvalidUrl;
        val = val * 10 + (c - '0');
    }
    if (val > 65535) return error.InvalidUrl;
    if (defaultPort(scheme)) |dp| {
        if (std.mem.eql(u8, port_str, dp)) return "";
    }
    return port_str;
}

/// Normalize dot-segments (`.` and `..`) per RFC 3986 section 5.2.4.
pub fn normalizePath(allocator: std.mem.Allocator, raw_path: []const u8) Error![]u8 {
    if (raw_path.len == 0) return try allocator.dupe(u8, "/");

    var segments: std.ArrayListUnmanaged([]const u8) = .empty;
    defer segments.deinit(allocator);

    const trailing_slash = raw_path[raw_path.len - 1] == '/';
    var it = std.mem.splitScalar(u8, raw_path, '/');
    while (it.next()) |seg| {
        if (seg.len == 0 or std.mem.eql(u8, seg, ".")) {
            continue;
        } else if (std.mem.eql(u8, seg, "..")) {
            if (segments.items.len > 0) _ = segments.pop();
        } else {
            try segments.append(allocator, seg);
        }
    }

    var out: std.ArrayListUnmanaged(u8) = .empty;
    errdefer out.deinit(allocator);
    if (segments.items.len == 0) {
        try out.append(allocator, '/');
        return try out.toOwnedSlice(allocator);
    }
    for (segments.items) |seg| {
        try out.append(allocator, '/');
        try out.appendSlice(allocator, seg);
    }
    if (trailing_slash and out.items.len > 1) {
        try out.append(allocator, '/');
    }
    return try out.toOwnedSlice(allocator);
}

fn mergeRelativePath(allocator: std.mem.Allocator, base_path: []const u8, rel_path: []const u8) Error![]u8 {
    if (rel_path.len == 0) return try allocator.dupe(u8, if (base_path.len == 0) "/" else base_path);
    if (rel_path[0] == '/') return try normalizePath(allocator, rel_path);

    const last_slash = std.mem.lastIndexOfScalar(u8, base_path, '/');
    const dir = if (last_slash) |idx| base_path[0 .. idx + 1] else "/";
    var combined: std.ArrayListUnmanaged(u8) = .empty;
    defer combined.deinit(allocator);
    try combined.appendSlice(allocator, dir);
    try combined.appendSlice(allocator, rel_path);
    return try normalizePath(allocator, combined.items);
}

const AuthorityParts = struct {
    username: []const u8 = "",
    password: []const u8 = "",
    hostname: []const u8 = "",
    port: []const u8 = "",
};

fn parseAuthority(auth: []const u8, scheme: []const u8) Error!AuthorityParts {
    var parts = AuthorityParts{};
    var hostport = auth;

    if (std.mem.lastIndexOfScalar(u8, auth, '@')) |at_idx| {
        const userinfo = auth[0..at_idx];
        hostport = auth[at_idx + 1 ..];
        if (std.mem.indexOfScalar(u8, userinfo, ':')) |colon| {
            parts.username = userinfo[0..colon];
            parts.password = userinfo[colon + 1 ..];
        } else {
            parts.username = userinfo;
        }
    }

    if (hostport.len == 0) {
        if (isSpecialScheme(scheme)) return error.InvalidUrl;
        return parts;
    }

    if (hostport[0] == '[') {
        // IPv6 literal host.
        const close = std.mem.indexOfScalar(u8, hostport, ']') orelse return error.InvalidUrl;
        parts.hostname = hostport[0 .. close + 1];
        const after = hostport[close + 1 ..];
        if (after.len > 0) {
            if (after[0] != ':') return error.InvalidUrl;
            parts.port = try validatePort(after[1..], scheme);
        }
    } else if (std.mem.lastIndexOfScalar(u8, hostport, ':')) |colon| {
        parts.hostname = hostport[0..colon];
        parts.port = try validatePort(hostport[colon + 1 ..], scheme);
    } else {
        parts.hostname = hostport;
    }

    if (isSpecialScheme(scheme) and parts.hostname.len == 0) return error.InvalidUrl;
    for (parts.hostname) |c| {
        if (c == ' ' or c == '\t' or c == '/' or c == '\\' or c == '?' or c == '#') {
            return error.InvalidUrl;
        }
    }
    return parts;
}

/// Parses an absolute URL or resolves a relative URL against an optional base.
pub fn parseUrl(allocator: std.mem.Allocator, raw_input: []const u8, base_opt: ?*const ParsedUrl) Error!ParsedUrl {
    const input = trimAsciiSpace(raw_input);
    if (input.len > MAX_URL_BYTES) return error.UrlTooLong;
    if (hasControlOrTab(input)) return error.InvalidUrl;

    if (findSchemeEnd(input)) |colon| {
        const raw_scheme = input[0..colon];
        const scheme = try allocator.alloc(u8, raw_scheme.len);
        errdefer allocator.free(scheme);
        for (raw_scheme, 0..) |c, i| scheme[i] = std.ascii.toLower(c);

        var rest = input[colon + 1 ..];
        var hash_slice: []const u8 = "";
        if (std.mem.indexOfScalar(u8, rest, '#')) |h_idx| {
            hash_slice = rest[h_idx + 1 ..];
            rest = rest[0..h_idx];
        }
        var search_slice: []const u8 = "";
        if (std.mem.indexOfScalar(u8, rest, '?')) |q_idx| {
            search_slice = rest[q_idx + 1 ..];
            rest = rest[0..q_idx];
        }

        if (std.mem.startsWith(u8, rest, "//")) {
            const after_slashes = rest[2..];
            const path_idx = std.mem.indexOfScalar(u8, after_slashes, '/') orelse after_slashes.len;
            const auth_slice = after_slashes[0..path_idx];
            const raw_path = after_slashes[path_idx..];

            const auth = try parseAuthority(auth_slice, scheme);
            const username = try allocator.dupe(u8, auth.username);
            errdefer allocator.free(username);
            const password = try allocator.dupe(u8, auth.password);
            errdefer allocator.free(password);
            const hostname = try allocator.alloc(u8, auth.hostname.len);
            errdefer allocator.free(hostname);
            for (auth.hostname, 0..) |c, i| hostname[i] = std.ascii.toLower(c);
            const port = try allocator.dupe(u8, auth.port);
            errdefer allocator.free(port);
            const pathname = try normalizePath(allocator, raw_path);
            errdefer allocator.free(pathname);
            const search = try allocator.dupe(u8, search_slice);
            errdefer allocator.free(search);
            const hash = try allocator.dupe(u8, hash_slice);
            errdefer allocator.free(hash);

            return .{
                .scheme = scheme,
                .username = username,
                .password = password,
                .hostname = hostname,
                .port = port,
                .pathname = pathname,
                .search = search,
                .hash = hash,
            };
        }

        // Special schemes require `//authority`.
        if (isSpecialScheme(scheme)) return error.InvalidUrl;

        const username = try allocator.dupe(u8, "");
        errdefer allocator.free(username);
        const password = try allocator.dupe(u8, "");
        errdefer allocator.free(password);
        const hostname = try allocator.dupe(u8, "");
        errdefer allocator.free(hostname);
        const port = try allocator.dupe(u8, "");
        errdefer allocator.free(port);
        const pathname = try allocator.dupe(u8, rest);
        errdefer allocator.free(pathname);
        const search = try allocator.dupe(u8, search_slice);
        errdefer allocator.free(search);
        const hash = try allocator.dupe(u8, hash_slice);
        errdefer allocator.free(hash);

        return .{
            .scheme = scheme,
            .username = username,
            .password = password,
            .hostname = hostname,
            .port = port,
            .pathname = pathname,
            .search = search,
            .hash = hash,
        };
    }

    // Relative URL requires a valid base.
    const base = base_opt orelse return error.InvalidUrl;

    // Protocol-relative URL: `//host/path`
    if (std.mem.startsWith(u8, input, "//")) {
        var combined: std.ArrayListUnmanaged(u8) = .empty;
        defer combined.deinit(allocator);
        try combined.appendSlice(allocator, base.scheme);
        try combined.append(allocator, ':');
        try combined.appendSlice(allocator, input);
        return try parseUrl(allocator, combined.items, null);
    }

    var rest = input;
    var hash_slice: []const u8 = "";
    var has_hash = false;
    if (std.mem.indexOfScalar(u8, rest, '#')) |h_idx| {
        hash_slice = rest[h_idx + 1 ..];
        rest = rest[0..h_idx];
        has_hash = true;
    }
    var search_slice: []const u8 = "";
    var has_search = false;
    if (std.mem.indexOfScalar(u8, rest, '?')) |q_idx| {
        search_slice = rest[q_idx + 1 ..];
        rest = rest[0..q_idx];
        has_search = true;
    }

    const scheme = try allocator.dupe(u8, base.scheme);
    errdefer allocator.free(scheme);
    const username = try allocator.dupe(u8, base.username);
    errdefer allocator.free(username);
    const password = try allocator.dupe(u8, base.password);
    errdefer allocator.free(password);
    const hostname = try allocator.dupe(u8, base.hostname);
    errdefer allocator.free(hostname);
    const port = try allocator.dupe(u8, base.port);
    errdefer allocator.free(port);

    const pathname = if (rest.len == 0)
        try allocator.dupe(u8, base.pathname)
    else
        try mergeRelativePath(allocator, base.pathname, rest);
    errdefer allocator.free(pathname);

    const final_search = if (has_search)
        search_slice
    else if (rest.len == 0)
        base.search
    else
        "";
    const search = try allocator.dupe(u8, final_search);
    errdefer allocator.free(search);

    const final_hash = if (has_hash)
        hash_slice
    else if (rest.len == 0 and !has_search)
        base.hash
    else
        "";
    const hash = try allocator.dupe(u8, final_hash);
    errdefer allocator.free(hash);

    return .{
        .scheme = scheme,
        .username = username,
        .password = password,
        .hostname = hostname,
        .port = port,
        .pathname = pathname,
        .search = search,
        .hash = hash,
    };
}

pub fn formatHost(allocator: std.mem.Allocator, hostname: []const u8, port: []const u8) ![]u8 {
    if (port.len == 0) return try allocator.dupe(u8, hostname);
    return try std.fmt.allocPrint(allocator, "{s}:{s}", .{ hostname, port });
}

pub fn formatOrigin(allocator: std.mem.Allocator, scheme: []const u8, hostname: []const u8, port: []const u8) ![]u8 {
    if (!isSpecialScheme(scheme) or hostname.len == 0) {
        return try allocator.dupe(u8, "null");
    }
    if (port.len == 0) {
        return try std.fmt.allocPrint(allocator, "{s}://{s}", .{ scheme, hostname });
    }
    return try std.fmt.allocPrint(allocator, "{s}://{s}:{s}", .{ scheme, hostname, port });
}

pub fn formatHref(
    allocator: std.mem.Allocator,
    scheme: []const u8,
    username: []const u8,
    password: []const u8,
    hostname: []const u8,
    port: []const u8,
    pathname: []const u8,
    search_encoded: []const u8,
    hash: []const u8,
) ![]u8 {
    var out: std.ArrayListUnmanaged(u8) = .empty;
    errdefer out.deinit(allocator);
    try out.appendSlice(allocator, scheme);
    try out.append(allocator, ':');
    if (isSpecialScheme(scheme) or hostname.len > 0) {
        try out.appendSlice(allocator, "//");
        if (username.len > 0 or password.len > 0) {
            try out.appendSlice(allocator, username);
            if (password.len > 0) {
                try out.append(allocator, ':');
                try out.appendSlice(allocator, password);
            }
            try out.append(allocator, '@');
        }
        try out.appendSlice(allocator, hostname);
        if (port.len > 0) {
            try out.append(allocator, ':');
            try out.appendSlice(allocator, port);
        }
    }
    try out.appendSlice(allocator, pathname);
    if (search_encoded.len > 0) {
        try out.append(allocator, '?');
        try out.appendSlice(allocator, search_encoded);
    }
    if (hash.len > 0) {
        try out.append(allocator, '#');
        try out.appendSlice(allocator, hash);
    }
    return try out.toOwnedSlice(allocator);
}

fn hexVal(c: u8) ?u8 {
    return switch (c) {
        '0'...'9' => c - '0',
        'a'...'f' => c - 'a' + 10,
        'A'...'F' => c - 'A' + 10,
        else => null,
    };
}

pub fn decodeFormComponent(allocator: std.mem.Allocator, input: []const u8) ![]u8 {
    var out: std.ArrayListUnmanaged(u8) = .empty;
    errdefer out.deinit(allocator);
    var i: usize = 0;
    while (i < input.len) {
        const c = input[i];
        if (c == '+') {
            try out.append(allocator, ' ');
            i += 1;
        } else if (c == '%' and i + 2 < input.len) {
            if (hexVal(input[i + 1])) |hi| {
                if (hexVal(input[i + 2])) |lo| {
                    try out.append(allocator, (hi << 4) | lo);
                    i += 3;
                    continue;
                }
            }
            try out.append(allocator, '%');
            i += 1;
        } else {
            try out.append(allocator, c);
            i += 1;
        }
    }
    return try out.toOwnedSlice(allocator);
}

pub fn encodeFormComponent(allocator: std.mem.Allocator, out: *std.ArrayListUnmanaged(u8), input: []const u8) !void {
    const hex = "0123456789ABCDEF";
    for (input) |c| {
        if (std.ascii.isAlphanumeric(c) or c == '-' or c == '_' or c == '.' or c == '*') {
            try out.append(allocator, c);
        } else if (c == ' ') {
            try out.append(allocator, '+');
        } else {
            try out.append(allocator, '%');
            try out.append(allocator, hex[c >> 4]);
            try out.append(allocator, hex[c & 0x0f]);
        }
    }
}

pub fn parseQuery(allocator: std.mem.Allocator, raw: []const u8) Error![]SearchParam {
    if (raw.len > MAX_QUERY_BYTES) return error.UrlTooLong;
    const trimmed = if (raw.len > 0 and raw[0] == '?') raw[1..] else raw;
    if (trimmed.len == 0) return try allocator.alloc(SearchParam, 0);

    var list: std.ArrayListUnmanaged(SearchParam) = .empty;
    errdefer {
        for (list.items) |p| {
            allocator.free(p.key);
            allocator.free(p.val);
        }
        list.deinit(allocator);
    }

    var it = std.mem.splitScalar(u8, trimmed, '&');
    while (it.next()) |pair| {
        if (pair.len == 0) continue;
        if (list.items.len >= MAX_PARAMS) return error.TooManyParams;
        const eq = std.mem.indexOfScalar(u8, pair, '=');
        const raw_k = if (eq) |i| pair[0..i] else pair;
        const raw_v = if (eq) |i| pair[i + 1 ..] else "";
        const k = try decodeFormComponent(allocator, raw_k);
        errdefer allocator.free(k);
        const v = try decodeFormComponent(allocator, raw_v);
        errdefer allocator.free(v);
        try list.append(allocator, .{ .key = k, .val = v });
    }
    return try list.toOwnedSlice(allocator);
}

pub fn freeParams(allocator: std.mem.Allocator, params: []SearchParam) void {
    for (params) |p| {
        allocator.free(p.key);
        allocator.free(p.val);
    }
    allocator.free(params);
}

test "parseUrl absolute, relative, default port normalization, and errors" {
    const alloc = std.testing.allocator;

    var base = try parseUrl(alloc, "https://User:Pass@Example.COM:443/a/b/c?x=1&y=two%20words#sec", null);
    defer base.deinit(alloc);
    try std.testing.expectEqualStrings("https", base.scheme);
    try std.testing.expectEqualStrings("User", base.username);
    try std.testing.expectEqualStrings("Pass", base.password);
    try std.testing.expectEqualStrings("example.com", base.hostname);
    try std.testing.expectEqualStrings("", base.port);
    try std.testing.expectEqualStrings("/a/b/c", base.pathname);
    try std.testing.expectEqualStrings("x=1&y=two%20words", base.search);
    try std.testing.expectEqualStrings("sec", base.hash);

    var rel = try parseUrl(alloc, "../d/./e?k=v", &base);
    defer rel.deinit(alloc);
    try std.testing.expectEqualStrings("/a/d/e", rel.pathname);
    try std.testing.expectEqualStrings("k=v", rel.search);
    try std.testing.expectEqualStrings("", rel.hash);

    try std.testing.expectError(error.InvalidUrl, parseUrl(alloc, "not a url", null));
    try std.testing.expectError(error.InvalidUrl, parseUrl(alloc, "http://example.com:99999/x", null));
}

test "parseQuery and form percent encoding" {
    const alloc = std.testing.allocator;
    const params = try parseQuery(alloc, "?a=1&b=hello+world&c=%2Fpath&flag");
    defer freeParams(alloc, params);
    try std.testing.expectEqual(@as(usize, 4), params.len);
    try std.testing.expectEqualStrings("a", params[0].key);
    try std.testing.expectEqualStrings("1", params[0].val);
    try std.testing.expectEqualStrings("hello world", params[1].val);
    try std.testing.expectEqualStrings("/path", params[2].val);
    try std.testing.expectEqualStrings("flag", params[3].key);
    try std.testing.expectEqualStrings("", params[3].val);

    var enc: std.ArrayListUnmanaged(u8) = .empty;
    defer enc.deinit(alloc);
    try encodeFormComponent(alloc, &enc, "hello world/a+b");
    try std.testing.expectEqualStrings("hello+world%2Fa%2Bb", enc.items);
}
