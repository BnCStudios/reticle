const std = @import("std");
const origin_mod = @import("origin.zig");

pub const SameSite = enum(u8) {
    strict = 0,
    lax = 1,
    none = 2,
};

pub const CookieLimits = struct {
    max_cookies_global: usize = 4_096,
    max_cookies_per_host: usize = 150,
    max_cookie_bytes: usize = 4_096,
};

pub const Cookie = struct {
    name: []u8,
    value: []u8,
    domain: []u8,
    path: []u8,
    host_only: bool,
    secure: bool,
    http_only: bool,
    same_site: SameSite,
    expires_epoch_s: ?i64,
    creation_seq: u64,
    last_access_seq: u64,

    pub fn deinit(self: *Cookie, allocator: std.mem.Allocator) void {
        allocator.free(self.name);
        allocator.free(self.value);
        allocator.free(self.domain);
        allocator.free(self.path);
    }

    pub fn isExpired(self: *const Cookie, now_epoch_s: i64) bool {
        if (self.expires_epoch_s) |exp| {
            return now_epoch_s >= exp;
        }
        return false;
    }
};

pub const CookieAccessContext = struct {
    /// true for HTTP requests (includes HttpOnly cookies); false for document.cookie (hides HttpOnly).
    is_http_api: bool = true,
    is_same_site: bool = true,
    is_top_level_navigation: bool = false,
    is_safe_method: bool = true,
};

pub const CookieSetResult = enum {
    stored,
    removed,
    rejected_invalid,
    rejected_prefix_invariant,
    rejected_domain,
    rejected_samesite_insecure,
    rejected_httponly_from_script,
    rejected_too_large,
};

pub const CookieJar = struct {
    allocator: std.mem.Allocator,
    limits: CookieLimits,
    cookies: std.ArrayList(Cookie) = .empty,
    next_seq: u64 = 1,

    pub fn init(allocator: std.mem.Allocator, limits: CookieLimits) CookieJar {
        return .{
            .allocator = allocator,
            .limits = limits,
        };
    }

    pub fn deinit(self: *CookieJar) void {
        for (self.cookies.items) |*c| c.deinit(self.allocator);
        self.cookies.deinit(self.allocator);
    }

    pub fn count(self: *const CookieJar) usize {
        return self.cookies.items.len;
    }

    pub fn purgeExpired(self: *CookieJar, now_epoch_s: i64) void {
        var i: usize = 0;
        while (i < self.cookies.items.len) {
            if (self.cookies.items[i].isExpired(now_epoch_s)) {
                self.cookies.items[i].deinit(self.allocator);
                _ = self.cookies.orderedRemove(i);
            } else {
                i += 1;
            }
        }
    }

    pub fn clearSessionCookies(self: *CookieJar) void {
        var i: usize = 0;
        while (i < self.cookies.items.len) {
            if (self.cookies.items[i].expires_epoch_s == null) {
                self.cookies.items[i].deinit(self.allocator);
                _ = self.cookies.orderedRemove(i);
            } else {
                i += 1;
            }
        }
    }

    pub fn setCookie(
        self: *CookieJar,
        request_url: []const u8,
        set_cookie_header: []const u8,
        now_epoch_s: i64,
        is_http_api: bool,
    ) !CookieSetResult {
        if (set_cookie_header.len == 0) return .rejected_invalid;
        if (set_cookie_header.len > self.limits.max_cookie_bytes) return .rejected_too_large;

        var parsed_url = origin_mod.ParsedUrl.parse(self.allocator, request_url) catch return .rejected_invalid;
        defer parsed_url.deinit(self.allocator);
        if (parsed_url.host.len == 0) return .rejected_invalid;

        var parts = std.mem.splitScalar(u8, set_cookie_header, ';');
        const first_part = parts.next() orelse return .rejected_invalid;
        const eq = std.mem.indexOfScalar(u8, first_part, '=') orelse return .rejected_invalid;
        const raw_name = std.mem.trim(u8, first_part[0..eq], " \t");
        const raw_value = std.mem.trim(u8, first_part[eq + 1 ..], " \t");
        if (raw_name.len == 0) return .rejected_invalid;
        if (raw_name.len + raw_value.len > self.limits.max_cookie_bytes) return .rejected_too_large;
        if (!isValidCookieName(raw_name)) return .rejected_invalid;

        var attr_domain: ?[]const u8 = null;
        var attr_path: ?[]const u8 = null;
        var secure = false;
        var http_only = false;
        var same_site: SameSite = .lax;
        var expires_epoch_s: ?i64 = null;
        var has_max_age = false;

        while (parts.next()) |raw_attr| {
            const attr = std.mem.trim(u8, raw_attr, " \t");
            if (attr.len == 0) continue;

            if (std.mem.indexOfScalar(u8, attr, '=')) |aeq| {
                const aname = std.mem.trim(u8, attr[0..aeq], " \t");
                const aval = std.mem.trim(u8, attr[aeq + 1 ..], " \t");

                if (std.ascii.eqlIgnoreCase(aname, "domain")) {
                    if (aval.len > 0) attr_domain = aval;
                } else if (std.ascii.eqlIgnoreCase(aname, "path")) {
                    if (aval.len > 0 and aval[0] == '/') attr_path = aval;
                } else if (std.ascii.eqlIgnoreCase(aname, "max-age")) {
                    if (std.fmt.parseInt(i64, aval, 10)) |delta| {
                        has_max_age = true;
                        expires_epoch_s = if (delta <= 0)
                            std.math.minInt(i64)
                        else
                            std.math.add(i64, now_epoch_s, delta) catch std.math.maxInt(i64);
                    } else |_| {}
                } else if (std.ascii.eqlIgnoreCase(aname, "expires")) {
                    if (!has_max_age) {
                        if (parseHttpDate(aval)) |ts| {
                            expires_epoch_s = ts;
                        }
                    }
                } else if (std.ascii.eqlIgnoreCase(aname, "samesite")) {
                    if (std.ascii.eqlIgnoreCase(aval, "strict")) {
                        same_site = .strict;
                    } else if (std.ascii.eqlIgnoreCase(aval, "lax")) {
                        same_site = .lax;
                    } else if (std.ascii.eqlIgnoreCase(aval, "none")) {
                        same_site = .none;
                    }
                }
            } else {
                if (std.ascii.eqlIgnoreCase(attr, "secure")) {
                    secure = true;
                } else if (std.ascii.eqlIgnoreCase(attr, "httponly")) {
                    http_only = true;
                }
            }
        }

        // Script API (document.cookie) cannot set HttpOnly cookies.
        if (!is_http_api and http_only) return .rejected_httponly_from_script;

        // SameSite=None requires Secure attribute.
        if (same_site == .none and !secure) return .rejected_samesite_insecure;

        const is_secure_origin = parsed_url.isSecureScheme();

        // Enforce __Secure- and __Host- cookie prefix invariants.
        if (std.mem.startsWith(u8, raw_name, "__Secure-")) {
            if (!secure or !is_secure_origin) return .rejected_prefix_invariant;
        }
        if (std.mem.startsWith(u8, raw_name, "__Host-")) {
            if (!secure or !is_secure_origin) return .rejected_prefix_invariant;
            if (attr_domain != null) return .rejected_prefix_invariant;
            if (attr_path == null or !std.mem.eql(u8, attr_path.?, "/")) return .rejected_prefix_invariant;
        }

        // Resolve domain & host-only flag.
        var host_only = true;
        var domain_owned: []u8 = undefined;
        if (attr_domain) |raw_dom| {
            const stripped = if (raw_dom.len > 0 and raw_dom[0] == '.') raw_dom[1..] else raw_dom;
            if (stripped.len == 0) return .rejected_domain;
            const lower_dom = try lowerDup(self.allocator, stripped);
            errdefer self.allocator.free(lower_dom);

            if (origin_mod.isPublicSuffix(lower_dom) and !std.mem.eql(u8, lower_dom, parsed_url.host)) {
                self.allocator.free(lower_dom);
                return .rejected_domain;
            }
            if (!domainMatches(parsed_url.host, lower_dom)) {
                self.allocator.free(lower_dom);
                return .rejected_domain;
            }
            host_only = false;
            domain_owned = lower_dom;
        } else {
            domain_owned = try self.allocator.dupe(u8, parsed_url.host);
        }
        errdefer self.allocator.free(domain_owned);

        const default_path = defaultCookiePath(parsed_url.path);
        const path_owned = try self.allocator.dupe(u8, attr_path orelse default_path);
        errdefer self.allocator.free(path_owned);

        // Check existing matching cookie (same name, domain, path).
        var existing_idx: ?usize = null;
        for (self.cookies.items, 0..) |c, idx| {
            if (std.mem.eql(u8, c.name, raw_name) and
                std.mem.eql(u8, c.domain, domain_owned) and
                std.mem.eql(u8, c.path, path_owned))
            {
                existing_idx = idx;
                break;
            }
        }

        if (existing_idx) |idx| {
            // Script cannot overwrite or delete an existing HttpOnly cookie.
            if (!is_http_api and self.cookies.items[idx].http_only) {
                self.allocator.free(domain_owned);
                self.allocator.free(path_owned);
                return .rejected_httponly_from_script;
            }
        }

        // If already expired (e.g. Max-Age=0), remove existing cookie if present.
        if (expires_epoch_s) |exp| {
            if (now_epoch_s >= exp) {
                self.allocator.free(domain_owned);
                self.allocator.free(path_owned);
                if (existing_idx) |idx| {
                    self.cookies.items[idx].deinit(self.allocator);
                    _ = self.cookies.orderedRemove(idx);
                }
                return .removed;
            }
        }

        const name_owned = try self.allocator.dupe(u8, raw_name);
        errdefer self.allocator.free(name_owned);
        const val_owned = try self.allocator.dupe(u8, raw_value);
        errdefer self.allocator.free(val_owned);

        const seq = self.next_seq;
        self.next_seq += 1;

        var new_cookie = Cookie{
            .name = name_owned,
            .value = val_owned,
            .domain = domain_owned,
            .path = path_owned,
            .host_only = host_only,
            .secure = secure,
            .http_only = http_only,
            .same_site = same_site,
            .expires_epoch_s = expires_epoch_s,
            .creation_seq = seq,
            .last_access_seq = seq,
        };

        if (existing_idx) |idx| {
            new_cookie.creation_seq = self.cookies.items[idx].creation_seq;
            self.cookies.items[idx].deinit(self.allocator);
            self.cookies.items[idx] = new_cookie;
            return .stored;
        }

        // Evict expired first, then enforce per-host and global bounds.
        self.purgeExpired(now_epoch_s);
        self.evictPerHostIfNeeded(new_cookie.domain);
        self.evictGlobalIfNeeded();

        try self.cookies.append(self.allocator, new_cookie);
        return .stored;
    }

    /// Builds a `Cookie` header value (`k1=v1; k2=v2`) for HTTP requests (`ctx.is_http_api = true`)
    /// or `document.cookie` (`ctx.is_http_api = false`, hiding `HttpOnly` cookies).
    pub fn cookieHeaderAlloc(
        self: *CookieJar,
        allocator: std.mem.Allocator,
        request_url: []const u8,
        now_epoch_s: i64,
        ctx: CookieAccessContext,
    ) ![]u8 {
        var parsed_url = origin_mod.ParsedUrl.parse(allocator, request_url) catch return allocator.dupe(u8, "");
        defer parsed_url.deinit(allocator);
        if (parsed_url.host.len == 0) return allocator.dupe(u8, "");

        const is_secure = parsed_url.isSecureScheme();
        var matched: std.ArrayList(usize) = .empty;
        defer matched.deinit(allocator);

        for (self.cookies.items, 0..) |*c, idx| {
            if (c.isExpired(now_epoch_s)) continue;
            if (!ctx.is_http_api and c.http_only) continue;
            if (c.secure and !is_secure) continue;

            if (c.host_only) {
                if (!std.mem.eql(u8, parsed_url.host, c.domain)) continue;
            } else {
                if (!domainMatches(parsed_url.host, c.domain)) continue;
            }

            if (!pathMatches(parsed_url.path, c.path)) continue;

            // SameSite enforcement
            if (!ctx.is_same_site) {
                switch (c.same_site) {
                    .strict => continue,
                    .lax => {
                        if (!(ctx.is_top_level_navigation and ctx.is_safe_method)) continue;
                    },
                    .none => {},
                }
            }

            c.last_access_seq = self.next_seq;
            self.next_seq += 1;
            try matched.append(allocator, idx);
        }

        // RFC 6265 §5.4: longer path first, then earlier creation_seq.
        const SortCtx = struct {
            cookies: []const Cookie,
            pub fn lessThan(sctx: @This(), a_idx: usize, b_idx: usize) bool {
                const a = sctx.cookies[a_idx];
                const b = sctx.cookies[b_idx];
                if (a.path.len != b.path.len) return a.path.len > b.path.len;
                return a.creation_seq < b.creation_seq;
            }
        };
        std.mem.sort(usize, matched.items, SortCtx{ .cookies = self.cookies.items }, SortCtx.lessThan);

        var out: std.ArrayList(u8) = .empty;
        errdefer out.deinit(allocator);
        for (matched.items, 0..) |idx, i| {
            if (i > 0) try out.appendSlice(allocator, "; ");
            const c = self.cookies.items[idx];
            try out.appendSlice(allocator, c.name);
            try out.append(allocator, '=');
            try out.appendSlice(allocator, c.value);
        }
        return out.toOwnedSlice(allocator);
    }

    fn evictPerHostIfNeeded(self: *CookieJar, domain: []const u8) void {
        if (self.limits.max_cookies_per_host == 0) return;
        while (true) {
            var host_count: usize = 0;
            var lru_idx: ?usize = null;
            var lru_seq: u64 = std.math.maxInt(u64);
            for (self.cookies.items, 0..) |c, idx| {
                if (std.mem.eql(u8, c.domain, domain)) {
                    host_count += 1;
                    if (c.last_access_seq < lru_seq) {
                        lru_seq = c.last_access_seq;
                        lru_idx = idx;
                    }
                }
            }
            if (host_count < self.limits.max_cookies_per_host) break;
            if (lru_idx) |idx| {
                self.cookies.items[idx].deinit(self.allocator);
                _ = self.cookies.orderedRemove(idx);
            } else break;
        }
    }

    fn evictGlobalIfNeeded(self: *CookieJar) void {
        if (self.limits.max_cookies_global == 0) return;
        while (self.cookies.items.len >= self.limits.max_cookies_global) {
            var lru_idx: usize = 0;
            var lru_seq: u64 = self.cookies.items[0].last_access_seq;
            for (self.cookies.items[1..], 1..) |c, idx| {
                if (c.last_access_seq < lru_seq) {
                    lru_seq = c.last_access_seq;
                    lru_idx = idx;
                }
            }
            self.cookies.items[lru_idx].deinit(self.allocator);
            _ = self.cookies.orderedRemove(lru_idx);
        }
    }
};

fn isValidCookieName(name: []const u8) bool {
    for (name) |c| {
        if (c <= 0x20 or c >= 0x7f or c == ';' or c == '=' or c == ',') return false;
    }
    return true;
}

pub fn domainMatches(host: []const u8, cookie_domain: []const u8) bool {
    if (std.mem.eql(u8, host, cookie_domain)) return true;
    if (host.len > cookie_domain.len and
        std.mem.endsWith(u8, host, cookie_domain) and
        host[host.len - cookie_domain.len - 1] == '.' and
        !origin_mod.isIpv4Literal(host) and
        (host.len == 0 or host[0] != '['))
    {
        return true;
    }
    return false;
}

pub fn pathMatches(req_path: []const u8, cookie_path: []const u8) bool {
    if (std.mem.eql(u8, req_path, cookie_path)) return true;
    if (std.mem.startsWith(u8, req_path, cookie_path)) {
        if (cookie_path.len > 0 and cookie_path[cookie_path.len - 1] == '/') return true;
        if (req_path.len > cookie_path.len and req_path[cookie_path.len] == '/') return true;
    }
    return false;
}

fn defaultCookiePath(req_path: []const u8) []const u8 {
    if (req_path.len == 0 or req_path[0] != '/') return "/";
    const last_slash = std.mem.lastIndexOfScalar(u8, req_path, '/') orelse return "/";
    if (last_slash == 0) return "/";
    return req_path[0..last_slash];
}

fn lowerDup(allocator: std.mem.Allocator, s: []const u8) ![]u8 {
    const out = try allocator.alloc(u8, s.len);
    for (s, 0..) |c, i| out[i] = std.ascii.toLower(c);
    return out;
}

/// Parses RFC 6265 / IMF-fixdate HTTP date strings (e.g. "Wed, 21 Oct 2026 07:28:00 GMT")
/// into Unix epoch seconds.
pub fn parseHttpDate(raw: []const u8) ?i64 {
    var year: ?i32 = null;
    var month: ?u8 = null;
    var day: ?u8 = null;
    var hour: ?u8 = null;
    var minute: ?u8 = null;
    var second: ?u8 = null;

    var it = std.mem.tokenizeAny(u8, raw, " \t,-");
    while (it.next()) |tok| {
        if (hour == null and std.mem.indexOfScalar(u8, tok, ':') != null) {
            var tit = std.mem.splitScalar(u8, tok, ':');
            const hs = tit.next() orelse continue;
            const ms = tit.next() orelse continue;
            const ss = tit.next() orelse continue;
            const h = std.fmt.parseInt(u8, hs, 10) catch continue;
            const m = std.fmt.parseInt(u8, ms, 10) catch continue;
            const s = std.fmt.parseInt(u8, ss, 10) catch continue;
            if (h <= 23 and m <= 59 and s <= 59) {
                hour = h;
                minute = m;
                second = s;
            }
            continue;
        }
        if (month == null) {
            if (parseMonth(tok)) |m| {
                month = m;
                continue;
            }
        }
        if (std.fmt.parseInt(i32, tok, 10)) |num| {
            if (day == null and tok.len <= 2 and num >= 1 and num <= 31) {
                day = @intCast(num);
            } else if (year == null and (tok.len == 4 or tok.len == 2)) {
                var y = num;
                if (tok.len == 2) {
                    y += if (y >= 70) 1900 else 2000;
                }
                if (y >= 1970 and y <= 9999) year = y;
            }
        } else |_| {}
    }

    const y = year orelse return null;
    const m = month orelse return null;
    const d = day orelse return null;
    const h = hour orelse return null;
    const min = minute orelse return null;
    const sec = second orelse return null;

    const days = daysFromCivil(y, m, d);
    return days * 86400 + @as(i64, h) * 3600 + @as(i64, min) * 60 + @as(i64, sec);
}

fn parseMonth(tok: []const u8) ?u8 {
    if (tok.len < 3) return null;
    const p = tok[0..3];
    if (std.ascii.eqlIgnoreCase(p, "jan")) return 1;
    if (std.ascii.eqlIgnoreCase(p, "feb")) return 2;
    if (std.ascii.eqlIgnoreCase(p, "mar")) return 3;
    if (std.ascii.eqlIgnoreCase(p, "apr")) return 4;
    if (std.ascii.eqlIgnoreCase(p, "may")) return 5;
    if (std.ascii.eqlIgnoreCase(p, "jun")) return 6;
    if (std.ascii.eqlIgnoreCase(p, "jul")) return 7;
    if (std.ascii.eqlIgnoreCase(p, "aug")) return 8;
    if (std.ascii.eqlIgnoreCase(p, "sep")) return 9;
    if (std.ascii.eqlIgnoreCase(p, "oct")) return 10;
    if (std.ascii.eqlIgnoreCase(p, "nov")) return 11;
    if (std.ascii.eqlIgnoreCase(p, "dec")) return 12;
    return null;
}

/// Howard Hinnant's civil-to-days algorithm (days since 1970-01-01).
fn daysFromCivil(y_in: i32, m: u8, d: u8) i64 {
    const y: i64 = @as(i64, y_in) - @as(i64, if (m <= 2) 1 else 0);
    const era: i64 = @divFloor(y, 400);
    const yoe: i64 = y - era * 400;
    const mp: i64 = @as(i64, m) + (if (m > 2) @as(i64, -3) else @as(i64, 9));
    const doy: i64 = @divFloor(153 * mp + 2, 5) + @as(i64, d) - 1;
    const doe: i64 = yoe * 365 + @divFloor(yoe, 4) - @divFloor(yoe, 100) + doy;
    return era * 146097 + doe - 719468;
}
