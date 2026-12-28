//! The cookies of a browser context for a client: `Storage.getCookies` and the like.

const std = @import("std");
const storage = @import("storage");
const message_mod = @import("message.zig");
const worker_mod = @import("worker.zig");

const Allocator = std.mem.Allocator;
const Id = message_mod.Id;
const Passed = worker_mod.Passed;
const Worker = worker_mod.Worker;

const Shown = struct {
    name: []const u8,
    value: []const u8,
    /// With a dot in front when other hosts get the cookie as well.
    domain: []const u8,
    path: []const u8,
    expires: i64,
    size: usize,
    httpOnly: bool,
    secure: bool,
    session: bool,
    sameSite: []const u8,
    priority: []const u8 = "Medium",
    sourceScheme: []const u8,
    sourcePort: i32 = -1,
};

/// As `Storage.setCookies` has it.
const Given = struct {
    name: []const u8,
    value: []const u8,
    url: ?[]const u8 = null,
    domain: ?[]const u8 = null,
    path: ?[]const u8 = null,
    secure: ?bool = null,
    httpOnly: bool = false,
    sameSite: ?[]const u8 = null,
    expires: ?f64 = null,
};

pub fn answer(worker: *Worker, passed: *const Passed) void {
    const gpa = worker.gpa;
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const to: ?*const Id = if (passed.session) |*id| id else null;
    const text = run(worker, arena_state.allocator(), passed, to) catch |err| switch (err) {
        error.OutOfMemory => return passed.client.close(),
        else => message_mod.failure(gpa, to, passed.message.id, .invalid_params, if (err == error.InvalidCookie) "Invalid cookie fields" else "Invalid parameters"),
    };
    passed.client.sendMade(text);
}

fn run(worker: *Worker, arena: Allocator, passed: *const Passed, to: ?*const Id) ![]u8 {
    const jar = &worker.context.cookies;
    const now = worker.nowSeconds();
    const id = passed.message.id;
    if (std.mem.eql(u8, passed.message.method, "Storage.getCookies")) {
        var shown: std.ArrayList(Shown) = .empty;
        for (jar.cookies.items) |*cookie| if (!cookie.isExpired(now)) try shown.append(arena, try showing(arena, cookie));
        return message_mod.answer(worker.gpa, to, id, .{ .cookies = shown.items });
    }
    if (std.mem.eql(u8, passed.message.method, "Storage.clearCookies")) {
        for (jar.cookies.items) |*cookie| cookie.deinit(jar.allocator);
        jar.cookies.clearRetainingCapacity();
        return message_mod.answer(worker.gpa, to, id, struct {}{});
    }
    const given = try std.json.parseFromSliceLeaky(struct { cookies: []const Given }, arena, passed.message.params, .{ .ignore_unknown_fields = true });
    for (given.cookies) |*cookie| try set(jar, arena, cookie, now);
    return message_mod.answer(worker.gpa, to, id, struct {}{});
}

fn showing(arena: Allocator, cookie: *const storage.cookie.Cookie) !Shown {
    return .{
        .name = cookie.name,
        .value = cookie.value,
        .domain = if (cookie.host_only) cookie.domain else try std.mem.concat(arena, u8, &.{ ".", cookie.domain }),
        .path = cookie.path,
        .expires = cookie.expires_epoch_s orelse -1,
        .size = cookie.name.len + cookie.value.len,
        .httpOnly = cookie.http_only,
        .secure = cookie.secure,
        .session = cookie.expires_epoch_s == null,
        .sameSite = switch (cookie.same_site) {
            .strict => "Strict",
            .lax => "Lax",
            .none => "None",
        },
        .sourceScheme = if (cookie.secure) "Secure" else "NonSecure",
    };
}

/// The cookie goes in as if its own server had sent it, so the rules of the jar hold for it.
fn set(jar: *storage.CookieJar, arena: Allocator, given: *const Given, now: i64) !void {
    for ([_][]const u8{ given.name, given.value, given.domain orelse "", given.path orelse "" }) |part| {
        if (std.mem.indexOfAny(u8, part, ";\r\n") != null) return error.InvalidCookie;
    }
    if (std.mem.indexOfScalar(u8, given.name, '=') != null) return error.InvalidCookie;
    var header: std.ArrayList(u8) = .empty;
    try header.print(arena, "{s}={s}", .{ given.name, given.value });
    const is_secure = given.secure orelse if (given.url) |url| std.ascii.startsWithIgnoreCase(url, "https:") else false;
    const url = if (given.domain) |domain| url: {
        const host = std.mem.trimStart(u8, domain, ".");
        if (host.len == 0 or std.mem.indexOfAny(u8, host, "/@?#\\") != null) return error.InvalidCookie;
        if (host.len != domain.len) try header.print(arena, "; Domain={s}", .{host});
        break :url try std.fmt.allocPrint(arena, "{s}://{s}/", .{ if (is_secure) "https" else "http", host });
    } else given.url orelse return error.InvalidCookie;
    if (given.path) |path| try header.print(arena, "; Path={s}", .{path});
    if (is_secure) try header.appendSlice(arena, "; Secure");
    if (given.httpOnly) try header.appendSlice(arena, "; HttpOnly");
    if (given.sameSite) |same_site| try header.print(arena, "; SameSite={s}", .{same_site});
    if (given.expires) |expires| if (expires >= 0) {
        try header.print(arena, "; Max-Age={d}", .{std.math.lossyCast(i64, @ceil(expires)) -| now});
    };
    switch (try jar.setCookie(url, header.items, now, true)) {
        .stored, .removed => {},
        else => return error.InvalidCookie,
    }
}
