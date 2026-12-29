//! `Fetch`: a client looks at the requests of the page before they are sent, and says what becomes of
//! them. The host holds the requests (`EngineOptions.interceptor`). It asks `wants` for each, tells the
//! client with `notePaused` or `noteLogin`, and gets the client's word as a `Decision`.

const std = @import("std");
const BrowserEngine = @import("../engine.zig").BrowserEngine;
const json_rpc = @import("devtools").json_rpc;
const body_streams = @import("body_streams.zig");
const notes = @import("notes.zig");
const Request = @import("request.zig").Request;

const Allocator = std.mem.Allocator;
pub const Header = notes.NetworkHeader;

pub const Stage = enum { Request, Response };

pub const Interception = struct {
    is_enabled: bool = false,
    /// Whether a client answers when a server asks for a name and a password.
    handles_logins: bool = false,
    patterns: std.ArrayList(Pattern) = .empty,
    streams: std.ArrayList(body_streams.Stream) = .empty,
    next_id: u64 = 1,

    const Pattern = struct { url: []u8, kind: ?[]u8, stage: Stage };

    pub fn deinit(self: *Interception, gpa: Allocator) void {
        clear(gpa, &self.patterns);
        self.streams.deinit(gpa);
        self.* = undefined;
    }

    fn clear(gpa: Allocator, patterns: *std.ArrayList(Pattern)) void {
        for (patterns.items) |pattern| {
            gpa.free(pattern.url);
            if (pattern.kind) |kind| gpa.free(kind);
        }
        patterns.clearAndFree(gpa);
    }

    /// Whether the client wants to see a request at this stage. `kind` is one of Chrome's, such as `Script`.
    pub fn wants(self: *const Interception, url: []const u8, kind: []const u8, stage: Stage) bool {
        if (!self.is_enabled) return false;
        for (self.patterns.items) |pattern| {
            if (pattern.stage != stage) continue;
            if (pattern.kind) |wanted| if (!std.mem.eql(u8, wanted, kind)) continue;
            if (matches(pattern.url, url)) return true;
        }
        return false;
    }

    /// For the next request that waits.
    pub fn newId(self: *Interception) u64 {
        defer self.next_id += 1;
        return self.next_id;
    }
};

/// `*` stands for any text, `?` for one character, and a backslash takes that from the next one.
fn matches(pattern: []const u8, text: []const u8) bool {
    var p: usize = 0;
    var t: usize = 0;
    var star: ?struct { p: usize, t: usize } = null;
    while (true) {
        if (p < pattern.len and pattern[p] == '*') {
            p += 1;
            star = .{ .p = p, .t = t };
            continue;
        }
        if (t == text.len) return p == pattern.len;
        if (p < pattern.len) {
            const is_escape = pattern[p] == '\\' and p + 1 < pattern.len;
            const wanted = pattern[p + @intFromBool(is_escape)];
            if (wanted == text[t] or (wanted == '?' and !is_escape)) {
                p += 1 + @as(usize, @intFromBool(is_escape));
                t += 1;
                continue;
            }
        }
        const back = &(star orelse return false);
        back.t += 1;
        p = back.p;
        t = back.t;
    }
}

/// Names and values of a changed request or a made answer.
pub const Changes = struct {
    /// Goes the way of a redirect, so that it is checked like one.
    url: ?[]const u8 = null,
    method: ?[]const u8 = null,
    /// In the place of all that the request has.
    headers: ?[]const Header = null,
    body: ?[]const u8 = null,
    /// Whether the client wants to see the answer too.
    shows_answer: ?bool = null,

    pub fn isEmpty(self: Changes) bool {
        return self.url == null and self.method == null and self.headers == null and self.body == null;
    }
};

pub const Answer = struct {
    status: u16,
    /// Null for the usual one.
    status_text: ?[]const u8 = null,
    headers: []const Header = &.{},
    body: []const u8 = "",
};

/// Chrome's names for the reasons that a client can give.
pub const Reason = enum {
    Failed,
    Aborted,
    TimedOut,
    AccessDenied,
    ConnectionClosed,
    ConnectionReset,
    ConnectionRefused,
    ConnectionAborted,
    ConnectionFailed,
    NameNotResolved,
    InternetDisconnected,
    AddressUnreachable,
    BlockedByClient,
    BlockedByResponse,
};

/// All of it only lives while `Interceptor.decide` runs.
pub const Decision = union(enum) {
    go_on: Changes,
    answer: Answer,
    fail: Reason,
    /// Null for what the server has sent.
    change_answer: struct { status: ?u16 = null, status_text: ?[]const u8 = null, headers: ?[]const Header = null },
    /// Null when the client has none to give.
    login: ?struct { user: []const u8, password: []const u8 },
};

/// Neither function may call the engine, except for `notePaused` and `noteLogin`.
pub const Interceptor = struct {
    ctx: ?*anyopaque,
    /// Null when it is done, or else what the client did wrong.
    decide: *const fn (ctx: ?*anyopaque, id: u64, decision: Decision) anyerror!?[]const u8,
    /// Nobody looks at requests any more: all that wait go on.
    release: *const fn (ctx: ?*anyopaque) anyerror!void,
    /// Of an answer that waits.
    body: *const fn (ctx: ?*anyopaque, id: u64) ?[]const u8,
};

pub const Paused = struct {
    id: u64,
    network_id: u64,
    place: notes.Place,
    /// One of Chrome's, such as `Script`.
    kind: []const u8,
    url: []const u8,
    method: []const u8,
    headers: []const Header,
    body: []const u8,
    /// What came for it, at the later stage.
    result: ?union(enum) { failed, answer: struct { status: u16, status_text: []const u8, headers: []const Header } } = null,
};

/// The client has to decide about a request, or about its answer.
pub fn notePaused(engine: *BrowserEngine, paused: Paused) !void {
    var w: json_rpc.JsonWriter = .init(engine.state.devtools.allocator);
    defer w.deinit();
    try writePaused(engine, &w, &paused);
    try w.raw(",\"networkId\":");
    try engine.state.devtools.writeName(&w, paused.network_id);
    if (paused.result) |result| switch (result) {
        .failed => try w.raw(",\"responseErrorReason\":\"Failed\""),
        .answer => |answer| {
            try w.buf.print(w.allocator, ",\"responseStatusCode\":{d},\"responseStatusText\":", .{answer.status});
            try w.string(answer.status_text);
            try w.raw(",\"responseHeaders\":[");
            for (answer.headers, 0..) |header, i| {
                try w.raw(if (i == 0) "{\"name\":" else ",{\"name\":");
                try w.string(header.name);
                try w.raw(",\"value\":");
                try w.string(header.value);
                try w.byte('}');
            }
            try w.byte(']');
        },
    };
    try w.byte('}');
    try engine.state.devtools.events.pushKept("Fetch.requestPaused", w.buf.items);
}

/// The server wants a name and a password for a request.
pub fn noteLogin(engine: *BrowserEngine, paused: Paused, origin: []const u8, realm: []const u8) !void {
    var w: json_rpc.JsonWriter = .init(engine.state.devtools.allocator);
    defer w.deinit();
    try writePaused(engine, &w, &paused);
    try w.raw(",\"authChallenge\":{\"source\":\"Server\",\"scheme\":\"basic\",\"origin\":");
    try w.string(origin);
    try w.raw(",\"realm\":");
    try w.string(realm);
    try w.raw("}}");
    try engine.state.devtools.events.pushKept("Fetch.authRequired", w.buf.items);
}

fn writePaused(engine: *BrowserEngine, w: *json_rpc.JsonWriter, paused: *const Paused) !void {
    try w.buf.print(w.allocator, "{{\"requestId\":\"interception-{d}\",\"frameId\":", .{paused.id});
    try notes.writeFrame(engine.state.devtools, w, paused.place.frame);
    try w.raw(",\"resourceType\":");
    try w.string(paused.kind);
    try w.raw(",\"request\":");
    try notes.writeRequest(w, paused.url, paused.method, paused.headers, paused.body);
}

pub fn enable(it: Request) ![]u8 {
    if (it.engine.state.options.interceptor == null) return it.refuse("The requests of this page cannot be intercepted");
    const devtools = it.engine.state.devtools;
    const gpa = devtools.allocator;
    var patterns: std.ArrayList(Interception.Pattern) = .empty;
    defer Interception.clear(gpa, &patterns);
    const given = if (it.params) |params| params.get("patterns") else null;
    if (given) |list| {
        if (list != .array) return it.invalid("patterns: an array is required");
        for (list.array.items) |item| {
            if (item != .object) return it.invalid("patterns: an object is required");
            const of: Request = .{ .engine = it.engine, .allocator = it.allocator, .id = it.id, .params = item.object };
            const stage = std.meta.stringToEnum(Stage, of.string("requestStage") orelse "Request") orelse return it.invalid("patterns: the requestStage is unknown");
            try addPattern(gpa, &patterns, of.string("urlPattern") orelse "*", of.string("resourceType"), stage);
        }
    } else try addPattern(gpa, &patterns, "*", null, .Request);
    const own = &devtools.interception;
    std.mem.swap(std.ArrayList(Interception.Pattern), &own.patterns, &patterns);
    own.handles_logins = it.boolean("handleAuthRequests") orelse false;
    own.is_enabled = true;
    return it.done();
}

fn addPattern(gpa: Allocator, patterns: *std.ArrayList(Interception.Pattern), url: []const u8, kind: ?[]const u8, stage: Stage) !void {
    try patterns.ensureUnusedCapacity(gpa, 1);
    const own_url = try gpa.dupe(u8, url);
    errdefer gpa.free(own_url);
    patterns.appendAssumeCapacity(.{ .url = own_url, .kind = if (kind) |name| try gpa.dupe(u8, name) else null, .stage = stage });
}

pub fn disable(it: Request) ![]u8 {
    const devtools = it.engine.state.devtools;
    const own = &devtools.interception;
    if (!own.is_enabled) return it.done();
    own.is_enabled = false;
    own.handles_logins = false;
    Interception.clear(devtools.allocator, &own.patterns);
    own.streams.clearAndFree(devtools.allocator);
    const interceptor = it.engine.state.options.interceptor.?;
    try interceptor.release(interceptor.ctx);
    return it.done();
}

pub fn continueRequest(it: Request) ![]u8 {
    var arena: std.heap.ArenaAllocator = .init(it.allocator);
    defer arena.deinit();
    var changes: Changes = .{ .url = it.string("url"), .method = it.string("method"), .shows_answer = it.boolean("interceptResponse") };
    if (it.string("postData")) |text| changes.body = try decoded(arena.allocator(), text) orelse return it.invalid("postData: base64 is required");
    if (has(it, "headers")) changes.headers = try headersOf(it, arena.allocator(), "headers") orelse return it.invalid(bad_headers);
    return decide(it, .{ .go_on = changes });
}

pub fn fulfill(it: Request) ![]u8 {
    var arena: std.heap.ArenaAllocator = .init(it.allocator);
    defer arena.deinit();
    var answer: Answer = .{
        .status = statusOf(it.int("responseCode") orelse return it.invalid("responseCode: an integer is required")) orelse return it.invalid(bad_status),
        .status_text = it.string("responsePhrase"),
    };
    if (it.string("binaryResponseHeaders") != null) return it.refuse("binaryResponseHeaders are not supported");
    if (has(it, "responseHeaders")) answer.headers = try headersOf(it, arena.allocator(), "responseHeaders") orelse return it.invalid(bad_headers);
    if (it.string("body")) |text| answer.body = try decoded(arena.allocator(), text) orelse return it.invalid("body: base64 is required");
    return decide(it, .{ .answer = answer });
}

pub fn fail(it: Request) ![]u8 {
    const name = it.string("errorReason") orelse return it.invalid("errorReason: a string is required");
    return decide(it, .{ .fail = std.meta.stringToEnum(Reason, name) orelse return it.invalid("Unknown errorReason") });
}

pub fn continueResponse(it: Request) ![]u8 {
    var arena: std.heap.ArenaAllocator = .init(it.allocator);
    defer arena.deinit();
    var changes: @FieldType(Decision, "change_answer") = .{ .status_text = it.string("responsePhrase") };
    if (it.int("responseCode")) |code| changes.status = statusOf(code) orelse return it.invalid(bad_status);
    if (it.string("binaryResponseHeaders") != null) return it.refuse("binaryResponseHeaders are not supported");
    if (has(it, "responseHeaders")) changes.headers = try headersOf(it, arena.allocator(), "responseHeaders") orelse return it.invalid(bad_headers);
    return decide(it, .{ .change_answer = changes });
}

pub fn continueWithAuth(it: Request) ![]u8 {
    const given = if (it.params) |params| params.get("authChallengeResponse") else null;
    if (given == null or given.? != .object) return it.invalid("authChallengeResponse: an object is required");
    const of: Request = .{ .engine = it.engine, .allocator = it.allocator, .id = it.id, .params = given.?.object };
    const kind = std.meta.stringToEnum(enum { Default, CancelAuth, ProvideCredentials }, of.string("response") orelse "") orelse return it.invalid("authChallengeResponse: the response is unknown");
    return decide(it, .{ .login = if (kind == .ProvideCredentials) .{ .user = of.string("username") orelse "", .password = of.string("password") orelse "" } else null });
}

pub fn getResponseBody(it: Request) ![]u8 {
    const id = switch (try waiting(it)) {
        .refused => |text| return text,
        .id => |id| id,
    };
    const interceptor = it.engine.state.options.interceptor.?;
    const body = interceptor.body(interceptor.ctx, id) orelse return it.refuse(no_body);
    var w: json_rpc.JsonWriter = .init(it.allocator);
    defer w.deinit();
    try w.raw("{\"body\":");
    try w.base64(body);
    try w.raw(",\"base64Encoded\":true}");
    return json_rpc.formatResponse(it.allocator, it.id, w.buf.items);
}

pub const no_body = "Can only get response body on requests captured after headers received.";
const bad_headers = "A list of headers with names and values is required";
const bad_status = "Invalid http status code or phrase";

fn decide(it: Request, decision: Decision) ![]u8 {
    const id = switch (try waiting(it)) {
        .refused => |text| return text,
        .id => |id| id,
    };
    const interceptor = it.engine.state.options.interceptor.?;
    if (try interceptor.decide(interceptor.ctx, id, decision)) |wrong| return it.invalid(wrong);
    return it.done();
}

/// The request that the message is about.
pub fn waiting(it: Request) !union(enum) { id: u64, refused: []u8 } {
    if (!it.engine.state.devtools.interception.is_enabled) return .{ .refused = try it.refuse("Fetch domain is not enabled") };
    const name = it.string("requestId") orelse return .{ .refused = try it.invalid("requestId: a string is required") };
    const number = std.mem.cutPrefix(u8, name, "interception-") orelse "";
    return .{ .id = std.fmt.parseInt(u64, number, 10) catch return .{ .refused = try it.invalid("Invalid InterceptionId.") } };
}

fn has(it: Request, name: []const u8) bool {
    return if (it.params) |params| params.get(name) != null else false;
}

/// Null when it is no list of headers. The texts are those of the message.
fn headersOf(it: Request, arena: Allocator, name: []const u8) !?[]const Header {
    const list = it.params.?.get(name).?;
    if (list != .array) return null;
    const headers = try arena.alloc(Header, list.array.items.len);
    for (list.array.items, headers) |item, *header| {
        if (item != .object) return null;
        header.* = .{
            .name = json_rpc.getStringParam(item.object, "name") orelse return null,
            .value = json_rpc.getStringParam(item.object, "value") orelse return null,
        };
    }
    return headers;
}

fn statusOf(code: i64) ?u16 {
    return if (code >= 100 and code <= 999) @intCast(code) else null;
}

fn decoded(arena: Allocator, text: []const u8) !?[]u8 {
    const decoder = std.base64.standard.Decoder;
    const out = try arena.alloc(u8, decoder.calcSizeForSlice(text) catch return null);
    decoder.decode(out, text) catch return null;
    return out;
}

test matches {
    for ([_]struct { []const u8, []const u8, bool }{
        .{ "*", "", true },
        .{ "*", "http://a/b", true },
        .{ "", "", true },
        .{ "", "a", false },
        .{ "http://a/*", "http://a/", true },
        .{ "http://a/*", "http://b/", false },
        .{ "*.png", "http://a/b.png.png", true },
        .{ "*.png", "http://a/b.pngx", false },
        .{ "*/a?c*", "http://x/abcd", true },
        .{ "*/a?c", "http://x/ac", false },
        .{ "*\\?q", "http://x/?q", true },
        .{ "*\\?q", "http://x/aq", false },
        .{ "a\\*", "a*", true },
        .{ "a\\*", "ab", false },
        .{ "a\\", "a\\", true },
        .{ "*a*b*c", "xxaxxbxxbc", true },
        .{ "*a*b*c", "xxaxxbxxcb", false },
    }) |case| {
        errdefer std.debug.print("{s} {s}\n", .{ case[0], case[1] });
        try std.testing.expectEqual(case[2], matches(case[0], case[1]));
    }
}
