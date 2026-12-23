const std = @import("std");
const client = @import("client");
const wire = @import("http_wire");
pub const conditional_response = @import("conditional_response.zig");
pub const owned_form_target = @import("owned_form_target.zig");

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
    _ = try checkContent(&response, .document);
    return response.body;
}

const Kind = enum {
    document,
    stylesheet,

    fn accept(self: Kind) []const u8 {
        return if (self == .document) "text/html" else "text/css";
    }
};

fn checkContent(head: anytype, kind: Kind) !bool {
    if (head.status >= 300 and head.status < 400) return error.RedirectNotAllowed;
    if (head.status != 200) return error.UnexpectedStatus;
    const wrong_type: anyerror = if (kind == .document) error.NotHtml else error.NotStylesheet;
    const content_type = head.getHeader("Content-Type") orelse return wrong_type;
    const end = std.mem.indexOfScalar(u8, content_type, ';') orelse content_type.len;
    if (!std.ascii.eqlIgnoreCase(std.mem.trim(u8, content_type[0..end], " \t"), kind.accept())) return wrong_type;
    var explicit_utf8 = false;
    if (kind == .stylesheet and end != content_type.len) {
        // Accept only the proved charset; keep rejecting other MIME parameters
        // and unsupported encodings. A bare CSS media type is not explicit.
        const parameter = std.mem.trim(u8, content_type[end + 1 ..], " \t");
        const eq = std.mem.indexOfScalar(u8, parameter, '=') orelse return error.UnsupportedStylesheetEncoding;
        const key = std.mem.trim(u8, parameter[0..eq], " \t");
        const value = std.mem.trim(u8, parameter[eq + 1 ..], " \t");
        if (!std.ascii.eqlIgnoreCase(key, "charset") or
            !(std.ascii.eqlIgnoreCase(value, "utf-8") or std.ascii.eqlIgnoreCase(value, "\"utf-8\"")))
            return error.UnsupportedStylesheetEncoding;
        // Legacy transport admitted OWS before the equals as harmless.
        // Chromium does not interpret that spelling as a charset, so never
        // treat it as positive UTF-8 authority in the encoded view.
        explicit_utf8 = eq == "charset".len;
    }
    if (head.getHeader("Content-Encoding")) |encoding| {
        if (!std.ascii.eqlIgnoreCase(encoding, "identity")) return error.ContentEncodingNotAllowed;
    }
    return explicit_utf8;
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

pub const DocumentResponse = struct {
    body: []const u8,
    charset_storage: [64]u8 = @splat(0),
    charset_len: usize = 0,
    charset_present: bool = false,
    observe_charset: bool = true,
    refresh_present: bool = false,

    /// This slice borrows the caller-owned, by-value response, never the
    /// client's header scratch. An empty present label remains inspectable.
    pub fn charset(self: *const DocumentResponse) ?[]const u8 {
        if (!self.charset_present) return null;
        return self.charset_storage[0..self.charset_len];
    }
};

/// Only an attested owned form may use this request. The exact target and
/// response digest are independent host pins, never derived from DOM markup
/// or the user-supplied value. Requests still use the original loopback peer.
pub const OwnedFormResultRequest = struct {
    action_path: []const u8,
    field: owned_form_target.Pair,
    required: bool,
    submitter: ?owned_form_target.Pair = null,
    allowed_exact_target: []const u8,
    response_sha256: [32]u8,
};

pub fn fetchOwnedFormResultAt(io: std.Io, port: u16, request: OwnedFormResultRequest, body: []u8) !DocumentResponse {
    const target = try authorizeOwnedFormResult(request);
    var result: DocumentResponse = .{ .body = &.{} };
    result.body = try fetchResponse(io, port, target.slice(), .document, false, body, &result, null);
    try verifyOwnedFormResult(&result, request.response_sha256);
    return result;
}

fn authorizeOwnedFormResult(request: OwnedFormResultRequest) !owned_form_target.Target {
    // Do not grant form actions a different route grammar or access to the
    // reserved foreign stylesheet namespace. Only the serialized query is
    // new here; existing document and stylesheet paths reject it as before.
    if (!validDocumentPath(request.action_path) or
        std.mem.startsWith(u8, request.action_path, foreign_route_prefix))
        return error.InvalidFormAction;
    return owned_form_target.authorize(request.action_path, request.field, request.required, request.submitter, request.allowed_exact_target);
}

fn verifyOwnedFormResult(result: *const DocumentResponse, response_sha256: [32]u8) !void {
    if (result.refresh_present) return error.OwnedFormRefreshNotAllowed;
    if (result.charset()) |charset| {
        if (!std.ascii.eqlIgnoreCase(charset, "utf-8")) return error.UnsupportedOwnedFormCharset;
    }
    if (!std.unicode.utf8ValidateSlice(result.body)) return error.UnsupportedOwnedFormCharset;
    var actual: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(result.body, &actual, .{});
    if (!std.mem.eql(u8, &actual, &response_sha256)) return error.InvalidOwnedFormResultDigest;
}

test "form result preflight accepts only one exact encoded query on a document route" {
    var request: OwnedFormResultRequest = .{
        .action_path = "/docs/results.html",
        .field = .{ .name = "q", .value = "C++ & Zig" },
        .required = true,
        .allowed_exact_target = "/docs/results.html?q=C%2B%2B+%26+Zig",
        .response_sha256 = @splat(0),
    };
    const authorized = try authorizeOwnedFormResult(request);
    try std.testing.expectEqualStrings(request.allowed_exact_target, authorized.slice());
    try std.testing.expect(!validDocumentPath(authorized.slice()));
    request.allowed_exact_target = "/docs/results.html?q=C%2b%2b+%26+Zig";
    try std.testing.expectError(error.UnlistedFormTarget, authorizeOwnedFormResult(request));
    request.field.value = "";
    try std.testing.expectError(error.FormValueMissing, authorizeOwnedFormResult(request));
    request.field.value = "ok";
    for ([_][]const u8{ "//other/results.html", "/docs/../results.html", "/docs/results.html?q=first", "/.captured-foreign-css/protected.css" }) |invalid| {
        request.action_path = invalid;
        try std.testing.expectError(error.InvalidFormAction, authorizeOwnedFormResult(request));
    }
}

test "form result verifies digest and denies Refresh or non-UTF8 independently" {
    const bytes = "<p>Zig</p>";
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(bytes, &digest, .{});
    var result: DocumentResponse = .{ .body = bytes };
    try documentCharset("text/html; charset=UTF-8", &result);
    try verifyOwnedFormResult(&result, digest);
    result.refresh_present = true;
    try std.testing.expectError(error.OwnedFormRefreshNotAllowed, verifyOwnedFormResult(&result, digest));
    result = .{ .body = bytes };
    try documentCharset("text/html; charset=windows-1252", &result);
    try std.testing.expectError(error.UnsupportedOwnedFormCharset, verifyOwnedFormResult(&result, digest));
    result = .{ .body = "\xff" };
    try std.testing.expectError(error.UnsupportedOwnedFormCharset, verifyOwnedFormResult(&result, digest));
    result = .{ .body = "<p>Different</p>" };
    try std.testing.expectError(error.InvalidOwnedFormResultDigest, verifyOwnedFormResult(&result, digest));
}

/// Distinct metadata-aware response contract. None of the legacy HTML or CSS
/// fetches opt in to the additional header semantics.
pub fn fetchDocumentWithMetadataAt(io: std.Io, port: u16, path: []const u8, body: []u8) !DocumentResponse {
    return fetchDocumentObservingAt(io, port, path, body, true);
}

/// Keep the original raw bytes and parser policy, but observe a Refresh
/// header before certifying that a fragmentless first frame stays so.
pub fn fetchDocumentForInitialSnapshotAt(io: std.Io, port: u16, path: []const u8, body: []u8) !DocumentResponse {
    return fetchDocumentObservingAt(io, port, path, body, false);
}

fn fetchDocumentObservingAt(io: std.Io, port: u16, path: []const u8, body: []u8, observe_charset: bool) !DocumentResponse {
    if (!validDocumentPath(path)) return error.InvalidDocumentPath;
    var result: DocumentResponse = .{ .body = &.{}, .observe_charset = observe_charset };
    result.body = try fetchResponse(io, port, path, .document, false, body, &result, null);
    return result;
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
    return fetchCapturedStylesheetObservingAt(io, port, document_path, origin, href, body, null);
}

pub const StylesheetResponse = struct {
    body: []const u8,
    explicit_utf8: bool,
};

/// Same capture routing and raw response bytes; the byte-aware caller alone
/// consumes this checked transport declaration.
pub fn fetchCapturedStylesheetWithEncodingAt(io: std.Io, port: u16, document_path: []const u8, origin: ?CaptureOrigin, href: []const u8, body: []u8) !StylesheetResponse {
    var explicit_utf8 = false;
    const bytes = try fetchCapturedStylesheetObservingAt(io, port, document_path, origin, href, body, &explicit_utf8);
    return .{ .body = bytes, .explicit_utf8 = explicit_utf8 };
}

fn fetchCapturedStylesheetObservingAt(io: std.Io, port: u16, document_path: []const u8, origin: ?CaptureOrigin, href: []const u8, body: []u8, explicit_utf8: ?*bool) ![]const u8 {
    var path_buffer: [513]u8 = undefined;
    const path = try capturedStylesheetPath(document_path, origin, href, &path_buffer);
    if (std.mem.startsWith(u8, path, foreign_route_prefix)) return error.ReservedCaptureStylesheetRoute;
    return fetchResponse(io, port, path, .stylesheet, false, body, null, explicit_utf8);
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

/// Resolve literal dot segments only for the opt-in recovered capture. The
/// CLI must compare this canonical path against its exact capture route list
/// before any request. The normal and foreign capture paths stay unchanged.
pub fn capturedRecoveredStylesheetPath(document_path: []const u8, origin: CaptureOrigin, href: []const u8, storage: *[513]u8) ![]const u8 {
    if (!validDocumentPath(document_path)) return error.InvalidStylesheetReference;
    const route = try replayHref(origin, href);
    if (route.len == 0 or route.len > storage.len - 1 or !std.ascii.endsWithIgnoreCase(route, ".css"))
        return error.InvalidStylesheetReference;
    const absolute = route[0] == '/';
    const dir = if (absolute) "/" else document_path[0 .. std.mem.lastIndexOfScalar(u8, document_path, '/').? + 1];
    @memcpy(storage[0..dir.len], dir);
    var used = dir.len;
    var segments = std.mem.splitScalar(u8, if (absolute) route[1..] else route, '/');
    while (segments.next()) |segment| {
        if (std.mem.eql(u8, segment, ".")) continue;
        if (std.mem.eql(u8, segment, "..")) {
            if (used > 1) used = std.mem.lastIndexOfScalar(u8, storage[0 .. used - 1], '/').? + 1;
            continue;
        }
        if (!validSegment(segment) or segment.len > storage.len - used) return error.InvalidStylesheetReference;
        @memcpy(storage[used..][0..segment.len], segment);
        used += segment.len;
        if (segments.peek() != null) {
            if (used == storage.len) return error.InvalidStylesheetReference;
            storage[used] = '/';
            used += 1;
        }
    }
    return storage[0..used];
}

test "opt-in capture normalizes authored relative CSS without broadening the legacy route" {
    const origin = try CaptureOrigin.parse("https://example.test");
    var path: [513]u8 = undefined;
    try std.testing.expectEqualStrings("/css/common/theme.css", try capturedRecoveredStylesheetPath("/css/suite/test.html", origin, "../common/./theme.css", &path));
    try std.testing.expectEqualStrings("/css/theme.css", try capturedRecoveredStylesheetPath("/css/test.html", origin, "/css/pack/../theme.css", &path));
    try std.testing.expectError(error.InvalidStylesheetReference, capturedStylesheetPath("/css/suite/test.html", origin, "../common/theme.css", &path));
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

pub const MissingImageStatus = enum { not_found, gone };

/// Explicit host-authorized bounded loopback probe. No redirect or
/// automatic fetch of a CSS URL is attempted. Refuse all results except
/// a complete, empty 404 or 410; no body can become an image.
pub fn observeMissingImage(io: std.Io, port: u16, path: []const u8) !MissingImageStatus {
    if (port < 1024 or !validDocumentPath(path) or path.len < 2 or path[path.len - 1] == '/')
        return error.UnprovedBackgroundImageRoute;
    var host_buf: [21]u8 = undefined;
    const host = try std.fmt.bufPrint(&host_buf, "127.0.0.1:{d}", .{port});
    var request_scratch: [1024]u8 = undefined;
    var response_scratch: [wire.header_bytes_max + 1024]u8 = undefined;
    const response = try client.requestHttp1(
        io,
        .{ .ip_v4 = .{ 127, 0, 0, 1 }, .port = port },
        .{
            .method = .GET,
            .path = path,
            .host = host,
            .headers = &.{.{ .name = "Accept", .value = "image/*" }},
            .ssrf_policy = .{ .allow_loopback = true },
            .enforce_ssrf = true,
            .read_timeout_ms = operation_ms,
            .write_timeout_ms = operation_ms,
            .total_timeout_ms = total_ms,
            .idle_timeout_ms = idle_ms,
            .max_body_bytes = 1024,
            .keep_alive = false,
        },
        &request_scratch,
        &response_scratch,
    );
    if (response.body.len != 0) return error.UnprovedBackgroundImageOutcome;
    return switch (response.status) {
        404 => .not_found,
        410 => .gone,
        else => error.UnprovedBackgroundImageOutcome,
    };
}

/// Fetch only one host-enrolled available SVG from the same loopback
/// endpoint. Mime, fixed length and no transfer coding are checked before
/// streaming; the owner still must authenticate the entire returned body.
pub fn observeAvailableSvg(io: std.Io, port: u16, path: []const u8, body: []u8) ![]const u8 {
    return fetchExactResource(io, port, path, body, "image/svg+xml", 8192);
}

pub fn observeAvailableJpeg(io: std.Io, port: u16, path: []const u8, body: []u8) ![]const u8 {
    return fetchExactResource(io, port, path, body, "image/jpeg", 65535);
}

pub const PendingJpegSample = @import("pending_jpeg_wire.zig").Sample;
pub const PendingJpegObserver = @import("pending_jpeg_wire.zig").OnPending;

/// The standalone replay may observe one withheld outcome, but may use
/// response bytes only through the same exact resource MIME/size sink.
/// Absent an existing host body pin, even a positive response is held.
pub fn observeStagedJpeg(io: std.Io, port: u16, path: []const u8, body: ?[]u8, pending: PendingJpegObserver) ![]const u8 {
    if (port < 1024 or !validDocumentPath(path) or path.len < 2 or path[path.len - 1] == '/' or
        std.mem.startsWith(u8, path, foreign_route_prefix) or
        (body != null and (body.?.len == 0 or body.?.len > 65535)))
        return error.UnprovedBackgroundImageRoute;
    var exact: ExactResourceSink = .{ .writer = .fixed(body orelse &.{}), .size = if (body) |bytes| bytes.len else 0, .mime = "image/jpeg" };
    const result = try @import("pending_jpeg_wire.zig").capture(io, port, path, exact.size, .{
        .ctx = &exact,
        .selectWriter = if (body != null) ExactResourceSink.select else refuseUnpinnedResponsive,
    }, pending, .{ .per_operation_ms = operation_ms, .idle_ms = idle_ms, .total_ms = total_ms });
    if (body == null or result.status != 200 or result.streamed_bytes != exact.size or exact.writer.buffered().len != exact.size)
        return error.UnprovedBackgroundImageOutcome;
    return exact.writer.buffered();
}

pub const PendingImageLease = @import("pending_jpeg_wire.zig").Lease;

pub fn responsiveGroupDeadline(io: std.Io) i96 {
    return std.Io.Clock.awake.now(io).nanoseconds + @as(i96, total_ms) * std.time.ns_per_ms;
}

pub fn beginStagedJpeg(io: std.Io, port: u16, path: []const u8, expected_size: usize, group_deadline: i96) !PendingImageLease {
    if (port < 1024 or !validDocumentPath(path) or path.len < 2 or path[path.len - 1] == '/' or
        std.mem.startsWith(u8, path, foreign_route_prefix) or expected_size > 65535)
        return error.UnprovedBackgroundImageRoute;
    return PendingImageLease.begin(io, port, path, expected_size, .{ .per_operation_ms = operation_ms, .idle_ms = idle_ms, .total_ms = total_ms }, group_deadline);
}

// Only a successful bounded request write and readiness are observable
// here. No response read/decode/status is authorized for this unknown PNG.
/// This admission only writes the scoped request. The separate opaque
/// profile samples readiness-set metadata without reading any status/body.
pub fn beginOpaqueInitialImage(io: std.Io, port: u16, path: []const u8, group_deadline: i96) !PendingImageLease {
    if (port < 1024 or !validDocumentPath(path) or path.len < 2 or path[path.len - 1] == '/' or
        std.mem.startsWith(u8, path, foreign_route_prefix))
        return error.UnprovedBackgroundImageRoute;
    return PendingImageLease.begin(io, port, path, 0, .{ .per_operation_ms = operation_ms, .idle_ms = idle_ms, .total_ms = total_ms }, group_deadline);
}

pub fn beginStagedUnknownPng(io: std.Io, port: u16, path: []const u8, group_deadline: i96) !PendingImageLease {
    if (port < 1024 or !validDocumentPath(path) or !std.mem.endsWith(u8, path, ".png") or
        std.mem.startsWith(u8, path, foreign_route_prefix))
        return error.UnprovedBackgroundImageRoute;
    return PendingImageLease.begin(io, port, path, 0, .{ .per_operation_ms = operation_ms, .idle_ms = idle_ms, .total_ms = total_ms }, group_deadline);
}

pub fn finishStagedJpeg(lease: *PendingImageLease, body: ?[]u8) ![]const u8 {
    const size = if (body) |bytes| bytes.len else 0;
    if (lease.limit_bytes != size) return error.UnprovedBackgroundImageOutcome;
    var exact: ExactResourceSink = .{ .writer = .fixed(body orelse &.{}), .size = size, .mime = "image/jpeg" };
    const received = try lease.receive(.{
        .ctx = &exact,
        .selectWriter = if (body != null) ExactResourceSink.select else refuseUnpinnedResponsive,
    });
    if (body == null or received.status != 200 or received.streamed_bytes != size or exact.writer.buffered().len != size)
        return error.UnprovedBackgroundImageOutcome;
    return exact.writer.buffered();
}

fn refuseUnpinnedResponsive(_: *anyopaque, _: *const client.ResponseHead) !*std.Io.Writer {
    return error.UnprovedResponsiveImageResource;
}

pub fn observeAvailablePng(io: std.Io, port: u16, path: []const u8, body: []u8) ![]const u8 {
    return fetchExactResource(io, port, path, body, "image/png", 8192);
}

pub fn observeAvailablePicturePng(io: std.Io, port: u16, path: []const u8, body: []u8) ![]const u8 {
    return fetchExactResource(io, port, path, body, "image/png", 256 * 1024);
}

/// One owned classic-script resource. The host must pre-authorize the
/// literal path and exact size, then check the digest before evaluation.
/// Use the same strict fixed-length sink as the captured image resources.
pub fn fetchOwnedClassicAt(io: std.Io, port: u16, path: []const u8, body: []u8) ![]const u8 {
    if (std.mem.startsWith(u8, path, foreign_route_prefix)) return error.InvalidOwnedScriptRoute;
    return fetchExactResource(io, port, path, body, "text/javascript", 8192) catch |err| switch (err) {
        error.UnprovedBackgroundImageRoute => error.InvalidOwnedScriptRoute,
        error.UnprovedBackgroundImageMediaType => error.InvalidOwnedScriptMediaType,
        error.UnprovedBackgroundImageOutcome => error.InvalidOwnedScriptResponse,
        else => err,
    };
}

fn fetchExactResource(io: std.Io, port: u16, path: []const u8, body: []u8, mime: []const u8, limit: usize) ![]const u8 {
    if (port < 1024 or !validDocumentPath(path) or path.len < 2 or path[path.len - 1] == '/' or body.len == 0 or
        body.len > limit)
        return error.UnprovedBackgroundImageRoute;
    var host_buf: [21]u8 = undefined;
    const host = try std.fmt.bufPrint(&host_buf, "127.0.0.1:{d}", .{port});
    var request_scratch: [1024]u8 = undefined;
    var header_scratch: [wire.header_bytes_max]u8 = undefined;
    var sink: ExactResourceSink = .{ .writer = .fixed(body), .size = body.len, .mime = mime };
    const response = try client.requestHttp1(
        io,
        .{ .ip_v4 = .{ 127, 0, 0, 1 }, .port = port },
        .{
            .method = .GET,
            .path = path,
            .host = host,
            .headers = &.{.{ .name = "Accept", .value = mime }},
            .ssrf_policy = .{ .allow_loopback = true },
            .enforce_ssrf = true,
            .read_timeout_ms = operation_ms,
            .write_timeout_ms = operation_ms,
            .total_timeout_ms = total_ms,
            .idle_timeout_ms = idle_ms,
            .max_body_bytes = body.len,
            .keep_alive = false,
            .response_sink = .{ .ctx = &sink, .selectWriter = ExactResourceSink.select },
        },
        &request_scratch,
        &header_scratch,
    );
    if (response.status != 200 or response.streamed_bytes != body.len or sink.writer.buffered().len != body.len)
        return error.UnprovedBackgroundImageOutcome;
    return sink.writer.buffered();
}

const ExactResourceSink = struct {
    writer: std.Io.Writer,
    size: usize,
    mime: []const u8,

    fn select(ctx: *anyopaque, head: *const client.ResponseHead) anyerror!*std.Io.Writer {
        const self: *ExactResourceSink = @ptrCast(@alignCast(ctx));
        if (head.status != 200 or head.parsed.content_length != self.size) return error.UnprovedBackgroundImageOutcome;
        var content_type = false;
        var content_length = false;
        for (head.parsed.headers[0..head.parsed.header_count]) |header| {
            if (std.ascii.eqlIgnoreCase(header.name, "Content-Type")) {
                if (content_type or !std.ascii.eqlIgnoreCase(std.mem.trim(u8, header.value, " \t"), self.mime))
                    return error.UnprovedBackgroundImageMediaType;
                content_type = true;
            } else if (std.ascii.eqlIgnoreCase(header.name, "Content-Length")) {
                if (content_length) return error.UnprovedBackgroundImageOutcome;
                content_length = true;
            } else if (std.ascii.eqlIgnoreCase(header.name, "Content-Encoding") or
                std.ascii.eqlIgnoreCase(header.name, "Transfer-Encoding") or std.ascii.eqlIgnoreCase(header.name, "Content-Range"))
                return error.UnprovedBackgroundImageOutcome;
        }
        if (!content_type) return error.UnprovedBackgroundImageMediaType;
        if (!content_length) return error.UnprovedBackgroundImageOutcome;
        return &self.writer;
    }
};

pub const ConditionalKind = enum { stylesheet };
pub const ConditionalDelivery = struct {
    result: conditional_response.Result,
    body: []const u8,
};

/// Opt-in transport for literal loopback journeys. The original 200-only
/// endpoints, pinned capture paths, redirect rules and budgets stay intact.
pub noinline fn fetchConditionalLocal(io: std.Io, port: u16, path: []const u8, kind: ConditionalKind, prior: ?conditional_response.Prior, body: []u8) !ConditionalDelivery {
    if (port < 1024) return error.InvalidPort;
    if (!validDocumentPath(path) or std.mem.startsWith(u8, path, foreign_route_prefix))
        return error.InvalidDocumentPath;
    const media: []const u8 = switch (kind) {
        .stylesheet => "text/css",
    };
    var host_buf: [21]u8 = undefined;
    const host = try std.fmt.bufPrint(&host_buf, "127.0.0.1:{d}", .{port});
    var request_scratch: [8192]u8 = undefined;
    var header_scratch: [wire.header_bytes_max]u8 = undefined;
    var sink = ConditionalSink{ .writer = .fixed(body), .media = media, .prior = prior };
    const tags = if (sink.prior) |*candidate| candidate.validator.value() else "";
    const response = client.requestHttp1(io, .{ .ip_v4 = .{ 127, 0, 0, 1 }, .port = port }, .{
        .method = .GET,
        .path = path,
        .host = host,
        .headers = if (prior == null) &.{.{ .name = "Accept", .value = media }} else &.{ .{ .name = "Accept", .value = media }, .{ .name = "If-None-Match", .value = tags } },
        .ssrf_policy = .{ .allow_loopback = true },
        .enforce_ssrf = true,
        .read_timeout_ms = operation_ms,
        .write_timeout_ms = operation_ms,
        .total_timeout_ms = total_ms,
        .idle_timeout_ms = idle_ms,
        .max_body_bytes = body.len,
        .keep_alive = false,
        .response_sink = .{ .ctx = &sink, .selectWriter = ConditionalSink.select },
    }, &request_scratch, &header_scratch) catch |err| switch (err) {
        error.PayloadTooLarge => return error.StylesheetLimit,
        else => return err,
    };
    const bytes = sink.writer.buffered();
    const result = sink.result orelse return error.IncompleteDocument;
    if (response.streamed_bytes != bytes.len or ((result == .not_modified) and bytes.len != 0))
        return error.IncompleteDocument;
    return .{ .body = bytes, .result = result };
}

const ConditionalSink = struct {
    writer: std.Io.Writer,
    media: []const u8,
    prior: ?conditional_response.Prior,
    result: ?conditional_response.Result = null,
    fn select(raw: *anyopaque, head: *const client.ResponseHead) anyerror!*std.Io.Writer {
        const self: *ConditionalSink = @ptrCast(@alignCast(raw));
        if (head.status >= 300 and head.status < 400 and head.status != 304) return error.RedirectNotAllowed;
        self.result = try conditional_response.classify(head.status, head.parsed.headers[0..head.parsed.header_count], head.initial_body.len, head.parsed.content_length, self.media, self.prior);
        return &self.writer;
    }
};

fn fetchBounded(io: std.Io, port: u16, path: []const u8, kind: Kind, capture_public_cors: bool, body: []u8) ![]const u8 {
    return fetchResponse(io, port, path, kind, capture_public_cors, body, null, null);
}

fn fetchResponse(io: std.Io, port: u16, path: []const u8, kind: Kind, capture_public_cors: bool, body: []u8, document_meta: ?*DocumentResponse, stylesheet_explicit_utf8: ?*bool) ![]const u8 {
    if (port < 1024) return error.InvalidPort;
    var host_buf: [21]u8 = undefined;
    const host = try std.fmt.bufPrint(&host_buf, "127.0.0.1:{d}", .{port});
    var request_scratch: [8192]u8 = undefined;
    var header_scratch: [wire.header_bytes_max]u8 = undefined;
    var sink: DocumentSink = .{ .writer = .fixed(body), .kind = kind, .capture_public_cors = capture_public_cors, .document_meta = document_meta, .stylesheet_explicit_utf8 = stylesheet_explicit_utf8 };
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
    document_meta: ?*DocumentResponse,
    stylesheet_explicit_utf8: ?*bool,

    fn select(ctx: *anyopaque, head: *const client.ResponseHead) anyerror!*std.Io.Writer {
        const self: *DocumentSink = @ptrCast(@alignCast(ctx));
        const explicit_utf8 = try checkContent(head, self.kind);
        if (self.stylesheet_explicit_utf8) |out| {
            // A trusted encoding cannot be inferred from an ambiguous header.
            var media_count: usize = 0;
            for (head.parsed.headers[0..head.parsed.header_count]) |header| {
                if (std.ascii.eqlIgnoreCase(header.name, "Content-Type")) media_count += 1;
            }
            if (media_count != 1) return error.NotStylesheet;
            out.* = explicit_utf8;
        }
        if (self.document_meta) |meta| meta.refresh_present = head.getHeader("Refresh") != null;
        if (self.document_meta) |meta| if (meta.observe_charset) {
            var content_type: ?[]const u8 = null;
            var encoding_seen = false;
            for (head.parsed.headers[0..head.parsed.header_count]) |header| {
                if (std.ascii.eqlIgnoreCase(header.name, "Content-Type")) {
                    if (content_type != null) return error.AmbiguousDocumentMediaType;
                    content_type = header.value;
                }
                if (std.ascii.eqlIgnoreCase(header.name, "Content-Encoding")) {
                    if (encoding_seen) return error.ContentEncodingNotAllowed;
                    encoding_seen = true;
                }
            }
            try documentCharset(content_type orelse return error.NotHtml, meta);
        };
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

fn isMimeToken(c: u8) bool {
    return std.ascii.isAlphanumeric(c) or switch (c) {
        '!', '#', '$', '%', '&', '\'', '*', '+', '-', '.', '^', '_', '`', '|', '~' => true,
        else => false,
    };
}

fn skipMimeWhitespace(header: []const u8, i: *usize) void {
    while (i.* < header.len and (header[i.*] == ' ' or header[i.*] == '\t')) i.* += 1;
}

fn documentCharset(header: []const u8, out: *DocumentResponse) !void {
    // The shared response gate has already verified text/html. This strict,
    // bounded param parser applies only to the opt-in byte-aware profile.
    var i = std.mem.indexOfScalar(u8, header, ';') orelse return;
    while (i < header.len) {
        if (header[i] != ';') return error.InvalidDocumentMediaType;
        i += 1;
        skipMimeWhitespace(header, &i);
        const start = i;
        while (i < header.len and isMimeToken(header[i])) i += 1;
        if (start == i) return error.InvalidDocumentMediaType;
        const charset = std.ascii.eqlIgnoreCase(header[start..i], "charset");
        skipMimeWhitespace(header, &i);
        if (i == header.len or header[i] != '=') return error.InvalidDocumentMediaType;
        i += 1;
        skipMimeWhitespace(header, &i);
        if (i == header.len) return error.InvalidDocumentMediaType;
        if (charset and out.charset_present) return error.AmbiguousDocumentCharset;
        if (header[i] == '"') {
            i += 1;
            while (i < header.len and header[i] != '"') : (i += 1) {
                if (header[i] == '\\') {
                    i += 1;
                    if (i == header.len) return error.InvalidDocumentMediaType;
                }
                const c = header[i];
                if ((c < 0x20 and c != '\t') or c == 0x7f) return error.InvalidDocumentMediaType;
                if (charset) {
                    if (out.charset_len == out.charset_storage.len) return error.DocumentCharsetTooLong;
                    out.charset_storage[out.charset_len] = c;
                    out.charset_len += 1;
                }
            }
            if (i == header.len) return error.InvalidDocumentMediaType;
            i += 1;
        } else {
            const value = i;
            while (i < header.len and isMimeToken(header[i])) i += 1;
            if (i == value) return error.InvalidDocumentMediaType;
            if (charset) {
                const n = i - value;
                if (n > out.charset_storage.len) return error.DocumentCharsetTooLong;
                @memcpy(out.charset_storage[0..n], header[value..i]);
                out.charset_len = n;
            }
        }
        if (charset) out.charset_present = true;
        skipMimeWhitespace(header, &i);
    }
}

test "HTML document charset retains owned bytes and ignores other quoted parameters" {
    var response: DocumentResponse = .{ .body = &.{} };
    try documentCharset("text/html; other=\"keep; charset=ascii\"; CharSet = \"windows-1252\" ", &response);
    try std.testing.expectEqualStrings("windows-1252", response.charset().?);
    var empty: DocumentResponse = .{ .body = &.{} };
    try documentCharset("text/html", &empty);
    try std.testing.expect(empty.charset() == null);
    var duplicate: DocumentResponse = .{ .body = &.{} };
    try std.testing.expectError(error.AmbiguousDocumentCharset, documentCharset("text/html; charset=utf-8; CHARSET=windows-1252", &duplicate));
    var bad: DocumentResponse = .{ .body = &.{} };
    try std.testing.expectError(error.InvalidDocumentMediaType, documentCharset("text/html; charset=\"unfinished", &bad));
}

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

test "linked CSS MIME gate conveys only Chromium-recognized UTF-8 authority" {
    const Head = struct {
        status: u16 = 200,
        mime: []const u8,
        coding: ?[]const u8 = null,

        fn getHeader(self: *const @This(), name: []const u8) ?[]const u8 {
            if (std.mem.eql(u8, name, "Content-Type")) return self.mime;
            if (std.mem.eql(u8, name, "Content-Encoding")) return self.coding;
            return null;
        }
    };
    try std.testing.expect(!try checkContent(&Head{ .mime = "text/css" }, .stylesheet));
    try std.testing.expect(try checkContent(&Head{ .mime = "text/css; charset=UTF-8" }, .stylesheet));
    try std.testing.expect(try checkContent(&Head{ .mime = "text/css; ChArSeT= \"uTf-8\" " }, .stylesheet));
    try std.testing.expect(!try checkContent(&Head{ .mime = "text/css; charset = UTF-8" }, .stylesheet));
    try std.testing.expectError(error.UnsupportedStylesheetEncoding, checkContent(&Head{ .mime = "text/css; charset=windows-1252" }, .stylesheet));
    try std.testing.expectError(error.UnsupportedStylesheetEncoding, checkContent(&Head{ .mime = "text/css; charset=utf-8; charset=utf-8" }, .stylesheet));
    try std.testing.expectError(error.ContentEncodingNotAllowed, checkContent(&Head{ .mime = "text/css; charset=utf-8", .coding = "gzip" }, .stylesheet));
}
