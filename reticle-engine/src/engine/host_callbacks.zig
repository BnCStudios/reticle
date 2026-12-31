const storage_mod = @import("storage");
const render_mod = @import("render");
const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const bridge_frames = @import("../bridge/frames.zig");
const computed_style = @import("../computed_style.zig");
const engine_mod = @import("../engine.zig");
const used_values = @import("../used_values.zig");
const console_api_mod = @import("../bridge/console_api.zig");
const exceptions_mod = @import("../devtools/exceptions.zig");
const markup_writing = @import("../bridge/markup_writing.zig");
const navigation_mod = @import("../devtools/navigation.zig");
const page_events_mod = @import("../devtools/page_events.zig");
const security_mod = @import("../security.zig");
const csp_mod = @import("csp.zig");
const document_writing = @import("document_writing.zig");
const files_mod = @import("files.zig");
const fragment_mod = @import("fragment.zig");
const frames_mod = @import("frames.zig");
const images_mod = @import("images.zig");
const loads_mod = @import("loads.zig");
const state_mod = @import("state.zig");

const Bridge = bridge_mod.Bridge;
const NodeId = dom_runtime_mod.NodeId;
const BrowserEngine = engine_mod.BrowserEngine;
const EngineState = state_mod.EngineState;
const addMetaPolicies = csp_mod.addMetaPolicies;
const isFragmentChange = fragment_mod.isFragmentChange;
const headStart = csp_mod.headStart;
const newMetaPolicy = csp_mod.newMetaPolicy;

/// Every number of a node that the engine keeps between two pieces of script belongs here, except
/// those in `loads`, whose nodes also keep their listeners: see `findTrees` in `bridge/collection.zig`.
fn hostKeepNodes(ctx: ?*anyopaque) void {
    const st: *EngineState = @ptrCast(@alignCast(ctx.?));
    st.dom.keepNodesIn(.{ st.input_states, st.bridge.current_script, st.bridge.decodes.items });
    st.writers.keepNodes(&st.dom);
}

fn hostNodesFreed(ctx: ?*anyopaque) void {
    const st: *EngineState = @ptrCast(@alignCast(ctx.?));
    var decided = st.style_decisions.iterator();
    while (decided.next()) |entry| {
        if (st.dom.get(entry.key_ptr.*) == null) st.style_decisions.removeByPtr(entry.key_ptr);
    }
    images_mod.forgetFreed(st);
    st.writers.forgetFreed(st.allocator, &st.dom);
}

fn hostStyleDecisions(ctx: ?*anyopaque) anyerror!?*const computed_style.StyleDecisions {
    var eng = engineFromCtx(ctx);
    return eng.styleDecisions();
}

fn hostElementBox(ctx: ?*anyopaque, node: NodeId) anyerror!?used_values.Box {
    const page = try hostLayoutPage(ctx);
    return .{ .page = page, .id = page.boxes.get(node) orelse return null };
}

fn hostLayoutPage(ctx: ?*anyopaque) anyerror!*render_mod.PageContext {
    var eng = engineFromCtx(ctx);
    return eng.ensureLayout();
}

fn hostScrollBox(ctx: ?*anyopaque, node: ?NodeId, to: [2]?f32) anyerror!void {
    _ = try hostLayoutPage(ctx);
    var eng = engineFromCtx(ctx);
    const moved = if (node) |id| try eng.scrollElementTo(id, to) else blk: {
        const st = eng.state;
        break :blk try eng.scroll((to[0] orelse st.scroll_x) - st.scroll_x, (to[1] orelse st.scroll_y) - st.scroll_y);
    };
    if (moved) try eng.state.js.inner.chargeElements(16 * eng.state.dom.nodes.count);
}

fn hostImageFacts(ctx: ?*anyopaque, node: NodeId) images_mod.Facts {
    var eng = engineFromCtx(ctx);
    return images_mod.factsOf(&eng, node);
}

fn hostScriptFile(ctx: ?*anyopaque, script: usize) ?[]const u8 {
    const st: *EngineState = @ptrCast(@alignCast(ctx.?));
    return st.modules.fileOf(script);
}

/// What came with the markup is decided for the place of the element, as only the markup before it has
/// a say there; what script sets, by the policies of this moment.
fn hostAllowsHandler(ctx: ?*anyopaque, node: NodeId, text: []const u8, source: bridge_mod.HandlerSource) anyerror!bool {
    var eng = engineFromCtx(ctx);
    if (eng.state.bridge.sandbox.scripts) return false;
    const csp = if (eng.state.csp) |*list| list else return true;
    const position = csp.position;
    if (source == .markup) csp.position = node;
    defer csp.position = position;
    if (try eng.checkCsp(.script_src_attr, null, null, text)) return true;
    try eng.state.console.push(.err, "csp blocked inline event handler");
    return false;
}

/// Script may have put a `<style>` or a `<meta>` policy into the document. As in Chrome, the policies
/// that one call inserts do not apply to the styles that it inserts.
fn hostDocumentChanged(ctx: ?*anyopaque) anyerror!void {
    var eng = engineFromCtx(ctx);
    const dom = &eng.state.dom;
    // Ordinary changes already advanced the live collection and layout generations.
    // Only the queues below need the window's realm, even for detached nodes.
    if (!dom.nodes.is_frame_due and !dom.meta_changed and
        dom.first_changed_style == dom_runtime_mod.none and dom.first_changed_file == dom_runtime_mod.none and
        dom.first_changed_script == dom_runtime_mod.none) return;
    const before = eng.state.bridge.enter();
    defer eng.state.bridge.leave(before);
    try followChanges(&eng, .any);
    if (eng.state.dom.is_closed) return;
    try eng.runInserted();
}

/// Lets what a change did to the document of a window have its effect, but for scripts. That window can
/// be one that goes with it.
pub fn followChanges(eng: *BrowserEngine, order: files_mod.Order) !void {
    const dom = &eng.state.dom;
    if (dom.nodes.is_frame_due) try frames_mod.closeLeft(eng);
    if (dom.is_closed) return;
    if (dom.first_changed_style != dom_runtime_mod.none) try eng.decideStyles();
    if (dom.meta_changed) try notePolicies(eng);
    if (dom.first_changed_file != dom_runtime_mod.none) try eng.updateFiles(order);
}

fn hostWriteDocument(ctx: ?*anyopaque, document: NodeId, step: markup_writing.Step) anyerror!void {
    var eng = engineFromCtx(ctx);
    // A document without a window is not that of the window which asks.
    if (document != eng.state.dom.root or eng.state.dom.is_closed) eng = .{ .state = eng.state.page };
    const before = eng.state.bridge.enter();
    defer eng.state.bridge.leave(before);
    switch (step) {
        .open => try document_writing.openDocument(&eng, document),
        .write => |text| try document_writing.writeDocument(&eng, document, text),
        .close => try document_writing.closeDocument(&eng, document),
    }
}

/// For an `XMLHttpRequest` that the page waits for.
pub fn loadForScript(ctx: ?*anyopaque, url: []const u8, has_credentials: bool) anyerror!?loads_mod.Response {
    var eng = engineFromCtx(ctx);
    return try eng.loadNow(.request, url, if (has_credentials) .credentials else .anonymous, .{ .directive = .connect_src, .is_by_script = true });
}

fn notePolicies(eng: *BrowserEngine) !void {
    const st = eng.state;
    if (st.devtools.overrides.bypasses_csp or newMetaPolicy(if (st.csp) |*list| list else null, &st.dom, headStart(&st.dom)) == null) {
        st.dom.meta_changed = false;
        return;
    }
    if (st.csp) |*list| {
        try addMetaPolicies(list, &st.dom, true);
    } else {
        // What is in the document already was allowed without a policy.
        try eng.decideAllStyles(.now);
        var list = storage_mod.policy.CspList.init(st.allocator);
        errdefer list.deinit();
        try addMetaPolicies(&list, &st.dom, true);
        if (list.entries.items.len > 0) st.csp = list;
    }
    st.dom.meta_changed = false;
}

pub fn hostCallbacks(st: *EngineState) bridge_mod.HostCallbacks {
    return .{
        .ctx = st,
        .history_push_state = hostHistoryPushState,
        .history_go = hostHistoryGo,
        .history_length = hostHistoryLength,
        .history_state_json = hostHistoryStateJson,
        .location_assign = hostLocationAssign,
        .shown_url = hostShownUrl,
        .location_reload = hostLocationReload,
        .submit_form = hostSubmitForm,
        .send_click = hostSendClick,
        .focus_first = hostFocusFirst,
        .report_invalid = hostReportInvalid,
        .blur_element = hostBlurElement,
        .scroll_field = hostScrollField,
        .document_changed = hostDocumentChanged,
        .write_document = hostWriteDocument,
        .keep_nodes = hostKeepNodes,
        .nodes_freed = hostNodesFreed,
        .style_decisions = hostStyleDecisions,
        .resolve_url = hostResolveUrl,
        .element_box = hostElementBox,
        .layout_page = hostLayoutPage,
        .scroll_box = hostScrollBox,
        .allows_handler = hostAllowsHandler,
        .script_file = hostScriptFile,
        .image_facts = hostImageFacts,
        .console_called = hostConsoleCalled,
        .exception_thrown = hostExceptionThrown,
    };
}

fn engineFromCtx(ctx: ?*anyopaque) BrowserEngine {
    const st: *EngineState = @ptrCast(@alignCast(ctx.?));
    return .{ .state = st };
}

fn hostResolveUrl(ctx: ?*anyopaque, text: []const u8) anyerror!?[]u8 {
    var eng = engineFromCtx(ctx);
    return eng.resolveUrl(text);
}

fn hostConsoleCalled(ctx: ?*anyopaque, bridge: *Bridge, kind: console_api_mod.Kind, args: []const js_mod.Value) anyerror!void {
    var eng = engineFromCtx(ctx);
    try page_events_mod.consoleCalled(&eng, bridge, kind, args);
}

fn hostExceptionThrown(ctx: ?*anyopaque, bridge: *Bridge, failure: exceptions_mod.Failure, file: ?[]const u8) anyerror!void {
    var eng = engineFromCtx(ctx);
    try page_events_mod.exceptionThrown(&eng, bridge, failure, file);
}

fn hostHistoryPushState(ctx: ?*anyopaque, state_json: []const u8, url_opt: ?[]const u8, is_replace: bool) anyerror!void {
    return moveWithin(@ptrCast(@alignCast(ctx.?)), state_json, url_opt, is_replace, .historyApi);
}

/// Gives the document another address, and `history` an entry for it unless `is_replace`.
pub fn moveWithin(st: *EngineState, state_json: []const u8, url_opt: ?[]const u8, is_replace: bool, how: navigation_mod.Within) anyerror!void {
    try changeAddress(st, state_json, url_opt, is_replace);
    try navigation_mod.movedWithin(st, how);
}

fn changeAddress(st: *EngineState, state_json: []const u8, url_opt: ?[]const u8, is_replace: bool) anyerror!void {
    const alloc = st.allocator;

    const resolved_url: []u8 = if (url_opt) |raw_u| blk: {
        const res = try security_mod.resolveUrlAlloc(alloc, st.current_url, raw_u);
        errdefer alloc.free(res);
        // Same-origin enforcement per HTML History spec.
        var target_origin = storage_mod.Origin.fromUrl(alloc, res) catch |err| switch (err) {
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
            .type = st.dom.typeOf(st.dom.root),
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

fn hostLocationAssign(ctx: ?*anyopaque, raw_url: []const u8, is_replace: bool, asker: *bridge_mod.Bridge) anyerror!void {
    var eng = engineFromCtx(ctx);
    const st = eng.state;
    const resolved = try security_mod.resolveUrlAlloc(st.allocator, st.current_url, raw_url);
    errdefer st.allocator.free(resolved);

    try eng.checkUrlAllowed(resolved);

    const sender = EngineState.of(asker);
    var from: ?loads_mod.From = null;
    if (st.bridge.parent == null or !bridge_frames.isSameOrigin(asker, st.bridge.parent.?)) {
        var source = loads_mod.senderOf(sender);
        source.url = try st.allocator.dupe(u8, source.url);
        from = source;
    }
    eng.queueNavigation(.{ .location = .{ .url = resolved, .replace = is_replace, .from = from, .asker = sender.current_doc_id } });
}

fn hostShownUrl(ctx: ?*anyopaque) []const u8 {
    const st: *EngineState = @ptrCast(@alignCast(ctx.?));
    const nav = st.pending_nav orelse return st.current_url;
    if (nav != .location or !isFragmentChange(st.current_url, nav.location.url)) return st.current_url;
    return nav.location.url;
}

fn hostLocationReload(ctx: ?*anyopaque) anyerror!void {
    var eng = engineFromCtx(ctx);
    eng.queueNavigation(.reload);
}

fn hostSubmitForm(ctx: ?*anyopaque, form_id: NodeId, submitter_id: ?NodeId, bypass: bool) anyerror!bool {
    var eng = engineFromCtx(ctx);
    return eng.planSubmission(form_id, submitter_id, bypass);
}

fn hostSendClick(ctx: ?*anyopaque, node: NodeId, event: *dom_runtime_mod.Event) anyerror!bool {
    var eng = engineFromCtx(ctx);
    return eng.clickFromScript(node, event);
}

fn hostFocusFirst(ctx: ?*anyopaque, nodes: []const NodeId) anyerror!void {
    var eng = engineFromCtx(ctx);
    try eng.focusFirst(nodes);
}

fn hostReportInvalid(ctx: ?*anyopaque, nodes: []const NodeId) anyerror!void {
    var eng = engineFromCtx(ctx);
    try eng.reportInvalid(nodes);
}

fn hostScrollField(ctx: ?*anyopaque, node: NodeId, to: [2]?f32) anyerror![2]f32 {
    var eng = engineFromCtx(ctx);
    return eng.scrollField(node, to);
}

fn hostBlurElement(ctx: ?*anyopaque, node: NodeId) anyerror!void {
    var eng = engineFromCtx(ctx);
    if (eng.state.dom.active_element == node) try eng.moveScriptFocus(null);
}
