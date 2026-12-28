const std = @import("std");
const engine_mod = @import("../engine.zig");
const fetch_mod = @import("../fetch.zig");
const navigation_mod = @import("navigation.zig");
const security_mod = @import("../security.zig");
const state_mod = @import("state.zig");

const BrowserEngine = engine_mod.BrowserEngine;
const RouteEntry = state_mod.RouteEntry;

pub fn addRoute(self: *BrowserEngine, url: []const u8, html: []const u8) !void {
    return self.addRouteWithHeaders(url, html, .{});
}

pub fn addFetchRoute(self: *BrowserEngine, spec: fetch_mod.FetchRouteSpec) !void {
    try self.state.fetch.addRoute(spec);
}

/// The answer to what `EngineOptions.fetcher` was asked for; null when there is none. What follows
/// from it happens in the next tick. An answer that nothing waits for any more is dropped.
pub fn finishFetch(self: *BrowserEngine, id: u64, answer: ?fetch_mod.FetchAnswer) !void {
    for (self.state.bridge.shared.bridges.items) |bridge| {
        if (!bridge.dom.is_closed) try fetch_mod.finish(&engine_mod.EngineState.of(bridge).fetch, id, answer);
    }
}

/// As `finishFetch` without an answer. `text` is one of Chrome's names, such as
/// `net::ERR_CONNECTION_REFUSED`, and stays where it is.
pub fn failFetch(self: *BrowserEngine, id: u64, text: []const u8) void {
    for (self.state.bridge.shared.bridges.items) |bridge| {
        if (!bridge.dom.is_closed) fetch_mod.failWith(&engine_mod.EngineState.of(bridge).fetch, id, text);
    }
}

/// How many fetches of the page and its frames are not over.
pub fn openFetches(self: *const BrowserEngine) usize {
    var count: usize = 0;
    for (self.state.bridge.shared.bridges.items) |bridge| {
        if (bridge.dom.is_closed) continue;
        const fetch = &engine_mod.EngineState.of(bridge).fetch;
        count += fetch.open.items.len;
        for (fetch.in_flight.items) |*flight| count += @intFromBool(!flight.settled);
    }
    return count;
}

pub fn fetchLogs(self: *const BrowserEngine) []const fetch_mod.FetchLogEntry {
    return self.state.fetch.logs.items;
}

pub fn clearFetchLogs(self: *BrowserEngine) void {
    self.state.fetch.clearLogs();
}

pub fn addRouteWithHeaders(
    self: *BrowserEngine,
    url: []const u8,
    html: []const u8,
    headers: security_mod.ResponseHeaders,
) !void {
    const st = self.state;
    const alloc = st.allocator;

    const new_cookies = try dupeStringSlice(alloc, headers.set_cookies);
    errdefer freeStringSlice(alloc, new_cookies);
    const new_csp: ?[]u8 = if (headers.content_security_policy) |c| try alloc.dupe(u8, c) else null;
    errdefer if (new_csp) |c| alloc.free(c);

    for (st.routes.items) |*r| {
        if (std.mem.eql(u8, r.url, url)) {
            const new_html = try alloc.dupe(u8, html);
            alloc.free(r.html);
            r.html = new_html;
            freeStringSlice(alloc, r.set_cookies);
            r.set_cookies = new_cookies;
            if (r.csp_header) |old_c| alloc.free(old_c);
            r.csp_header = new_csp;
            r.content_type = .ofContentType(headers.content_type);
            return;
        }
    }
    if (st.routes.items.len >= st.options.limits.max_routes) return error.RouteLimitExceeded;
    const u_dup = try alloc.dupe(u8, url);
    errdefer alloc.free(u_dup);
    const h_dup = try alloc.dupe(u8, html);
    errdefer alloc.free(h_dup);
    try st.routes.append(alloc, .{
        .url = u_dup,
        .html = h_dup,
        .set_cookies = new_cookies,
        .csp_header = new_csp,
        .content_type = .ofContentType(headers.content_type),
    });
}

pub fn navigateMatchedRoute(self: *BrowserEngine, url: []const u8, route: *const RouteEntry) !void {
    const st = self.state;
    const u_copy = try st.allocator.dupe(u8, url);
    defer st.allocator.free(u_copy);
    const h_copy = try st.allocator.dupe(u8, route.html);
    defer st.allocator.free(h_copy);
    const csp_copy: ?[]u8 = if (route.csp_header) |c| try st.allocator.dupe(u8, c) else null;
    defer if (csp_copy) |c| st.allocator.free(c);
    const ck_copy = try dupeStringSlice(st.allocator, route.set_cookies);
    defer freeStringSlice(st.allocator, ck_copy);

    const ck_const = try st.allocator.alloc([]const u8, ck_copy.len);
    defer st.allocator.free(ck_const);
    for (ck_copy, 0..) |c, i| ck_const[i] = c;

    try navigation_mod.openDocument(self, u_copy, h_copy, .{
        .set_cookies = ck_const,
        .content_security_policy = csp_copy,
        .content_type = route.content_type.mime(),
    });
}

pub fn navigateToRoute(self: *BrowserEngine, url: []const u8) !bool {
    try self.checkUrlAllowed(url);
    if (std.mem.eql(u8, url, "about:blank")) {
        try navigation_mod.openDocument(self, url, "<!doctype html><html><head></head><body></body></html>", .{});
        return true;
    }
    const route = self.findRouteEntry(url) orelse return false;
    try self.navigateMatchedRoute(route.url, route);
    return true;
}

pub fn findRouteEntry(self: *const BrowserEngine, url: []const u8) ?*const RouteEntry {
    for (self.state.routes.items) |*r| {
        if (std.mem.eql(u8, r.url, url)) return r;
    }
    return null;
}

fn dupeStringSlice(allocator: std.mem.Allocator, items: []const []const u8) ![][]u8 {
    if (items.len == 0) return &.{};
    const out = try allocator.alloc([]u8, items.len);
    var filled: usize = 0;
    errdefer {
        for (out[0..filled]) |s| allocator.free(s);
        allocator.free(out);
    }
    for (items) |item| {
        out[filled] = try allocator.dupe(u8, item);
        filled += 1;
    }
    return out;
}

fn freeStringSlice(allocator: std.mem.Allocator, items: [][]u8) void {
    for (items) |s| allocator.free(s);
    if (items.len > 0) allocator.free(items);
}
