//! Answers the engine's `Loader`: scripts, style sheets, images, frames and fonts of the page. The
//! engine decides what script may see of an answer; which server may be asked is decided here.

const std = @import("std");
const fetch = @import("fetch");
const net = @import("net");
const storage = @import("storage");
const intercept = @import("intercept.zig");
const net_errors = @import("net_errors.zig");
const engine_mod = @import("engine");
const headers_mod = @import("headers.zig");
const local_files = @import("local_files.zig");
const origins = @import("origins.zig");
const traffic_mod = @import("traffic.zig");
const Page = @import("page.zig").Page;

const loads = engine_mod.loads;
const Job = traffic_mod.Job;

pub const max_redirects = 20;

/// What a request is for, kept over its redirects.
pub const File = struct {
    /// Of the engine.
    id: u64,
    kind: loads.Kind,
    cors: loads.Cors,
    /// For clients of DevTools.
    place: engine_mod.devtools.Place,
    /// What the page asked for.
    asked: []const u8,
    redirects: u8 = 0,
    /// The document that asks.
    from: loads.From,
    /// The farthest of the page's server and those that redirected.
    space: net.policy.AddressSpace,
    /// Another server than the page's redirected to a third one, which is not told who asks.
    is_tainted: bool = false,
    /// A form in a frame can be sent with `POST`. Its body is that of the request.
    method: fetch.Method = .GET,
    content_type: ?[]const u8 = null,
};

pub fn load(ctx: ?*anyopaque, request: loads.Request) anyerror!loads.Reply {
    const page: *Page = @ptrCast(@alignCast(ctx.?));
    page.dropReply();
    const from = request.from.url;
    if (local_files.isFile(request.url)) return .{ .answer = try readFile(page, from, request.url) };
    if (!origins.isNetwork(request.url) or page.isLate()) return .failed;
    var job = try send(page, .{
        .id = request.id,
        .kind = request.kind,
        .cors = request.cors,
        .place = request.place,
        .asked = request.url,
        .from = request.from,
        .space = page.origins.spaceOf(from),
        .method = if (request.method == .POST) .POST else .GET,
        .content_type = request.content_type,
    }, request.url, request.body);
    if (!request.is_blocking) return .later;
    while (true) {
        const done = page.traffic.next(job, page.nextLook()) catch |err| {
            if (err != error.Held) return err;
            if (try page.waitForClient()) continue;
            return giveUp(page, job);
        } orelse {
            if (!page.isLate() and !page.isAskedToStop()) continue;
            return giveUp(page, job);
        };
        switch (try goOn(page, done, request.redirects)) {
            .again => |next| job = next,
            .failed => |text| return .{ .failed_as = text },
            .answer => |answer| {
                page.reply = .{ .job = done };
                return .{ .answer = answer };
            },
        }
    }
}

fn giveUp(page: *Page, job: *const Job) loads.Reply {
    page.traffic.cancel(Only{ .job = job });
    return .failed;
}

const Only = struct {
    job: *const Job,

    pub fn picks(self: Only, job: *const Job) bool {
        return job == self.job;
    }
};

/// What came for a request that the engine does not wait for.
pub fn deliver(page: *Page, job: *Job) !void {
    const id = job.request.purpose.file.id;
    switch (try goOn(page, job, null)) {
        .again => {},
        .failed => |text| try page.engine.failLoad(id, text),
        .answer => |answer| {
            defer page.traffic.release(job);
            try page.engine.finishLoad(id, answer);
        },
    }
}

/// A failure has one of Chrome's names.
const Next = union(enum) { again: *Job, failed: []const u8, answer: loads.Answer };

fn failed(err: anyerror) !Next {
    return if (err == error.OutOfMemory) err else .{ .failed = net_errors.nameOf(err) };
}

/// Takes `job`, except when there is an answer, which points into it. `redirects` is what the engine
/// gave while it waits.
fn goOn(page: *Page, job: *Job, redirects: ?loads.Redirects) !Next {
    var is_kept = false;
    defer if (!is_kept) page.traffic.release(job);
    const file = &job.request.purpose.file;
    if (job.download) |download| {
        is_kept = true;
        defer page.downloads.?.adopt(download, job);
        if (try sendsCredentials(job.arena.allocator(), file, job.request.url)) try page.keepCookies(job.request.url, &job.head, try isSameSite(job.arena.allocator(), file, job.request.url));
        return failed(error.IsDownload);
    }
    const response = if (job.result) |*response| response else |err| return failed(err);
    const arena = job.arena.allocator();
    if (try sendsCredentials(arena, file, job.request.url)) try page.keepCookies(job.request.url, &response.headers, try isSameSite(arena, file, job.request.url));

    if (redirectOf(response)) |location| {
        if (file.redirects >= max_redirects) return failed(error.TooManyRedirects);
        const url = resolve(arena, job.request.url, location) catch |err| return failed(err);
        if (!try if (redirects) |asked| asked.allows(url) else page.engine.allowsRedirect(file.id, url)) return failed(error.RedirectNotAllowed);
        var next = file.*;
        next.redirects += 1;
        next.space = job.farthest() orelse file.space;
        const own = try originOf(arena, file);
        const here = try headers_mod.originOf(arena, job.request.url);
        const there = try headers_mod.originOf(arena, url);
        if (!own.isSameOrigin(&here) and !here.isSameOrigin(&there)) next.is_tainted = true;
        if (!job.held.is_moved) try page.engine.noteLoadRedirect(file.id, file.kind, file.place, try intercept.redirectFrom(arena, job.request.url, response), url);
        // As for the document of the page.
        const becomes_get = next.method == .POST and switch (response.status) {
            301, 302, 303 => true,
            else => false,
        };
        if (becomes_get) next.method = .GET;
        return .{ .again = send(page, next, url, if (becomes_get) "" else job.request.body) catch |err| return failed(err) };
    }

    if (file.kind == .frame) if (page.downloads) |downloads| if (try traffic_mod.fileOf(job, response.status, &response.headers)) |saved| {
        downloads.save(saved, response.body) catch |err| return failed(err);
        return failed(error.IsDownload);
    };
    if (file.kind == .frame) try page.origins.note(page.host.gpa, job.request.url, job.farthest() orelse .public, .parse(response.headers.get("referrer-policy")));
    const headers = try arena.alloc(engine_mod.FetchHeader, response.headers.items.len);
    for (response.headers.items, headers) |given, *to| to.* = .{ .name = given.name, .value = given.value };
    is_kept = true;
    return .{ .answer = .{
        .status = response.status,
        .url = job.request.url,
        .headers = headers,
        .body = response.body,
    } };
}

/// The origin of the document that asks.
fn originOf(arena: std.mem.Allocator, file: *const File) !storage.Origin {
    return if (file.from.is_opaque) .initOpaque(arena) else headers_mod.originOf(arena, file.from.url);
}

/// Whether the server at `url` may know the user by cookies that are not for third parties.
fn isSameSite(arena: std.mem.Allocator, file: *const File, url: []const u8) !bool {
    return !file.from.is_cross_site and !file.from.is_opaque and try headers_mod.isSameSite(arena, file.from.url, url);
}

fn send(page: *Page, file: File, url: []const u8, body: []const u8) !*Job {
    const from = file.from.url;
    var arena_state: std.heap.ArenaAllocator = .init(page.host.gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var headers: std.ArrayList(fetch.Header) = .empty;
    try headers.append(arena, .{ .name = "Accept", .value = headers_mod.acceptOf(file.kind) });
    var buf: [net.url.max_url_bytes]u8 = undefined;
    const referrer = page.origins.referrerOf(from);
    if (try page.refererOf(arena, from, url, &buf)) |referer| try headers.append(arena, .{ .name = "Referer", .value = referer });
    if (body.len > 0) if (file.content_type) |kind| try headers.append(arena, .{ .name = "Content-Type", .value = kind });
    if (file.cors != .none or file.method == .POST) {
        const is_hidden = file.is_tainted or file.cors == .none and referrer == .no_referrer;
        const origin = if (is_hidden) "null" else try (try originOf(arena, &file)).serialize(arena);
        try headers.append(arena, .{ .name = "Origin", .value = origin });
    }
    const is_trusted = try sendsCredentials(arena, &file, url);
    if (is_trusted) {
        const cookies = try page.cookiesFor(arena, url, .{ .is_same_site = try isSameSite(arena, &file, url) });
        if (cookies.len > 0) try headers.append(arena, .{ .name = "Cookie", .value = cookies });
    }
    return page.traffic.send(.{
        .purpose = .{ .file = file },
        .document = page.engine.state.current_doc_id,
        .network_id = file.id,
        .place = file.place,
        .kind = loads.typeName(file.kind),
        .takes_login = is_trusted,
        .url = url,
        .method = file.method,
        .body = body,
        .headers = headers.items,
        .space = file.space,
    });
}

fn sendsCredentials(arena: std.mem.Allocator, file: *const File, url: []const u8) !bool {
    if (file.cors != .anonymous) return true;
    if (file.is_tainted) return false;
    const own = try originOf(arena, file);
    const other = try headers_mod.originOf(arena, url);
    return own.isSameOrigin(&other);
}

/// Where an answer redirects to, or null.
pub fn redirectOf(response: *const fetch.Response) ?[]const u8 {
    return switch (response.status) {
        301, 302, 303, 307, 308 => response.headers.get("location"),
        else => null,
    };
}

pub fn resolve(arena: std.mem.Allocator, base: []const u8, location: []const u8) ![]u8 {
    const buf = try arena.alloc(u8, net.url.max_url_bytes);
    const without_fragment = location[0 .. std.mem.indexOfScalar(u8, location, '#') orelse location.len];
    const url = try (try net.url.Url.parse(base)).resolve(without_fragment);
    return buf[0..(try url.formatHref(buf)).len];
}

fn readFile(page: *Page, from: []const u8, url: []const u8) !loads.Answer {
    const gpa = page.host.gpa;
    if (!local_files.isFile(from)) return error.AccessDenied;
    const path = try local_files.toPath(gpa, url);
    defer gpa.free(path);
    const body = try page.readFile(path, page.files_root orelse return error.AccessDenied);
    page.reply = .{ .file = .{ .body = body, .header = .{ .name = "content-type", .value = local_files.typeOf(path) } } };
    return .{ .body = body, .headers = (&page.reply.file.header)[0..1] };
}
