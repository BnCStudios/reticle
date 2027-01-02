const std = @import("std");
const assert = std.debug.assert;

/// Serialized URL budget shared with the browser URL parser.
pub const max_url_bytes: usize = 2 << 20;
pub const max_host_bytes: usize = 256;
pub const max_path_bytes: usize = 4 * 1024;
pub const max_query_bytes: usize = max_url_bytes;
pub const max_fragment_bytes: usize = 256;
/// Of a longer referrer only the origin is sent.
pub const max_referer_bytes = 4096;

pub const UrlError = error{
    InvalidUrl,
    UnsupportedScheme,
    UrlTooLong,
    BufferTooSmall,
};

pub const Scheme = enum {
    http,
    https,

    pub fn name(self: Scheme) []const u8 {
        return switch (self) {
            .http => "http",
            .https => "https",
        };
    }

    pub fn defaultPort(self: Scheme) u16 {
        return switch (self) {
            .http => 80,
            .https => 443,
        };
    }
};

pub const Url = struct {
    scheme: Scheme = .http,
    host_buf: [max_host_bytes]u8 = @splat(0),
    host_len: usize = 0,
    port: u16 = 80,
    path_buf: [max_path_bytes]u8 = @splat(0),
    path_len: usize = 0,
    // Keep ordinary URLs self-contained. Large serialized queries borrow their
    // input so that copying a URL never copies megabytes of unused storage.
    query_buf: [512]u8 = undefined,
    external_query: ?[]const u8 = null,
    query_len: usize = 0,
    encode_query: bool = false,
    has_query: bool = false,
    fragment_buf: [max_fragment_bytes]u8 = @splat(0),
    fragment_len: usize = 0,
    has_fragment: bool = false,

    pub fn host(self: *const Url) []const u8 {
        return self.host_buf[0..self.host_len];
    }

    pub fn path(self: *const Url) []const u8 {
        return self.path_buf[0..self.path_len];
    }

    /// Query bytes as supplied, before special-query percent encoding.
    pub fn query(self: *const Url) ?[]const u8 {
        if (!self.has_query) return null;
        return self.external_query orelse self.query_buf[0..self.query_len];
    }

    pub fn fragment(self: *const Url) ?[]const u8 {
        if (!self.has_fragment) return null;
        return self.fragment_buf[0..self.fragment_len];
    }

    pub fn isIpv6Literal(self: *const Url) bool {
        return std.mem.indexOfScalar(u8, self.host(), ':') != null;
    }

    pub fn sameOrigin(self: *const Url, other: *const Url) bool {
        return self.scheme == other.scheme and
            self.port == other.port and
            std.mem.eql(u8, self.host(), other.host());
    }

    /// Formats `scheme://host[:port]` with default ports (`:80` / `:443`) stripped.
    pub fn formatOrigin(self: *const Url, out: []u8) UrlError![]const u8 {
        var w: std.Io.Writer = .fixed(out);
        const is_v6 = self.isIpv6Literal();
        if (self.port == self.scheme.defaultPort()) {
            if (is_v6) {
                w.print("{s}://[{s}]", .{ self.scheme.name(), self.host() }) catch return error.BufferTooSmall;
            } else {
                w.print("{s}://{s}", .{ self.scheme.name(), self.host() }) catch return error.BufferTooSmall;
            }
        } else {
            if (is_v6) {
                w.print("{s}://[{s}]:{d}", .{ self.scheme.name(), self.host(), self.port }) catch return error.BufferTooSmall;
            } else {
                w.print("{s}://{s}:{d}", .{ self.scheme.name(), self.host(), self.port }) catch return error.BufferTooSmall;
            }
        }
        return w.buffered();
    }

    /// Formats `path[?query]` for HTTP/1.1 request-target.
    pub fn formatRequestTarget(self: *const Url, out: []u8) UrlError![]const u8 {
        return self.writeTarget(out);
    }

    fn writeTarget(self: *const Url, out: []u8) UrlError![]const u8 {
        const p = self.path();
        if (p.len > out.len) return error.BufferTooSmall;
        @memcpy(out[0..p.len], p);
        const raw = self.query() orelse return out[0..p.len];
        if (p.len == out.len) return error.BufferTooSmall;
        out[p.len] = '?';
        const dest = out[p.len + 1 ..];
        if (self.encode_query) {
            const encoded = normalizePercentEncoding(raw, .query, dest) catch return error.BufferTooSmall;
            return out[0 .. p.len + 1 + encoded.len];
        }
        if (raw.len > dest.len) return error.BufferTooSmall;
        @memmove(dest[0..raw.len], raw);
        return out[0 .. p.len + 1 + raw.len];
    }

    pub fn hrefLen(self: *const Url, include_fragment: bool) usize {
        var origin: [max_host_bytes + 32]u8 = undefined;
        var len = (self.formatOrigin(&origin) catch unreachable).len + self.path_len;
        if (self.query()) |raw| {
            len += 1 + raw.len;
            if (self.encode_query) for (raw) |ch| {
                if (needsPercentEncode(ch, .query)) len += 2;
            };
        }
        if (include_fragment and self.has_fragment) len += 1 + self.fragment_len;
        return len;
    }

    pub fn hrefAlloc(self: *const Url, allocator: std.mem.Allocator, include_fragment: bool) ![]u8 {
        const len = self.hrefLen(include_fragment);
        if (len > max_url_bytes) return error.UrlTooLong;
        const buf = try allocator.alloc(u8, len);
        errdefer allocator.free(buf);
        _ = if (include_fragment) try self.formatHrefWithFragment(buf) else try self.formatHref(buf);
        return buf;
    }

    /// Formats normalized absolute URL without `#fragment` (used for network fetches & cache keys).
    pub fn formatHref(self: *const Url, out: []u8) UrlError![]const u8 {
        const origin = try self.formatOrigin(out);
        const target = try self.writeTarget(out[origin.len..]);
        return out[0 .. origin.len + target.len];
    }

    /// Formats normalized absolute URL including `#fragment` if present.
    pub fn formatHrefWithFragment(self: *const Url, out: []u8) UrlError![]const u8 {
        const base = try self.formatHref(out);
        var pos = base.len;
        if (self.has_fragment) {
            if (pos + 1 + self.fragment_len > out.len) return error.BufferTooSmall;
            out[pos] = '#';
            pos += 1;
            @memcpy(out[pos .. pos + self.fragment_len], self.fragment_buf[0..self.fragment_len]);
            pos += self.fragment_len;
        }
        return out[0..pos];
    }

    /// Parses an absolute `http://` or `https://` URL with WHATWG normalization.
    /// Rejects non-network schemes (`javascript:`, `file:`, `data:`, etc.) fail-closed.
    /// Keep the input alive for queries longer than the inline buffer.
    pub fn parse(raw: []const u8) UrlError!Url {
        if (raw.len > max_url_bytes) return error.UrlTooLong;
        const s = trimC0AndSpace(raw);
        if (s.len == 0) return error.InvalidUrl;
        if (containsControlBytes(s)) return error.InvalidUrl;

        const colon = detectSchemeColon(s) orelse return error.UnsupportedScheme;
        const scheme_raw = s[0..colon];
        const scheme: Scheme = if (std.ascii.eqlIgnoreCase(scheme_raw, "https"))
            .https
        else if (std.ascii.eqlIgnoreCase(scheme_raw, "http"))
            .http
        else
            return error.UnsupportedScheme;

        const after_colon = s[colon + 1 ..];
        if (after_colon.len < 2 or !isSlashOrBackslash(after_colon[0]) or !isSlashOrBackslash(after_colon[1])) {
            return error.InvalidUrl;
        }
        return parseFromAuthority(scheme, after_colon[2..]);
    }

    /// Resolves `input_raw` against `base` (WHATWG-style relative URL resolution).
    /// Supports absolute, scheme-relative (`//`), root-relative (`/`), path-relative,
    /// query-only (`?`), fragment-only (`#`), and empty references.
    /// Rejects non-http(s) schemes (`javascript:`, `file:`, `data:`, etc.) fail-closed.
    /// As with parse, long queries borrow from the input or base.
    pub fn resolve(base: *const Url, input_raw: []const u8) UrlError!Url {
        assert(base.host_len > 0 and base.path_len > 0 and base.port > 0);
        if (input_raw.len > max_url_bytes) return error.UrlTooLong;
        const s = trimC0AndSpace(input_raw);
        if (containsControlBytes(s)) return error.InvalidUrl;

        // Empty reference preserves base URL without fragment.
        if (s.len == 0) {
            var copy = base.*;
            copy.has_fragment = false;
            copy.fragment_len = 0;
            return copy;
        }

        // Check for explicit scheme prefix (e.g. https:, http:, javascript:, file:, data:).
        if (detectSchemeColon(s)) |colon| {
            const scheme_raw = s[0..colon];
            if (std.ascii.eqlIgnoreCase(scheme_raw, "http") or std.ascii.eqlIgnoreCase(scheme_raw, "https")) {
                return Url.parse(s);
            }
            return error.UnsupportedScheme;
        }

        // Scheme-relative URL (`//host/path` or `\\host/path` for special schemes).
        if (s.len >= 2 and isSlashOrBackslash(s[0]) and isSlashOrBackslash(s[1])) {
            return parseFromAuthority(base.scheme, s[2..]);
        }

        var next = base.*;

        // Fragment-only reference (`#sec`): preserves base path and query, replaces fragment.
        if (s[0] == '#') {
            try setNormalizedFragment(&next, s[1..]);
            return next;
        }

        // Split off optional `#fragment`.
        const hash_idx = std.mem.indexOfScalar(u8, s, '#');
        const before_hash = if (hash_idx) |hi| s[0..hi] else s;
        if (hash_idx) |hi| {
            try setNormalizedFragment(&next, s[hi + 1 ..]);
        } else {
            next.has_fragment = false;
            next.fragment_len = 0;
        }

        // Query-only reference (`?q=1`): preserves base path, replaces query.
        if (before_hash[0] == '?') {
            try setNormalizedQuery(&next, before_hash[1..]);
            return next;
        }

        // Split into path part and optional `?query`.
        const q_idx = std.mem.indexOfScalar(u8, before_hash, '?');
        const ref_path = if (q_idx) |qi| before_hash[0..qi] else before_hash;
        if (q_idx) |qi| {
            try setNormalizedQuery(&next, before_hash[qi + 1 ..]);
        } else {
            next.has_query = false;
            next.external_query = null;
            next.query_len = 0;
        }

        // Normalize backslashes to forward slashes in relative path.
        var ref_slash_buf: [max_path_bytes]u8 = undefined;
        if (ref_path.len > ref_slash_buf.len) return error.UrlTooLong;
        for (ref_path, 0..) |ch, i| {
            ref_slash_buf[i] = if (ch == '\\') '/' else ch;
        }
        const ref_slash = ref_slash_buf[0..ref_path.len];

        var merged_buf: [max_path_bytes * 2]u8 = undefined;
        var merged_len: usize = 0;
        if (ref_slash[0] == '/') {
            @memcpy(merged_buf[0..ref_slash.len], ref_slash);
            merged_len = ref_slash.len;
        } else {
            const base_p = base.path();
            const dir_end = if (std.mem.lastIndexOfScalar(u8, base_p, '/')) |idx| idx + 1 else 1;
            if (dir_end + ref_slash.len > merged_buf.len) return error.UrlTooLong;
            @memcpy(merged_buf[0..dir_end], base_p[0..dir_end]);
            @memcpy(merged_buf[dir_end .. dir_end + ref_slash.len], ref_slash);
            merged_len = dir_end + ref_slash.len;
        }

        try setNormalizedPath(&next, merged_buf[0..merged_len]);
        return next;
    }

    /// Computes the effective document base URL accounting for an optional `<base href="...">`.
    pub fn resolveBase(doc_url: *const Url, base_href: ?[]const u8) UrlError!Url {
        const raw = base_href orelse return doc_url.*;
        const trimmed = trimC0AndSpace(raw);
        if (trimmed.len == 0) return doc_url.*;
        return doc_url.resolve(trimmed);
    }

    /// Resolves `input_raw` against `doc_url`, applying `<base href="...">` first if present.
    pub fn resolveWithBaseHref(doc_url: *const Url, base_href: ?[]const u8, input_raw: []const u8) UrlError!Url {
        const eff_base = try resolveBase(doc_url, base_href);
        return eff_base.resolve(input_raw);
    }
};

/// Computes the `Referer` header under `strict-origin-when-cross-origin`:
/// - Stripped (`null`) on HTTPS -> HTTP downgrade.
/// - Full normalized URL without fragment on same-origin requests.
/// - Origin + `/` on cross-origin requests without protocol downgrade, and for a URL
///   that is too long.
pub fn computeReferer(doc_url: *const Url, target_url: *const Url, out: []u8) UrlError!?[]const u8 {
    if (doc_url.scheme == .https and target_url.scheme == .http) {
        return null;
    }
    if (doc_url.sameOrigin(target_url) and doc_url.hrefLen(false) <= max_referer_bytes) {
        const href = try doc_url.formatHref(out);
        if (href.len <= max_referer_bytes) return href;
    }
    const origin = try doc_url.formatOrigin(out);
    if (origin.len + 1 > out.len) return error.BufferTooSmall;
    out[origin.len] = '/';
    return out[0 .. origin.len + 1];
}

fn parseFromAuthority(scheme: Scheme, rest_in: []const u8) UrlError!Url {
    var out: Url = .{
        .scheme = scheme,
        .port = scheme.defaultPort(),
    };

    // Split off `#fragment`.
    const hash_idx = std.mem.indexOfScalar(u8, rest_in, '#');
    const before_hash = if (hash_idx) |hi| rest_in[0..hi] else rest_in;
    if (hash_idx) |hi| {
        try setNormalizedFragment(&out, rest_in[hi + 1 ..]);
    }

    // Authority ends at the earliest of `/`, `\`, or `?`.
    var auth_end: usize = before_hash.len;
    for (before_hash, 0..) |ch, i| {
        if (ch == '/' or ch == '\\' or ch == '?') {
            auth_end = i;
            break;
        }
    }

    const authority = before_hash[0..auth_end];
    if (authority.len == 0) return error.InvalidUrl;
    // Reject embedded userinfo (`user:pass@host`) fail-closed for network fetches.
    if (std.mem.indexOfScalar(u8, authority, '@') != null) return error.InvalidUrl;

    var host_raw: []const u8 = authority;
    if (authority[0] == '[') {
        const close = std.mem.indexOfScalar(u8, authority, ']') orelse return error.InvalidUrl;
        host_raw = authority[1..close];
        if (close + 1 < authority.len) {
            if (authority[close + 1] != ':') return error.InvalidUrl;
            const port_str = authority[close + 2 ..];
            if (port_str.len > 0) {
                out.port = try parsePort(port_str);
            }
        }
    } else if (std.mem.lastIndexOfScalar(u8, authority, ':')) |colon| {
        host_raw = authority[0..colon];
        const port_str = authority[colon + 1 ..];
        if (port_str.len > 0) {
            out.port = try parsePort(port_str);
        }
    }

    if (host_raw.len == 0 or host_raw.len > max_host_bytes or out.port == 0) return error.InvalidUrl;
    if (authority[0] == '[') {
        if (std.mem.indexOfScalar(u8, host_raw, '%') != null) return error.InvalidUrl;
        _ = std.Io.net.Ip6Address.parse(host_raw, 0) catch return error.InvalidUrl;
        _ = std.ascii.lowerString(&out.host_buf, host_raw);
        out.host_len = host_raw.len;
    } else try setDomain(&out, host_raw);

    const tail = before_hash[auth_end..];
    if (tail.len == 0) {
        out.path_buf[0] = '/';
        out.path_len = 1;
        return out;
    }

    const q_idx = std.mem.indexOfScalar(u8, tail, '?');
    const raw_path = if (q_idx) |qi| tail[0..qi] else tail;
    if (q_idx) |qi| {
        try setNormalizedQuery(&out, tail[qi + 1 ..]);
    }

    if (raw_path.len == 0) {
        out.path_buf[0] = '/';
        out.path_len = 1;
    } else {
        var slash_buf: [max_path_bytes]u8 = undefined;
        if (raw_path.len > slash_buf.len) return error.UrlTooLong;
        for (raw_path, 0..) |ch, i| {
            slash_buf[i] = if (ch == '\\') '/' else ch;
        }
        try setNormalizedPath(&out, slash_buf[0..raw_path.len]);
    }
    return out;
}

fn parsePort(text: []const u8) UrlError!u16 {
    for (text) |ch| if (!std.ascii.isDigit(ch)) return error.InvalidUrl;
    return std.fmt.parseInt(u16, text, 10) catch error.InvalidUrl;
}

fn setDomain(out: *Url, text: []const u8) UrlError!void {
    var i: usize = 0;
    while (i < text.len) : (i += 1) {
        var c = text[i];
        if (c == '%') {
            if (i + 2 >= text.len) return error.InvalidUrl;
            const hi = hexVal(text[i + 1]) orelse return error.InvalidUrl;
            const lo = hexVal(text[i + 2]) orelse return error.InvalidUrl;
            c = @as(u8, hi) << 4 | lo;
            i += 2;
        }
        switch (c) {
            0...0x20, 0x7f, '#', '%', '/', ':', '<', '>', '?', '@', '[', '\\', ']', '^', '|' => return error.InvalidUrl,
            else => {},
        }
        out.host_buf[out.host_len] = std.ascii.toLower(c);
        out.host_len += 1;
    }
    const domain = out.host();
    if (endsInNumber(domain)) {
        const ip = try parseIpv4(domain);
        const name = std.fmt.bufPrint(&out.host_buf, "{d}.{d}.{d}.{d}", .{ ip >> 24, ip >> 16 & 255, ip >> 8 & 255, ip & 255 }) catch unreachable;
        out.host_len = name.len;
    }
}

fn withoutEnd(text: []const u8) []const u8 {
    return if (std.mem.endsWith(u8, text, ".")) text[0 .. text.len - 1] else text;
}

fn endsInNumber(domain: []const u8) bool {
    const text = withoutEnd(domain);
    const last = text[if (std.mem.lastIndexOfScalar(u8, text, '.')) |dot| dot + 1 else 0..];
    if (last.len == 0) return false;
    for (last) |c| {
        if (!std.ascii.isDigit(c)) break;
    } else return true;
    return parseNumber(last) != null;
}

/// Decimal, octal after a zero, or hexadecimal after `0x`. A number that is too large stays so.
fn parseNumber(text: []const u8) ?u64 {
    if (text.len == 0) return null;
    var base: u8 = 10;
    var digits = text;
    if (std.ascii.startsWithIgnoreCase(text, "0x")) {
        base = 16;
        digits = text[2..];
    } else if (text.len > 1 and text[0] == '0') {
        base = 8;
        digits = text[1..];
    }
    var number: u64 = 0;
    for (digits) |c| number = number *| base +| (std.fmt.charToDigit(c, base) catch return null);
    return number;
}

fn parseIpv4(domain: []const u8) error{InvalidUrl}!u32 {
    var parts = std.mem.splitScalar(u8, withoutEnd(domain), '.');
    var address: u64 = 0;
    var count: u6 = 0;
    while (parts.next()) |part| {
        count += 1;
        if (count > 4) return error.InvalidUrl;
        const number = parseNumber(part) orelse return error.InvalidUrl;
        if (parts.peek() == null) {
            // The last one stands for all bytes that are left.
            const left = 8 * (5 - count);
            if (number >= @as(u64, 1) << left) return error.InvalidUrl;
            return @intCast(address << left | number);
        }
        if (number > 255) return error.InvalidUrl;
        address = address << 8 | number;
    }
    return error.InvalidUrl;
}

fn setNormalizedPath(out: *Url, raw_path: []const u8) UrlError!void {
    var pct_buf: [max_path_bytes * 2]u8 = undefined;
    const pct = try normalizePercentEncoding(raw_path, .path, &pct_buf);
    const norm = try normalizeDotSegments(pct, &out.path_buf);
    out.path_len = norm.len;
}

fn setNormalizedQuery(out: *Url, raw_query: []const u8) UrlError!void {
    out.query_len = raw_query.len;
    out.external_query = if (raw_query.len > out.query_buf.len) raw_query else null;
    if (out.external_query == null) @memcpy(out.query_buf[0..raw_query.len], raw_query);
    out.encode_query = queryNeedsEncoding(raw_query);
    out.has_query = true;
}

fn setNormalizedFragment(out: *Url, raw_frag: []const u8) UrlError!void {
    const norm = try normalizePercentEncoding(raw_frag, .fragment, &out.fragment_buf);
    out.fragment_len = norm.len;
    out.has_fragment = true;
}

const PctContext = enum { path, query, fragment };

fn normalizePercentEncoding(input: []const u8, ctx: PctContext, out: []u8) UrlError![]const u8 {
    var pos: usize = 0;
    var i: usize = 0;
    while (i < input.len) {
        const ch = input[i];
        if (ctx != .query and ch == '%' and i + 2 < input.len) {
            if (hexVal(input[i + 1])) |hi| {
                if (hexVal(input[i + 2])) |lo| {
                    const byte: u8 = (@as(u8, hi) << 4) | @as(u8, lo);
                    if (isRfc3986Unreserved(byte)) {
                        if (pos + 1 > out.len) return error.UrlTooLong;
                        out[pos] = byte;
                        pos += 1;
                    } else {
                        if (pos + 3 > out.len) return error.UrlTooLong;
                        out[pos] = '%';
                        out[pos + 1] = hexUpper(hi);
                        out[pos + 2] = hexUpper(lo);
                        pos += 3;
                    }
                    i += 3;
                    continue;
                }
            }
        }

        if (needsPercentEncode(ch, ctx)) {
            if (pos + 3 > out.len) return error.UrlTooLong;
            out[pos] = '%';
            out[pos + 1] = hexUpper(@truncate(ch >> 4));
            out[pos + 2] = hexUpper(@truncate(ch & 0x0f));
            pos += 3;
        } else {
            if (pos + 1 > out.len) return error.UrlTooLong;
            out[pos] = ch;
            pos += 1;
        }
        i += 1;
    }
    return out[0..pos];
}

fn needsPercentEncode(ch: u8, ctx: PctContext) bool {
    if (ch <= 0x20 or ch >= 0x7f) return true;
    return switch (ctx) {
        .path => ch == '"' or ch == '<' or ch == '>' or ch == '`' or ch == '{' or ch == '}',
        .query => ch == '"' or ch == '<' or ch == '>' or ch == '\'',
        .fragment => ch == '"' or ch == '<' or ch == '>' or ch == '`',
    };
}

fn isRfc3986Unreserved(ch: u8) bool {
    return std.ascii.isAlphanumeric(ch) or ch == '-' or ch == '.' or ch == '_' or ch == '~';
}

fn hexVal(ch: u8) ?u4 {
    return switch (ch) {
        '0'...'9' => @truncate(ch - '0'),
        'a'...'f' => @truncate(ch - 'a' + 10),
        'A'...'F' => @truncate(ch - 'A' + 10),
        else => null,
    };
}

fn hexUpper(nibble: u4) u8 {
    return "0123456789ABCDEF"[nibble];
}

fn trimC0AndSpace(raw: []const u8) []const u8 {
    var start: usize = 0;
    while (start < raw.len and raw[start] <= 0x20) : (start += 1) {}
    var end: usize = raw.len;
    while (end > start and raw[end - 1] <= 0x20) : (end -= 1) {}
    return raw[start..end];
}

fn containsControlBytes(s: []const u8) bool {
    return scan(s, false);
}

fn queryNeedsEncoding(s: []const u8) bool {
    return scan(s, true);
}

// Scan one cache line in two vectors. For a query the four additional
// punctuation bytes are all in the low ASCII range.
fn scan(s: []const u8, comptime query: bool) bool {
    const V = @Vector(32, u8);
    var i: usize = 0;
    while (i + 32 <= s.len) : (i += 32) {
        const v: V = s[i..][0..32].*;
        const flags = if (query)
            (v <= @as(V, @splat(0x20))) | (v >= @as(V, @splat(0x7f))) |
                (v == @as(V, @splat('"'))) | (v == @as(V, @splat(0x27))) |
                (v == @as(V, @splat('<'))) | (v == @as(V, @splat('>')))
        else
            (v < @as(V, @splat(0x20))) | (v == @as(V, @splat(0x7f)));
        if (@reduce(.Or, flags)) return true;
    }
    for (s[i..]) |ch| {
        if (if (query) needsPercentEncode(ch, .query) else ch < 0x20 or ch == 0x7f) return true;
    }
    return false;
}

fn isSlashOrBackslash(ch: u8) bool {
    return ch == '/' or ch == '\\';
}

/// Returns the index of `:` if `s` starts with a valid RFC 3986 / WHATWG scheme prefix
/// (`ALPHA *( ALPHA / DIGIT / "+" / "-" / "." ) ":"`).
fn detectSchemeColon(s: []const u8) ?usize {
    if (s.len == 0 or !std.ascii.isAlphabetic(s[0])) return null;
    for (s[1..], 1..) |ch, i| {
        if (ch == ':') return i;
        if (!std.ascii.isAlphanumeric(ch) and ch != '+' and ch != '-' and ch != '.') {
            return null;
        }
    }
    return null;
}

/// RFC 3986 §5.2.4 / WHATWG dot-segment normalization on a rooted path.
pub fn normalizeDotSegments(input: []const u8, out: []u8) UrlError![]const u8 {
    // Each byte is appended once and can be popped at most once.
    var len: usize = 0;
    var segments = std.mem.splitScalar(u8, if (std.mem.startsWith(u8, input, "/")) input[1..] else input, '/');
    while (segments.next()) |segment| {
        var part = segment;
        if (std.mem.eql(u8, part, "..") or std.mem.eql(u8, part, ".")) {
            if (part.len == 2) len = std.mem.lastIndexOfScalar(u8, out[0..len], '/') orelse 0;
            if (segments.peek() != null) continue;
            part = "";
        }
        if (len + 1 + part.len > out.len) return error.UrlTooLong;
        out[len] = '/';
        len += 1;
        @memcpy(out[len..][0..part.len], part);
        len += part.len;
    }
    return out[0..len];
}

test "network authorities reject forbidden bytes, invalid addresses and malformed ports" {
    for ([_][]const u8{ "http://a%2fb", "http://%xx", "http://a|b", "http://1.2.3.256", "http://1..1", "http://08", "http://[a::b::c]", "http://[x]", "http://a:+4", "http://a:1_2", "http://a:65536" }) |bad| {
        try std.testing.expectError(error.InvalidUrl, Url.parse(bad));
    }
    const parsed = try Url.parse("http://0177.0x0.1./a//b/../c?x=a b%2f");
    var buf: [128]u8 = undefined;
    try std.testing.expectEqualStrings("http://127.0.0.1/a//c?x=a%20b%2f", try parsed.formatHref(&buf));
}

test "url resolution covers absolute scheme-relative root path query fragment and base href" {
    var buf: [8192]u8 = undefined;
    const doc = try Url.parse("HTTPS://Example.COM:443/docs/v1/guide.html?lang=en#intro");

    // Default port stripped, scheme & host lowercased.
    try std.testing.expectEqualStrings("https://example.com", try doc.formatOrigin(&buf));
    try std.testing.expectEqualStrings("https://example.com/docs/v1/guide.html?lang=en", try doc.formatHref(&buf));
    try std.testing.expectEqualStrings("https://example.com/docs/v1/guide.html?lang=en#intro", try doc.formatHrefWithFragment(&buf));

    // Scheme-relative
    const sr = try doc.resolve("//CDN.Example.COM:443/assets/app.js");
    try std.testing.expectEqualStrings("https://cdn.example.com/assets/app.js", try sr.formatHref(&buf));

    // Root-relative
    const rr = try doc.resolve("/assets/style.css");
    try std.testing.expectEqualStrings("https://example.com/assets/style.css", try rr.formatHref(&buf));

    // Path-relative with dot segments & percent-encoded dots
    const pr1 = try doc.resolve("../img/logo.png");
    try std.testing.expectEqualStrings("https://example.com/docs/img/logo.png", try pr1.formatHref(&buf));

    const pr2 = try doc.resolve("page.html");
    try std.testing.expectEqualStrings("https://example.com/docs/v1/page.html", try pr2.formatHref(&buf));

    const pr3 = try doc.resolve("%2e%2e/%2e/a%2fb/%7euser/hello world.txt");
    try std.testing.expectEqualStrings("https://example.com/docs/a%2Fb/~user/hello%20world.txt", try pr3.formatHref(&buf));

    // Query-only preserves path, replaces query
    const qo = try doc.resolve("?q=1&p=2");
    try std.testing.expectEqualStrings("https://example.com/docs/v1/guide.html?q=1&p=2", try qo.formatHref(&buf));

    // Fragment-only preserves path & query, updates fragment
    const fo = try doc.resolve("#sec");
    try std.testing.expectEqualStrings("https://example.com/docs/v1/guide.html?lang=en#sec", try fo.formatHrefWithFragment(&buf));

    // <base href> resolution
    const with_base = try Url.resolveWithBaseHref(&doc, "/static/v2/", "img/hero.jpg");
    try std.testing.expectEqualStrings("https://example.com/static/v2/img/hero.jpg", try with_base.formatHref(&buf));

    const with_abs_base = try Url.resolveWithBaseHref(&doc, "http://127.0.0.1:80/app/", "../api/data");
    try std.testing.expectEqualStrings("http://127.0.0.1/api/data", try with_abs_base.formatHref(&buf));
}

test "a long url is kept whole and one that is too long is refused" {
    const alloc = std.testing.allocator;
    const buf = try alloc.alloc(u8, max_url_bytes);
    defer alloc.free(buf);
    const storage = try alloc.alloc(u8, max_url_bytes + 1);
    defer alloc.free(storage);
    const site = "https://example.com";
    const prefix = site ++ "/?";
    @memcpy(storage[0..prefix.len], prefix);
    @memset(storage[prefix.len..], 'x');
    const long = storage[0..max_url_bytes];
    const doc = try Url.parse(long);
    try std.testing.expectEqualStrings(long, try doc.formatHref(buf));
    const base = try Url.parse(site);
    const resolved = try base.resolve(long[site.len..]);
    try std.testing.expectEqualStrings(long, try resolved.formatHref(buf));
    try std.testing.expectError(error.UrlTooLong, Url.parse(storage));
    try std.testing.expectError(error.UrlTooLong, doc.resolve(storage));

    // Such a referrer is cut down to its origin, a shorter one is not.
    try std.testing.expectEqualStrings(site ++ "/", (try computeReferer(&doc, &doc, buf)).?);
    const shorter = try Url.parse(long[0..max_referer_bytes]);
    try std.testing.expectEqualStrings(long[0..max_referer_bytes], (try computeReferer(&shorter, &doc, buf)).?);
}

test "url resolver fails closed on non-network schemes control chars and userinfo" {
    const base = try Url.parse("https://example.com/dir/index.html");

    const bad_schemes = [_][]const u8{
        "javascript:alert(1)",
        "JavaScript:void(0)",
        "file:///etc/passwd",
        "data:image/png;base64,iVBORw0KGgo=",
        "blob:https://example.com/abc",
        "ftp://example.com/file.txt",
        "mailto:user@example.com",
    };
    for (bad_schemes) |s| {
        try std.testing.expectError(error.UnsupportedScheme, Url.parse(s));
        try std.testing.expectError(error.UnsupportedScheme, base.resolve(s));
        try std.testing.expectError(error.UnsupportedScheme, Url.resolveWithBaseHref(&base, s, "a.png"));
    }

    // Control characters and embedded userinfo rejected
    try std.testing.expectError(error.InvalidUrl, Url.parse("http://example.com/a\r\nX-Evil: 1"));
    try std.testing.expectError(error.InvalidUrl, base.resolve("next\nheader"));
    try std.testing.expectError(error.InvalidUrl, Url.parse("https://user:pass@example.com/"));
}

test "computeReferer enforces strict-origin-when-cross-origin and strips https-to-http downgrade" {
    var buf: [8192]u8 = undefined;
    const https_doc = try Url.parse("https://app.example.com/account/settings?tab=1#top");
    const same_origin = try Url.parse("https://app.example.com/api/profile");
    const cross_https = try Url.parse("https://cdn.other.com/img.png");
    const downgrade_http = try Url.parse("http://cdn.other.com/img.png");
    const http_doc = try Url.parse("http://127.0.0.1:8080/page?a=1");
    const cross_http = try Url.parse("http://127.0.0.1:9090/asset.css");

    // Same-origin: full URL without fragment
    const r_same = (try computeReferer(&https_doc, &same_origin, &buf)).?;
    try std.testing.expectEqualStrings("https://app.example.com/account/settings?tab=1", r_same);

    // Cross-origin HTTPS -> HTTPS: origin-only with trailing slash
    const r_cross = (try computeReferer(&https_doc, &cross_https, &buf)).?;
    try std.testing.expectEqualStrings("https://app.example.com/", r_cross);

    // Downgrade HTTPS -> HTTP: stripped completely (null)
    try std.testing.expect((try computeReferer(&https_doc, &downgrade_http, &buf)) == null);

    // Cross-origin HTTP -> HTTP (different port = cross-origin): origin-only
    const r_http_cross = (try computeReferer(&http_doc, &cross_http, &buf)).?;
    try std.testing.expectEqualStrings("http://127.0.0.1:8080/", r_http_cross);
}
