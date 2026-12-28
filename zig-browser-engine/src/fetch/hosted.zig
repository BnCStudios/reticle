//! Fetches that the host carries out over a network, one request and one answer at a time. What the
//! Fetch standard decides is decided here: credentials, preflights, redirects and what script may see.
//! The host only moves bytes, so a host that forgets a rule cannot break one.
//!
//! A registered route (`BrowserEngine.addFetchRoute`) goes before the host.

const std = @import("std");
const js_mod = @import("js");
const net_mod = @import("net");
const storage_mod = @import("storage");
const devtools_mod = @import("../devtools.zig");
const security_mod = @import("../security.zig");
const abort_mod = @import("abort.zig");
const body_mod = @import("body.zig");
const headers_mod = @import("headers.zig");
const host_mod = @import("host.zig");
const response_mod = @import("response.zig");
const state_mod = @import("state.zig");

const Allocator = std.mem.Allocator;
const FetchHeader = state_mod.FetchHeader;
const FetchHost = host_mod.FetchHost;
const JsObject = js_mod.value.JsObject;
const JsPromise = js_mod.value.JsPromise;
const Origin = storage_mod.Origin;
const OwnedHeader = state_mod.OwnedHeader;
const policy = storage_mod.policy;

/// More than this at once fail, those of all windows of a page together.
pub const max_open = 256;
const max_redirects = 20;
const unknown_reason = "net::ERR_FAILED";

/// What the engine asks the host to send, as it is.
pub const Request = struct {
    /// For `BrowserEngine.finishFetch`. No later fetch of the engine has the same.
    id: u64,
    /// What clients of DevTools know the request by.
    network_id: u64 = 0,
    place: devtools_mod.Place = .{},
    is_preflight: bool = false,
    /// Absolute, `http` or `https`, without a fragment.
    url: []const u8,
    method: []const u8,
    /// With `Cookie` and `Origin` where they belong. The names are in lower case and none is there twice.
    headers: []const FetchHeader,
    body: []const u8,
};

/// What came back for exactly this request. The engine follows redirects itself.
pub const Answer = struct {
    status: u16,
    status_text: []const u8 = "",
    /// No server has redirected: a client of DevTools has put the `Location` in the place of the address.
    is_moved: bool = false,
    /// All of them, `Set-Cookie` as often as it came.
    headers: []const FetchHeader = &.{},
    body: []const u8 = "",
};

/// How the host sends what `fetch` asks for. Without one, only registered routes answer.
pub const Fetcher = struct {
    ctx: ?*anyopaque = null,
    /// Must not call the engine, and has to copy what it needs of `request`. An error ends the fetch.
    start: *const fn (ctx: ?*anyopaque, request: Request) anyerror!void,
    /// Nothing waits for the answer any more. Not called when the document goes.
    cancel: ?*const fn (ctx: ?*anyopaque, id: u64) void = null,
};

pub const RedirectMode = enum {
    follow,
    @"error",
    manual,

    pub fn parse(raw: []const u8) ?RedirectMode {
        return std.meta.stringToEnum(RedirectMode, raw);
    }
};

const OwnedAnswer = struct {
    status: u16,
    status_text: []u8,
    is_moved: bool,
    headers: []OwnedHeader,
    body: []u8,

    fn copy(allocator: Allocator, answer: Answer) !OwnedAnswer {
        const text = try allocator.dupe(u8, answer.status_text);
        errdefer allocator.free(text);
        const body = try allocator.dupe(u8, answer.body);
        errdefer allocator.free(body);
        return .{ .status = answer.status, .status_text = text, .is_moved = answer.is_moved, .headers = try copyHeaders(allocator, answer.headers), .body = body };
    }

    fn deinit(self: *OwnedAnswer, allocator: Allocator) void {
        allocator.free(self.status_text);
        allocator.free(self.body);
        freeHeaders(allocator, self.headers);
    }

    fn header(self: *const OwnedAnswer, name: []const u8) ?[]const u8 {
        for (self.headers) |h| if (std.ascii.eqlIgnoreCase(h.name, name)) return h.value;
        return null;
    }

    fn corsHeaders(self: *const OwnedAnswer) policy.CorsResponseHeaders {
        return .{
            .allow_origin = self.header("access-control-allow-origin"),
            .allow_credentials = self.header("access-control-allow-credentials"),
            .allow_methods = self.header("access-control-allow-methods"),
            .allow_headers = self.header("access-control-allow-headers"),
            .max_age = self.header("access-control-max-age"),
        };
    }

    fn isRedirect(self: *const OwnedAnswer) bool {
        return switch (self.status) {
            301, 302, 303, 307, 308 => self.header("location") != null,
            else => false,
        };
    }
};

/// A fetch that is not over.
pub const Open = struct {
    id: u64,
    /// For the events of the DevTools protocol.
    request_id: u64,
    promise: *JsPromise,
    signal: ?*JsObject,
    url: []u8,
    method: []u8,
    headers: std.ArrayList(OwnedHeader),
    body: []u8,
    mode: state_mod.FetchMode,
    credentials: state_mod.CredentialsMode,
    redirect: RedirectMode,
    redirects: u8 = 0,
    /// What the page asked for, once a redirect led away from it.
    first_url: []u8 = &.{},
    /// A redirect between two foreign origins, after which the page's origin is no longer told.
    is_tainted: bool = false,
    /// What was asked for last.
    stage: union(enum) {
        /// What clients of DevTools know it by.
        preflight: u64,
        actual,
    } = .actual,
    /// A failure has one of Chrome's names.
    answer: union(enum) { missing, failed: []const u8, here: OwnedAnswer } = .missing,

    pub fn deinit(self: *Open, allocator: Allocator) void {
        allocator.free(self.url);
        allocator.free(self.first_url);
        allocator.free(self.method);
        for (self.headers.items) |*h| h.deinit(allocator);
        self.headers.deinit(allocator);
        allocator.free(self.body);
        if (self.answer == .here) self.answer.here.deinit(allocator);
        self.* = undefined;
    }
};

pub const List = std.ArrayList(Open);

fn copyHeaders(allocator: Allocator, given: []const FetchHeader) ![]OwnedHeader {
    const made = try allocator.alloc(OwnedHeader, given.len);
    var filled: usize = 0;
    errdefer {
        for (made[0..filled]) |*h| h.deinit(allocator);
        allocator.free(made);
    }
    for (given, made) |from, *to| {
        const name = try allocator.dupe(u8, from.name);
        errdefer allocator.free(name);
        to.* = .{ .name = name, .value = try allocator.dupe(u8, from.value) };
        filled += 1;
    }
    return made;
}

fn freeHeaders(allocator: Allocator, headers: []OwnedHeader) void {
    for (headers) |*h| h.deinit(allocator);
    allocator.free(headers);
}

pub const Wanted = struct {
    request_id: u64,
    promise: *JsPromise,
    signal: ?*JsObject,
    url: []const u8,
    method: []const u8,
    /// Of the page's `Request`, with names in lower case.
    headers: []const policy.HeaderPair,
    body: []const u8,
    mode: state_mod.FetchMode,
    credentials: state_mod.CredentialsMode,
    redirect: RedirectMode,
};

/// Starts a fetch that the policies of the page allow.
pub fn begin(host: *FetchHost, wanted: Wanted) !void {
    const alloc = host.allocator;
    const list = &host.fetch_state.open;
    const all = host.fetch_state.ofPage();
    var headers: std.ArrayList(FetchHeader) = .empty;
    defer headers.deinit(alloc);
    for (wanted.headers) |h| {
        if (!isHeader(h.name, h.value) or isForbidden(h.name)) continue;
        if (wanted.mode == .no_cors and !policy.isSimpleHeader(h.name, h.value)) continue;
        try headers.append(alloc, .{ .name = h.name, .value = h.value });
    }

    var url_buf: [net_mod.url.max_url_bytes]u8 = undefined;
    // The host and `Response.url` do not get the fragment.
    const whole = wanted.url[0 .. std.mem.indexOfScalar(u8, wanted.url, '#') orelse wanted.url.len];
    const parsed = net_mod.url.Url.parse(whole) catch null;
    const href = if (parsed) |u| u.formatHref(&url_buf) catch null else null;
    const url = try alloc.dupe(u8, href orelse "");
    errdefer alloc.free(url);
    const method = try alloc.dupe(u8, wanted.method);
    errdefer alloc.free(method);
    const body = try alloc.dupe(u8, wanted.body);
    errdefer alloc.free(body);
    const own_headers = try copyHeaders(alloc, headers.items);
    errdefer freeHeaders(alloc, own_headers);

    var open: Open = .{
        .id = all.next_open_id,
        .request_id = wanted.request_id,
        .promise = wanted.promise,
        .signal = wanted.signal,
        .url = url,
        .method = method,
        .headers = .fromOwnedSlice(own_headers),
        .body = body,
        .mode = wanted.mode,
        .credentials = wanted.credentials,
        .redirect = wanted.redirect,
    };
    all.next_open_id += 1;
    const is_possible = href != null and all.open_count < max_open and isMethod(method) and
        (wanted.mode != .no_cors or policy.isSimpleMethod(method));
    // Counts as open while the host is asked, so that nothing after this can fail.
    try list.ensureUnusedCapacity(alloc, 1);
    if (!is_possible or !try ask(host, &open, false)) open.answer = .{ .failed = unknown_reason };
    list.appendAssumeCapacity(open);
    all.open_count += 1;
}

/// Sends the preflight that the request needs, or the request itself. Returns whether the host took it.
fn ask(host: *FetchHost, open: *Open, is_preflighted: bool) !bool {
    const alloc = host.allocator;
    const fetcher = host.fetcher.* orelse return false;
    var target = Origin.fromUrl(alloc, open.url) catch |err| return if (err == error.OutOfMemory) err else false;
    defer target.deinit(alloc);
    const is_own = isOwn(host, open, &target);
    if (!is_own and open.mode == .same_origin) return false;

    var arena_state: std.heap.ArenaAllocator = .init(alloc);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var headers: std.ArrayList(FetchHeader) = .empty;
    const own_origin = try originOf(host, open).serialize(arena);

    const pairs = try arena.alloc(policy.HeaderPair, open.headers.items.len);
    for (open.headers.items, pairs) |h, *pair| pair.* = .{ .name = h.name, .value = h.value };
    const needs_preflight = !is_preflighted and !is_own and open.mode == .cors and policy.needsPreflight(corsRequest(host, open, &target, pairs));
    open.stage = if (needs_preflight) .{ .preflight = host.devtools.nextRequestId() } else .actual;
    if (needs_preflight) {
        try headers.append(arena, .{ .name = "accept", .value = "*/*" });
        try headers.append(arena, .{ .name = "access-control-request-method", .value = open.method });
        if (try unsafeNames(arena, pairs)) |names| try headers.append(arena, .{ .name = "access-control-request-headers", .value = names });
        try headers.append(arena, .{ .name = "origin", .value = own_origin });
    } else {
        var has_accept = false;
        for (open.headers.items) |h| {
            if (std.mem.eql(u8, h.name, "accept")) has_accept = true;
            try headers.append(arena, .{ .name = h.name, .value = h.value });
        }
        if (!has_accept) try headers.append(arena, .{ .name = "accept", .value = "*/*" });
        const is_reading = std.mem.eql(u8, open.method, "GET") or std.mem.eql(u8, open.method, "HEAD");
        if ((!is_own and open.mode == .cors) or !is_reading) try headers.append(arena, .{ .name = "origin", .value = own_origin });
        if (sendsCredentials(open, is_own)) {
            const cookies = try host.cookies.cookieHeaderAlloc(arena, open.url, host.epoch_s.*, .{
                .is_http_api = true,
                .is_same_site = host.current_origin.isSameSite(&target),
                .is_safe_method = is_reading,
            });
            if (cookies.len > 0) try headers.append(arena, .{ .name = "cookie", .value = cookies });
        }
    }
    open.answer = .missing;
    if (needs_preflight) try host.devtools.noteSent(host.epoch_s.*, host.timers.now_ms, .{
        .id = open.stage.preflight,
        .place = host.place.*,
        .document_url = host.current_url.*,
        .url = open.url,
        .method = "OPTIONS",
        .kind = "Preflight",
        .headers = headers.items,
    });
    fetcher.start(fetcher.ctx, .{
        .id = open.id,
        .network_id = if (needs_preflight) open.stage.preflight else open.request_id,
        .place = host.place.*,
        .is_preflight = needs_preflight,
        .url = open.url,
        .method = if (needs_preflight) "OPTIONS" else open.method,
        .headers = headers.items,
        .body = if (needs_preflight) "" else open.body,
    }) catch |err| return if (err == error.OutOfMemory) err else false;
    return true;
}

const opaque_origin: Origin = .{ .is_opaque = true, .scheme = &.{}, .host = &.{}, .port = 0 };

fn originOf(host: *const FetchHost, open: *const Open) *const Origin {
    return if (open.is_tainted) &opaque_origin else host.current_origin;
}

/// Whether the page may see everything that comes from `target`.
fn isOwn(host: *const FetchHost, open: *const Open, target: *const Origin) bool {
    return originOf(host, open).isSameOrigin(target);
}

fn sendsCredentials(open: *const Open, is_own: bool) bool {
    return switch (open.credentials) {
        .omit => false,
        .same_origin => is_own,
        .include => true,
    };
}

fn corsRequest(host: *const FetchHost, open: *const Open, target: *const Origin, headers: []const policy.HeaderPair) policy.CorsRequest {
    return .{
        .request_origin = originOf(host, open),
        .target_origin = target,
        .method = open.method,
        .credentials = open.credentials == .include,
        .headers = headers,
    };
}

/// The names that a preflight asks about, sorted, or null.
fn unsafeNames(arena: Allocator, headers: []const policy.HeaderPair) !?[]const u8 {
    var names: std.ArrayList([]const u8) = .empty;
    for (headers) |h| if (!policy.isSimpleHeader(h.name, h.value)) try names.append(arena, h.name);
    if (names.items.len == 0) return null;
    std.mem.sort([]const u8, names.items, {}, struct {
        fn lessThan(_: void, a: []const u8, b: []const u8) bool {
            return std.mem.lessThan(u8, a, b);
        }
    }.lessThan);
    return try std.mem.join(arena, ",", names.items);
}

/// The answer of the host to what it was asked for as `id`; null when there is none. What follows
/// from it happens in the next tick. An answer that nothing waits for is dropped.
pub fn finish(state: *state_mod.FetchState, id: u64, answer: ?Answer) !void {
    for (state.open.items) |*open| {
        if (open.id != id or open.answer != .missing) continue;
        // Copied first, so that a failure leaves the fetch as it was.
        const own: ?OwnedAnswer = if (answer) |given| try .copy(state.allocator, given) else null;
        open.answer = if (own) |made| .{ .here = made } else .{ .failed = unknown_reason };
        return;
    }
}

/// As `finish` without an answer. `text` is one of Chrome's names and stays where it is.
pub fn failWith(state: *state_mod.FetchState, id: u64, text: []const u8) void {
    for (state.open.items) |*open| if (open.id == id and open.answer == .missing) {
        open.answer = .{ .failed = text };
    };
}

/// Whether a fetch can go on.
pub fn isDue(state: *const state_mod.FetchState) bool {
    for (state.open.items) |*open| if (open.answer != .missing) return true;
    return false;
}

/// Goes on with the first fetch that has its answer. Returns whether there was one.
pub fn processNext(host: *FetchHost) !bool {
    const list = &host.fetch_state.open;
    const i = for (list.items, 0..) |*open, i| {
        if (open.answer != .missing) break i;
    } else return false;
    // Whatever runs because of it can start other fetches, which moves the list.
    var open = list.orderedRemove(i);
    host.fetch_state.ofPage().open_count -= 1;
    var is_over = true;
    defer if (is_over) open.deinit(host.allocator);

    try tellPreflight(host, &open);
    const reason = if (open.answer == .failed) open.answer.failed else unknown_reason;
    const next: Next = if (open.answer == .failed) .failed else goOn(host, &open) catch |err| switch (err) {
        error.OutOfMemory => return err,
        else => .failed,
    };
    switch (next) {
        .asked => {
            is_over = false;
            // There is room, as it was there before.
            list.appendAssumeCapacity(open);
            host.fetch_state.ofPage().open_count += 1;
        },
        .failed => try fail(host, &open, reason),
        .response => |response| {
            try note(host, &open, response.status);
            try host.js.inner.resolvePromise(open.promise, .{ .object = response.object });
        },
    }
    return true;
}

const Next = union(enum) { asked, failed, response: struct { object: *JsObject, status: u16 } };

fn goOn(host: *FetchHost, open: *Open) !Next {
    const alloc = host.allocator;
    const answer = &open.answer.here;
    var target = try Origin.fromUrl(alloc, open.url);
    defer target.deinit(alloc);
    const is_own = isOwn(host, open, &target);

    if (answer.is_moved) return if (open.stage == .actual and try follow(host, open, is_own)) .asked else .failed;
    if (open.stage == .preflight) {
        const pairs = try alloc.alloc(policy.HeaderPair, open.headers.items.len);
        defer alloc.free(pairs);
        for (open.headers.items, pairs) |h, *pair| pair.* = .{ .name = h.name, .value = h.value };
        const decision = try policy.validatePreflightResponse(alloc, corsRequest(host, open, &target, pairs), answer.corsHeaders());
        if (!decision.allowed or answer.status < 200 or answer.status > 299) return .failed;
        answer.deinit(alloc);
        open.answer = .missing;
        return if (try ask(host, open, true)) .asked else .failed;
    }

    if (sendsCredentials(open, is_own)) for (answer.headers) |h| if (std.ascii.eqlIgnoreCase(h.name, "set-cookie")) {
        _ = try host.cookies.setCookie(open.url, h.value, host.epoch_s.*, true);
    };
    if (!is_own and open.mode == .cors) {
        const decision = try policy.validateActualResponse(alloc, corsRequest(host, open, &target, &.{}), answer.corsHeaders());
        if (!decision.allowed) return .failed;
    }
    if (answer.isRedirect()) switch (open.redirect) {
        .@"error" => return .failed,
        .manual => return .{ .response = .{ .object = try makeResponse(host, open.url, 0, "", "opaqueredirect", "", &.{}), .status = answer.status } },
        .follow => return if (try follow(host, open, is_own)) .asked else .failed,
    };

    const is_hidden = !is_own and open.mode == .no_cors;
    if (is_hidden) return .{ .response = .{ .object = try makeResponse(host, "", 0, "", "opaque", "", &.{}), .status = answer.status } };
    var shown: std.ArrayList(OwnedHeader) = .empty;
    defer shown.deinit(alloc);
    const exposed = answer.header("access-control-expose-headers");
    for (answer.headers) |h| {
        const is_shown = if (is_own)
            !std.ascii.eqlIgnoreCase(h.name, "set-cookie") and !std.ascii.eqlIgnoreCase(h.name, "set-cookie2")
        else
            policy.isExposedResponseHeader(h.name, exposed, open.credentials == .include);
        if (is_shown) try shown.append(alloc, h);
    }
    const object = try makeResponse(host, open.url, answer.status, answer.status_text, if (is_own) "basic" else "cors", answer.body, shown.items);
    if (open.redirects > 0) try object.set(host.js.inner.heap.alloc(), "redirected", .{ .bool_val = true });
    return .{ .response = .{ .object = object, .status = answer.status } };
}

fn makeResponse(host: *FetchHost, url: []const u8, status: u16, status_text: []const u8, kind: []const u8, body: []const u8, headers: []const OwnedHeader) !*JsObject {
    const vm = &host.js.inner;
    return response_mod.makeResponseObj(vm, host, url, status, status_text, kind, try body_mod.makeBody(vm, body), headers);
}

/// Asks for what the answer redirects to. Returns false when that is not allowed.
fn follow(host: *FetchHost, open: *Open, is_own: bool) !bool {
    const alloc = host.allocator;
    if (open.redirects >= max_redirects) return false;
    const answer = &open.answer.here;
    var buf: [net_mod.url.max_url_bytes]u8 = undefined;
    const base = net_mod.url.Url.parse(open.url) catch return false;
    const next = base.resolve(answer.header("location").?) catch return false;
    const href = next.formatHref(&buf) catch return false;
    security_mod.checkUrl(alloc, host.ssrf_mode.*, href) catch |err| return if (err == error.OutOfMemory) err else false;
    const first_url = if (open.redirects > 0) open.first_url else open.url;
    // Where another server redirects to is not for the page to know.
    if (host.csp.*) |*csp| if (!try csp.enforceRequest(host.current_origin, .{ .directive = .connect_src, .url = href, .first_url = first_url })) {
        try host.devtools.noteCspViolation(host.epoch_s.*, host.timers.now_ms, .connect_src, first_url);
        return false;
    };

    const changes_origin = !base.sameOrigin(&next);
    // The page's origin is no secret for its own server, but one foreign origin must not
    // be able to send another a request in the page's name.
    if (!is_own and changes_origin) open.is_tainted = true;
    const becomes_get = switch (answer.status) {
        301, 302 => std.mem.eql(u8, open.method, "POST"),
        303 => !std.mem.eql(u8, open.method, "GET") and !std.mem.eql(u8, open.method, "HEAD"),
        else => false,
    };
    if (!answer.is_moved) try noteRedirect(host, open, href, if (becomes_get) "GET" else open.method);
    const url = try alloc.dupe(u8, href);
    if (open.redirects > 0) alloc.free(open.url) else open.first_url = open.url;
    open.url = url;
    open.redirects += 1;
    if (becomes_get) {
        const method = try alloc.dupe(u8, "GET");
        alloc.free(open.method);
        open.method = method;
        alloc.free(open.body);
        open.body = &.{};
    }
    var kept: usize = 0;
    for (open.headers.items) |*h| {
        const is_dropped = (becomes_get and std.mem.startsWith(u8, h.name, "content-")) or
            (changes_origin and std.mem.eql(u8, h.name, "authorization"));
        if (is_dropped) h.deinit(alloc) else {
            open.headers.items[kept] = h.*;
            kept += 1;
        }
    }
    open.headers.items.len = kept;
    open.answer.here.deinit(alloc);
    open.answer = .missing;
    return ask(host, open, false);
}

/// What clients of DevTools hear when a preflight has its answer.
fn tellPreflight(host: *FetchHost, open: *const Open) !void {
    if (open.stage != .preflight) return;
    const id = open.stage.preflight;
    const now = host.timers.now_ms;
    switch (open.answer) {
        .missing => {},
        .failed => |reason| try host.devtools.noteNetworkLoadingFailed(host.epoch_s.*, now, id, "Preflight", reason, false),
        .here => |*answer| {
            const headers = try shownHeaders(host.allocator, answer);
            defer host.allocator.free(headers);
            try host.devtools.noteNetworkResponseReceived(host.epoch_s.*, now, id, open.url, answer.status, answer.status_text, answer.header("content-type") orelse "", headers, "Preflight", host.place.*);
            try host.devtools.noteNetworkLoadingFinished(host.epoch_s.*, now, id, answer.body.len);
        },
    }
}

fn noteRedirect(host: *FetchHost, open: *const Open, url: []const u8, method: []const u8) !void {
    const answer = &open.answer.here;
    const headers = try shownHeaders(host.allocator, answer);
    defer host.allocator.free(headers);
    try host.devtools.noteSent(host.epoch_s.*, host.timers.now_ms, .{
        .id = open.request_id,
        .place = host.place.*,
        .document_url = host.current_url.*,
        .url = url,
        .method = method,
        .kind = "Fetch",
        .redirect = .{ .url = open.url, .status = answer.status, .status_text = answer.status_text, .headers = headers },
    });
}

fn shownHeaders(allocator: Allocator, answer: *const OwnedAnswer) ![]devtools_mod.NetworkHeader {
    const headers = try allocator.alloc(devtools_mod.NetworkHeader, answer.headers.len);
    for (answer.headers, headers) |from, *to| to.* = .{ .name = from.name, .value = from.value };
    return headers;
}

fn fail(host: *FetchHost, open: *const Open, reason: []const u8) !void {
    try host.devtools.noteNetworkLoadingFailed(host.epoch_s.*, host.timers.now_ms, open.request_id, "Fetch", reason, std.mem.eql(u8, reason, "net::ERR_ABORTED"));
    try host.fetch_state.recordLog(open.request_id, open.url, open.method, "", "", "", open.credentials, false, 0, .network_error);
    const vm = &host.js.inner;
    try vm.settlePromise(open.promise, false, try abort_mod.makeDomException(vm, "TypeError", "Failed to fetch"));
}

fn note(host: *FetchHost, open: *const Open, status: u16) !void {
    const answer = &open.answer.here;
    const headers = try shownHeaders(host.allocator, answer);
    defer host.allocator.free(headers);
    try host.devtools.noteNetworkResponseReceived(host.epoch_s.*, host.timers.now_ms, open.request_id, open.url, status, answer.status_text, answer.header("content-type") orelse "", headers, "Fetch", host.place.*);
    try host.devtools.noteNetworkLoadingFinished(host.epoch_s.*, host.timers.now_ms, open.request_id, answer.body.len);
    try host.fetch_state.recordLog(open.request_id, open.url, open.method, "", "", "", open.credentials, false, status, .ok);
}

/// Ends the fetches that `signal` belongs to.
pub fn abort(host: *FetchHost, signal: *const JsObject, reason: js_mod.Value) !void {
    const list = &host.fetch_state.open;
    while (for (list.items, 0..) |*open, i| {
        if (open.signal == signal) break i;
    } else null) |i| {
        var open = list.orderedRemove(i);
        host.fetch_state.ofPage().open_count -= 1;
        defer open.deinit(host.allocator);
        if (open.answer == .missing) if (host.fetcher.*) |fetcher| if (fetcher.cancel) |cancel| cancel(fetcher.ctx, open.id);
        try host.devtools.noteNetworkLoadingFailed(host.epoch_s.*, host.timers.now_ms, open.request_id, "Fetch", "net::ERR_ABORTED", true);
        try host.fetch_state.recordLog(open.request_id, open.url, open.method, "", "", "", open.credentials, false, 0, .aborted);
        try host.js.inner.settlePromise(open.promise, false, reason);
    }
}

/// Ends all fetches of a window that is gone, without telling its script.
pub fn cancelAll(host: *FetchHost) void {
    if (host.fetcher.*) |fetcher| if (fetcher.cancel) |cancel| {
        for (host.fetch_state.open.items) |*open| if (open.answer == .missing) cancel(fetcher.ctx, open.id);
    };
    host.fetch_state.clearOpen();
}

fn isMethod(text: []const u8) bool {
    for ([_][]const u8{ "CONNECT", "TRACE", "TRACK" }) |forbidden| if (std.mem.eql(u8, text, forbidden)) return false;
    return isToken(text);
}

fn isToken(text: []const u8) bool {
    for (text) |c| if (!std.ascii.isAlphanumeric(c) and std.mem.indexOfScalar(u8, "!#$%&'*+-.^_`|~", c) == null) return false;
    return text.len > 0;
}

/// Whether the two can be a line of a request.
fn isHeader(name: []const u8, value: []const u8) bool {
    for (value) |c| if (c == '\r' or c == '\n' or c == 0) return false;
    return isToken(name);
}

/// Headers that only the browser sets.
fn isForbidden(name: []const u8) bool {
    const names = [_][]const u8{
        "accept-charset",                "accept-encoding",                        "access-control-request-headers",
        "access-control-request-method", "access-control-request-private-network", "connection",
        "content-length",                "cookie",                                 "cookie2",
        "date",                          "dnt",                                    "expect",
        "host",                          "keep-alive",                             "origin",
        "referer",                       "set-cookie",                             "te",
        "trailer",                       "transfer-encoding",                      "upgrade",
        "via",
    };
    for (names) |forbidden| if (std.mem.eql(u8, name, forbidden)) return true;
    return std.mem.startsWith(u8, name, "proxy-") or std.mem.startsWith(u8, name, "sec-");
}
