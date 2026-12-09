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
    return fetchBounded(io, port, path, .document, false, body);
}

pub fn fetchStylesheet(io: std.Io, port: u16, href: []const u8, body: []u8) ![]const u8 {
    return fetchStylesheetAt(io, port, fixture_path, href, body);
}

pub fn fetchStylesheetAt(io: std.Io, port: u16, document_path: []const u8, href: []const u8, body: []u8) ![]const u8 {
    return fetchCapturedStylesheetAt(io, port, document_path, null, href, body);
}

/// The public capture origin is resource identity only, not a destination.
/// A successful resolution can only select a path on the fixed loopback
/// replay listener; href authorities never reach the socket or Host header.
pub fn fetchCapturedStylesheetAt(io: std.Io, port: u16, document_path: []const u8, origin: ?CaptureOrigin, href: []const u8, body: []u8) ![]const u8 {
    var path_buffer: [513]u8 = undefined;
    const path = try capturedStylesheetPath(document_path, origin, href, &path_buffer);
    if (std.mem.startsWith(u8, path, foreign_route_prefix)) return error.ReservedCaptureStylesheetRoute;
    return fetchBounded(io, port, path, .stylesheet, false, body);
}

pub fn capturedStylesheetPath(document_path: []const u8, origin: ?CaptureOrigin, href: []const u8, storage: *[513]u8) ![]const u8 {
    if (!validDocumentPath(document_path)) return error.InvalidDocumentPath;
    return stylesheetPath(document_path, try replayHref(origin, href), storage);
}

pub fn validateCaptureStylesheetRoute(path: []const u8) !void {
    if (path.len == 0 or path[0] != '/') return error.InvalidCaptureStylesheetRoute;
    var buffer: [513]u8 = undefined;
    const canonical = stylesheetPath("/", path, &buffer) catch return error.InvalidCaptureStylesheetRoute;
    if (!std.mem.eql(u8, canonical, path)) return error.InvalidCaptureStylesheetRoute;
}

/// Closed HTTPS/DNS subset of the URL-origin tuple. Do not equate encoded,
/// IP-literal, unusual numeric, credential-bearing, or malformed authorities.
pub const CaptureOrigin = struct {
    host: []const u8,
    port: u16,

    pub fn parse(raw: []const u8) !CaptureOrigin {
        if (!startsHttps(raw)) return error.InvalidCaptureOrigin;
        return parseAuthority(raw[8..]) orelse error.InvalidCaptureOrigin;
    }

    fn parseAuthority(raw: []const u8) ?CaptureOrigin {
        if (raw.len == 0 or raw.len > 260) return null;
        const port_separator = std.mem.indexOfScalar(u8, raw, ':');
        const host = if (port_separator) |colon| raw[0..colon] else raw;
        const port = if (port_separator) |colon| checkedPort(raw[colon + 1 ..]) orelse return null else 443;
        if (host.len == 0 or host.len > 253) return null;
        var labels = std.mem.splitScalar(u8, host, '.');
        var tail: []const u8 = "";
        while (labels.next()) |label| {
            if (label.len == 0 or label.len > 63 or label[0] == '-' or label[label.len - 1] == '-') return null;
            for (label) |ch| if (!std.ascii.isAlphanumeric(ch) and ch != '-') return null;
            tail = label;
        }
        // Require a conventional DNS suffix, not e.g. 127.0.0.1 or 0x7f.1.
        if (!std.ascii.isAlphabetic(tail[0])) return null;
        return .{ .host = host, .port = port };
    }

    fn checkedPort(raw: []const u8) ?u16 {
        if (raw.len == 0 or raw.len > 5) return null;
        for (raw) |ch| if (!std.ascii.isDigit(ch)) return null;
        return std.fmt.parseInt(u16, raw, 10) catch null;
    }

    fn startsHttps(raw: []const u8) bool {
        return raw.len >= 8 and std.ascii.eqlIgnoreCase(raw[0..8], "https://");
    }
};

fn replayHref(origin: ?CaptureOrigin, href: []const u8) ![]const u8 {
    const expected = origin orelse return href;
    if (href.len > 780) return error.InvalidStylesheetReference;
    // A fragment is not sent on HTTP. Queries and percent-encoding still
    // fail the replay path allowlist rather than aliasing another resource.
    const bare = href[0 .. std.mem.indexOfScalar(u8, href, '#') orelse href.len];
    const authority_start: usize = if (CaptureOrigin.startsHttps(bare)) 8 else if (std.mem.startsWith(u8, bare, "//")) 2 else return bare;
    const tail = bare[authority_start..];
    const slash = std.mem.indexOfScalar(u8, tail, '/') orelse return error.InvalidStylesheetReference;
    const actual = CaptureOrigin.parseAuthority(tail[0..slash]) orelse return error.InvalidStylesheetReference;
    if (actual.port != expected.port or !std.ascii.eqlIgnoreCase(actual.host, expected.host))
        return error.StylesheetOriginMismatch;
    return tail[slash..];
}

// Foreign identities are resolved against an explicit record, never used as
// a request target. A private route namespace prevents confused reuse by the
// ordinary same-origin stylesheet loader.
const foreign_route_prefix = "/.captured-foreign-css/";
pub const ForeignStylesheet = struct {
    origin: CaptureOrigin,
    path: []const u8,
    sha256: [32]u8,

    pub fn parse(url: []const u8, digest: []const u8) !ForeignStylesheet {
        if (!CaptureOrigin.startsHttps(url)) return error.InvalidCaptureStylesheetIdentity;
        const resource = try identity(url);
        if (std.mem.indexOfScalar(u8, url, '#') != null) return error.InvalidCaptureStylesheetIdentity;
        var value: [32]u8 = undefined;
        if (digest.len != 64) return error.InvalidCaptureStylesheetIdentity;
        _ = std.fmt.hexToBytes(&value, digest) catch return error.InvalidCaptureStylesheetIdentity;
        return .{ .origin = resource.origin, .path = resource.path, .sha256 = value };
    }

    pub fn hasOrigin(self: ForeignStylesheet, other: CaptureOrigin) bool {
        return self.origin.port == other.port and std.ascii.eqlIgnoreCase(self.origin.host, other.host);
    }

    pub fn aliases(self: ForeignStylesheet, other: ForeignStylesheet) bool {
        return (self.hasOrigin(other.origin) and std.mem.eql(u8, self.path, other.path)) or std.mem.eql(u8, &self.sha256, &other.sha256);
    }

    pub fn matches(self: ForeignStylesheet, href: []const u8) !bool {
        const resource = try identity(href);
        return self.hasOrigin(resource.origin) and std.mem.eql(u8, self.path, resource.path);
    }

    fn identity(raw: []const u8) !struct { origin: CaptureOrigin, path: []const u8 } {
        if (raw.len > 780) return error.InvalidCaptureStylesheetIdentity;
        const no_fragment = raw[0 .. std.mem.indexOfScalar(u8, raw, '#') orelse raw.len];
        const start: usize = if (CaptureOrigin.startsHttps(no_fragment)) 8 else if (std.mem.startsWith(u8, no_fragment, "//")) 2 else return error.InvalidCaptureStylesheetIdentity;
        const rest = no_fragment[start..];
        const slash = std.mem.indexOfScalar(u8, rest, '/') orelse return error.InvalidCaptureStylesheetIdentity;
        const origin = CaptureOrigin.parseAuthority(rest[0..slash]) orelse return error.InvalidCaptureStylesheetIdentity;
        const path = rest[slash..];
        validateCaptureStylesheetRoute(path) catch return error.InvalidCaptureStylesheetIdentity;
        if (std.mem.startsWith(u8, path, foreign_route_prefix)) return error.InvalidCaptureStylesheetIdentity;
        return .{ .origin = origin, .path = path };
    }

    pub fn fetch(self: ForeignStylesheet, io: std.Io, port: u16, body: []u8) ![]const u8 {
        const hex = std.fmt.bytesToHex(self.sha256, .lower);
        var route_buffer: [foreign_route_prefix.len + 64 + ".css".len]u8 = undefined;
        const route = try std.fmt.bufPrint(&route_buffer, foreign_route_prefix ++ "{s}.css", .{&hex});
        // This bounded tranche captures only proven wildcard CORS with
        // anonymous, credential-free requests. Specific-origin and opaque
        // no-CORS responses are not evidence for this operation.
        const received = try fetchBounded(io, port, route, .stylesheet, true, body);
        var digest: [32]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(received, &digest, .{});
        if (!std.mem.eql(u8, &digest, &self.sha256)) return error.CapturedStylesheetIdentityMismatch;
        return received;
    }
};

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

fn fetchBounded(io: std.Io, port: u16, path: []const u8, kind: Kind, capture_public_cors: bool, body: []u8) ![]const u8 {
    if (port < 1024) return error.InvalidPort;
    var host_buf: [21]u8 = undefined;
    const host = try std.fmt.bufPrint(&host_buf, "127.0.0.1:{d}", .{port});
    var request_scratch: [8192]u8 = undefined;
    var header_scratch: [wire.header_bytes_max]u8 = undefined;
    var sink: DocumentSink = .{ .writer = .fixed(body), .kind = kind, .capture_public_cors = capture_public_cors };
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
    capture_public_cors: bool,

    fn select(ctx: *anyopaque, head: *const client.ResponseHead) anyerror!*std.Io.Writer {
        const self: *DocumentSink = @ptrCast(@alignCast(ctx));
        try checkContent(head, self.kind);
        if (self.capture_public_cors) {
            var proven = false;
            var mime_seen = false;
            for (head.parsed.headers[0..head.parsed.header_count]) |h| {
                if (std.ascii.eqlIgnoreCase(h.name, "Content-Type")) {
                    if (mime_seen) return error.NotStylesheet;
                    mime_seen = true;
                    continue;
                }
                if (!std.ascii.eqlIgnoreCase(h.name, "Access-Control-Allow-Origin")) continue;
                if (proven or !std.mem.eql(u8, std.mem.trim(u8, h.value, " \t"), "*")) return error.CapturedStylesheetCorsUnproven;
                proven = true;
            }
            if (!proven) return error.CapturedStylesheetCorsUnproven;
        }
        return &self.writer;
    }
};

test "stylesheet capture origin selects only paths on the loopback replay listener" {
    const captured = try CaptureOrigin.parse("https://example.test");
    var storage: [513]u8 = undefined;
    for ([_][]const u8{
        "https://example.test/media/a.css",
        "HTTPS://EXAMPLE.TEST:443/media/a.css",
        "//example.test/media/a.css#paint",
        "/media/a.css#paint",
        "../media/a.css", // separately refused by the unchanged path allowlist
    }, 0..) |href, i| {
        const replay = try replayHref(captured, href);
        if (i == 4) {
            try std.testing.expectError(error.InvalidStylesheetReference, stylesheetPath("/en-US/", replay, &storage));
        } else {
            try std.testing.expectEqualStrings("/media/a.css", try stylesheetPath("/en-US/", replay, &storage));
        }
    }
    for ([_][]const u8{
        "https://example.test.evil/media/a.css",
        "https://other.test/media/a.css",
        "https://example.test:444/media/a.css",
    }) |href| try std.testing.expectError(error.StylesheetOriginMismatch, replayHref(captured, href));
    for ([_][]const u8{
        "https://other.test@example.test/media/a.css",
        "https://example%2etest/media/a.css",
        "https://example.test",
    }) |href| try std.testing.expectError(error.InvalidStylesheetReference, replayHref(captured, href));
    for ([_][]const u8{
        "https://example.test/media/a.css?variant=1",
        "http://example.test/media/a.css",
        "https://example.test/%2e%2e/media/a.css",
        "https://example.test//media/a.css",
        "https://example.test/media\\a.css",
    }) |href| try std.testing.expectError(error.InvalidStylesheetReference, stylesheetPath("/en-US/", try replayHref(captured, href), &storage));
    try std.testing.expectError(error.InvalidStylesheetReference, stylesheetPath("/en-US/", try replayHref(null, "https://example.test/media/a.css"), &storage));
    try std.testing.expectError(error.InvalidCaptureOrigin, CaptureOrigin.parse("https://example.test/path"));
    try std.testing.expectError(error.InvalidCaptureOrigin, CaptureOrigin.parse("https://127.0.0.1"));
}
