//! The HTTP side of the server: `/json/version` and what else a client asks before it opens a WebSocket.

const std = @import("std");
const realtime = @import("realtime");
const access = @import("access.zig");
const browser_mod = @import("browser.zig");
const browser_methods = @import("browser_methods.zig");
const message_mod = @import("message.zig");
const Agents = @import("agents.zig").Agents;
const Server = @import("server.zig").Server;

const Allocator = std.mem.Allocator;
const Id = message_mod.Id;
const Request = std.http.Server.Request;
const Status = std.http.Status;

/// The page that a WebSocket is for, or null for the browser.
pub const Target = ?Id;

pub const Next = union(enum) {
    /// The next request on the same connection.
    again,
    close,
    upgraded: Target,
};

/// What the server has to know of a request. The headers that decide may come only once.
const Headers = struct {
    host: ?[]const u8 = null,
    origin: ?[]const u8 = null,
    site: ?[]const u8 = null,
    upgrade: ?[]const u8 = null,
    kind: ?[]const u8 = null,
    key: ?[]const u8 = null,
    version: ?[]const u8 = null,

    fn of(request: *const Request) error{Repeated}!Headers {
        var out: Headers = .{};
        var it = request.iterateHeaders();
        while (it.next()) |header| inline for (.{
            .{ "host", "host" },         .{ "origin", "origin" },         .{ "sec-fetch-site", "site" },
            .{ "upgrade", "upgrade" },   .{ "sec-websocket-key", "key" }, .{ "sec-websocket-version", "version" },
            .{ "content-type", "kind" },
        }) |name| if (std.ascii.eqlIgnoreCase(header.name, name[0])) {
            if (@field(out, name[1]) != null) return error.Repeated;
            @field(out, name[1]) = header.value;
        };
        return out;
    }
};

pub fn answer(server: *Server, request: *Request) !Next {
    var arena_state: std.heap.ArenaAllocator = .init(server.gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const headers = Headers.of(request) catch return refuse(request, .bad_request, "A header is there twice.\n");
    const host = headers.host orelse return refuse(request, .bad_request, "The Host header is missing.\n");
    if (!access.isHostAllowed(host)) return refuse(request, .forbidden, "The Host header has to be an IP address or localhost.\n");
    if (!access.isOriginAllowed(headers.origin, server.options.allowed_origins)) {
        return refuse(request, .forbidden, "Pages may not use this server. --allow-origin lets one do it.\n");
    }
    if (headers.origin == null) if (headers.site) |site| if (!std.mem.eql(u8, site, "none") and !std.mem.eql(u8, site, "same-origin")) {
        return refuse(request, .forbidden, "Pages may not use this server.\n");
    };

    const full = request.head.target;
    const query_at = std.mem.indexOfScalar(u8, full, '?') orelse full.len;
    const path = std.mem.trimEnd(u8, full[0..query_at], "/");
    const query = if (query_at < full.len) full[query_at + 1 ..] else "";
    const method = request.head.method;

    if (std.mem.cutPrefix(u8, path, "/devtools/")) |name| return upgrade(server, request, &headers, name, arena);
    if (std.mem.eql(u8, path, "/mcp")) if (server.options.agents) |agents| return tell(agents, request, &headers);
    if (!std.mem.startsWith(u8, path, "/json")) return refuse(request, .not_found, "Not found.\n");
    const what = path["/json".len..];
    if (std.mem.startsWith(u8, what, "/new")) {
        // As in Chrome, so that no page can do it with a picture or a form.
        if (method != .PUT) return refuse(request, .method_not_allowed, "This needs PUT.\n");
        const url = try percentDecoded(arena, query);
        return shown(server, request, arena, host, .{ .open = if (url.len == 0) "about:blank" else url });
    }
    if (method != .GET) return refuse(request, .method_not_allowed, "This needs GET.\n");
    if (std.mem.eql(u8, what, "/version")) return json(request, arena, .{
        .Browser = browser_methods.product,
        .@"Protocol-Version" = browser_methods.protocol_version,
        .@"User-Agent" = server.browser.host.options.user_agent,
        .@"V8-Version" = "",
        .@"WebKit-Version" = "",
        .webSocketDebuggerUrl = try std.fmt.allocPrint(arena, "ws://{s}/devtools/browser/{s}", .{ host, server.browser.id }),
    });
    if (what.len == 0 or std.mem.eql(u8, what, "/list")) return shown(server, request, arena, host, .list);
    if (std.mem.cutPrefix(u8, what, "/activate/")) |name| if (idOf(name)) |id| {
        _ = ask(server, arena, .{ .find = id }) catch return refuse(request, .not_found, "No such target id.\n");
        return text(request, "Target activated");
    };
    if (std.mem.cutPrefix(u8, what, "/close/")) |name| if (idOf(name)) |id| {
        _ = ask(server, arena, .{ .close = id }) catch return refuse(request, .not_found, "No such target id.\n");
        return text(request, "Target is closing");
    };
    return refuse(request, .not_found, "Not found.\n");
}

/// A message for an agent of MCP takes no more.
const max_told_bytes = 2 << 20;

/// Streamable HTTP without the streams, as each message has at most one answer.
fn tell(agents: *Agents, request: *Request, headers: *const Headers) !Next {
    if (request.head.method != .POST) return refuse(request, .method_not_allowed, "This needs POST.\n");
    const kind = headers.kind orelse "";
    const name = std.mem.trim(u8, kind[0 .. std.mem.indexOfScalar(u8, kind, ';') orelse kind.len], " \t");
    if (!std.ascii.eqlIgnoreCase(name, "application/json")) return refuse(request, .unsupported_media_type, "This needs application/json.\n");
    var buffer: [4096]u8 = undefined;
    const reader = request.readerExpectContinue(&buffer) catch |err| switch (err) {
        error.HttpExpectationFailed => return refuse(request, .expectation_failed, "This expectation is unknown.\n"),
        else => |other| return other,
    };
    const body = reader.allocRemaining(agents.gpa, .limited(max_told_bytes)) catch |err| switch (err) {
        error.StreamTooLong => return refuse(request, .payload_too_large, "The message is too long.\n"),
        else => |other| return other,
    };
    const reply = agents.answer(body) catch |err| {
        if (err == error.Canceled) return error.Canceled;
        return refuse(request, .service_unavailable, "The browser cannot answer.\n");
    } orelse return send(request, .accepted, "text/plain; charset=UTF-8", "");
    defer agents.gpa.free(reply);
    return send(request, .ok, "application/json", reply);
}

fn idOf(name: []const u8) ?Id {
    return if (name.len == @typeInfo(Id).array.len) name[0..@typeInfo(Id).array.len].* else null;
}

const What = @FieldType(browser_mod.Request, "what");

fn ask(server: *Server, arena: Allocator, what: What) ![]const browser_mod.Shown {
    var request: browser_mod.Request = .{ .what = what, .arena = arena };
    return server.browser.ask(&request);
}

fn upgrade(server: *Server, request: *Request, headers: *const Headers, name: []const u8, arena: Allocator) !Next {
    const target: Target = if (std.mem.cutPrefix(u8, name, "browser/")) |id| browser: {
        if (!std.mem.eql(u8, id, &server.browser.id)) return refuse(request, .not_found, "No such browser.\n");
        break :browser null;
    } else if (std.mem.cutPrefix(u8, name, "page/")) |page| page: {
        const id = idOf(page) orelse return refuse(request, .not_found, "No such target id.\n");
        _ = ask(server, arena, .{ .find = id }) catch return refuse(request, .not_found, "No such target id.\n");
        break :page id;
    } else return refuse(request, .not_found, "Not found.\n");

    const is_websocket = std.ascii.eqlIgnoreCase(headers.upgrade orelse "", "websocket") and std.mem.eql(u8, headers.version orelse "", "13");
    const key = headers.key orelse "";
    if (!is_websocket or key.len != 24 or request.head.method != .GET or request.head.version != .@"HTTP/1.1") {
        return refuse(request, .bad_request, "This address is for a WebSocket.\n");
    }
    var accept: [28]u8 = undefined;
    realtime.computeAcceptKey(key, &accept);
    const out = request.server.out;
    try out.print("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: {s}\r\n\r\n", .{accept});
    try out.flush();
    return .{ .upgraded = target };
}

const Entry = struct {
    description: []const u8 = "",
    devtoolsFrontendUrl: []const u8 = "",
    id: []const u8,
    title: []const u8,
    type: []const u8 = "page",
    url: []const u8,
    webSocketDebuggerUrl: []const u8,
};

fn shown(server: *Server, request: *Request, arena: Allocator, host: []const u8, what: What) !Next {
    const tabs = ask(server, arena, what) catch return refuse(request, .internal_server_error, "Could not do it.\n");
    const entries = try arena.alloc(Entry, tabs.len);
    for (tabs, entries) |*tab, *entry| entry.* = .{
        .id = &tab.id,
        .title = tab.title,
        .url = tab.url,
        .webSocketDebuggerUrl = try std.fmt.allocPrint(arena, "ws://{s}/devtools/page/{s}", .{ host, tab.id }),
    };
    return if (what == .open) json(request, arena, entries[0]) else json(request, arena, entries);
}

fn json(request: *Request, arena: Allocator, value: anytype) !Next {
    return send(request, .ok, "application/json; charset=UTF-8", try std.json.Stringify.valueAlloc(arena, value, .{ .whitespace = .indent_2 }));
}

fn text(request: *Request, content: []const u8) !Next {
    return send(request, .ok, "text/plain; charset=UTF-8", content);
}

fn refuse(request: *Request, status: Status, why: []const u8) !Next {
    return send(request, status, "text/plain; charset=UTF-8", why);
}

fn send(request: *Request, status: Status, kind: []const u8, content: []const u8) !Next {
    const keep = request.head.keep_alive and (status == .ok or status == .accepted);
    try request.respond(content, .{ .status = status, .keep_alive = keep, .extra_headers = &.{
        .{ .name = "Content-Type", .value = kind },
        .{ .name = "Cache-Control", .value = "no-cache" },
        .{ .name = "X-Content-Type-Options", .value = "nosniff" },
    } });
    return if (keep) .again else .close;
}

fn percentDecoded(arena: Allocator, query: []const u8) ![]const u8 {
    return std.Uri.percentDecodeInPlace(try arena.dupe(u8, query));
}
