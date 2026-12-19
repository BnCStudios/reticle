const std = @import("std");
const origin_mod = @import("origin.zig");

pub const max_policy_bytes: usize = 32 * 1024;
pub const max_directives: usize = 64;
pub const max_sources_per_directive: usize = 128;
pub const max_violations: usize = 256;
pub const max_preflight_cache_seconds: u32 = 86_400;

pub const HeaderPair = struct {
    name: []const u8,
    value: []const u8,
};

pub const CorsRequest = struct {
    request_origin: *const origin_mod.Origin,
    target_origin: *const origin_mod.Origin,
    method: []const u8,
    credentials: bool = false,
    headers: []const HeaderPair = &.{},
};

pub const CorsResponseHeaders = struct {
    allow_origin: ?[]const u8 = null,
    allow_credentials: ?[]const u8 = null,
    allow_methods: ?[]const u8 = null,
    allow_headers: ?[]const u8 = null,
    max_age: ?[]const u8 = null,
};

pub const CorsRejectReason = enum {
    none,
    missing_allow_origin,
    wildcard_with_credentials,
    origin_mismatch,
    missing_allow_credentials,
    method_not_allowed,
    header_not_allowed,
};

pub const CorsDecision = struct {
    allowed: bool,
    reason: CorsRejectReason = .none,
    max_age_seconds: u32 = 0,
};

pub fn isSimpleMethod(method: []const u8) bool {
    return std.mem.eql(u8, method, "GET") or
        std.mem.eql(u8, method, "HEAD") or
        std.mem.eql(u8, method, "POST");
}

pub fn isSimpleHeader(name: []const u8, value: []const u8) bool {
    if (std.ascii.eqlIgnoreCase(name, "accept") or
        std.ascii.eqlIgnoreCase(name, "accept-language") or
        std.ascii.eqlIgnoreCase(name, "content-language"))
    {
        return true;
    }
    if (std.ascii.eqlIgnoreCase(name, "content-type")) {
        const semi = std.mem.indexOfScalar(u8, value, ';') orelse value.len;
        const mime = std.mem.trim(u8, value[0..semi], " \t");
        return std.ascii.eqlIgnoreCase(mime, "application/x-www-form-urlencoded") or
            std.ascii.eqlIgnoreCase(mime, "multipart/form-data") or
            std.ascii.eqlIgnoreCase(mime, "text/plain");
    }
    return false;
}

pub fn needsPreflight(req: CorsRequest) bool {
    if (req.request_origin.isSameOrigin(req.target_origin)) return false;
    if (!isSimpleMethod(req.method)) return true;
    for (req.headers) |h| {
        if (!isSimpleHeader(h.name, h.value)) return true;
    }
    return false;
}

fn validateOriginAndCredentials(
    allocator: std.mem.Allocator,
    req: CorsRequest,
    resp: CorsResponseHeaders,
) !CorsDecision {
    if (req.request_origin.isSameOrigin(req.target_origin)) {
        return .{ .allowed = true };
    }

    const raw_acao = resp.allow_origin orelse {
        return .{ .allowed = false, .reason = .missing_allow_origin };
    };
    const acao = std.mem.trim(u8, raw_acao, " \t");
    if (acao.len == 0) {
        return .{ .allowed = false, .reason = .missing_allow_origin };
    }

    // Fail-closed: wildcard '*' is strictly forbidden when credentials are included.
    if (std.mem.eql(u8, acao, "*")) {
        if (req.credentials) {
            return .{ .allowed = false, .reason = .wildcard_with_credentials };
        }
        return .{ .allowed = true };
    }

    const req_origin_str = try req.request_origin.serialize(allocator);
    defer allocator.free(req_origin_str);

    if (!std.mem.eql(u8, acao, req_origin_str)) {
        return .{ .allowed = false, .reason = .origin_mismatch };
    }

    if (req.credentials) {
        const acac = resp.allow_credentials orelse {
            return .{ .allowed = false, .reason = .missing_allow_credentials };
        };
        // Fetch spec requires exact case-sensitive "true".
        if (!std.mem.eql(u8, std.mem.trim(u8, acac, " \t"), "true")) {
            return .{ .allowed = false, .reason = .missing_allow_credentials };
        }
    }

    return .{ .allowed = true };
}

pub fn validateActualResponse(
    allocator: std.mem.Allocator,
    req: CorsRequest,
    resp: CorsResponseHeaders,
) !CorsDecision {
    return validateOriginAndCredentials(allocator, req, resp);
}

pub fn validatePreflightResponse(
    allocator: std.mem.Allocator,
    req: CorsRequest,
    resp: CorsResponseHeaders,
) !CorsDecision {
    const base = try validateOriginAndCredentials(allocator, req, resp);
    if (!base.allowed) return base;
    if (req.request_origin.isSameOrigin(req.target_origin)) return base;

    // Validate Access-Control-Allow-Methods
    if (!isSimpleMethod(req.method)) {
        const acam = resp.allow_methods orelse {
            return .{ .allowed = false, .reason = .method_not_allowed };
        };
        if (!commaListContains(acam, req.method, false, !req.credentials)) {
            return .{ .allowed = false, .reason = .method_not_allowed };
        }
    }

    // Validate Access-Control-Allow-Headers for every non-simple request header
    for (req.headers) |h| {
        if (isSimpleHeader(h.name, h.value)) continue;
        const acah = resp.allow_headers orelse {
            return .{ .allowed = false, .reason = .header_not_allowed };
        };
        // Per Fetch spec, '*' in Access-Control-Allow-Headers never covers Authorization.
        const allow_star = !req.credentials and !std.ascii.eqlIgnoreCase(h.name, "authorization");
        if (!commaListContains(acah, h.name, true, allow_star)) {
            return .{ .allowed = false, .reason = .header_not_allowed };
        }
    }

    var max_age: u32 = 0;
    if (resp.max_age) |ma_raw| {
        const ma_trim = std.mem.trim(u8, ma_raw, " \t");
        if (std.fmt.parseInt(u32, ma_trim, 10)) |secs| {
            max_age = @min(secs, max_preflight_cache_seconds);
        } else |_| {
            max_age = 0;
        }
    }

    return .{
        .allowed = true,
        .reason = .none,
        .max_age_seconds = max_age,
    };
}

fn commaListContains(list: []const u8, needle: []const u8, case_insensitive: bool, allow_wildcard: bool) bool {
    var it = std.mem.splitScalar(u8, list, ',');
    while (it.next()) |raw_item| {
        const item = std.mem.trim(u8, raw_item, " \t");
        if (item.len == 0) continue;
        if (allow_wildcard and std.mem.eql(u8, item, "*")) return true;
        if (case_insensitive) {
            if (std.ascii.eqlIgnoreCase(item, needle)) return true;
        } else {
            if (std.mem.eql(u8, item, needle)) return true;
        }
    }
    return false;
}

// ============================================================================
// Content-Security-Policy (CSP)
// ============================================================================

pub const Directive = enum {
    default_src,
    script_src,
    style_src,
    img_src,
    connect_src,
    frame_ancestors,

    pub fn name(self: Directive) []const u8 {
        return switch (self) {
            .default_src => "default-src",
            .script_src => "script-src",
            .style_src => "style-src",
            .img_src => "img-src",
            .connect_src => "connect-src",
            .frame_ancestors => "frame-ancestors",
        };
    }

    pub fn parse(raw: []const u8) ?Directive {
        if (std.ascii.eqlIgnoreCase(raw, "default-src")) return .default_src;
        if (std.ascii.eqlIgnoreCase(raw, "script-src")) return .script_src;
        if (std.ascii.eqlIgnoreCase(raw, "style-src")) return .style_src;
        if (std.ascii.eqlIgnoreCase(raw, "img-src")) return .img_src;
        if (std.ascii.eqlIgnoreCase(raw, "connect-src")) return .connect_src;
        if (std.ascii.eqlIgnoreCase(raw, "frame-ancestors")) return .frame_ancestors;
        return null;
    }

    pub fn fallsBackToDefault(self: Directive) bool {
        return self != .frame_ancestors and self != .default_src;
    }
};

pub const SourceExpr = union(enum) {
    none,
    self,
    unsafe_inline,
    wildcard,
    nonce: []u8,
    scheme: []u8, // e.g. "https" (without trailing ':')
    host: HostSource,

    pub const HostSource = struct {
        scheme: ?[]u8 = null,
        host: []u8, // may start with "*."
        port: ?u16 = null,
        wildcard_port: bool = false,
        path: ?[]u8 = null,
    };

    pub fn deinit(self: *SourceExpr, allocator: std.mem.Allocator) void {
        switch (self.*) {
            .nonce => |s| allocator.free(s),
            .scheme => |s| allocator.free(s),
            .host => |*h| {
                if (h.scheme) |sc| allocator.free(sc);
                allocator.free(h.host);
                if (h.path) |p| allocator.free(p);
            },
            else => {},
        }
    }
};

pub const CspViolation = struct {
    directive: Directive,
    blocked_uri: []u8,

    pub fn deinit(self: *CspViolation, allocator: std.mem.Allocator) void {
        allocator.free(self.blocked_uri);
    }
};

pub const DirectiveEntry = struct {
    directive: Directive,
    sources: std.ArrayList(SourceExpr) = .empty,

    pub fn deinit(self: *DirectiveEntry, allocator: std.mem.Allocator) void {
        for (self.sources.items) |*s| s.deinit(allocator);
        self.sources.deinit(allocator);
    }
};

pub const CspPolicy = struct {
    allocator: std.mem.Allocator,
    directives: std.ArrayList(DirectiveEntry) = .empty,
    violations: std.ArrayList(CspViolation) = .empty,

    pub fn parse(allocator: std.mem.Allocator, header_value: []const u8) !CspPolicy {
        if (header_value.len > max_policy_bytes) return error.PolicyTooLarge;

        var policy = CspPolicy{ .allocator = allocator };
        errdefer policy.deinit();

        var dir_it = std.mem.splitScalar(u8, header_value, ';');
        while (dir_it.next()) |raw_dir| {
            const trimmed = std.mem.trim(u8, raw_dir, " \t\r\n");
            if (trimmed.len == 0) continue;
            if (policy.directives.items.len >= max_directives) break;

            var tok_it = std.mem.tokenizeAny(u8, trimmed, " \t\r\n");
            const dir_name = tok_it.next() orelse continue;
            const directive = Directive.parse(dir_name) orelse continue;

            // CSP3: duplicate directive in same policy is ignored (first wins).
            if (policy.findDirective(directive) != null) continue;

            var entry = DirectiveEntry{ .directive = directive };
            errdefer entry.deinit(allocator);

            while (tok_it.next()) |tok| {
                if (entry.sources.items.len >= max_sources_per_directive) break;
                if (try parseSourceExpr(allocator, tok)) |expr_val| {
                    var expr = expr_val;
                    errdefer expr.deinit(allocator);
                    try entry.sources.append(allocator, expr);
                }
            }
            try policy.directives.append(allocator, entry);
        }

        return policy;
    }

    pub fn deinit(self: *CspPolicy) void {
        for (self.directives.items) |*d| d.deinit(self.allocator);
        self.directives.deinit(self.allocator);
        for (self.violations.items) |*v| v.deinit(self.allocator);
        self.violations.deinit(self.allocator);
    }

    fn findDirective(self: *const CspPolicy, d: Directive) ?*const DirectiveEntry {
        for (self.directives.items) |*entry| {
            if (entry.directive == d) return entry;
        }
        return null;
    }

    fn effectiveDirective(self: *const CspPolicy, d: Directive) ?*const DirectiveEntry {
        if (self.findDirective(d)) |e| return e;
        if (d.fallsBackToDefault()) {
            return self.findDirective(.default_src);
        }
        return null;
    }

    /// Evaluates whether `target_url` (or inline resource when `target_url == null`) is allowed
    /// under `directive` for `document_origin` with optional `nonce`.
    /// Fail-closed on unparseable URLs or `'none'` directives.
    pub fn allows(
        self: *const CspPolicy,
        directive: Directive,
        document_origin: *const origin_mod.Origin,
        target_url: ?[]const u8,
        nonce: ?[]const u8,
    ) bool {
        const entry = self.effectiveDirective(directive) orelse return true;
        if (entry.sources.items.len == 0) return false;

        // If 'none' is present as the sole source (or anywhere alongside no overriding match), deny.
        var has_none = false;
        var has_nonce_in_list = false;
        for (entry.sources.items) |s| {
            switch (s) {
                .none => has_none = true,
                .nonce => has_nonce_in_list = true,
                else => {},
            }
        }
        if (has_none and entry.sources.items.len == 1) return false;

        // Inline resource check (e.g. inline <script> or <style>)
        if (target_url == null) {
            if (nonce) |req_nonce| {
                if (req_nonce.len > 0) {
                    for (entry.sources.items) |s| {
                        switch (s) {
                            .nonce => |allowed_nonce| {
                                if (std.mem.eql(u8, allowed_nonce, req_nonce)) return true;
                            },
                            else => {},
                        }
                    }
                }
            }
            // Per CSP3, 'unsafe-inline' is ignored if a nonce source is present in the directive.
            if (!has_nonce_in_list) {
                for (entry.sources.items) |s| {
                    if (s == .unsafe_inline) return true;
                }
            }
            return false;
        }

        const url_str = target_url.?;
        // Check nonce first for external scripts/styles with nonce attribute.
        if (nonce) |req_nonce| {
            if (req_nonce.len > 0) {
                for (entry.sources.items) |s| {
                    switch (s) {
                        .nonce => |allowed_nonce| {
                            if (std.mem.eql(u8, allowed_nonce, req_nonce)) return true;
                        },
                        else => {},
                    }
                }
            }
        }

        var parsed = origin_mod.ParsedUrl.parse(self.allocator, url_str) catch return false;
        defer parsed.deinit(self.allocator);
        var target_origin = origin_mod.Origin.fromParsedUrl(self.allocator, &parsed) catch return false;
        defer target_origin.deinit(self.allocator);

        for (entry.sources.items) |s| {
            switch (s) {
                .none, .unsafe_inline, .nonce => {},
                .wildcard => {
                    // Per CSP3, '*' matches network schemes (http, https, ws, wss), not data:/blob:/javascript:.
                    if (std.mem.eql(u8, parsed.scheme, "http") or
                        std.mem.eql(u8, parsed.scheme, "https") or
                        std.mem.eql(u8, parsed.scheme, "ws") or
                        std.mem.eql(u8, parsed.scheme, "wss"))
                    {
                        return true;
                    }
                },
                .self => {
                    if (document_origin.isSameOrigin(&target_origin)) return true;
                },
                .scheme => |allowed_scheme| {
                    if (std.mem.eql(u8, parsed.scheme, allowed_scheme)) return true;
                },
                .host => |hs| {
                    if (matchesHostSource(hs, document_origin, &parsed)) return true;
                },
            }
        }

        return false;
    }

    /// Evaluates `allows(...)` and records a bounded `CspViolation` when blocked.
    pub fn enforce(
        self: *CspPolicy,
        directive: Directive,
        document_origin: *const origin_mod.Origin,
        target_url: ?[]const u8,
        nonce: ?[]const u8,
    ) !bool {
        if (self.allows(directive, document_origin, target_url, nonce)) return true;
        if (self.violations.items.len < max_violations) {
            const uri = try self.allocator.dupe(u8, target_url orelse "inline");
            errdefer self.allocator.free(uri);
            try self.violations.append(self.allocator, .{
                .directive = directive,
                .blocked_uri = uri,
            });
        }
        return false;
    }
};

fn matchesHostSource(
    hs: SourceExpr.HostSource,
    doc_origin: *const origin_mod.Origin,
    target: *const origin_mod.ParsedUrl,
) bool {
    if (hs.scheme) |sc| {
        if (!std.mem.eql(u8, target.scheme, sc)) return false;
    } else if (!doc_origin.is_opaque) {
        // Inherit scheme (allowing http -> https upgrade per CSP3).
        if (!std.mem.eql(u8, target.scheme, doc_origin.scheme)) {
            if (!(std.mem.eql(u8, doc_origin.scheme, "http") and std.mem.eql(u8, target.scheme, "https"))) {
                return false;
            }
        }
    }

    // Host matching (exact or wildcard subdomain *.example.com)
    if (std.mem.startsWith(u8, hs.host, "*.")) {
        const suffix = hs.host[1..]; // ".example.com"
        if (!std.mem.endsWith(u8, target.host, suffix) or target.host.len <= suffix.len) {
            return false;
        }
    } else if (!std.mem.eql(u8, target.host, hs.host)) {
        return false;
    }

    // Port matching
    if (!hs.wildcard_port) {
        if (hs.port) |p| {
            if (target.port != p) return false;
        } else {
            if (target.port != origin_mod.defaultPort(target.scheme)) return false;
        }
    }

    // Optional path matching
    if (hs.path) |p| {
        if (std.mem.endsWith(u8, p, "/")) {
            if (!std.mem.startsWith(u8, target.path, p)) return false;
        } else {
            if (!std.mem.eql(u8, target.path, p)) return false;
        }
    }
    return true;
}

fn parseSourceExpr(allocator: std.mem.Allocator, tok: []const u8) !?SourceExpr {
    if (tok.len == 0) return null;
    if (std.ascii.eqlIgnoreCase(tok, "'none'")) return .none;
    if (std.ascii.eqlIgnoreCase(tok, "'self'")) return .self;
    if (std.ascii.eqlIgnoreCase(tok, "'unsafe-inline'")) return .unsafe_inline;
    if (std.mem.eql(u8, tok, "*")) return .wildcard;

    if (tok.len > 8 and std.ascii.startsWithIgnoreCase(tok, "'nonce-") and tok[tok.len - 1] == '\'') {
        const val = tok[7 .. tok.len - 1];
        if (val.len == 0) return null;
        return .{ .nonce = try allocator.dupe(u8, val) };
    }

    // Scheme source: e.g. "https:", "data:", "blob:"
    if (tok[tok.len - 1] == ':' and tok.len >= 2 and std.mem.indexOfScalar(u8, tok[0 .. tok.len - 1], '/') == null) {
        const sc = try allocator.alloc(u8, tok.len - 1);
        for (tok[0 .. tok.len - 1], 0..) |c, i| sc[i] = std.ascii.toLower(c);
        return .{ .scheme = sc };
    }

    // Ignore unknown single-quoted keywords
    if (tok[0] == '\'' and tok[tok.len - 1] == '\'') return null;

    // Host source: [scheme://]host[:port][path]
    var rest = tok;
    var scheme_opt: ?[]u8 = null;
    errdefer if (scheme_opt) |s| allocator.free(s);

    if (std.mem.indexOf(u8, rest, "://")) |idx| {
        const sc = try allocator.alloc(u8, idx);
        for (rest[0..idx], 0..) |c, i| sc[i] = std.ascii.toLower(c);
        scheme_opt = sc;
        rest = rest[idx + 3 ..];
    }

    const slash = std.mem.indexOfScalar(u8, rest, '/');
    const hostport = if (slash) |si| rest[0..si] else rest;
    const path_raw = if (slash) |si| rest[si..] else null;

    var host_raw = hostport;
    var port_opt: ?u16 = null;
    var wildcard_port = false;
    if (std.mem.lastIndexOfScalar(u8, hostport, ':')) |pcol| {
        host_raw = hostport[0..pcol];
        const pstr = hostport[pcol + 1 ..];
        if (std.mem.eql(u8, pstr, "*")) {
            wildcard_port = true;
        } else {
            port_opt = std.fmt.parseInt(u16, pstr, 10) catch return null;
        }
    }
    if (host_raw.len == 0) return null;

    const host_lower = try allocator.alloc(u8, host_raw.len);
    errdefer allocator.free(host_lower);
    for (host_raw, 0..) |c, i| host_lower[i] = std.ascii.toLower(c);

    const path_dup: ?[]u8 = if (path_raw) |p| try allocator.dupe(u8, p) else null;

    return .{
        .host = .{
            .scheme = scheme_opt,
            .host = host_lower,
            .port = port_opt,
            .wildcard_port = wildcard_port,
            .path = path_dup,
        },
    };
}
