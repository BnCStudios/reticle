const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const render_mod = @import("render");
const js_mod = @import("js");
const css_mod = @import("css");
const layout_mod = @import("layout");
const storage_mod = @import("storage");
const devtools_mod = @import("devtools");
const security_mod = @import("../security.zig");
const timers_mod = @import("../timers.zig");
const clipboard_mod = @import("clipboard.zig");
const loads_mod = @import("loads.zig");
const fetch_mod = @import("../fetch.zig");

const NodeId = dom_runtime_mod.NodeId;
const none = dom_runtime_mod.none;

pub const max_viewport_dim: u32 = render_mod.pipeline.max_viewport_dim;

pub const EngineLimits = struct {
    dom: dom_runtime_mod.Limits = .{},
    /// An endless task ends after some five seconds of a released program, whatever it does: `vm/budget.zig` of `js`.
    /// The memory is that of one page in a process that may have a gigabyte.
    js: js_mod.Limits = .{ .max_instructions = 50_000_000, .heap = .{ .max_heap_bytes = 512 << 20, .max_string_bytes = 64 << 20 } },
    cookies: storage_mod.CookieLimits = .{},
    storage: storage_mod.StorageLimits = .{},
    cache: storage_mod.CacheLimits = .{},
    idb: storage_mod.IdbLimits = .{},
    /// Separate limits for image files, pictures in one painting and images
    /// decoded during layout. Each decode counts its live scratch alongside the pixels.
    max_image_bytes: usize = 256 << 20,
    max_listeners: usize = 1024,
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
    max_devtools_message_bytes: usize = devtools_mod.json_rpc.max_message_bytes,
};

/// Gives some pages another user agent than the rest.
pub const UserAgents = struct {
    ctx: *anyopaque,
    /// For the page at `url`, with all its frames and files. The answer has to outlive the engine.
    of: *const fn (ctx: *anyopaque, url: []const u8) []const u8,
};

pub const EngineOptions = struct {
    viewport_width: u32 = 800,
    viewport_height: u32 = 600,
    background: layout_mod.Color = layout_mod.Color.white,
    color_scheme: css_mod.ColorScheme = .light,
    reduced_motion: css_mod.ReducedMotion = .no_preference,
    medium: css_mod.Medium = .screen,
    /// Must outlive the engine. Engines on one thread can share it.
    fonts: ?*render_mod.FontLibrary = null,
    /// Gives pages their files when they ask.
    loader: ?loads_mod.Loader = null,
    /// Sends what `fetch` asks for.
    fetcher: ?fetch_mod.Fetcher = null,
    /// Lets the clients of DevTools change what the host sends.
    interceptor: ?@import("../devtools/intercept.zig").Interceptor = null,
    resources: []const render_mod.ResourceEntry = &.{},
    external_stylesheets: []const []const u8 = &.{},
    clipboard: ?clipboard_mod.Clipboard = null,
    /// Answers the dialogs that clients of DevTools hear of. Without it nobody is asked.
    dialogs: ?@import("dialogs.zig").Asker = null,
    /// Frames of other sites have no storage, and `navigator` has `globalPrivacyControl`. What the host
    /// sends is up to the host, and cookies to `CookieJar.blocks_third_parties`.
    is_private: bool = false,
    /// Native numeric leaves require explicit permission from the embedder.
    allow_jit: bool = false,
    /// Opens windows for pages. Without it what would open one goes to its own window.
    popups: ?@import("popups.zig").Popups = null,
    /// The number of the window that opened this one, and what that one's sandbox forbids here.
    opener: ?u64 = null,
    sandbox: @import("../bridge/sandbox.zig").Sandbox = .{},
    /// Whether the host takes what `takeDownload` gives. Without it links with `download` are like others.
    saves_downloads: bool = false,
    ssrf_mode: security_mod.SsrfMode = .disabled,
    /// The wall clock at the start, in milliseconds since 1970. It moves on with
    /// the timers, or when the embedder sets it.
    initial_epoch_ms: i64 = 1_700_000_000_000,
    /// Real time, instead of `initial_epoch_ms`. It goes on while a script runs, and
    /// timers are due by it.
    clock: ?js_mod.Clock = null,
    /// For `crypto` and the start of `Math.random`. Without it `crypto` fails, and `Math.random` gives
    /// each document the same numbers, by `limits.js.random_seed`.
    entropy: ?js_mod.Entropy = null,
    /// Whether scripts have to end now. Without it only `limits` ends them.
    stop: ?js_mod.Stop = null,
    /// The local time of scripts. Its name has to outlive the engine.
    time_zone: js_mod.Zone = .{},
    /// What the host sends with requests, for `navigator`. Both have to outlive the engine.
    user_agent: []const u8 = "Mozilla/5.0 (compatible; reticle/0.1)",
    accept_language: []const u8 = "en-US,en;q=0.9",
    /// Asked for each document of the page. `user_agent` is the answer for the present one.
    user_agents: ?UserAgents = null,
    /// `navigator.webdriver`: whether a program has the browser and no person.
    is_automated: bool = true,
    context_id: u64 = 1,
    shared_storage: ?*storage_mod.StorageManager = null,
    /// Cookies that several engines on one thread have in common. They must outlive the engines, and
    /// are not in `exportProfileSnapshot`.
    shared_cookies: ?*storage_mod.CookieJar = null,
    limits: EngineLimits = .{},

    pub fn jitAllowed(self: EngineOptions) bool {
        return self.allow_jit and !self.is_private;
    }

    /// What the script engine of a document made at `epoch_ms` gets.
    pub fn scriptLimits(self: EngineOptions, epoch_ms: i64) js_mod.Limits {
        var limits = self.limits.js;
        if (!self.jitAllowed()) limits.code_memory = null;
        limits.initial_now_ms = epoch_ms;
        limits.clock = self.clock;
        limits.entropy = self.entropy;
        limits.text_codec = @import("text_codec.zig").codec;
        limits.stop = self.stop;
        limits.time_zone = self.time_zone;
        // As in Chrome, where only cross-origin isolated pages get it. None are here.
        limits.shared_memory = false;
        return limits;
    }
};

pub const EngineError = error{
    InvalidViewport,
    RouteLimitExceeded,
    HistoryLimitExceeded,
    SerializeLimitExceeded,
    FormNotFound,
    NoFocusedInput,
    SsrfBlocked,
    CspBlocked,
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
    method: dom_runtime_mod.forms.FormMethod,
    url: []u8,
    body: []u8,
    content_type: ?[]u8 = null,
    /// Snapshot of the initiating document, independent of the destination window.
    initiator: ?loads_mod.From = null,
    /// From where a client says that the user comes.
    referrer: ?Referrer = null,

    /// The policy is one of those that a `Referrer-Policy` header can name.
    pub const Referrer = struct { url: []u8, policy: []const u8 };

    pub fn remember(self: *SubmissionRecord, allocator: std.mem.Allocator, source: loads_mod.From) !void {
        const url = try allocator.dupe(u8, source.url);
        if (self.initiator) |old| allocator.free(old.url);
        self.initiator = source;
        self.initiator.?.url = url;
    }

    pub fn deinit(self: *SubmissionRecord, allocator: std.mem.Allocator) void {
        allocator.free(self.url);
        allocator.free(self.body);
        if (self.content_type) |ct| allocator.free(ct);
        if (self.referrer) |from| allocator.free(from.url);
        if (self.initiator) |source| allocator.free(source.url);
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
