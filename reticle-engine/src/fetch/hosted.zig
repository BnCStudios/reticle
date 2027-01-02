//! Fetches that the host carries out over a network, one request and one answer at a time. What the
//! Fetch standard decides is decided here: credentials, preflights, redirects and what script may see.
//! The host only moves bytes, so a host that forgets a rule cannot break one.
//!
//! A registered route (`BrowserEngine.addFetchRoute`) goes before the host.
//!
//! `XMLHttpRequest` goes the same way: `Waiter.request`.

const std = @import("std");
const js_mod = @import("js");
const net_mod = @import("net");
const storage_mod = @import("storage");
const devtools_mod = @import("../devtools.zig");
const data_url = @import("../engine/data_url.zig");
const security_mod = @import("../security.zig");
const abort_mod = @import("abort.zig");
const body_mod = @import("body.zig");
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
    /// Whether an `XMLHttpRequest` asks.
    is_xhr: bool = false,
    /// Absolute, `http` or `https`, without a fragment.
    url: []const u8,
    method: []const u8,
    /// With `Cookie` and `Origin` where they belong. The names are in lower case and none is there twice.
    headers: []const FetchHeader,
    body: []const u8,
    /// The address of the document that asks, or of the one that it was made of.
    from: []const u8,
    /// Whether that document does not have the origin of its address, as in a sandbox.
    is_opaque: bool = false,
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

    fn ofRoute(allocator: Allocator, route: *const state_mod.FetchRoute) !OwnedAnswer {
        const headers = try allocator.alloc(FetchHeader, route.headers.len + route.set_cookies.len);
        defer allocator.free(headers);
        for (route.headers, headers[0..route.headers.len]) |from, *to| to.* = .{ .name = from.name, .value = from.value };
        for (route.set_cookies, headers[route.headers.len..]) |line, *to| to.* = .{ .name = "set-cookie", .value = line };
        return copy(allocator, .{ .status = route.status, .status_text = route.status_text, .headers = headers, .body = route.body });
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

/// Who gets to know how a fetch ended.
pub const Waiter = union(enum) {
    promise: *JsPromise,
    /// An `XMLHttpRequest`, which hears of it through `FetchHost.end_request`.
    request: *JsObject,

    fn kind(self: Waiter) []const u8 {
        return if (self == .promise) "Fetch" else "XHR";
    }
};

/// What the page may know of an answer. It holds until the call that got it returns.
pub const Shown = struct {
    kind: enum { basic, cors, @"opaque", opaqueredirect },
    url: []const u8 = "",
    status: u16 = 0,
    status_text: []const u8 = "",
    headers: []const OwnedHeader = &.{},
    body: []const u8 = "",
};

pub const End = union(enum) { failed, timed_out, answer: Shown };

/// A fetch that is not over.
pub const Open = struct {
    id: u64,
    /// For the events of the DevTools protocol.
    request_id: u64,
    /// Whether these have it from here. What `load_now` brings tells of itself.
    is_told: bool = true,
    waiter: Waiter,
    signal: ?*JsObject,
    /// Whether nothing else of the page happens before the answer.
    is_blocking: bool = false,
    needs_preflight: bool = false,
    /// When it fails for want of an answer.
    end_ms: u64 = std.math.maxInt(u64),
    /// When the answer that is here counts as come.
    due_ms: u64 = 0,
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

    /// When it goes on, or never.
    fn nextMs(self: *const Open) u64 {
        return if (self.answer == .missing) self.end_ms else @min(self.end_ms, self.due_ms);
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
    is_told: bool = true,
    waiter: Waiter,
    signal: ?*JsObject = null,
    needs_preflight: bool = false,
    /// Whether the policies of the page do not allow it.
    is_refused: bool = false,
    end_ms: u64 = std.math.maxInt(u64),
    url: []const u8,
    method: []const u8,
    /// Of the page's `Request`, with names in lower case.
    headers: []const policy.HeaderPair,
    body: []const u8,
    mode: state_mod.FetchMode,
    credentials: state_mod.CredentialsMode,
    redirect: RedirectMode = .follow,
};

/// Starts a fetch. One that fails right away ends in the next tick too.
pub fn begin(host: *FetchHost, wanted: Wanted) !void {
    const list = &host.fetch_state.open;
    // Counts as open while the host is asked, so that nothing after this can fail.
    try list.ensureUnusedCapacity(host.allocator, 1);
    list.appendAssumeCapacity(try start(host, wanted, false));
    host.fetch_state.ofPage().open_count += 1;
}

fn start(host: *FetchHost, wanted: Wanted, is_blocking: bool) !Open {
    const alloc = host.allocator;
    const all = host.fetch_state.ofPage();
    var headers: std.ArrayList(FetchHeader) = .empty;
    defer headers.deinit(alloc);
    for (wanted.headers) |h| {
        if (!isHeader(h.name, h.value) or isForbidden(h.name)) continue;
        if (wanted.mode == .no_cors and !policy.isSimpleHeader(h.name, h.value)) continue;
        try headers.append(alloc, .{ .name = h.name, .value = h.value });
    }

    // The host and `Response.url` do not get the fragment.
    const whole = wanted.url[0 .. std.mem.indexOfScalar(u8, wanted.url, '#') orelse wanted.url.len];
    const parsed = net_mod.url.Url.parse(whole) catch null;
    const href = if (data_url.isDataUrl(whole)) try alloc.dupe(u8, whole) else if (parsed) |u| u.hrefAlloc(alloc, false) catch |err| if (err == error.OutOfMemory) return err else null else null;
    const url = href orelse try alloc.dupe(u8, "");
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
        .is_told = wanted.is_told,
        .waiter = wanted.waiter,
        .signal = wanted.signal,
        .is_blocking = is_blocking,
        .needs_preflight = wanted.needs_preflight,
        .end_ms = wanted.end_ms,
        .url = url,
        .method = method,
        .headers = .fromOwnedSlice(own_headers),
        .body = body,
        .mode = wanted.mode,
        .credentials = wanted.credentials,
        .redirect = wanted.redirect,
    };
    all.next_open_id += 1;
    const is_possible = !wanted.is_refused and href != null and all.open_count < max_open and isMethod(method) and
        (wanted.mode != .no_cors or policy.isSimpleMethod(method));
    if (!is_possible or !try ask(host, &open, false)) open.answer = .{ .failed = unknown_reason };
    return open;
}

/// What the page gets for a request of `XMLHttpRequest` that it waits for, during which nothing else
/// happens. The caller frees `open` after it has used the end.
pub fn runNow(host: *FetchHost, wanted: Wanted, open: *Open, shown: *std.ArrayList(OwnedHeader)) !End {
    open.* = try start(host, wanted, true);
    errdefer open.deinit(host.allocator);
    while (open.answer == .here) {
        if (open.due_ms > open.end_ms) return .timed_out;
        try tellPreflight(host, open);
        switch (goOn(host, open, shown) catch |err| switch (err) {
            error.OutOfMemory => return err,
            else => break,
        }) {
            .asked => continue,
            .failed => break,
            .answer => |answer| {
                try note(host, open);
                return .{ .answer = answer };
            },
        }
    }
    try noteFailure(host, open, if (open.answer == .failed) open.answer.failed else unknown_reason);
    return .failed;
}

/// Sends the preflight that the request needs, or the request itself. Returns whether the host took it.
fn ask(host: *FetchHost, open: *Open, is_preflighted: bool) !bool {
    const alloc = host.allocator;
    if (data_url.isDataUrl(open.url)) {
        const content = if (open.redirects > 0) null else try data_url.decode(alloc, open.url);
        return answerWith(open, alloc, content orelse return false);
    }
    var target = Origin.fromUrl(alloc, open.url) catch |err| return if (err == error.OutOfMemory) err else false;
    defer target.deinit(alloc);
    const is_own = isOwn(host, open, &target);
    if (!is_own and open.mode == .same_origin or security_mod.isMixed(host.current_origin, &target)) return false;

    var arena_state: std.heap.ArenaAllocator = .init(alloc);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var headers: std.ArrayList(FetchHeader) = .empty;
    const own_origin = try originOf(host, open).serialize(arena);

    const pairs = try arena.alloc(policy.HeaderPair, open.headers.items.len);
    for (open.headers.items, pairs) |h, *pair| pair.* = .{ .name = h.name, .value = h.value };
    const needs_preflight = !is_preflighted and !is_own and open.mode == .cors and
        (open.needs_preflight or policy.needsPreflight(corsRequest(host, open, &target, pairs)));
    open.stage = if (needs_preflight) .{ .preflight = host.devtools.nextRequestId() } else .actual;
    if (open.waiter == .request) if (host.fetch_state.findRoute(open.url, if (needs_preflight) "OPTIONS" else open.method)) |route| {
        open.answer = .{ .here = try .ofRoute(alloc, route) };
        open.due_ms = host.timers.nowMs() +| route.delay_ms;
        if (needs_preflight) try notePreflight(host, open, &.{});
        return true;
    };
    if (open.is_blocking) return askNow(host, open);
    const fetcher = host.fetcher.* orelse return false;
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
                .is_same_site = !host.is_cross_site.* and host.current_origin.isSameSite(&target),
                .is_safe_method = is_reading,
            });
            if (cookies.len > 0) try headers.append(arena, .{ .name = "cookie", .value = cookies });
        }
    }
    open.answer = .missing;
    if (needs_preflight) try notePreflight(host, open, headers.items);
    fetcher.start(fetcher.ctx, .{
        .id = open.id,
        .network_id = if (needs_preflight) open.stage.preflight else open.request_id,
        .place = host.place.*,
        .is_preflight = needs_preflight,
        .is_xhr = open.waiter == .request,
        .url = open.url,
        .method = if (needs_preflight) "OPTIONS" else open.method,
        .headers = headers.items,
        .body = if (needs_preflight) "" else open.body,
        .from = host.source_url.* orelse host.current_url.*,
        .is_opaque = host.current_origin.is_opaque,
    }) catch |err| return if (err == error.OutOfMemory) err else false;
    return true;
}

/// What a `data:` address has in it.
fn answerWith(open: *Open, allocator: Allocator, content: data_url.Content) !bool {
    defer allocator.free(content.body);
    const own_type = try std.mem.concat(allocator, u8, &.{ "text/plain", content.parameters });
    defer allocator.free(own_type);
    const headers = [_]FetchHeader{.{ .name = "content-type", .value = if (content.parameters.len > 0) own_type else content.media_type }};
    open.answer = .{ .here = try .copy(allocator, .{ .status = 200, .status_text = "OK", .headers = &headers, .body = if (std.mem.eql(u8, open.method, "HEAD")) "" else content.body }) };
    return true;
}

/// Gets the answer for a page that waits. The host gives those only to requests that say no more than
/// where they go.
fn askNow(host: *FetchHost, open: *Open) !bool {
    const load = host.load_now orelse return false;
    if (open.stage == .preflight or open.headers.items.len > 0 or open.body.len > 0 or !std.mem.eql(u8, open.method, "GET")) return false;
    var response = try load(host.load_ctx, open.url, open.credentials == .include) orelse return false;
    defer response.deinit(host.allocator);
    var answer: Answer = .{ .status = response.status, .status_text = "", .body = response.body };
    if (std.enums.fromInt(std.http.Status, response.status)) |known| answer.status_text = known.phrase() orelse "";
    const headers = try host.allocator.alloc(FetchHeader, response.headers.len);
    defer host.allocator.free(headers);
    for (response.headers, headers) |from, *to| to.* = .{ .name = from.name, .value = from.value };
    answer.headers = headers;
    open.answer = .{ .here = try .copy(host.allocator, answer) };
    std.mem.swap([]u8, &open.url, &response.url);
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

/// When the first fetch goes on by itself or with the answer that it has, or never.
pub fn nextMs(state: *const state_mod.FetchState) u64 {
    var next: u64 = std.math.maxInt(u64);
    for (state.open.items) |*open| next = @min(next, open.nextMs());
    return next;
}

/// Goes on with the first fetch that can at `now_ms`. Returns whether there was one.
pub fn processNext(host: *FetchHost, now_ms: u64) !bool {
    const list = &host.fetch_state.open;
    const i = for (list.items, 0..) |*open, i| {
        if (open.nextMs() <= now_ms) break i;
    } else return false;
    // Whatever runs because of it can start other fetches, which moves the list.
    var open = list.orderedRemove(i);
    host.fetch_state.ofPage().open_count -= 1;
    var is_over = true;
    defer if (is_over) open.deinit(host.allocator);
    var shown: std.ArrayList(OwnedHeader) = .empty;
    defer shown.deinit(host.allocator);

    if (open.answer == .missing or open.end_ms < open.due_ms) {
        cancelAtHost(host, &open);
        try noteFailure(host, &open, unknown_reason);
        try tell(host, &open, .timed_out);
        return true;
    }
    try tellPreflight(host, &open);
    const reason = if (open.answer == .failed) open.answer.failed else unknown_reason;
    const next: Next = if (open.answer == .failed) .failed else goOn(host, &open, &shown) catch |err| switch (err) {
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
        .failed => {
            try noteFailure(host, &open, reason);
            try tell(host, &open, .failed);
        },
        .answer => |answer| {
            try note(host, &open);
            try tell(host, &open, .{ .answer = answer });
        },
    }
    return true;
}

fn tell(host: *FetchHost, open: *const Open, end: End) !void {
    const vm = &host.js.inner;
    switch (open.waiter) {
        .request => |request| if (host.end_request) |end_request| try end_request(host.end_ctx, request, end),
        .promise => |promise| {
            const answer = if (end == .answer) end.answer else return vm.settlePromise(promise, false, try abort_mod.makeDomException(vm, "TypeError", "Failed to fetch"));
            const body = body_mod.makeBody(vm, answer.body) catch |err| switch (err) {
                // It is too large, or the page keeps too many others.
                error.ArrayBufferLimitExceeded, error.StringLimitExceeded => return vm.settlePromise(promise, false, try abort_mod.makeDomException(vm, "TypeError", "Failed to fetch")),
                else => return err,
            };
            const object = try response_mod.makeResponseObj(vm, host, answer.url, answer.status, answer.status_text, @tagName(answer.kind), body, answer.headers);
            if (open.redirects > 0 and answer.kind != .@"opaque" and answer.kind != .opaqueredirect) try object.set(vm.heap.alloc(), "redirected", .{ .bool_val = true });
            try vm.resolvePromise(promise, .{ .object = object });
        },
    }
}

const Next = union(enum) { asked, failed, answer: Shown };

/// `shown` keeps the headers of the answer.
fn goOn(host: *FetchHost, open: *Open, shown: *std.ArrayList(OwnedHeader)) !Next {
    const alloc = host.allocator;
    const answer = &open.answer.here;
    if (data_url.isDataUrl(open.url)) {
        try shown.appendSlice(alloc, answer.headers);
        return .{ .answer = .{ .kind = .basic, .url = open.url, .status = answer.status, .status_text = answer.status_text, .headers = shown.items, .body = answer.body } };
    }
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
        _ = try host.cookies.setCookieFrom(open.url, h.value, host.epoch_s.*, .{ .is_http_api = true, .is_same_site = !host.is_cross_site.* and host.current_origin.isSameSite(&target) });
    };
    if (!is_own and open.mode == .cors) {
        const decision = try policy.validateActualResponse(alloc, corsRequest(host, open, &target, &.{}), answer.corsHeaders());
        if (!decision.allowed) return .failed;
    }
    if (answer.isRedirect()) switch (open.redirect) {
        .@"error" => return .failed,
        .manual => return .{ .answer = .{ .kind = .opaqueredirect, .url = open.url } },
        .follow => return if (try follow(host, open, is_own)) .asked else .failed,
    };

    if (!is_own and open.mode == .no_cors) return .{ .answer = .{ .kind = .@"opaque" } };
    const exposed = answer.header("access-control-expose-headers");
    for (answer.headers) |h| {
        const is_shown = if (is_own)
            !std.ascii.eqlIgnoreCase(h.name, "set-cookie") and !std.ascii.eqlIgnoreCase(h.name, "set-cookie2")
        else
            policy.isExposedResponseHeader(h.name, exposed, open.credentials == .include);
        if (is_shown) try shown.append(alloc, h);
    }
    return .{ .answer = .{ .kind = if (is_own) .basic else .cors, .url = open.url, .status = answer.status, .status_text = answer.status_text, .headers = shown.items, .body = answer.body } };
}

/// Asks for what the answer redirects to. Returns false when that is not allowed.
fn follow(host: *FetchHost, open: *Open, is_own: bool) !bool {
    const alloc = host.allocator;
    if (open.redirects >= max_redirects) return false;
    const answer = &open.answer.here;
    const base = net_mod.url.Url.parse(open.url) catch return false;
    const next = base.resolve(answer.header("location").?) catch return false;
    const href = next.hrefAlloc(alloc, false) catch |err| return if (err == error.OutOfMemory) err else false;
    var transferred = false;
    defer if (!transferred) alloc.free(href);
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
    const url = href;
    transferred = true;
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

fn notePreflight(host: *FetchHost, open: *const Open, headers: []const FetchHeader) !void {
    try host.devtools.noteSent(host.epoch_s.*, host.timers.now_ms, .{
        .id = open.stage.preflight,
        .place = host.place.*,
        .document_url = host.current_url.*,
        .url = open.url,
        .method = "OPTIONS",
        .kind = "Preflight",
        .headers = headers,
    });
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
        .kind = open.waiter.kind(),
        .redirect = .{ .url = open.url, .status = answer.status, .status_text = answer.status_text, .headers = headers },
    });
}

fn shownHeaders(allocator: Allocator, answer: *const OwnedAnswer) ![]devtools_mod.NetworkHeader {
    const headers = try allocator.alloc(devtools_mod.NetworkHeader, answer.headers.len);
    for (answer.headers, headers) |from, *to| to.* = .{ .name = from.name, .value = from.value };
    return headers;
}

fn noteFailure(host: *FetchHost, open: *const Open, reason: []const u8) !void {
    if (open.is_told) try host.devtools.noteNetworkLoadingFailed(host.epoch_s.*, host.timers.now_ms, open.request_id, open.waiter.kind(), reason, std.mem.eql(u8, reason, "net::ERR_ABORTED"));
    try host.fetch_state.recordLog(open.request_id, open.url, open.method, "", "", "", open.credentials, false, 0, .network_error);
}

fn note(host: *FetchHost, open: *const Open) !void {
    const answer = &open.answer.here;
    const headers = try shownHeaders(host.allocator, answer);
    defer host.allocator.free(headers);
    if (open.is_told) {
        try host.devtools.noteNetworkResponseReceived(host.epoch_s.*, host.timers.now_ms, open.request_id, open.url, answer.status, answer.status_text, answer.header("content-type") orelse "", headers, open.waiter.kind(), host.place.*);
        host.devtools.keepBody(open.request_id, answer.header("content-type"), answer.body);
        try host.devtools.noteNetworkLoadingFinished(host.epoch_s.*, host.timers.now_ms, open.request_id, answer.body.len);
    }
    try host.fetch_state.recordLog(open.request_id, open.url, open.method, "", "", "", open.credentials, false, answer.status, .ok);
}

fn cancelAtHost(host: *FetchHost, open: *const Open) void {
    if (open.answer != .missing) return;
    if (host.fetcher.*) |fetcher| if (fetcher.cancel) |cancel| cancel(fetcher.ctx, open.id);
}

fn noteAborted(host: *FetchHost, open: *const Open) !void {
    try host.devtools.noteNetworkLoadingFailed(host.epoch_s.*, host.timers.now_ms, open.request_id, open.waiter.kind(), "net::ERR_ABORTED", true);
    try host.fetch_state.recordLog(open.request_id, open.url, open.method, "", "", "", open.credentials, false, 0, .aborted);
}

fn openOf(host: *FetchHost, request: *const JsObject) ?usize {
    for (host.fetch_state.open.items, 0..) |*open, i| if (open.waiter == .request and open.waiter.request == request) return i;
    return null;
}

/// Ends what an `XMLHttpRequest` waits for, which hears nothing of it.
pub fn drop(host: *FetchHost, request: *const JsObject) !void {
    var open = host.fetch_state.open.orderedRemove(openOf(host, request) orelse return);
    host.fetch_state.ofPage().open_count -= 1;
    defer open.deinit(host.allocator);
    cancelAtHost(host, &open);
    try noteAborted(host, &open);
}

/// Changes when what an `XMLHttpRequest` waits for fails for want of an answer.
pub fn setEnd(host: *FetchHost, request: *const JsObject, end_ms: u64) void {
    if (openOf(host, request)) |i| host.fetch_state.open.items[i].end_ms = end_ms;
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
        cancelAtHost(host, &open);
        try noteAborted(host, &open);
        if (open.waiter == .promise) try host.js.inner.settlePromise(open.waiter.promise, false, reason);
    }
}

/// Ends all fetches of a window that is gone, without telling its script.
pub fn cancelAll(host: *FetchHost) void {
    for (host.fetch_state.open.items) |*open| cancelAtHost(host, open);
    host.fetch_state.clearOpen();
}

pub fn isMethod(text: []const u8) bool {
    for ([_][]const u8{ "CONNECT", "TRACE", "TRACK" }) |forbidden| if (std.ascii.eqlIgnoreCase(text, forbidden)) return false;
    return isToken(text);
}

pub fn isToken(text: []const u8) bool {
    for (text) |c| if (!std.ascii.isAlphanumeric(c) and std.mem.indexOfScalar(u8, "!#$%&'*+-.^_`|~", c) == null) return false;
    return text.len > 0;
}

/// Whether the two can be a line of a request.
fn isHeader(name: []const u8, value: []const u8) bool {
    for (value) |c| if (c == '\r' or c == '\n' or c == 0) return false;
    return isToken(name);
}

/// Headers that only the browser sets.
pub fn isForbidden(name: []const u8) bool {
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
