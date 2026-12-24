const std = @import("std");
const dom_runtime_v2 = @import("dom_runtime_v2");
const render_v2 = @import("render_v2");
const js_v2 = @import("js_v2");
const css_v2 = @import("css_v2");
const layout_v2 = @import("layout_v2");
const storage_v2 = @import("storage_v2");
const devtools_v2 = @import("devtools_v2");
const security_mod = @import("../security.zig");
const timers_mod = @import("../timers.zig");

const NodeId = dom_runtime_v2.NodeId;
const none = dom_runtime_v2.none;

pub const max_viewport_dim: u32 = render_v2.pipeline.max_viewport_dim;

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
