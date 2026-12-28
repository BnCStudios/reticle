const std = @import("std");
const storage_mod = @import("storage");
const js_mod = @import("js");
const hosted_mod = @import("hosted.zig");

const JsObject = js_mod.value.JsObject;
const JsPromise = js_mod.value.JsPromise;

pub const max_fetch_routes: usize = 128;
pub const max_fetch_logs: usize = 256;

pub const max_headers_per_object: usize = 64;

pub const CredentialsMode = enum {
    omit,
    same_origin,
    include,

    pub fn parse(raw: []const u8) CredentialsMode {
        const s = std.mem.trim(u8, raw, " \t\r\n");
        if (std.ascii.eqlIgnoreCase(s, "omit")) return .omit;
        if (std.ascii.eqlIgnoreCase(s, "include")) return .include;
        return .same_origin;
    }

    pub fn name(self: CredentialsMode) []const u8 {
        return switch (self) {
            .omit => "omit",
            .same_origin => "same-origin",
            .include => "include",
        };
    }
};

pub const FetchMode = enum {
    cors,
    no_cors,
    same_origin,

    pub fn parse(raw: []const u8) FetchMode {
        const s = std.mem.trim(u8, raw, " \t\r\n");
        if (std.ascii.eqlIgnoreCase(s, "no-cors")) return .no_cors;
        if (std.ascii.eqlIgnoreCase(s, "same-origin")) return .same_origin;
        return .cors;
    }

    pub fn name(self: FetchMode) []const u8 {
        return switch (self) {
            .cors => "cors",
            .no_cors => "no-cors",
            .same_origin => "same-origin",
        };
    }
};

pub const FetchHeader = struct {
    name: []const u8,
    value: []const u8,
};

pub const OwnedHeader = struct {
    name: []u8,
    value: []u8,

    pub fn deinit(self: *OwnedHeader, allocator: std.mem.Allocator) void {
        allocator.free(self.name);
        allocator.free(self.value);
    }
};

pub const FetchRouteSpec = struct {
    url: []const u8,
    /// Optional HTTP method filter (e.g. "GET", "POST", "OPTIONS"). `null` matches any method.
    method: ?[]const u8 = null,
    status: u16 = 200,
    status_text: []const u8 = "OK",
    body: []const u8 = "",
    headers: []const FetchHeader = &.{},
    set_cookies: []const []const u8 = &.{},
    /// Deterministic virtual-clock delay before the response resolves (allows mid-flight abort/timeout tests).
    delay_ms: u64 = 0,
};

pub const FetchRoute = struct {
    url: []u8,
    method: ?[]u8 = null,
    status: u16 = 200,
    status_text: []u8,
    body: []u8,
    headers: []OwnedHeader,
    set_cookies: [][]u8,
    delay_ms: u64 = 0,

    pub fn deinit(self: *FetchRoute, allocator: std.mem.Allocator) void {
        allocator.free(self.url);
        if (self.method) |m| allocator.free(m);
        allocator.free(self.status_text);
        allocator.free(self.body);
        for (self.headers) |*h| h.deinit(allocator);
        if (self.headers.len > 0) allocator.free(self.headers);
        for (self.set_cookies) |c| allocator.free(c);
        if (self.set_cookies.len > 0) allocator.free(self.set_cookies);
    }

    pub fn getHeader(self: *const FetchRoute, name: []const u8) ?[]const u8 {
        for (self.headers) |h| {
            if (std.ascii.eqlIgnoreCase(h.name, name)) return h.value;
        }
        return null;
    }

    pub fn corsHeaders(self: *const FetchRoute) storage_mod.policy.CorsResponseHeaders {
        return .{
            .allow_origin = self.getHeader("access-control-allow-origin"),
            .allow_credentials = self.getHeader("access-control-allow-credentials"),
            .allow_methods = self.getHeader("access-control-allow-methods"),
            .allow_headers = self.getHeader("access-control-allow-headers"),
            .max_age = self.getHeader("access-control-max-age"),
        };
    }
};

pub const FetchOutcome = enum {
    ok,
    aborted,
    ssrf_blocked,
    csp_blocked,
    cors_blocked,
    network_error,
};

pub const FetchLogEntry = struct {
    request_id: u64,
    url: []u8,
    method: []u8,
    body: []u8,
    cookie_header: []u8,
    content_type: []u8,
    credentials: CredentialsMode,
    is_preflight: bool = false,
    status: u16 = 0,
    outcome: FetchOutcome = .ok,

    pub fn deinit(self: *FetchLogEntry, allocator: std.mem.Allocator) void {
        allocator.free(self.url);
        allocator.free(self.method);
        allocator.free(self.body);
        allocator.free(self.cookie_header);
        allocator.free(self.content_type);
    }
};

/// An `AbortSignal.timeout` that is not over.
pub const SignalTimeout = struct { due_ms: u64, signal: *JsObject };

pub const InFlightFetch = struct {
    id: u32,
    request_id: u64,
    due_ms: u64,
    signal: ?*JsObject,
    promise: *JsPromise,
    response_obj: *JsObject,
    url: []u8,
    status: u16,
    status_text: []u8,
    mime_type: []u8,
    body_len: usize,
    set_cookies: [][]u8,
    apply_cookies: bool,
    settled: bool = false,

    pub fn deinit(self: *InFlightFetch, allocator: std.mem.Allocator) void {
        allocator.free(self.url);
        allocator.free(self.status_text);
        allocator.free(self.mime_type);
        for (self.set_cookies) |c| allocator.free(c);
        if (self.set_cookies.len > 0) allocator.free(self.set_cookies);
    }
};

pub const FetchState = struct {
    allocator: std.mem.Allocator,
    /// That of the page, for a frame. The routes and the log are there.
    page: ?*FetchState = null,
    routes: std.ArrayList(FetchRoute) = .empty,
    logs: std.ArrayList(FetchLogEntry) = .empty,
    signal_timeouts: std.ArrayList(SignalTimeout) = .empty,
    in_flight: std.ArrayList(InFlightFetch) = .empty,
    next_flight_id: u32 = 1,
    /// What the host was asked for.
    open: hosted_mod.List = .empty,
    /// Never starts again, so that a late answer finds no other fetch. That of the page counts for all.
    next_open_id: u64 = 1,
    /// How many are in `open` here and in the frames. Only that of the page has it.
    open_count: usize = 0,

    pub fn init(allocator: std.mem.Allocator) FetchState {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *FetchState) void {
        self.clearDocumentState();
        self.signal_timeouts.deinit(self.allocator);
        self.in_flight.deinit(self.allocator);
        self.open.deinit(self.allocator);
        for (self.routes.items) |*r| r.deinit(self.allocator);
        self.routes.deinit(self.allocator);
        for (self.logs.items) |*l| l.deinit(self.allocator);
        self.logs.deinit(self.allocator);
    }

    /// Clears per-document JS objects (AbortSignals and pending fetches) on navigation.
    pub fn clearDocumentState(self: *FetchState) void {
        self.signal_timeouts.clearRetainingCapacity();
        for (self.in_flight.items) |*f| f.deinit(self.allocator);
        self.in_flight.clearRetainingCapacity();
        self.next_flight_id = 1;
        self.clearOpen();
    }

    pub fn clearOpen(self: *FetchState) void {
        self.ofPage().open_count -= self.open.items.len;
        for (self.open.items) |*open| open.deinit(self.allocator);
        self.open.clearRetainingCapacity();
    }

    pub fn ofPage(self: *FetchState) *FetchState {
        return self.page orelse self;
    }

    pub fn clearLogs(self: *FetchState) void {
        for (self.logs.items) |*l| l.deinit(self.allocator);
        self.logs.clearRetainingCapacity();
    }

    pub fn addRoute(self: *FetchState, spec: FetchRouteSpec) !void {
        const alloc = self.allocator;
        const url_dup = try alloc.dupe(u8, spec.url);
        errdefer alloc.free(url_dup);
        const method_dup: ?[]u8 = if (spec.method) |m| try alloc.dupe(u8, m) else null;
        errdefer if (method_dup) |m| alloc.free(m);
        const st_dup = try alloc.dupe(u8, spec.status_text);
        errdefer alloc.free(st_dup);
        const body_dup = try alloc.dupe(u8, spec.body);
        errdefer alloc.free(body_dup);

        var hdrs: []OwnedHeader = &.{};
        if (spec.headers.len > 0) {
            hdrs = try alloc.alloc(OwnedHeader, spec.headers.len);
            var filled: usize = 0;
            errdefer {
                for (hdrs[0..filled]) |*h| h.deinit(alloc);
                alloc.free(hdrs);
            }
            for (spec.headers) |h| {
                const n = try alloc.dupe(u8, h.name);
                errdefer alloc.free(n);
                const v = try alloc.dupe(u8, h.value);
                hdrs[filled] = .{ .name = n, .value = v };
                filled += 1;
            }
        }
        errdefer {
            for (hdrs) |*h| h.deinit(alloc);
            if (hdrs.len > 0) alloc.free(hdrs);
        }

        var cks: [][]u8 = &.{};
        if (spec.set_cookies.len > 0) {
            cks = try alloc.alloc([]u8, spec.set_cookies.len);
            var filled: usize = 0;
            errdefer {
                for (cks[0..filled]) |c| alloc.free(c);
                alloc.free(cks);
            }
            for (spec.set_cookies) |c| {
                cks[filled] = try alloc.dupe(u8, c);
                filled += 1;
            }
        }
        errdefer {
            for (cks) |c| alloc.free(c);
            if (cks.len > 0) alloc.free(cks);
        }

        const new_route = FetchRoute{
            .url = url_dup,
            .method = method_dup,
            .status = spec.status,
            .status_text = st_dup,
            .body = body_dup,
            .headers = hdrs,
            .set_cookies = cks,
            .delay_ms = spec.delay_ms,
        };

        // Replace existing route with identical url + method.
        for (self.routes.items) |*r| {
            const same_method = (r.method == null and new_route.method == null) or
                (r.method != null and new_route.method != null and std.ascii.eqlIgnoreCase(r.method.?, new_route.method.?));
            if (same_method and std.mem.eql(u8, r.url, new_route.url)) {
                r.deinit(alloc);
                r.* = new_route;
                return;
            }
        }

        if (self.routes.items.len >= max_fetch_routes) return error.RouteLimitExceeded;
        try self.routes.append(alloc, new_route);
    }

    pub fn findRoute(self: *const FetchState, url: []const u8, method: []const u8) ?*const FetchRoute {
        if (self.page) |page| return page.findRoute(url, method);
        // Exact method match takes priority over wildcard-method route.
        for (self.routes.items) |*r| {
            if (r.method) |rm| {
                if (std.ascii.eqlIgnoreCase(rm, method) and std.mem.eql(u8, r.url, url)) {
                    return r;
                }
            }
        }
        for (self.routes.items) |*r| {
            if (r.method == null and std.mem.eql(u8, r.url, url)) {
                return r;
            }
        }
        return null;
    }

    pub fn recordLog(
        self: *FetchState,
        request_id: u64,
        url: []const u8,
        method: []const u8,
        body: []const u8,
        cookie_header: []const u8,
        content_type: []const u8,
        credentials: CredentialsMode,
        is_preflight: bool,
        status: u16,
        outcome: FetchOutcome,
    ) !void {
        if (self.page) |page| return page.recordLog(request_id, url, method, body, cookie_header, content_type, credentials, is_preflight, status, outcome);
        const alloc = self.allocator;
        const u_d = try alloc.dupe(u8, url);
        errdefer alloc.free(u_d);
        const m_d = try alloc.dupe(u8, method);
        errdefer alloc.free(m_d);
        const b_d = try alloc.dupe(u8, body);
        errdefer alloc.free(b_d);
        const c_d = try alloc.dupe(u8, cookie_header);
        errdefer alloc.free(c_d);
        const ct_d = try alloc.dupe(u8, content_type);
        errdefer alloc.free(ct_d);

        if (self.logs.items.len >= max_fetch_logs) {
            self.logs.items[0].deinit(alloc);
            _ = self.logs.orderedRemove(0);
        }
        try self.logs.append(alloc, .{
            .request_id = request_id,
            .url = u_d,
            .method = m_d,
            .body = b_d,
            .cookie_header = c_d,
            .content_type = ct_d,
            .credentials = credentials,
            .is_preflight = is_preflight,
            .status = status,
            .outcome = outcome,
        });
    }

    /// Returns the earliest due timestamp across pending AbortSignal timeouts and in-flight fetches.
    pub fn nextAsyncDueMs(self: *const FetchState, target_ms: u64) ?u64 {
        const next = hosted_mod.nextMs(self);
        var best: ?u64 = if (next <= target_ms) next else null;
        for (self.signal_timeouts.items) |timeout| {
            if (timeout.due_ms <= target_ms) best = @min(best orelse timeout.due_ms, timeout.due_ms);
        }
        for (self.in_flight.items) |f| {
            if (f.settled) continue;
            if (f.due_ms <= target_ms) {
                best = if (best) |b| @min(b, f.due_ms) else f.due_ms;
            }
        }
        return best;
    }
};
