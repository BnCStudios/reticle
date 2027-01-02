const std = @import("std");
const js_mod = @import("js");
const net_mod = @import("net");
const storage_mod = @import("storage");
const dom_runtime_mod = @import("dom_runtime");
const devtools_mod = @import("../devtools.zig");
const lifecycle_mod = @import("../devtools/lifecycle.zig");
const navigation_mod = @import("../devtools/navigation.zig");
const new_document_mod = @import("../devtools/new_document.zig");
const engine_mod = @import("../engine.zig");
const csp_mod = @import("csp.zig");
const module_scripts_mod = @import("module_scripts.zig");
const frames_mod = @import("frames.zig");
const style_images = @import("style_images.zig");
const ticks_mod = @import("ticks.zig");
const security_mod = @import("../security.zig");
const windows_mod = @import("windows.zig");

const Dom = dom_runtime_mod.Dom;
const BrowserEngine = engine_mod.BrowserEngine;
const EngineState = engine_mod.EngineState;
const collectCsp = csp_mod.collectCsp;

pub fn loadDocumentInternal(
    self: *BrowserEngine,
    url: []const u8,
    text: []const u8,
    kind: dom_runtime_mod.documents.Type,
    csp_header: ?[]const u8,
    encoding: net_mod.charset.Encoding,
) !void {
    // History traversal can lose its entry to a script during the load.
    const source = if (kind == .html) try self.state.allocator.dupe(u8, text) else null;
    defer if (source) |copy| self.state.allocator.free(copy);
    return load(self, url, source orelse text, kind, csp_header, encoding, source);
}

/// The writer only reads the source during this call. On a new navigation the
/// caller already owns a private copy for the history entry it will publish.
pub fn load(
    self: *BrowserEngine,
    url: []const u8,
    text: []const u8,
    kind: dom_runtime_mod.documents.Type,
    csp_header: ?[]const u8,
    encoding: net_mod.charset.Encoding,
    source: ?[]u8,
) !void {
    const st = self.state;
    const new_dom = try parse(st.allocator, text, kind, limitsOf(st));
    const previous = st.writers.source;
    st.writers.source = source;
    defer st.writers.source = previous;
    const response = &st.devtools.response;
    st.devtools.bodies.next = .{ .content_type = if (response.body != null) security_mod.typeIn(response.all) else "text/html", .bytes = response.body orelse text };
    defer st.devtools.bodies.next = null;
    try self.loadDocumentFromDom(url, new_dom, text.len, csp_header, encoding);
}

/// For a document that begins now.
pub fn limitsOf(st: *const EngineState) dom_runtime_mod.Limits {
    var limits = st.options.limits.dom;
    limits.scripting = !st.devtools.overrides.scripts_are_off;
    return limits;
}

/// The document of a page.
pub fn parse(allocator: std.mem.Allocator, text: []const u8, kind: dom_runtime_mod.documents.Type, limits: dom_runtime_mod.Limits) !Dom {
    return if (kind == .html) Dom.loadHtml(allocator, text, limits) else Dom.loadXml(allocator, text, kind, limits);
}

pub fn loadDocumentFromDom(
    self: *BrowserEngine,
    url: []const u8,
    initial_dom: Dom,
    raw_byte_len: usize,
    csp_header: ?[]const u8,
    encoding: net_mod.charset.Encoding,
) !void {
    const st = self.state;
    const alloc = st.allocator;

    var swapped = false;
    var new_dom = initial_dom;
    errdefer if (!swapped) new_dom.deinit();

    ticks_mod.followClock(self);
    var new_js = try js_mod.Engine.init(alloc, st.options.scriptLimits(self.epochMs()));
    errdefer if (!swapped) new_js.deinit();

    const new_url = try alloc.dupe(u8, url);
    errdefer if (!swapped) alloc.free(new_url);

    var new_origin = try storage_mod.Origin.fromUrl(alloc, url);
    errdefer if (!swapped) new_origin.deinit(alloc);

    var new_csp = if (st.devtools.overrides.bypasses_csp) null else try collectCsp(alloc, csp_header, &new_dom);
    // All parser policies have just been considered. Later insertions and
    // attribute changes set this again before returning to script.
    new_dom.meta_changed = false;
    errdefer if (!swapped) {
        if (new_csp) |*c| c.deinit();
    };
    const sandbox = st.options.sandbox.with(if (csp_header) |header| .ofHeader(header) else .{});
    if (sandbox.origin) {
        const own = new_origin;
        new_origin = try .initOpaque(alloc);
        if (new_csp) |*list| list.self_origin = own else {
            var unused = own;
            unused.deinit(alloc);
        }
    }

    // Fire beforeunload on the outgoing document before tearing down its JS context.
    // A document that ran out of memory before its first script has no events.
    if (st.has_loaded_document and st.left_document != st.current_doc_id) {
        st.bridge.dispatchWindowEvent("beforeunload", null) catch |err| try self.noteScriptFailure("beforeunload", err);
    }

    try devtools_mod.awaited.abandon(self);

    // Whatever the outgoing document still asked for no longer applies.
    self.dropPendingNavigation();
    self.dropUnloadedNavigation();

    // Commit swap cleanly.
    windows_mod.closeFrames(st);
    if (st.cached_page) |*p| {
        p.deinit();
        st.cached_page = null;
    }
    st.devtools.clearRemoteObjects();
    st.bridge.clearState();
    st.fetch.clearDocumentState();
    st.loads.clear(alloc);
    st.files.clear(alloc);
    st.deferred_scripts.clear(alloc);
    st.writers.clear(alloc);
    st.modules.clear(alloc);
    st.events.clear();
    st.timers.clear();

    st.devtools.first_node += st.dom.nodes.made;
    st.dom.deinit();
    st.dom = new_dom;

    st.js.deinit();
    st.js.* = new_js;
    st.js.setCodePolicy(csp_mod.codePolicy(st));
    st.js.setModuleLoader(module_scripts_mod.loader(st));

    alloc.free(st.current_url);
    st.current_url = new_url;
    if (st.options.user_agents) |agents| {
        st.options.user_agent = agents.of(agents.ctx, new_url);
        st.bridge.user_agent = st.options.user_agent;
    }
    st.bridge.origin_number = st.next_doc_id;
    st.bridge.sandbox = sandbox;
    st.bridge.encoding = encoding;

    const sm = st.shared_storage orelse &st.profile.storage;
    sm.unsubscribeContext(st.context_id);
    // A window that has an opener is still found by its name.
    if (st.options.opener == null and !st.current_origin.isSameOrigin(&new_origin)) {
        alloc.free(st.bridge.shared.name);
        st.bridge.shared.name = &.{};
    }
    st.current_origin.deinit(alloc);
    st.current_origin = new_origin;

    if (st.csp) |*old_csp| old_csp.deinit();
    st.csp = new_csp;
    st.style_decisions.clearRetainingCapacity();
    // Everything that identifies or tracks the document changes with it, before any step
    // that can still fail.
    st.current_doc_id = st.next_doc_id;
    st.next_doc_id += 1;
    st.has_loaded_document = true;
    st.devtools.is_unstarted = false;
    st.input_states.reset();
    st.human_activated = false;
    st.activated_ms = null;
    st.revision = 0;
    st.revision_key = null;
    st.scroll_x = 0;
    st.scroll_y = 0;
    st.element_scrolls.clearRetainingCapacity();
    st.layout_dirty = true;
    st.rendered_generation = 0;
    swapped = true;

    if (!st.current_origin.is_opaque) {
        sm.subscribeContext(st.context_id, .local, &st.current_origin) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => {},
        };
    }

    const was_told = lifecycle_mod.begin(self);
    const mime = st.dom.typeOf(st.dom.root).mime();
    const doc_req_id = devtools_mod.document_request;
    const response = &st.devtools.response;
    if (!was_told) try st.devtools.noteSent(st.epoch_s, st.timers.now_ms, .{ .id = doc_req_id, .document_url = st.current_url, .url = st.current_url, .kind = "Document" });
    const no_headers = [_]devtools_mod.NetworkHeader{.{ .name = "content-type", .value = mime }};
    const headers: []const devtools_mod.NetworkHeader = if (response.all.len > 0) response.all else &no_headers;
    try st.devtools.noteNetworkResponseReceived(st.epoch_s, st.timers.now_ms, doc_req_id, st.current_url, response.status, response.status_text, mime, headers, "Document", .{});
    try st.devtools.noteNetworkLoadingFinished(st.epoch_s, st.timers.now_ms, doc_req_id, raw_byte_len);
    st.devtools.bodies.arrive(st.devtools.allocator, st.devtools.network_enabled);
    try navigation_mod.commit(self);

    try st.bridge.install();
    try lifecycle_mod.committed(self);
    try st.devtools.noteNavigation(st.epoch_s, st.timers.now_ms, st.current_url);
    try self.runDocument();
}

/// Loads what the document that the parser made has in it, runs its scripts, and tells it how far it
/// is. The window may be closed after any of them.
pub fn runDocument(self: *BrowserEngine) !void {
    const st = self.state;
    try new_document_mod.run(self);
    if (st.dom.is_closed) return;
    try self.auditSubresourceCsp();
    st.files.parsed_end = st.dom.nodes.made;
    try self.executeInlineScripts();
    try self.startParsedFiles(st.files.parsed_end, if (st.deferred_scripts.items.items.len > 0) .before_script else .any);
    if (st.dom.is_closed) return;

    // Lifecycle ordering: readyState interactive -> DOMContentLoaded -> readyState complete -> load
    st.bridge.setReadyState("interactive") catch |err| try self.noteScriptFailure("readystatechange", err);
    try self.executeDeferredScripts();
    if (st.dom.is_closed or st.writers.wasOpened()) return;
    st.bridge.dispatchDocumentLifecycleEvent("DOMContentLoaded") catch |err| try self.noteScriptFailure("DOMContentLoaded", err);
    if (st.dom.is_closed or st.writers.wasOpened()) return;
    try lifecycle_mod.reach(self, .DOMContentLoaded);
    st.loads.is_window_waiting = true;
    if (!st.isPage()) return self.finishWhenLoaded();
    try self.requestNearImages();
    // Later if a style sheet is still to come.
    const has_styles = for (st.loads.items.items) |*open| {
        if (open.kind == .style) break false;
    } else true;
    if (has_styles) try style_images.request(self);
    for (0..st.timers.max_fires_per_tick) |_| {
        if (!try self.runNextLoad()) break;
        try self.finishWindows();
    }
    try self.finishWhenLoaded();
}

/// Ends the loading of the document as soon as every file that it waits for has come or failed.
pub fn finishWhenLoaded(self: *BrowserEngine) !void {
    const st = self.state;
    try @import("loads.zig").retireRemovedImages(self);
    if (!st.loads.is_window_waiting or self.isWindowDelayed()) return;
    try style_images.request(self);
    if (self.isWindowDelayed()) return;
    const before = st.bridge.enter();
    defer st.bridge.leave(before);
    st.loads.is_window_waiting = false;
    st.bridge.setReadyState("complete") catch |err| try self.noteScriptFailure("readystatechange", err);
    st.js.drainMicrotasks() catch |err| try self.noteScriptFailure("promise", err);
    if (st.dom.is_closed) return;
    st.bridge.dispatchDocumentLifecycleEvent("load") catch |err| try self.noteScriptFailure("load", err);
    st.js.drainMicrotasks() catch |err| try self.noteScriptFailure("promise", err);
    if (st.dom.is_closed) return;
    st.bridge.dispatchWindowEvent("pageshow", null) catch |err| try self.noteScriptFailure("pageshow", err);
    if (st.dom.is_closed) return;
    try lifecycle_mod.reach(self, .load);
    if (!st.isPage()) return frames_mod.noteLoaded(self);
    try lifecycle_mod.noteNetwork(self);
}

/// Tells each document, those in frames first, when all that it waited for has come or is gone.
pub fn finishWindows(self: *BrowserEngine) !void {
    self.state.page.loads.needs_completion = false;
    const bridges = &self.state.bridge.shared.bridges;
    var i = bridges.items.len;
    while (i > 0) {
        i -= 1;
        if (i >= bridges.items.len or bridges.items[i].dom.is_closed) continue;
        var window: BrowserEngine = .{ .state = .of(bridges.items[i]) };
        try window.finishWhenLoaded();
    }
}
