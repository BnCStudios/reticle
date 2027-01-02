const std = @import("std");
const net = @import("net");

pub const max_url_bytes: usize = net.url.max_url_bytes;
pub const max_host_bytes: usize = 256;
/// The path and the query.
pub const max_path_bytes: usize = max_url_bytes;

pub const Scheme = enum {
    http,
    https,

    pub fn defaultPort(self: Scheme) u16 {
        return switch (self) {
            .http => 80,
            .https => 443,
        };
    }
};

pub const ParsedUrl = struct {
    scheme: Scheme = .http,
    host_buf: [max_host_bytes]u8 = @splat(0),
    host_len: usize = 0,
    port: u16 = 80,
    target: []const u8 = "",

    pub fn host(self: *const ParsedUrl) []const u8 {
        return self.host_buf[0..self.host_len];
    }

    pub fn path(self: *const ParsedUrl) []const u8 {
        return self.target;
    }

    /// Returns only the path component without any `?query` suffix.
    pub fn pathWithoutQuery(self: *const ParsedUrl) []const u8 {
        const p = self.path();
        return if (std.mem.indexOfScalar(u8, p, '?')) |q| p[0..q] else p;
    }

    pub fn isIpv6Literal(self: *const ParsedUrl) bool {
        return std.mem.indexOfScalar(u8, self.host(), ':') != null;
    }

    pub fn sameOrigin(self: *const ParsedUrl, other: *const ParsedUrl) bool {
        return self.scheme == other.scheme and
            self.port == other.port and
            std.ascii.eqlIgnoreCase(self.host(), other.host());
    }

    pub fn formatOrigin(self: *const ParsedUrl, out: []u8) ![]const u8 {
        var w: std.Io.Writer = .fixed(out);
        const scheme_name = if (self.scheme == .https) "https" else "http";
        const is_v6 = self.isIpv6Literal();
        if (self.port == self.scheme.defaultPort()) {
            if (is_v6) {
                try w.print("{s}://[{s}]", .{ scheme_name, self.host() });
            } else {
                try w.print("{s}://{s}", .{ scheme_name, self.host() });
            }
        } else {
            if (is_v6) {
                try w.print("{s}://[{s}]:{d}", .{ scheme_name, self.host(), self.port });
            } else {
                try w.print("{s}://{s}:{d}", .{ scheme_name, self.host(), self.port });
            }
        }
        return w.buffered();
    }

    pub fn formatCanonicalUrl(self: *const ParsedUrl, out: []u8) ![]const u8 {
        const origin = try self.formatOrigin(out);
        const p = self.path();
        if (origin.len + p.len > out.len) return error.UrlTooLong;
        @memcpy(out[origin.len .. origin.len + p.len], p);
        return out[0 .. origin.len + p.len];
    }

    pub fn canonicalAlloc(self: *const ParsedUrl, allocator: std.mem.Allocator) ![]u8 {
        var buf: [max_host_bytes + 32]u8 = undefined;
        const origin = try self.formatOrigin(&buf);
        if (origin.len + self.target.len > max_url_bytes) return error.UrlTooLong;
        return std.mem.concat(allocator, u8, &.{ origin, self.target });
    }

    /// The target and redirect temporaries live in the caller's request arena.
    pub fn parse(arena: std.mem.Allocator, raw: []const u8) !ParsedUrl {
        const s = std.mem.trim(u8, raw, " \t\r\n");
        var out: ParsedUrl = .{};
        var rest: []const u8 = undefined;
        if (std.mem.startsWith(u8, s, "https://")) {
            out.scheme = .https;
            out.port = 443;
            rest = s["https://".len..];
        } else if (std.mem.startsWith(u8, s, "http://")) {
            out.scheme = .http;
            out.port = 80;
            rest = s["http://".len..];
        } else {
            return error.UnsupportedScheme;
        }

        // Strip fragment
        if (std.mem.indexOfScalar(u8, rest, '#')) |hash| {
            rest = rest[0..hash];
        }
        if (breaksRequestLine(rest)) return error.InvalidUrl;

        // Authority ends at the earliest of '/' or '?'.
        const slash = std.mem.indexOfScalar(u8, rest, '/');
        const qmark = std.mem.indexOfScalar(u8, rest, '?');
        const auth_end: usize = blk: {
            if (slash) |si| {
                if (qmark) |qi| break :blk @min(si, qi);
                break :blk si;
            }
            if (qmark) |qi| break :blk qi;
            break :blk rest.len;
        };

        const authority = rest[0..auth_end];
        if (authority.len == 0) return error.InvalidUrl;

        const tail = rest[auth_end..];
        if (s.len > max_url_bytes) return error.UrlTooLong;
        out.target = if (tail.len == 0) "/" else if (tail[0] == '?')
            try std.mem.concat(arena, u8, &.{ "/", tail })
        else
            try arena.dupe(u8, tail);

        // Parse host[:port], supporting bracketed IPv6 [::1]:8080
        var h_slice: []const u8 = authority;
        if (authority[0] == '[') {
            const close = std.mem.indexOfScalar(u8, authority, ']') orelse return error.InvalidUrl;
            h_slice = authority[1..close];
            if (close + 1 < authority.len) {
                if (authority[close + 1] != ':') return error.InvalidUrl;
                out.port = std.fmt.parseInt(u16, authority[close + 2 ..], 10) catch return error.InvalidUrl;
            }
        } else if (std.mem.lastIndexOfScalar(u8, authority, ':')) |colon| {
            h_slice = authority[0..colon];
            out.port = std.fmt.parseInt(u16, authority[colon + 1 ..], 10) catch return error.InvalidUrl;
        }

        if (h_slice.len == 0 or h_slice.len > max_host_bytes or out.port == 0) return error.InvalidUrl;
        @memcpy(out.host_buf[0..h_slice.len], h_slice);
        out.host_len = h_slice.len;
        return out;
    }

    pub fn resolveLocation(base: *const ParsedUrl, arena: std.mem.Allocator, loc_raw: []const u8) !ParsedUrl {
        const loc = std.mem.trim(u8, loc_raw, " \t\r\n");
        if (loc.len == 0) return error.InvalidRedirectLocation;
        if (std.mem.startsWith(u8, loc, "http://") or std.mem.startsWith(u8, loc, "https://")) {
            return ParsedUrl.parse(arena, loc);
        }
        if (std.mem.startsWith(u8, loc, "//")) {
            const prefix = if (base.scheme == .https) "https:" else "http:";
            if (prefix.len + loc.len > max_url_bytes) return error.UrlTooLong;
            return ParsedUrl.parse(arena, try std.mem.concat(arena, u8, &.{ prefix, loc }));
        }
        var next = base.*;
        const clean = if (std.mem.indexOfScalar(u8, loc, '#')) |h| loc[0..h] else loc;
        if (clean.len == 0) return next;
        if (breaksRequestLine(clean)) return error.InvalidRedirectLocation;

        // Query-only reference: preserve base path without old query, append new query.
        if (clean[0] == '?') {
            const base_path_only = base.pathWithoutQuery();
            if (base_path_only.len + clean.len > max_path_bytes) return error.UrlTooLong;
            next.target = try std.mem.concat(arena, u8, &.{ base_path_only, clean });
            return next;
        }

        // Split relative reference into path part and optional ?query part.
        const q_idx = std.mem.indexOfScalar(u8, clean, '?');
        const ref_path = if (q_idx) |qi| clean[0..qi] else clean;
        const ref_query = if (q_idx) |qi| clean[qi..] else "";

        const path_only = base.pathWithoutQuery();
        const dir_len = if (ref_path[0] == '/') 0 else (std.mem.lastIndexOfScalar(u8, path_only, '/') orelse 0) + 1;
        if (dir_len + clean.len > max_path_bytes) return error.UrlTooLong;
        const merged = try std.mem.concat(arena, u8, &.{ path_only[0..dir_len], ref_path });
        const buf = try arena.alloc(u8, merged.len + ref_query.len);
        const normalized = try normalizeDotSegments(merged, buf);
        @memcpy(buf[normalized.len..][0..ref_query.len], ref_query);
        next.target = buf[0 .. normalized.len + ref_query.len];
        return next;
    }
};

/// RFC 3986 §5.2.4 dot-segment normalization on a rooted path.
fn normalizeDotSegments(input: []const u8, out: []u8) ![]const u8 {
    var seg_starts: [128]usize = undefined;
    var seg_lens: [128]usize = undefined;
    var seg_count: usize = 0;

    const trailing_slash = input.len > 1 and input[input.len - 1] == '/';
    var it = std.mem.splitScalar(u8, input, '/');
    var last_was_dot = false;
    while (it.next()) |seg| {
        if (seg.len == 0) continue;
        if (std.mem.eql(u8, seg, ".")) {
            last_was_dot = true;
            continue;
        }
        if (std.mem.eql(u8, seg, "..")) {
            if (seg_count > 0) seg_count -= 1;
            last_was_dot = true;
            continue;
        }
        last_was_dot = false;
        if (seg_count >= seg_starts.len) return error.UrlTooLong;
        const offset = @intFromPtr(seg.ptr) - @intFromPtr(input.ptr);
        seg_starts[seg_count] = offset;
        seg_lens[seg_count] = seg.len;
        seg_count += 1;
    }

    var pos: usize = 0;
    if (seg_count == 0) {
        if (out.len < 1) return error.UrlTooLong;
        out[0] = '/';
        return out[0..1];
    }

    var i: usize = 0;
    while (i < seg_count) : (i += 1) {
        const s = input[seg_starts[i] .. seg_starts[i] + seg_lens[i]];
        if (pos + 1 + s.len > out.len) return error.UrlTooLong;
        out[pos] = '/';
        pos += 1;
        @memcpy(out[pos .. pos + s.len], s);
        pos += s.len;
    }
    if (trailing_slash or last_was_dot) {
        if (pos + 1 > out.len) return error.UrlTooLong;
        out[pos] = '/';
        pos += 1;
    }
    return out[0..pos];
}

/// The host and path are written into the request as they are, so a space or a control
/// character in them could end the request line and add header lines.
fn breaksRequestLine(s: []const u8) bool {
    for (s) |ch| {
        if (ch <= ' ' or ch == 0x7f) return true;
    }
    return false;
}

test "url parsing handles query without slash ipv6 host brackets and query-only redirects" {
    var scratch = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer scratch.deinit();
    const arena = scratch.allocator();
    const u_query = try ParsedUrl.parse(arena, "http://127.0.0.1:8080?x=1");
    try std.testing.expectEqualStrings("127.0.0.1", u_query.host());
    try std.testing.expectEqual(@as(u16, 8080), u_query.port);
    try std.testing.expectEqualStrings("/?x=1", u_query.path());
    try std.testing.expectEqualStrings("/", u_query.pathWithoutQuery());

    const base = try ParsedUrl.parse(arena, "http://127.0.0.1/catalog/items?page=1");
    const q_redir = try base.resolveLocation(arena, "?page=2");
    try std.testing.expectEqualStrings("/catalog/items?page=2", q_redir.path());

    const dot_redir = try base.resolveLocation(arena, "../other/./list?sort=asc");
    try std.testing.expectEqualStrings("/other/list?sort=asc", dot_redir.path());

    // An IPv6 address keeps its brackets, and a default port is left out.
    var buf: [64]u8 = undefined;
    const with_port = try ParsedUrl.parse(arena, "http://[::1]:8080/");
    try std.testing.expectEqualStrings("http://[::1]:8080/", try with_port.formatCanonicalUrl(&buf));
    const without_port = try ParsedUrl.parse(arena, "https://[::1]:443/");
    try std.testing.expectEqualStrings("https://[::1]/", try without_port.formatCanonicalUrl(&buf));
}

test "an address that could add lines to the request is refused" {
    var scratch = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer scratch.deinit();
    const arena = scratch.allocator();
    for ([_][]const u8{
        "http://127.0.0.1/z HTTP/1.1\r\nX-Injected: yes\r\nX-Rest:",
        "http://127.0.0.1/a b",
        "http://127.0.0.1/a?b\tc",
        "http://127.0.0.1/\x00",
        "http://127.0.0.1/\x7f",
        "http://127.0.0.1\r\nX-Injected: yes",
        "http://127.0.0.1?\nb",
    }) |raw| {
        errdefer std.debug.print("url: {s}\n", .{raw});
        try std.testing.expectError(error.InvalidUrl, ParsedUrl.parse(arena, raw));
    }
    const base = try ParsedUrl.parse(arena, " http://127.0.0.1/a#not sent\r\n");
    try std.testing.expectEqualStrings("/a", base.path());
    for ([_][]const u8{ "/a b", "b\tc", "?a\x01b", "//127.0.0.1/a b" }) |raw| {
        errdefer std.debug.print("location: {s}\n", .{raw});
        if (base.resolveLocation(arena, raw)) |_| return error.TestUnexpectedResult else |_| {}
    }
}
