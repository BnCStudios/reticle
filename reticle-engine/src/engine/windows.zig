//! The windows of a page: its own, and one for each document that a frame shows. All of them have the
//! same script engine, and with it one heap and one budget; the same nodes, timers, console, storage
//! and cookies. A window has a realm of that engine, a `Dom` for its document, a `Bridge`, what its
//! document loads, and its address, origin and policies: `EngineState`.
//!
//! `frames.zig` says when a frame gets another document. The window that it had is closed then: nothing
//! starts there any more, but script can still have its objects. Its state goes when a collection finds
//! none of them, as every function of the window points to it.

const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const render_mod = @import("render");
const storage_mod = @import("storage");
const Bridge = @import("../bridge.zig").Bridge;
const console_mod = @import("../console.zig");
const fetch_mod = @import("../fetch.zig");
const storage_bindings_mod = @import("../storage_bindings.zig");
const streaming_mod = @import("../streaming.zig");
const csp_mod = @import("csp.zig");
const host_callbacks_mod = @import("host_callbacks.zig");
const module_scripts_mod = @import("module_scripts.zig");
const options_mod = @import("options.zig");
const state_mod = @import("state.zig");

const Common = state_mod.Common;
const EngineState = state_mod.EngineState;
const Dom = dom_runtime_mod.Dom;

fn openCommon(allocator: std.mem.Allocator, options: *const options_mod.EngineOptions, epoch_ms: i64) !*Common {
    const common = try allocator.create(Common);
    errdefer allocator.destroy(common);
    var console = try console_mod.ConsoleRing.init(allocator, options.limits.max_console_entries, options.limits.max_console_message_bytes);
    errdefer console.deinit();
    var js = try js_mod.Engine.init(allocator, options.scriptLimits(epoch_ms));
    errdefer js.deinit();
    common.* = .{
        .events = .init(allocator, options.limits.max_listeners),
        .console = console,
        .timers = .initWithRaf(allocator, options.limits.max_timers, options.limits.max_timer_fires_per_tick, options.limits.max_raf_callbacks, options.limits.frame_interval_ms),
        .js = js,
        .profile = .init(allocator, options.limits.cookies, options.limits.storage),
        .cache_storage = .init(allocator, options.limits.cache),
        .idb = .init(allocator, options.limits.idb),
        .devtools = .init(allocator, options.limits.max_devtools_events, options.limits.max_trace_entries, options.limits.max_trace_detail_bytes, options.limits.max_devtools_message_bytes),
    };
    common.timers.since_now = .start(options.clock);
    return common;
}

fn closeCommon(allocator: std.mem.Allocator, common: *Common) void {
    std.debug.assert(common.closed.items.len == 0);
    common.closed.deinit(allocator);
    @import("downloads.zig").drop(&common.downloads, allocator);
    common.devtools.deinit();
    common.idb.deinit();
    common.cache_storage.deinit();
    common.profile.deinit();
    common.js.deinit();
    common.timers.deinit();
    common.console.deinit();
    common.events.deinit();
    allocator.destroy(common);
}

/// The state of a new page, which shows an empty document.
pub fn openPage(allocator: std.mem.Allocator, options: options_mod.EngineOptions) !*EngineState {
    const epoch_ms = if (options.clock) |clock| clock.epochMs() else options.initial_epoch_ms;
    const common = try openCommon(allocator, &options, epoch_ms);
    errdefer closeCommon(allocator, common);
    const st = try create(allocator, options, common, null, "about:blank", try .initOpaque(allocator));
    errdefer free(st);
    st.epoch_s = @divFloor(epoch_ms, std.time.ms_per_s);
    st.dom = try Dom.loadHtml(allocator, "", options.limits.dom);
    errdefer st.dom.deinit();
    try connect(st, .{ .max_listeners = options.limits.max_listeners });
    errdefer st.bridge.deinit();
    st.bridge.sandbox = options.sandbox;
    try st.bridge.install();
    st.bridge.ready_state = "complete";
    return st;
}

pub fn closePage(st: *EngineState) void {
    const allocator, const common = .{ st.allocator, st.common };
    destroy(st);
    closeCommon(allocator, common);
}

/// The state of a window without its document and its bridge. Takes `origin`, also when it fails.
fn create(allocator: std.mem.Allocator, options: options_mod.EngineOptions, common: *Common, page: ?*EngineState, url: []const u8, origin: storage_mod.Origin) !*EngineState {
    var own_origin = origin;
    errdefer own_origin.deinit(allocator);
    const st = try allocator.create(EngineState);
    errdefer allocator.destroy(st);
    st.* = .{
        .allocator = allocator,
        .options = options,
        .dom = undefined,
        .common = common,
        .events = &common.events,
        .console = &common.console,
        .timers = &common.timers,
        .js = &common.js,
        .profile = &common.profile,
        .cache_storage = &common.cache_storage,
        .idb = &common.idb,
        .devtools = &common.devtools,
        .page = page orelse st,
        .shared_storage = options.shared_storage,
        .cookies = options.shared_cookies orelse &common.profile.cookies,
        .context_id = options.context_id,
        .current_origin = own_origin,
        .epoch_s = if (page) |known| known.epoch_s else 0,
        .fetch = .init(allocator),
        .streaming = .init(allocator),
        .bridge = undefined,
        .current_url = try allocator.dupe(u8, url),
    };
    if (page) |known| {
        st.fetch.page = &known.fetch;
        st.streaming.page = &known.streaming;
    }
    return st;
}

/// What the scripts of the page and those of its isolated worlds have alike.
fn newBridge(st: *EngineState, sharing: Bridge.Sharing) !Bridge {
    var bridge: Bridge = try .init(st.allocator, &st.dom, st.events, st.console, st.timers, st.js, st.profile, &st.current_origin, &st.current_url, &st.epoch_s, st.devtools, sharing);
    bridge.host = host_callbacks_mod.hostCallbacks(st);
    bridge.storage_manager = st.options.shared_storage orelse &st.profile.storage;
    bridge.context_id = st.context_id;
    bridge.viewport_width_ptr = &st.options.viewport_width;
    bridge.viewport_height_ptr = &st.options.viewport_height;
    bridge.color_scheme_ptr = &st.options.color_scheme;
    bridge.reduced_motion_ptr = &st.options.reduced_motion;
    bridge.medium_ptr = &st.options.medium;
    bridge.font_units = render_mod.fontUnits(st.options.fonts);
    bridge.cookies = st.cookies;
    bridge.user_agent = st.options.user_agent;
    bridge.is_private = st.options.is_private;
    bridge.accept_language = st.options.accept_language;
    bridge.is_automated = st.options.is_automated;
    return bridge;
}

/// More isolated worlds than this at once, in all windows together, fail.
const max_worlds = 1024;

/// The isolated world `number` of the window, which is made when it is not there yet: globals and built-ins
/// of its own around the same document. No script may be running. It has no `fetch`, no sockets and no
/// databases, and no policy of the page keeps it from making code of text.
pub fn worldOf(st: *EngineState, number: u32) !*Bridge {
    const window = &st.bridge;
    std.debug.assert(number != 0 and !st.dom.is_closed);
    var count: usize = 0;
    var worlds = window.shared.everyWorld();
    while (worlds.next()) |known| {
        if (known.isolated_from == window and known.world == number) return known;
        count += @intFromBool(known.world != 0);
    }
    if (count >= max_worlds) return error.TooManyWorlds;

    try window.worlds.ensureUnusedCapacity(st.allocator, 1);
    const world = try st.allocator.create(Bridge);
    world.* = newBridge(st, .{ .with = &st.page.bridge }) catch |err| {
        st.allocator.destroy(world);
        return err;
    };
    const vm = &st.js.inner;
    const realm = vm.newRealm() catch |err| {
        world.deinit();
        st.allocator.destroy(world);
        return err;
    };
    // As in Chrome, the policies of the page are not for the scripts of a client.
    realm.code_policy = .always;
    world.realm = realm;
    world.isolated_from = window;
    world.world = number;
    world.origin_number = window.origin_number;
    world.sandbox = window.sandbox;
    world.is_cross_site = window.is_cross_site;
    world.storage_origin = window.storage_origin;
    window.worlds.appendAssumeCapacity(world);
    window.shared.has_worlds = true;
    // Functions that were made already point to it, so it stays, but nobody gets it.
    errdefer world.world = std.math.maxInt(u32);
    const before = vm.enter(realm);
    defer _ = vm.enter(before);
    try world.install();
    world.time_origin_ms = window.time_origin_ms;
    return world;
}

/// Gives the window its bridge, which has to be installed yet.
fn connect(st: *EngineState, sharing: Bridge.Sharing) !void {
    const allocator = st.allocator;
    st.js.setCodePolicy(csp_mod.codePolicy(st));
    st.js.setModuleLoader(module_scripts_mod.loader(st));
    st.bridge = try newBridge(st, sharing);
    st.bridge.external_stylesheets = st.options.external_stylesheets;
    st.bridge.loads = &st.loads;
    if (st.partition) |*origin| st.bridge.storage_origin = origin;
    // Where relative addresses start.
    const address = if (st.base_url) |*own| own else &st.current_url;
    st.bridge.fetch_host = .{
        .allocator = allocator,
        .dom = &st.dom,
        .js = st.js,
        .cookies = st.cookies,
        .fetcher = &st.page.options.fetcher,
        .current_origin = &st.current_origin,
        .current_url = address,
        .epoch_s = &st.epoch_s,
        .timers = st.timers,
        .devtools = st.devtools,
        .place = &st.place,
        .fetch_state = &st.fetch,
        .ssrf_mode = &st.page.options.ssrf_mode,
        .csp = &st.csp,
        .source_url = &st.source_url,
        .is_cross_site = &st.bridge.is_cross_site,
        .end_ctx = &st.bridge,
        .end_request = @import("../bridge/xml_http_request.zig").end,
        .load_ctx = st,
        .load_now = host_callbacks_mod.loadForScript,
    };
    st.bridge.storage_host = storage_bindings_mod.StorageBindingsHost.init(allocator, st.js, st.cache_storage, st.idb, st.bridge.storageOrigin(), address, &st.epoch_s, st.timers, st.devtools, st.dom.window_id);
    st.bridge.streaming_host = streaming_mod.StreamingHost.init(allocator, st.js, &st.streaming, &st.current_origin, address, &st.epoch_s, st.timers, st.devtools, &st.csp);
}

/// Everything but the document and the bridge.
fn free(st: *EngineState) void {
    const allocator = st.allocator;
    if (st.cached_page) |*laid_out| laid_out.deinit();
    st.files.deinit(allocator);
    st.loads.deinit(allocator);
    st.deferred_scripts.deinit(allocator);
    st.writers.deinit(allocator);
    st.modules.deinit(allocator);
    st.streaming.deinit();
    st.fetch.deinit();
    if (st.csp) |*csp| csp.deinit();
    st.style_decisions.deinit(allocator);
    st.current_origin.deinit(allocator);
    st.own_clipboard.deinit(allocator);
    allocator.free(st.current_url);
    if (st.base_url) |url| allocator.free(url);
    if (st.source_url) |url| allocator.free(url);
    if (st.partition) |*origin| origin.deinit(allocator);
    for (st.history.items) |*entry| entry.deinit(allocator);
    st.history.deinit(allocator);
    st.element_scrolls.deinit(allocator);
    for (st.routes.items) |*route| route.deinit(allocator);
    st.routes.deinit(allocator);
    if (st.last_submission) |*sent| sent.deinit(allocator);
    if (st.last_navigated_href) |href| allocator.free(href);
    if (st.unloaded) |*asked| asked.deinit(allocator);
    if (st.unloaded_form) |sent| sent.destroy();
    if (st.pending_nav) |nav| nav.deinit(allocator);
    allocator.destroy(st);
}

/// Frees the window. Nothing may be running, and script may have nothing of it, unless the script
/// engine goes too.
fn destroy(st: *EngineState) void {
    if (st.isPage()) closeFrames(st);
    const manager = st.shared_storage orelse &st.profile.storage;
    manager.unsubscribeContext(st.context_id);
    st.bridge.deinit();
    st.dom.deinit();
    free(st);
}

/// What a frame is to show.
pub const Document = struct {
    source: dom_runtime_mod.frame_documents.Source,
    url: []const u8,
    /// For a document without an address of its own.
    base_url: ?[]const u8 = null,
    source_url: ?[]const u8 = null,
    /// `makeWindow` takes these three, also when it fails.
    origin: storage_mod.Origin,
    partition: ?storage_mod.Origin = null,
    csp: ?storage_mod.policy.CspList = null,
    width: u32,
    height: u32,
};

/// The window of a frame whose document script can have from now on. It runs no script and shows
/// nothing to script yet: that is for the caller, which also has to let `close` follow.
pub fn makeWindow(parent: *EngineState, document: Document) !*EngineState {
    const allocator = parent.allocator;
    const page = parent.page;
    var csp = document.csp;
    errdefer if (csp) |*list| list.deinit();
    var origin: ?storage_mod.Origin = document.origin;
    errdefer if (origin) |*own| own.deinit(allocator);
    var partition = document.partition;
    errdefer if (partition) |*own| own.deinit(allocator);
    try page.common.closed.ensureUnusedCapacity(allocator, page.bridge.shared.bridges.items.len + 1);
    var options = page.options;
    options.viewport_width = document.width;
    options.viewport_height = document.height;
    // What is behind the frame shows through.
    options.background = .transparent;
    const given = origin.?;
    origin = null;
    const st = try create(allocator, options, page.common, page, document.url, given);
    errdefer free(st);
    st.partition = partition;
    partition = null;
    page.next_doc_id += 1;
    st.current_doc_id = page.next_doc_id;
    // As no page has: the number of the page is the lower half.
    st.context_id = (@as(u64, st.current_doc_id) << 32) | (page.context_id & std.math.maxInt(u32));
    if (document.base_url) |url| st.base_url = try allocator.dupe(u8, url);
    if (document.source_url) |url| st.source_url = try allocator.dupe(u8, url);
    try page.dom.openFrame(&st.dom, document.source);
    errdefer {
        st.dom.closeFrame("");
        st.dom.deinit();
    }
    st.files.parsed = st.dom.root;
    const vm = &st.js.inner;
    const realm = try vm.newRealm();
    errdefer realm.is_held = false;
    const before = vm.enter(realm);
    defer _ = vm.enter(before);
    try connect(st, .{ .with = &page.bridge });
    st.bridge.realm = realm;
    st.csp = csp;
    st.has_loaded_document = true;
    return st;
}

/// Ends the window of a frame. Nothing of it starts any more. It may be on the stack.
pub fn close(st: *EngineState) void {
    std.debug.assert(!st.isPage());
    if (st.dom.is_closed) return;
    st.dom.closeFrame(st.current_url);
    st.timers.clearOwner(st.dom.window_id);
    st.bridge.realm.is_held = false;
    st.loads.is_window_waiting = false;
    st.bridge.rejections.clear();
    st.bridge.messages.clear(st.allocator);
    st.bridge.shared.endObservers(&st.bridge);
    for (st.bridge.worlds.items) |world| {
        world.realm.is_held = false;
        world.rejections.clear();
        st.bridge.shared.endObservers(world);
    }
    fetch_mod.cancelAll(&st.bridge.fetch_host.?);
    const manager = st.shared_storage orelse &st.profile.storage;
    manager.unsubscribeContext(st.context_id);
    st.common.closed.appendAssumeCapacity(st);
}

/// Frees the closed windows that script has nothing of. No script may be running.
pub fn freeClosed(page: *EngineState) void {
    const closed = &page.common.closed;
    var i = closed.items.len;
    while (i > 0) {
        i -= 1;
        const st = closed.items[i];
        if (st.bridge.is_forgotten) {
            _ = closed.swapRemove(i);
            destroy(st);
        } else if (st.bridge.storage_host) |*storage| {
            // Another window may wait for its transactions.
            storage.clearRuntime();
        }
    }
}

/// Frees all windows but that of the page, whose document goes too.
pub fn closeFrames(page: *EngineState) void {
    const bridges = &page.bridge.shared.bridges;
    while (bridges.items.len > 1) {
        const st = EngineState.of(bridges.items[bridges.items.len - 1]);
        // It takes itself out of the list.
        if (!st.dom.is_closed) {
            st.dom.closeFrame("");
            st.timers.clearOwner(st.dom.window_id);
        } else _ = page.common.closed.swapRemove(std.mem.indexOfScalar(*EngineState, page.common.closed.items, st).?);
        destroy(st);
    }
    while (page.common.closed.pop()) |st| destroy(st);
}
