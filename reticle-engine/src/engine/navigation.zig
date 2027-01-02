const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const net_mod = @import("net");
const engine_mod = @import("../engine.zig");
const security_mod = @import("../security.zig");
const csp_mod = @import("csp.zig");
const document_load = @import("document_load.zig");
const fragment_mod = @import("fragment.zig");
const loads_mod = @import("loads.zig");
const options_mod = @import("options.zig");
const state_mod = @import("state.zig");
const submission_mod = @import("submission.zig");

const BrowserEngine = engine_mod.BrowserEngine;
const NavigationRequest = state_mod.NavigationRequest;
const SubmissionRecord = options_mod.SubmissionRecord;
const Type = dom_runtime_mod.documents.Type;
const isFragmentChange = fragment_mod.isFragmentChange;

/// Navigations that scripts may chain, for example pages that redirect while loading.
const max_chained_navigations: usize = 20;

pub fn lastNavigatedHref(self: *const BrowserEngine) ?[]const u8 {
    return self.state.last_navigated_href;
}

/// The navigation that the page asked for last and that no registered route answers, with its
/// fragment. The host has to load it. The caller owns the result. A new document drops it.
pub fn takeUnloadedNavigation(self: *BrowserEngine) ?SubmissionRecord {
    defer self.state.unloaded = null;
    return self.state.unloaded;
}

/// A host that loads something else than what it took, as when the user enters an address, calls this
/// before.
pub fn dropUnloadedNavigation(self: *BrowserEngine) void {
    if (self.state.unloaded) |*nav| nav.deinit(self.state.allocator);
    self.state.unloaded = null;
    if (self.state.unloaded_form) |sent| sent.destroy();
    self.state.unloaded_form = null;
}

/// Whether the host may follow a redirect to `url`, which is absolute, while it loads what
/// `takeUnloadedNavigation` gave. Where a form may go is for the page that has it, so this is only
/// good until the next document. `navigateHtmlWithHeaders` checks the document itself again.
pub fn allowsNavigationRedirect(self: *BrowserEngine, url: []const u8) !bool {
    if (!try csp_mod.allowsHop(self, null, "", url)) return false;
    return if (self.state.unloaded_form) |sent| sent.allowsHop(self, url) else true;
}

pub fn noteUnloadedNavigation(
    self: *BrowserEngine,
    method: dom_runtime_mod.forms.FormMethod,
    url: []const u8,
    body: []const u8,
    content_type: ?[]const u8,
) !void {
    const alloc = self.state.allocator;
    const url_copy = try alloc.dupe(u8, url);
    errdefer alloc.free(url_copy);
    const body_copy = try alloc.dupe(u8, body);
    errdefer alloc.free(body_copy);
    const type_copy: ?[]u8 = if (content_type) |ct| try alloc.dupe(u8, ct) else null;
    self.dropUnloadedNavigation();
    self.state.unloaded = .{ .method = method, .url = url_copy, .body = body_copy, .content_type = type_copy };
}

pub fn navigateHtml(self: *BrowserEngine, url: []const u8, html: []const u8) !void {
    return self.navigateHtmlWithHeaders(url, html, .{});
}

/// Fails when the document is the answer to a form of the page before, and its policies do not let the
/// form go to `url`. That page stays then.
pub fn navigateHtmlWithHeaders(
    self: *BrowserEngine,
    url: []const u8,
    html: []const u8,
    headers: security_mod.ResponseHeaders,
) !void {
    if (!try mayAnswerForm(self, url)) return error.CspBlocked;
    return openDocument(self, url, html, headers);
}

fn mayAnswerForm(self: *BrowserEngine, url: []const u8) !bool {
    const st = self.state;
    // Until the host has taken the form, what it loads is something else.
    if (st.unloaded != null) return true;
    const sent = st.unloaded_form orelse return true;
    if (std.mem.eql(u8, loads_mod.withoutFragment(url), loads_mod.withoutFragment(sent.url))) return true;
    if (try sent.allows(self, url)) return true;
    st.console.push(.err, "csp blocked form submission") catch {};
    return false;
}

/// Shows a document from wherever it came.
pub fn openDocument(
    self: *BrowserEngine,
    url: []const u8,
    html: []const u8,
    headers: security_mod.ResponseHeaders,
) !void {
    const st = self.state;
    try self.checkUrlAllowed(url);

    // Apply HTTP Set-Cookie headers before loading the document so inline scripts see them.
    for (headers.set_cookies) |sc| {
        _ = try st.cookies.setCookie(url, sc, st.epoch_s, true);
    }

    // Reserve history capacity and prepare snapshot before loading so OOM
    // cannot desync history_index from currentUrl().
    try st.history.ensureUnusedCapacity(st.allocator, 1);

    // The history owns the snapshots once they are in it.
    var in_history = false;
    const u_snap = try st.allocator.dupe(u8, url);
    errdefer if (!in_history) st.allocator.free(u_snap);
    const h_snap = try st.allocator.dupe(u8, html);
    errdefer if (!in_history) st.allocator.free(h_snap);
    const csp_snap: ?[]u8 = if (headers.content_security_policy) |c| try st.allocator.dupe(u8, c) else null;
    errdefer if (!in_history) if (csp_snap) |c| st.allocator.free(c);

    const kind: Type = .ofContentType(headers.content_type);
    st.devtools.response = headers;
    defer st.devtools.response = .{};
    try document_load.load(self, url, h_snap, kind, csp_snap, headers.encoding, if (kind == .html) h_snap else null);

    // Truncate any forward history when navigating to a new page.
    if (st.history_index) |idx| {
        var trim_idx = idx + 1;
        while (trim_idx < st.history.items.len) : (trim_idx += 1) {
            st.history.items[trim_idx].deinit(st.allocator);
        }
        st.history.items.len = idx + 1;
    }
    if (st.history.items.len >= st.options.limits.max_history) {
        st.history.items[0].deinit(st.allocator);
        _ = st.history.orderedRemove(0);
    }

    st.history.appendAssumeCapacity(.{
        .url = u_snap,
        .html = h_snap,
        .csp_header = csp_snap,
        .type = kind,
        .encoding = headers.encoding,
        .doc_id = st.current_doc_id,
        .state_json = null,
    });
    in_history = true;
    st.history_index = st.history.items.len - 1;
    try st.bridge.refreshHistoryObject();
    try self.scrollToFragment();
    try self.flushPendingNavigation();
}

pub fn queueNavigation(self: *BrowserEngine, nav: NavigationRequest) void {
    self.dropPendingNavigation();
    self.state.pending_nav = nav;
}

pub fn dropPendingNavigation(self: *BrowserEngine) void {
    const st = self.state;
    if (st.pending_nav) |nav| nav.deinit(st.allocator);
    st.pending_nav = null;
}

/// Runs the navigation that scripts asked for, then any that the new page asks for while it
/// loads. Must only be called when no script is running. Where a frame goes waits for the next tick.
pub fn flushPendingNavigation(self: *BrowserEngine) anyerror!void {
    const st = self.state;
    if (st.flushing_nav or !st.isPage()) return;
    st.flushing_nav = true;
    defer st.flushing_nav = false;

    var chained: usize = 0;
    while (st.pending_nav) |nav| : (chained += 1) {
        st.pending_nav = null;
        var is_taken = false;
        defer if (!is_taken) nav.deinit(st.allocator);
        if (chained >= max_chained_navigations) {
            st.console.push(.err, "navigation stopped: too many redirects") catch {};
            return;
        }
        switch (nav) {
            .reload => _ = try self.reload(),
            // back() followed by forward() stays here; go(0) would reload.
            .traverse => |delta| if (delta != 0) {
                _ = try self.go(delta);
            },
            .submission => |sent| {
                is_taken = true;
                try submission_mod.navigateSubmission(self, sent);
            },
            .location => |l| try navigateLocation(self, l.url, l.replace, l.from.?),
        }
    }
}

fn navigateLocation(self: *BrowserEngine, url: []const u8, is_replace: bool, source: loads_mod.From) !void {
    const st = self.state;
    if (isFragmentChange(st.current_url, url)) return self.navigateFragment(url, is_replace);
    const prev_idx = st.history_index;
    const navigated = try self.followHref(url, is_replace, source);
    if (navigated and is_replace and prev_idx != null and st.history.items.len >= 2) {
        const drop_idx = prev_idx.?;
        if (drop_idx < st.history.items.len - 1) {
            st.history.items[drop_idx].deinit(st.allocator);
            _ = st.history.orderedRemove(drop_idx);
            st.history_index = st.history.items.len - 1;
            try st.bridge.refreshHistoryObject();
        }
    }
}

/// Follows a link or `location` URL. Returns whether a new document was loaded.
pub fn followHref(self: *BrowserEngine, href_raw: []const u8, replace_fragment: bool, source: loads_mod.From) !bool {
    const st = self.state;
    const href = std.mem.trim(u8, href_raw, " \t\r\n");
    // Script URLs are not supported, and running one would not leave the document either.
    if (std.ascii.startsWithIgnoreCase(href, "javascript:")) return false;

    // Without its fragment, because that is how routes are registered.
    var owned: ?[]u8 = null;
    defer if (owned) |bytes| st.allocator.free(bytes);
    var resolved = href;
    var url = href;
    var normalized = false;
    if (net_mod.url.Url.parse(st.current_url)) |base| {
        if (net_mod.url.Url.resolveWithBaseHref(&base, null, href)) |u| {
            if (u.hrefAlloc(st.allocator, true)) |full| {
                owned = full;
                const s = loads_mod.withoutFragment(full);
                normalized = true;
                resolved = s;
                url = full;
                if (u.has_fragment) {
                    const current = try base.hrefAlloc(st.allocator, false);
                    defer st.allocator.free(current);
                    if (std.mem.eql(u8, s, current)) return self.followFragment(u.fragment_buf[0..u.fragment_len], replace_fragment);
                }
            } else |err| if (err == error.OutOfMemory) return error.OutOfMemory;
        } else |_| {}
    } else |_| {}
    if (std.mem.startsWith(u8, href, "#")) return self.followFragment(href[1..], replace_fragment);
    // Text that no parser has cleaned could end the request line it is later written into.
    if (!normalized) for (href) |c| if (c <= ' ' or c == 0x7f) {
        st.console.push(.err, "navigation stopped: invalid URL") catch {};
        return false;
    };

    try self.checkUrlAllowed(resolved);
    try self.noteFollowedHref(resolved);

    if (std.mem.eql(u8, resolved, "about:blank")) {
        try openDocument(self, resolved, "<!doctype html><html><head></head><body></body></html>", .{});
        return true;
    }
    const route = self.findRouteEntry(resolved) orelse self.findRouteEntry(href) orelse {
        try self.noteUnloadedNavigation(.GET, url, "", null);
        errdefer self.dropUnloadedNavigation();
        try st.unloaded.?.remember(st.allocator, source);
        return false;
    };
    try self.navigateMatchedRoute(url, route);
    return true;
}

pub fn noteFollowedHref(self: *BrowserEngine, url: []const u8) !void {
    const st = self.state;
    const copy = try st.allocator.dupe(u8, url);
    if (st.last_navigated_href) |old| st.allocator.free(old);
    st.last_navigated_href = copy;
}
