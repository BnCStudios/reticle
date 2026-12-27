const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const storage_mod = @import("storage");
const bridge_mod = @import("bridge.zig");
const console_mod = @import("console.zig");
const devtools_mod = @import("devtools.zig");
const csp_mod = @import("engine/csp.zig");
const document_load_mod = @import("engine/document_load.zig");
const document_stream_mod = @import("engine/document_stream.zig");
const files_mod = @import("engine/files.zig");
const fragment_mod = @import("engine/fragment.zig");
const history_mod = @import("engine/history.zig");
const host_callbacks_mod = @import("engine/host_callbacks.zig");
const images_mod = @import("engine/images.zig");
const input_glue_mod = @import("engine/input_glue.zig");
const layout_mod = @import("engine/layout.zig");
const loads_mod = @import("engine/loads.zig");
const module_scripts_mod = @import("engine/module_scripts.zig");
const navigation_mod = @import("engine/navigation.zig");
const options_mod = @import("engine/options.zig");
const profile_mod = @import("engine/profile.zig");
const render_html_mod = @import("engine/render_html.zig");
const request_policy_mod = @import("engine/request_policy.zig");
const revision_mod = @import("engine/revision.zig");
const routes_mod = @import("engine/routes.zig");
const scripts_mod = @import("engine/scripts.zig");
const scroll_mod = @import("engine/scroll.zig");
const state_mod = @import("engine/state.zig");
const streams_mod = @import("engine/streams.zig");
const style_mod = @import("engine/style.zig");
const submission_mod = @import("engine/submission.zig");
const ticks_mod = @import("engine/ticks.zig");
const fetch_mod = @import("fetch.zig");
const storage_bindings_mod = @import("storage_bindings.zig");
const streaming_mod = @import("streaming.zig");
const timers_mod = @import("timers.zig");

const Dom = dom_runtime_mod.Dom;
const hostCallbacks = host_callbacks_mod.hostCallbacks;

pub const max_viewport_dim = options_mod.max_viewport_dim;
pub const EngineLimits = options_mod.EngineLimits;
pub const EngineOptions = options_mod.EngineOptions;
pub const TimeZone = js_mod.Zone;
pub const loads = loads_mod;
pub const ClickResult = options_mod.ClickResult;
pub const SubmissionRecord = options_mod.SubmissionRecord;
pub const DomSummary = options_mod.DomSummary;
pub const EngineState = state_mod.EngineState;
pub const DocumentStream = document_stream_mod.DocumentStream;
pub const hitTestLaidOut = layout_mod.hitTestLaidOut;
pub const resolveRenderHitToDom = layout_mod.resolveRenderHitToDom;
pub const serializeDomForRender = render_html_mod.serializeDomForRender;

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

        var events = dom_runtime_mod.EventDispatcher.init(allocator, options.limits.max_listeners);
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
        timers.since_now = .start(options.clock);
        const epoch_ms = if (options.clock) |clock| clock.epochMs() else options.initial_epoch_ms;

        var js = try js_mod.Engine.init(allocator, options.scriptLimits(epoch_ms));
        errdefer if (!moved) js.deinit();

        var profile_snap = storage_mod.ProfileSnapshot.init(
            allocator,
            options.limits.cookies,
            options.limits.storage,
        );
        errdefer if (!moved) profile_snap.deinit();

        var origin = try storage_mod.Origin.initOpaque(allocator);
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
            .cookies = options.shared_cookies orelse &st.profile.cookies,
            .cache_storage = storage_mod.CacheStorage.init(allocator, options.limits.cache),
            .idb = storage_mod.IdbFactory.init(allocator, options.limits.idb),
            .shared_storage = options.shared_storage,
            .context_id = options.context_id,
            .current_origin = origin,
            .epoch_s = @divFloor(epoch_ms, std.time.ms_per_s),
            .devtools = devtools,
            .fetch = fetch_mod.FetchState.init(allocator),
            .streaming = streaming_mod.StreamingState.init(allocator),
            .bridge = undefined,
            .current_url = init_url,
        };
        moved = true;
        st.js.setCodePolicy(csp_mod.codePolicy(st));
        st.js.setModuleLoader(module_scripts_mod.loader(st));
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
            options.limits.max_listeners,
        );
        bridge_ready = true;
        st.bridge.cookies = st.cookies;

        st.bridge.host = hostCallbacks(st);
        st.bridge.storage_manager = options.shared_storage orelse &st.profile.storage;
        st.bridge.context_id = options.context_id;
        st.bridge.viewport_width_ptr = &st.options.viewport_width;
        st.bridge.viewport_height_ptr = &st.options.viewport_height;
        st.bridge.color_scheme_ptr = &st.options.color_scheme;
        st.bridge.reduced_motion_ptr = &st.options.reduced_motion;
        st.bridge.external_stylesheets = st.options.external_stylesheets;
        st.bridge.fetch_host = .{
            .allocator = allocator,
            .dom = &st.dom,
            .js = &st.js,
            .cookies = st.cookies,
            .fetcher = &st.options.fetcher,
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

        st.bridge.loads = &st.loads;

        try st.bridge.install();
        return .{ .state = st };
    }

    pub fn deinit(self: *BrowserEngine) void {
        const st = self.state;
        const alloc = st.allocator;
        if (st.cached_page) |*p| p.deinit();
        st.files.deinit(alloc);
        if (st.shared_storage) |ss| ss.unsubscribeContext(st.context_id);
        st.profile.storage.unsubscribeContext(st.context_id);
        st.bridge.deinit();
        st.loads.deinit(alloc);
        st.deferred_scripts.deinit(alloc);
        st.modules.deinit(alloc);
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
        st.own_clipboard.deinit(alloc);
        st.timers.deinit();
        st.console.deinit();
        st.events.deinit();
        st.dom.deinit();
        alloc.free(st.current_url);
        for (st.history.items) |*h| h.deinit(alloc);
        st.history.deinit(alloc);
        st.element_scrolls.deinit(alloc);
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

    pub fn currentOrigin(self: *const BrowserEngine) *const storage_mod.Origin {
        return &self.state.current_origin;
    }

    pub fn profile(self: *BrowserEngine) *storage_mod.ProfileSnapshot {
        return &self.state.profile;
    }

    pub fn epochSeconds(self: *const BrowserEngine) i64 {
        return self.state.epoch_s;
    }

    pub const epochMs = ticks_mod.epochMs;
    pub const setEpochMs = ticks_mod.setEpochMs;

    pub fn advanceEpochSeconds(self: *BrowserEngine, delta_s: i64) void {
        self.setEpochMs(self.epochMs() +| delta_s *| std.time.ms_per_s);
    }

    /// The answer to a message of a DevTools client, which the caller frees. It is empty when it has
    /// to wait for the page; `popDevToolsEvent` gives it then.
    pub fn devtoolsDispatch(self: *BrowserEngine, allocator: std.mem.Allocator, raw_json: []const u8) ![]u8 {
        return devtools_mod.dispatchCdp(self, allocator, raw_json);
    }

    /// For the host when nothing comes of what `takeUnloadedNavigation` gave it, or when it is a file to
    /// save. The page stays. `text` is one of Chrome's names, such as `net::ERR_CONNECTION_REFUSED`.
    pub fn failNavigation(self: *BrowserEngine, text: []const u8) !void {
        return @import("devtools/navigation.zig").fail(self, text);
    }

    /// The next event or late answer for the client. The allocator of the engine frees it. No script
    /// may be running.
    pub fn popDevToolsEvent(self: *BrowserEngine) ?[]u8 {
        devtools_mod.awaited.settle(self) catch return null;
        return self.state.devtools.events.popFront();
    }

    pub fn devtoolsEventCount(self: *const BrowserEngine) usize {
        return self.state.devtools.events.len() + devtools_mod.awaited.countSettled(self);
    }

    pub fn traceLog(self: *const BrowserEngine) *const devtools_mod.TraceLog {
        return &self.state.devtools.trace;
    }

    pub fn clearTraceLog(self: *BrowserEngine) void {
        self.state.devtools.trace.clear();
        self.state.devtools.clearCompletedTrace();
    }

    pub fn titleAlloc(self: *BrowserEngine, allocator: std.mem.Allocator) ![]u8 {
        const t = try self.state.bridge.readDomTitleAlloc();
        if (allocator.ptr == self.state.allocator.ptr) return t;
        defer self.state.allocator.free(t);
        return allocator.dupe(u8, t);
    }

    pub fn domSummary(self: *const BrowserEngine) DomSummary {
        const st = self.state;
        var elems: usize = 0;
        var scripts: usize = 0;
        var nodes = st.dom.nodes.iterator();
        while (nodes.next()) |entry| {
            const n = entry.node;
            if (n.kind == .element) {
                elems += 1;
                if (std.mem.eql(u8, n.tag, "script")) scripts += 1;
            }
        }
        return .{
            .node_count = st.dom.nodes.count,
            .element_count = elems,
            .script_count = scripts,
            .console_entries = st.console.len(),
            .active_timers = st.timers.activeCount(),
            .history_len = st.history.items.len,
            .history_index = st.history_index,
            .cookie_count = st.cookies.count(),
            .csp_violations = self.cspViolations().len,
            .trace_entries = st.devtools.trace.len(),
        };
    }

    pub const setCspHeader = csp_mod.setCspHeader;
    pub const cspPolicies = csp_mod.cspPolicies;
    pub const cspViolations = csp_mod.cspViolations;
    pub const checkCsp = csp_mod.checkCsp;
    pub const allowsRedirect = loads_mod.allowsRedirect;
    pub const allowsNavigationRedirect = navigation_mod.allowsNavigationRedirect;
    pub const beginStreamingNavigation = document_stream_mod.beginStreamingNavigation;
    pub const navigateHtmlStreamed = document_stream_mod.navigateHtmlStreamed;
    pub const navigateHtmlStreamedWithHeaders = document_stream_mod.navigateHtmlStreamedWithHeaders;
    pub const dropPreviousHistoryEntry = history_mod.dropPreviousHistoryEntry;
    pub const go = history_mod.go;
    pub const back = history_mod.back;
    pub const forward = history_mod.forward;
    pub const reload = history_mod.reload;
    pub const click = input_glue_mod.click;
    pub const clickAs = input_glue_mod.clickAs;
    pub const typeText = input_glue_mod.typeText;
    pub const typeTextAs = input_glue_mod.typeTextAs;
    pub const typeTextInto = input_glue_mod.typeTextInto;
    pub const dispatchMouseInput = input_glue_mod.dispatchMouseInput;
    pub const dispatchKeyInput = input_glue_mod.dispatchKeyInput;
    pub const insertText = input_glue_mod.insertText;
    pub const fireTextEvents = input_glue_mod.fireTextEvents;
    pub const focusNode = input_glue_mod.focusNode;
    pub const selectFieldText = input_glue_mod.selectFieldText;
    pub const chooseOption = input_glue_mod.chooseOption;
    pub const humanGestureCount = input_glue_mod.humanGestureCount;
    pub const hasHumanActivation = input_glue_mod.hasHumanActivation;
    pub const layoutRebuildCount = layout_mod.layoutRebuildCount;
    pub const ensureLayout = layout_mod.ensureLayout;
    pub const setViewport = layout_mod.setViewport;
    pub const renderRgba = layout_mod.renderRgba;
    pub const renderPng = layout_mod.renderPng;
    pub const hitTestDom = layout_mod.hitTestDom;
    pub const elementRectById = layout_mod.elementRectById;
    pub const lastNavigatedHref = navigation_mod.lastNavigatedHref;
    pub const takeUnloadedNavigation = navigation_mod.takeUnloadedNavigation;
    pub const navigateHtml = navigation_mod.navigateHtml;
    pub const navigateHtmlWithHeaders = navigation_mod.navigateHtmlWithHeaders;
    pub const flushPendingNavigation = navigation_mod.flushPendingNavigation;
    pub const setCookieHeader = profile_mod.setCookieHeader;
    pub const cookieHeaderAlloc = profile_mod.cookieHeaderAlloc;
    pub const activeStorage = profile_mod.activeStorage;
    pub const cacheStorage = profile_mod.cacheStorage;
    pub const idbFactory = profile_mod.idbFactory;
    pub const getStorageItem = profile_mod.getStorageItem;
    pub const setStorageItem = profile_mod.setStorageItem;
    pub const deliverStorageEvents = profile_mod.deliverStorageEvents;
    pub const exportProfileSnapshot = profile_mod.exportProfileSnapshot;
    pub const importProfileSnapshot = profile_mod.importProfileSnapshot;
    pub const setSsrfMode = request_policy_mod.setSsrfMode;
    pub const checkUrlAllowed = request_policy_mod.checkUrlAllowed;
    pub const checkCorsActual = request_policy_mod.checkCorsActual;
    pub const checkCorsPreflight = request_policy_mod.checkCorsPreflight;
    pub const documentId = revision_mod.documentId;
    pub const documentRevision = revision_mod.documentRevision;
    pub const addRoute = routes_mod.addRoute;
    pub const addFetchRoute = routes_mod.addFetchRoute;
    pub const nextDueMs = ticks_mod.nextDueMs;
    pub const fetchLogs = routes_mod.fetchLogs;
    pub const finishFetch = routes_mod.finishFetch;
    pub const openFetches = routes_mod.openFetches;
    pub const clearFetchLogs = routes_mod.clearFetchLogs;
    pub const addRouteWithHeaders = routes_mod.addRouteWithHeaders;
    pub const navigateToRoute = routes_mod.navigateToRoute;
    pub const evalJs = scripts_mod.evalJs;
    pub const scroll = scroll_mod.scroll;
    pub const addEventSourceRoute = streams_mod.addEventSourceRoute;
    pub const pushEventSourceChunk = streams_mod.pushEventSourceChunk;
    pub const addWebSocketRoute = streams_mod.addWebSocketRoute;
    pub const deliverWebSocketFrame = streams_mod.deliverWebSocketFrame;
    pub const deliverWebSocketText = streams_mod.deliverWebSocketText;
    pub const wsSentFrames = streams_mod.wsSentFrames;
    pub const clearWsSentFrames = streams_mod.clearWsSentFrames;
    pub const setColorScheme = style_mod.setColorScheme;
    pub const colorScheme = style_mod.colorScheme;
    pub const computeElementStyle = style_mod.computeElementStyle;
    pub const matchMedia = style_mod.matchMedia;
    pub const lastSubmission = submission_mod.lastSubmission;
    pub const submitForm = submission_mod.submitForm;
    pub const activeRafCount = ticks_mod.activeRafCount;
    pub const stepAnimationFrame = ticks_mod.stepAnimationFrame;
    pub const tickTimers = ticks_mod.tickTimers;

    // For this package only.
    pub const auditSubresourceCsp = csp_mod.auditSubresourceCsp;
    pub const styleDecisions = csp_mod.styleDecisions;
    pub const decideStyles = csp_mod.decideStyles;
    pub const decideAllStyles = csp_mod.decideAllStyles;
    pub const loadDocumentInternal = document_load_mod.loadDocumentInternal;
    pub const loadDocumentFromDom = document_load_mod.loadDocumentFromDom;
    pub const finishLoad = loads_mod.finishLoad;
    pub const openLoads = loads_mod.openLoads;
    pub const followFragment = fragment_mod.followFragment;
    pub const navigateFragment = fragment_mod.navigateFragment;
    pub const scrollToFragment = fragment_mod.scrollToFragment;
    pub const focusFirst = input_glue_mod.focusFirst;
    pub const reportInvalid = input_glue_mod.reportInvalid;
    pub const moveScriptFocus = input_glue_mod.moveScriptFocus;
    pub const scrollField = input_glue_mod.scrollField;
    pub const isBeingRendered = layout_mod.isBeingRendered;
    pub const elementBox = layout_mod.elementBox;
    pub const dropUnloadedNavigation = navigation_mod.dropUnloadedNavigation;
    pub const noteUnloadedNavigation = navigation_mod.noteUnloadedNavigation;
    pub const queueNavigation = navigation_mod.queueNavigation;
    pub const dropPendingNavigation = navigation_mod.dropPendingNavigation;
    pub const followHref = navigation_mod.followHref;
    pub const noteFollowedHref = navigation_mod.noteFollowedHref;
    pub const navigateMatchedRoute = routes_mod.navigateMatchedRoute;
    pub const findRouteEntry = routes_mod.findRouteEntry;
    pub const executeInlineScripts = scripts_mod.executeInlineScripts;
    pub const executeDeferredScripts = scripts_mod.executeDeferredScripts;
    pub const runInserted = scripts_mod.runInserted;
    pub const updateFiles = files_mod.updateFiles;
    pub const startParsedFiles = files_mod.startParsedFiles;
    pub const requestNearImages = images_mod.requestNearImages;
    pub const finishWhenLoaded = document_load_mod.finishWhenLoaded;
    pub const requestLoad = loads_mod.requestLoad;
    pub const cancelLoad = loads_mod.cancelLoad;
    pub const loadNow = loads_mod.loadNow;
    pub const rulesFor = csp_mod.rulesFor;
    pub const allowsRequest = csp_mod.allowsRequest;
    pub const allowsInlineScript = csp_mod.allowsInlineScript;
    pub const isSharedWith = loads_mod.isSharedWith;
    pub const isWindowDelayed = loads_mod.isWindowDelayed;
    pub const runNextLoad = loads_mod.runNextLoad;
    pub const resolveUrl = loads_mod.resolveUrl;
    pub const fireAt = loads_mod.fireAt;
    pub const noteScriptFailure = scripts_mod.noteScriptFailure;
    pub const scrollTo = scroll_mod.scrollTo;
    pub const scrollToElement = scroll_mod.scrollToElement;
    pub const scrollElementTo = scroll_mod.scrollElementTo;
    pub const submitFormNode = submission_mod.submitFormNode;
    pub const prepareFormSubmission = submission_mod.prepareFormSubmission;
    pub const navigateSubmission = submission_mod.navigateSubmission;
};
