const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const net_mod = @import("net");
const render_mod = @import("render");
const js_mod = @import("js");
const css_mod = @import("css");
const storage_mod = @import("storage");
const bridge_mod = @import("../bridge.zig");
const computed_style = @import("../computed_style.zig");
const console_mod = @import("../console.zig");
const devtools_mod = @import("../devtools.zig");
const fetch_mod = @import("../fetch.zig");
const streaming_mod = @import("../streaming.zig");
const timers_mod = @import("../timers.zig");
const loads_mod = @import("loads.zig");
const options_mod = @import("options.zig");
const clipboard_mod = @import("clipboard.zig");
const SentForm = @import("sent_form.zig").SentForm;

const input = @import("devtools").input;
const Dom = dom_runtime_mod.Dom;
const EngineOptions = options_mod.EngineOptions;
const SubmissionRecord = options_mod.SubmissionRecord;

const HistorySnapshot = struct {
    url: []u8,
    html: []u8,
    csp_header: ?[]u8 = null,
    type: dom_runtime_mod.documents.Type = .html,
    encoding: net_mod.charset.Encoding = .utf8,
    doc_id: u64 = 0,
    state_json: ?[]u8 = null,
    /// Scroll position when this entry was left, to return to.
    scroll: [2]f32 = .{ 0, 0 },

    pub fn deinit(self: *HistorySnapshot, allocator: std.mem.Allocator) void {
        allocator.free(self.url);
        allocator.free(self.html);
        if (self.csp_header) |c| allocator.free(c);
        if (self.state_json) |sj| allocator.free(sj);
    }
};

pub const RouteEntry = struct {
    url: []u8,
    html: []u8,
    set_cookies: [][]u8 = &.{},
    csp_header: ?[]u8 = null,
    content_type: dom_runtime_mod.documents.Type = .html,

    pub fn deinit(self: *RouteEntry, allocator: std.mem.Allocator) void {
        allocator.free(self.url);
        allocator.free(self.html);
        for (self.set_cookies) |c| allocator.free(c);
        if (self.set_cookies.len > 0) allocator.free(self.set_cookies);
        if (self.csp_header) |c| allocator.free(c);
    }
};

/// Everything an observer can see that moves or changes controls. Two observations with equal
/// keys describe the same displayed page.
pub const RevisionKey = struct {
    url_hash: [std.crypto.hash.sha2.Sha256.digest_length]u8,
    generation: u64,
    text_state: u64,
    element_scrolls: u64,
    scroll_x: f32,
    scroll_y: f32,
    viewport_width: u32,
    viewport_height: u32,
    color_scheme: css_mod.ColorScheme,
    reduced_motion: css_mod.ReducedMotion,
    medium: css_mod.Medium,
    background: @FieldType(EngineOptions, "background"),
    /// Of what the frames show.
    frames: u64,
};

/// A navigation that a script asked for. It runs after the script returns, because loading a
/// document destroys the VM that is executing the script. A later request replaces it.
pub const PendingNavigation = union(enum) {
    /// `from` is the address of the document that wants it, if that is of another origin than the one with the
    /// frame that goes there. `asker` is the `current_doc_id` of that document in any case.
    location: struct { url: []u8, replace: bool, from: ?[]u8 = null, asker: u64 },
    reload,
    traverse: i32,
    submission: *SentForm,

    pub fn deinit(self: PendingNavigation, allocator: std.mem.Allocator) void {
        switch (self) {
            .location => |l| {
                allocator.free(l.url);
                if (l.from) |url| allocator.free(url);
            },
            .submission => |sent| sent.destroy(),
            .reload, .traverse => {},
        }
    }
};

/// What a page and all its frames have one of, with one limit for all of them.
pub const Common = struct {
    events: dom_runtime_mod.EventDispatcher,
    console: console_mod.ConsoleRing,
    timers: timers_mod.TimerQueue,
    js: js_mod.Engine,
    profile: storage_mod.ProfileSnapshot,
    cache_storage: storage_mod.CacheStorage,
    idb: storage_mod.IdbFactory,
    devtools: devtools_mod.DevToolsBridge,
    downloads: @import("downloads.zig").Queue = .empty,
    /// The windows that frames had. They go as soon as script has nothing of them any more.
    closed: std.ArrayList(*EngineState) = .empty,
};

/// What there is for each window: that of the page, and those of its frames. Heap-allocated so host
/// pointers inside JS closures and DOM event listeners remain permanently valid even if `BrowserEngine`
/// is moved. A `BrowserEngine` with the state of a frame does for its document what that of the page
/// does for the page.
pub const EngineState = struct {
    allocator: std.mem.Allocator,
    options: EngineOptions,
    dom: Dom,
    common: *Common,
    events: *dom_runtime_mod.EventDispatcher,
    console: *console_mod.ConsoleRing,
    timers: *timers_mod.TimerQueue,
    js: *js_mod.Engine,
    profile: *storage_mod.ProfileSnapshot,
    cache_storage: *storage_mod.CacheStorage,
    idb: *storage_mod.IdbFactory,
    devtools: *devtools_mod.DevToolsBridge,
    /// The state of the page, which is this one unless it is that of a frame.
    page: *EngineState,
    /// Against which addresses are resolved in a document without an address of its own.
    base_url: ?[]u8 = null,
    /// The address of the document that this one was made of, where its own says nothing of where it is from.
    source_url: ?[]u8 = null,
    /// `Bridge.storage_origin`
    partition: ?storage_mod.Origin = null,
    shared_storage: ?*storage_mod.StorageManager = null,
    /// Of the profile, or `EngineOptions.shared_cookies`.
    cookies: *storage_mod.CookieJar,
    context_id: u64 = 1,
    place: devtools_mod.Place = .{},
    current_origin: storage_mod.Origin,
    csp: ?storage_mod.policy.CspList = null,
    /// DOM generation whose `<meta>` policies are in `csp`.
    style_decisions: computed_style.StyleDecisions = .empty,
    epoch_s: i64,
    fetch: fetch_mod.FetchState,
    streaming: streaming_mod.StreamingState,
    loads: loads_mod.Queue = .{},
    files: @import("files.zig").Files = .{},
    writers: @import("document_writing.zig").Writers = .{},
    deferred_scripts: @import("scripts.zig").DeferredList = .{},
    modules: @import("module_scripts.zig").Map = .{},
    bridge: bridge_mod.Bridge,
    next_doc_id: u64 = 1,
    current_doc_id: u64 = 0,
    has_loaded_document: bool = false,
    cached_page: ?render_mod.PageContext = null,
    rendered_generation: u64 = 0,
    shown_text_state: u64 = 0,
    layout_dirty: bool = true,
    /// Of a frame: whether its viewport is the box of the frame yet, and whether that has got another size
    /// since, of which the window was not told.
    has_box: bool = false,
    is_resized: bool = false,
    scroll_x: f32 = 0,
    scroll_y: f32 = 0,
    /// Where scripts scrolled elements to.
    element_scrolls: std.AutoArrayHashMapUnmanaged(dom_runtime_mod.NodeId, [2]f32) = .empty,
    element_scroll_generation: u64 = 0,
    input_states: input.InputStates = .{},
    own_clipboard: clipboard_mod.OwnClipboard = .{},
    human_gestures: u64 = 0,
    human_activated: bool = false,
    /// The document in which a script of a client counted as something that the user did.
    gesture_document: ?u64 = null,
    /// When the user last did something, unless a window was opened for it since; `popups.zig`.
    activated_ms: ?u64 = null,
    /// The document whose listeners have agreed to leave it, or whose user did not listen to them.
    left_document: ?u64 = null,
    /// Whether its `beforeunload` listeners run.
    is_asking_to_leave: bool = false,
    revision: u64 = 0,
    revision_key: ?RevisionKey = null,
    current_url: []u8,
    history: std.ArrayList(HistorySnapshot) = .empty,
    history_index: ?usize = null,
    routes: std.ArrayList(RouteEntry) = .empty,
    last_submission: ?SubmissionRecord = null,
    last_navigated_href: ?[]u8 = null,
    unloaded: ?SubmissionRecord = null,
    /// The last one of these if it was a form, also after the host took it.
    unloaded_form: ?*SentForm = null,
    pending_nav: ?PendingNavigation = null,
    flushing_nav: bool = false,
    layout_rebuilds: u64 = 0,
    /// What the last frame told observers about.
    observed: ?@import("frame_observers.zig").Key = null,

    pub fn of(bridge: *bridge_mod.Bridge) *EngineState {
        return @alignCast(@fieldParentPtr("bridge", bridge.main()));
    }

    /// The address that says where the document is from, its own or that of the one it was made of.
    pub fn address(self: *const EngineState) []const u8 {
        return self.source_url orelse self.current_url;
    }

    pub fn isPage(self: *const EngineState) bool {
        return self.page == self;
    }
};
