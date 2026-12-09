const std = @import("std");
const client = @import("client");
const wire = @import("http_wire");

pub const fixture_path = "/fixture";
const body_cap: usize = 16 * 1024;
const total_ms: u32 = 900;
const idle_ms: u32 = 600;
const operation_ms: u32 = 600;
pub const Scratch = [wire.header_bytes_max + body_cap]u8;

pub fn fetch(io: std.Io, port: u16, response_scratch: *Scratch) ![]const u8 {
    if (port < 1024) return error.InvalidPort;
    var host_buf: [21]u8 = undefined;
    const host = try std.fmt.bufPrint(&host_buf, "127.0.0.1:{d}", .{port});
    var request_scratch: [1024]u8 = undefined;
    const response = try client.requestHttp1(
        io,
        .{ .ip_v4 = .{ 127, 0, 0, 1 }, .port = port },
        .{
            .method = .GET,
            .path = fixture_path,
            .host = host,
            .headers = &.{.{ .name = "Accept", .value = "text/html" }},
            .ssrf_policy = .{ .allow_loopback = true },
            .enforce_ssrf = true,
            .read_timeout_ms = operation_ms,
            .write_timeout_ms = operation_ms,
            .total_timeout_ms = total_ms,
            .idle_timeout_ms = idle_ms,
            .max_body_bytes = body_cap,
            .keep_alive = false,
        },
        &request_scratch,
        response_scratch,
    );
    try checkContent(&response, .document);
    return response.body;
}

const Kind = enum {
    document,
    stylesheet,

    fn accept(self: Kind) []const u8 {
        return if (self == .document) "text/html" else "text/css";
    }
};

fn checkContent(head: anytype, kind: Kind) !void {
    if (head.status >= 300 and head.status < 400) return error.RedirectNotAllowed;
    if (head.status != 200) return error.UnexpectedStatus;
    const wrong_type: anyerror = if (kind == .document) error.NotHtml else error.NotStylesheet;
    const content_type = head.getHeader("Content-Type") orelse return wrong_type;
    const end = std.mem.indexOfScalar(u8, content_type, ';') orelse content_type.len;
    if (!std.ascii.eqlIgnoreCase(std.mem.trim(u8, content_type[0..end], " \t"), kind.accept())) return wrong_type;
    if (kind == .stylesheet and end != content_type.len) {
        // This slice supports no CSS charset negotiation. Unknown parameters
        // or encodings must not be silently interpreted as UTF-8.
        const parameter = std.mem.trim(u8, content_type[end + 1 ..], " \t");
        const eq = std.mem.indexOfScalar(u8, parameter, '=') orelse return error.UnsupportedStylesheetEncoding;
        const key = std.mem.trim(u8, parameter[0..eq], " \t");
        const value = std.mem.trim(u8, parameter[eq + 1 ..], " \t");
        if (!std.ascii.eqlIgnoreCase(key, "charset") or
            !(std.ascii.eqlIgnoreCase(value, "utf-8") or std.ascii.eqlIgnoreCase(value, "\"utf-8\"")))
            return error.UnsupportedStylesheetEncoding;
    }
    if (head.getHeader("Content-Encoding")) |encoding| {
        if (!std.ascii.eqlIgnoreCase(encoding, "identity")) return error.ContentEncodingNotAllowed;
    }
}

/// Stream the pinned client's decoded HTTP bytes into one caller-owned
/// document buffer. Headers and framing scratch stay separate from the body.
pub fn fetchDocument(io: std.Io, port: u16, body: []u8) ![]const u8 {
    return fetchDocumentAt(io, port, fixture_path, body);
}

pub fn fetchDocumentAt(io: std.Io, port: u16, path: []const u8, body: []u8) ![]const u8 {
    if (!validDocumentPath(path)) return error.InvalidDocumentPath;
    return fetchBounded(io, port, path, .document, body);
}

pub fn fetchStylesheet(io: std.Io, port: u16, href: []const u8, body: []u8) ![]const u8 {
    return fetchStylesheetAt(io, port, fixture_path, href, body);
}

pub fn fetchStylesheetAt(io: std.Io, port: u16, document_path: []const u8, href: []const u8, body: []u8) ![]const u8 {
    if (!validDocumentPath(document_path)) return error.InvalidDocumentPath;
    var path_buffer: [513]u8 = undefined;
    const path = try stylesheetPath(document_path, href, &path_buffer);
    return fetchBounded(io, port, path, .stylesheet, body);
}

fn validDocumentPath(path: []const u8) bool {
    if (path.len == 0 or path.len > 512 or path[0] != '/') return false;
    const end = if (path[path.len - 1] == '/') path.len - 1 else path.len;
    if (end == 0) return true;
    var segments = std.mem.splitScalar(u8, path[1..end], '/');
    while (segments.next()) |segment| {
        if (!validSegment(segment)) return false;
    }
    return true;
}

fn validSegment(segment: []const u8) bool {
    if (segment.len == 0 or std.mem.eql(u8, segment, ".") or std.mem.eql(u8, segment, "..")) return false;
    for (segment) |c| if (!std.ascii.isAlphanumeric(c) and c != '-' and c != '_' and c != '.') return false;
    return true;
}

fn stylesheetPath(document_path: []const u8, href: []const u8, storage: *[513]u8) ![]const u8 {
    if (href.len == 0 or href.len > storage.len - 1) return error.InvalidStylesheetReference;
    const bare = if (href[0] == '/') href[1..] else href;
    if (bare.len == 0 or !std.ascii.endsWithIgnoreCase(bare, ".css")) return error.InvalidStylesheetReference;
    var segments = std.mem.splitScalar(u8, bare, '/');
    while (segments.next()) |segment| if (!validSegment(segment)) return error.InvalidStylesheetReference;
    const dir = if (href[0] == '/') "/" else document_path[0 .. std.mem.lastIndexOfScalar(u8, document_path, '/').? + 1];
    if (bare.len > storage.len - dir.len) return error.InvalidStylesheetReference;
    @memcpy(storage[0..dir.len], dir);
    @memcpy(storage[dir.len..][0..bare.len], bare);
    return storage[0 .. dir.len + bare.len];
}

fn fetchBounded(io: std.Io, port: u16, path: []const u8, kind: Kind, body: []u8) ![]const u8 {
    if (port < 1024) return error.InvalidPort;
    var host_buf: [21]u8 = undefined;
    const host = try std.fmt.bufPrint(&host_buf, "127.0.0.1:{d}", .{port});
    var request_scratch: [8192]u8 = undefined;
    var header_scratch: [wire.header_bytes_max]u8 = undefined;
    var sink: DocumentSink = .{ .writer = .fixed(body), .kind = kind };
    const response = client.requestHttp1(
        io,
        .{ .ip_v4 = .{ 127, 0, 0, 1 }, .port = port },
        .{
            .method = .GET,
            .path = path,
            .host = host,
            .headers = &.{.{ .name = "Accept", .value = kind.accept() }},
            .ssrf_policy = .{ .allow_loopback = true },
            .enforce_ssrf = true,
            .read_timeout_ms = operation_ms,
            .write_timeout_ms = operation_ms,
            .total_timeout_ms = total_ms,
            .idle_timeout_ms = idle_ms,
            .max_body_bytes = body.len,
            .keep_alive = false,
            .response_sink = .{ .ctx = &sink, .selectWriter = DocumentSink.select },
        },
        &request_scratch,
        &header_scratch,
    ) catch |err| switch (err) {
        error.PayloadTooLarge => return if (kind == .document) error.InputLimit else error.StylesheetLimit,
        else => return err,
    };
    const bytes = sink.writer.buffered();
    if (response.streamed_bytes != bytes.len) return error.IncompleteDocument;
    return bytes;
}

const DocumentSink = struct {
    writer: std.Io.Writer,
    kind: Kind,

    fn select(ctx: *anyopaque, head: *const client.ResponseHead) anyerror!*std.Io.Writer {
        const self: *DocumentSink = @ptrCast(@alignCast(ctx));
        try checkContent(head, self.kind);
        return &self.writer;
    }
};
