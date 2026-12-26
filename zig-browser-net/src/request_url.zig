const std = @import("std");
const http1_exchange = @import("http1_exchange.zig");
const url_mod = @import("url.zig");

const writeHostHeader = http1_exchange.writeHostHeader;

pub const max_url_bytes: usize = url_mod.max_url_bytes;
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
    path_buf: [max_path_bytes]u8 = @splat(0),
    path_len: usize = 0,

    pub fn host(self: *const ParsedUrl) []const u8 {
        return self.host_buf[0..self.host_len];
    }

    pub fn path(self: *const ParsedUrl) []const u8 {
        return self.path_buf[0..self.path_len];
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

    pub fn parse(raw: []const u8) !ParsedUrl {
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
        if (tail.len == 0) {
            out.path_buf[0] = '/';
            out.path_len = 1;
        } else if (tail[0] == '?') {
            // Query with no explicit path -> implicit '/' prefix.
            if (1 + tail.len > max_path_bytes) return error.UrlTooLong;
            out.path_buf[0] = '/';
            @memcpy(out.path_buf[1 .. 1 + tail.len], tail);
            out.path_len = 1 + tail.len;
        } else {
            if (tail.len > max_path_bytes) return error.UrlTooLong;
            @memcpy(out.path_buf[0..tail.len], tail);
            out.path_len = tail.len;
        }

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

    pub fn resolveLocation(base: *const ParsedUrl, loc_raw: []const u8) !ParsedUrl {
        const loc = std.mem.trim(u8, loc_raw, " \t\r\n");
        if (loc.len == 0) return error.InvalidRedirectLocation;
        if (std.mem.startsWith(u8, loc, "http://") or std.mem.startsWith(u8, loc, "https://")) {
            return ParsedUrl.parse(loc);
        }
        if (std.mem.startsWith(u8, loc, "//")) {
            var tmp: [max_url_bytes]u8 = undefined;
            const prefix = if (base.scheme == .https) "https:" else "http:";
            if (prefix.len + loc.len > tmp.len) return error.UrlTooLong;
            @memcpy(tmp[0..prefix.len], prefix);
            @memcpy(tmp[prefix.len .. prefix.len + loc.len], loc);
            return ParsedUrl.parse(tmp[0 .. prefix.len + loc.len]);
        }
        var next = base.*;
        const clean = if (std.mem.indexOfScalar(u8, loc, '#')) |h| loc[0..h] else loc;
        if (clean.len == 0) return next;
        if (breaksRequestLine(clean)) return error.InvalidRedirectLocation;

        // Query-only reference: preserve base path without old query, append new query.
        if (clean[0] == '?') {
            const base_path_only = base.pathWithoutQuery();
            if (base_path_only.len + clean.len > max_path_bytes) return error.UrlTooLong;
            @memcpy(next.path_buf[0..base_path_only.len], base_path_only);
            @memcpy(next.path_buf[base_path_only.len .. base_path_only.len + clean.len], clean);
            next.path_len = base_path_only.len + clean.len;
            return next;
        }

        // Split relative reference into path part and optional ?query part.
        const q_idx = std.mem.indexOfScalar(u8, clean, '?');
        const ref_path = if (q_idx) |qi| clean[0..qi] else clean;
        const ref_query = if (q_idx) |qi| clean[qi..] else "";

        var merged: [max_path_bytes]u8 = undefined;
        var merged_len: usize = 0;

        if (ref_path[0] == '/') {
            if (ref_path.len > merged.len) return error.UrlTooLong;
            @memcpy(merged[0..ref_path.len], ref_path);
            merged_len = ref_path.len;
        } else {
            const base_path_only = base.pathWithoutQuery();
            const dir_end = if (std.mem.lastIndexOfScalar(u8, base_path_only, '/')) |s| s + 1 else 1;
            if (dir_end + ref_path.len > merged.len) return error.UrlTooLong;
            @memcpy(merged[0..dir_end], base_path_only[0..dir_end]);
            @memcpy(merged[dir_end .. dir_end + ref_path.len], ref_path);
            merged_len = dir_end + ref_path.len;
        }

        var norm_buf: [max_path_bytes]u8 = undefined;
        const norm_path = try normalizeDotSegments(merged[0..merged_len], &norm_buf);
        if (norm_path.len + ref_query.len > max_path_bytes) return error.UrlTooLong;
        @memcpy(next.path_buf[0..norm_path.len], norm_path);
        @memcpy(next.path_buf[norm_path.len .. norm_path.len + ref_query.len], ref_query);
        next.path_len = norm_path.len + ref_query.len;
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
    const u_query = try ParsedUrl.parse("http://127.0.0.1:8080?x=1");
    try std.testing.expectEqualStrings("127.0.0.1", u_query.host());
    try std.testing.expectEqual(@as(u16, 8080), u_query.port);
    try std.testing.expectEqualStrings("/?x=1", u_query.path());
    try std.testing.expectEqualStrings("/", u_query.pathWithoutQuery());

    const base = try ParsedUrl.parse("http://127.0.0.1/catalog/items?page=1");
    const q_redir = try base.resolveLocation("?page=2");
    try std.testing.expectEqualStrings("/catalog/items?page=2", q_redir.path());

    const dot_redir = try base.resolveLocation("../other/./list?sort=asc");
    try std.testing.expectEqualStrings("/other/list?sort=asc", dot_redir.path());

    // IPv6 Host header brackets
    const u_v6_port = try ParsedUrl.parse("http://[::1]:8080/");
    var hbuf: [64]u8 = undefined;
    var hw: std.Io.Writer = .fixed(&hbuf);
    try writeHostHeader(&hw, &u_v6_port);
    try std.testing.expectEqualStrings("Host: [::1]:8080\r\n", hw.buffered());

    const u_v6_def = try ParsedUrl.parse("https://[::1]/");
    var hw2: std.Io.Writer = .fixed(&hbuf);
    try writeHostHeader(&hw2, &u_v6_def);
    try std.testing.expectEqualStrings("Host: [::1]\r\n", hw2.buffered());
}

test "an address that could add lines to the request is refused" {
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
        try std.testing.expectError(error.InvalidUrl, ParsedUrl.parse(raw));
    }
    const base = try ParsedUrl.parse(" http://127.0.0.1/a#not sent\r\n");
    try std.testing.expectEqualStrings("/a", base.path());
    for ([_][]const u8{ "/a b", "b\tc", "?a\x01b", "//127.0.0.1/a b" }) |raw| {
        errdefer std.debug.print("location: {s}\n", .{raw});
        if (base.resolveLocation(raw)) |_| return error.TestUnexpectedResult else |_| {}
    }
}
