const std = @import("std");
const dom = @import("dom.zig");
const events = @import("events.zig");
const forms = @import("forms.zig");
const net_mod = @import("net");

pub const SessionLimits = struct {
    dom: dom.Limits = .{},
    max_listeners: usize = 1_024,
    max_history: usize = 64,
    max_redirects: u8 = 10,
    max_subresources: usize = 256,
    max_timers: usize = 256,
    max_microtasks: usize = 256,
};

pub const SessionError = error{
    TooManyRedirects,
    RedirectMissingLocation,
    HistoryLimitExceeded,
    TimerLimitExceeded,
    MicrotaskLimitExceeded,
    NotFound,
    InvalidUrl,
    UnsupportedScheme,
    UrlTooLong,
    BufferTooSmall,
    OutOfMemory,
};

pub const FetchRequest = struct {
    method: net_mod.forms.FormMethod = .GET,
    url: []const u8,
    body: []const u8 = "",
    content_type: ?[]const u8 = null,
    referer: ?[]const u8 = null,
    cookie_header: ?[]const u8 = null,
};

pub const FetchResponse = struct {
    status: u16 = 200,
    body: []u8,
    content_type: ?[]u8 = null,
    location: ?[]u8 = null,
    set_cookie: ?[]u8 = null,
    cache_control: ?[]u8 = null,

    pub fn deinit(self: *FetchResponse, allocator: std.mem.Allocator) void {
        allocator.free(self.body);
        if (self.content_type) |v| allocator.free(v);
        if (self.location) |v| allocator.free(v);
        if (self.set_cookie) |v| allocator.free(v);
        if (self.cache_control) |v| allocator.free(v);
    }
};

pub const Fetcher = struct {
    ptr: *anyopaque,
    fetchFn: *const fn (ptr: *anyopaque, allocator: std.mem.Allocator, req: FetchRequest) anyerror!FetchResponse,

    pub fn fetch(self: Fetcher, allocator: std.mem.Allocator, req: FetchRequest) anyerror!FetchResponse {
        return self.fetchFn(self.ptr, allocator, req);
    }
};

pub const MockRoute = struct {
    method: ?net_mod.forms.FormMethod = null,
    url: []u8,
    status: u16 = 200,
    body: []u8,
    content_type: ?[]u8 = null,
    location: ?[]u8 = null,
    set_cookie: ?[]u8 = null,
    cache_control: ?[]u8 = null,

    pub fn deinit(self: *MockRoute, allocator: std.mem.Allocator) void {
        allocator.free(self.url);
        allocator.free(self.body);
        if (self.content_type) |v| allocator.free(v);
        if (self.location) |v| allocator.free(v);
        if (self.set_cookie) |v| allocator.free(v);
        if (self.cache_control) |v| allocator.free(v);
    }
};

pub const LoggedRequest = struct {
    method: net_mod.forms.FormMethod,
    url: []u8,
    body: []u8,
    referer: ?[]u8 = null,
    cookie_header: ?[]u8 = null,

    pub fn deinit(self: *LoggedRequest, allocator: std.mem.Allocator) void {
        allocator.free(self.url);
        allocator.free(self.body);
        if (self.referer) |v| allocator.free(v);
        if (self.cookie_header) |v| allocator.free(v);
    }
};

pub const MockFetcher = struct {
    allocator: std.mem.Allocator,
    routes: std.ArrayList(MockRoute) = .empty,
    log: std.ArrayList(LoggedRequest) = .empty,

    pub fn init(allocator: std.mem.Allocator) MockFetcher {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *MockFetcher) void {
        for (self.routes.items) |*r| r.deinit(self.allocator);
        self.routes.deinit(self.allocator);
        for (self.log.items) |*l| l.deinit(self.allocator);
        self.log.deinit(self.allocator);
    }

    pub const RouteSpec = struct {
        method: ?net_mod.forms.FormMethod = null,
        url: []const u8,
        status: u16 = 200,
        body: []const u8 = "",
        content_type: ?[]const u8 = null,
        location: ?[]const u8 = null,
        set_cookie: ?[]const u8 = null,
        cache_control: ?[]const u8 = null,
    };

    pub fn addRoute(self: *MockFetcher, spec: RouteSpec) !void {
        var r = MockRoute{
            .method = spec.method,
            .url = &.{},
            .status = spec.status,
            .body = &.{},
        };
        errdefer r.deinit(self.allocator);
        r.url = try self.allocator.dupe(u8, spec.url);
        r.body = try self.allocator.dupe(u8, spec.body);
        if (spec.content_type) |v| r.content_type = try self.allocator.dupe(u8, v);
        if (spec.location) |v| r.location = try self.allocator.dupe(u8, v);
        if (spec.set_cookie) |v| r.set_cookie = try self.allocator.dupe(u8, v);
        if (spec.cache_control) |v| r.cache_control = try self.allocator.dupe(u8, v);
        try self.routes.append(self.allocator, r);
    }

    pub fn fetcher(self: *MockFetcher) Fetcher {
        return .{
            .ptr = self,
            .fetchFn = fetchImpl,
        };
    }

    fn fetchImpl(ptr: *anyopaque, allocator: std.mem.Allocator, req: FetchRequest) anyerror!FetchResponse {
        const self: *MockFetcher = @ptrCast(@alignCast(ptr));

        {
            var entry = LoggedRequest{
                .method = req.method,
                .url = &.{},
                .body = &.{},
            };
            errdefer entry.deinit(self.allocator);
            entry.url = try self.allocator.dupe(u8, req.url);
            entry.body = try self.allocator.dupe(u8, req.body);
            if (req.referer) |r| entry.referer = try self.allocator.dupe(u8, r);
            if (req.cookie_header) |c| entry.cookie_header = try self.allocator.dupe(u8, c);
            try self.log.append(self.allocator, entry);
        }

        for (self.routes.items) |r| {
            if (r.method != null and r.method.? != req.method) continue;
            if (!std.mem.eql(u8, r.url, req.url)) continue;

            var resp = FetchResponse{
                .status = r.status,
                .body = try allocator.dupe(u8, r.body),
            };
            errdefer resp.deinit(allocator);
            if (r.content_type) |v| resp.content_type = try allocator.dupe(u8, v);
            if (r.location) |v| resp.location = try allocator.dupe(u8, v);
            if (r.set_cookie) |v| resp.set_cookie = try allocator.dupe(u8, v);
            if (r.cache_control) |v| resp.cache_control = try allocator.dupe(u8, v);
            return resp;
        }

        return .{
            .status = 404,
            .body = try allocator.dupe(u8, "Not Found"),
        };
    }
};

pub const SubresourceKind = enum {
    stylesheet,
    script,
    image,
};

pub const Subresource = struct {
    kind: SubresourceKind,
    node_id: dom.NodeId,
    resolved_url: []u8,
    status: u16 = 0,
    body: ?[]u8 = null,

    pub fn deinit(self: *Subresource, allocator: std.mem.Allocator) void {
        allocator.free(self.resolved_url);
        if (self.body) |b| allocator.free(b);
    }
};

pub const HistoryEntry = struct {
    url: []u8,
    state: ?[]u8 = null,

    pub fn deinit(self: *HistoryEntry, allocator: std.mem.Allocator) void {
        allocator.free(self.url);
        if (self.state) |s| allocator.free(s);
    }
};

pub const TaskFn = *const fn (ctx: ?*anyopaque, session: *PageSession) void;

const TimerEntry = struct {
    id: u32,
    due_ms: u64,
    callback: TaskFn,
    ctx: ?*anyopaque,
    cancelled: bool = false,
};

const MicrotaskEntry = struct {
    callback: TaskFn,
    ctx: ?*anyopaque,
};

pub const PageSession = struct {
    allocator: std.mem.Allocator,
    limits: SessionLimits,
    fetcher: Fetcher,
    doc: dom.Dom,
    events: events.EventDispatcher,
    cookies: net_mod.cookies.CookieJar,
    current_url: ?[]u8 = null,
    last_status: u16 = 0,
    history: std.ArrayList(HistoryEntry) = .empty,
    history_index: ?usize = null,
    subresources: std.ArrayList(Subresource) = .empty,
    now_ms: u64 = 0,
    next_timer_id: u32 = 1,
    timers: std.ArrayList(TimerEntry) = .empty,
    microtasks: std.ArrayList(MicrotaskEntry) = .empty,

    pub fn init(allocator: std.mem.Allocator, fetcher: Fetcher, limits: SessionLimits) !PageSession {
        var doc = try dom.Dom.initEmpty(allocator, limits.dom);
        errdefer doc.deinit();
        return .{
            .allocator = allocator,
            .limits = limits,
            .fetcher = fetcher,
            .doc = doc,
            .events = events.EventDispatcher.init(allocator, limits.max_listeners),
            .cookies = net_mod.cookies.CookieJar.init(),
        };
    }

    pub fn deinit(self: *PageSession) void {
        self.doc.deinit();
        self.events.deinit();
        if (self.current_url) |u| self.allocator.free(u);
        for (self.history.items) |*h| h.deinit(self.allocator);
        self.history.deinit(self.allocator);
        self.clearSubresources();
        self.subresources.deinit(self.allocator);
        self.timers.deinit(self.allocator);
        self.microtasks.deinit(self.allocator);
    }

    fn clearSubresources(self: *PageSession) void {
        for (self.subresources.items) |*sr| sr.deinit(self.allocator);
        self.subresources.clearRetainingCapacity();
    }

    pub fn baseHref(self: *const PageSession) ?[]const u8 {
        if (self.doc.root == dom.none) return null;
        return findBaseHref(&self.doc, self.doc.root, 0);
    }

    fn findBaseHref(doc: *const dom.Dom, cur: dom.NodeId, depth: usize) ?[]const u8 {
        if (depth > doc.limits.max_depth) return null;
        const n = doc.get(cur) orelse return null;
        if (n.kind == .element and std.mem.eql(u8, n.tag, "base")) {
            if (doc.getAttribute(cur, "href")) |h| {
                if (h.len > 0) return h;
            }
        }
        var child = n.first_child;
        while (child != dom.none) {
            if (findBaseHref(doc, child, depth + 1)) |found| return found;
            child = doc.nodes.at(child).next_sibling;
        }
        return null;
    }

    pub fn resolveUrl(self: *const PageSession, raw_ref: []const u8, out: []u8) ![]const u8 {
        return (try self.resolve(raw_ref)).formatHref(out);
    }

    fn resolve(self: *const PageSession, raw_ref: []const u8) !net_mod.url.Url {
        if (self.current_url) |cur_raw| {
            const doc_url = try net_mod.url.Url.parse(cur_raw);
            return net_mod.url.Url.resolveWithBaseHref(&doc_url, self.baseHref(), raw_ref);
        }
        return net_mod.url.Url.parse(raw_ref);
    }

    pub fn navigate(self: *PageSession, raw_url: []const u8) !u16 {
        const resolved = try (try self.resolve(raw_url)).hrefAlloc(self.allocator, false);
        defer self.allocator.free(resolved);
        return self.navigateInternal(.{ .method = .GET, .url = resolved }, true);
    }

    pub fn navigateRequest(self: *PageSession, req: FetchRequest) !u16 {
        return self.navigateInternal(req, true);
    }

    fn navigateInternal(self: *PageSession, initial_req: FetchRequest, record_history: bool) !u16 {
        var parsed_url = try net_mod.url.Url.parse(initial_req.url);
        var cur_url = try parsed_url.hrefAlloc(self.allocator, false);
        errdefer self.allocator.free(cur_url);

        var method = initial_req.method;
        var body = initial_req.body;
        var content_type = initial_req.content_type;

        var ref_buf: [net_mod.url.max_referer_bytes]u8 = undefined;
        var referer: ?[]const u8 = initial_req.referer;
        if (referer == null) {
            if (self.current_url) |prev_raw| {
                if (net_mod.url.Url.parse(prev_raw)) |prev_url| {
                    referer = net_mod.url.computeReferer(&prev_url, &parsed_url, &ref_buf) catch null;
                } else |_| {}
            }
        }

        var redirects: u8 = 0;
        while (true) {
            var cookie_buf: [1024]u8 = undefined;
            const now_sec: i64 = @intCast(self.now_ms / 1000);
            const is_https = parsed_url.scheme == .https;
            const cookie_hdr = self.cookies.buildCookieHeader(
                parsed_url.host(),
                parsed_url.path(),
                is_https,
                true,
                method == .GET,
                now_sec,
                &cookie_buf,
            );

            var resp = try self.fetcher.fetch(self.allocator, .{
                .method = method,
                .url = cur_url,
                .body = body,
                .content_type = content_type,
                .referer = referer,
                .cookie_header = if (cookie_hdr.len > 0) cookie_hdr else null,
            });
            defer resp.deinit(self.allocator);

            if (resp.set_cookie) |sc| {
                _ = self.cookies.storeSetCookie(parsed_url.host(), parsed_url.path(), is_https, sc, now_sec);
            }

            if (isRedirectStatus(resp.status)) {
                if (redirects >= self.limits.max_redirects) return error.TooManyRedirects;
                const loc = resp.location orelse return error.RedirectMissingLocation;
                const next_parsed = try parsed_url.resolve(loc);
                // The next query can borrow either Location or the previous URL.
                const next_url = try next_parsed.hrefAlloc(self.allocator, false);
                self.allocator.free(cur_url);
                cur_url = next_url;
                parsed_url = try net_mod.url.Url.parse(cur_url);
                if (resp.status == 303 or ((resp.status == 301 or resp.status == 302) and method == .POST)) {
                    method = .GET;
                    body = "";
                    content_type = null;
                }
                redirects += 1;
                continue;
            }

            // Load new document before mutating session state so OOM leaves session valid.
            var new_doc = try dom.Dom.loadHtml(self.allocator, resp.body, self.limits.dom);
            errdefer new_doc.deinit();

            if (record_history) {
                try self.pushHistoryEntry(cur_url, null);
            }

            self.doc.deinit();
            self.doc = new_doc;
            if (self.current_url) |old| self.allocator.free(old);
            self.current_url = cur_url;
            self.last_status = resp.status;
            self.events.clear();
            self.clearSubresources();
            self.timers.clearRetainingCapacity();
            self.microtasks.clearRetainingCapacity();
            return resp.status;
        }
    }

    fn pushHistoryEntry(self: *PageSession, url: []const u8, state: ?[]const u8) !void {
        // Truncate forward stack when navigating from a non-tip position.
        if (self.history_index) |idx| {
            var drop = idx + 1;
            while (drop < self.history.items.len) : (drop += 1) {
                self.history.items[drop].deinit(self.allocator);
            }
            self.history.items.len = idx + 1;
        }

        if (self.history.items.len >= self.limits.max_history) {
            self.history.items[0].deinit(self.allocator);
            _ = self.history.orderedRemove(0);
            if (self.history_index) |idx| {
                self.history_index = if (idx > 0) idx - 1 else 0;
            }
        }

        var entry = HistoryEntry{
            .url = try self.allocator.dupe(u8, url),
        };
        errdefer entry.deinit(self.allocator);
        if (state) |s| entry.state = try self.allocator.dupe(u8, s);

        try self.history.append(self.allocator, entry);
        self.history_index = self.history.items.len - 1;
    }

    pub fn canGoBack(self: *const PageSession) bool {
        return (self.history_index orelse 0) > 0;
    }

    pub fn canGoForward(self: *const PageSession) bool {
        const idx = self.history_index orelse return false;
        return idx + 1 < self.history.items.len;
    }

    pub fn back(self: *PageSession) !bool {
        if (!self.canGoBack()) return false;
        const target_idx = self.history_index.? - 1;
        const url_copy = try self.allocator.dupe(u8, self.history.items[target_idx].url);
        defer self.allocator.free(url_copy);
        _ = try self.navigateInternal(.{ .method = .GET, .url = url_copy }, false);
        self.history_index = target_idx;
        return true;
    }

    pub fn forward(self: *PageSession) !bool {
        if (!self.canGoForward()) return false;
        const target_idx = self.history_index.? + 1;
        const url_copy = try self.allocator.dupe(u8, self.history.items[target_idx].url);
        defer self.allocator.free(url_copy);
        _ = try self.navigateInternal(.{ .method = .GET, .url = url_copy }, false);
        self.history_index = target_idx;
        return true;
    }

    pub fn pushState(self: *PageSession, state: ?[]const u8, raw_url: []const u8) !void {
        const resolved = try (try self.resolve(raw_url)).hrefAlloc(self.allocator, false);
        errdefer self.allocator.free(resolved);

        try self.pushHistoryEntry(resolved, state);
        if (self.current_url) |old| self.allocator.free(old);
        self.current_url = resolved;
    }

    pub fn replaceState(self: *PageSession, state: ?[]const u8, raw_url: []const u8) !void {
        const resolved = try (try self.resolve(raw_url)).hrefAlloc(self.allocator, false);
        errdefer self.allocator.free(resolved);

        if (self.history_index) |idx| {
            var next = HistoryEntry{
                .url = try self.allocator.dupe(u8, resolved),
            };
            errdefer next.deinit(self.allocator);
            if (state) |s| next.state = try self.allocator.dupe(u8, s);
            self.history.items[idx].deinit(self.allocator);
            self.history.items[idx] = next;
        } else {
            try self.pushHistoryEntry(resolved, state);
        }

        if (self.current_url) |old| self.allocator.free(old);
        self.current_url = resolved;
    }

    pub fn discoverSubresources(self: *PageSession) !usize {
        self.clearSubresources();
        if (self.doc.root == dom.none or self.current_url == null) return 0;

        const doc_url = try net_mod.url.Url.parse(self.current_url.?);
        const base = self.baseHref();
        try self.collectSubresources(self.doc.root, &doc_url, base, 0);
        return self.subresources.items.len;
    }

    fn collectSubresources(
        self: *PageSession,
        cur: dom.NodeId,
        doc_url: *const net_mod.url.Url,
        base: ?[]const u8,
        depth: usize,
    ) !void {
        if (depth > self.doc.limits.max_depth or self.subresources.items.len >= self.limits.max_subresources) return;
        const n = self.doc.get(cur) orelse return;
        if (n.kind == .element) {
            var kind_opt: ?SubresourceKind = null;
            var raw_ref_opt: ?[]const u8 = null;

            if (std.mem.eql(u8, n.tag, "link")) {
                if (self.doc.getAttribute(cur, "rel")) |rel| {
                    if (std.ascii.eqlIgnoreCase(std.mem.trim(u8, rel, " \t\n\r"), "stylesheet")) {
                        raw_ref_opt = self.doc.getAttribute(cur, "href");
                        kind_opt = .stylesheet;
                    }
                }
            } else if (std.mem.eql(u8, n.tag, "script")) {
                raw_ref_opt = self.doc.getAttribute(cur, "src");
                kind_opt = .script;
            } else if (std.mem.eql(u8, n.tag, "img")) {
                raw_ref_opt = self.doc.getAttribute(cur, "src");
                kind_opt = .image;
            }

            if (kind_opt) |kind| {
                if (raw_ref_opt) |raw_ref| {
                    if (raw_ref.len > 0) {
                        if (net_mod.url.Url.resolveWithBaseHref(doc_url, base, raw_ref)) |resolved| {
                            if (resolved.hrefAlloc(self.allocator, false)) |dup| {
                                errdefer self.allocator.free(dup);
                                try self.subresources.append(self.allocator, .{
                                    .kind = kind,
                                    .node_id = cur,
                                    .resolved_url = dup,
                                });
                            } else |err| if (err == error.OutOfMemory) return error.OutOfMemory;
                        } else |_| {}
                    }
                }
            }
        }

        var child = n.first_child;
        while (child != dom.none) {
            try self.collectSubresources(child, doc_url, base, depth + 1);
            child = self.doc.nodes.at(child).next_sibling;
        }
    }

    pub fn fetchSubresources(self: *PageSession) !usize {
        if (self.subresources.items.len == 0) {
            _ = try self.discoverSubresources();
        }
        var fetched: usize = 0;
        const now_sec: i64 = @intCast(self.now_ms / 1000);
        const doc_url_opt: ?net_mod.url.Url = if (self.current_url) |u| net_mod.url.Url.parse(u) catch null else null;

        for (self.subresources.items) |*sr| {
            var ref_buf: [net_mod.url.max_referer_bytes]u8 = undefined;
            var cookie_buf: [1024]u8 = undefined;
            var referer: ?[]const u8 = null;
            var cookie_hdr: ?[]const u8 = null;

            if (net_mod.url.Url.parse(sr.resolved_url)) |sr_url| {
                if (doc_url_opt) |du| {
                    referer = net_mod.url.computeReferer(&du, &sr_url, &ref_buf) catch null;
                }
                const ch = self.cookies.buildCookieHeader(
                    sr_url.host(),
                    sr_url.path(),
                    sr_url.scheme == .https,
                    doc_url_opt != null and doc_url_opt.?.sameOrigin(&sr_url),
                    false,
                    now_sec,
                    &cookie_buf,
                );
                if (ch.len > 0) cookie_hdr = ch;
            } else |_| {}

            var resp = try self.fetcher.fetch(self.allocator, .{
                .method = .GET,
                .url = sr.resolved_url,
                .referer = referer,
                .cookie_header = cookie_hdr,
            });
            errdefer resp.deinit(self.allocator);

            const body_dup = try self.allocator.dupe(u8, resp.body);
            if (sr.body) |old| self.allocator.free(old);
            sr.body = body_dup;
            sr.status = resp.status;
            resp.deinit(self.allocator);
            fetched += 1;
        }
        return fetched;
    }

    pub fn submitForm(self: *PageSession, form_id: dom.NodeId, submitter_id: ?dom.NodeId) !?u16 {
        var ev = events.Event{ .type_name = "submit", .bubbles = true, .cancelable = true, .is_trusted = true };
        const proceed = try self.events.dispatch(&self.doc, form_id, &ev);
        if (!proceed) return null;

        const doc_url = self.current_url orelse return error.InvalidUrl;
        var req = try forms.buildSubmission(
            self.allocator,
            &self.doc,
            form_id,
            submitter_id,
            doc_url,
            self.baseHref(),
        );
        defer req.deinit(self.allocator);

        return try self.navigateRequest(.{
            .method = req.method,
            .url = req.url,
            .body = req.body,
            .content_type = req.content_type,
            .referer = req.referer,
        });
    }

    pub fn setTimeout(self: *PageSession, delay_ms: u64, callback: TaskFn, ctx: ?*anyopaque) SessionError!u32 {
        var active: usize = 0;
        for (self.timers.items) |t| {
            if (!t.cancelled) active += 1;
        }
        if (active >= self.limits.max_timers) return error.TimerLimitExceeded;

        const id = self.next_timer_id;
        self.next_timer_id +%= 1;
        try self.timers.append(self.allocator, .{
            .id = id,
            .due_ms = self.now_ms +| delay_ms,
            .callback = callback,
            .ctx = ctx,
        });
        return id;
    }

    pub fn clearTimeout(self: *PageSession, timer_id: u32) bool {
        for (self.timers.items) |*t| {
            if (t.id == timer_id and !t.cancelled) {
                t.cancelled = true;
                return true;
            }
        }
        return false;
    }

    pub fn queueMicrotask(self: *PageSession, callback: TaskFn, ctx: ?*anyopaque) SessionError!void {
        if (self.microtasks.items.len >= self.limits.max_microtasks) return error.MicrotaskLimitExceeded;
        try self.microtasks.append(self.allocator, .{
            .callback = callback,
            .ctx = ctx,
        });
    }

    pub fn focus(self: *PageSession, node_id: dom.NodeId) anyerror!bool {
        return self.doc.focusWithEvents(node_id, &self.events);
    }

    pub fn blur(self: *PageSession) anyerror!bool {
        return self.doc.blurWithEvents(&self.events);
    }

    pub fn drainMicrotasks(self: *PageSession) usize {
        var ran: usize = 0;
        while (ran < self.limits.max_microtasks) {
            if (self.microtasks.items.len > 0) {
                const task = self.microtasks.orderedRemove(0);
                task.callback(task.ctx, self);
                ran += 1;
                continue;
            }
            if (self.doc.hasPendingMutationRecords()) {
                const delivered = self.doc.deliverMutationRecords();
                if (delivered == 0) break;
                ran += delivered;
                continue;
            }
            break;
        }
        return ran;
    }

    /// Advances the virtual clock by `delta_ms`, draining microtasks before and after each due timer.
    /// Returns the total number of callbacks (microtasks + timers) executed.
    pub fn tick(self: *PageSession, delta_ms: u64) usize {
        const target_ms = self.now_ms +| delta_ms;
        var executed: usize = self.drainMicrotasks();

        var guard: usize = 0;
        while (guard < self.limits.max_timers * 2) : (guard += 1) {
            var best_idx: ?usize = null;
            for (self.timers.items, 0..) |t, idx| {
                if (t.cancelled or t.due_ms > target_ms) continue;
                if (best_idx) |bi| {
                    const b = self.timers.items[bi];
                    if (t.due_ms < b.due_ms or (t.due_ms == b.due_ms and t.id < b.id)) {
                        best_idx = idx;
                    }
                } else {
                    best_idx = idx;
                }
            }

            const idx = best_idx orelse break;
            const entry = self.timers.orderedRemove(idx);
            if (entry.due_ms > self.now_ms) {
                self.now_ms = entry.due_ms;
            }
            entry.callback(entry.ctx, self);
            executed += 1;
            executed += self.drainMicrotasks();
        }

        self.now_ms = target_ms;
        // Compact cancelled timers.
        var w: usize = 0;
        for (self.timers.items) |t| {
            if (!t.cancelled) {
                self.timers.items[w] = t;
                w += 1;
            }
        }
        self.timers.items.len = w;
        return executed;
    }
};

fn isRedirectStatus(status: u16) bool {
    return status == 301 or status == 302 or status == 303 or status == 307 or status == 308;
}

test "fragment redirect retains the previous response's long query" {
    const location = "/a?" ++ @as([640]u8, @splat('q'));
    const expected = "https://example.test" ++ location;
    const Server = struct {
        count: usize = 0,
        fn fetch(ptr: *anyopaque, a: std.mem.Allocator, req: FetchRequest) anyerror!FetchResponse {
            const server: *@This() = @ptrCast(@alignCast(ptr));
            server.count += 1;
            if (server.count > 1) try std.testing.expectEqualStrings(expected, req.url);
            if (server.count == 3) return .{ .body = try a.dupe(u8, "<p>done</p>") };
            return .{ .status = 302, .body = &.{}, .location = try a.dupe(u8, if (server.count == 1) location else "#x") };
        }
    };
    var server: Server = .{};
    var session = try PageSession.init(std.testing.allocator, .{ .ptr = &server, .fetchFn = Server.fetch }, .{});
    defer session.deinit();
    try std.testing.expectEqual(200, try session.navigate("https://example.test/"));
    try std.testing.expectEqualStrings(expected, session.current_url.?);
}
