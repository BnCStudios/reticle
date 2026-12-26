const std = @import("std");
const assert = std.debug.assert;
const url_mod = @import("url.zig");
const client = @import("client.zig");

pub const max_form_encoded_bytes: usize = 64 * 1024;
pub const max_subresource_bytes_default: usize = 256 * 1024;

pub const FormError = error{
    FormTooLarge,
    BufferTooSmall,
    UnsupportedFormMethod,
};

pub const FormField = struct {
    name: []const u8,
    value: []const u8,
};

pub const FormMethod = enum {
    GET,
    POST,
};

/// Serializes `fields` as `application/x-www-form-urlencoded` per WHATWG URL §5.2:
/// - Space (`0x20`) -> `+`
/// - `A-Z`, `a-z`, `0-9`, `*`, `-`, `.`, `_` -> literal
/// - All other bytes -> uppercase `%XX`
pub fn encodeFormUrlEncoded(fields: []const FormField, out: []u8) FormError![]const u8 {
    var pos: usize = 0;
    for (fields, 0..) |field, idx| {
        if (idx > 0) {
            if (pos + 1 > out.len) return error.BufferTooSmall;
            out[pos] = '&';
            pos += 1;
        }
        pos = try writeFormComponent(field.name, out, pos);
        if (pos + 1 > out.len) return error.BufferTooSmall;
        out[pos] = '=';
        pos += 1;
        pos = try writeFormComponent(field.value, out, pos);
    }
    return out[0..pos];
}

pub fn encodeFormUrlEncodedAlloc(
    allocator: std.mem.Allocator,
    fields: []const FormField,
    max_bytes: usize,
) ![]u8 {
    const cap = @min(max_bytes, max_form_encoded_bytes);
    var total: usize = 0;
    for (fields, 0..) |field, idx| {
        if (idx > 0) total += 1;
        total += encodedComponentLen(field.name) + 1 + encodedComponentLen(field.value);
        if (total > cap) return error.FormTooLarge;
    }
    const buf = try allocator.alloc(u8, total);
    errdefer allocator.free(buf);
    const slice = try encodeFormUrlEncoded(fields, buf);
    assert(slice.len == total);
    return buf;
}

fn encodedComponentLen(s: []const u8) usize {
    var n: usize = 0;
    for (s) |ch| {
        if (isFormLiteral(ch) or ch == ' ') {
            n += 1;
        } else {
            n += 3;
        }
    }
    return n;
}

fn writeFormComponent(s: []const u8, out: []u8, start: usize) FormError!usize {
    var pos = start;
    for (s) |ch| {
        if (ch == ' ') {
            if (pos + 1 > out.len) return error.BufferTooSmall;
            out[pos] = '+';
            pos += 1;
        } else if (isFormLiteral(ch)) {
            if (pos + 1 > out.len) return error.BufferTooSmall;
            out[pos] = ch;
            pos += 1;
        } else {
            if (pos + 3 > out.len) return error.BufferTooSmall;
            out[pos] = '%';
            out[pos + 1] = "0123456789ABCDEF"[@as(usize, ch >> 4)];
            out[pos + 2] = "0123456789ABCDEF"[@as(usize, ch & 0x0f)];
            pos += 3;
        }
    }
    return pos;
}

fn isFormLiteral(ch: u8) bool {
    return std.ascii.isAlphanumeric(ch) or ch == '*' or ch == '-' or ch == '.' or ch == '_';
}

/// Builds the resolved target URL for a `<form method="get">` submission.
pub fn buildFormGetUrl(
    doc_url: *const url_mod.Url,
    base_href: ?[]const u8,
    action: []const u8,
    fields: []const FormField,
    out: []u8,
) ![]const u8 {
    var resolved = try url_mod.Url.resolveWithBaseHref(doc_url, base_href, action);
    var encoded_buf: [url_mod.max_query_bytes]u8 = undefined;
    const encoded = encodeFormUrlEncoded(fields, &encoded_buf) catch return error.FormTooLarge;

    if (encoded.len > url_mod.max_query_bytes) return error.FormTooLarge;
    @memcpy(resolved.query_buf[0..encoded.len], encoded);
    resolved.query_len = encoded.len;
    resolved.has_query = encoded.len > 0;
    resolved.has_fragment = false;
    resolved.fragment_len = 0;

    return try resolved.formatHref(out);
}

/// Submits an HTML `<form>` via GET or POST, resolving `action` against `doc_url` and `<base href>`,
/// enforcing `http`/`https` schemes, `Referer` policy (origin-only cross-origin, stripped on
/// HTTPS -> HTTP downgrade), and `opts.policy` SSRF gates.
pub fn submitForm(
    allocator: std.mem.Allocator,
    io: std.Io,
    doc_url_raw: []const u8,
    base_href: ?[]const u8,
    action: []const u8,
    method: FormMethod,
    fields: []const FormField,
    opts: client.RequestOptions,
) !client.Response {
    const doc_url = try url_mod.Url.parse(doc_url_raw);
    const target_url = try url_mod.Url.resolveWithBaseHref(&doc_url, base_href, action);

    var ref_buf: [url_mod.max_url_bytes]u8 = undefined;
    const computed_ref = try url_mod.computeReferer(&doc_url, &target_url, &ref_buf);

    var req_opts = opts;
    req_opts.referer = computed_ref;

    var url_buf: [url_mod.max_url_bytes]u8 = undefined;
    switch (method) {
        .GET => {
            const get_url = try buildFormGetUrl(&doc_url, base_href, action, fields, &url_buf);
            req_opts.method = .GET;
            req_opts.body = "";
            req_opts.content_type = null;
            return client.fetch(allocator, io, get_url, req_opts);
        },
        .POST => {
            const post_url = try target_url.formatHref(&url_buf);
            const encoded = try encodeFormUrlEncodedAlloc(allocator, fields, max_form_encoded_bytes);
            defer allocator.free(encoded);
            req_opts.method = .POST;
            req_opts.body = encoded;
            req_opts.content_type = "application/x-www-form-urlencoded";
            return client.fetch(allocator, io, post_url, req_opts);
        },
    }
}

pub const SubresourceOptions = struct {
    request: client.RequestOptions = .{},
    max_subresource_bytes: usize = max_subresource_bytes_default,
};

/// Fetches a page subresource (stylesheet, image, script) relative to `doc_url_raw` and optional
/// `<base href="...">`, enforcing:
/// - `http`/`https` scheme validation (fail-closed on `javascript:`/`file:`/`data:`)
/// - `Referer` policy (same-origin full URL without fragment, cross-origin origin-only, stripped on HTTPS -> HTTP downgrade)
/// - Bounded response size (`@min(request.max_response_bytes, max_subresource_bytes)`)
/// - Existing `Policy` SSRF gates and optional `HttpCache` / `CookieJar`.
pub fn fetchSubresource(
    allocator: std.mem.Allocator,
    io: std.Io,
    doc_url_raw: []const u8,
    base_href: ?[]const u8,
    subresource_ref: []const u8,
    opts: SubresourceOptions,
) !client.Response {
    assert(opts.max_subresource_bytes > 0);
    const doc_url = try url_mod.Url.parse(doc_url_raw);
    const target_url = try url_mod.Url.resolveWithBaseHref(&doc_url, base_href, subresource_ref);

    var target_buf: [url_mod.max_url_bytes]u8 = undefined;
    const target_href = try target_url.formatHref(&target_buf);

    var ref_buf: [url_mod.max_url_bytes]u8 = undefined;
    const computed_ref = try url_mod.computeReferer(&doc_url, &target_url, &ref_buf);

    var req_opts = opts.request;
    req_opts.method = .GET;
    req_opts.body = "";
    req_opts.content_type = null;
    req_opts.referer = computed_ref;
    req_opts.max_response_bytes = @min(req_opts.max_response_bytes, opts.max_subresource_bytes);

    return client.fetch(allocator, io, target_href, req_opts);
}

// --- Loopback integration tests for form submission & subresource fetch ---

const FormTestServer = struct {
    server: std.Io.net.Server,
    io: std.Io,
    port: u16,
    max_requests: usize,
    stop: std.atomic.Value(bool) = std.atomic.Value(bool).init(false),
    thread: ?std.Thread = null,

    fn start(io: std.Io, max_requests: usize) !FormTestServer {
        const bind_addr: std.Io.net.IpAddress = .{ .ip4 = std.Io.net.Ip4Address.loopback(0) };
        const srv = try bind_addr.listen(io, .{ .reuse_address = true });
        return .{
            .server = srv,
            .io = io,
            .port = srv.socket.address.getPort(),
            .max_requests = max_requests,
        };
    }

    fn spawn(self: *FormTestServer) !void {
        self.thread = try std.Thread.spawn(.{}, run, .{self});
    }

    fn finish(self: *FormTestServer) void {
        self.stop.store(true, .release);
        const wake_addr: std.Io.net.IpAddress = .{ .ip4 = std.Io.net.Ip4Address.loopback(self.port) };
        if (wake_addr.connect(self.io, .{ .mode = .stream })) |s| {
            var stream = s;
            stream.close(self.io);
        } else |_| {}
        if (self.thread) |t| {
            t.join();
            self.thread = null;
        }
        self.server.deinit(self.io);
    }

    fn readChunk(r: *std.Io.Reader, dst: []u8) !usize {
        if (r.bufferedLen() == 0) {
            r.fillMore() catch |err| switch (err) {
                error.EndOfStream => return 0,
                else => return err,
            };
        }
        const avail = r.buffered();
        const n = @min(avail.len, dst.len);
        @memcpy(dst[0..n], avail[0..n]);
        r.toss(n);
        return n;
    }

    fn run(self: *FormTestServer) void {
        var served: usize = 0;
        while (served < self.max_requests and !self.stop.load(.acquire)) : (served += 1) {
            var stream = self.server.accept(self.io) catch return;
            defer stream.close(self.io);
            if (self.stop.load(.acquire)) return;

            var rbuf: [4096]u8 = undefined;
            var wbuf: [4096]u8 = undefined;
            var reader = stream.reader(self.io, &rbuf);
            var writer = stream.writer(self.io, &wbuf);

            var req_bytes: [4096]u8 = undefined;
            var req_len: usize = 0;
            var hdr_end: ?usize = null;
            var expected_body: usize = 0;
            while (req_len < req_bytes.len) {
                const n = readChunk(&reader.interface, req_bytes[req_len..]) catch break;
                if (n == 0) break;
                req_len += n;
                if (hdr_end == null) {
                    if (std.mem.indexOf(u8, req_bytes[0..req_len], "\r\n\r\n")) |idx| {
                        hdr_end = idx + 4;
                        if (std.mem.indexOf(u8, req_bytes[0..idx], "Content-Length: ")) |cl_idx| {
                            const cl_start = cl_idx + "Content-Length: ".len;
                            const cl_end = std.mem.indexOf(u8, req_bytes[cl_start..idx], "\r\n") orelse (idx - cl_start);
                            expected_body = std.fmt.parseInt(usize, req_bytes[cl_start .. cl_start + cl_end], 10) catch 0;
                        }
                    }
                }
                if (hdr_end) |he| {
                    if (req_len >= he + expected_body) break;
                }
            }
            if (req_len == 0 or self.stop.load(.acquire)) continue;

            const req = req_bytes[0..req_len];
            const w = &writer.interface;
            if (std.mem.startsWith(u8, req, "GET /search?q=zig+lang&tag=a%26b ")) {
                const body = "FORM_GET_OK";
                w.print("HTTP/1.1 200 OK\r\nContent-Length: {d}\r\nConnection: close\r\n\r\n{s}", .{ body.len, body }) catch {};
            } else if (std.mem.startsWith(u8, req, "POST /submit ")) {
                const has_ct = std.mem.indexOf(u8, req, "Content-Type: application/x-www-form-urlencoded") != null;
                const has_body = std.mem.endsWith(u8, req, "name=Alice+Smith&note=100%25");
                const body = if (has_ct and has_body) "FORM_POST_OK" else "FORM_POST_BAD";
                w.print("HTTP/1.1 200 OK\r\nContent-Length: {d}\r\nConnection: close\r\n\r\n{s}", .{ body.len, body }) catch {};
            } else if (std.mem.startsWith(u8, req, "GET /static/app.css ")) {
                const has_same_ref = std.mem.indexOf(u8, req, "Referer: http://127.0.0.1:") != null and
                    std.mem.indexOf(u8, req, "/docs/index.html?k=1") != null;
                const has_no_ref = std.mem.indexOf(u8, req, "Referer:") == null;
                const body = if (has_same_ref) "SUB_SAME_ORIGIN_REF" else if (has_no_ref) "SUB_NO_REF_DOWNGRADE" else "SUB_OTHER_REF";
                w.print("HTTP/1.1 200 OK\r\nContent-Type: text/css\r\nContent-Length: {d}\r\nConnection: close\r\n\r\n{s}", .{ body.len, body }) catch {};
            }
            w.flush() catch {};
        }
    }
};

test "encodeFormUrlEncoded encodes spaces reserved and non-ascii bytes" {
    const fields = [_]FormField{
        .{ .name = "q", .value = "hello world & more=100%" },
        .{ .name = "safe", .value = "A-Z_0.9*" },
    };
    var buf: [256]u8 = undefined;
    const enc = try encodeFormUrlEncoded(&fields, &buf);
    try std.testing.expectEqualStrings("q=hello+world+%26+more%3D100%25&safe=A-Z_0.9*", enc);

    const alloc_enc = try encodeFormUrlEncodedAlloc(std.testing.allocator, &fields, 256);
    defer std.testing.allocator.free(alloc_enc);
    try std.testing.expectEqualStrings(enc, alloc_enc);
}

test "a form of a few thousand bytes fits in a URL" {
    const doc_url = try url_mod.Url.parse("https://example.com/search?old=1");
    var buf: [url_mod.max_url_bytes]u8 = undefined;
    const text: [6000]u8 = @splat('&');
    const url = try buildFormGetUrl(&doc_url, null, "find", &.{.{ .name = "q", .value = text[0..2500] }}, &buf);
    try std.testing.expectStringStartsWith(url, "https://example.com/find?q=%26%26");
    try std.testing.expectEqual("https://example.com/find?q=".len + 3 * 2500, url.len);
    try std.testing.expectError(error.FormTooLarge, buildFormGetUrl(&doc_url, null, "find", &.{.{ .name = "q", .value = &text }}, &buf));
}

test "live loopback form get post subresource base href referer downgrade and ssrf gate" {
    var srv = try FormTestServer.start(std.testing.io, 5);
    try srv.spawn();
    defer srv.finish();

    var doc_buf: [128]u8 = undefined;
    const doc_url = try std.fmt.bufPrint(&doc_buf, "http://127.0.0.1:{d}/docs/index.html?k=1#frag", .{srv.port});

    // 1. Form GET submission
    const get_fields = [_]FormField{
        .{ .name = "q", .value = "zig lang" },
        .{ .name = "tag", .value = "a&b" },
    };
    var r_get = try submitForm(std.testing.allocator, std.testing.io, doc_url, null, "/search", .GET, &get_fields, .{});
    defer r_get.deinit();
    try std.testing.expectEqualStrings("FORM_GET_OK", r_get.body);

    // 2. Form POST submission
    const post_fields = [_]FormField{
        .{ .name = "name", .value = "Alice Smith" },
        .{ .name = "note", .value = "100%" },
    };
    var r_post = try submitForm(std.testing.allocator, std.testing.io, doc_url, null, "../submit", .POST, &post_fields, .{});
    defer r_post.deinit();
    try std.testing.expectEqualStrings("FORM_POST_OK", r_post.body);

    // 3. Same-origin subresource with <base href="/static/"> sends full document Referer (without fragment)
    var r_sub = try fetchSubresource(std.testing.allocator, std.testing.io, doc_url, "/static/", "app.css", .{});
    defer r_sub.deinit();
    try std.testing.expectEqualStrings("SUB_SAME_ORIGIN_REF", r_sub.body);

    // 4. HTTPS document fetching HTTP subresource strips Referer on protocol downgrade
    var target_http_buf: [128]u8 = undefined;
    const target_http = try std.fmt.bufPrint(&target_http_buf, "http://127.0.0.1:{d}/static/app.css", .{srv.port});
    var r_down = try fetchSubresource(
        std.testing.allocator,
        std.testing.io,
        "https://secure.example.com/secret/page",
        null,
        target_http,
        .{},
    );
    defer r_down.deinit();
    try std.testing.expectEqualStrings("SUB_NO_REF_DOWNGRADE", r_down.body);

    // 5. Fail-closed on javascript:/data:/file: subresources and SSRF policy gate
    try std.testing.expectError(
        error.UnsupportedScheme,
        fetchSubresource(std.testing.allocator, std.testing.io, doc_url, null, "javascript:alert(1)", .{}),
    );
    try std.testing.expectError(
        error.UnsupportedScheme,
        fetchSubresource(std.testing.allocator, std.testing.io, doc_url, null, "file:///etc/passwd", .{}),
    );
    try std.testing.expectError(
        error.PrivateIpBlocked,
        fetchSubresource(
            std.testing.allocator,
            std.testing.io,
            "https://example.com/page",
            null,
            "http://169.254.169.254/latest/meta-data/",
            .{ .request = .{ .policy = .public_web } },
        ),
    );
}
