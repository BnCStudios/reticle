//! Bounded pure-Zig RFC 3986 / WHATWG-compatible URL & URLSearchParams parser.

const std = @import("std");

/// Addresses exactly as the URL Standard has them.
pub const record = @import("url/record.zig");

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

fn validatePort(raw: []const u8, scheme: []const u8) Error![]const u8 {
    if (raw.len == 0) return "";
    const digits = std.mem.trimStart(u8, raw, "0");
    const port_str = if (digits.len == 0) "0" else digits;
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

/// Takes the user, the host and the port apart, of which the host may still need to be escaped.
fn splitAuthority(auth: []const u8, scheme: []const u8) Error!AuthorityParts {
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
    if (!isHost(parts.hostname, isSpecialScheme(scheme))) return error.InvalidUrl;
    return parts;
}

fn parseAuthority(auth: []const u8, scheme: []const u8) Error!AuthorityParts {
    const parts = try splitAuthority(auth, scheme);
    // Browsers escape it, which is not done here.
    if (std.mem.indexOfScalar(u8, parts.hostname, ' ') != null) return error.InvalidUrl;
    return parts;
}

/// Whether browsers take `host` in an address. That of a special scheme names a computer, so it is
/// unescaped, and one that ends in a number has to be an IPv4 address. A space is allowed there.
/// Letters outside of ASCII are not looked at.
pub fn isHost(host: []const u8, special: bool) bool {
    if (std.mem.startsWith(u8, host, "[")) {
        return std.mem.endsWith(u8, host, "]") and isIpv6(host[1 .. host.len - 1]);
    }
    if (!special) return std.mem.indexOfAny(u8, host, "\x00\t\n\r #/:<>?@[\\]^|") == null;
    var numbers: Ipv4 = .{};
    var i: usize = 0;
    while (i < host.len) : (i += 1) {
        var c = host[i];
        if (c == '%' and i + 2 < host.len) {
            const high = hexVal(host[i + 1]) orelse return false;
            const low = hexVal(host[i + 2]) orelse return false;
            c = high << 4 | low;
            i += 2;
        }
        if (c < 0x20 or c == 0x7f or std.mem.indexOfScalar(u8, "#%/:<>?@[\\]^|", c) != null) return false;
        numbers.add(c);
    }
    return numbers.isAllowed();
}

/// Reads a host byte by byte for the numbers of an IPv4 address.
const Ipv4 = struct {
    /// The part before the last dot, which is the last one of a host that ends in a dot.
    before: ?Part = null,
    current: Part = .{},
    /// The parts before these, and whether each is a byte.
    count: usize = 0,
    bytes: bool = true,

    /// A part can be decimal, octal with a leading zero, or hexadecimal with `0x`.
    const Part = struct {
        len: usize = 0,
        starts_with_zero: bool = false,
        base: u8 = 10,
        only_digits: bool = true,
        /// Null if it is no number. One too large for an address stays too large.
        value: ?u64 = 0,

        fn add(self: *Part, c: u8) void {
            self.len += 1;
            if (!std.ascii.isDigit(c)) self.only_digits = false;
            if (self.len == 1 and c == '0') {
                self.starts_with_zero = true;
                return;
            }
            if (self.len == 2 and self.starts_with_zero) {
                self.base = if (c == 'x' or c == 'X') 16 else 8;
                if (self.base == 16) return;
            }
            const digit = hexVal(c) orelse self.base;
            const value = self.value orelse return;
            self.value = if (digit < self.base) value *| self.base +| digit else null;
        }
    };

    fn add(self: *Ipv4, c: u8) void {
        if (c != '.') return self.current.add(c);
        self.pass();
        self.before = self.current;
        self.current = .{};
    }

    fn pass(self: *Ipv4) void {
        const part = self.before orelse return;
        self.count += 1;
        if (part.len == 0 or (part.value orelse 256) > 255) self.bytes = false;
    }

    /// A host whose last part is a number has to be an address. That part stands for all the bytes
    /// that are left of the four.
    fn isAllowed(self: *Ipv4) bool {
        const last = if (self.current.len == 0 and self.before != null) self.before.? else blk: {
            self.pass();
            break :blk self.current;
        };
        if (last.len == 0 or (last.value == null and !last.only_digits)) return true;
        if (!self.bytes or self.count > 3) return false;
        return (last.value orelse return false) < @as(u64, 1) << @intCast(8 * (4 - self.count));
    }
};

fn isIpv6(text: []const u8) bool {
    var groups: usize = 0;
    var has_gap = std.mem.startsWith(u8, text, "::");
    var i: usize = if (has_gap) 2 else 0;
    if (has_gap and text.len == 2) return true;
    while (true) {
        const start = i;
        while (i < text.len and i - start < 4 and hexVal(text[i]) != null) i += 1;
        if (i == start) return false;
        if (i < text.len and text[i] == '.') {
            if (!isPlainIpv4(text[start..])) return false;
            groups += 2;
            break;
        }
        groups += 1;
        if (i == text.len) break;
        if (text[i] != ':' or i + 1 == text.len) return false;
        i += 1;
        if (text[i] == ':') {
            if (has_gap) return false;
            has_gap = true;
            i += 1;
            if (i == text.len) break;
        }
    }
    return if (has_gap) groups < 8 else groups == 8;
}

/// Four decimal numbers without leading zeros.
fn isPlainIpv4(text: []const u8) bool {
    var parts = std.mem.splitScalar(u8, text, '.');
    var count: usize = 0;
    while (parts.next()) |part| : (count += 1) {
        if (part.len == 0 or part.len > 3 or (part.len > 1 and part[0] == '0')) return false;
        for (part) |c| if (!std.ascii.isDigit(c)) return false;
        _ = std.fmt.parseInt(u8, part, 10) catch return false;
    }
    return count == 4;
}

/// Whether browsers take `raw` as an address of its own, without a page that it belongs to.
pub fn isAbsolute(allocator: std.mem.Allocator, raw: []const u8) error{OutOfMemory}!bool {
    const text = try allocator.dupe(u8, std.mem.trim(u8, raw, &space_and_controls));
    defer allocator.free(text);
    var len: usize = 0;
    for (text) |c| {
        if (c == '\t' or c == '\n' or c == '\r') continue;
        text[len] = std.ascii.toLower(c);
        len += 1;
    }
    const colon = findSchemeEnd(text[0..len]) orelse return false;
    const scheme = text[0..colon];
    const rest = text[colon + 1 .. len];
    if (isSpecialScheme(scheme)) {
        // These have a host, however many slashes are before it.
        const from_host = std.mem.trimStart(u8, rest, "/\\");
        _ = splitAuthority(untilAny(from_host, "/\\?#"), scheme) catch return false;
        return true;
    }
    if (std.mem.eql(u8, scheme, "file")) {
        if (rest.len < 2 or std.mem.indexOfAny(u8, rest[0..2], "/\\") != 0 or std.mem.lastIndexOfAny(u8, rest[0..2], "/\\") != 1) return true;
        const host = untilAny(rest[2..], "/\\?#");
        const is_drive = host.len == 2 and std.ascii.isAlphabetic(host[0]) and (host[1] == ':' or host[1] == '|');
        return host.len == 0 or is_drive or isHost(host, true);
    }
    if (std.mem.startsWith(u8, rest, "//")) _ = splitAuthority(untilAny(rest[2..], "/?#"), scheme) catch return false;
    return true;
}

const space_and_controls = blk: {
    var out: [0x21]u8 = undefined;
    for (&out, 0..) |*c, i| c.* = i;
    break :blk out;
};

fn untilAny(text: []const u8, ends: []const u8) []const u8 {
    return text[0 .. std.mem.indexOfAny(u8, text, ends) orelse text.len];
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

test "an address of its own is one that Chrome takes" {
    for ([_][]const u8{
        "http://a b/",       "http:// /",       "http://[::1]/",           "http://[1:2:3:4:5:6:7::]", "http://[::ffff:1.2.3.4]/",
        "http://a/b c",      "http://a%41/",    "http:///a",               "http:a",                   "http:/a",
        "https://a:/",       "https://u:p@h/",  "http://1.2.3/",           "http://a..b/",             "http://.a/",
        "http://a./",        "foo:a b",         "foo:",                    "mailto:x",                 "file://a b/",
        "file:///x",         "file://c:/x",     "javascript:1",            "data:,x",                  "http://\u{e4}/",
        "http://a_b/",       "http://a*b/",     "http://a\"b/",            "http://{a}/",              "http://a\\b/",
        "HTTP://A B/",       "about:blank",     "view-source:http://a b/", "http://a@b@c/",            "http://a\tc/",
        " http://a/ ",       "http://0x7f.1/",  "http://4294967295/",      "foo://a%zz/",              "http://1.2.3.x/",
        "http://a:000080/",  "http://a:0/",     "http://a:000/",           "http://a:00065535/",       "http://1.2.3.4./",
        "http://1.2.3.4../", "http://%31.%32/",
    }) |text| {
        errdefer std.debug.print("{s}\n", .{text});
        try std.testing.expect(try isAbsolute(std.testing.allocator, text));
    }
    for ([_][]const u8{
        "http://[x]/",       "http://[::1",                 "http://[1:2]/",                  "http://[::1]x/",      "http://[]/",
        "http://[1::2::3]/", "http://[1:2:3:4:5:6:7:8:9]/", "http://[::1.2.3.256]/",          "http://[1:]/",        "http://[fe80::1%25eth0]/",
        "http://a<b/",       "http://a^b/",                 "http://a|b/",                    "http://a%/",          "http://%zz/",
        "http://a%2fb/",     "http://a%23b/",               "http://",                        "https://a:99999/",    "https://a:x/",
        "https://user@/",    "http://256.1.1.1/",           "http://1.2.3.4.5/",              "http://0x100000000/", "http://1.2.3.09/",
        "http://09/",        "foo://a b/",                  "foo://[x]/",                     "foo://a<b",           "file://[x]/",
        "http://a:80:80/",   "http://a:00065536/",          "http://a:99999999999999999999/", "http://a:+80/",       "http://1..2/",
        "x y:z",             "1a:b",                        "//a/b",                          ":",                   "http",
        "",
    }) |text| {
        errdefer std.debug.print("{s}\n", .{text});
        try std.testing.expect(!try isAbsolute(std.testing.allocator, text));
    }
    for ([_][2][]const u8{
        .{ "http://a:000080/", "" }, .{ "https://a:000443/", "" }, .{ "http://a:0000000443/", "443" }, .{ "http://a:000/", "0" }, .{ "foo://a:00080/", "80" },
    }) |case| {
        var parsed = try parseUrl(std.testing.allocator, case[0], null);
        defer parsed.deinit(std.testing.allocator);
        try std.testing.expectEqualStrings(case[1], parsed.port);
    }
    try std.testing.expectError(error.InvalidUrl, parseUrl(std.testing.allocator, "http://[x]/", null));
    try std.testing.expectError(error.InvalidUrl, parseUrl(std.testing.allocator, "http://256.1.1.1/", null));
}

test "a long host is read to its end" {
    for ([_]struct { []const u8, u8, []const u8, bool }{
        .{ "", 'a', ".256", false }, .{ "", 'a', ".1", false }, .{ "", 'a', ".x", true },      .{ "", '1', "", false },
        .{ "", '0', "1", true },     .{ "0x", '0', "1", true }, .{ "1.", '0', "1.1.1", true }, .{ "", 'a', "%2e%31", false },
    }) |case| {
        const middle: [3000]u8 = @splat(case[1]);
        const host = try std.mem.concat(std.testing.allocator, u8, &.{ "http://", case[0], &middle, case[2], "/" });
        defer std.testing.allocator.free(host);
        errdefer std.debug.print("{s}{c}...{s}\n", .{ case[0], case[1], case[2] });
        try std.testing.expectEqual(case[3], try isAbsolute(std.testing.allocator, host));
    }
}
