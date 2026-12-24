const std = @import("std");
const dom_runtime_v2 = @import("dom_runtime_v2");
const render_v2 = @import("render_v2");
const js_v2 = @import("js_v2");
const html_v2 = @import("html_v2");
const css_v2 = @import("css_v2");
const layout_v2 = @import("layout_v2");
const net_v1 = @import("net_v1");
const storage_v2 = @import("storage_v2");
const devtools_v2 = @import("devtools_v2");

const console_mod = @import("console.zig");
const timers_mod = @import("timers.zig");
const bridge_mod = @import("bridge.zig");
const security_mod = @import("security.zig");
const devtools_mod = @import("devtools.zig");
const input = devtools_v2.input;
const forms_mod = @import("forms.zig");
const fetch_mod = @import("fetch.zig");
const storage_bindings_mod = @import("storage_bindings.zig");
const streaming_mod = @import("streaming.zig");
const modern_dom_css = @import("modern_dom_css.zig");

const Dom = dom_runtime_v2.Dom;
const NodeId = dom_runtime_v2.NodeId;
const none = dom_runtime_v2.none;

pub const max_viewport_dim: u32 = render_v2.pipeline.max_viewport_dim;
pub const max_serialize_bytes: usize = 4 * 1024 * 1024;
pub const max_scripts_per_page: usize = 128;

pub const EngineLimits = struct {
    dom: dom_runtime_v2.Limits = .{},
    js: js_v2.Limits = .{},
    cookies: storage_v2.CookieLimits = .{},
    storage: storage_v2.StorageLimits = .{},
    cache: storage_v2.CacheLimits = .{},
    idb: storage_v2.IdbLimits = .{},
    max_listeners: usize = 1024,
    max_wrappers: usize = 4096,
    max_history: usize = 64,
    max_routes: usize = 128,
    max_console_entries: usize = 256,
    max_console_message_bytes: usize = 2048,
    max_timers: usize = 256,
    max_timer_fires_per_tick: usize = 128,
    max_raf_callbacks: usize = timers_mod.default_max_raf_callbacks,
    frame_interval_ms: u64 = timers_mod.default_frame_interval_ms,
    max_devtools_events: usize = 256,
    max_trace_entries: usize = 256,
    max_trace_detail_bytes: usize = 512,
    max_devtools_message_bytes: usize = devtools_v2.json_rpc.max_message_bytes,
};

pub const EngineOptions = struct {
    viewport_width: u32 = 800,
    viewport_height: u32 = 600,
    background: layout_v2.Color = layout_v2.Color.white,
    color_scheme: css_v2.ColorScheme = .light,
    font_bytes: ?[]const u8 = null,
    resources: []const render_v2.ResourceEntry = &.{},
    external_stylesheets: []const []const u8 = &.{},
    ssrf_mode: security_mod.SsrfMode = .disabled,
    initial_epoch_s: i64 = 1_700_000_000,
    context_id: u64 = 1,
    shared_storage: ?*storage_v2.StorageManager = null,
    limits: EngineLimits = .{},
};

pub const EngineError = error{
    InvalidViewport,
    RouteLimitExceeded,
    HistoryLimitExceeded,
    SerializeLimitExceeded,
    FormNotFound,
    NoFocusedInput,
    SsrfBlocked,
    InvalidUrl,
    StreamAlreadyFinished,
    OutOfMemory,
};

pub const ClickResult = struct {
    hit: bool = false,
    dom_node: NodeId = none,
    default_prevented: bool = false,
    focused_node: NodeId = none,
    navigated: bool = false,
    submitted: bool = false,
    clicked: bool = false,
};

pub const SubmissionRecord = struct {
    method: dom_runtime_v2.forms.FormMethod,
    url: []u8,
    body: []u8,
    content_type: ?[]u8 = null,

    pub fn deinit(self: *SubmissionRecord, allocator: std.mem.Allocator) void {
        allocator.free(self.url);
        allocator.free(self.body);
        if (self.content_type) |ct| allocator.free(ct);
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
    cookie_count: usize = 0,
    csp_violations: usize = 0,
    trace_entries: usize = 0,
};

const HistorySnapshot = struct {
    url: []u8,
    html: []u8,
    csp_header: ?[]u8 = null,
    doc_id: u64 = 0,
    state_json: ?[]u8 = null,
    /// Scroll position when this entry was left, to return to.
    scroll: [2]f32 = .{ 0, 0 },

    fn deinit(self: *HistorySnapshot, allocator: std.mem.Allocator) void {
        allocator.free(self.url);
        allocator.free(self.html);
        if (self.csp_header) |c| allocator.free(c);
        if (self.state_json) |sj| allocator.free(sj);
    }
};

const RouteEntry = struct {
    url: []u8,
    html: []u8,
    set_cookies: [][]u8 = &.{},
    csp_header: ?[]u8 = null,

    fn deinit(self: *RouteEntry, allocator: std.mem.Allocator) void {
        allocator.free(self.url);
        allocator.free(self.html);
        for (self.set_cookies) |c| allocator.free(c);
        if (self.set_cookies.len > 0) allocator.free(self.set_cookies);
        if (self.csp_header) |c| allocator.free(c);
    }
};

/// Everything an observer can see that moves or changes controls. Two observations with equal
/// keys describe the same displayed page.
const RevisionKey = struct {
    url_hash: [std.crypto.hash.sha2.Sha256.digest_length]u8,
    generation: u64,
    scroll_x: f32,
    scroll_y: f32,
    viewport_width: u32,
    viewport_height: u32,
    color_scheme: css_v2.ColorScheme,
};

/// A navigation that a script asked for. It runs after the script returns, because loading a
/// document destroys the VM that is executing the script. A later request replaces it.
const PendingNavigation = union(enum) {
    location: struct { url: []u8, replace: bool },
    reload,
    traverse: i32,
    submission: struct { url: []u8, method: dom_runtime_v2.forms.FormMethod, body_len: usize },

    fn deinit(self: PendingNavigation, allocator: std.mem.Allocator) void {
        switch (self) {
            .location => |l| allocator.free(l.url),
            .submission => |s| allocator.free(s.url),
            .reload, .traverse => {},
        }
    }
};

/// Navigations that scripts may chain, for example pages that redirect while loading.
const max_chained_navigations: usize = 20;

/// Heap-allocated inner state so host pointers inside JS closures and DOM
/// event listeners remain permanently valid even if `BrowserEngine` is moved.
pub const EngineState = struct {
    allocator: std.mem.Allocator,
    options: EngineOptions,
    dom: Dom,
    events: dom_runtime_v2.EventDispatcher,
    console: console_mod.ConsoleRing,
    timers: timers_mod.TimerQueue,
    js: js_v2.Engine,
    profile: storage_v2.ProfileSnapshot,
    cache_storage: storage_v2.CacheStorage,
    idb: storage_v2.IdbFactory,
    shared_storage: ?*storage_v2.StorageManager = null,
    context_id: u64 = 1,
    current_origin: storage_v2.Origin,
    csp: ?storage_v2.policy.CspList = null,
    /// DOM generation whose `<meta>` policies are in `csp`.
    csp_generation: ?u64 = null,
    style_decisions: modern_dom_css.StyleDecisions = .empty,
    epoch_s: i64,
    devtools: devtools_mod.DevToolsBridge,
    fetch: fetch_mod.FetchState,
    streaming: streaming_mod.StreamingState,
    bridge: bridge_mod.Bridge,
    next_doc_id: u64 = 1,
    current_doc_id: u64 = 0,
    has_loaded_document: bool = false,
    cached_page: ?render_v2.PageContext = null,
    rendered_generation: u64 = 0,
    last_csp_audit_generation: u64 = 0,
    layout_dirty: bool = true,
    scroll_x: f32 = 0,
    scroll_y: f32 = 0,
    input_states: input.InputStates = .{},
    human_gestures: u64 = 0,
    human_activated: bool = false,
    revision: u64 = 0,
    revision_key: ?RevisionKey = null,
    current_url: []u8,
    history: std.ArrayList(HistorySnapshot) = .empty,
    history_index: ?usize = null,
    routes: std.ArrayList(RouteEntry) = .empty,
    last_submission: ?SubmissionRecord = null,
    last_navigated_href: ?[]u8 = null,
    unloaded: ?SubmissionRecord = null,
    pending_nav: ?PendingNavigation = null,
    flushing_nav: bool = false,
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
        var moved = false;
        errdefer if (!moved) allocator.destroy(st);

        var dom_tree = try Dom.initEmpty(allocator, options.limits.dom);
        errdefer if (!moved) dom_tree.deinit();

        var events = dom_runtime_v2.EventDispatcher.init(allocator, options.limits.max_listeners);
        errdefer if (!moved) events.deinit();

        var console = try console_mod.ConsoleRing.init(
            allocator,
            options.limits.max_console_entries,
            options.limits.max_console_message_bytes,
        );
        errdefer if (!moved) console.deinit();

        var timers = timers_mod.TimerQueue.initWithRaf(
            allocator,
            options.limits.max_timers,
            options.limits.max_timer_fires_per_tick,
            options.limits.max_raf_callbacks,
            options.limits.frame_interval_ms,
        );
        errdefer if (!moved) timers.deinit();

        var js = try js_v2.Engine.init(allocator, options.limits.js);
        errdefer if (!moved) js.deinit();

        var profile_snap = storage_v2.ProfileSnapshot.init(
            allocator,
            options.limits.cookies,
            options.limits.storage,
        );
        errdefer if (!moved) profile_snap.deinit();

        var origin = try storage_v2.Origin.initOpaque(allocator);
        errdefer if (!moved) origin.deinit(allocator);

        var devtools = devtools_mod.DevToolsBridge.init(
            allocator,
            options.limits.max_devtools_events,
            options.limits.max_trace_entries,
            options.limits.max_trace_detail_bytes,
            options.limits.max_devtools_message_bytes,
        );
        errdefer if (!moved) devtools.deinit();

        const init_url = try allocator.dupe(u8, "about:blank");
        errdefer if (!moved) allocator.free(init_url);

        st.* = .{
            .allocator = allocator,
            .options = options,
            .dom = dom_tree,
            .events = events,
            .console = console,
            .timers = timers,
            .js = js,
            .profile = profile_snap,
            .cache_storage = storage_v2.CacheStorage.init(allocator, options.limits.cache),
            .idb = storage_v2.IdbFactory.init(allocator, options.limits.idb),
            .shared_storage = options.shared_storage,
            .context_id = options.context_id,
            .current_origin = origin,
            .epoch_s = options.initial_epoch_s,
            .devtools = devtools,
            .fetch = fetch_mod.FetchState.init(allocator),
            .streaming = streaming_mod.StreamingState.init(allocator),
            .bridge = undefined,
            .current_url = init_url,
        };
        moved = true;
        var bridge_ready = false;
        errdefer {
            if (bridge_ready) st.bridge.deinit();
            st.streaming.deinit();
            st.fetch.deinit();
            st.devtools.deinit();
            st.current_origin.deinit(allocator);
            st.idb.deinit();
            st.cache_storage.deinit();
            st.profile.deinit();
            st.js.deinit();
            st.timers.deinit();
            st.console.deinit();
            st.events.deinit();
            st.dom.deinit();
            allocator.free(st.current_url);
            allocator.destroy(st);
        }

        st.bridge = try bridge_mod.Bridge.init(
            allocator,
            &st.dom,
            &st.events,
            &st.console,
            &st.timers,
            &st.js,
            &st.profile,
            &st.current_origin,
            &st.current_url,
            &st.epoch_s,
            &st.devtools,
            options.limits.max_wrappers,
            options.limits.max_listeners,
        );
        bridge_ready = true;

        st.bridge.host = .{
            .ctx = st,
            .history_push_state = hostHistoryPushState,
            .history_go = hostHistoryGo,
            .history_length = hostHistoryLength,
            .history_state_json = hostHistoryStateJson,
            .location_assign = hostLocationAssign,
            .location_reload = hostLocationReload,
            .submit_form = hostSubmitForm,
            .focus_first = hostFocusFirst,
            .blur_element = hostBlurElement,
            .document_changed = hostDocumentChanged,
            .style_decisions = hostStyleDecisions,
        };
        st.bridge.storage_manager = options.shared_storage orelse &st.profile.storage;
        st.bridge.context_id = options.context_id;
        st.bridge.viewport_width_ptr = &st.options.viewport_width;
        st.bridge.viewport_height_ptr = &st.options.viewport_height;
        st.bridge.color_scheme_ptr = &st.options.color_scheme;
        st.bridge.external_stylesheets = st.options.external_stylesheets;
        st.bridge.fetch_host = .{
            .allocator = allocator,
            .dom = &st.dom,
            .js = &st.js,
            .profile = &st.profile,
            .current_origin = &st.current_origin,
            .current_url = &st.current_url,
            .epoch_s = &st.epoch_s,
            .timers = &st.timers,
            .devtools = &st.devtools,
            .fetch_state = &st.fetch,
            .ssrf_mode = &st.options.ssrf_mode,
            .csp = &st.csp,
        };
        st.bridge.storage_host = storage_bindings_mod.StorageBindingsHost.init(
            allocator,
            &st.js,
            &st.cache_storage,
            &st.idb,
            &st.current_origin,
            &st.current_url,
            &st.epoch_s,
            &st.timers,
            &st.devtools,
        );
        st.bridge.streaming_host = streaming_mod.StreamingHost.init(
            allocator,
            &st.js,
            &st.streaming,
            &st.current_origin,
            &st.current_url,
            &st.epoch_s,
            &st.timers,
            &st.devtools,
            &st.csp,
        );

        try st.bridge.install();
        return .{ .state = st };
    }

    pub fn deinit(self: *BrowserEngine) void {
        const st = self.state;
        const alloc = st.allocator;
        if (st.cached_page) |*p| p.deinit();
        if (st.shared_storage) |ss| ss.unsubscribeContext(st.context_id);
        st.profile.storage.unsubscribeContext(st.context_id);
        st.bridge.deinit();
        st.streaming.deinit();
        st.fetch.deinit();
        st.devtools.deinit();
        if (st.csp) |*c| c.deinit();
        st.style_decisions.deinit(alloc);
        st.current_origin.deinit(alloc);
        st.idb.deinit();
        st.cache_storage.deinit();
        st.profile.deinit();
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
        self.dropUnloadedNavigation();
        if (st.pending_nav) |nav| nav.deinit(alloc);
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

    pub fn currentOrigin(self: *const BrowserEngine) *const storage_v2.Origin {
        return &self.state.current_origin;
    }

    pub fn profile(self: *BrowserEngine) *storage_v2.ProfileSnapshot {
        return &self.state.profile;
    }

    pub fn epochSeconds(self: *const BrowserEngine) i64 {
        return self.state.epoch_s;
    }

    pub fn advanceEpochSeconds(self: *BrowserEngine, delta_s: i64) void {
        self.state.epoch_s +|= delta_s;
        self.state.profile.cookies.purgeExpired(self.state.epoch_s);
        self.state.bridge.refreshDocumentCookie() catch {};
    }

    pub fn setSsrfMode(self: *BrowserEngine, mode: security_mod.SsrfMode) void {
        self.state.options.ssrf_mode = mode;
    }

    pub fn setColorScheme(self: *BrowserEngine, scheme: css_v2.ColorScheme) void {
        if (self.state.options.color_scheme != scheme) {
            self.state.options.color_scheme = scheme;
            self.state.layout_dirty = true;
        }
    }

    pub fn colorScheme(self: *const BrowserEngine) css_v2.ColorScheme {
        return self.state.options.color_scheme;
    }

    pub fn computeElementStyle(
        self: *BrowserEngine,
        allocator: std.mem.Allocator,
        node_id: NodeId,
    ) !css_v2.ComputedStyle {
        const st = self.state;
        try st.bridge.syncWrappersToDom();
        return modern_dom_css.computeElementStyleForDom(
            allocator,
            &st.dom,
            node_id,
            try self.styleDecisions(),
            st.options.external_stylesheets,
            .{
                .viewport_width = @floatFromInt(st.options.viewport_width),
                .viewport_height = @floatFromInt(st.options.viewport_height),
                .color_scheme = st.options.color_scheme,
            },
            .{},
        );
    }

    pub fn matchMedia(
        self: *const BrowserEngine,
        allocator: std.mem.Allocator,
        query: []const u8,
    ) !bool {
        const st = self.state;
        return modern_dom_css.evalMatchMedia(
            allocator,
            query,
            .{
                .viewport_width = @floatFromInt(st.options.viewport_width),
                .viewport_height = @floatFromInt(st.options.viewport_height),
                .color_scheme = st.options.color_scheme,
            },
        );
    }

    pub fn checkUrlAllowed(self: *BrowserEngine, raw_url: []const u8) security_mod.SecurityError!void {
        const st = self.state;
        security_mod.checkUrl(st.allocator, st.options.ssrf_mode, raw_url) catch |err| {
            if (err == error.SsrfBlocked) {
                st.devtools.noteSsrfBlock(st.epoch_s, st.timers.now_ms, raw_url) catch |terr| {
                    if (terr == error.OutOfMemory) return error.OutOfMemory;
                };
            }
            return err;
        };
    }

    pub fn setCookieHeader(
        self: *BrowserEngine,
        url: []const u8,
        set_cookie: []const u8,
        is_http_api: bool,
    ) !storage_v2.cookie.CookieSetResult {
        const st = self.state;
        const res = try st.profile.cookies.setCookie(url, set_cookie, st.epoch_s, is_http_api);
        try st.bridge.refreshDocumentCookie();
        return res;
    }

    pub fn cookieHeaderAlloc(
        self: *const BrowserEngine,
        allocator: std.mem.Allocator,
        url: []const u8,
        ctx: storage_v2.cookie.CookieAccessContext,
    ) ![]u8 {
        const st = self.state;
        return st.profile.cookies.cookieHeaderAlloc(allocator, url, st.epoch_s, ctx);
    }

    pub fn activeStorage(self: *BrowserEngine) *storage_v2.StorageManager {
        return self.state.shared_storage orelse &self.state.profile.storage;
    }

    pub fn cacheStorage(self: *BrowserEngine) *storage_v2.CacheStorage {
        return &self.state.cache_storage;
    }

    pub fn idbFactory(self: *BrowserEngine) *storage_v2.IdbFactory {
        return &self.state.idb;
    }

    pub fn getStorageItem(
        self: *const BrowserEngine,
        area: storage_v2.StorageArea,
        key: []const u8,
    ) !?[]const u8 {
        const sm = self.state.shared_storage orelse &self.state.profile.storage;
        return sm.getItem(area, &self.state.current_origin, key);
    }

    pub fn setStorageItem(
        self: *BrowserEngine,
        area: storage_v2.StorageArea,
        key: []const u8,
        value: []const u8,
    ) !void {
        const st = self.state;
        const sm = st.shared_storage orelse &st.profile.storage;
        try sm.setItemInContext(area, &st.current_origin, key, value, st.context_id, st.current_url);
        try st.bridge.refreshStorageLengths();
    }

    /// Delivers all pending cross-context `storage` events queued for this
    /// browsing context's `context_id` into `window.onstorage` and `window` listeners.
    pub fn deliverStorageEvents(self: *BrowserEngine) !usize {
        const st = self.state;
        const sm = st.shared_storage orelse &st.profile.storage;
        var delivered: usize = 0;
        while (sm.popEventForContext(st.context_id)) |ev_val| {
            var ev = ev_val;
            defer ev.deinit(sm.allocator);
            try st.bridge.dispatchStorageEvent(&ev);
            delivered += 1;
        }
        if (delivered > 0) {
            try st.bridge.refreshStorageLengths();
            try self.flushPendingNavigation();
        }
        return delivered;
    }

    pub fn addEventSourceRoute(self: *BrowserEngine, spec: streaming_mod.EventSourceRouteSpec) !void {
        try self.state.streaming.addEventSourceRoute(spec);
    }

    pub fn pushEventSourceChunk(self: *BrowserEngine, url: []const u8, chunk: []const u8) !usize {
        const st = self.state;
        const slot = st.streaming.findEventSourceByUrl(url) orelse return 0;
        if (st.bridge.streaming_host) |*sth| {
            try self.finishScript();
            const n = try streaming_mod.pushEventSourceChunk(sth, slot, chunk);
            st.js.drainMicrotasks() catch |err| try self.noteScriptFailure("microtask", err);
            try st.bridge.syncWrappersToDom();
            try self.flushPendingNavigation();
            return n;
        }
        return 0;
    }

    /// Runs the microtasks that a script left behind when it threw, before the network brings more.
    fn finishScript(self: *BrowserEngine) !void {
        const st = self.state;
        try st.bridge.syncWrappersToDom();
        st.js.resetInstructionCount();
        st.js.drainMicrotasks() catch |err| try self.noteScriptFailure("microtask", err);
        st.js.resetInstructionCount();
    }

    pub fn addWebSocketRoute(self: *BrowserEngine, spec: streaming_mod.WebSocketRouteSpec) !void {
        try self.state.streaming.addWebSocketRoute(spec);
    }

    pub fn deliverWebSocketFrame(self: *BrowserEngine, url: []const u8, wire: []const u8) !void {
        const st = self.state;
        const slot = st.streaming.findWebSocketByUrl(url) orelse return;
        if (st.bridge.streaming_host) |*sth| {
            try self.finishScript();
            try streaming_mod.deliverWebSocketWireFrame(sth, slot, wire);
            st.js.drainMicrotasks() catch |err| try self.noteScriptFailure("microtask", err);
            try st.bridge.syncWrappersToDom();
            try self.flushPendingNavigation();
        }
    }

    pub fn deliverWebSocketText(self: *BrowserEngine, url: []const u8, text: []const u8) !void {
        const wire = try streaming_mod.encodeWsFrameAlloc(
            self.state.allocator,
            .text,
            true,
            text,
            null,
            streaming_mod.default_max_ws_frame_bytes,
        );
        defer self.state.allocator.free(wire);
        try self.deliverWebSocketFrame(url, wire);
    }

    pub fn wsSentFrames(self: *const BrowserEngine) []const streaming_mod.WsSentRecord {
        return self.state.streaming.sentFrames();
    }

    pub fn clearWsSentFrames(self: *BrowserEngine) void {
        self.state.streaming.clearSentFrames();
    }

    pub fn exportProfileSnapshot(self: *const BrowserEngine, allocator: std.mem.Allocator) ![]u8 {
        return self.state.profile.serialize(allocator);
    }

    pub fn importProfileSnapshot(self: *BrowserEngine, bytes: []const u8) !void {
        const st = self.state;
        var restored = try storage_v2.ProfileSnapshot.deserialize(
            st.allocator,
            bytes,
            st.options.limits.cookies,
            st.options.limits.storage,
        );
        var committed = false;
        errdefer if (!committed) restored.deinit();

        const previous = st.profile;
        st.profile = restored;
        errdefer if (!committed) {
            st.profile = previous;
            st.bridge.refreshDocumentCookie() catch {};
            st.bridge.refreshStorageLengths() catch {};
        };

        try st.bridge.refreshDocumentCookie();
        try st.bridge.refreshStorageLengths();

        committed = true;
        var old_profile = previous;
        old_profile.deinit();
    }

    pub fn setCspHeader(self: *BrowserEngine, header_value: ?[]const u8) !void {
        const st = self.state;
        const csp = try collectCsp(st.allocator, header_value, &st.dom);
        if (st.csp) |*old| old.deinit();
        st.csp = csp;
    }

    pub fn cspPolicies(self: *const BrowserEngine) ?*const storage_v2.policy.CspList {
        if (self.state.csp) |*c| return c;
        return null;
    }

    pub fn cspViolations(self: *const BrowserEngine) []const storage_v2.policy.CspViolation {
        if (self.state.csp) |*c| return c.violations.items;
        return &.{};
    }

    pub fn checkCsp(
        self: *BrowserEngine,
        directive: storage_v2.policy.Directive,
        target_url: ?[]const u8,
        nonce: ?[]const u8,
        inline_text: ?[]const u8,
    ) !bool {
        const st = self.state;
        if (st.csp) |*csp| {
            const allowed = try csp.enforce(directive, &st.current_origin, target_url, nonce, inline_text);
            if (!allowed) {
                try st.devtools.noteCspViolation(
                    st.epoch_s,
                    st.timers.now_ms,
                    directive,
                    target_url orelse "inline",
                );
            }
            return allowed;
        }
        return true;
    }

    pub fn checkCorsActual(
        self: *const BrowserEngine,
        allocator: std.mem.Allocator,
        target_url: []const u8,
        method: []const u8,
        credentials: bool,
        resp: storage_v2.policy.CorsResponseHeaders,
    ) !storage_v2.policy.CorsDecision {
        var target_origin = try storage_v2.Origin.fromUrl(allocator, target_url);
        defer target_origin.deinit(allocator);
        return storage_v2.policy.validateActualResponse(allocator, .{
            .request_origin = &self.state.current_origin,
            .target_origin = &target_origin,
            .method = method,
            .credentials = credentials,
        }, resp);
    }

    pub fn checkCorsPreflight(
        self: *const BrowserEngine,
        allocator: std.mem.Allocator,
        target_url: []const u8,
        method: []const u8,
        credentials: bool,
        headers: []const storage_v2.policy.HeaderPair,
        resp: storage_v2.policy.CorsResponseHeaders,
    ) !storage_v2.policy.CorsDecision {
        var target_origin = try storage_v2.Origin.fromUrl(allocator, target_url);
        defer target_origin.deinit(allocator);
        return storage_v2.policy.validatePreflightResponse(allocator, .{
            .request_origin = &self.state.current_origin,
            .target_origin = &target_origin,
            .method = method,
            .credentials = credentials,
            .headers = headers,
        }, resp);
    }

    pub fn devtoolsDispatch(self: *BrowserEngine, allocator: std.mem.Allocator, raw_json: []const u8) ![]u8 {
        return devtools_mod.dispatchCdp(self, allocator, raw_json);
    }

    pub fn popDevToolsEvent(self: *BrowserEngine) ?[]u8 {
        return self.state.devtools.events.popFront();
    }

    pub fn devtoolsEventCount(self: *const BrowserEngine) usize {
        return self.state.devtools.events.len();
    }

    pub fn traceLog(self: *const BrowserEngine) *const devtools_mod.TraceLog {
        return &self.state.devtools.trace;
    }

    pub fn clearTraceLog(self: *BrowserEngine) void {
        self.state.devtools.trace.clear();
        self.state.devtools.clearCompletedTrace();
    }

    pub fn lastSubmission(self: *const BrowserEngine) ?*const SubmissionRecord {
        if (self.state.last_submission) |*s| return s;
        return null;
    }

    pub fn lastNavigatedHref(self: *const BrowserEngine) ?[]const u8 {
        return self.state.last_navigated_href;
    }

    /// The navigation that the page asked for last and that no registered route answers, with its
    /// fragment. The host has to load it. The caller owns the result. A new document drops it.
    pub fn takeUnloadedNavigation(self: *BrowserEngine) ?SubmissionRecord {
        defer self.state.unloaded = null;
        return self.state.unloaded;
    }

    fn dropUnloadedNavigation(self: *BrowserEngine) void {
        if (self.state.unloaded) |*nav| nav.deinit(self.state.allocator);
        self.state.unloaded = null;
    }

    fn noteUnloadedNavigation(
        self: *BrowserEngine,
        method: dom_runtime_v2.forms.FormMethod,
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

    /// Forgets the history entry before the current one. A page that sent the user on while it
    /// loaded leaves no entry, or going back would only lead forward again.
    pub fn dropPreviousHistoryEntry(self: *BrowserEngine) !void {
        const st = self.state;
        const idx = st.history_index orelse return;
        if (idx == 0) return;
        st.history.items[idx - 1].deinit(st.allocator);
        _ = st.history.orderedRemove(idx - 1);
        st.history_index = idx - 1;
        try st.bridge.refreshHistoryObject();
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
        return self.addRouteWithHeaders(url, html, .{});
    }

    pub fn addFetchRoute(self: *BrowserEngine, spec: fetch_mod.FetchRouteSpec) !void {
        try self.state.fetch.addRoute(spec);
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
        });
    }

    fn navigateMatchedRoute(self: *BrowserEngine, url: []const u8, route: *const RouteEntry) !void {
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

        try self.navigateHtmlWithHeaders(u_copy, h_copy, .{
            .set_cookies = ck_const,
            .content_security_policy = csp_copy,
        });
    }

    pub fn navigateToRoute(self: *BrowserEngine, url: []const u8) !bool {
        try self.checkUrlAllowed(url);
        if (std.mem.eql(u8, url, "about:blank")) {
            try self.navigateHtmlWithHeaders(url, "<!doctype html><html><head></head><body></body></html>", .{});
            return true;
        }
        const route = self.findRouteEntry(url) orelse return false;
        try self.navigateMatchedRoute(route.url, route);
        return true;
    }

    pub fn navigateHtml(self: *BrowserEngine, url: []const u8, html: []const u8) !void {
        return self.navigateHtmlWithHeaders(url, html, .{});
    }

    pub fn navigateHtmlWithHeaders(
        self: *BrowserEngine,
        url: []const u8,
        html: []const u8,
        headers: security_mod.ResponseHeaders,
    ) !void {
        const st = self.state;
        try self.checkUrlAllowed(url);

        // Apply HTTP Set-Cookie headers before loading the document so inline scripts see them.
        for (headers.set_cookies) |sc| {
            _ = try st.profile.cookies.setCookie(url, sc, st.epoch_s, true);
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

        try self.loadDocumentInternal(url, html, headers.content_security_policy);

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
            .doc_id = st.current_doc_id,
            .state_json = null,
        });
        in_history = true;
        st.history_index = st.history.items.len - 1;
        try st.bridge.refreshHistoryObject();
        try self.scrollToFragment();
        try self.flushPendingNavigation();
    }

    /// Starts incremental HTML ingestion using `html_v2.StreamParser`.
    /// Call `stream.feed(chunk)` zero or more times, then `stream.finish()` to
    /// commit the parsed DOM, run CSP/inline scripts, and fire lifecycle events.
    /// Always call `defer stream.deinit()` so abandoned streams free cleanly.
    pub fn beginStreamingNavigation(
        self: *BrowserEngine,
        url: []const u8,
        headers: security_mod.ResponseHeaders,
    ) !DocumentStream {
        const st = self.state;
        try self.checkUrlAllowed(url);

        for (headers.set_cookies) |sc| {
            _ = try st.profile.cookies.setCookie(url, sc, st.epoch_s, true);
        }

        const u_dup = try st.allocator.dupe(u8, url);
        errdefer st.allocator.free(u_dup);
        const csp_dup: ?[]u8 = if (headers.content_security_policy) |c| try st.allocator.dupe(u8, c) else null;
        errdefer if (csp_dup) |c| st.allocator.free(c);

        var parser = try html_v2.StreamParser.init(st.allocator, .{});
        errdefer parser.deinit();

        return .{
            .engine = self,
            .parser = parser,
            .url = u_dup,
            .csp_header = csp_dup,
        };
    }

    pub fn navigateHtmlStreamed(
        self: *BrowserEngine,
        url: []const u8,
        chunks: []const []const u8,
    ) !void {
        return self.navigateHtmlStreamedWithHeaders(url, chunks, .{});
    }

    pub fn navigateHtmlStreamedWithHeaders(
        self: *BrowserEngine,
        url: []const u8,
        chunks: []const []const u8,
        headers: security_mod.ResponseHeaders,
    ) !void {
        var stream = try self.beginStreamingNavigation(url, headers);
        defer stream.deinit();
        for (chunks) |chunk| {
            try stream.feed(chunk);
        }
        try stream.finish();
    }

    pub fn go(self: *BrowserEngine, delta: i32) !bool {
        const st = self.state;
        const cur_idx = st.history_index orelse return false;
        if (delta == 0) {
            return self.reload();
        }
        const target_i: i64 = @as(i64, @intCast(cur_idx)) + @as(i64, delta);
        if (target_i < 0 or target_i >= @as(i64, @intCast(st.history.items.len))) return false;
        const next_idx: usize = @intCast(target_i);
        const cur_doc_id = st.history.items[cur_idx].doc_id;
        const target_snap = st.history.items[next_idx];

        st.history.items[cur_idx].scroll = .{ st.scroll_x, st.scroll_y };
        st.history_index = next_idx;

        // Same-document history traversal (pushState / replaceState): update URL & state and fire popstate.
        if (target_snap.doc_id != 0 and target_snap.doc_id == cur_doc_id) {
            // Listeners can change the current URL, but not the addresses hashchange reports.
            const to_url = try st.allocator.dupe(u8, target_snap.url);
            defer st.allocator.free(to_url);
            const new_url = try st.allocator.dupe(u8, to_url);
            const old_url = st.current_url;
            defer st.allocator.free(old_url);
            st.current_url = new_url;
            try st.bridge.refreshLocationObject();
            try st.bridge.refreshHistoryObject();
            try self.scrollTo(target_snap.scroll);
            try st.bridge.dispatchWindowEvent("popstate", target_snap.state_json);
            const same_place = std.mem.eql(u8, old_url, to_url);
            if (!same_place and (isFragmentChange(old_url, to_url) or isFragmentChange(to_url, old_url)))
                try st.bridge.dispatchHashChange(old_url, to_url);
            try self.flushPendingNavigation();
            return true;
        }

        // Cross-document traversal: reload target document snapshot.
        try self.loadDocumentInternal(target_snap.url, target_snap.html, target_snap.csp_header);
        st.history.items[next_idx].doc_id = st.current_doc_id;
        try st.bridge.refreshHistoryObject();
        try self.flushPendingNavigation();
        return true;
    }

    pub fn back(self: *BrowserEngine) !bool {
        return self.go(-1);
    }

    pub fn forward(self: *BrowserEngine) !bool {
        return self.go(1);
    }

    pub fn reload(self: *BrowserEngine) !bool {
        const st = self.state;
        const idx = st.history_index orelse return false;
        const snap = st.history.items[idx];
        try self.loadDocumentInternal(snap.url, snap.html, snap.csp_header);
        try self.flushPendingNavigation();
        return true;
    }

    fn loadDocumentInternal(
        self: *BrowserEngine,
        url: []const u8,
        html: []const u8,
        csp_header: ?[]const u8,
    ) !void {
        const st = self.state;
        const new_dom = try Dom.loadHtml(st.allocator, html, st.options.limits.dom);
        try self.loadDocumentFromDom(url, new_dom, html.len, csp_header);
    }

    fn loadDocumentFromDom(
        self: *BrowserEngine,
        url: []const u8,
        initial_dom: Dom,
        raw_byte_len: usize,
        csp_header: ?[]const u8,
    ) !void {
        const st = self.state;
        const alloc = st.allocator;

        var swapped = false;
        var new_dom = initial_dom;
        errdefer if (!swapped) new_dom.deinit();

        var new_js = try js_v2.Engine.init(alloc, st.options.limits.js);
        errdefer if (!swapped) new_js.deinit();

        const new_url = try alloc.dupe(u8, url);
        errdefer if (!swapped) alloc.free(new_url);

        var new_origin = try storage_v2.Origin.fromUrl(alloc, url);
        errdefer if (!swapped) new_origin.deinit(alloc);

        var new_csp = try collectCsp(alloc, csp_header, &new_dom);
        errdefer if (!swapped) {
            if (new_csp) |*c| c.deinit();
        };

        // Fire beforeunload on the outgoing document before tearing down its JS context.
        if (st.has_loaded_document) {
            st.bridge.dispatchWindowEvent("beforeunload", null) catch |err| try self.noteScriptFailure("beforeunload", err);
        }

        // Whatever the outgoing document still asked for no longer applies.
        self.dropPendingNavigation();
        self.dropUnloadedNavigation();

        // Commit swap cleanly.
        if (st.cached_page) |*p| {
            p.deinit();
            st.cached_page = null;
        }
        st.devtools.clearRemoteObjects();
        st.bridge.clearState();
        st.fetch.clearDocumentState();
        st.events.clear();
        st.timers.clear();

        st.dom.deinit();
        st.dom = new_dom;

        st.js.deinit();
        st.js = new_js;

        alloc.free(st.current_url);
        st.current_url = new_url;

        const sm = st.shared_storage orelse &st.profile.storage;
        sm.unsubscribeContext(st.context_id);
        st.current_origin.deinit(alloc);
        st.current_origin = new_origin;

        if (st.csp) |*old_csp| old_csp.deinit();
        st.csp = new_csp;
        st.csp_generation = null;
        st.style_decisions.clearRetainingCapacity();
        // Everything that identifies or tracks the document changes with it, before any step
        // that can still fail.
        st.current_doc_id = st.next_doc_id;
        st.next_doc_id += 1;
        st.has_loaded_document = true;
        st.input_states.reset();
        st.human_activated = false;
        st.revision = 0;
        st.revision_key = null;
        st.scroll_x = 0;
        st.scroll_y = 0;
        st.layout_dirty = true;
        st.rendered_generation = 0;
        st.last_csp_audit_generation = 0;
        swapped = true;

        if (!st.current_origin.is_opaque) {
            sm.subscribeContext(st.context_id, .local, &st.current_origin) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                else => {},
            };
        }

        const doc_req_id = st.devtools.nextRequestId();
        try st.devtools.noteNetworkRequestWillBeSent(st.epoch_s, st.timers.now_ms, doc_req_id, st.current_url, "GET", "Document");
        const doc_headers = [_]devtools_mod.NetworkHeader{.{ .name = "content-type", .value = "text/html" }};
        try st.devtools.noteNetworkResponseReceived(st.epoch_s, st.timers.now_ms, doc_req_id, st.current_url, 200, "OK", "text/html", &doc_headers, "Document");
        try st.devtools.noteNetworkLoadingFinished(st.epoch_s, st.timers.now_ms, doc_req_id, raw_byte_len);

        try st.bridge.install();
        try st.devtools.noteNavigation(st.epoch_s, st.timers.now_ms, st.current_url);
        try self.auditSubresourceCsp();
        st.last_csp_audit_generation = st.dom.generation;
        try self.executeInlineScripts();

        // Lifecycle ordering: readyState interactive -> DOMContentLoaded -> readyState complete -> load
        try st.bridge.setReadyState("interactive");
        st.bridge.dispatchDocumentLifecycleEvent("DOMContentLoaded") catch |err| try self.noteScriptFailure("DOMContentLoaded", err);
        try st.devtools.noteDomContentLoaded(st.timers.now_ms, st.current_url);

        try st.bridge.setReadyState("complete");
        st.bridge.dispatchDocumentLifecycleEvent("load") catch |err| try self.noteScriptFailure("load", err);
        try st.devtools.noteLoadCompleted(st.current_url);
    }

    fn auditSubresourceCsp(self: *BrowserEngine) !void {
        const st = self.state;
        if (st.csp == null) return;

        // Check <img src="..."> against img-src.
        const imgs = try st.dom.getElementsByTagName(st.allocator, "img");
        defer st.allocator.free(imgs);
        for (imgs) |iid| {
            const raw_src = st.dom.getAttribute(iid, "src") orelse continue;
            const resolved = try security_mod.resolveUrlAlloc(st.allocator, st.current_url, raw_src);
            defer st.allocator.free(resolved);
            _ = try self.checkCsp(.img_src, resolved, null, null);
        }

        // Check <link rel="stylesheet" href="..."> against style-src.
        const links = try st.dom.getElementsByTagName(st.allocator, "link");
        defer st.allocator.free(links);
        for (links) |lid| {
            const rel = st.dom.getAttribute(lid, "rel") orelse continue;
            if (!std.ascii.eqlIgnoreCase(std.mem.trim(u8, rel, " \t\r\n"), "stylesheet")) continue;
            const raw_href = st.dom.getAttribute(lid, "href") orelse continue;
            const resolved = try security_mod.resolveUrlAlloc(st.allocator, st.current_url, raw_href);
            defer st.allocator.free(resolved);
            const nonce = st.dom.getAttribute(lid, "nonce");
            st.csp.?.position = lid;
            defer st.csp.?.position = std.math.maxInt(u32);
            _ = try self.checkCsp(.style_src_elem, resolved, nonce, null);
        }
        try self.decideAllStyles(.by_place);
    }

    /// The decisions about `<style>` elements, or null when the page has no policy.
    fn styleDecisions(self: *BrowserEngine) !?*const modern_dom_css.StyleDecisions {
        if (self.state.csp == null) return null;
        try self.decideStyles();
        return &self.state.style_decisions;
    }

    /// Asks the policies about each `<style>` that was inserted or changed since the last call. As in
    /// Chrome, a later policy or nonce does not change what was decided.
    fn decideStyles(self: *BrowserEngine) !void {
        const dom_ = &self.state.dom;
        while (dom_.firstChangedStyle()) |id| : (dom_.dropChangedStyle()) {
            if (self.state.csp != null) try self.decideStyle(id);
        }
    }

    /// Asks the policies about every `<style>`. `.by_place` applies only the policies that come
    /// before the element.
    fn decideAllStyles(self: *BrowserEngine, order: enum { by_place, now }) !void {
        const st = self.state;
        defer if (st.csp) |*csp| if (order == .by_place) {
            csp.position = std.math.maxInt(u32);
        };
        for (st.dom.nodes.items, 0..) |*n, i| {
            if (n.kind != .element or !std.mem.eql(u8, n.tag, "style")) continue;
            if (st.csp) |*csp| if (order == .by_place) {
                csp.position = @intCast(i);
            };
            try self.decideStyle(@intCast(i));
        }
    }

    fn decideStyle(self: *BrowserEngine, id: NodeId) !void {
        const st = self.state;
        if (!st.dom.isConnected(id)) return;
        const text = try st.dom.getChildText(st.allocator, id);
        defer st.allocator.free(text);
        if (text.len == 0) return;
        try st.style_decisions.ensureUnusedCapacity(st.allocator, 1);
        const allowed = try self.checkCsp(.style_src_elem, null, st.dom.getAttribute(id, "nonce"), text);
        if (!allowed) st.console.push(.err, "csp blocked inline style") catch {};
        st.style_decisions.putAssumeCapacity(id, allowed);
    }

    fn executeInlineScripts(self: *BrowserEngine) !void {
        const st = self.state;
        const scripts = try st.dom.getElementsByTagName(st.allocator, "script");
        defer st.allocator.free(scripts);

        defer if (st.csp) |*csp| {
            csp.position = std.math.maxInt(u32);
        };
        var executed: usize = 0;
        for (scripts) |sid| {
            if (st.csp) |*csp| csp.position = sid;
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
            const nonce = st.dom.getAttribute(sid, "nonce");
            if (st.dom.getAttribute(sid, "src")) |raw_src| {
                const resolved = try security_mod.resolveUrlAlloc(st.allocator, st.current_url, raw_src);
                defer st.allocator.free(resolved);
                if (!(try self.checkCsp(.script_src_elem, resolved, nonce, null))) {
                    st.console.push(.err, "csp blocked external script") catch {};
                    continue;
                }
                // External script tags without inline content are skipped unless preloaded.
                const inline_code = try st.dom.getTextContent(st.allocator, sid);
                defer st.allocator.free(inline_code);
                if (std.mem.trim(u8, inline_code, " \t\r\n").len == 0) continue;
            }
            const code = try st.dom.getTextContent(st.allocator, sid);
            defer st.allocator.free(code);
            if (std.mem.trim(u8, code, " \t\r\n").len == 0) continue;

            if (!(try self.checkCsp(.script_src_elem, null, nonce, code))) {
                st.console.push(.err, "csp blocked inline script") catch {};
                continue;
            }

            _ = self.runScript(code) catch |err| try self.noteScriptFailure("script", err);
            executed += 1;
            // While the policies after this script are not in force yet.
            try self.decideStyles();
        }
    }

    /// Logs why page code that has no caller to report to stopped. Running out of memory is returned.
    fn noteScriptFailure(self: *BrowserEngine, source: []const u8, err: anyerror) !void {
        if (err == error.OutOfMemory) return error.OutOfMemory;
        const st = self.state;
        const message = try std.fmt.allocPrint(st.allocator, "{s} error: {s}", .{ source, @errorName(err) });
        defer st.allocator.free(message);
        try st.console.push(.err, message);
    }

    /// Runs a script, then any navigation it asked for. The result is `undefined` when that
    /// replaced the document, because the value's heap went with it.
    pub fn evalJs(self: *BrowserEngine, source: []const u8) !js_v2.Value {
        const doc_id = self.state.current_doc_id;
        const result = self.runScript(source);
        try self.flushPendingNavigation();
        const val = try result;
        return if (self.state.current_doc_id == doc_id) val else .undefined;
    }

    fn runScript(self: *BrowserEngine, source: []const u8) !js_v2.Value {
        const st = self.state;
        try st.bridge.syncWrappersToDom();
        try st.devtools.trace.record(st.epoch_s, st.timers.now_ms, .script, "eval", st.current_url);
        const rewritten = try bridge_mod.rewriteDocumentCookieSourceAlloc(st.allocator, source);
        defer if (rewritten) |buf| st.allocator.free(buf);
        const exec_source = rewritten orelse source;
        st.js.resetInstructionCount();
        const val = try st.js.eval(exec_source);
        try st.js.drainMicrotasks();
        try st.bridge.syncWrappersToDom();
        return val;
    }

    fn queueNavigation(self: *BrowserEngine, nav: PendingNavigation) void {
        self.dropPendingNavigation();
        self.state.pending_nav = nav;
    }

    fn dropPendingNavigation(self: *BrowserEngine) void {
        const st = self.state;
        if (st.pending_nav) |nav| nav.deinit(st.allocator);
        st.pending_nav = null;
    }

    /// Runs the navigation that scripts asked for, then any that the new page asks for while it
    /// loads. Must only be called when no script is running.
    pub fn flushPendingNavigation(self: *BrowserEngine) anyerror!void {
        const st = self.state;
        if (st.flushing_nav) return;
        st.flushing_nav = true;
        defer st.flushing_nav = false;

        var chained: usize = 0;
        while (st.pending_nav) |nav| : (chained += 1) {
            st.pending_nav = null;
            defer nav.deinit(st.allocator);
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
                .submission => |s| try self.navigateSubmission(s.url, s.method, s.body_len),
                .location => |l| try self.navigateLocation(l.url, l.replace),
            }
        }
    }

    fn navigateLocation(self: *BrowserEngine, url: []const u8, is_replace: bool) !void {
        const st = self.state;
        if (isFragmentChange(st.current_url, url)) return self.navigateFragment(url, is_replace);
        const prev_idx = st.history_index;
        const navigated = try self.followHref(url, is_replace);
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

    pub fn activeRafCount(self: *const BrowserEngine) usize {
        return self.state.timers.activeRafCount();
    }

    pub fn stepAnimationFrame(self: *BrowserEngine) !usize {
        const st = self.state;
        const frame_ms = @max(st.timers.next_frame_ms, st.timers.now_ms +| st.timers.frame_interval_ms);
        return self.tickTimers(frame_ms -| st.timers.now_ms);
    }

    pub fn tickTimers(self: *BrowserEngine, ms: u64) !usize {
        const st = self.state;
        const target_ms = st.timers.now_ms +| ms;
        const doc_id = st.current_doc_id;
        var fired: usize = 0;

        while (fired < st.timers.max_fires_per_tick) {
            // A callback may have asked to leave. The new document starts its own timeline.
            try self.flushPendingNavigation();
            if (st.current_doc_id != doc_id) return fired;

            // Find earliest due timestamp across timers, fetch async events, and rAF frames.
            var next_timer_due: ?u64 = null;
            for (st.timers.entries.items) |e| {
                if (!e.cancelled and e.due_ms <= target_ms) {
                    next_timer_due = if (next_timer_due) |b| @min(b, e.due_ms) else e.due_ms;
                }
            }
            const next_fetch_due = st.fetch.nextAsyncDueMs(target_ms);
            const next_raf_due = st.timers.nextRafDueMs(target_ms);

            if (next_timer_due == null and next_fetch_due == null and next_raf_due == null) break;

            const run_fetch = next_fetch_due != null and
                (next_timer_due == null or next_fetch_due.? <= next_timer_due.?) and
                (next_raf_due == null or next_fetch_due.? <= next_raf_due.?);
            if (run_fetch) {
                const due_ms = next_fetch_due.?;
                st.timers.now_ms = due_ms;
                try st.bridge.syncWrappersToDom();
                st.js.resetInstructionCount();
                if (st.bridge.fetch_host) |*fh| {
                    const n = try fetch_mod.processAsyncAt(fh, due_ms);
                    fired += if (n > 0) n else 1;
                }
                st.js.drainMicrotasks() catch |err| try self.noteScriptFailure("microtask", err);
                try st.bridge.syncWrappersToDom();
                continue;
            }

            const run_raf = next_raf_due != null and
                (next_timer_due == null or next_raf_due.? < next_timer_due.?);
            if (run_raf) {
                const frame_ms = next_raf_due.?;
                st.timers.now_ms = frame_ms;
                const budget = st.timers.max_fires_per_tick - fired;
                const batch = try st.timers.takeRafBatchAlloc(st.allocator, frame_ms, budget);
                defer st.allocator.free(batch);
                for (batch) |raf| {
                    if (fired >= st.timers.max_fires_per_tick) break;
                    try st.bridge.syncWrappersToDom();
                    st.js.resetInstructionCount();
                    const ts_val: js_v2.Value = .{ .number = @floatFromInt(frame_ms) };
                    _ = st.js.inner.callValue(raf.callback, .undefined, &.{ts_val}) catch |err| try self.noteScriptFailure("rAF", err);
                    st.js.drainMicrotasks() catch |err| try self.noteScriptFailure("microtask", err);
                    try st.bridge.syncWrappersToDom();
                    fired += 1;
                }
                continue;
            }

            const next = st.timers.popNextDue(target_ms) orelse break;
            st.timers.now_ms = next.due_ms;

            try st.bridge.syncWrappersToDom();
            st.js.resetInstructionCount();
            _ = st.js.inner.callValue(next.callback, .undefined, &.{}) catch |err| try self.noteScriptFailure("timer", err);
            st.js.drainMicrotasks() catch |err| try self.noteScriptFailure("microtask", err);
            try st.bridge.syncWrappersToDom();
            fired += 1;
        }

        try self.flushPendingNavigation();
        if (st.current_doc_id != doc_id) return fired;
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

        // Enforce img-src CSP for newly mutated DOM <img> nodes before building render inputs.
        if (st.csp != null and st.dom.generation != st.last_csp_audit_generation) {
            const imgs = try st.dom.getElementsByTagName(st.allocator, "img");
            defer st.allocator.free(imgs);
            for (imgs) |iid| {
                const raw_src = st.dom.getAttribute(iid, "src") orelse continue;
                const resolved = try security_mod.resolveUrlAlloc(st.allocator, st.current_url, raw_src);
                defer st.allocator.free(resolved);
                _ = try self.checkCsp(.img_src, resolved, null, null);
            }
            st.last_csp_audit_generation = st.dom.generation;
        }

        const csp_ptr: ?*const storage_v2.policy.CspList = if (st.csp) |*c| c else null;
        const serialized = try serializeDomForRenderFiltered(
            st.allocator,
            &st.dom,
            st.current_url,
            &st.current_origin,
            csp_ptr,
            try self.styleDecisions(),
        );
        defer st.allocator.free(serialized);

        var filtered_resources: std.ArrayList(render_v2.ResourceEntry) = .empty;
        defer filtered_resources.deinit(st.allocator);
        const render_resources: []const render_v2.ResourceEntry = if (csp_ptr) |csp| blk: {
            for (st.options.resources) |entry| {
                const resolved = try security_mod.resolveUrlAlloc(st.allocator, st.current_url, entry.url);
                defer st.allocator.free(resolved);
                if (csp.allows(.img_src, &st.current_origin, resolved, null)) {
                    try filtered_resources.append(st.allocator, entry);
                }
            }
            break :blk filtered_resources.items;
        } else st.options.resources;

        var focused_buf: [16]u8 = undefined;
        const focused: ?css_v2.Attribute = if (st.dom.activeElement()) |id| .{
            .name = node_id_attribute,
            .value = std.fmt.bufPrint(&focused_buf, "{d}", .{id}) catch unreachable,
        } else null;

        var page = try render_v2.buildPage(st.allocator, serialized, .{
            .viewport_width = st.options.viewport_width,
            .viewport_height = st.options.viewport_height,
            .external_stylesheets = st.options.external_stylesheets,
            .resources = render_resources,
            .font_bytes = st.options.font_bytes,
            .background = st.options.background,
            .color_scheme = st.options.color_scheme,
            .focused = focused,
        });
        var committed = false;
        errdefer if (!committed) page.deinit();

        if (page.tree.nodes.items.len > 0) {
            const root = &page.tree.nodes.items[0];
            const vw: f32 = @floatFromInt(st.options.viewport_width);
            const vh: f32 = @floatFromInt(st.options.viewport_height);
            var content_right: f32 = 0;
            var content_bottom: f32 = 0;
            layout_v2.flow.accumulateScrollExtents(&page.tree, 0, &content_right, &content_bottom, 0);
            // Content that sticks out of the root box counts unless the page hides it.
            if (root.style.overflow_x == .hidden) content_right = 0;
            if (root.style.overflow_y == .hidden) content_bottom = 0;
            root.style.overflow_x = .auto;
            root.style.overflow_y = .auto;
            const laid_out = root.geom.padding;
            root.geom.padding.w = @min(laid_out.w, vw);
            root.geom.padding.h = @min(laid_out.h, vh);
            root.geom.scroll_size = .{
                .w = @max(root.geom.scroll_size.w, laid_out.w, root.geom.padding.w + content_right - vw),
                .h = @max(root.geom.scroll_size.h, laid_out.h, root.geom.padding.h + content_bottom - vh),
            };
            if (st.scroll_x != 0 or st.scroll_y != 0) {
                _ = try render_v2.scrollPage(&page, 0, st.scroll_x, st.scroll_y);
            }
        }

        // Perform fallible trace recording before transferring page ownership.
        try st.devtools.trace.record(st.epoch_s, st.timers.now_ms, .layout, "rebuild", st.current_url);

        if (st.cached_page) |*old| old.deinit();
        st.cached_page = page;
        committed = true;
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

    /// Scrolls the document to a position, or as close to it as its content allows.
    fn scrollTo(self: *BrowserEngine, position: [2]f32) !void {
        const st = self.state;
        if (st.scroll_x == position[0] and st.scroll_y == position[1]) return;
        _ = try self.scroll(position[0] - st.scroll_x, position[1] - st.scroll_y);
    }

    /// Brings the top of an element to the top of the viewport and moves sideways only as far as
    /// needed. Only the document scrolls, not scroll containers around the element.
    fn scrollToElement(self: *BrowserEngine, node: NodeId) !void {
        const page = try self.ensureLayout();
        const tree = &page.tree;
        const id = devtools_mod.findLayoutNodeForDom(page, node) orelse return;
        var cur = id;
        while (cur != layout_v2.invalid_node) : (cur = tree.nodes.items[cur].parent) {
            // What is fixed to the viewport is in view already.
            if (tree.nodes.items[cur].style.position == .fixed) return;
        }
        if (id == tree.root) return self.scrollTo(.{ self.state.scroll_x, 0 });
        const rect = layout_v2.getBoundingClientRect(tree, id) orelse return;
        const width: f32 = @floatFromInt(self.state.options.viewport_width);
        const before = rect.x < 0;
        const after = rect.right() > width;
        const dx: f32 = if (before == after) 0 else if (before == (rect.w <= width)) rect.x else rect.right() - width;
        _ = try self.scroll(dx, rect.y);
    }

    /// Topmost live element whose box is at a viewport point.
    pub fn hitTestDom(self: *BrowserEngine, x: f32, y: f32) !?NodeId {
        return hitTestLaidOut(try self.ensureLayout(), x, y);
    }

    /// Presses and releases the left button at a viewport point, as a human pointer.
    pub fn click(self: *BrowserEngine, x: f32, y: f32) !ClickResult {
        return self.clickAs(x, y, .human);
    }

    pub fn clickAs(self: *BrowserEngine, x: f32, y: f32, origin: input.Origin) !ClickResult {
        const pressed = try self.dispatchMouseInput(.{ .kind = .pressed, .x = x, .y = y }, origin);
        var res = ClickResult{
            .hit = pressed.hit,
            .dom_node = if (pressed.hit) pressed.target else none,
            .navigated = pressed.navigated,
            .default_prevented = pressed.default_prevented,
        };
        if (pressed.navigated) return res;

        const released = try self.dispatchMouseInput(.{ .kind = .released, .x = x, .y = y }, origin);
        res.clicked = released.clicked;
        res.default_prevented = res.default_prevented or released.default_prevented;
        res.navigated = released.navigated;
        res.submitted = released.submitted;
        if (!released.navigated) {
            if (self.state.dom.activeElement()) |active| {
                if (active == res.dom_node or self.state.dom.isAncestor(active, res.dom_node)) res.focused_node = active;
            }
        }
        return res;
    }

    /// Types into the focused element, one key press per character, as a human keyboard.
    pub fn typeText(self: *BrowserEngine, text: []const u8) !void {
        if (self.state.dom.activeElement() == null) return error.NoFocusedInput;
        _ = try self.typeTextAs(text, .human);
    }

    pub fn typeTextAs(self: *BrowserEngine, text: []const u8, origin: input.Origin) !input.Outcome {
        return self.typeTextInto(null, text, origin);
    }

    /// Types into the focused element. With `target`, typing stops once that element loses focus.
    pub fn typeTextInto(self: *BrowserEngine, target: ?NodeId, text: []const u8, origin: input.Origin) !input.Outcome {
        const st = self.state;
        try st.bridge.syncWrappersToDom();
        var buf: [48]u8 = undefined;
        // The text itself stays out of the trace because it may be a password.
        const detail = std.fmt.bufPrint(&buf, "bytes={d}", .{text.len}) catch unreachable;
        try self.traceInput("typeText", detail, origin);
        const doc_id = st.current_doc_id;
        return self.settleInput(doc_id, input.typeText(InputHost{ .engine = self }, &st.input_states, text, origin, target));
    }

    pub fn dispatchMouseInput(self: *BrowserEngine, event: input.MouseInput, origin: input.Origin) !input.Outcome {
        const st = self.state;
        try st.bridge.syncWrappersToDom();
        var buf: [1400]u8 = undefined;
        const detail = std.fmt.bufPrint(&buf, "x={d:.2} y={d:.2} button={s}", .{ event.x, event.y, @tagName(event.button) }) catch "";
        try self.traceInput(switch (event.kind) {
            .pressed => "mousePressed",
            .released => "mouseReleased",
            .moved => "mouseMoved",
            .wheel => "mouseWheel",
        }, detail, origin);
        const doc_id = st.current_doc_id;
        return self.settleInput(doc_id, input.dispatchMouse(InputHost{ .engine = self }, &st.input_states, event, origin));
    }

    pub fn dispatchKeyInput(self: *BrowserEngine, event: input.KeyInput, origin: input.Origin) !input.Outcome {
        const st = self.state;
        try st.bridge.syncWrappersToDom();

        try self.traceInput(switch (event.kind) {
            .key_down => "keyDown",
            .raw_key_down => "rawKeyDown",
            .char => "char",
            .key_up => "keyUp",
        }, input.loggedKeyName(event), origin);
        const doc_id = st.current_doc_id;
        return self.settleInput(doc_id, input.dispatchKey(InputHost{ .engine = self }, &st.input_states, event, origin));
    }

    /// Inserts text at the focused field without key events (CDP `Input.insertText`).
    pub fn insertText(self: *BrowserEngine, text: []const u8) !input.Outcome {
        const st = self.state;
        try st.bridge.syncWrappersToDom();
        try self.traceInput("insertText", "", .human);
        const doc_id = st.current_doc_id;
        return self.settleInput(doc_id, input.insertText(InputHost{ .engine = self }, &st.input_states, text, .human));
    }

    /// Focuses an element with focus events. Returns false when it cannot take focus.
    pub fn focusNode(self: *BrowserEngine, node: NodeId) !bool {
        try self.state.bridge.syncWrappersToDom();
        const moved = input.moveFocus(InputHost{ .engine = self }, node) catch |err| switch (err) {
            error.InputDocumentReplaced => return true,
            else => return err,
        };
        try self.flushPendingNavigation();
        return moved;
    }

    /// Finishes one input action: runs any navigation its listeners requested.
    fn settleInput(self: *BrowserEngine, doc_id: u64, result: anyerror!input.Outcome) !input.Outcome {
        var outcome = result catch |err| {
            // A navigation asked for before the failure must not run during a later call.
            if (err != error.OutOfMemory) self.flushPendingNavigation() catch {};
            return err;
        };
        try self.flushPendingNavigation();
        if (self.state.current_doc_id != doc_id) outcome.navigated = true;
        return outcome;
    }

    fn traceInput(self: *BrowserEngine, name: []const u8, detail: []const u8, origin: input.Origin) !void {
        const st = self.state;
        try st.devtools.trace.recordWithOrigin(st.epoch_s, st.timers.now_ms, .input, name, detail, origin);
    }

    /// Number of human presses and key presses so far. Agent input never changes this.
    pub fn humanGestureCount(self: *const BrowserEngine) u64 {
        return self.state.human_gestures;
    }

    /// Whether a human has interacted with the current document.
    pub fn hasHumanActivation(self: *const BrowserEngine) bool {
        return self.state.human_activated;
    }

    /// Identifies the loaded document; every navigation or reload changes it.
    pub fn documentId(self: *const BrowserEngine) u64 {
        return self.state.current_doc_id;
    }

    /// Revision of the displayed page within the current document. It changes whenever the URL,
    /// DOM, form state, focus, scroll position, viewport, or color scheme changed since the last call.
    pub fn documentRevision(self: *BrowserEngine) !u64 {
        const st = self.state;
        try st.bridge.syncWrappersToDom();
        var url_hash: [std.crypto.hash.sha2.Sha256.digest_length]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(st.current_url, &url_hash, .{});
        const key = RevisionKey{
            .url_hash = url_hash,
            .generation = st.dom.generation,
            .scroll_x = st.scroll_x,
            .scroll_y = st.scroll_y,
            .viewport_width = st.options.viewport_width,
            .viewport_height = st.options.viewport_height,
            .color_scheme = st.options.color_scheme,
        };
        if (st.revision_key == null or !std.meta.eql(st.revision_key.?, key)) {
            st.revision += 1;
            st.revision_key = key;
        }
        return st.revision;
    }

    pub fn submitForm(self: *BrowserEngine, selector: []const u8) !bool {
        const st = self.state;
        try st.bridge.syncWrappersToDom();
        const form_id = (try st.dom.querySelector(st.allocator, selector)) orelse return error.FormNotFound;
        const submitted = try self.submitFormNode(form_id, null);
        try self.flushPendingNavigation();
        return submitted;
    }

    /// Submits a form for the user. Must only be called when no script is running.
    fn submitFormNode(self: *BrowserEngine, form_id: NodeId, submitter_id: ?NodeId) !bool {
        const nav = try self.prepareFormSubmission(form_id, submitter_id, false) orelse return false;
        defer nav.deinit(self.state.allocator);
        self.dropPendingNavigation();
        try self.navigateSubmission(nav.submission.url, nav.submission.method, nav.submission.body_len);
        return true;
    }

    /// Validates the form, fires `submit`, and records the submission. Returns the navigation
    /// that completes it, or null when the page or the constraints stopped it.
    fn prepareFormSubmission(
        self: *BrowserEngine,
        form_id: NodeId,
        submitter_id: ?NodeId,
        bypass_validation_and_event: bool,
    ) !?PendingNavigation {
        const st = self.state;
        if (!st.dom.isConnected(form_id)) return null;
        if (!bypass_validation_and_event) {
            if (!forms_mod.shouldSkipValidation(&st.dom, form_id, submitter_id)) {
                var unhandled: std.ArrayList(NodeId) = .empty;
                defer unhandled.deinit(st.allocator);
                const vres = try forms_mod.validateFormReporting(st.allocator, &st.dom, &st.events, form_id, true, &unhandled);
                try st.bridge.syncWrappersToDom();
                if (!vres.valid) {
                    try self.focusFirst(unhandled.items);
                    return null;
                }
            }

            var ev = dom_runtime_v2.Event{
                .type_name = "submit",
                .bubbles = true,
                .cancelable = true,
                .is_trusted = true,
            };
            const not_prevented = try st.events.dispatch(&st.dom, form_id, &ev);
            try st.bridge.syncWrappersToDom();
            if (!not_prevented or !st.dom.isConnected(form_id)) return null;
        }

        const base_url = if (std.mem.indexOf(u8, st.current_url, "://") != null)
            st.current_url
        else
            "http://localhost/";

        var req = try forms_mod.prepareSubmission(
            st.allocator,
            &st.dom,
            form_id,
            submitter_id,
            base_url,
        );
        defer req.deinit(st.allocator);

        try self.checkUrlAllowed(req.url);
        if (!try self.checkCsp(.form_action, req.url, null, null)) {
            st.console.push(.err, "csp blocked form submission") catch {};
            return null;
        }

        const nav_url = try st.allocator.dupe(u8, req.url);
        errdefer st.allocator.free(nav_url);
        var committed = false;
        const url_dup = try st.allocator.dupe(u8, req.url);
        errdefer if (!committed) st.allocator.free(url_dup);
        const body_dup = try st.allocator.dupe(u8, req.body);
        errdefer if (!committed) st.allocator.free(body_dup);
        const ct_dup: ?[]u8 = if (req.content_type) |ct| try st.allocator.dupe(u8, ct) else null;
        errdefer if (!committed) if (ct_dup) |ct| st.allocator.free(ct);

        if (st.last_submission) |*old| old.deinit(st.allocator);
        st.last_submission = .{
            .method = req.method,
            .url = url_dup,
            .body = body_dup,
            .content_type = ct_dup,
        };
        committed = true;
        return .{ .submission = .{ .url = nav_url, .method = req.method, .body_len = req.body.len } };
    }

    /// Navigates if a registered route matches the submitted URL; otherwise leaves the submission
    /// to the host and emits CDP Network events for it.
    fn navigateSubmission(
        self: *BrowserEngine,
        url: []const u8,
        method: dom_runtime_v2.forms.FormMethod,
        body_len: usize,
    ) !void {
        const st = self.state;
        if (try self.navigateToRoute(url)) return;
        // Preparing a submission records it, and only the last one prepared is still pending.
        if (st.last_submission) |sent| try self.noteUnloadedNavigation(sent.method, sent.url, sent.body, sent.content_type);
        const req_id = st.devtools.nextRequestId();
        const method_name = if (method == .POST) "POST" else "GET";
        try st.devtools.noteNetworkRequestWillBeSent(st.epoch_s, st.timers.now_ms, req_id, url, method_name, "Document");
        try st.devtools.noteNetworkResponseReceived(st.epoch_s, st.timers.now_ms, req_id, url, 200, "OK", "text/html", &.{}, "Document");
        try st.devtools.noteNetworkLoadingFinished(st.epoch_s, st.timers.now_ms, req_id, body_len);
    }

    /// Follows a link or `location` URL. Returns whether a new document was loaded.
    fn followHref(self: *BrowserEngine, href_raw: []const u8, replace_fragment: bool) !bool {
        const st = self.state;
        const href = std.mem.trim(u8, href_raw, " \t\r\n");
        // Script URLs are not supported, and running one would not leave the document either.
        if (std.ascii.startsWithIgnoreCase(href, "javascript:")) return false;

        var resolved_buf: [net_v1.url.max_url_bytes]u8 = undefined;
        var current_buf: [net_v1.url.max_url_bytes]u8 = undefined;
        // Without its fragment, because that is how routes are registered.
        var resolved = href;
        var url_buf: [net_v1.url.max_url_bytes]u8 = undefined;
        var url = href;
        var normalized = false;
        if (net_v1.url.Url.parse(st.current_url)) |base| {
            if (net_v1.url.Url.resolveWithBaseHref(&base, null, href)) |u| {
                if (u.formatHref(&resolved_buf)) |s| {
                    normalized = true;
                    resolved = s;
                    url = u.formatHrefWithFragment(&url_buf) catch s;
                    const current = base.formatHref(&current_buf) catch "";
                    const same_document = u.has_fragment and std.mem.eql(u8, s, current);
                    if (same_document) return self.followFragment(u.fragment_buf[0..u.fragment_len], replace_fragment);
                } else |_| {}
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
            try self.navigateHtmlWithHeaders(resolved, "<!doctype html><html><head></head><body></body></html>", .{});
            return true;
        }
        const route = self.findRouteEntry(resolved) orelse self.findRouteEntry(href) orelse {
            try self.noteUnloadedNavigation(.GET, url, "", null);
            return false;
        };
        try self.navigateMatchedRoute(url, route);
        return true;
    }

    fn followFragment(self: *BrowserEngine, fragment: []const u8, is_replace: bool) !bool {
        const st = self.state;
        const current = st.current_url;
        const base = current[0 .. std.mem.indexOfScalar(u8, current, '#') orelse current.len];
        const url = try std.fmt.allocPrint(st.allocator, "{s}#{s}", .{ base, fragment });
        defer st.allocator.free(url);
        try self.noteFollowedHref(url);
        try self.navigateFragment(url, is_replace);
        return false;
    }

    fn noteFollowedHref(self: *BrowserEngine, url: []const u8) !void {
        const st = self.state;
        const copy = try st.allocator.dupe(u8, url);
        if (st.last_navigated_href) |old| st.allocator.free(old);
        st.last_navigated_href = copy;
    }

    /// Moves to another fragment of the current document, which stays loaded.
    fn navigateFragment(self: *BrowserEngine, url: []const u8, is_replace: bool) !void {
        const st = self.state;
        const old_url = try st.allocator.dupe(u8, st.current_url);
        defer st.allocator.free(old_url);
        const same_url = std.mem.eql(u8, old_url, url);
        hostHistoryPushState(st, "null", url, is_replace or same_url) catch |err| switch (err) {
            // Documents with an opaque origin cannot change their URL.
            error.SecurityError => return,
            else => return err,
        };
        // Moving the focus runs listeners, which can change the current URL.
        const new_url = try st.allocator.dupe(u8, st.current_url);
        defer st.allocator.free(new_url);
        try st.bridge.refreshLocationObject();
        try st.bridge.refreshHistoryObject();
        try self.scrollToFragment();
        if (!same_url) try st.bridge.dispatchHashChange(old_url, new_url);
    }

    /// Scrolls to what the current URL's fragment names and moves focus there, or off the element
    /// that has it when the target cannot take focus. A name that matches nothing changes nothing.
    fn scrollToFragment(self: *BrowserEngine) !void {
        const st = self.state;
        try st.bridge.syncWrappersToDom();
        const hash = std.mem.indexOfScalar(u8, st.current_url, '#') orelse return;
        const fragment = try st.allocator.dupe(u8, st.current_url[hash + 1 ..]);
        defer st.allocator.free(fragment);
        const target = try self.findFragmentTarget(fragment) orelse blk: {
            const decoded = std.Uri.percentDecodeInPlace(fragment);
            if (decoded.len == 0) return self.scrollTo(.{ 0, 0 });
            break :blk try self.findFragmentTarget(decoded) orelse {
                if (std.ascii.eqlIgnoreCase(decoded, "top")) try self.scrollTo(.{ 0, 0 });
                return;
            };
        };

        try self.scrollToElement(target);
        const takes_focus = st.dom.isFocusable(target) and try self.isBeingRendered(target);
        _ = try input.moveFocus(InputHost{ .engine = self }, if (takes_focus) target else null);
        st.dom.focus_start = target;
    }

    /// Focuses the first of `nodes` that can take focus, with focus events.
    fn focusFirst(self: *BrowserEngine, nodes: []const NodeId) !void {
        for (nodes) |node| {
            if (!self.state.dom.isFocusable(node) or !try self.isBeingRendered(node)) continue;
            return self.moveScriptFocus(node);
        }
    }

    fn moveScriptFocus(self: *BrowserEngine, target: ?NodeId) !void {
        _ = input.moveFocus(InputHost{ .engine = self }, target) catch |err| switch (err) {
            error.InputDocumentReplaced => {},
            else => return err,
        };
    }

    /// Whether `node` has a visible box, which may be empty.
    fn isBeingRendered(self: *BrowserEngine, node: NodeId) !bool {
        const page = try self.ensureLayout();
        const id = devtools_mod.findLayoutNodeForDom(page, node) orelse return false;
        return page.tree.nodes.items[id].style.visible;
    }

    fn findFragmentTarget(self: *BrowserEngine, name: []const u8) !?NodeId {
        const st = self.state;
        if (name.len == 0) return null;
        if (st.dom.getElementById(name)) |id| return id;
        const anchors = try st.dom.getElementsByTagName(st.allocator, "a");
        defer st.allocator.free(anchors);
        for (anchors) |id| {
            if (std.mem.eql(u8, st.dom.getAttribute(id, "name") orelse continue, name)) return id;
        }
        return null;
    }

    fn findRouteEntry(self: *const BrowserEngine, url: []const u8) ?*const RouteEntry {
        for (self.state.routes.items) |*r| {
            if (std.mem.eql(u8, r.url, url)) return r;
        }
        return null;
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
            .cookie_count = st.profile.cookies.count(),
            .csp_violations = self.cspViolations().len,
            .trace_entries = st.devtools.trace.len(),
        };
    }

    /// Helper: returns the border rect of an element by `id` in the current layout.
    pub fn elementRectById(self: *BrowserEngine, elem_id: []const u8) !?layout_v2.Rect {
        const page = try self.ensureLayout();
        const lid = page.findLayoutNodeById(elem_id) orelse return null;
        return page.tree.nodes.items[lid].geom.border;
    }
};

/// Adapts the engine to the shared input translator in `devtools_v2.input`.
const InputHost = struct {
    engine: *BrowserEngine,

    pub fn inputDom(self: InputHost) *Dom {
        return &self.engine.state.dom;
    }

    pub fn inputDispatcher(self: InputHost) *dom_runtime_v2.EventDispatcher {
        return &self.engine.state.events;
    }

    pub fn inputEpoch(self: InputHost) u64 {
        return self.engine.state.current_doc_id;
    }

    pub fn inputHitTest(self: InputHost, x: f32, y: f32) anyerror!?NodeId {
        return self.engine.hitTestDom(x, y);
    }

    pub fn inputIsRendered(self: InputHost, id: NodeId) anyerror!bool {
        const page = try self.engine.ensureLayout();
        const li = devtools_mod.findLayoutNodeForDom(page, id) orelse return false;
        const ln = page.tree.getNode(li) orelse return false;
        return ln.style.visible and ln.geom.border.w > 0 and ln.geom.border.h > 0;
    }

    pub fn inputIsVisible(self: InputHost, id: NodeId) anyerror!bool {
        return self.engine.isBeingRendered(id);
    }

    pub fn inputScrollOffset(self: InputHost) [2]f64 {
        return .{ self.engine.state.scroll_x, self.engine.state.scroll_y };
    }

    pub fn inputScroll(self: InputHost, dx: f64, dy: f64) anyerror!void {
        _ = try self.engine.scroll(@floatCast(dx), @floatCast(dy));
    }

    pub fn inputSettle(self: InputHost) anyerror!void {
        try self.engine.state.bridge.syncWrappersToDom();
    }

    pub fn inputMutated(self: InputHost) anyerror!void {
        try self.engine.state.bridge.refreshAllWrappers();
    }

    pub fn inputHumanGesture(self: InputHost) void {
        self.engine.state.human_gestures += 1;
        self.engine.state.human_activated = true;
    }

    pub fn inputSubmit(self: InputHost, form: NodeId, submitter: ?NodeId) anyerror!bool {
        return self.engine.submitFormNode(form, submitter);
    }

    pub fn inputFollowLink(self: InputHost, href: []const u8) anyerror!bool {
        // A navigation that a listener asked for stays queued unless the link replaces the document.
        return self.engine.followHref(href, false);
    }

    pub fn inputFollowPending(self: InputHost) anyerror!void {
        try self.engine.flushPendingNavigation();
    }
};

/// Incremental HTML document ingestion handle backed by `html_v2.StreamParser`.
pub const DocumentStream = struct {
    engine: *BrowserEngine,
    parser: html_v2.StreamParser,
    url: []u8,
    csp_header: ?[]u8 = null,
    raw_html: std.ArrayList(u8) = .empty,
    total_bytes: usize = 0,
    finished: bool = false,

    pub fn feed(self: *DocumentStream, chunk: []const u8) !void {
        if (self.finished) return error.StreamAlreadyFinished;
        try self.parser.feed(chunk);
        try self.raw_html.appendSlice(self.engine.state.allocator, chunk);
        self.total_bytes += chunk.len;
    }

    pub fn finish(self: *DocumentStream) !void {
        if (self.finished) return error.StreamAlreadyFinished;
        const st = self.engine.state;
        const alloc = st.allocator;

        var parsed = try self.parser.finish();
        defer parsed.deinit();
        self.finished = true;

        var dom_transferred = false;
        var new_dom = try modern_dom_css.domFromParsedHtml(alloc, &parsed, st.options.limits.dom);
        errdefer if (!dom_transferred) new_dom.deinit();

        try st.history.ensureUnusedCapacity(alloc, 1);
        var in_history = false;
        const u_snap = try alloc.dupe(u8, self.url);
        errdefer if (!in_history) alloc.free(u_snap);
        const h_snap = try alloc.dupe(u8, self.raw_html.items);
        errdefer if (!in_history) alloc.free(h_snap);
        const csp_snap: ?[]u8 = if (self.csp_header) |c| try alloc.dupe(u8, c) else null;
        errdefer if (!in_history) if (csp_snap) |c| alloc.free(c);

        dom_transferred = true;
        try self.engine.loadDocumentFromDom(self.url, new_dom, self.total_bytes, self.csp_header);

        if (st.history_index) |idx| {
            var trim_idx = idx + 1;
            while (trim_idx < st.history.items.len) : (trim_idx += 1) {
                st.history.items[trim_idx].deinit(alloc);
            }
            st.history.items.len = idx + 1;
        }
        if (st.history.items.len >= st.options.limits.max_history) {
            st.history.items[0].deinit(alloc);
            _ = st.history.orderedRemove(0);
        }

        st.history.appendAssumeCapacity(.{
            .url = u_snap,
            .html = h_snap,
            .csp_header = csp_snap,
            .doc_id = st.current_doc_id,
            .state_json = null,
        });
        in_history = true;
        st.history_index = st.history.items.len - 1;
        try st.bridge.refreshHistoryObject();
        try self.engine.flushPendingNavigation();
    }

    pub fn deinit(self: *DocumentStream) void {
        const alloc = self.engine.state.allocator;
        self.parser.deinit();
        self.raw_html.deinit(alloc);
        alloc.free(self.url);
        if (self.csp_header) |c| alloc.free(c);
        self.* = undefined;
    }
};

/// The policies of the response header and of each `<meta>` in the head, or null without any. The
/// parser numbers nodes in document order, so an element's id says which `<meta>` came before it.
fn collectCsp(allocator: std.mem.Allocator, header: ?[]const u8, doc: *const Dom) !?storage_v2.policy.CspList {
    var list = storage_v2.policy.CspList.init(allocator);
    errdefer list.deinit();
    if (header) |value| try list.addHeader(value);

    try addMetaPolicies(&list, doc, false);
    return if (list.entries.items.len > 0) list else null;
}

/// The next `<meta>` with a policy that `list` does not have, from `start` on among its siblings.
fn newMetaPolicy(list: ?*const storage_v2.policy.CspList, doc: *const Dom, start: NodeId) ?NodeId {
    var id = start;
    while (doc.get(id)) |n| : (id = n.next_sibling) {
        if (n.kind != .element or !std.mem.eql(u8, n.tag, "meta") or !doc.hasAttribute(id, "content")) continue;
        if (list) |known| if (known.hasMeta(id)) continue;
        const equiv = doc.getAttribute(id, "http-equiv") orelse continue;
        if (std.ascii.eqlIgnoreCase(equiv, "content-security-policy")) return id;
    }
    return null;
}

fn headStart(doc: *const Dom) NodeId {
    return if (doc.get(doc.head_id)) |head| head.first_child else none;
}

/// Adds the policies of the `<meta>` elements in the head that `list` does not have yet.
fn addMetaPolicies(list: *storage_v2.policy.CspList, doc: *const Dom, by_script: bool) !void {
    var start = headStart(doc);
    while (newMetaPolicy(list, doc, start)) |id| : (start = doc.get(id).?.next_sibling) {
        try list.addMeta(doc.getAttribute(id, "content").?, id, by_script);
    }
}

fn hostStyleDecisions(ctx: ?*anyopaque) anyerror!?*const modern_dom_css.StyleDecisions {
    var eng = engineFromCtx(ctx);
    return eng.styleDecisions();
}

/// Script may have put a `<style>` or a `<meta>` policy into the document. As in Chrome, the policies
/// that one call inserts do not apply to the styles that it inserts.
fn hostDocumentChanged(ctx: ?*anyopaque) anyerror!void {
    const st: *EngineState = @ptrCast(@alignCast(ctx.?));
    var eng = engineFromCtx(ctx);
    try eng.decideStyles();
    if (st.csp_generation == st.dom.generation) return;
    if (newMetaPolicy(if (st.csp) |*list| list else null, &st.dom, headStart(&st.dom)) == null) {
        st.csp_generation = st.dom.generation;
        return;
    }
    if (st.csp) |*list| {
        try addMetaPolicies(list, &st.dom, true);
    } else {
        // What is in the document already was allowed without a policy.
        try eng.decideAllStyles(.now);
        var list = storage_v2.policy.CspList.init(st.allocator);
        errdefer list.deinit();
        try addMetaPolicies(&list, &st.dom, true);
        if (list.entries.items.len > 0) st.csp = list;
    }
    st.csp_generation = st.dom.generation;
}

/// Whether going from `current` to `target` only moves to a fragment of the same document.
fn isFragmentChange(current: []const u8, target: []const u8) bool {
    const target_hash = std.mem.indexOfScalar(u8, target, '#') orelse return false;
    const current_hash = std.mem.indexOfScalar(u8, current, '#') orelse current.len;
    return std.mem.eql(u8, current[0..current_hash], target[0..target_hash]);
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

/// Topmost live element whose box is at a viewport point of an already laid out page.
pub fn hitTestLaidOut(page: *const render_v2.PageContext, x: f32, y: f32) ?NodeId {
    const hit = render_v2.hitTestPage(page, x, y) orelse return null;
    return resolveRenderHitToDom(page, hit.dom_node);
}

pub fn resolveRenderHitToDom(page: *const render_v2.PageContext, hit_dom: html_v2.tree.NodeId) ?NodeId {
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

/// Names each element's live node in the serialized page.
const node_id_attribute = "data-zbe-nid";

/// Serializes a live `dom_runtime_v2.Dom` into HTML for `render_v2`, stamping
/// `data-zbe-nid="<id>"` on each element for exact hit-test-to-DOM mapping and
/// reflecting live `form_state` values/checked attributes.
const RenderCspFilter = struct {
    current_url: []const u8,
    current_origin: *const storage_v2.Origin,
    csp: *const storage_v2.policy.CspList,
    styles: *const modern_dom_css.StyleDecisions,
};

pub fn serializeDomForRender(allocator: std.mem.Allocator, doc: *const Dom) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    if (doc.root != none) {
        try serializeNodeRec(allocator, doc, doc.root, &out, 0, null);
    }
    return out.toOwnedSlice(allocator);
}

fn serializeDomForRenderFiltered(
    allocator: std.mem.Allocator,
    doc: *const Dom,
    current_url: []const u8,
    current_origin: *const storage_v2.Origin,
    csp: ?*const storage_v2.policy.CspList,
    styles: ?*const modern_dom_css.StyleDecisions,
) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    const filter: ?RenderCspFilter = if (csp) |c| .{
        .current_url = current_url,
        .current_origin = current_origin,
        .csp = c,
        .styles = styles.?,
    } else null;
    if (doc.root != none) {
        try serializeNodeRec(allocator, doc, doc.root, &out, 0, filter);
    }
    return out.toOwnedSlice(allocator);
}

fn serializeNodeRec(
    allocator: std.mem.Allocator,
    doc: *const Dom,
    id: NodeId,
    out: *std.ArrayList(u8),
    depth: usize,
    csp_filter: ?RenderCspFilter,
) !void {
    if (depth > doc.limits.max_depth) return;
    if (out.items.len >= max_serialize_bytes) return error.SerializeLimitExceeded;

    const n = doc.get(id) orelse return;
    switch (n.kind) {
        .document => {
            var child = n.first_child;
            while (child != none) {
                try serializeNodeRec(allocator, doc, child, out, depth + 1, csp_filter);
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

            const is_img = std.ascii.eqlIgnoreCase(n.tag, "img");
            const has_live_value = n.form_state.value != null;
            const has_live_checked = n.form_state.checked != null;

            for (n.attrs.items) |a| {
                if (std.ascii.eqlIgnoreCase(a.name, "data-zbe-nid")) continue;
                if (has_live_value and std.ascii.eqlIgnoreCase(a.name, "value")) continue;
                if (has_live_checked and std.ascii.eqlIgnoreCase(a.name, "checked")) continue;
                if (is_img and std.ascii.eqlIgnoreCase(a.name, "src")) {
                    if (csp_filter) |f| {
                        const resolved = try security_mod.resolveUrlAlloc(allocator, f.current_url, a.value);
                        defer allocator.free(resolved);
                        if (!f.csp.allows(.img_src, f.current_origin, resolved, null)) {
                            continue;
                        }
                    }
                }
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
                    const applies = modern_dom_css.styleApplies(if (csp_filter) |f| f.styles else null, id);
                    var child = if (applies) n.first_child else none;
                    while (child != none) {
                        const cn = doc.get(child) orelse break;
                        if (cn.kind == .text) try out.appendSlice(allocator, cn.text);
                        child = cn.next_sibling;
                    }
                } else {
                    var child = n.first_child;
                    while (child != none) {
                        try serializeNodeRec(allocator, doc, child, out, depth + 1, csp_filter);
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

// ---------------------------------------------------------------------------
// HostCallbacks trampolines for Bridge (history, location, form submit)
// ---------------------------------------------------------------------------

fn engineFromCtx(ctx: ?*anyopaque) BrowserEngine {
    const st: *EngineState = @ptrCast(@alignCast(ctx.?));
    return .{ .state = st };
}

fn hostHistoryPushState(ctx: ?*anyopaque, state_json: []const u8, url_opt: ?[]const u8, is_replace: bool) anyerror!void {
    const st: *EngineState = @ptrCast(@alignCast(ctx.?));
    const alloc = st.allocator;

    const resolved_url: []u8 = if (url_opt) |raw_u| blk: {
        const res = try security_mod.resolveUrlAlloc(alloc, st.current_url, raw_u);
        errdefer alloc.free(res);
        // Same-origin enforcement per HTML History spec.
        var target_origin = storage_v2.Origin.fromUrl(alloc, res) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return error.SecurityError,
        };
        defer target_origin.deinit(alloc);
        if (!st.current_origin.isSameOrigin(&target_origin)) {
            return error.SecurityError;
        }
        break :blk res;
    } else try alloc.dupe(u8, st.current_url);
    errdefer alloc.free(resolved_url);

    const state_dup = try alloc.dupe(u8, state_json);
    errdefer alloc.free(state_dup);

    if (st.history_index == null) {
        const html_dup = try alloc.dupe(u8, "");
        errdefer alloc.free(html_dup);
        const u_snap = try alloc.dupe(u8, resolved_url);
        errdefer alloc.free(u_snap);
        try st.history.append(alloc, .{
            .url = u_snap,
            .html = html_dup,
            .doc_id = st.current_doc_id,
            .state_json = state_dup,
        });
        st.history_index = st.history.items.len - 1;
    } else if (is_replace) {
        const idx = st.history_index.?;
        const u_snap = try alloc.dupe(u8, resolved_url);
        alloc.free(st.history.items[idx].url);
        st.history.items[idx].url = u_snap;
        if (st.history.items[idx].state_json) |old_s| alloc.free(old_s);
        st.history.items[idx].state_json = state_dup;
        st.history.items[idx].doc_id = st.current_doc_id;
    } else {
        const idx = st.history_index.?;
        try st.history.ensureUnusedCapacity(alloc, 1);
        const html_dup = try alloc.dupe(u8, st.history.items[idx].html);
        errdefer alloc.free(html_dup);
        const csp_dup: ?[]u8 = if (st.history.items[idx].csp_header) |c| try alloc.dupe(u8, c) else null;
        errdefer if (csp_dup) |c| alloc.free(c);
        const u_snap = try alloc.dupe(u8, resolved_url);
        errdefer alloc.free(u_snap);
        st.history.items[idx].scroll = .{ st.scroll_x, st.scroll_y };

        // Truncate forward entries.
        var trim_idx = idx + 1;
        while (trim_idx < st.history.items.len) : (trim_idx += 1) {
            st.history.items[trim_idx].deinit(alloc);
        }
        st.history.items.len = idx + 1;

        if (st.history.items.len >= st.options.limits.max_history) {
            st.history.items[0].deinit(alloc);
            _ = st.history.orderedRemove(0);
        }

        st.history.appendAssumeCapacity(.{
            .url = u_snap,
            .html = html_dup,
            .csp_header = csp_dup,
            .doc_id = st.current_doc_id,
            .state_json = state_dup,
        });
        st.history_index = st.history.items.len - 1;
    }

    alloc.free(st.current_url);
    st.current_url = resolved_url;
}

fn hostHistoryGo(ctx: ?*anyopaque, delta: i32) anyerror!bool {
    var eng = engineFromCtx(ctx);
    // Calls add up: two back() calls in one script go back two entries.
    const queued: i32 = if (eng.state.pending_nav) |nav| (if (nav == .traverse) nav.traverse else 0) else 0;
    eng.queueNavigation(if (delta == 0) .reload else .{ .traverse = queued +| delta });
    return true;
}

fn hostHistoryLength(ctx: ?*anyopaque) usize {
    const st: *EngineState = @ptrCast(@alignCast(ctx.?));
    return st.history.items.len;
}

fn hostHistoryStateJson(ctx: ?*anyopaque) ?[]const u8 {
    const st: *EngineState = @ptrCast(@alignCast(ctx.?));
    const idx = st.history_index orelse return null;
    if (idx >= st.history.items.len) return null;
    return st.history.items[idx].state_json;
}

fn hostLocationAssign(ctx: ?*anyopaque, raw_url: []const u8, is_replace: bool) anyerror!void {
    var eng = engineFromCtx(ctx);
    const st = eng.state;
    const resolved = try security_mod.resolveUrlAlloc(st.allocator, st.current_url, raw_url);
    errdefer st.allocator.free(resolved);

    try eng.checkUrlAllowed(resolved);

    eng.queueNavigation(.{ .location = .{ .url = resolved, .replace = is_replace } });
}

fn hostLocationReload(ctx: ?*anyopaque) anyerror!void {
    var eng = engineFromCtx(ctx);
    eng.queueNavigation(.reload);
}

fn hostSubmitForm(ctx: ?*anyopaque, form_id: NodeId, submitter_id: ?NodeId, bypass: bool) anyerror!bool {
    var eng = engineFromCtx(ctx);
    const nav = try eng.prepareFormSubmission(form_id, submitter_id, bypass) orelse return false;
    eng.queueNavigation(nav);
    return true;
}

fn hostFocusFirst(ctx: ?*anyopaque, nodes: []const NodeId) anyerror!void {
    var eng = engineFromCtx(ctx);
    try eng.focusFirst(nodes);
}

fn hostBlurElement(ctx: ?*anyopaque, node: NodeId) anyerror!void {
    var eng = engineFromCtx(ctx);
    if (eng.state.dom.activeElement() == node) try eng.moveScriptFocus(null);
}
