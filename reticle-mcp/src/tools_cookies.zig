const std = @import("std");
const turret = @import("turret");
const storage = @import("storage");
const state_mod = @import("state.zig");

const Allocator = std.mem.Allocator;
const Call = turret.registry.Call;
const Cookie = storage.cookie.Cookie;
const SecretHandle = turret.data.SecretHandle;

pub const Cookies = struct {
    pub const docs = .{ .list = "List the cookies of the current site, or `all`; a value is a secret that only forms.fill on that site takes" };

    const Listed = struct {
        name: []const u8,
        domain: []const u8,
        path: []const u8,
        /// Null when it is too short to be kept secret.
        value: ?SecretHandle,
        bytes: u32,
        http_only: bool,
        secure: bool,
        same_site: enum { strict, lax, none },
        /// Seconds since 1970, or null for the end of the session.
        expires: ?i64,
    };

    pub fn list(call: *Call, args: struct { all: bool = false }) ![]const Listed {
        const st = state_mod.stateOf(call);
        const tab = try state_mod.currentTab(call);
        const site = try hostOf(call.arena, tab.engine().currentUrl());
        var kept: turret.registry.Secrets = .init(st.gpa);
        errdefer kept.deinit();
        var out: std.ArrayList(Listed) = .empty;
        for (st.context.cookies.cookies.items) |*cookie| {
            if (cookie.isExpired(tab.engine().epochSeconds())) continue;
            const value: ?SecretHandle = kept.put(try nameOf(call.arena, cookie), cookie.value) catch |err| switch (err) {
                error.SecretTooShort => null,
                error.OutOfMemory => return err,
            };
            if (!args.all and !isFor(cookie, site)) continue;
            try out.append(call.arena, .{
                .name = cookie.name,
                .domain = cookie.domain,
                .path = cookie.path,
                .value = value,
                .bytes = std.math.lossyCast(u32, cookie.value.len),
                .http_only = cookie.http_only,
                .secure = cookie.secure,
                .same_site = switch (cookie.same_site) {
                    inline else => |same_site| @field(@FieldType(Listed, "same_site"), @tagName(same_site)),
                },
                .expires = cookie.expires_epoch_s,
            });
        }
        st.secrets.deinit();
        st.secrets = kept;
        return out.items;
    }
};

/// The value of a cookie for a field of a page that could read the cookie itself.
pub fn valueFor(call: *Call, tab: state_mod.Tab, handle: SecretHandle) ![]const u8 {
    const value = try call.secret(handle);
    const site = try hostOf(call.arena, tab.engine().currentUrl());
    for (state_mod.stateOf(call).context.cookies.cookies.items) |*cookie| {
        if (SecretHandle.fromName(try nameOf(call.arena, cookie)) != handle) continue;
        if (isFor(cookie, site) and !cookie.http_only) return value;
    }
    return call.raise(error.SecretNotForPage, "the page in this tab may not see this secret", .{});
}

fn nameOf(arena: Allocator, cookie: *const Cookie) ![]const u8 {
    return std.fmt.allocPrint(arena, "cookie {s} {s} {s}", .{ cookie.domain, cookie.path, cookie.name });
}

fn hostOf(arena: Allocator, url: []const u8) ![]const u8 {
    const parsed = storage.ParsedUrl.parse(arena, url) catch |err| return if (err == error.OutOfMemory) error.OutOfMemory else "";
    return parsed.host;
}

fn isFor(cookie: *const Cookie, site: []const u8) bool {
    if (site.len == 0) return false;
    if (cookie.host_only) return std.mem.eql(u8, site, cookie.domain);
    return storage.cookie.domainMatches(site, cookie.domain);
}
