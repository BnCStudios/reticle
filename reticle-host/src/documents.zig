//! Getting a document, with its redirects.

const std = @import("std");
const fetch = @import("fetch");
const net = @import("net");
const engine_mod = @import("engine");
const content = @import("content.zig");
const intercept = @import("intercept.zig");
const headers_mod = @import("headers.zig");
const local_files = @import("local_files.zig");
const origins = @import("origins.zig");
const page_files = @import("page_files.zig");
const download_names = @import("download_names.zig");
const traffic_mod = @import("traffic.zig");
const Job = traffic_mod.Job;
const Page = @import("page.zig").Page;

pub const Wanted = struct {
    url: []const u8,
    /// The address of the page that asks, or null for a person or a program that uses the page.
    from: ?[]const u8 = null,
    is_opaque: bool = false,
    is_cross_site: bool = false,
    /// Without `from`: how near the servers may be, null for an address that a person named.
    space: ?net.policy.AddressSpace = null,
    method: fetch.Method = .GET,
    body: []const u8 = "",
    content_type: ?[]const u8 = null,
    /// For a file that goes to the disk, with the name that the page gives it.
    download: ?Download = null,
    /// From where a client says that a person comes, and what of that may be told.
    referrer: ?struct { url: []const u8, policy: headers_mod.ReferrerPolicy } = null,
};

pub const Download = struct { name: []const u8, frame: u64 };

/// All in the arena of its `Loading`.
pub const Document = struct {
    /// After redirects, with the fragment.
    url: []const u8,
    /// 200 for a document that no server sent.
    status: u16 = 200,
    status_text: []const u8 = "OK",
    headers: []const engine_mod.FetchHeader = &.{},
    html: []const u8,
    encoding: net.charset.Encoding = .utf8,
    /// What came, for clients that watch the network.
    body: ?[]const u8 = null,
    security_policy: ?[]const u8 = null,
    space: net.policy.AddressSpace = .loopback,
    referrer: headers_mod.ReferrerPolicy = .strict_origin_when_cross_origin,
    /// Below here the document may read files.
    files_root: ?[]const u8 = null,
};

const blank = "<!doctype html><html><head></head><body></body></html>";

/// A document on its way. It may move.
pub const Loading = struct {
    page: *Page,
    arena: std.heap.ArenaAllocator,
    /// In the arena, as all that follows.
    wanted: Wanted,
    /// Of the present step, without the fragment.
    url: []const u8,
    fragment: []const u8 = "",
    method: fetch.Method,
    body: []const u8,
    /// The farthest server so far. Unknown for what a person named.
    space: ?net.policy.AddressSpace,
    /// As in Chrome, only the page that asks and the server that is asked count, and none between them.
    is_same_site: bool = true,
    redirects: u8 = 0,
    /// The request that the document waits for.
    job: ?*Job = null,
    /// The answer that sent it to `url`, if a server did.
    redirect: ?engine_mod.devtools.Redirect = null,
    /// Whether a client has put `url` in the place of what was asked for.
    is_moved: bool = false,
    /// Whether this is the second time, after `Agents.isRefused`.
    is_second: bool = false,

    /// Copies what `wanted` points to.
    pub fn init(page: *Page, wanted: Wanted) !Loading {
        var self: Loading = .{
            .page = page,
            .arena = .init(page.host.gpa),
            .wanted = wanted,
            .url = "",
            .method = wanted.method,
            .body = "",
            .space = firstSpace(page, &wanted),
        };
        errdefer self.arena.deinit();
        const arena = self.arena.allocator();
        const own = &self.wanted;
        own.url = try arena.dupe(u8, wanted.url);
        own.body = try arena.dupe(u8, wanted.body);
        if (wanted.from) |from| own.from = try arena.dupe(u8, from);
        if (wanted.download) |download| own.download.?.name = try arena.dupe(u8, download.name);
        if (wanted.content_type) |kind| own.content_type = try arena.dupe(u8, kind);
        if (wanted.referrer) |given| own.referrer.?.url = try arena.dupe(u8, given.url);
        self.url = own.url;
        self.body = own.body;
        return self;
    }

    fn firstSpace(page: *const Page, wanted: *const Wanted) ?net.policy.AddressSpace {
        return if (wanted.from) |from| page.origins.spaceOf(from) else wanted.space;
    }

    /// Its request ends as well.
    pub fn deinit(self: *Loading) void {
        if (self.job) |job| self.page.traffic.cancel(Only{ .job = job });
        defer {
            self.arena.deinit();
            self.* = undefined;
        }
        if (self.wanted.download != null) return;
        intercept.dropMovedOf(&self.page.traffic, engine_mod.devtools.document_request);
        self.page.engine.dropAskedDocument();
    }

    /// The document, or null while it has to come from a server. Then `take` wants the answer to `job`.
    pub fn begin(self: *Loading) !?Document {
        const arena = self.arena.allocator();
        const wanted = &self.wanted;
        if (wanted.download) |download| if (try engine_mod.data_url.decode(arena, wanted.url)) |data| {
            try self.page.downloads.?.save(.{
                .frame = try self.page.engine.frameName(arena, .{ .frame = download.frame }),
                .url = wanted.url,
                .name = try download_names.suggest(arena, download.name, "", data.media_type),
                .total = data.body.len,
            }, data.body);
            return error.IsDownload;
        };
        if (std.ascii.eqlIgnoreCase(wanted.url, "about:blank")) return .{ .url = "about:blank", .html = blank };
        if (local_files.isFile(wanted.url)) return try getFile(self.page, arena, wanted);
        if (try engine_mod.data_url.decode(arena, wanted.url)) |data| {
            // As in Chrome, only a person goes to one.
            if (wanted.from != null) return error.AccessDenied;
            const shown = try content.toHtml(arena, wanted.url, data.media_type, data.body, .windows1252);
            return .{ .url = wanted.url, .html = shown.text, .encoding = shown.encoding };
        }
        if (!origins.isNetwork(wanted.url)) return error.UnsupportedScheme;
        try self.ask();
        return null;
    }

    /// Sends the first request.
    fn ask(self: *Loading) !void {
        const arena = self.arena.allocator();
        const wanted = &self.wanted;
        const hash = std.mem.indexOfScalar(u8, wanted.url, '#') orelse wanted.url.len;
        self.fragment = wanted.url[hash..];
        const buf = try arena.alloc(u8, net.url.max_url_bytes);
        self.url = try (try net.url.Url.parse(wanted.url[0..hash])).formatHref(buf);
        if (wanted.from) |from| self.is_same_site = !wanted.is_opaque and !wanted.is_cross_site and try headers_mod.isSameSite(arena, from, self.url);
        try self.send();
    }

    /// Whether the server wants nothing to do with this browser, but may with the one that `Agents` names now.
    fn isRefused(self: *const Loading, job: *const Job, response: *const fetch.Response) !bool {
        if (self.is_second or self.wanted.method != .GET or self.wanted.download != null or job.held.is_answered) return false;
        const agents = self.page.host.options.agents orelse return false;
        return agents.isRefused(agents.ctx, &.{
            .url = self.url,
            .status = response.status,
            .location = page_files.redirectOf(response),
            .content_type = response.headers.get("content-type"),
            .body = response.body,
        });
    }

    /// The way that the first answers led may have been for that browser only.
    fn startAgain(self: *Loading) !void {
        self.is_second = true;
        self.redirects = 0;
        self.redirect = null;
        self.is_moved = false;
        self.space = firstSpace(self.page, &self.wanted);
        try self.ask();
    }

    /// Clients hear of a file that does not come as well.
    pub fn refuseDownload(self: *Loading, err: anyerror) !void {
        const arena = self.arena.allocator();
        const download = self.wanted.download.?;
        try self.page.downloads.?.refuse(.{
            .frame = try self.page.engine.frameName(arena, .{ .frame = download.frame }),
            .url = self.wanted.url,
            .name = try download_names.suggest(arena, download.name, self.wanted.url, null),
        }, err);
    }

    fn send(self: *Loading) !void {
        const headers = try requestHeaders(self);
        const download = self.wanted.download;
        if (download == null and !self.is_moved) try self.page.engine.noteAskedDocument(.{
            .url = self.url,
            .method = self.method.name(),
            .headers = try intercept.shown(self.arena.allocator(), headers),
            .body = self.body,
            .redirect = self.redirect,
        });
        self.job = try self.page.traffic.send(.{
            .purpose = if (download) |file| .{ .download = file.name } else .document,
            .place = if (download) |file| .{ .frame = file.frame } else .{},
            .network_id = engine_mod.devtools.document_request,
            .kind = "Document",
            .takes_login = true,
            .url = self.url,
            .user_agent = if (download == null) self.page.host.agentFor(self.url) else null,
            .method = self.method,
            .headers = headers,
            .body = self.body,
            .space = self.space,
        });
    }

    /// Takes over `job`, whose answer is there. Null after a redirect: another answer has to come.
    pub fn take(self: *Loading, job: *Job) !?Document {
        std.debug.assert(job == self.job);
        self.job = null;
        const page = self.page;
        const arena = self.arena.allocator();
        if (job.download) |download| {
            // It is the page's until then.
            defer page.downloads.?.adopt(download, job);
            try page.keepCookies(self.url, &job.head, true);
            return error.IsDownload;
        }
        defer page.traffic.release(job);
        const response = if (job.result) |*response| response else |err| return err;
        try page.keepCookies(self.url, &response.headers, true);
        if (try self.isRefused(job, response)) {
            try self.startAgain();
            return null;
        }
        self.is_moved = job.held.is_moved;
        self.space = job.farthest();
        const from_page = self.wanted.from != null;

        if (page_files.redirectOf(response)) |location| {
            if (self.redirects >= page_files.max_redirects) return error.TooManyRedirects;
            self.redirects += 1;
            if (std.mem.indexOfScalar(u8, location, '#')) |at| self.fragment = try arena.dupe(u8, location[at..]);
            const next = try page_files.resolve(arena, self.url, location);
            if (from_page) {
                if (self.wanted.download == null and !try page.engine.allowsNavigationRedirect(next)) return error.RedirectNotAllowed;
                self.is_same_site = !self.wanted.is_opaque and !self.wanted.is_cross_site and try headers_mod.isSameSite(arena, self.wanted.from.?, next);
            }
            const becomes_get = switch (response.status) {
                301, 302 => self.method == .POST,
                303 => self.method != .HEAD,
                else => false,
            };
            if (becomes_get) {
                self.method = .GET;
                self.body = "";
            }
            self.redirect = try intercept.redirectFrom(arena, self.url, response);
            self.url = next;
            try self.send();
            return null;
        }
        if (response.status == 204 or response.status == 205) return error.NoContent;
        // One that a client had a say in.
        if (page.downloads) |downloads| if (try traffic_mod.fileOf(job, response.status, &response.headers)) |file| {
            try downloads.save(file, response.body);
            return error.IsDownload;
        };
        if (self.wanted.download != null) return error.RequestFailed;
        const shown = try content.toHtml(arena, self.url, response.headers.get("content-type"), response.body, .windows1252);
        const headers = try arena.alloc(engine_mod.FetchHeader, response.headers.items.len);
        for (response.headers.items, headers) |given, *to| to.* = .{ .name = try arena.dupe(u8, given.name), .value = try arena.dupe(u8, given.value) };
        return .{
            .url = try std.mem.concat(arena, u8, &.{ self.url, self.fragment }),
            .status = response.status,
            .status_text = try arena.dupe(u8, response.headers.reason),
            .headers = headers,
            .html = shown.text,
            .encoding = shown.encoding,
            .body = if (page.engine.state.devtools.network_enabled) try arena.dupe(u8, response.body) else null,
            .security_policy = if (response.content_security_policy) |policy| try arena.dupe(u8, policy) else null,
            .space = self.space.?,
            .referrer = .parse(response.headers.get("referrer-policy")),
        };
    }
};

const Only = struct {
    job: *const Job,

    pub fn picks(self: Only, job: *const Job) bool {
        return job == self.job;
    }
};

fn getFile(page: *Page, arena: std.mem.Allocator, wanted: *const Wanted) !Document {
    const path = try local_files.toPath(arena, wanted.url);
    if (page.host.options.files == .none) return error.AccessDenied;
    // Going on to another file does not widen what can be read.
    const root = if (wanted.from) |from| root: {
        if (!local_files.isFile(from)) return error.AccessDenied;
        break :root page.files_root orelse return error.AccessDenied;
    } else try local_files.directoryOf(arena, page.host.io, path);
    const bytes = try page.readFile(path, root);
    defer page.host.gpa.free(bytes);
    const shown = try content.toHtml(arena, wanted.url, local_files.typeOf(path), bytes, net.charset.guess(bytes));
    return .{ .url = wanted.url, .files_root = root, .html = shown.text, .encoding = shown.encoding };
}

fn requestHeaders(self: *Loading) ![]const fetch.Header {
    const page = self.page;
    const arena = self.arena.allocator();
    const wanted = &self.wanted;
    const url = self.url;
    var headers: std.ArrayList(fetch.Header) = .empty;
    try headers.append(arena, .{ .name = "Accept", .value = headers_mod.document_accept });
    if (self.body.len > 0) if (wanted.content_type) |kind| try headers.append(arena, .{ .name = "Content-Type", .value = kind });
    if (wanted.from) |from| {
        const buf = try arena.create([net.url.max_url_bytes]u8);
        const referrer = page.origins.referrerOf(from);
        if (try page.refererOf(arena, from, url, buf)) |referer| try headers.append(arena, .{ .name = "Referer", .value = referer });
        if (self.method == .POST) {
            const origin = if (wanted.is_opaque or referrer == .no_referrer) "null" else try (try headers_mod.originOf(arena, from)).serialize(arena);
            try headers.append(arena, .{ .name = "Origin", .value = origin });
        }
    }
    if (wanted.referrer) |given| {
        const buf = try arena.create([net.url.max_url_bytes]u8);
        if (given.policy.referer(given.url, url, buf)) |referer| try headers.append(arena, .{ .name = "Referer", .value = referer });
    }
    const cookies = try page.cookiesFor(arena, url, .{ .is_same_site = self.is_same_site, .is_top_level_navigation = true, .is_safe_method = self.method.isSafe() });
    if (cookies.len > 0) try headers.append(arena, .{ .name = "Cookie", .value = cookies });
    return headers.items;
}
