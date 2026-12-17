const std = @import("std");
const client = @import("client");
const wire = @import("http_wire");
const document = @import("document.zig");
const nav = @import("navigation.zig");

const total_ms: u32 = 900;
const idle_ms: u32 = 600;
const operation_ms: u32 = 600;

pub const OriginPorts = struct {
    alpha: u16,
    beta: u16,

    pub fn validate(self: OriginPorts) !void {
        if (self.alpha < 1024 or self.beta < 1024) return error.InvalidPort;
    }

    pub fn portFor(self: OriginPorts, origin: nav.Origin) u16 {
        return switch (origin) {
            .alpha => self.alpha,
            .beta => self.beta,
        };
    }
};

pub const LivePage = struct {
    url_buf: [nav.max_url]u8 = undefined,
    url_len: usize = 0,
    body_buf: [document.max_bytes]u8 = undefined,
    body_len: usize = 0,
    origin: nav.Origin = .alpha,
    doc: document.Document = .{ .title = "" },

    pub fn url(self: *const LivePage) []const u8 {
        return self.url_buf[0..self.url_len];
    }

    pub fn body(self: *const LivePage) []const u8 {
        return self.body_buf[0..self.body_len];
    }
};

pub const LiveTrace = struct {
    url_bufs: [nav.max_redirects + 1][nav.max_url]u8 = undefined,
    url_lens: [nav.max_redirects + 1]usize = @splat(0),
    len: usize = 0,
    io_operations: usize = 0,
    credential_provider_calls: usize = 0,

    pub fn requestUrl(self: *const LiveTrace, idx: usize) []const u8 {
        std.debug.assert(idx < self.len);
        return self.url_bufs[idx][0..self.url_lens[idx]];
    }

    fn contains(self: *const LiveTrace, candidate: []const u8) bool {
        for (0..self.len) |i| {
            if (std.mem.eql(u8, self.requestUrl(i), candidate)) return true;
        }
        return false;
    }

    fn push(self: *LiveTrace, canonical: []const u8) void {
        std.debug.assert(self.len < self.url_bufs.len);
        std.debug.assert(canonical.len <= nav.max_url);
        @memcpy(self.url_bufs[self.len][0..canonical.len], canonical);
        self.url_lens[self.len] = canonical.len;
        self.len += 1;
    }
};

pub const LiveSnapshot = struct {
    page: *const LivePage,
    visible_marker: ?[]const u8,
    storage_count: usize,
    history_len: usize,
    history_index: usize,
    can_back: bool,
    can_forward: bool,
};

pub const LiveNavigator = struct {
    io: std.Io,
    ports: OriginPorts,
    session: nav.Session,
    markers: *const nav.MarkerStore,
    storage: *nav.OriginStorage,
    pages: [nav.max_history]LivePage = undefined,
    len: usize = 0,
    index: usize = 0,

    pub fn initInPlace(
        self: *LiveNavigator,
        io: std.Io,
        ports: OriginPorts,
        session: nav.Session,
        markers: *const nav.MarkerStore,
        storage: *nav.OriginStorage,
    ) !void {
        try ports.validate();
        self.io = io;
        self.ports = ports;
        self.session = session;
        self.markers = markers;
        self.storage = storage;
        self.len = 0;
        self.index = 0;
        self.assertInvariants();
    }

    pub fn assertInvariants(self: *const LiveNavigator) void {
        std.debug.assert(self.ports.alpha >= 1024 and self.ports.beta >= 1024);
        std.debug.assert(self.len <= nav.max_history);
        self.storage.assertInvariants();
        if (self.len == 0) {
            std.debug.assert(self.index == 0);
        } else {
            std.debug.assert(self.index < self.len);
            for (self.pages[0..self.len]) |*entry| {
                std.debug.assert(entry.url_len > 0 and entry.url_len <= nav.max_url);
                std.debug.assert(entry.body_len > 0 and entry.body_len <= document.max_bytes);
                std.debug.assert(entry.doc.title.len > 0);
            }
        }
    }

    pub fn current(self: *const LiveNavigator) !LiveSnapshot {
        self.assertInvariants();
        if (self.len == 0) return error.NoPage;
        const page = &self.pages[self.index];
        return .{
            .page = page,
            .visible_marker = self.markers.get(self.session, page.origin),
            .storage_count = self.storage.count(self.session, page.origin),
            .history_len = self.len,
            .history_index = self.index,
            .can_back = self.index > 0,
            .can_forward = self.index + 1 < self.len,
        };
    }

    pub fn storageSet(self: *LiveNavigator, key: []const u8, value: []const u8) !nav.Origin {
        const snap = try self.current();
        try self.storage.set(self.session, snap.page.origin, key, value);
        self.assertInvariants();
        return snap.page.origin;
    }

    pub fn storageGet(self: *const LiveNavigator, key: []const u8) !struct { origin: nav.Origin, value: ?[]const u8 } {
        const snap = try self.current();
        return .{
            .origin = snap.page.origin,
            .value = try self.storage.get(self.session, snap.page.origin, key),
        };
    }

    pub fn storageRemove(self: *LiveNavigator, key: []const u8) !struct { origin: nav.Origin, deleted: bool } {
        const snap = try self.current();
        const deleted = try self.storage.remove(self.session, snap.page.origin, key);
        self.assertInvariants();
        return .{ .origin = snap.page.origin, .deleted = deleted };
    }

    pub fn navigate(self: *LiveNavigator, address: []const u8) !LiveTrace {
        const parsed = try nav.parseUrl(address);
        return self.commit(parsed);
    }

    pub fn follow(self: *LiveNavigator, name: []const u8) !LiveTrace {
        const snap = try self.current();
        const href = try snap.page.doc.lookup(name);
        var href_copy: [nav.max_url]u8 = undefined;
        if (href.len > href_copy.len) return error.UrlTooLong;
        @memcpy(href_copy[0..href.len], href);
        const resolved = try nav.resolveTarget(snap.page.origin, href_copy[0..href.len]);
        return self.commit(resolved);
    }

    pub fn back(self: *LiveNavigator) !void {
        self.assertInvariants();
        if (self.len == 0 or self.index == 0) return error.NoHistory;
        self.index -= 1;
        self.assertInvariants();
    }

    pub fn forward(self: *LiveNavigator) !void {
        self.assertInvariants();
        if (self.len == 0 or self.index + 1 >= self.len) return error.NoHistory;
        self.index += 1;
        self.assertInvariants();
    }

    fn commit(self: *LiveNavigator, requested: nav.Url) !LiveTrace {
        self.assertInvariants();
        const slot = if (self.len == 0) 0 else self.index + 1;
        if (slot == self.pages.len) return error.HistoryLimit;

        const current_origin = requested.origin;
        var current_path_buf: [nav.max_url]u8 = undefined;
        if (requested.path.len > current_path_buf.len) return error.UrlTooLong;
        @memcpy(current_path_buf[0..requested.path.len], requested.path);
        var current_path_len = requested.path.len;

        var trace: LiveTrace = .{};
        var request_scratch: [1024]u8 = undefined;
        var response_scratch: [wire.header_bytes_max + document.max_bytes]u8 = undefined;
        var canonical_buf: [nav.max_url]u8 = undefined;

        for (0..nav.max_redirects + 1) |hop| {
            const path = current_path_buf[0..current_path_len];
            const canonical = try nav.formatUrl(.{ .origin = current_origin, .path = path }, &canonical_buf);
            if (trace.contains(canonical)) return error.RedirectLoop;
            trace.push(canonical);

            const port = self.ports.portFor(current_origin);
            var host_buf: [21]u8 = undefined;
            const host = try std.fmt.bufPrint(&host_buf, "127.0.0.1:{d}", .{port});
            const response = try client.requestHttp1(
                self.io,
                .{ .ip_v4 = .{ 127, 0, 0, 1 }, .port = port },
                .{
                    .method = .GET,
                    .path = path,
                    .host = host,
                    .headers = &.{.{ .name = "Accept", .value = "text/html" }},
                    .ssrf_policy = .{ .allow_loopback = true },
                    .enforce_ssrf = true,
                    .read_timeout_ms = operation_ms,
                    .write_timeout_ms = operation_ms,
                    .total_timeout_ms = total_ms,
                    .idle_timeout_ms = idle_ms,
                    .max_body_bytes = document.max_bytes,
                    .keep_alive = false,
                },
                &request_scratch,
                &response_scratch,
            );
            trace.io_operations += 1;

            if (isRedirectStatus(response.status)) {
                if (hop == nav.max_redirects) return error.RedirectLimit;
                const raw_loc = response.getHeader("Location") orelse return error.MissingLocation;
                const trimmed = std.mem.trim(u8, raw_loc, " \t");
                const candidate = try nav.resolveTarget(current_origin, trimmed);
                if (candidate.origin != current_origin) return error.CrossOriginRedirectUnsupported;
                if (candidate.path.len > current_path_buf.len) return error.UrlTooLong;
                @memcpy(current_path_buf[0..candidate.path.len], candidate.path);
                current_path_len = candidate.path.len;
                continue;
            }

            try checkResponseStatus(response.status);
            try validateHtmlHeaders(&response);
            if (response.body.len == 0 or response.body.len > document.max_bytes) return error.DocumentTooLarge;
            _ = try document.parse(response.body);

            const target = &self.pages[slot];
            @memcpy(target.url_buf[0..canonical.len], canonical);
            target.url_len = canonical.len;
            @memcpy(target.body_buf[0..response.body.len], response.body);
            target.body_len = response.body.len;
            target.origin = current_origin;
            target.doc = document.parse(target.body()) catch unreachable;

            self.index = slot;
            self.len = slot + 1;
            self.assertInvariants();
            return trace;
        }
        unreachable;
    }
};

pub fn isRedirectStatus(status: u16) bool {
    return switch (status) {
        301, 302, 303, 307, 308 => true,
        else => false,
    };
}

pub fn checkResponseStatus(status: u16) !void {
    if (status == 200) return;
    if (status >= 400 and status <= 499) return error.HttpClientError;
    if (status >= 500 and status <= 599) return error.HttpServerError;
    return error.UnsupportedStatus;
}

fn validateHtmlHeaders(response: anytype) !void {
    const content_type = response.getHeader("Content-Type") orelse return error.NotHtml;
    const end = std.mem.indexOfScalar(u8, content_type, ';') orelse content_type.len;
    if (!std.ascii.eqlIgnoreCase(std.mem.trim(u8, content_type[0..end], " \t"), "text/html")) return error.NotHtml;
    if (response.getHeader("Content-Encoding")) |encoding| {
        if (!std.ascii.eqlIgnoreCase(std.mem.trim(u8, encoding, " \t"), "identity")) return error.ContentEncodingNotAllowed;
    }
}

test "origin port policy rejects privileged ports and maps origins cleanly" {
    const valid: OriginPorts = .{ .alpha = 18080, .beta = 18081 };
    try valid.validate();
    try std.testing.expectEqual(@as(u16, 18080), valid.portFor(.alpha));
    try std.testing.expectEqual(@as(u16, 18081), valid.portFor(.beta));

    try std.testing.expectError(error.InvalidPort, (OriginPorts{ .alpha = 80, .beta = 18081 }).validate());
    try std.testing.expectError(error.InvalidPort, (OriginPorts{ .alpha = 18080, .beta = 1023 }).validate());
}

test "redirect status classification, HTTP status errors, and HTML header validation enforce strict rules" {
    for ([_]u16{ 301, 302, 303, 307, 308 }) |code| {
        try std.testing.expect(isRedirectStatus(code));
    }
    for ([_]u16{ 200, 204, 300, 304, 404, 500 }) |code| {
        try std.testing.expect(!isRedirectStatus(code));
    }

    try checkResponseStatus(200);
    try std.testing.expectError(error.HttpClientError, checkResponseStatus(400));
    try std.testing.expectError(error.HttpClientError, checkResponseStatus(404));
    try std.testing.expectError(error.HttpServerError, checkResponseStatus(500));
    try std.testing.expectError(error.HttpServerError, checkResponseStatus(503));
    try std.testing.expectError(error.UnsupportedStatus, checkResponseStatus(204));

    const FakeResponse = struct {
        mime: ?[]const u8,
        encoding: ?[]const u8 = null,

        fn getHeader(self: *const @This(), name: []const u8) ?[]const u8 {
            if (std.mem.eql(u8, name, "Content-Type")) return self.mime;
            if (std.mem.eql(u8, name, "Content-Encoding")) return self.encoding;
            return null;
        }
    };

    try validateHtmlHeaders(&FakeResponse{ .mime = "text/html; charset=utf-8" });
    try validateHtmlHeaders(&FakeResponse{ .mime = "TEXT/HTML", .encoding = "identity" });
    try std.testing.expectError(error.NotHtml, validateHtmlHeaders(&FakeResponse{ .mime = null }));
    try std.testing.expectError(error.NotHtml, validateHtmlHeaders(&FakeResponse{ .mime = "text/plain" }));
    try std.testing.expectError(
        error.ContentEncodingNotAllowed,
        validateHtmlHeaders(&FakeResponse{ .mime = "text/html", .encoding = "gzip" }),
    );
}
