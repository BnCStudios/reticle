const std = @import("std");
const origin_mod = @import("origin.zig");

pub const max_policy_bytes: usize = 32 * 1024;
pub const max_directives: usize = 64;
pub const max_policies: usize = 64;
pub const max_sources_per_directive: usize = 128;
pub const max_violations: usize = 256;
pub const max_preflight_cache_seconds: u32 = 86_400;

/// What a parsed URL and its origin take together: the path, and the scheme and host twice.
const max_parsed_bytes: usize = origin_mod.max_url_bytes + 2 * (origin_mod.max_scheme_bytes + origin_mod.max_host_bytes);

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

/// Whether scripts of another origin may read the response header `name`.
/// `expose_headers` is the value of `Access-Control-Expose-Headers`.
pub fn isExposedResponseHeader(name: []const u8, expose_headers: ?[]const u8, credentials: bool) bool {
    for ([_][]const u8{ "set-cookie", "set-cookie2" }) |forbidden| {
        if (std.ascii.eqlIgnoreCase(name, forbidden)) return false;
    }
    for ([_][]const u8{
        "cache-control", "content-language", "content-length", "content-type",
        "expires",       "last-modified",    "pragma",
    }) |safe| {
        if (std.ascii.eqlIgnoreCase(name, safe)) return true;
    }
    return commaListContains(expose_headers orelse return false, name, true, !credentials);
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
    script_src_elem,
    script_src_attr,
    style_src,
    style_src_elem,
    style_src_attr,
    child_src,
    connect_src,
    font_src,
    frame_src,
    img_src,
    manifest_src,
    media_src,
    object_src,
    worker_src,
    form_action,
    frame_ancestors,

    const names = std.enums.directEnumArray(Directive, []const u8, 0, names: {
        var made: std.enums.EnumFieldStruct(Directive, []const u8, null) = undefined;
        for (std.enums.values(Directive)) |directive| {
            const tag = @tagName(directive);
            var text = tag[0..tag.len].*;
            std.mem.replaceScalar(u8, &text, '_', '-');
            const fixed = text;
            @field(made, tag) = &fixed;
        }
        break :names made;
    });

    pub fn name(self: Directive) []const u8 {
        return names[@backingInt(self)];
    }

    pub fn parse(raw: []const u8) ?Directive {
        for (names, 0..) |known, i| if (std.ascii.eqlIgnoreCase(raw, known)) return @fromBackingInt(@intCast(i));
        return null;
    }

    fn isForScript(self: Directive) bool {
        return self == .script_src or self == .script_src_elem or self == .script_src_attr;
    }

    /// Whether it is about attributes, which have no nonce.
    pub fn isAttribute(self: Directive) bool {
        return self == .script_src_attr or self == .style_src_attr;
    }

    /// The directive that applies when a policy does not have this one.
    pub fn fallback(self: Directive) ?Directive {
        return switch (self) {
            .script_src_elem, .script_src_attr => .script_src,
            .style_src_elem, .style_src_attr => .style_src,
            .frame_src => .child_src,
            .worker_src, .child_src, .script_src, .style_src, .connect_src, .font_src, .img_src, .manifest_src, .media_src, .object_src => .default_src,
            .default_src, .form_action, .frame_ancestors => null,
        };
    }

    /// Whether it says where files come from, by itself and not for others.
    fn isForFiles(self: Directive) bool {
        return switch (self) {
            .default_src, .script_src_attr, .style_src_attr, .form_action, .frame_ancestors => false,
            else => true,
        };
    }
};

pub const SourceExpr = union(enum) {
    none,
    self,
    unsafe_inline,
    unsafe_eval,
    /// Lets hashes allow attributes such as `onclick` and `style`.
    unsafe_hashes,
    strict_dynamic,
    wildcard,
    nonce: []u8,
    hash: Hash,
    scheme: []u8, // e.g. "https" (without trailing ':')
    host: HostSource,

    pub const Hash = struct {
        algorithm: enum { sha256, sha384, sha512 },
        /// Standard base64 with padding, as the policy gives it.
        digest: []u8,

        fn matches(self: *const Hash, text: []const u8) bool {
            return switch (self.algorithm) {
                .sha256 => self.is(std.crypto.hash.sha2.Sha256, text),
                .sha384 => self.is(std.crypto.hash.sha2.Sha384, text),
                .sha512 => self.is(std.crypto.hash.sha2.Sha512, text),
            };
        }

        fn is(self: *const Hash, comptime Sha2: type, text: []const u8) bool {
            const base64 = std.base64.standard.Encoder;
            var digest: [Sha2.digest_length]u8 = undefined;
            Sha2.hash(text, &digest, .{});
            var encoded: [base64.calcSize(Sha2.digest_length)]u8 = undefined;
            return std.mem.eql(u8, base64.encode(&encoded, &digest), self.digest);
        }
    };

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
            .hash => |h| allocator.free(h.digest),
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
    /// As `strippedUrl` gives it, or `inline` or `eval`.
    blocked_uri: []u8,

    pub fn deinit(self: *CspViolation, allocator: std.mem.Allocator) void {
        allocator.free(self.blocked_uri);
    }
};

pub const DirectiveEntry = struct {
    directive: Directive,
    sources: std.ArrayList(SourceExpr) = .empty,

    fn has(self: *const DirectiveEntry, kind: std.meta.Tag(SourceExpr)) bool {
        for (self.sources.items) |s| if (s == kind) return true;
        return false;
    }

    fn matches(self: *const DirectiveEntry, document_origin: *const origin_mod.Origin, url: []const u8, is_redirected: bool) bool {
        // The answer must not depend on memory being left, so the parts of the URL go on the stack.
        var buf: [max_parsed_bytes]u8 = undefined;
        var fixed = std.heap.FixedBufferAllocator.init(&buf);
        const parsed = origin_mod.ParsedUrl.parse(fixed.allocator(), origin_mod.withoutOpaquePath(url)) catch |err| switch (err) {
            error.OutOfMemory => unreachable,
            else => return false,
        };
        const target_origin = origin_mod.Origin.fromParsedUrl(fixed.allocator(), &parsed) catch unreachable;

        for (self.sources.items) |s| {
            switch (s) {
                .none, .unsafe_inline, .unsafe_eval, .unsafe_hashes, .strict_dynamic, .nonce, .hash => {},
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
                    if (matchesSelf(document_origin, &target_origin)) return true;
                },
                .scheme => |allowed_scheme| {
                    if (schemeMatches(allowed_scheme, parsed.scheme)) return true;
                },
                .host => |hs| {
                    if (matchesHostSource(hs, document_origin, &parsed, is_redirected)) return true;
                },
            }
        }

        return false;
    }

    pub fn deinit(self: *DirectiveEntry, allocator: std.mem.Allocator) void {
        for (self.sources.items) |*s| s.deinit(allocator);
        self.sources.deinit(allocator);
    }
};

pub const CspPolicy = struct {
    allocator: std.mem.Allocator,
    /// What it was read from.
    text: []u8 = &.{},
    directives: std.ArrayList(DirectiveEntry) = .empty,
    violations: std.ArrayList(CspViolation) = .empty,

    pub fn parse(allocator: std.mem.Allocator, header_value: []const u8) !CspPolicy {
        if (header_value.len > max_policy_bytes) return error.PolicyTooLarge;

        var policy = CspPolicy{ .allocator = allocator };
        errdefer policy.deinit();
        policy.text = try allocator.dupe(u8, header_value);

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
                if (entry.sources.items.len >= max_sources_per_directive) return error.PolicyTooLarge;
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
        self.allocator.free(self.text);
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
        // The only one with two steps in between: `child-src`, then `script-src`.
        if (d == .worker_src) for ([_]Directive{ .worker_src, .child_src, .script_src }) |w| {
            if (self.findDirective(w)) |e| return e;
        };
        var wanted: ?Directive = d;
        while (wanted) |w| : (wanted = w.fallback()) {
            if (self.findDirective(w)) |e| return e;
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
        return self.allowsUrl(directive, document_origin, target_url orelse return self.allowsInline(directive, nonce, null), nonce, false);
    }

    fn allowsUrl(self: *const CspPolicy, directive: Directive, document_origin: *const origin_mod.Origin, url: []const u8, nonce: ?[]const u8, is_redirected: bool) bool {
        const entry = self.effectiveDirective(directive) orelse return true;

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
        // With this only a nonce lets one of the parser load. `CspList` knows the others.
        if (directive.isForScript() and entry.has(.strict_dynamic)) return false;
        return entry.matches(document_origin, url, is_redirected);
    }

    /// CSP3, "Does resource hint request violate policy?": anything in the page could use the file,
    /// so any directive for files can allow it. That `default-src` itself can is missing there.
    fn allowsHint(self: *const CspPolicy, document_origin: *const origin_mod.Origin, url: []const u8, is_redirected: bool) bool {
        const default = self.findDirective(.default_src) orelse return true;
        if (default.matches(document_origin, url, is_redirected)) return true;
        for (self.directives.items) |*entry| {
            if (entry.directive.isForFiles() and entry.matches(document_origin, url, is_redirected)) return true;
        }
        return false;
    }

    /// Whether inline script or style may be used. `text` is what a hash source has to match, which
    /// allows an attribute only together with 'unsafe-hashes'.
    pub fn allowsInline(self: *const CspPolicy, directive: Directive, nonce: ?[]const u8, text: ?[]const u8) bool {
        const entry = self.effectiveDirective(directive) orelse return true;
        const is_attribute = directive.isAttribute();
        for (entry.sources.items) |*s| switch (s.*) {
            .nonce => |allowed| if (nonce) |given| {
                if (!is_attribute and std.mem.eql(u8, allowed, given)) return true;
            },
            .hash => |*hash| if (text) |t| {
                if (is_attribute and !entry.has(.unsafe_hashes)) continue;
                if (hash.matches(t)) return true;
            },
            else => {},
        };
        // A policy that names what may run gives 'unsafe-inline' only for browsers that cannot read that.
        if (entry.has(.nonce) or entry.has(.hash)) return false;
        if (directive.isForScript() and entry.has(.strict_dynamic)) return false;
        return entry.has(.unsafe_inline);
    }

    /// Whether scripts that a script inserts may run. That says nothing about their event handlers.
    fn isStrictDynamic(self: *const CspPolicy, directive: Directive) bool {
        if (!directive.isForScript() or directive.isAttribute()) return false;
        const entry = self.effectiveDirective(directive) orelse return false;
        return entry.has(.strict_dynamic);
    }

    /// Whether script may turn text into code. Neither nonces nor hashes can allow that.
    pub fn allowsEval(self: *const CspPolicy) bool {
        const entry = self.effectiveDirective(.script_src) orelse return true;
        return entry.has(.unsafe_eval);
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
            const uri = try strippedUrl(self.allocator, target_url orelse "inline");
            errdefer self.allocator.free(uri);
            try self.violations.append(self.allocator, .{
                .directive = directive,
                .blocked_uri = uri,
            });
        }
        return false;
    }
};

/// All policies of one document. Each of them has to allow a request.
pub const CspList = struct {
    allocator: std.mem.Allocator,
    entries: std.ArrayList(Entry) = .empty,
    violations: std.ArrayList(CspViolation) = .empty,
    /// What 'self' means where the document has an opaque origin: the origin of its address, or of the
    /// document that it was made of.
    self_origin: ?origin_mod.Origin = null,
    /// The element the document is parsed up to, where ids follow document order.
    position: u32 = std.math.maxInt(u32),

    pub const Entry = struct {
        policy: CspPolicy,
        /// The `<meta>` element that holds the policy, or null for a policy of the response.
        node: ?u32 = null,
        /// Whether the policy covers what comes before its element, because script inserted it.
        everywhere: bool = false,
    };

    pub fn init(allocator: std.mem.Allocator) CspList {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *CspList) void {
        for (self.entries.items) |*e| e.policy.deinit();
        self.entries.deinit(self.allocator);
        if (self.self_origin) |*origin| origin.deinit(self.allocator);
        for (self.violations.items) |*v| v.deinit(self.allocator);
        self.violations.deinit(self.allocator);
    }

    fn selfOf(self: *const CspList, document_origin: *const origin_mod.Origin) *const origin_mod.Origin {
        return if (self.self_origin) |*origin| origin else document_origin;
    }

    /// Adds the policies of a `Content-Security-Policy` header, which commas separate. Several
    /// headers count as one whose values are joined with commas.
    pub fn addHeader(self: *CspList, value: []const u8) !void {
        if (value.len > max_policy_bytes) return error.PolicyTooLarge;
        var it = std.mem.splitScalar(u8, value, ',');
        while (it.next()) |serialized| try self.add(.{ .policy = try CspPolicy.parse(self.allocator, serialized) });
    }

    /// Adds the policies that are in force in the document which makes another one out of its own, such as
    /// `about:srcdoc`.
    pub fn inherit(self: *CspList, creator: *const CspList) !void {
        for (creator.entries.items) |*e| {
            if (creator.inForce(e)) try self.add(.{ .policy = try CspPolicy.parse(self.allocator, e.policy.text) });
        }
    }

    /// Adds the policy of the `<meta>` element `node`. Its content is a single policy, so a comma
    /// separates nothing, and it cannot say who may frame the document.
    pub fn addMeta(self: *CspList, content: []const u8, node: u32, by_script: bool) !void {
        var policy = try CspPolicy.parse(self.allocator, content);
        for (policy.directives.items, 0..) |*d, i| {
            if (d.directive != .frame_ancestors) continue;
            d.deinit(self.allocator);
            _ = policy.directives.orderedRemove(i);
            break;
        }
        try self.add(.{ .policy = policy, .node = node, .everywhere = by_script });
    }

    /// Whether a policy says who may frame the document.
    pub fn hasAncestors(self: *const CspList) bool {
        for (self.entries.items) |*e| if (e.policy.findDirective(.frame_ancestors) != null) return true;
        return false;
    }

    pub fn hasMeta(self: *const CspList, node: u32) bool {
        for (self.entries.items) |e| if (e.node == node) return true;
        return false;
    }

    fn add(self: *CspList, entry: Entry) !void {
        var owned = entry;
        errdefer owned.policy.deinit();
        if (owned.policy.directives.items.len == 0) return owned.policy.deinit();
        if (self.entries.items.len >= max_policies) return error.TooManyPolicies;
        try self.entries.append(self.allocator, owned);
    }

    fn inForce(self: *const CspList, entry: *const Entry) bool {
        return if (entry.node) |node| entry.everywhere or node < self.position else true;
    }

    pub fn allows(
        self: *const CspList,
        directive: Directive,
        document_origin: *const origin_mod.Origin,
        target_url: ?[]const u8,
        nonce: ?[]const u8,
    ) bool {
        for (self.entries.items) |*e| {
            if (self.inForce(e) and !e.policy.allows(directive, self.selfOf(document_origin), target_url, nonce)) return false;
        }
        return true;
    }

    /// Evaluates `allows(...)` and records a bounded `CspViolation` for each policy that blocks.
    /// `inline_text` is the script or style itself when there is no `target_url`.
    pub fn enforce(
        self: *CspList,
        directive: Directive,
        document_origin: *const origin_mod.Origin,
        target_url: ?[]const u8,
        nonce: ?[]const u8,
        inline_text: ?[]const u8,
    ) !bool {
        const url = target_url orelse return self.enforceInline(directive, nonce, inline_text, false);
        var allowed = true;
        for (self.entries.items) |*e| {
            if (!self.inForce(e)) continue;
            if (e.policy.allows(directive, self.selfOf(document_origin), url, nonce)) continue;
            allowed = false;
            try self.record(directive, url);
        }
        return allowed;
    }

    /// `enforce` for the text of a script, a style or an attribute. `is_by_script` says that another
    /// script inserted the element, which 'strict-dynamic' trusts.
    pub fn enforceInline(self: *CspList, directive: Directive, nonce: ?[]const u8, text: ?[]const u8, is_by_script: bool) !bool {
        var allowed = true;
        for (self.entries.items) |*e| {
            if (!self.inForce(e)) continue;
            if (is_by_script and e.policy.isStrictDynamic(directive)) continue;
            if (e.policy.allowsInline(directive, nonce, text)) continue;
            allowed = false;
            try self.record(directive, "inline");
        }
        return allowed;
    }

    /// A file that is about to be asked for.
    pub const Request = struct {
        directive: Directive,
        url: []const u8,
        /// The address that the page gave, when a redirect led from there to `url`.
        first_url: ?[]const u8 = null,
        nonce: ?[]const u8 = null,
        /// Whether nothing in the page uses the file yet, as with `rel=prefetch`.
        is_hint: bool = false,
        /// Whether a script inserted the element that asks, or `import()` asks, which 'strict-dynamic'
        /// trusts.
        is_by_script: bool = false,
    };

    /// Like `enforce`. What it records never says where a redirect led.
    pub fn enforceRequest(self: *CspList, document_origin: *const origin_mod.Origin, request: Request) !bool {
        const is_redirected = request.first_url != null;
        var allowed = true;
        for (self.entries.items) |*e| {
            if (!self.inForce(e)) continue;
            const ok = if (request.is_hint)
                e.policy.allowsHint(self.selfOf(document_origin), request.url, is_redirected)
            else
                (request.is_by_script and e.policy.isStrictDynamic(request.directive)) or
                    e.policy.allowsUrl(request.directive, self.selfOf(document_origin), request.url, request.nonce, is_redirected);
            if (ok) continue;
            allowed = false;
            try self.record(request.directive, request.first_url orelse request.url);
        }
        return allowed;
    }

    /// Like `enforce`, for `eval` and functions made from text.
    pub fn enforceEval(self: *CspList) !bool {
        var allowed = true;
        for (self.entries.items) |*e| {
            if (!self.inForce(e) or e.policy.allowsEval()) continue;
            allowed = false;
            try self.record(.script_src, "eval");
        }
        return allowed;
    }

    fn record(self: *CspList, directive: Directive, blocked: []const u8) !void {
        if (self.violations.items.len >= max_violations) return;
        const uri = try strippedUrl(self.allocator, blocked);
        errdefer self.allocator.free(uri);
        try self.violations.append(self.allocator, .{ .directive = directive, .blocked_uri = uri });
    }
};

/// CSP, "strip URL for use in reports": only the scheme of what is not HTTP, such as a `data:` URL, and no
/// name, password or fragment. What is no URL stays. An address that is too long to be asked for is cut.
pub fn strippedUrl(allocator: std.mem.Allocator, url: []const u8) ![]u8 {
    const colon = std.mem.indexOfScalar(u8, url, ':') orelse return allocator.dupe(u8, cut(url, origin_mod.max_url_bytes));
    const scheme = url[0..@min(colon, origin_mod.max_scheme_bytes)];
    if (!std.ascii.eqlIgnoreCase(scheme, "http") and !std.ascii.eqlIgnoreCase(scheme, "https")) return allocator.dupe(u8, scheme);
    var rest = cut(url, origin_mod.max_url_bytes)[colon + 1 ..];
    rest = rest[0 .. std.mem.indexOfScalar(u8, rest, '#') orelse rest.len];
    const slashes = "//";
    if (!std.mem.startsWith(u8, rest, slashes)) return std.mem.concat(allocator, u8, &.{ scheme, ":", rest });
    rest = rest[slashes.len..];
    const authority = rest[0 .. std.mem.indexOfAny(u8, rest, "/?\\") orelse rest.len];
    if (std.mem.lastIndexOfScalar(u8, authority, '@')) |at| rest = rest[at + 1 ..];
    return std.mem.concat(allocator, u8, &.{ scheme, "://", rest });
}

/// The start of `text`, without a part of a character at its end.
fn cut(text: []const u8, max: usize) []const u8 {
    if (text.len <= max) return text;
    var end = max;
    while (end > 0 and text[end] & 0xc0 == 0x80) end -= 1;
    return text[0..end];
}

/// A scheme also allows its secure version.
fn schemeMatches(allowed: []const u8, scheme: []const u8) bool {
    if (std.mem.eql(u8, scheme, allowed)) return true;
    return (std.mem.eql(u8, allowed, "http") and std.mem.eql(u8, scheme, "https")) or
        (std.mem.eql(u8, allowed, "ws") and std.mem.eql(u8, scheme, "wss"));
}

/// `'self'` also covers the WebSockets of the same host and port.
fn matchesSelf(self: *const origin_mod.Origin, target: *const origin_mod.Origin) bool {
    if (self.isSameOrigin(target)) return true;
    if (self.is_opaque or target.is_opaque or !std.mem.eql(u8, self.host, target.host)) return false;
    const secure = std.mem.eql(u8, target.scheme, "https") or std.mem.eql(u8, target.scheme, "wss");
    if (!secure and !(std.mem.eql(u8, self.scheme, "http") and std.mem.eql(u8, target.scheme, "ws"))) return false;
    return self.port == target.port or
        (self.port == origin_mod.defaultPort(self.scheme) and target.port == origin_mod.defaultPort(target.scheme));
}

fn matchesHostSource(
    hs: SourceExpr.HostSource,
    doc_origin: *const origin_mod.Origin,
    target: *const origin_mod.ParsedUrl,
    is_redirected: bool,
) bool {
    if (hs.scheme) |sc| {
        if (!schemeMatches(sc, target.scheme)) return false;
    } else if (!doc_origin.is_opaque) {
        if (!schemeMatches(doc_origin.scheme, target.scheme)) return false;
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

    // The path would tell the page where a redirect led.
    if (!is_redirected) if (hs.path) |p| {
        if (std.mem.endsWith(u8, p, "/")) {
            if (!std.mem.startsWith(u8, target.path, p)) return false;
        } else {
            if (!std.mem.eql(u8, target.path, p)) return false;
        }
    };
    return true;
}

/// `'sha256-...'`, `'sha384-...'` or `'sha512-...'`. A digest of the wrong length is still a hash source,
/// which matches nothing.
fn parseHash(allocator: std.mem.Allocator, tok: []const u8) !?SourceExpr.Hash {
    if (tok.len < 10 or tok[0] != '\'' or tok[7] != '-' or tok[tok.len - 1] != '\'') return null;
    var name: [6]u8 = undefined;
    const algorithm = std.meta.stringToEnum(@FieldType(SourceExpr.Hash, "algorithm"), std.ascii.lowerString(&name, tok[1..7])) orelse return null;
    const value = tok[8 .. tok.len - 1];
    const digits = std.mem.trimEnd(u8, value, "=");
    if (digits.len == 0 or value.len - digits.len > 2) return null;
    for (digits) |c| switch (c) {
        'a'...'z', 'A'...'Z', '0'...'9', '+', '/', '-', '_' => {},
        else => return null,
    };
    const digest = try allocator.dupe(u8, value);
    std.mem.replaceScalar(u8, digest, '-', '+');
    std.mem.replaceScalar(u8, digest, '_', '/');
    return .{ .algorithm = algorithm, .digest = digest };
}

fn parseSourceExpr(allocator: std.mem.Allocator, tok: []const u8) !?SourceExpr {
    if (tok.len == 0) return null;
    if (std.ascii.eqlIgnoreCase(tok, "'none'")) return .none;
    if (std.ascii.eqlIgnoreCase(tok, "'self'")) return .self;
    if (std.ascii.eqlIgnoreCase(tok, "'unsafe-inline'")) return .unsafe_inline;
    if (std.ascii.eqlIgnoreCase(tok, "'unsafe-eval'")) return .unsafe_eval;
    if (std.ascii.eqlIgnoreCase(tok, "'unsafe-hashes'")) return .unsafe_hashes;
    if (std.ascii.eqlIgnoreCase(tok, "'strict-dynamic'")) return .strict_dynamic;
    if (std.mem.eql(u8, tok, "*")) return .wildcard;

    if (tok.len > 8 and std.ascii.startsWithIgnoreCase(tok, "'nonce-") and tok[tok.len - 1] == '\'') {
        const val = tok[7 .. tok.len - 1];
        if (val.len == 0) return null;
        return .{ .nonce = try allocator.dupe(u8, val) };
    }

    if (try parseHash(allocator, tok)) |hash| return .{ .hash = hash };

    // Scheme source: e.g. "https:", "data:", "blob:"
    if (tok[tok.len - 1] == ':' and tok.len >= 2 and std.mem.indexOfScalar(u8, tok[0 .. tok.len - 1], '/') == null) {
        const sc = try allocator.alloc(u8, tok.len - 1);
        for (tok[0 .. tok.len - 1], 0..) |c, i| sc[i] = std.ascii.toLower(c);
        return .{ .scheme = sc };
    }

    // Ignore unknown single-quoted keywords
    if (tok[0] == '\'' and tok[tok.len - 1] == '\'') return null;

    // Host source: [scheme://]host[:port][path]
    const scheme_end = std.mem.indexOf(u8, tok, "://");
    const rest = if (scheme_end) |idx| tok[idx + 3 ..] else tok;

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

    const scheme_lower = if (scheme_end) |idx| try std.ascii.allocLowerString(allocator, tok[0..idx]) else null;
    errdefer if (scheme_lower) |s| allocator.free(s);
    const host_lower = try std.ascii.allocLowerString(allocator, host_raw);
    errdefer allocator.free(host_lower);

    const path_dup: ?[]u8 = if (path_raw) |p| try allocator.dupe(u8, p) else null;

    return .{
        .host = .{
            .scheme = scheme_lower,
            .host = host_lower,
            .port = port_opt,
            .wildcard_port = wildcard_port,
            .path = path_dup,
        },
    };
}
