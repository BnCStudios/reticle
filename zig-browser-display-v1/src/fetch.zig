const std = @import("std");
const assert = std.debug.assert;
const sluice_client = @import("sluice_client");
const sluice_core_io = @import("sluice_core_io");
const html = @import("html.zig");
const url = @import("url.zig");

pub const max_body_capacity: usize = 64 * 1024;
pub const max_css_capacity: usize = 32 * 1024;
pub const max_stylesheets: usize = html.max_stylesheets;
pub const wire_scratch_bytes: usize = 4096;
pub const resp_buf_bytes: usize = max_body_capacity + 8192;

pub const FetchBounds = struct {
    max_redirects: u8 = 4,
    max_body_bytes: usize = max_body_capacity,
    max_stylesheets: usize = max_stylesheets,
    read_timeout_ms: u32 = 2_000,
    write_timeout_ms: u32 = 2_000,
    total_timeout_ms: u32 = 5_000,

    pub fn assertInvariants(self: *const FetchBounds) void {
        assert(self.max_redirects <= 8);
        assert(self.max_body_bytes > 0 and self.max_body_bytes <= max_body_capacity);
        assert(self.max_stylesheets <= max_stylesheets);
        assert(self.read_timeout_ms > 0);
        assert(self.write_timeout_ms > 0);
        assert(self.total_timeout_ms > 0);
    }
};

pub const FetchResult = struct {
    final_status: u16 = 0,
    redirects_followed: u8 = 0,
    body_len: usize = 0,
    final_path_len: usize = 0,
    final_path: [url.max_path_bytes]u8 = @splat(0),
    body: [max_body_capacity]u8 = undefined,

    pub fn bodySlice(self: *const FetchResult) []const u8 {
        return self.body[0..self.body_len];
    }

    pub fn pathSlice(self: *const FetchResult) []const u8 {
        return self.final_path[0..self.final_path_len];
    }
};

pub const ExternalStylesheet = struct {
    path_buf: [url.max_path_bytes]u8 = @splat(0),
    path_len: usize = 0,
    status: u16 = 0,
    css_buf: [max_css_capacity]u8 = undefined,
    css_len: usize = 0,

    pub fn path(self: *const ExternalStylesheet) []const u8 {
        return self.path_buf[0..self.path_len];
    }

    pub fn cssSlice(self: *const ExternalStylesheet) []const u8 {
        return self.css_buf[0..self.css_len];
    }
};

pub const PageBundle = struct {
    html_res: FetchResult = .{},
    stylesheets: [max_stylesheets]ExternalStylesheet = undefined,
    stylesheet_count: usize = 0,
    stylesheet_errors: usize = 0,

    pub fn reset(self: *PageBundle) void {
        self.html_res = .{};
        self.stylesheet_count = 0;
        self.stylesheet_errors = 0;
    }
};

fn isRedirectStatus(status: u16) bool {
    return status == 301 or status == 302 or status == 303 or status == 307 or status == 308;
}

pub fn fetchLoopback(
    io: std.Io,
    port: u16,
    initial_path: []const u8,
    bounds: FetchBounds,
    out: *FetchResult,
) !void {
    bounds.assertInvariants();
    if (port == 0) return error.InvalidPort;
    if (initial_path.len == 0 or initial_path.len > url.max_path_bytes or initial_path[0] != '/') {
        return error.InvalidPath;
    }

    var current_path: [url.max_path_bytes]u8 = @splat(0);
    @memcpy(current_path[0..initial_path.len], initial_path);
    var current_path_len: usize = initial_path.len;

    var host_buf: [32]u8 = undefined;
    const host = try std.fmt.bufPrint(&host_buf, "127.0.0.1:{d}", .{port});
    const addr: sluice_core_io.Address = .{
        .ip_v4 = .{ 127, 0, 0, 1 },
        .port = port,
    };

    var wire_scratch: [wire_scratch_bytes]u8 = undefined;
    var resp_buf: [resp_buf_bytes]u8 = undefined;

    var redirects: u8 = 0;
    while (true) {
        const resp = try sluice_client.requestHttp1(
            io,
            addr,
            .{
                .method = .GET,
                .path = current_path[0..current_path_len],
                .host = host,
                .ssrf_policy = .{ .allow_loopback = true },
                .enforce_ssrf = true,
                .read_timeout_ms = bounds.read_timeout_ms,
                .write_timeout_ms = bounds.write_timeout_ms,
                .total_timeout_ms = bounds.total_timeout_ms,
                .max_body_bytes = bounds.max_body_bytes,
                .keep_alive = false,
            },
            &wire_scratch,
            &resp_buf,
        );

        if (isRedirectStatus(resp.status)) {
            if (redirects >= bounds.max_redirects) return error.TooManyRedirects;
            const loc = resp.getHeader("location") orelse return error.MissingRedirectLocation;
            var next_path: [url.max_path_bytes]u8 = @splat(0);
            const resolved = url.resolvePath(current_path[0..current_path_len], loc, &next_path) catch {
                return error.CrossOriginRedirect;
            };
            @memcpy(current_path[0..resolved.len], resolved);
            current_path_len = resolved.len;
            redirects += 1;
            continue;
        }

        if (resp.body.len > bounds.max_body_bytes or resp.body.len > max_body_capacity) {
            return error.ResponseBodyTooLarge;
        }

        out.final_status = resp.status;
        out.redirects_followed = redirects;
        out.body_len = resp.body.len;
        @memcpy(out.body[0..resp.body.len], resp.body);
        out.final_path_len = current_path_len;
        @memcpy(out.final_path[0..current_path_len], current_path[0..current_path_len]);
        return;
    }
}

pub fn fetchPageBundle(
    io: std.Io,
    port: u16,
    initial_path: []const u8,
    bounds: FetchBounds,
    doc: *html.Document,
    bundle: *PageBundle,
) !void {
    bundle.reset();
    try fetchLoopback(io, port, initial_path, bounds, &bundle.html_res);
    html.parse(bundle.html_res.bodySlice(), doc);

    const base_path = bundle.html_res.pathSlice();
    const limit = @min(doc.link_count, bounds.max_stylesheets);
    var i: usize = 0;
    while (i < limit) : (i += 1) {
        const href = doc.links[i].slice();
        var resolved_buf: [url.max_path_bytes]u8 = @splat(0);
        const css_path = url.resolvePath(base_path, href, &resolved_buf) catch {
            bundle.stylesheet_errors += 1;
            continue;
        };

        var css_res: FetchResult = .{};
        var css_bounds = bounds;
        css_bounds.max_body_bytes = @min(bounds.max_body_bytes, max_css_capacity);
        fetchLoopback(io, port, css_path, css_bounds, &css_res) catch {
            bundle.stylesheet_errors += 1;
            continue;
        };

        if (css_res.final_status >= 200 and css_res.final_status < 300 and css_res.body_len <= max_css_capacity) {
            var entry = &bundle.stylesheets[bundle.stylesheet_count];
            entry.path_len = css_res.final_path_len;
            @memcpy(entry.path_buf[0..css_res.final_path_len], css_res.pathSlice());
            entry.status = css_res.final_status;
            entry.css_len = css_res.body_len;
            @memcpy(entry.css_buf[0..css_res.body_len], css_res.bodySlice());
            bundle.stylesheet_count += 1;
        } else {
            bundle.stylesheet_errors += 1;
        }
    }
}

pub const Route = struct {
    path: []const u8,
    status: u16 = 200,
    content_type: []const u8 = "text/html; charset=utf-8",
    location: ?[]const u8 = null,
    body: []const u8 = "",
};

pub const LoopbackTestServer = struct {
    server: std.Io.net.Server,
    io: std.Io,
    port: u16,
    routes: []const Route,
    max_requests: usize,
    thread: ?std.Thread = null,

    pub fn start(io: std.Io, routes: []const Route, max_requests: usize) !LoopbackTestServer {
        const bind_addr: std.Io.net.IpAddress = .{ .ip4 = std.Io.net.Ip4Address.loopback(0) };
        const srv = try bind_addr.listen(io, .{ .reuse_address = true });
        return .{
            .server = srv,
            .io = io,
            .port = srv.socket.address.getPort(),
            .routes = routes,
            .max_requests = max_requests,
        };
    }

    pub fn spawn(self: *LoopbackTestServer) !void {
        self.thread = try std.Thread.spawn(.{}, serveLoop, .{self});
    }

    pub fn finish(self: *LoopbackTestServer) void {
        if (self.thread) |t| {
            t.join();
            self.thread = null;
        }
        self.server.deinit(self.io);
    }

    fn serveLoop(self: *LoopbackTestServer) void {
        var served: usize = 0;
        while (served < self.max_requests) : (served += 1) {
            var stream = self.server.accept(self.io) catch return;
            defer stream.close(self.io);

            var rbuf: [2048]u8 = undefined;
            var wbuf: [4096]u8 = undefined;
            var reader = stream.reader(self.io, &rbuf);
            var writer = stream.writer(self.io, &wbuf);

            const line = reader.interface.takeDelimiterInclusive('\n') catch continue;
            const req_path = parseRequestPath(line);

            var matched: ?Route = null;
            for (self.routes) |rt| {
                if (std.mem.eql(u8, rt.path, req_path)) {
                    matched = rt;
                    break;
                }
            }

            if (matched) |rt| {
                const reason = statusReason(rt.status);
                if (rt.location) |loc| {
                    writer.interface.print(
                        "HTTP/1.1 {d} {s}\r\nLocation: {s}\r\nContent-Length: 0\r\nConnection: close\r\n\r\n",
                        .{ rt.status, reason, loc },
                    ) catch continue;
                } else {
                    writer.interface.print(
                        "HTTP/1.1 {d} {s}\r\nContent-Type: {s}\r\nContent-Length: {d}\r\nConnection: close\r\n\r\n",
                        .{ rt.status, reason, rt.content_type, rt.body.len },
                    ) catch continue;
                    writer.interface.writeAll(rt.body) catch continue;
                }
            } else {
                const body = "Not Found";
                writer.interface.print(
                    "HTTP/1.1 404 Not Found\r\nContent-Type: text/plain\r\nContent-Length: {d}\r\nConnection: close\r\n\r\n{s}",
                    .{ body.len, body },
                ) catch continue;
            }
            writer.interface.flush() catch {};
        }
    }
};

fn parseRequestPath(request_line: []const u8) []const u8 {
    var it = std.mem.tokenizeAny(u8, request_line, " \r\n");
    _ = it.next();
    return it.next() orelse "/";
}

fn statusReason(status: u16) []const u8 {
    return switch (status) {
        200 => "OK",
        301 => "Moved Permanently",
        302 => "Found",
        307 => "Temporary Redirect",
        404 => "Not Found",
        else => "Status",
    };
}

test "fetchPageBundle follows redirect and loads relative external stylesheet over live sluice loopback" {
    const routes = [_]Route{
        .{ .path = "/start", .status = 302, .location = "/docs/index.html" },
        .{
            .path = "/docs/index.html",
            .body = "<html><head><link rel=\"stylesheet\" href=\"../assets/site.css\"></head><body><h1>Live</h1></body></html>",
        },
        .{
            .path = "/assets/site.css",
            .content_type = "text/css",
            .body = "body { background-color: #f8fafc; }",
        },
    };

    var srv = try LoopbackTestServer.start(std.testing.io, &routes, 3);
    try srv.spawn();
    defer srv.finish();

    var doc: html.Document = undefined;
    var bundle: PageBundle = undefined;
    try fetchPageBundle(std.testing.io, srv.port, "/start", .{}, &doc, &bundle);

    try std.testing.expectEqual(@as(u16, 200), bundle.html_res.final_status);
    try std.testing.expectEqual(@as(u8, 1), bundle.html_res.redirects_followed);
    try std.testing.expectEqualStrings("/docs/index.html", bundle.html_res.pathSlice());
    try std.testing.expectEqual(@as(usize, 1), bundle.stylesheet_count);
    try std.testing.expectEqual(@as(usize, 0), bundle.stylesheet_errors);
    try std.testing.expectEqualStrings("/assets/site.css", bundle.stylesheets[0].path());
    try std.testing.expect(std.mem.indexOf(u8, bundle.stylesheets[0].cssSlice(), "#f8fafc") != null);
}
