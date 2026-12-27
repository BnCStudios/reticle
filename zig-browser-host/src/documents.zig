//! Getting a document, with its redirects.

const std = @import("std");
const fetch = @import("fetch");
const net = @import("net");
const engine_mod = @import("engine");
const content = @import("content.zig");
const headers_mod = @import("headers.zig");
const local_files = @import("local_files.zig");
const origins = @import("origins.zig");
const page_files = @import("page_files.zig");
const Page = @import("page.zig").Page;

pub const Wanted = struct {
    url: []const u8,
    /// The address of the page that asks, or null for a person or a program that uses the page.
    from: ?[]const u8 = null,
    method: fetch.Method = .GET,
    body: []const u8 = "",
    content_type: ?[]const u8 = null,
};

/// All in the arena that `get` was given.
pub const Document = struct {
    /// After redirects, with the fragment.
    url: []const u8,
    /// 200 for a document that no server sent.
    status: u16 = 200,
    html: []const u8,
    security_policy: ?[]const u8 = null,
    space: net.policy.AddressSpace = .loopback,
    referrer: headers_mod.ReferrerPolicy = .strict_origin_when_cross_origin,
    /// Below here the document may read files.
    files_root: ?[]const u8 = null,
};

const blank = "<!doctype html><html><head></head><body></body></html>";

pub fn get(page: *Page, arena: std.mem.Allocator, wanted: Wanted) !Document {
    if (std.ascii.eqlIgnoreCase(wanted.url, "about:blank")) return .{ .url = "about:blank", .html = blank };
    if (local_files.isFile(wanted.url)) return getFile(page, arena, wanted);
    if (try engine_mod.data_url.decode(arena, wanted.url)) |data| {
        // As in Chrome, only a person goes to one.
        if (wanted.from != null) return error.AccessDenied;
        return .{ .url = wanted.url, .html = try content.toHtml(arena, wanted.url, data.media_type, data.body) };
    }
    if (!origins.isNetwork(wanted.url)) return error.UnsupportedScheme;
    return getFromServer(page, arena, wanted);
}

fn getFile(page: *Page, arena: std.mem.Allocator, wanted: Wanted) !Document {
    const path = try local_files.toPath(arena, wanted.url);
    if (page.host.options.files == .none) return error.AccessDenied;
    // Going on to another file does not widen what can be read.
    const root = if (wanted.from) |from| root: {
        if (!local_files.isFile(from)) return error.AccessDenied;
        break :root page.files_root orelse return error.AccessDenied;
    } else try local_files.directoryOf(arena, page.host.io, path);
    const bytes = try page.readFile(path, root);
    defer page.host.gpa.free(bytes);
    return .{ .url = wanted.url, .files_root = root, .html = try content.toHtml(arena, wanted.url, local_files.typeOf(path), bytes) };
}

fn getFromServer(page: *Page, arena: std.mem.Allocator, wanted: Wanted) !Document {
    const hash = std.mem.indexOfScalar(u8, wanted.url, '#') orelse wanted.url.len;
    var fragment = wanted.url[hash..];
    const buf = try arena.alloc(u8, net.url.max_url_bytes);
    var url: []const u8 = try (try net.url.Url.parse(wanted.url[0..hash])).formatHref(buf);
    var method = wanted.method;
    var body = wanted.body;
    // Unknown for what a person named.
    var space: ?net.policy.AddressSpace = if (wanted.from) |from| page.origins.spaceOf(from) else null;
    // A redirect over a foreign site makes the request one of that site.
    var is_same_site = if (wanted.from) |from| try headers_mod.isSameSite(arena, from, url) else true;

    for (0..page_files.max_redirects + 1) |_| {
        const job = try page.traffic.send(.{
            .purpose = .document,
            .url = url,
            .method = method,
            .headers = try requestHeaders(page, arena, wanted, url, method, body, is_same_site),
            .body = body,
            .space = space,
        });
        const done = try page.traffic.next(job, page.deadline) orelse {
            page.traffic.cancel(OfDocuments{});
            return error.Timeout;
        };
        defer page.traffic.release(done);
        const response = if (done.result) |*response| response else |err| return err;
        try page.keepCookies(url, &response.headers);
        space = done.farthest();

        if (page_files.redirectOf(response)) |location| {
            if (std.mem.indexOfScalar(u8, location, '#')) |at| fragment = try arena.dupe(u8, location[at..]);
            const next = try page_files.resolve(arena, url, location);
            if (wanted.from != null) {
                if (!try page.engine.allowsNavigationRedirect(next)) return error.RedirectNotAllowed;
                if (!try headers_mod.isSameSite(arena, url, next)) is_same_site = false;
            }
            const becomes_get = switch (response.status) {
                301, 302 => method == .POST,
                303 => method != .HEAD,
                else => false,
            };
            if (becomes_get) {
                method = .GET;
                body = "";
            }
            url = next;
            continue;
        }
        if (response.status == 204 or response.status == 205) return error.NoContent;
        return .{
            .url = try std.mem.concat(arena, u8, &.{ url, fragment }),
            .status = response.status,
            .html = try content.toHtml(arena, url, response.headers.get("content-type"), response.body),
            .security_policy = if (response.content_security_policy) |policy| try arena.dupe(u8, policy) else null,
            .space = space.?,
            .referrer = .parse(response.headers.get("referrer-policy")),
        };
    }
    return error.TooManyRedirects;
}

const OfDocuments = struct {
    pub fn picks(_: OfDocuments, job: anytype) bool {
        return job.request.purpose == .document;
    }
};

fn requestHeaders(page: *Page, arena: std.mem.Allocator, wanted: Wanted, url: []const u8, method: fetch.Method, body: []const u8, is_same_site: bool) ![]const fetch.Header {
    var headers: std.ArrayList(fetch.Header) = .empty;
    try headers.append(arena, .{ .name = "Accept", .value = headers_mod.document_accept });
    if (body.len > 0) if (wanted.content_type) |kind| try headers.append(arena, .{ .name = "Content-Type", .value = kind });
    if (wanted.from) |from| {
        const buf = try arena.create([net.url.max_url_bytes]u8);
        const referrer = page.origins.referrerOf(from);
        if (referrer.referer(from, url, buf)) |referer| try headers.append(arena, .{ .name = "Referer", .value = referer });
        if (method == .POST) {
            const origin = if (referrer == .no_referrer) "null" else try (try headers_mod.originOf(arena, from)).serialize(arena);
            try headers.append(arena, .{ .name = "Origin", .value = origin });
        }
    }
    const cookies = try page.cookiesFor(arena, url, .{ .is_same_site = is_same_site, .is_top_level_navigation = true, .is_safe_method = method.isSafe() });
    if (cookies.len > 0) try headers.append(arena, .{ .name = "Cookie", .value = cookies });
    return headers.items;
}
