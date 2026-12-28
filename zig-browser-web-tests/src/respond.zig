//! Answers requests as upstream's server does, from the files of the checkout.
//! Files are untrusted data here: nothing in them is run.

const std = @import("std");
const template = @import("template.zig");
const urls = @import("urls.zig");
const wrappers = @import("wrappers.zig");
const Files = @import("files.zig").Files;

pub const Header = template.Header;

pub const Request = struct {
    method: []const u8 = "GET",
    /// The path and query.
    target: []const u8,
    /// Host and port as the browser sent them.
    host: []const u8 = urls.host ++ ":8000",
    headers: []const Header = &.{},
};

pub const Response = struct {
    status: u16 = 200,
    reason: []const u8 = "OK",
    headers: []const Header = &.{},
    body: []const u8 = "",
    /// Upstream sends some bodies slowly.
    delay_ms: u32 = 0,
    /// The whole answer as its file has it, status line included, for a server that sends bytes.
    raw: ?[]const u8 = null,
    /// The answer would need something this server lacks.
    missing: ?[]const u8 = null,

    pub fn header(self: Response, name: []const u8) ?[]const u8 {
        for (self.headers) |h| if (std.ascii.eqlIgnoreCase(h.name, name)) return h.value;
        return null;
    }
};

const harness_report = @embedFile("harness_report.js");

pub fn respond(arena: std.mem.Allocator, files: Files, serial: *u64, request: Request) !Response {
    const parts = urls.split(request.target);
    if (parts.path.len == 0 or parts.path[0] != '/') return failure(400, "Bad Request");
    var path = (try urls.decodePercent(arena, parts.path, false))[1..];
    if (std.mem.startsWith(u8, path, "tools/")) return failure(404, "Not Found");
    if (std.mem.endsWith(u8, path, ".py")) return .{ .status = 501, .reason = "Not Implemented", .missing = path };
    if (!std.mem.eql(u8, request.method, "GET") and !std.mem.eql(u8, request.method, "HEAD")) return failure(405, "Method Not Allowed");
    if (std.mem.eql(u8, path, "resources/WebIDLParser.js")) path = "resources/webidl2/lib/webidl2.js";

    var context: template.Context = .{ .path = parts.path, .query = parts.query, .headers = request.headers, .serial = serial };
    const colon = std.mem.lastIndexOfScalar(u8, request.host, ':');
    context.host = request.host[0 .. colon orelse request.host.len];
    context.port = if (colon) |c| std.fmt.parseInt(u16, request.host[c + 1 ..], 10) catch 80 else 80;

    if (std.mem.eql(u8, path, "resources/testharnessreport.js")) return .{ .headers = try contentType(arena, "text/javascript"), .body = harness_report };
    var out: Response = .{};
    if (try wrappers.make(arena, files, path, parts.query)) |made| {
        out.body = made.body;
        out.headers = try headersOf(arena, files, made.path, made.content_type, context) orelse return failure(500, "Internal Server Error");
    } else {
        const body = try files.read(arena, path) orelse return failure(404, "Not Found");
        if (std.mem.endsWith(u8, path, ".asis")) return written(arena, body);
        out.body = body;
        out.headers = try headersOf(arena, files, path, typeOf(path), context) orelse return failure(500, "Internal Server Error");
    }
    if (std.mem.indexOf(u8, std.fs.path.basenamePosix(path), ".sub.") != null) {
        out.body = template.fill(arena, out.body, isMarkup(path), context) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.BadTemplate => return failure(500, "Internal Server Error"),
        };
    }
    if (parts.query) |query| if (try lastPipe(arena, query)) |pipes| {
        applyPipes(arena, &out, pipes, context) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.BadTemplate, error.BadPipe => return failure(500, "Internal Server Error"),
            error.MissingPipe => return .{ .status = 501, .reason = "Not Implemented", .missing = pipes },
        };
    };
    return out;
}

/// The parts of an answer that a file holds as it goes over the wire.
fn written(arena: std.mem.Allocator, raw: []const u8) !Response {
    var out: Response = .{ .raw = raw };
    var headers: std.ArrayList(Header) = .empty;
    var lines = std.mem.splitScalar(u8, raw, '\n');
    var first = std.mem.splitScalar(u8, std.mem.trimEnd(u8, lines.first(), "\r"), ' ');
    _ = first.first();
    out.status = std.fmt.parseInt(u16, first.next() orelse "", 10) catch return failure(500, "Internal Server Error");
    out.reason = first.rest();
    while (lines.next()) |whole| {
        const line = std.mem.trimEnd(u8, whole, "\r");
        if (line.len == 0) break;
        const colon = std.mem.indexOfScalar(u8, line, ':') orelse continue;
        try headers.append(arena, .{ .name = line[0..colon], .value = std.mem.trim(u8, line[colon + 1 ..], " \t") });
    }
    out.headers = headers.items;
    out.body = lines.rest();
    return out;
}

fn failure(status: u16, reason: []const u8) Response {
    return .{ .status = status, .reason = reason, .headers = &.{.{ .name = "Content-Type", .value = "text/plain" }}, .body = reason };
}

fn contentType(arena: std.mem.Allocator, value: []const u8) ![]const Header {
    return arena.dupe(Header, &.{.{ .name = "Content-Type", .value = value }});
}

/// Null if a template in a `.sub.headers` file cannot be filled in.
fn headersOf(arena: std.mem.Allocator, files: Files, path: []const u8, default_type: []const u8, context: template.Context) !?[]const Header {
    var out: std.ArrayList(Header) = .empty;
    const directory = if (std.fs.path.dirnamePosix(path)) |d| try std.mem.concat(arena, u8, &.{ d, "/__dir__" }) else "__dir__";
    for ([_][]const u8{ directory, path }) |owner| {
        const filled = try files.read(arena, try std.mem.concat(arena, u8, &.{ owner, ".sub.headers" }));
        var text = filled orelse try files.read(arena, try std.mem.concat(arena, u8, &.{ owner, ".headers" })) orelse continue;
        if (filled != null) text = template.fill(arena, text, false, context) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.BadTemplate => return null,
        };
        var lines = std.mem.tokenizeAny(u8, text, "\r\n");
        while (lines.next()) |line| {
            const colon = std.mem.indexOfScalar(u8, line, ':') orelse continue;
            try out.append(arena, .{ .name = std.mem.trim(u8, line[0..colon], " \t"), .value = std.mem.trim(u8, line[colon + 1 ..], " \t") });
        }
    }
    for (out.items) |h| {
        if (std.ascii.eqlIgnoreCase(h.name, "content-type")) break;
    } else try out.insert(arena, 0, .{ .name = "Content-Type", .value = default_type });
    return out.items;
}

const types = [_]struct { []const u8, []const u8 }{
    .{ ".html", "text/html" },               .{ ".htm", "text/html" },
    .{ ".js", "text/javascript" },           .{ ".mjs", "text/javascript" },
    .{ ".css", "text/css" },                 .{ ".json", "application/json" },
    .{ ".xht", "application/xhtml+xml" },    .{ ".xhtm", "application/xhtml+xml" },
    .{ ".xhtml", "application/xhtml+xml" },  .{ ".xml", "application/xml" },
    .{ ".svg", "image/svg+xml" },            .{ ".png", "image/png" },
    .{ ".jpg", "image/jpeg" },               .{ ".jpeg", "image/jpeg" },
    .{ ".gif", "image/gif" },                .{ ".bmp", "image/bmp" },
    .{ ".avif", "image/avif" },              .{ ".jxl", "image/jxl" },
    .{ ".txt", "text/plain" },               .{ ".md", "text/plain" },
    .{ ".vtt", "text/vtt" },                 .{ ".wasm", "application/wasm" },
    .{ ".manifest", "text/cache-manifest" }, .{ ".event_stream", "text/event-stream" },
    .{ ".m4a", "audio/mp4" },                .{ ".mp3", "audio/mpeg" },
    .{ ".oga", "audio/ogg" },                .{ ".weba", "audio/webm" },
    .{ ".wav", "audio/x-wav" },              .{ ".mp4", "video/mp4" },
    .{ ".m4v", "video/mp4" },                .{ ".webm", "video/webm" },
};

fn typeOf(path: []const u8) []const u8 {
    const extension = std.fs.path.extension(path);
    for (types) |entry| if (std.mem.eql(u8, entry[0], extension)) return entry[1];
    return "application/octet-stream";
}

fn isMarkup(path: []const u8) bool {
    const extension = std.fs.path.extension(path);
    for ([_][]const u8{ ".html", ".htm", ".xht", ".xhtml", ".xml", ".svg" }) |e| if (std.mem.eql(u8, e, extension)) return true;
    return false;
}

fn lastPipe(arena: std.mem.Allocator, query: []const u8) !?[]const u8 {
    var out: ?[]const u8 = null;
    var pairs = std.mem.tokenizeScalar(u8, query, '&');
    while (pairs.next()) |pair| if (std.mem.cutPrefix(u8, pair, "pipe=")) |value| {
        if (value.len > 0) out = try urls.decodePercent(arena, value, true);
    };
    return out;
}

const PipeError = error{ OutOfMemory, BadTemplate, BadPipe, MissingPipe };

fn applyPipes(arena: std.mem.Allocator, out: *Response, text: []const u8, context: template.Context) PipeError!void {
    var rest = text;
    while (rest.len > 0) {
        const open = std.mem.indexOfAny(u8, rest, "(|") orelse rest.len;
        const name = std.mem.trim(u8, rest[0..open], " ");
        var arguments: std.ArrayList([]const u8) = .empty;
        if (open < rest.len and rest[open] == '(') {
            rest = rest[open + 1 ..];
            var argument: std.ArrayList(u8) = .empty;
            var escaped = false;
            const end = for (rest, 0..) |c, i| {
                if (escaped) {
                    escaped = false;
                    try argument.append(arena, c);
                } else switch (c) {
                    '\\' => escaped = true,
                    ')', ',' => {
                        try arguments.append(arena, try arena.dupe(u8, argument.items));
                        argument.clearRetainingCapacity();
                        if (c == ')') break i;
                    },
                    else => try argument.append(arena, c),
                }
            } else return error.BadPipe;
            rest = rest[end + 1 ..];
        } else rest = rest[open..];
        try applyPipe(arena, out, name, arguments.items, context);
        if (rest.len > 0) {
            if (rest[0] != '|') return error.BadPipe;
            rest = rest[1..];
        }
    }
}

fn applyPipe(arena: std.mem.Allocator, out: *Response, name: []const u8, arguments: []const []const u8, context: template.Context) PipeError!void {
    if (std.mem.eql(u8, name, "status")) {
        if (arguments.len != 1) return error.BadPipe;
        out.status = std.fmt.parseInt(u16, arguments[0], 10) catch return error.BadPipe;
    } else if (std.mem.eql(u8, name, "header")) {
        if (arguments.len < 2) return error.BadPipe;
        var kept: std.ArrayList(Header) = .empty;
        const append = arguments.len > 2 and std.ascii.eqlIgnoreCase(arguments[2], "true");
        for (out.headers) |h| if (append or !std.ascii.eqlIgnoreCase(h.name, arguments[0])) try kept.append(arena, h);
        for (arguments[0..2]) |a| if (std.mem.indexOfAny(u8, a, "\r\n") != null) return error.BadPipe;
        try kept.append(arena, .{ .name = arguments[0], .value = arguments[1] });
        out.headers = kept.items;
    } else if (std.mem.eql(u8, name, "sub")) {
        out.body = try template.fill(arena, out.body, arguments.len == 0 or !std.mem.eql(u8, arguments[0], "none"), context);
    } else if (std.mem.eql(u8, name, "slice")) {
        if (arguments.len == 0) return error.BadPipe;
        const start = try position(arguments[0], 0, out.body.len);
        const end = try position(if (arguments.len > 1) arguments[1] else "null", out.body.len, out.body.len);
        out.body = if (start < end) out.body[start..end] else "";
    } else if (std.mem.eql(u8, name, "trickle")) {
        // The pieces arrive together, after all the pauses between them.
        if (arguments.len != 1) return error.BadPipe;
        var steps = std.mem.splitScalar(u8, arguments[0], ':');
        var total: f64 = 0;
        while (steps.next()) |step| {
            if (step.len == 0) return error.BadPipe;
            if (step[0] == 'd') total += std.fmt.parseFloat(f64, step[1..]) catch return error.BadPipe;
        }
        if (!(total >= 0 and total <= 60)) return error.BadPipe;
        out.delay_ms = @intFromFloat(total * 1000);
    } else return error.MissingPipe;
}

fn position(text: []const u8, default: usize, len: usize) PipeError!usize {
    if (std.mem.eql(u8, text, "null") or text.len == 0) return default;
    const n = std.fmt.parseInt(i64, text, 10) catch return error.BadPipe;
    return if (n < 0) len -| @abs(n) else @min(@as(usize, @intCast(n)), len);
}
