const std = @import("std");
const dom_runtime_v2 = @import("dom_runtime_v2");
const render_v2 = @import("render_v2");
const js_v2 = @import("js_v2");
const html_v2 = @import("html_v2");
const css_v2 = @import("css_v2");
const layout_v2 = @import("layout_v2");
const net_v1 = @import("net_v1");

const console_mod = @import("console.zig");
const timers_mod = @import("timers.zig");
const bridge_mod = @import("bridge.zig");

const Dom = dom_runtime_v2.Dom;
const NodeId = dom_runtime_v2.NodeId;
const none = dom_runtime_v2.none;

pub const max_viewport_dim: u32 = render_v2.pipeline.max_viewport_dim;
pub const max_serialize_bytes: usize = 4 * 1024 * 1024;
pub const max_scripts_per_page: usize = 128;

pub const EngineLimits = struct {
    dom: dom_runtime_v2.Limits = .{},
    js: js_v2.Limits = .{},
    max_listeners: usize = 1024,
    max_wrappers: usize = 4096,
    max_history: usize = 64,
    max_routes: usize = 128,
    max_console_entries: usize = 256,
    max_console_message_bytes: usize = 2048,
    max_timers: usize = 256,
    max_timer_fires_per_tick: usize = 128,
};

pub const EngineOptions = struct {
    viewport_width: u32 = 800,
    viewport_height: u32 = 600,
    background: layout_v2.Color = layout_v2.Color.white,
    color_scheme: css_v2.ColorScheme = .light,
    font_bytes: ?[]const u8 = null,
    resources: []const render_v2.ResourceEntry = &.{},
    external_stylesheets: []const []const u8 = &.{},
    limits: EngineLimits = .{},
};

pub const EngineError = error{
    InvalidViewport,
    RouteLimitExceeded,
    HistoryLimitExceeded,
    SerializeLimitExceeded,
    FormNotFound,
    NoFocusedInput,
    OutOfMemory,
};

pub const ClickResult = struct {
    hit: bool = false,
    dom_node: NodeId = none,
    default_prevented: bool = false,
    focused_node: NodeId = none,
    navigated: bool = false,
    submitted: bool = false,
};

pub const SubmissionRecord = struct {
    method: dom_runtime_v2.forms.FormMethod,
    url: []u8,
    body: []u8,

    pub fn deinit(self: *SubmissionRecord, allocator: std.mem.Allocator) void {
        allocator.free(self.url);
        allocator.free(self.body);
    }
};

pub const DomSummary = struct {
    node_count: usize,
    element_count: usize,
    script_count: usize,
    console_entries: usize,
    active_timers: usize,
    history_len: usize,
    history_index: ?usize,
};

const HistorySnapshot = struct {
    url: []u8,
    html: []u8,

    fn deinit(self: *HistorySnapshot, allocator: std.mem.Allocator) void {
        allocator.free(self.url);
        allocator.free(self.html);
    }
};

const RouteEntry = struct {
    url: []u8,
    html: []u8,

    fn deinit(self: *RouteEntry, allocator: std.mem.Allocator) void {
        allocator.free(self.url);
        allocator.free(self.html);
    }
};

/// Heap-allocated inner state so host pointers inside JS closures and DOM
/// event listeners remain permanently valid even if `BrowserEngine` is moved.
const EngineState = struct {
    allocator: std.mem.Allocator,
    options: EngineOptions,
    dom: Dom,
    events: dom_runtime_v2.EventDispatcher,
    console: console_mod.ConsoleRing,
    timers: timers_mod.TimerQueue,
    js: js_v2.Engine,
    bridge: bridge_mod.Bridge,
    cached_page: ?render_v2.PageContext = null,
    rendered_generation: u64 = 0,
    layout_dirty: bool = true,
    scroll_x: f32 = 0,
    scroll_y: f32 = 0,
    focused_node: NodeId = none,
    current_url: []u8,
    history: std.ArrayList(HistorySnapshot) = .empty,
    history_index: ?usize = null,
    routes: std.ArrayList(RouteEntry) = .empty,
    last_submission: ?SubmissionRecord = null,
    last_navigated_href: ?[]u8 = null,
    layout_rebuilds: u64 = 0,
};

pub const BrowserEngine = struct {
    state: *EngineState,

    pub fn init(allocator: std.mem.Allocator, options: EngineOptions) !BrowserEngine {
        if (options.viewport_width == 0 or options.viewport_height == 0 or
            options.viewport_width > max_viewport_dim or options.viewport_height > max_viewport_dim)
        {
            return error.InvalidViewport;
        }

        const st = try allocator.create(EngineState);
        errdefer allocator.destroy(st);

        var dom_tree = try Dom.initEmpty(allocator, options.limits.dom);
        errdefer dom_tree.deinit();

        var events = dom_runtime_v2.EventDispatcher.init(allocator, options.limits.max_listeners);
        errdefer events.deinit();

        var console = try console_mod.ConsoleRing.init(
            allocator,
            options.limits.max_console_entries,
            options.limits.max_console_message_bytes,
        );
        errdefer console.deinit();

        var timers = timers_mod.TimerQueue.init(
            allocator,
            options.limits.max_timers,
            options.limits.max_timer_fires_per_tick,
        );
        errdefer timers.deinit();

        var js = try js_v2.Engine.init(allocator, options.limits.js);
        errdefer js.deinit();

        const init_url = try allocator.dupe(u8, "about:blank");
        errdefer allocator.free(init_url);

        st.* = .{
            .allocator = allocator,
            .options = options,
            .dom = dom_tree,
            .events = events,
            .console = console,
            .timers = timers,
            .js = js,
            .bridge = undefined,
            .current_url = init_url,
        };

        st.bridge = try bridge_mod.Bridge.init(
            allocator,
            &st.dom,
            &st.events,
            &st.console,
            &st.timers,
            &st.js,
            options.limits.max_wrappers,
            options.limits.max_listeners,
        );
        errdefer st.bridge.deinit();

        try st.bridge.install();
        return .{ .state = st };
    }

    pub fn deinit(self: *BrowserEngine) void {
        const st = self.state;
        const alloc = st.allocator;
        if (st.cached_page) |*p| p.deinit();
        st.bridge.deinit();
        st.js.deinit();
        st.timers.deinit();
        st.console.deinit();
        st.events.deinit();
        st.dom.deinit();
        alloc.free(st.current_url);
        for (st.history.items) |*h| h.deinit(alloc);
        st.history.deinit(alloc);
        for (st.routes.items) |*r| r.deinit(alloc);
        st.routes.deinit(alloc);
        if (st.last_submission) |*sub| sub.deinit(alloc);
        if (st.last_navigated_href) |href| alloc.free(href);
        alloc.destroy(st);
        self.* = undefined;
    }

    pub fn dom(self: *BrowserEngine) *Dom {
        return &self.state.dom;
    }

    pub fn consoleRing(self: *const BrowserEngine) *const console_mod.ConsoleRing {
        return &self.state.console;
    }

    pub fn clearConsole(self: *BrowserEngine) void {
        self.state.console.clear();
    }

    pub fn currentUrl(self: *const BrowserEngine) []const u8 {
        return self.state.current_url;
    }

    pub fn lastSubmission(self: *const BrowserEngine) ?*const SubmissionRecord {
        if (self.state.last_submission) |*s| return s;
        return null;
    }

    pub fn lastNavigatedHref(self: *const BrowserEngine) ?[]const u8 {
        return self.state.last_navigated_href;
    }

    pub fn layoutRebuildCount(self: *const BrowserEngine) u64 {
        return self.state.layout_rebuilds;
    }

    pub fn titleAlloc(self: *BrowserEngine, allocator: std.mem.Allocator) ![]u8 {
        try self.state.bridge.syncWrappersToDom();
        const t = try self.state.bridge.readDomTitleAlloc();
        if (allocator.ptr == self.state.allocator.ptr) return t;
        defer self.state.allocator.free(t);
        return allocator.dupe(u8, t);
    }

    pub fn addRoute(self: *BrowserEngine, url: []const u8, html: []const u8) !void {
        const st = self.state;
        for (st.routes.items) |*r| {
            if (std.mem.eql(u8, r.url, url)) {
                const new_html = try st.allocator.dupe(u8, html);
                st.allocator.free(r.html);
                r.html = new_html;
                return;
            }
        }
        if (st.routes.items.len >= st.options.limits.max_routes) return error.RouteLimitExceeded;
        const u_dup = try st.allocator.dupe(u8, url);
        errdefer st.allocator.free(u_dup);
        const h_dup = try st.allocator.dupe(u8, html);
        errdefer st.allocator.free(h_dup);
        try st.routes.append(st.allocator, .{ .url = u_dup, .html = h_dup });
    }

    pub fn navigateHtml(self: *BrowserEngine, url: []const u8, html: []const u8) !void {
        const st = self.state;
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

        const u_snap = try st.allocator.dupe(u8, url);
        errdefer st.allocator.free(u_snap);
        const h_snap = try st.allocator.dupe(u8, html);
        errdefer st.allocator.free(h_snap);
        try st.history.append(st.allocator, .{ .url = u_snap, .html = h_snap });
        st.history_index = st.history.items.len - 1;

        try self.loadDocumentInternal(url, html);
    }

    pub fn back(self: *BrowserEngine) !bool {
        const st = self.state;
        const idx = st.history_index orelse return false;
        if (idx == 0) return false;
        const next_idx = idx - 1;
        st.history_index = next_idx;
        const snap = st.history.items[next_idx];
        try self.loadDocumentInternal(snap.url, snap.html);
        return true;
    }

    pub fn forward(self: *BrowserEngine) !bool {
        const st = self.state;
        const idx = st.history_index orelse return false;
        if (idx + 1 >= st.history.items.len) return false;
        const next_idx = idx + 1;
        st.history_index = next_idx;
        const snap = st.history.items[next_idx];
        try self.loadDocumentInternal(snap.url, snap.html);
        return true;
    }

    pub fn reload(self: *BrowserEngine) !bool {
        const st = self.state;
        const idx = st.history_index orelse return false;
        const snap = st.history.items[idx];
        try self.loadDocumentInternal(snap.url, snap.html);
        return true;
    }

    fn loadDocumentInternal(self: *BrowserEngine, url: []const u8, html: []const u8) !void {
        const st = self.state;
        const alloc = st.allocator;

        var new_dom = try Dom.loadHtml(alloc, html, st.options.limits.dom);
        errdefer new_dom.deinit();

        var new_js = try js_v2.Engine.init(alloc, st.options.limits.js);
        errdefer new_js.deinit();

        const new_url = try alloc.dupe(u8, url);
        errdefer alloc.free(new_url);

        // Commit swap cleanly.
        if (st.cached_page) |*p| {
            p.deinit();
            st.cached_page = null;
        }
        st.bridge.clearState();
        st.events.clear();
        st.timers.clear();

        st.dom.deinit();
        st.dom = new_dom;

        st.js.deinit();
        st.js = new_js;

        alloc.free(st.current_url);
        st.current_url = new_url;

        st.focused_node = none;
        st.scroll_x = 0;
        st.scroll_y = 0;
        st.layout_dirty = true;
        st.rendered_generation = 0;

        try st.bridge.install();
        try self.executeInlineScripts();
    }

    fn executeInlineScripts(self: *BrowserEngine) !void {
        const st = self.state;
        const scripts = try st.dom.getElementsByTagName(st.allocator, "script");
        defer st.allocator.free(scripts);

        var executed: usize = 0;
        for (scripts) |sid| {
            if (executed >= max_scripts_per_page) break;
            if (st.dom.getAttribute(sid, "type")) |t| {
                const trimmed = std.mem.trim(u8, t, " \t\r\n");
                if (trimmed.len > 0 and
                    !std.ascii.eqlIgnoreCase(trimmed, "text/javascript") and
                    !std.ascii.eqlIgnoreCase(trimmed, "application/javascript") and
                    !std.ascii.eqlIgnoreCase(trimmed, "module"))
                {
                    continue;
                }
            }
            if (st.dom.hasAttribute(sid, "src")) {
                // External script tags without inline content are skipped unless preloaded.
                const inline_code = try st.dom.getTextContent(st.allocator, sid);
                defer st.allocator.free(inline_code);
                if (std.mem.trim(u8, inline_code, " \t\r\n").len == 0) continue;
            }
            const code = try st.dom.getTextContent(st.allocator, sid);
            defer st.allocator.free(code);
            if (std.mem.trim(u8, code, " \t\r\n").len == 0) continue;

            _ = self.evalJs(code) catch |err| {
                const msg = std.fmt.allocPrint(st.allocator, "script error: {s}", .{@errorName(err)}) catch null;
                if (msg) |m| {
                    defer st.allocator.free(m);
                    st.console.push(.err, m) catch {};
                }
            };
            executed += 1;
        }
    }

    pub fn evalJs(self: *BrowserEngine, source: []const u8) !js_v2.Value {
        const st = self.state;
        try st.bridge.syncWrappersToDom();
        st.js.resetInstructionCount();
        const val = try st.js.eval(source);
        try st.js.drainMicrotasks();
        try st.bridge.syncWrappersToDom();
        return val;
    }

    pub fn tickTimers(self: *BrowserEngine, ms: u64) !usize {
        const st = self.state;
        const target_ms = st.timers.now_ms +| ms;
        var fired: usize = 0;

        while (fired < st.timers.max_fires_per_tick) {
            const next = st.timers.popNextDue(target_ms) orelse break;
            st.timers.now_ms = next.due_ms;

            try st.bridge.syncWrappersToDom();
            st.js.resetInstructionCount();
            _ = st.js.inner.callValue(next.callback, .undefined, &.{}) catch |err| {
                const msg = std.fmt.allocPrint(st.allocator, "timer error: {s}", .{@errorName(err)}) catch null;
                if (msg) |m| {
                    defer st.allocator.free(m);
                    st.console.push(.err, m) catch {};
                }
            };
            st.js.drainMicrotasks() catch {};
            try st.bridge.syncWrappersToDom();
            fired += 1;
        }

        st.timers.now_ms = target_ms;
        st.timers.compact();
        return fired;
    }

    pub fn ensureLayout(self: *BrowserEngine) !*render_v2.PageContext {
        const st = self.state;
        try st.bridge.syncWrappersToDom();

        if (!st.layout_dirty and st.cached_page != null and st.rendered_generation == st.dom.generation) {
            return &st.cached_page.?;
        }

        const serialized = try serializeDomForRender(st.allocator, &st.dom);
        defer st.allocator.free(serialized);

        var page = try render_v2.buildPage(st.allocator, serialized, .{
            .viewport_width = st.options.viewport_width,
            .viewport_height = st.options.viewport_height,
            .external_stylesheets = st.options.external_stylesheets,
            .resources = st.options.resources,
            .font_bytes = st.options.font_bytes,
            .background = st.options.background,
            .color_scheme = st.options.color_scheme,
        });
        errdefer page.deinit();

        if (page.tree.nodes.items.len > 0) {
            const root = &page.tree.nodes.items[0];
            const vw: f32 = @floatFromInt(st.options.viewport_width);
            const vh: f32 = @floatFromInt(st.options.viewport_height);
            root.style.overflow_x = .auto;
            root.style.overflow_y = .auto;
            if (root.geom.padding.w > vw) {
                root.geom.scroll_size.w = @max(root.geom.scroll_size.w, root.geom.padding.w);
                root.geom.padding.w = vw;
            }
            if (root.geom.padding.h > vh) {
                root.geom.scroll_size.h = @max(root.geom.scroll_size.h, root.geom.padding.h);
                root.geom.padding.h = vh;
            }
            if (st.scroll_x != 0 or st.scroll_y != 0) {
                _ = try render_v2.scrollPage(&page, 0, st.scroll_x, st.scroll_y);
            }
        }

        if (st.cached_page) |*old| old.deinit();
        st.cached_page = page;
        st.rendered_generation = st.dom.generation;
        st.layout_dirty = false;
        st.layout_rebuilds += 1;
        return &st.cached_page.?;
    }

    pub fn renderRgba(self: *BrowserEngine, allocator: std.mem.Allocator) ![]u8 {
        const st = self.state;
        const page = try self.ensureLayout();
        var fb = try render_v2.Framebuffer.init(allocator, st.options.viewport_width, st.options.viewport_height);
        errdefer fb.deinit();
        try render_v2.rasterize(page, &fb, st.options.background);
        const pixels = fb.pixels;
        return pixels;
    }

    pub fn renderPng(self: *BrowserEngine, allocator: std.mem.Allocator) ![]u8 {
        const st = self.state;
        const page = try self.ensureLayout();
        var fb = try render_v2.Framebuffer.init(st.allocator, st.options.viewport_width, st.options.viewport_height);
        defer fb.deinit();
        try render_v2.rasterize(page, &fb, st.options.background);
        return render_v2.encodePng(allocator, fb.width, fb.height, fb.pixels);
    }

    pub fn scroll(self: *BrowserEngine, dx: f32, dy: f32) !bool {
        const st = self.state;
        const page = try self.ensureLayout();
        if (page.tree.nodes.items.len == 0) return false;
        const changed = try render_v2.scrollPage(page, 0, dx, dy);
        if (changed) {
            st.scroll_x = page.tree.nodes.items[0].scroll_x;
            st.scroll_y = page.tree.nodes.items[0].scroll_y;
        }
        return changed;
    }

    pub fn click(self: *BrowserEngine, x: f32, y: f32) !ClickResult {
        const st = self.state;
        const page = try self.ensureLayout();

        const hit = render_v2.hitTestPage(page, x, y) orelse return .{};
        const dom_id = resolveRenderHitToDom(page, hit.dom_node) orelse return .{};

        var res = ClickResult{
            .hit = true,
            .dom_node = dom_id,
        };

        var ev = dom_runtime_v2.Event{
            .type_name = "click",
            .bubbles = true,
            .cancelable = true,
        };
        const not_prevented = try st.events.dispatch(&st.dom, dom_id, &ev);
        try st.bridge.syncWrappersToDom();
        res.default_prevented = !not_prevented;

        if (!not_prevented) return res;

        // Default actions: focus input, toggle checkbox/radio, submit form, or follow <a href>.
        var cur: NodeId = dom_id;
        var steps: usize = 0;
        while (cur != none and steps <= st.options.limits.dom.max_depth) : (steps += 1) {
            const n = st.dom.get(cur) orelse break;
            if (n.kind == .element) {
                if (std.mem.eql(u8, n.tag, "input")) {
                    const t = st.dom.getAttribute(cur, "type") orelse "text";
                    if (std.ascii.eqlIgnoreCase(t, "submit")) {
                        if (dom_runtime_v2.forms.findAncestorForm(&st.dom, cur)) |fid| {
                            res.submitted = try self.submitFormNode(fid, cur);
                            return res;
                        }
                    } else if (std.ascii.eqlIgnoreCase(t, "checkbox") or std.ascii.eqlIgnoreCase(t, "radio")) {
                        _ = dom_runtime_v2.forms.toggleControl(&st.dom, cur);
                        self.setFocusNode(cur);
                        res.focused_node = cur;
                        return res;
                    } else {
                        self.setFocusNode(cur);
                        res.focused_node = cur;
                        return res;
                    }
                } else if (std.mem.eql(u8, n.tag, "textarea") or std.mem.eql(u8, n.tag, "select")) {
                    self.setFocusNode(cur);
                    res.focused_node = cur;
                    return res;
                } else if (std.mem.eql(u8, n.tag, "button")) {
                    const t = st.dom.getAttribute(cur, "type") orelse "submit";
                    if (std.ascii.eqlIgnoreCase(t, "submit")) {
                        if (dom_runtime_v2.forms.findAncestorForm(&st.dom, cur)) |fid| {
                            res.submitted = try self.submitFormNode(fid, cur);
                            return res;
                        }
                    }
                } else if (std.mem.eql(u8, n.tag, "a")) {
                    if (st.dom.getAttribute(cur, "href")) |href| {
                        res.navigated = try self.followHref(href);
                        return res;
                    }
                }
            }
            cur = n.parent;
        }

        return res;
    }

    pub fn typeText(self: *BrowserEngine, text: []const u8) !void {
        const st = self.state;
        const fid = st.focused_node;
        if (fid == none or st.dom.get(fid) == null) return error.NoFocusedInput;

        const cur_val = try dom_runtime_v2.forms.getValue(&st.dom, st.allocator, fid);
        defer st.allocator.free(cur_val);

        const next_val = try std.fmt.allocPrint(st.allocator, "{s}{s}", .{ cur_val, text });
        defer st.allocator.free(next_val);

        try dom_runtime_v2.forms.setValue(&st.dom, fid, next_val);
        try st.bridge.refreshAllWrappers();

        var ev = dom_runtime_v2.Event{
            .type_name = "input",
            .bubbles = true,
            .cancelable = false,
        };
        _ = try st.events.dispatch(&st.dom, fid, &ev);
        try st.bridge.syncWrappersToDom();
    }

    pub fn submitForm(self: *BrowserEngine, selector: []const u8) !bool {
        const st = self.state;
        try st.bridge.syncWrappersToDom();
        const form_id = (try st.dom.querySelector(st.allocator, selector)) orelse return error.FormNotFound;
        return try self.submitFormNode(form_id, null);
    }

    fn submitFormNode(self: *BrowserEngine, form_id: NodeId, submitter_id: ?NodeId) !bool {
        const st = self.state;
        var ev = dom_runtime_v2.Event{
            .type_name = "submit",
            .bubbles = true,
            .cancelable = true,
        };
        const not_prevented = try st.events.dispatch(&st.dom, form_id, &ev);
        try st.bridge.syncWrappersToDom();
        if (!not_prevented) return false;

        const base_url = if (std.mem.indexOf(u8, st.current_url, "://") != null)
            st.current_url
        else
            "http://localhost/";

        var req = try dom_runtime_v2.forms.buildSubmission(
            st.allocator,
            &st.dom,
            form_id,
            submitter_id,
            base_url,
            null,
        );
        defer req.deinit(st.allocator);

        const url_dup = try st.allocator.dupe(u8, req.url);
        errdefer st.allocator.free(url_dup);
        const body_dup = try st.allocator.dupe(u8, req.body);
        errdefer st.allocator.free(body_dup);

        if (st.last_submission) |*old| old.deinit(st.allocator);
        st.last_submission = .{
            .method = req.method,
            .url = url_dup,
            .body = body_dup,
        };

        // Navigate if a registered route matches the submitted URL.
        if (self.findRoute(req.url)) |route_html| {
            const target_u = try st.allocator.dupe(u8, req.url);
            defer st.allocator.free(target_u);
            const target_h = try st.allocator.dupe(u8, route_html);
            defer st.allocator.free(target_h);
            try self.navigateHtml(target_u, target_h);
        }
        return true;
    }

    fn followHref(self: *BrowserEngine, href: []const u8) !bool {
        const st = self.state;
        var resolved_buf: [net_v1.url.max_url_bytes]u8 = undefined;
        const resolved: []const u8 = blk: {
            if (net_v1.url.Url.parse(st.current_url)) |base| {
                if (net_v1.url.Url.resolveWithBaseHref(&base, null, href)) |u| {
                    if (u.formatHref(&resolved_buf)) |s| break :blk s else |_| {}
                } else |_| {}
            } else |_| {}
            break :blk href;
        };

        const dup_href = try st.allocator.dupe(u8, resolved);
        if (st.last_navigated_href) |old| st.allocator.free(old);
        st.last_navigated_href = dup_href;

        const matched_html = self.findRoute(resolved) orelse self.findRoute(href) orelse return false;
        const target_u = try st.allocator.dupe(u8, resolved);
        defer st.allocator.free(target_u);
        const target_h = try st.allocator.dupe(u8, matched_html);
        defer st.allocator.free(target_h);
        try self.navigateHtml(target_u, target_h);
        return true;
    }

    fn findRoute(self: *const BrowserEngine, url: []const u8) ?[]const u8 {
        for (self.state.routes.items) |r| {
            if (std.mem.eql(u8, r.url, url)) return r.html;
        }
        return null;
    }

    fn setFocusNode(self: *BrowserEngine, target: NodeId) void {
        const st = self.state;
        if (st.focused_node != none) {
            if (st.dom.getMut(st.focused_node)) |old| old.focus = false;
        }
        st.focused_node = target;
        if (st.dom.getMut(target)) |n| n.focus = true;
    }

    pub fn domSummary(self: *const BrowserEngine) DomSummary {
        const st = self.state;
        var elems: usize = 0;
        var scripts: usize = 0;
        for (st.dom.nodes.items) |n| {
            if (n.kind == .element) {
                elems += 1;
                if (std.mem.eql(u8, n.tag, "script")) scripts += 1;
            }
        }
        return .{
            .node_count = st.dom.nodes.items.len,
            .element_count = elems,
            .script_count = scripts,
            .console_entries = st.console.len(),
            .active_timers = st.timers.activeCount(),
            .history_len = st.history.items.len,
            .history_index = st.history_index,
        };
    }

    /// Helper: returns the border rect of an element by `id` in the current layout.
    pub fn elementRectById(self: *BrowserEngine, elem_id: []const u8) !?layout_v2.Rect {
        const page = try self.ensureLayout();
        const lid = page.findLayoutNodeById(elem_id) orelse return null;
        return page.tree.nodes.items[lid].geom.border;
    }
};

fn resolveRenderHitToDom(page: *const render_v2.PageContext, hit_dom: html_v2.tree.NodeId) ?NodeId {
    var cur = hit_dom;
    var depth: usize = 0;
    while (cur != html_v2.tree.none and cur < page.doc.nodes.items.len and depth < 256) : (depth += 1) {
        const n = page.doc.get(cur);
        if (n.kind == .element) {
            if (page.doc.getAttr(cur, "data-zbe-nid")) |raw| {
                return std.fmt.parseInt(NodeId, raw, 10) catch null;
            }
        }
        cur = n.parent;
    }
    return null;
}

/// Serializes a live `dom_runtime_v2.Dom` into HTML for `render_v2`, stamping
/// `data-zbe-nid="<id>"` on each element for exact hit-test-to-DOM mapping and
/// reflecting live `form_state` values/checked attributes.
pub fn serializeDomForRender(allocator: std.mem.Allocator, doc: *const Dom) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    if (doc.root != none) {
        try serializeNodeRec(allocator, doc, doc.root, &out, 0);
    }
    return out.toOwnedSlice(allocator);
}

fn serializeNodeRec(
    allocator: std.mem.Allocator,
    doc: *const Dom,
    id: NodeId,
    out: *std.ArrayList(u8),
    depth: usize,
) !void {
    if (depth > doc.limits.max_depth) return;
    if (out.items.len >= max_serialize_bytes) return error.SerializeLimitExceeded;

    const n = doc.get(id) orelse return;
    switch (n.kind) {
        .document => {
            var child = n.first_child;
            while (child != none) {
                try serializeNodeRec(allocator, doc, child, out, depth + 1);
                child = doc.nodes.items[child].next_sibling;
            }
        },
        .doctype => {
            try out.appendSlice(allocator, "<!doctype html>");
        },
        .text => {
            try appendEscapedText(allocator, out, n.text);
        },
        .comment => {},
        .element => {
            // Skip <script> content when serializing for visual layout/rendering.
            if (std.mem.eql(u8, n.tag, "script")) return;

            try out.append(allocator, '<');
            try out.appendSlice(allocator, n.tag);

            // Stamp internal node id for 1-to-1 hit-test mapping.
            var id_buf: [24]u8 = undefined;
            const id_str = std.fmt.bufPrint(&id_buf, "{d}", .{id}) catch unreachable;
            try out.appendSlice(allocator, " data-zbe-nid=\"");
            try out.appendSlice(allocator, id_str);
            try out.append(allocator, '"');

            const has_live_value = n.form_state.value != null;
            const has_live_checked = n.form_state.checked != null;

            for (n.attrs.items) |a| {
                if (std.ascii.eqlIgnoreCase(a.name, "data-zbe-nid")) continue;
                if (has_live_value and std.ascii.eqlIgnoreCase(a.name, "value")) continue;
                if (has_live_checked and std.ascii.eqlIgnoreCase(a.name, "checked")) continue;
                try out.append(allocator, ' ');
                try out.appendSlice(allocator, a.name);
                try out.appendSlice(allocator, "=\"");
                try appendEscapedAttr(allocator, out, a.value);
                try out.append(allocator, '"');
            }

            if (n.form_state.value) |v| {
                try out.appendSlice(allocator, " value=\"");
                try appendEscapedAttr(allocator, out, v);
                try out.append(allocator, '"');
            }
            if (n.form_state.checked) |chk| {
                if (chk) try out.appendSlice(allocator, " checked=\"\"");
            }

            try out.append(allocator, '>');

            if (!html_v2.tree.isVoidElement(n.tag)) {
                if (std.mem.eql(u8, n.tag, "style")) {
                    // Emit raw CSS text inside <style> without HTML entity escaping.
                    var child = n.first_child;
                    while (child != none) {
                        const cn = doc.get(child) orelse break;
                        if (cn.kind == .text) try out.appendSlice(allocator, cn.text);
                        child = cn.next_sibling;
                    }
                } else {
                    var child = n.first_child;
                    while (child != none) {
                        try serializeNodeRec(allocator, doc, child, out, depth + 1);
                        child = doc.nodes.items[child].next_sibling;
                    }
                }
                try out.appendSlice(allocator, "</");
                try out.appendSlice(allocator, n.tag);
                try out.append(allocator, '>');
            }
        },
    }
}

fn appendEscapedText(allocator: std.mem.Allocator, out: *std.ArrayList(u8), s: []const u8) !void {
    for (s) |c| {
        switch (c) {
            '&' => try out.appendSlice(allocator, "&amp;"),
            '<' => try out.appendSlice(allocator, "&lt;"),
            '>' => try out.appendSlice(allocator, "&gt;"),
            else => try out.append(allocator, c),
        }
    }
}

fn appendEscapedAttr(allocator: std.mem.Allocator, out: *std.ArrayList(u8), s: []const u8) !void {
    for (s) |c| {
        switch (c) {
            '&' => try out.appendSlice(allocator, "&amp;"),
            '"' => try out.appendSlice(allocator, "&quot;"),
            '<' => try out.appendSlice(allocator, "&lt;"),
            '>' => try out.appendSlice(allocator, "&gt;"),
            else => try out.append(allocator, c),
        }
    }
}
