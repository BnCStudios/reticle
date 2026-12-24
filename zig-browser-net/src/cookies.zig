const std = @import("std");
const assert = std.debug.assert;

pub const max_cookies: usize = 64;
pub const max_name_bytes: usize = 64;
pub const max_value_bytes: usize = 256;
pub const max_domain_bytes: usize = 128;
pub const max_path_bytes: usize = 128;

pub const SameSite = enum(u8) {
    strict,
    lax,
    none,
};

pub const Cookie = struct {
    in_use: bool = false,
    name_buf: [max_name_bytes]u8 = @splat(0),
    name_len: u8 = 0,
    val_buf: [max_value_bytes]u8 = @splat(0),
    val_len: u16 = 0,
    domain_buf: [max_domain_bytes]u8 = @splat(0),
    domain_len: u8 = 0,
    host_only: bool = true,
    path_buf: [max_path_bytes]u8 = @splat(0),
    path_len: u8 = 0,
    has_expiry: bool = false,
    expires_at: i64 = 0,
    secure: bool = false,
    http_only: bool = false,
    same_site: SameSite = .lax,
    last_used_tick: u64 = 0,

    pub fn name(self: *const Cookie) []const u8 {
        return self.name_buf[0..self.name_len];
    }

    pub fn value(self: *const Cookie) []const u8 {
        return self.val_buf[0..self.val_len];
    }

    pub fn domain(self: *const Cookie) []const u8 {
        return self.domain_buf[0..self.domain_len];
    }

    pub fn path(self: *const Cookie) []const u8 {
        return self.path_buf[0..self.path_len];
    }
};

pub const CookieJar = struct {
    entries: [max_cookies]Cookie = @splat(.{}),
    count: usize = 0,
    tick: u64 = 0,

    pub fn init() CookieJar {
        return .{};
    }

    fn pruneExpired(self: *CookieJar, now_sec: i64) void {
        for (&self.entries) |*e| {
            if (!e.in_use) continue;
            if (e.has_expiry and now_sec >= e.expires_at) {
                e.in_use = false;
                self.count -= 1;
            }
        }
    }

    pub fn storeSetCookie(
        self: *CookieJar,
        origin_host: []const u8,
        origin_path: []const u8,
        is_https: bool,
        set_cookie_header: []const u8,
        now_sec: i64,
    ) bool {
        var parts = std.mem.splitScalar(u8, set_cookie_header, ';');
        const pair = std.mem.trim(u8, parts.next() orelse return false, " \t\r\n");
        const eq = std.mem.indexOfScalar(u8, pair, '=') orelse return false;
        const raw_name = std.mem.trim(u8, pair[0..eq], " \t");
        const raw_val = std.mem.trim(u8, pair[eq + 1 ..], " \t");
        if (raw_name.len == 0 or raw_name.len > max_name_bytes or raw_val.len > max_value_bytes) {
            return false;
        }

        var c: Cookie = .{ .in_use = true };
        @memcpy(c.name_buf[0..raw_name.len], raw_name);
        c.name_len = @intCast(raw_name.len);
        @memcpy(c.val_buf[0..raw_val.len], raw_val);
        c.val_len = @intCast(raw_val.len);

        var host_lower: [max_domain_bytes]u8 = @splat(0);
        if (origin_host.len == 0 or origin_host.len > max_domain_bytes) return false;
        for (origin_host, 0..) |ch, i| host_lower[i] = std.ascii.toLower(ch);
        const host_norm = host_lower[0..origin_host.len];
        @memcpy(c.domain_buf[0..host_norm.len], host_norm);
        c.domain_len = @intCast(host_norm.len);
        c.host_only = true;

        const def_path = defaultCookiePath(origin_path);
        const dp_len = @min(def_path.len, max_path_bytes);
        @memcpy(c.path_buf[0..dp_len], def_path[0..dp_len]);
        c.path_len = @intCast(dp_len);

        var delete_now = false;

        while (parts.next()) |attr_raw| {
            const attr = std.mem.trim(u8, attr_raw, " \t\r\n");
            if (attr.len == 0) continue;
            if (std.mem.indexOfScalar(u8, attr, '=')) |aeq| {
                const k = std.mem.trim(u8, attr[0..aeq], " \t");
                const v = std.mem.trim(u8, attr[aeq + 1 ..], " \t");
                if (std.ascii.eqlIgnoreCase(k, "Domain")) {
                    const dom_trimmed = if (v.len > 0 and v[0] == '.') v[1..] else v;
                    if (dom_trimmed.len == 0 or dom_trimmed.len > max_domain_bytes) return false;
                    var dom_low: [max_domain_bytes]u8 = @splat(0);
                    for (dom_trimmed, 0..) |ch, i| dom_low[i] = std.ascii.toLower(ch);
                    const dom_slice = dom_low[0..dom_trimmed.len];
                    if (!domainMatches(host_norm, dom_slice, false)) return false;
                    @memcpy(c.domain_buf[0..dom_slice.len], dom_slice);
                    c.domain_len = @intCast(dom_slice.len);
                    c.host_only = false;
                } else if (std.ascii.eqlIgnoreCase(k, "Path")) {
                    if (v.len > 0 and v[0] == '/' and v.len <= max_path_bytes) {
                        @memcpy(c.path_buf[0..v.len], v);
                        c.path_len = @intCast(v.len);
                    }
                } else if (std.ascii.eqlIgnoreCase(k, "Max-Age")) {
                    const secs = parseMaxAgeSaturating(v) orelse continue;
                    c.has_expiry = true;
                    if (secs <= 0) {
                        delete_now = true;
                    } else {
                        c.expires_at = now_sec +| secs;
                    }
                } else if (std.ascii.eqlIgnoreCase(k, "SameSite")) {
                    if (std.ascii.eqlIgnoreCase(v, "Strict")) {
                        c.same_site = .strict;
                    } else if (std.ascii.eqlIgnoreCase(v, "None")) {
                        c.same_site = .none;
                    } else {
                        c.same_site = .lax;
                    }
                }
            } else {
                if (std.ascii.eqlIgnoreCase(attr, "Secure")) {
                    c.secure = true;
                } else if (std.ascii.eqlIgnoreCase(attr, "HttpOnly")) {
                    c.http_only = true;
                }
            }
        }

        if (c.same_site == .none and !c.secure) return false;
        _ = is_https;

        var existing_idx: ?usize = null;
        for (&self.entries, 0..) |*e, idx| {
            if (!e.in_use) continue;
            if (std.mem.eql(u8, e.name(), c.name()) and
                std.mem.eql(u8, e.domain(), c.domain()) and
                std.mem.eql(u8, e.path(), c.path()))
            {
                existing_idx = idx;
                break;
            }
        }

        if (delete_now) {
            if (existing_idx) |idx| {
                self.entries[idx].in_use = false;
                self.count -= 1;
            }
            return true;
        }

        self.tick += 1;
        c.last_used_tick = self.tick;

        if (existing_idx) |idx| {
            self.entries[idx] = c;
            return true;
        }

        // Reclaim expired entries before evicting any live cookie by LRU.
        self.pruneExpired(now_sec);

        var target_idx: usize = 0;
        var found_free = false;
        var oldest_tick: u64 = std.math.maxInt(u64);
        for (&self.entries, 0..) |*e, idx| {
            if (!e.in_use) {
                target_idx = idx;
                found_free = true;
                break;
            }
            if (e.last_used_tick < oldest_tick) {
                oldest_tick = e.last_used_tick;
                target_idx = idx;
            }
        }

        self.entries[target_idx] = c;
        if (found_free) self.count += 1;
        assert(self.count <= max_cookies);
        return true;
    }

    pub fn buildCookieHeader(
        self: *CookieJar,
        req_host: []const u8,
        req_path: []const u8,
        is_https: bool,
        is_same_site: bool,
        is_top_level_safe_nav: bool,
        now_sec: i64,
        out: []u8,
    ) []const u8 {
        if (req_host.len == 0 or req_host.len > max_domain_bytes) return "";
        var host_low: [max_domain_bytes]u8 = @splat(0);
        for (req_host, 0..) |ch, i| host_low[i] = std.ascii.toLower(ch);
        const host_norm = host_low[0..req_host.len];

        var pos: usize = 0;
        for (&self.entries) |*e| {
            if (!e.in_use) continue;
            if (e.has_expiry and now_sec >= e.expires_at) {
                e.in_use = false;
                self.count -= 1;
                continue;
            }
            if (e.secure and !is_https) continue;
            if (!domainMatches(host_norm, e.domain(), e.host_only)) continue;
            if (!pathMatches(req_path, e.path())) continue;

            if (!is_same_site) {
                switch (e.same_site) {
                    .strict => continue,
                    .lax => if (!is_top_level_safe_nav) continue,
                    .none => if (!e.secure or !is_https) continue,
                }
            }

            const sep_len: usize = if (pos > 0) 2 else 0;
            const pair_len = e.name().len + 1 + e.value().len;
            if (pos + sep_len + pair_len > out.len) break;
            if (sep_len == 2) {
                out[pos] = ';';
                out[pos + 1] = ' ';
                pos += 2;
            }
            @memcpy(out[pos .. pos + e.name().len], e.name());
            pos += e.name().len;
            out[pos] = '=';
            pos += 1;
            @memcpy(out[pos .. pos + e.value().len], e.value());
            pos += e.value().len;

            self.tick += 1;
            e.last_used_tick = self.tick;
        }
        return out[0..pos];
    }
};

fn parseMaxAgeSaturating(v: []const u8) ?i64 {
    if (v.len == 0) return null;
    const is_neg = v[0] == '-';
    const digits = if (is_neg) v[1..] else v;
    if (digits.len == 0) return null;
    for (digits) |ch| {
        if (!std.ascii.isDigit(ch)) return null;
    }
    return std.fmt.parseInt(i64, v, 10) catch |err| switch (err) {
        error.Overflow => if (is_neg) std.math.minInt(i64) else std.math.maxInt(i64),
        error.InvalidCharacter => null,
    };
}

fn defaultCookiePath(origin_path: []const u8) []const u8 {
    if (origin_path.len == 0 or origin_path[0] != '/') return "/";
    const last_slash = std.mem.lastIndexOfScalar(u8, origin_path, '/') orelse return "/";
    if (last_slash == 0) return "/";
    return origin_path[0..last_slash];
}

fn domainMatches(req_host: []const u8, cookie_domain: []const u8, host_only: bool) bool {
    if (std.mem.eql(u8, req_host, cookie_domain)) return true;
    if (host_only) return false;
    if (req_host.len <= cookie_domain.len) return false;
    if (!std.mem.endsWith(u8, req_host, cookie_domain)) return false;
    return req_host[req_host.len - cookie_domain.len - 1] == '.';
}

fn pathMatches(req_path: []const u8, cookie_path: []const u8) bool {
    if (std.mem.eql(u8, req_path, cookie_path)) return true;
    if (!std.mem.startsWith(u8, req_path, cookie_path)) return false;
    if (cookie_path[cookie_path.len - 1] == '/') return true;
    return req_path[cookie_path.len] == '/';
}

test "cookie jar enforces domain isolation secure samesite max-age and lru eviction" {
    var jar = CookieJar.init();
    var buf: [512]u8 = undefined;

    try std.testing.expect(jar.storeSetCookie("app.example.com", "/auth/login", true, "sid=abc123; Path=/; HttpOnly; SameSite=Strict", 100));
    try std.testing.expect(jar.storeSetCookie("app.example.com", "/auth/login", true, "sec=top; Domain=.example.com; Path=/; Secure; SameSite=None; Max-Age=60", 100));
    try std.testing.expect(!jar.storeSetCookie("app.example.com", "/", true, "evil=1; Domain=other.com", 100));
    try std.testing.expect(!jar.storeSetCookie("app.example.com", "/", true, "bad=1; SameSite=None", 100));

    const h1 = jar.buildCookieHeader("app.example.com", "/dashboard", true, true, true, 110, &buf);
    try std.testing.expectEqualStrings("sid=abc123; sec=top", h1);

    const h2 = jar.buildCookieHeader("app.example.com", "/dashboard", false, true, true, 110, &buf);
    try std.testing.expectEqualStrings("sid=abc123", h2);

    const h3 = jar.buildCookieHeader("api.example.com", "/v1", true, true, true, 110, &buf);
    try std.testing.expectEqualStrings("sec=top", h3);

    const h4 = jar.buildCookieHeader("app.example.com", "/dashboard", true, false, false, 110, &buf);
    try std.testing.expectEqualStrings("sec=top", h4);

    const h5 = jar.buildCookieHeader("app.example.com", "/dashboard", true, true, true, 165, &buf);
    try std.testing.expectEqualStrings("sid=abc123", h5);

    try std.testing.expect(jar.storeSetCookie("app.example.com", "/", true, "sid=; Path=/; Max-Age=0", 170));
    const h6 = jar.buildCookieHeader("app.example.com", "/dashboard", true, true, true, 171, &buf);
    try std.testing.expectEqualStrings("", h6);

    var i: usize = 0;
    while (i < max_cookies + 4) : (i += 1) {
        var hdr_buf: [64]u8 = undefined;
        const hdr = try std.fmt.bufPrint(&hdr_buf, "k{d}=v{d}; Path=/", .{ i, i });
        try std.testing.expect(jar.storeSetCookie("127.0.0.1", "/", false, hdr, 200));
    }
    try std.testing.expectEqual(max_cookies, jar.count);
}

test "cookie jar saturates extreme max-age and reclaims expired before lru eviction" {
    var jar = CookieJar.init();
    var buf: [256]u8 = undefined;

    // Extreme Max-Age must saturate instead of panicking on signed overflow.
    try std.testing.expect(jar.storeSetCookie("example.com", "/", true, "huge=1; Path=/; Max-Age=9223372036854775807", 1_700_000_000));
    try std.testing.expect(jar.storeSetCookie("example.com", "/", true, "over=2; Path=/; Max-Age=99999999999999999999999", 1_700_000_000));
    const h_huge = jar.buildCookieHeader("example.com", "/", true, true, true, 1_700_000_100, &buf);
    try std.testing.expectEqualStrings("huge=1; over=2", h_huge);

    // Fill jar: slot 0 is oldest live cookie, slot 63 is newer short-lived cookie.
    var jar2 = CookieJar.init();
    try std.testing.expect(jar2.storeSetCookie("127.0.0.1", "/", false, "live0=keep; Path=/", 100));
    var i: usize = 1;
    while (i < max_cookies - 1) : (i += 1) {
        var hdr_buf: [64]u8 = undefined;
        const hdr = try std.fmt.bufPrint(&hdr_buf, "mid{d}=v; Path=/", .{i});
        try std.testing.expect(jar2.storeSetCookie("127.0.0.1", "/", false, hdr, 100));
    }
    try std.testing.expect(jar2.storeSetCookie("127.0.0.1", "/", false, "short=die; Path=/; Max-Age=5", 100));
    try std.testing.expectEqual(max_cookies, jar2.count);

    // Advance past expiry and insert a new cookie without building a header first:
    // expired "short" must be reclaimed instead of evicting "live0".
    try std.testing.expect(jar2.storeSetCookie("127.0.0.1", "/", false, "fresh=new; Path=/", 110));
    try std.testing.expectEqual(max_cookies, jar2.count);
    var big_buf: [4096]u8 = undefined;
    const all = jar2.buildCookieHeader("127.0.0.1", "/", false, true, true, 110, &big_buf);
    try std.testing.expect(std.mem.indexOf(u8, all, "live0=keep") != null);
    try std.testing.expect(std.mem.indexOf(u8, all, "fresh=new") != null);
    try std.testing.expect(std.mem.indexOf(u8, all, "short=die") == null);
}
