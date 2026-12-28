//! What a client does to the cookies of the profile. It may do what a server may, also with those that
//! script does not see.

const std = @import("std");
const storage_mod = @import("storage");
const EngineState = @import("../engine/state.zig").EngineState;
const Request = @import("request.zig").Request;

const Allocator = std.mem.Allocator;
const Cookie = storage_mod.cookie.Cookie;

const bad_fields = "Invalid cookie fields";

/// What a client says of a cookie.
const Wanted = struct {
    name: []const u8,
    value: []const u8 = "",
    url: ?[]const u8 = null,
    domain: ?[]const u8 = null,
    path: ?[]const u8 = null,
    secure: ?bool = null,
    httpOnly: bool = false,
    sameSite: ?enum { Strict, Lax, None } = null,
    /// In seconds. The protocol has -1 for the end of the session.
    expires: ?f64 = null,

    /// Null when it is not a cookie at all.
    fn of(arena: Allocator, from: std.json.Value) !?Wanted {
        const out = std.json.parseFromValueLeaky(Wanted, arena, from, .{ .ignore_unknown_fields = true }) catch |err| {
            return if (err == error.OutOfMemory) error.OutOfMemory else null;
        };
        // They would be read as the end of a field.
        for ([_]?[]const u8{ out.name, out.value, out.domain, out.path }) |part| {
            if (std.mem.indexOfAny(u8, part orelse continue, ";\r\n") != null) return null;
        }
        if (std.mem.indexOfAny(u8, out.domain orelse "", "/@?#\\") != null) return null;
        return if (std.mem.indexOfScalar(u8, out.name, '=') == null) out else null;
    }

    /// The address that it is as if it came from. As in Chrome, a domain that begins with a dot is
    /// for its subdomains too.
    fn source(self: *const Wanted, arena: Allocator) !?[]const u8 {
        const domain = self.domain orelse "";
        if (domain.len == 0) return self.url;
        const host = if (domain[0] == '.') domain[1..] else domain;
        return try std.fmt.allocPrint(arena, "{s}://{s}/", .{ if (self.isSecure()) "https" else "http", host });
    }

    fn isSecure(self: *const Wanted) bool {
        return self.secure orelse if (self.url) |url| std.ascii.startsWithIgnoreCase(url, "https:") else false;
    }

    fn store(self: *const Wanted, arena: Allocator, st: *EngineState) !bool {
        const from = try self.source(arena) orelse return false;
        var text: std.ArrayList(u8) = .empty;
        try text.print(arena, "{s}={s}", .{ self.name, self.value });
        if (self.domain) |domain| if (domain.len > 0 and domain[0] == '.') try text.print(arena, ";domain={s}", .{domain});
        if (self.path) |path| try text.print(arena, ";path={s}", .{path});
        if (self.isSecure()) try text.appendSlice(arena, ";secure");
        if (self.httpOnly) try text.appendSlice(arena, ";httponly");
        if (self.sameSite) |rule| try text.print(arena, ";samesite={t}", .{rule});
        if (self.expires) |at| if (at >= 0) try text.print(arena, ";max-age={d}", .{std.math.lossyCast(i64, @ceil(at)) -| st.epoch_s});
        return switch (try st.cookies.setCookie(from, text.items, st.epoch_s, true)) {
            .stored, .removed => true,
            else => false,
        };
    }
};

pub fn set(it: Request) ![]u8 {
    var arena: std.heap.ArenaAllocator = .init(it.allocator);
    defer arena.deinit();
    const given: std.json.Value = .{ .object = it.params orelse return it.invalid(bad_fields) };
    const wanted = try Wanted.of(arena.allocator(), given) orelse return it.invalid(bad_fields);
    if (wanted.url == null and wanted.domain == null) return it.invalid("At least one of the url and domain needs to be specified");
    if (!try wanted.store(arena.allocator(), it.engine.state)) return it.invalid(bad_fields);
    return it.answer(.{ .success = true });
}

/// Those before one that is wrong stay.
pub fn setAll(it: Request) ![]u8 {
    var arena: std.heap.ArenaAllocator = .init(it.allocator);
    defer arena.deinit();
    const list = if (it.params) |params| params.get("cookies") orelse .null else .null;
    if (list != .array) return it.invalid("cookies: an array is required");
    for (list.array.items) |given| {
        const wanted = try Wanted.of(arena.allocator(), given) orelse return it.invalid(bad_fields);
        if (!try wanted.store(arena.allocator(), it.engine.state)) return it.invalid(bad_fields);
        _ = arena.reset(.retain_capacity);
    }
    return it.done();
}

pub fn delete(it: Request) ![]u8 {
    const st = it.engine.state;
    const name = it.string("name") orelse return it.invalid("name: a string is required");
    const path = it.string("path");
    var domain = it.string("domain");
    var parsed: ?storage_mod.ParsedUrl = null;
    defer if (parsed) |*url| url.deinit(it.allocator);
    if (domain == null) {
        const url = it.string("url") orelse return it.invalid("At least one of the url and domain needs to be specified");
        parsed = storage_mod.ParsedUrl.parse(it.allocator, url) catch |err| return if (err == error.OutOfMemory) err else it.invalid("url: not an address");
        domain = parsed.?.host;
    }
    const host = std.mem.trimStart(u8, domain.?, ".");
    const cookies = &st.cookies.cookies;
    var i = cookies.items.len;
    while (i > 0) {
        i -= 1;
        const cookie = &cookies.items[i];
        if (!std.mem.eql(u8, cookie.name, name) or !isFor(cookie, host)) continue;
        if (path) |wanted| if (!std.mem.eql(u8, cookie.path, wanted)) continue;
        cookie.deinit(st.cookies.allocator);
        _ = cookies.orderedRemove(i);
    }
    return it.done();
}

fn isFor(cookie: *const Cookie, host: []const u8) bool {
    if (std.ascii.eqlIgnoreCase(cookie.domain, host)) return true;
    return !cookie.host_only and storage_mod.cookie.domainMatches(host, cookie.domain);
}

pub fn clear(it: Request) ![]u8 {
    const jar = it.engine.state.cookies;
    for (jar.cookies.items) |*cookie| cookie.deinit(jar.allocator);
    jar.cookies.clearRetainingCapacity();
    return it.done();
}
