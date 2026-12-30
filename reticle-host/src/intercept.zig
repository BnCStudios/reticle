//! What clients of DevTools do to the requests of a page: `Fetch` holds them, changes them and answers
//! them, `Network` adds headers to all. A client decides what is asked for and what came. Which server
//! may be reached, where a page may be sent and what it may see is decided as always: another address
//! goes the way of a redirect, and an answer the way of every answer.

const std = @import("std");
const fetch = @import("fetch");
const net = @import("net");
const engine_mod = @import("engine");
const net_errors = @import("net_errors.zig");
const origins = @import("origins.zig");
const traffic_mod = @import("traffic.zig");
const Page = @import("page.zig").Page;

const Allocator = std.mem.Allocator;
const FetchHeader = engine_mod.FetchHeader;
const Job = traffic_mod.Job;
const Traffic = traffic_mod.Traffic;
const intercept = engine_mod.devtools.intercept;

/// What clients have to do with one request.
pub const Held = struct {
    /// What waits for a client. The job counts as open until then.
    at: ?struct { id: u64, stage: enum { request, login, answer } } = null,
    /// Whether the client had its turn before the request was sent, or has none.
    is_sent: bool = false,
    is_watched: bool = false,
    shows_answer: ?bool = null,
    /// Whether nothing about the answer is left to ask.
    is_shown: bool = false,
    login_is_refused: bool = false,
    /// The client answered, and no server.
    is_answered: bool = false,
    /// The answer is a redirect to the address that the client wants instead.
    is_moved: bool = false,
};

/// What a client has changed besides the address, for the request to the new one.
pub const Moved = std.ArrayList(struct {
    network_id: u64,
    document: u64,
    arena: std.heap.ArenaAllocator.State,
    method: ?fetch.Method,
    headers: ?[]const fetch.Header,
    body: ?[]const u8,
    shows_answer: ?bool,
});

pub fn dropMoved(traffic: *Traffic) void {
    for (traffic.moved.items) |*moved| moved.arena.promote(traffic.host.gpa).deinit();
    traffic.moved.clearRetainingCapacity();
}

/// For a request that will not go on.
pub fn dropMovedOf(traffic: *Traffic, network_id: u64) void {
    for (traffic.moved.items, 0..) |*moved, i| if (moved.network_id == network_id) {
        moved.arena.promote(traffic.host.gpa).deinit();
        _ = traffic.moved.swapRemove(i);
        return;
    };
}

/// Makes a new job say what clients want it to.
pub fn prepare(traffic: *Traffic, job: *Job) !void {
    const arena = job.arena.allocator();
    const request = &job.request;
    // As in Chrome, clients do not hear of these.
    if (request.purpose == .download) job.held.is_sent = true;
    if (request.purpose != .script or !std.mem.eql(u8, request.kind, "Preflight")) {
        const overrides = &traffic.page.engine.state.devtools.overrides;
        var headers: std.ArrayList(fetch.Header) = .fromOwnedSlice(@constCast(request.headers));
        if (overrides.user_agent.len > 0) try put(arena, &headers, "User-Agent", overrides.user_agent);
        if (overrides.accept_language.len > 0) try put(arena, &headers, "Accept-Language", overrides.accept_language);
        for (overrides.list) |header| if (!isTransport(header.name)) try put(arena, &headers, header.name, header.value);
        request.headers = headers.items;
    }
    if (request.purpose == .download) return;
    const i = for (traffic.moved.items, 0..) |*moved, i| {
        if (moved.network_id == request.network_id and moved.document == request.document) break i;
    } else return;
    var moved = traffic.moved.swapRemove(i);
    defer moved.arena.promote(traffic.host.gpa).deinit();
    // The client has seen this one.
    job.held.is_sent = true;
    job.held.is_watched = true;
    job.held.shows_answer = moved.shows_answer;
    if (moved.method) |method| request.method = method;
    if (moved.body) |bytes| request.body = try arena.dupe(u8, bytes);
    if (moved.headers) |headers| request.headers = try inPlaceOf(arena, request.headers, headers);
}

fn put(arena: Allocator, headers: *std.ArrayList(fetch.Header), name: []const u8, value: []const u8) !void {
    const own: fetch.Header = .{ .name = try arena.dupe(u8, name), .value = try arena.dupe(u8, value) };
    for (headers.items) |*header| if (std.ascii.eqlIgnoreCase(header.name, name)) {
        header.* = own;
        return;
    };
    try headers.append(arena, own);
}

/// Copies the client's headers. The cookies stay when it says nothing of them, because it was not shown any.
fn inPlaceOf(arena: Allocator, old: []const fetch.Header, wanted: []const fetch.Header) ![]const fetch.Header {
    var headers: std.ArrayList(fetch.Header) = .empty;
    var has_cookies = false;
    for (wanted) |header| {
        if (isTransport(header.name)) continue;
        if (isCookie(header.name)) has_cookies = true;
        try headers.append(arena, .{ .name = try arena.dupe(u8, header.name), .value = try arena.dupe(u8, header.value) });
    }
    if (!has_cookies) for (old) |header| if (isCookie(header.name)) try headers.append(arena, header);
    return headers.items;
}

fn isCookie(name: []const u8) bool {
    return std.ascii.eqlIgnoreCase(name, "cookie");
}

/// Headers that are made anew for what is sent, whatever a client says about them.
fn isTransport(name: []const u8) bool {
    for ([_][]const u8{ "host", "connection", "content-length", "transfer-encoding", "accept-encoding" }) |own| {
        if (std.ascii.eqlIgnoreCase(name, own)) return true;
    }
    return false;
}

/// Whether a client has to decide about the request before it is sent. It hears so here.
pub fn holdsRequest(page: *Page, job: *Job) !bool {
    if (job.held.is_sent) return false;
    const own = &page.engine.state.devtools.interception;
    if (own.wants(job.request.url, job.request.kind, .Request)) {
        const id = own.newId();
        try intercept.notePaused(&page.engine, try describe(page, job, id));
        job.held.at = .{ .id = id, .stage = .request };
        job.held.is_watched = true;
    }
    job.held.is_sent = true;
    return job.held.at != null;
}

/// Whether a client is to decide about what will come.
pub fn wantsAnswer(page: *const Page, job: *const Job) bool {
    if (job.request.purpose == .download) return false;
    const own = &page.engine.state.devtools.interception;
    return own.is_enabled and (job.held.shows_answer orelse own.wants(job.request.url, job.request.kind, .Response));
}

/// Whether a client has to decide about what came for the request. It hears so here.
pub fn holdsAnswer(page: *Page, job: *Job) !bool {
    const own = &page.engine.state.devtools.interception;
    if (!own.is_enabled or job.held.is_answered or job.held.is_moved or job.request.purpose == .download) return false;
    const request = &job.request;
    if (own.handles_logins and job.held.is_watched and request.takes_login and !job.held.login_is_refused) {
        const realm = if (job.result) |*response| if (response.status == 401) realmOf(&response.headers) else null else |_| null;
        if (realm) |name| {
            const id = own.newId();
            try intercept.noteLogin(&page.engine, try describe(page, job, id), job.server, name);
            job.held.at = .{ .id = id, .stage = .login };
            return true;
        }
    }
    if (job.held.is_shown) return false;
    if (job.held.shows_answer orelse own.wants(request.url, request.kind, .Response)) {
        const id = own.newId();
        var paused = try describe(page, job, id);
        paused.result = if (job.result) |*response| .{ .answer = .{
            .status = response.status,
            .status_text = response.headers.reason,
            .headers = try copied(job.arena.allocator(), response.headers.items),
        } } else |err| if (err == error.OutOfMemory) return err else .failed;
        try intercept.notePaused(&page.engine, paused);
        job.held.at = .{ .id = id, .stage = .answer };
    }
    job.held.is_shown = true;
    return job.held.at != null;
}

fn describe(page: *Page, job: *Job, id: u64) !intercept.Paused {
    const arena = job.arena.allocator();
    const request = &job.request;
    var headers: std.ArrayList(FetchHeader) = .fromOwnedSlice(try shown(arena, request.headers));
    const has_agent = for (headers.items) |header| {
        if (std.ascii.eqlIgnoreCase(header.name, "user-agent")) break true;
    } else false;
    if (!has_agent) try headers.append(arena, .{ .name = "User-Agent", .value = page.host.options.user_agent });
    return .{
        .id = id,
        .network_id = request.network_id,
        .place = request.place,
        .kind = request.kind,
        .url = request.url,
        .method = request.method.name(),
        .headers = headers.items,
        .body = request.body,
    };
}

/// The headers of a request as clients see them: without the cookies, as in Chrome.
pub fn shown(arena: Allocator, headers: []const fetch.Header) ![]FetchHeader {
    var out: std.ArrayList(FetchHeader) = .empty;
    for (headers) |header| if (!isCookie(header.name)) try out.append(arena, .{ .name = header.name, .value = header.value });
    return out.items;
}

fn copied(arena: Allocator, headers: []const fetch.Header) ![]const FetchHeader {
    const out = try arena.alloc(FetchHeader, headers.len);
    for (headers, out) |from, *to| to.* = .{ .name = from.name, .value = from.value };
    return out;
}

/// What clients hear of an answer that redirects. All of it is in `arena`.
pub fn redirectFrom(arena: Allocator, url: []const u8, response: *const fetch.Response) !engine_mod.devtools.Redirect {
    const headers = try arena.alloc(FetchHeader, response.headers.items.len);
    for (response.headers.items, headers) |from, *to| to.* = .{ .name = try arena.dupe(u8, from.name), .value = try arena.dupe(u8, from.value) };
    return .{ .url = url, .status = response.status, .status_text = try arena.dupe(u8, response.headers.reason), .headers = headers };
}

/// The realm when the server wants a name and a password that are sent as they are.
fn realmOf(headers: *const fetch.HeaderBlock) ?[]const u8 {
    var all = headers.each("www-authenticate");
    while (all.next()) |value| {
        if (!std.ascii.startsWithIgnoreCase(value, "basic") or (value.len > 5 and value[5] != ' ')) continue;
        const at = std.ascii.findIgnoreCase(value, "realm=\"") orelse return "";
        const rest = value[at + "realm=\"".len ..];
        return rest[0 .. std.mem.indexOfScalar(u8, rest, '"') orelse rest.len];
    }
    return null;
}

/// How near a server is by its name alone, for one that was not asked.
pub fn namedSpace(server: []const u8) net.policy.AddressSpace {
    const url = net.url.Url.parse(server) catch return .public;
    const host = url.host();
    if (std.ascii.eqlIgnoreCase(host, "localhost")) return .loopback;
    const bare = if (host.len > 2 and host[0] == '[') host[1 .. host.len - 1] else host;
    return if (std.Io.net.IpAddress.parse(bare, 0)) |address| .of(address) else |_| .public;
}

// What clients say, for `EngineOptions.interceptor`.

const unknown_id: []const u8 = "Invalid InterceptionId.";
const wrong_stage: []const u8 = "Invalid state for this method";
const bad_header = "Invalid header";

pub fn decide(ctx: ?*anyopaque, id: u64, decision: intercept.Decision) anyerror!?[]const u8 {
    const page: *Page = @ptrCast(@alignCast(ctx.?));
    const job = find(page, id) orelse return unknown_id;
    const stage = job.held.at.?.stage;
    if ((stage == .login) != (decision == .login)) return wrong_stage;
    const wrong: ?[]const u8 = switch (decision) {
        .go_on => |changes| if (stage == .request) try goOn(page, job, changes) else if (changes.isEmpty()) null else wrong_stage,
        .answer => |answer| try answerWith(page, job, answer),
        .fail => |reason| failed: {
            setResult(page, job, errorOf(reason));
            job.held.is_shown = true;
            break :failed null;
        },
        .change_answer => |changes| if (stage == .answer) try changeAnswer(page, job, changes) else wrong_stage,
        .login => |given| if (given) |login| try logIn(page, job, login.user, login.password) else refused: {
            job.held.login_is_refused = true;
            break :refused null;
        },
    };
    if (wrong != null) return wrong;
    job.held.at = null;
    page.traffic.startMore(null);
    return null;
}

pub fn release(ctx: ?*anyopaque) anyerror!void {
    const page: *Page = @ptrCast(@alignCast(ctx.?));
    for (page.traffic.jobs.items) |job| job.held.at = null;
    page.traffic.startMore(null);
}

pub fn body(ctx: ?*anyopaque, id: u64) ?[]const u8 {
    const page: *Page = @ptrCast(@alignCast(ctx.?));
    const job = find(page, id) orelse return null;
    if (job.held.at.?.stage != .answer) return null;
    return if (job.result) |*response| response.body else |_| null;
}

fn find(page: *Page, id: u64) ?*Job {
    for (page.traffic.jobs.items) |job| if (job.held.at) |at| if (at.id == id) return job;
    return null;
}

fn setResult(page: *Page, job: *Job, result: anyerror!fetch.Response) void {
    if (job.result) |*response| response.deinit() else |_| {}
    job.result = result;
    page.traffic.end(job);
}

fn goOn(page: *Page, job: *Job, changes: intercept.Changes) !?[]const u8 {
    const gpa = page.host.gpa;
    const method = if (changes.method) |name| std.meta.stringToEnum(fetch.Method, name) orelse return "This method is not supported" else null;
    const headers = if (changes.headers) |given| try checked(job.arena.allocator(), given) orelse return bad_header else null;
    const url = changes.url orelse {
        if (headers) |list| job.request.headers = try inPlaceOf(job.arena.allocator(), job.request.headers, list);
        if (changes.body) |bytes| job.request.body = try job.arena.allocator().dupe(u8, bytes);
        if (method) |known| job.request.method = known;
        job.held.shows_answer = changes.shows_answer;
        return null;
    };
    var buf: [net.url.max_url_bytes]u8 = undefined;
    const parsed = net.url.Url.parse(url[0 .. std.mem.indexOfScalar(u8, url, '#') orelse url.len]) catch return "Invalid URL";
    const target = parsed.formatHref(&buf) catch return "Invalid URL";
    if (!origins.isNetwork(target)) return "Invalid URL";

    var response = try made(gpa, 307, "", &.{.{ .name = "Location", .value = target }}, "");
    errdefer response.deinit();
    try page.traffic.moved.ensureUnusedCapacity(gpa, 1);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    errdefer arena.deinit();
    const own_headers = if (headers) |list| try inPlaceOf(arena.allocator(), &.{}, list) else null;
    const own_body = if (changes.body) |bytes| try arena.allocator().dupe(u8, bytes) else null;
    // Those of documents that have gone, and of a request that did not get to its new address.
    var kept: usize = 0;
    for (page.traffic.moved.items) |*old| {
        const is_gone = old.network_id == job.request.network_id or (old.document != job.request.document and old.document != 0);
        if (is_gone) old.arena.promote(gpa).deinit() else {
            page.traffic.moved.items[kept] = old.*;
            kept += 1;
        }
    }
    page.traffic.moved.items.len = kept;
    page.traffic.moved.appendAssumeCapacity(.{
        .network_id = job.request.network_id,
        .document = job.request.document,
        .arena = arena.state,
        .method = method,
        .headers = own_headers,
        .body = own_body,
        .shows_answer = changes.shows_answer,
    });
    job.held.is_moved = true;
    setResult(page, job, response);
    return null;
}

fn answerWith(page: *Page, job: *Job, answer: intercept.Answer) !?[]const u8 {
    const headers = try checked(job.arena.allocator(), answer.headers) orelse return bad_header;
    const text = answer.status_text orelse phraseOf(answer.status);
    if (!engine_mod.devtools.isHeader("a", text)) return "Invalid http status code or phrase";
    const response = try made(page.host.gpa, answer.status, text, headers, answer.body);
    job.held.is_answered = true;
    setResult(page, job, response);
    return null;
}

fn changeAnswer(page: *Page, job: *Job, changes: @FieldType(intercept.Decision, "change_answer")) !?[]const u8 {
    if (changes.status == null and changes.status_text == null and changes.headers == null) return null;
    const old = if (job.result) |*response| response else |_| return "There is no answer to change";
    const status = changes.status orelse old.status;
    const text = changes.status_text orelse if (changes.status == null) old.headers.reason else phraseOf(status);
    if (!engine_mod.devtools.isHeader("a", text)) return "Invalid http status code or phrase";
    const headers = if (changes.headers) |given| try checked(job.arena.allocator(), given) orelse return bad_header else old.headers.items;
    var next = try made(page.host.gpa, status, text, headers, old.body);
    // Where it came from stays true.
    next.peer = old.peer;
    setResult(page, job, next);
    return null;
}

fn logIn(page: *Page, job: *Job, user: []const u8, password: []const u8) !?[]const u8 {
    const arena = job.arena.allocator();
    const plain = try std.mem.concat(arena, u8, &.{ user, ":", password });
    const encoder = std.base64.standard.Encoder;
    const value = try arena.alloc(u8, "Basic ".len + encoder.calcSize(plain.len));
    @memcpy(value[0.."Basic ".len], "Basic ");
    _ = encoder.encode(value["Basic ".len..], plain);
    var headers: std.ArrayList(fetch.Header) = .empty;
    try headers.appendSlice(arena, job.request.headers);
    try put(arena, &headers, "Authorization", value);
    job.request.headers = headers.items;
    page.traffic.again(job);
    return null;
}

/// Null when one of them cannot be sent.
fn checked(arena: Allocator, given: []const intercept.Header) !?[]const fetch.Header {
    const headers = try arena.alloc(fetch.Header, given.len);
    for (given, headers) |from, *to| {
        if (!engine_mod.devtools.isHeader(from.name, from.value)) return null;
        to.* = .{ .name = from.name, .value = from.value };
    }
    return headers;
}

/// A response like one from a server. Copies everything.
fn made(gpa: Allocator, status: u16, reason: []const u8, headers: []const fetch.Header, content: []const u8) !fetch.Response {
    var head: std.Io.Writer.Allocating = .init(gpa);
    defer head.deinit();
    const w = &head.writer;
    w.print("HTTP/1.1 {d} {s}\r\n", .{ status, reason }) catch return error.OutOfMemory;
    for (headers) |header| w.print("{s}{s}", .{ header.name, header.value }) catch return error.OutOfMemory;
    const text = head.written();
    const found = try gpa.alloc(fetch.Header, headers.len);
    defer gpa.free(found);
    var at = std.mem.indexOf(u8, text, "\r\n").? + 2;
    for (headers, found) |header, *to| {
        to.name = text[at..][0..header.name.len];
        at += header.name.len;
        to.value = text[at..][0..header.value.len];
        at += header.value.len;
    }
    var block: fetch.HeaderBlock = try .copy(gpa, text, found);
    errdefer block.deinit(gpa);
    const policy = try block.securityPolicy(gpa);
    errdefer if (policy) |known| gpa.free(known);
    return .{ .status = status, .headers = block, .content_security_policy = policy, .body = try gpa.dupe(u8, content), .allocator = gpa };
}

fn phraseOf(status: u16) []const u8 {
    const known = std.enums.fromInt(std.http.Status, status) orelse return "";
    return known.phrase() orelse "";
}

fn errorOf(reason: intercept.Reason) anyerror {
    return switch (reason) {
        .Failed => error.RequestFailed,
        .Aborted => error.RequestAborted,
        .TimedOut => error.Timeout,
        .AccessDenied => error.AccessDenied,
        .ConnectionClosed => error.ConnectionClosed,
        .ConnectionReset => error.ConnectionReset,
        .ConnectionRefused => error.ConnectionRefused,
        .ConnectionAborted => error.ConnectionAborted,
        .ConnectionFailed => error.ConnectionFailed,
        .NameNotResolved => error.UnknownHostName,
        .InternetDisconnected => error.InternetDisconnected,
        .AddressUnreachable => error.HostUnreachable,
        .BlockedByClient => error.BlockedByClient,
        .BlockedByResponse => error.BlockedByResponse,
    };
}

test "each reason of a client has its name in Chrome" {
    for ([_]struct { intercept.Reason, []const u8 }{
        .{ .Failed, "net::ERR_FAILED" },
        .{ .Aborted, "net::ERR_ABORTED" },
        .{ .TimedOut, "net::ERR_TIMED_OUT" },
        .{ .AccessDenied, "net::ERR_ACCESS_DENIED" },
        .{ .ConnectionClosed, "net::ERR_CONNECTION_CLOSED" },
        .{ .ConnectionReset, "net::ERR_CONNECTION_RESET" },
        .{ .ConnectionRefused, "net::ERR_CONNECTION_REFUSED" },
        .{ .ConnectionAborted, "net::ERR_CONNECTION_ABORTED" },
        .{ .ConnectionFailed, "net::ERR_CONNECTION_FAILED" },
        .{ .NameNotResolved, "net::ERR_NAME_NOT_RESOLVED" },
        .{ .InternetDisconnected, "net::ERR_INTERNET_DISCONNECTED" },
        .{ .AddressUnreachable, "net::ERR_ADDRESS_UNREACHABLE" },
        .{ .BlockedByClient, "net::ERR_BLOCKED_BY_CLIENT" },
        .{ .BlockedByResponse, "net::ERR_BLOCKED_BY_RESPONSE" },
    }) |case| try std.testing.expectEqualStrings(case[1], net_errors.nameOf(errorOf(case[0])));
}

test namedSpace {
    for ([_]struct { []const u8, net.policy.AddressSpace }{
        .{ "http://127.0.0.1:81", .loopback },
        .{ "http://localhost", .loopback },
        .{ "https://[::1]:4", .loopback },
        .{ "http://10.1.2.3", .local },
        .{ "https://site.example", .public },
        .{ "nonsense", .public },
    }) |case| try std.testing.expectEqual(case[1], namedSpace(case[0]));
}
