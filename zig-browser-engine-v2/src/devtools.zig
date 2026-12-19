const std = @import("std");
const dom_runtime_v2 = @import("dom_runtime_v2");
const html_v2 = @import("html_v2");
const layout_v2 = @import("layout_v2");
const render_v2 = @import("render_v2");
const js_v2 = @import("js_v2");
const storage_v2 = @import("storage_v2");
const devtools_v2 = @import("devtools_v2");

const json_rpc = devtools_v2.json_rpc;
const a11y = devtools_v2.a11y;
const Dom = dom_runtime_v2.Dom;
const NodeId = dom_runtime_v2.NodeId;
const none = dom_runtime_v2.none;

pub const TraceCategory = enum {
    navigation,
    script,
    layout,
    storage,
    cookie,
    security,
    devtools,

    pub fn name(self: TraceCategory) []const u8 {
        return switch (self) {
            .navigation => "navigation",
            .script => "script",
            .layout => "layout",
            .storage => "storage",
            .cookie => "cookie",
            .security => "security",
            .devtools => "devtools",
        };
    }
};

pub const TraceEntry = struct {
    seq: u64,
    epoch_s: i64,
    virtual_ms: u64,
    category: TraceCategory,
    name: []u8,
    detail: []u8,

    pub fn deinit(self: *TraceEntry, allocator: std.mem.Allocator) void {
        allocator.free(self.name);
        allocator.free(self.detail);
    }
};

/// Bounded deterministic ring buffer of engine trace events.
pub const TraceLog = struct {
    allocator: std.mem.Allocator,
    max_entries: usize,
    max_detail_bytes: usize,
    entries: std.ArrayList(TraceEntry) = .empty,
    next_seq: u64 = 1,

    pub fn init(allocator: std.mem.Allocator, max_entries: usize, max_detail_bytes: usize) TraceLog {
        return .{
            .allocator = allocator,
            .max_entries = max_entries,
            .max_detail_bytes = max_detail_bytes,
        };
    }

    pub fn deinit(self: *TraceLog) void {
        self.clear();
        self.entries.deinit(self.allocator);
    }

    pub fn clear(self: *TraceLog) void {
        for (self.entries.items) |*e| e.deinit(self.allocator);
        self.entries.clearRetainingCapacity();
    }

    pub fn len(self: *const TraceLog) usize {
        return self.entries.items.len;
    }

    pub fn get(self: *const TraceLog, idx: usize) ?*const TraceEntry {
        if (idx >= self.entries.items.len) return null;
        return &self.entries.items[idx];
    }

    pub fn record(
        self: *TraceLog,
        epoch_s: i64,
        virtual_ms: u64,
        category: TraceCategory,
        event_name: []const u8,
        detail: []const u8,
    ) !void {
        if (self.max_entries == 0) return;

        const name_slice = event_name[0..@min(event_name.len, 128)];
        const detail_slice = detail[0..@min(detail.len, self.max_detail_bytes)];

        const name_dup = try self.allocator.dupe(u8, name_slice);
        errdefer self.allocator.free(name_dup);
        const detail_dup = try self.allocator.dupe(u8, detail_slice);
        errdefer self.allocator.free(detail_dup);

        if (self.entries.items.len >= self.max_entries) {
            self.entries.items[0].deinit(self.allocator);
            _ = self.entries.orderedRemove(0);
        }

        const seq = self.next_seq;
        self.next_seq += 1;
        try self.entries.append(self.allocator, .{
            .seq = seq,
            .epoch_s = epoch_s,
            .virtual_ms = virtual_ms,
            .category = category,
            .name = name_dup,
            .detail = detail_dup,
        });
    }

    pub fn writeJson(self: *const TraceLog, w: *json_rpc.JsonWriter) !void {
        try w.byte('[');
        for (self.entries.items, 0..) |e, idx| {
            if (idx > 0) try w.byte(',');
            try w.raw("{\"seq\":");
            try w.int(e.seq);
            try w.raw(",\"epochSeconds\":");
            try w.int(e.epoch_s);
            try w.raw(",\"virtualMs\":");
            try w.int(e.virtual_ms);
            try w.raw(",\"category\":");
            try w.string(e.category.name());
            try w.raw(",\"name\":");
            try w.string(e.name);
            try w.raw(",\"detail\":");
            try w.string(e.detail);
            try w.byte('}');
        }
        try w.byte(']');
    }
};

pub const DevToolsBridge = struct {
    allocator: std.mem.Allocator,
    events: json_rpc.EventQueue,
    trace: TraceLog,
    max_message_bytes: usize,
    frame_id: []const u8 = "main-frame",
    loader_seq: u64 = 1,
    page_enabled: bool = false,
    runtime_enabled: bool = false,
    security_enabled: bool = false,
    tracing_active: bool = false,
    ssrf_blocks: u64 = 0,
    csp_blocks: u64 = 0,

    pub fn init(
        allocator: std.mem.Allocator,
        max_events: usize,
        max_trace_entries: usize,
        max_trace_detail_bytes: usize,
        max_message_bytes: usize,
    ) DevToolsBridge {
        return .{
            .allocator = allocator,
            .events = json_rpc.EventQueue.init(allocator, max_events),
            .trace = TraceLog.init(allocator, max_trace_entries, max_trace_detail_bytes),
            .max_message_bytes = max_message_bytes,
        };
    }

    pub fn deinit(self: *DevToolsBridge) void {
        self.events.deinit();
        self.trace.deinit();
    }

    pub fn noteNavigation(self: *DevToolsBridge, epoch_s: i64, virtual_ms: u64, url: []const u8) !void {
        self.loader_seq += 1;
        try self.trace.record(epoch_s, virtual_ms, .navigation, "navigate", url);
        try self.events.push("DOM.documentUpdated", "{}");
        if (self.page_enabled) {
            var w = json_rpc.JsonWriter.init(self.allocator);
            defer w.deinit();
            try w.raw("{\"timestamp\":");
            try w.int(self.loader_seq);
            try w.raw(",\"url\":");
            try w.string(url);
            try w.byte('}');
            try self.events.push("Page.loadEventFired", w.buf.items);
        }
    }

    pub fn noteCspViolation(
        self: *DevToolsBridge,
        epoch_s: i64,
        virtual_ms: u64,
        directive: storage_v2.policy.Directive,
        blocked_uri: []const u8,
    ) !void {
        self.csp_blocks += 1;
        try self.trace.record(epoch_s, virtual_ms, .security, "csp.violation", blocked_uri);
        if (self.security_enabled) {
            var w = json_rpc.JsonWriter.init(self.allocator);
            defer w.deinit();
            try w.raw("{\"directive\":");
            try w.string(@tagName(directive));
            try w.raw(",\"blockedUri\":");
            try w.string(blocked_uri);
            try w.byte('}');
            try self.events.push("Security.cspViolation", w.buf.items);
        }
    }

    pub fn noteSsrfBlock(self: *DevToolsBridge, epoch_s: i64, virtual_ms: u64, url: []const u8) !void {
        self.ssrf_blocks += 1;
        try self.trace.record(epoch_s, virtual_ms, .security, "ssrf.blocked", url);
        if (self.security_enabled) {
            var w = json_rpc.JsonWriter.init(self.allocator);
            defer w.deinit();
            try w.raw("{\"blockedUrl\":");
            try w.string(url);
            try w.byte('}');
            try self.events.push("Security.ssrfBlocked", w.buf.items);
        }
    }
};

/// Dispatches a CDP JSON-RPC 2.0 request against a live `BrowserEngine`.
/// Never panics on malformed input; returns an owned JSON-RPC response string.
pub fn dispatchCdp(engine: anytype, allocator: std.mem.Allocator, raw_json: []const u8) ![]u8 {
    const st = engine.state;
    if (raw_json.len == 0 or raw_json.len > st.devtools.max_message_bytes) {
        return json_rpc.formatError(allocator, null, json_rpc.ErrorCode.invalid_request, "Message empty or exceeds size limit");
    }

    var parsed = std.json.parseFromSlice(std.json.Value, allocator, raw_json, .{
        .allocate = .alloc_always,
    }) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return json_rpc.formatError(allocator, null, json_rpc.ErrorCode.parse_error, "Parse error"),
    };
    defer parsed.deinit();

    const root_obj = switch (parsed.value) {
        .object => |o| o,
        else => return json_rpc.formatError(allocator, null, json_rpc.ErrorCode.invalid_request, "Request must be a JSON object"),
    };

    const req_id: ?i64 = if (root_obj.get("id")) |idv| switch (idv) {
        .integer => |i| i,
        else => null,
    } else null;

    const method_val = root_obj.get("method") orelse {
        return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_request, "Missing method");
    };
    const method = switch (method_val) {
        .string => |s| s,
        else => return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_request, "Method must be a string"),
    };

    const params: ?std.json.ObjectMap = if (root_obj.get("params")) |pv| switch (pv) {
        .object => |o| o,
        .null => null,
        else => return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_params, "Params must be an object"),
    } else null;

    try st.devtools.trace.record(st.epoch_s, st.timers.now_ms, .devtools, method, st.current_url);

    // Page domain
    if (std.mem.eql(u8, method, "Page.enable")) {
        st.devtools.page_enabled = true;
        return json_rpc.formatResponse(allocator, req_id, "{}");
    }
    if (std.mem.eql(u8, method, "Page.disable")) {
        st.devtools.page_enabled = false;
        return json_rpc.formatResponse(allocator, req_id, "{}");
    }
    if (std.mem.eql(u8, method, "Page.getFrameTree")) {
        return handlePageGetFrameTree(engine, allocator, req_id);
    }
    if (std.mem.eql(u8, method, "Page.navigate")) {
        return handlePageNavigate(engine, allocator, req_id, params);
    }
    if (std.mem.eql(u8, method, "Page.captureScreenshot")) {
        return handlePageCaptureScreenshot(engine, allocator, req_id);
    }

    // DOM domain
    if (std.mem.eql(u8, method, "DOM.getDocument")) {
        return handleDomGetDocument(engine, allocator, req_id, params);
    }
    if (std.mem.eql(u8, method, "DOM.querySelector")) {
        return handleDomQuerySelector(engine, allocator, req_id, params);
    }
    if (std.mem.eql(u8, method, "DOM.querySelectorAll")) {
        return handleDomQuerySelectorAll(engine, allocator, req_id, params);
    }
    if (std.mem.eql(u8, method, "DOM.getOuterHTML")) {
        return handleDomGetOuterHTML(engine, allocator, req_id, params);
    }
    if (std.mem.eql(u8, method, "DOM.setAttributeValue")) {
        return handleDomSetAttributeValue(engine, allocator, req_id, params);
    }
    if (std.mem.eql(u8, method, "DOM.getBoxModel")) {
        return handleDomGetBoxModel(engine, allocator, req_id, params);
    }

    // Runtime domain
    if (std.mem.eql(u8, method, "Runtime.enable")) {
        st.devtools.runtime_enabled = true;
        return json_rpc.formatResponse(allocator, req_id, "{}");
    }
    if (std.mem.eql(u8, method, "Runtime.evaluate")) {
        return handleRuntimeEvaluate(engine, allocator, req_id, params);
    }

    // Accessibility domain
    if (std.mem.eql(u8, method, "Accessibility.getFullAXTree")) {
        const page = try engine.ensureLayout();
        const focused: ?NodeId = if (st.focused_node != none) st.focused_node else null;
        const ax_json = try a11y.buildFullAXTreeJson(allocator, &st.dom, page, focused);
        defer allocator.free(ax_json);
        return json_rpc.formatResponse(allocator, req_id, ax_json);
    }

    // Storage / Network cookie inspection
    if (std.mem.eql(u8, method, "Network.getCookies") or std.mem.eql(u8, method, "Storage.getCookies")) {
        return handleGetCookies(engine, allocator, req_id, params);
    }
    if (std.mem.eql(u8, method, "Storage.getUsageAndQuota")) {
        return handleStorageUsage(engine, allocator, req_id);
    }
    if (std.mem.eql(u8, method, "Storage.clearDataForOrigin")) {
        var target_origin_owned: ?storage_v2.Origin = null;
        defer if (target_origin_owned) |*o| o.deinit(allocator);

        const target_origin: *const storage_v2.Origin = if (json_rpc.getStringParam(params, "origin")) |origin_str| blk: {
            const parsed_origin = storage_v2.Origin.fromUrl(allocator, origin_str) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                else => return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_params, "Invalid origin"),
            };
            target_origin_owned = parsed_origin;
            if (target_origin_owned.?.is_opaque) {
                return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_params, "Invalid origin");
            }
            break :blk &target_origin_owned.?;
        } else &st.current_origin;

        st.profile.storage.clear(.local, target_origin) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => {},
        };
        st.profile.storage.clear(.session, target_origin) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => {},
        };
        try st.bridge.refreshStorageLengths();
        return json_rpc.formatResponse(allocator, req_id, "{}");
    }

    // Security domain
    if (std.mem.eql(u8, method, "Security.enable")) {
        st.devtools.security_enabled = true;
        return json_rpc.formatResponse(allocator, req_id, "{}");
    }
    if (std.mem.eql(u8, method, "Security.getViolations")) {
        return handleSecurityGetViolations(engine, allocator, req_id);
    }

    // Tracing domain
    if (std.mem.eql(u8, method, "Tracing.start")) {
        st.devtools.tracing_active = true;
        return json_rpc.formatResponse(allocator, req_id, "{}");
    }
    if (std.mem.eql(u8, method, "Tracing.end")) {
        st.devtools.tracing_active = false;
        try st.devtools.events.push("Tracing.tracingComplete", "{}");
        return json_rpc.formatResponse(allocator, req_id, "{}");
    }
    if (std.mem.eql(u8, method, "Tracing.getTrace")) {
        var w = json_rpc.JsonWriter.init(allocator);
        defer w.deinit();
        try w.raw("{\"events\":");
        try st.devtools.trace.writeJson(&w);
        try w.byte('}');
        return json_rpc.formatResponse(allocator, req_id, w.buf.items);
    }

    return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.method_not_found, "Method not found");
}

fn handlePageGetFrameTree(engine: anytype, allocator: std.mem.Allocator, req_id: ?i64) ![]u8 {
    const st = engine.state;
    const origin_str = try st.current_origin.serialize(allocator);
    defer allocator.free(origin_str);

    var w = json_rpc.JsonWriter.init(allocator);
    defer w.deinit();
    try w.raw("{\"frameTree\":{\"frame\":{\"id\":");
    try w.string(st.devtools.frame_id);
    try w.raw(",\"loaderId\":\"loader-");
    try w.int(st.devtools.loader_seq);
    try w.raw("\",\"url\":");
    try w.string(st.current_url);
    try w.raw(",\"securityOrigin\":");
    try w.string(origin_str);
    try w.raw(",\"mimeType\":\"text/html\"}}}");
    return json_rpc.formatResponse(allocator, req_id, w.buf.items);
}

fn handlePageNavigate(
    engine: anytype,
    allocator: std.mem.Allocator,
    req_id: ?i64,
    params: ?std.json.ObjectMap,
) ![]u8 {
    const st = engine.state;
    const url = json_rpc.getStringParam(params, "url") orelse {
        return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_params, "Missing url parameter");
    };

    const navigated = engine.navigateToRoute(url) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.SsrfBlocked => return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.server_error, "Navigation blocked by SSRF policy"),
        error.InvalidUrl => return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_params, "Invalid URL"),
        else => return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.server_error, "Navigation failed"),
    };
    if (!navigated) {
        return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.server_error, "URL not registered in routes");
    }

    var w = json_rpc.JsonWriter.init(allocator);
    defer w.deinit();
    try w.raw("{\"frameId\":");
    try w.string(st.devtools.frame_id);
    try w.raw(",\"loaderId\":\"loader-");
    try w.int(st.devtools.loader_seq);
    try w.raw("\"}");
    return json_rpc.formatResponse(allocator, req_id, w.buf.items);
}

fn handlePageCaptureScreenshot(engine: anytype, allocator: std.mem.Allocator, req_id: ?i64) ![]u8 {
    const png_bytes = try engine.renderPng(allocator);
    defer allocator.free(png_bytes);

    const b64_len = std.base64.standard.Encoder.calcSize(png_bytes.len);
    const b64 = try allocator.alloc(u8, b64_len);
    defer allocator.free(b64);
    _ = std.base64.standard.Encoder.encode(b64, png_bytes);

    var w = json_rpc.JsonWriter.init(allocator);
    defer w.deinit();
    try w.raw("{\"data\":");
    try w.string(b64);
    try w.byte('}');
    return json_rpc.formatResponse(allocator, req_id, w.buf.items);
}

fn handleDomGetDocument(
    engine: anytype,
    allocator: std.mem.Allocator,
    req_id: ?i64,
    params: ?std.json.ObjectMap,
) ![]u8 {
    const st = engine.state;
    try st.bridge.syncWrappersToDom();
    const depth_param = json_rpc.getIntParam(params, "depth") orelse -1;
    const max_depth: usize = if (depth_param < 0)
        st.dom.limits.max_depth
    else
        @intCast(@min(depth_param, @as(i64, @intCast(st.dom.limits.max_depth))));

    var w = json_rpc.JsonWriter.init(allocator);
    defer w.deinit();
    try w.raw("{\"root\":");
    if (st.dom.root != none) {
        try writeDomNodeJson(&st.dom, &w, st.dom.root, 0, max_depth);
    } else {
        try w.nullVal();
    }
    try w.byte('}');
    return json_rpc.formatResponse(allocator, req_id, w.buf.items);
}

fn writeDomNodeJson(doc: *const Dom, w: *json_rpc.JsonWriter, id: NodeId, depth: usize, max_depth: usize) !void {
    const n = doc.get(id) orelse {
        try w.nullVal();
        return;
    };

    const node_type: u8 = switch (n.kind) {
        .element => 1,
        .text => 3,
        .comment => 8,
        .document => 9,
        .doctype => 10,
    };

    try w.raw("{\"nodeId\":");
    try w.int(id);
    try w.raw(",\"backendNodeId\":");
    try w.int(id);
    try w.raw(",\"nodeType\":");
    try w.int(node_type);
    try w.raw(",\"nodeName\":");
    switch (n.kind) {
        .document => try w.string("#document"),
        .text => try w.string("#text"),
        .comment => try w.string("#comment"),
        .doctype => try w.string("html"),
        .element => {
            var upper_buf: [64]u8 = undefined;
            const nlen = @min(n.tag.len, upper_buf.len);
            for (n.tag[0..nlen], 0..) |c, i| upper_buf[i] = std.ascii.toUpper(c);
            try w.string(upper_buf[0..nlen]);
        },
    }
    try w.raw(",\"localName\":");
    try w.string(if (n.kind == .element) n.tag else "");
    try w.raw(",\"nodeValue\":");
    try w.string(if (n.kind == .text or n.kind == .comment) n.text else "");

    if (n.kind == .element) {
        try w.raw(",\"attributes\":[");
        for (n.attrs.items, 0..) |a, idx| {
            if (idx > 0) try w.byte(',');
            try w.string(a.name);
            try w.byte(',');
            try w.string(a.value);
        }
        try w.byte(']');
    }

    var child_count: usize = 0;
    var ch = n.first_child;
    while (ch != none) : (ch = doc.nodes.items[ch].next_sibling) {
        child_count += 1;
    }
    try w.raw(",\"childNodeCount\":");
    try w.int(child_count);

    if (depth < max_depth and child_count > 0) {
        try w.raw(",\"children\":[");
        var first = true;
        ch = n.first_child;
        while (ch != none) : (ch = doc.nodes.items[ch].next_sibling) {
            if (!first) try w.byte(',');
            first = false;
            try writeDomNodeJson(doc, w, ch, depth + 1, max_depth);
        }
        try w.byte(']');
    }
    try w.byte('}');
}

fn resolveSubtreeNodeId(doc: *const Dom, params: ?std.json.ObjectMap) ?NodeId {
    const nid_i = json_rpc.getIntParam(params, "nodeId") orelse return doc.root;
    const nid = std.math.cast(NodeId, nid_i) orelse return null;
    if (doc.get(nid) == null) return null;
    return nid;
}

fn handleDomQuerySelector(
    engine: anytype,
    allocator: std.mem.Allocator,
    req_id: ?i64,
    params: ?std.json.ObjectMap,
) ![]u8 {
    const st = engine.state;
    try st.bridge.syncWrappersToDom();
    const scope = resolveSubtreeNodeId(&st.dom, params) orelse {
        return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_params, "Invalid nodeId");
    };
    const sel = json_rpc.getStringParam(params, "selector") orelse {
        return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_params, "Missing selector");
    };

    const all = st.dom.querySelectorAll(allocator, sel) catch |err| {
        if (err == error.OutOfMemory) return error.OutOfMemory;
        return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_params, "Invalid CSS selector");
    };
    defer allocator.free(all);

    var found: NodeId = 0;
    for (all) |cand| {
        if (scope == st.dom.root or (cand != scope and st.dom.isAncestor(scope, cand))) {
            found = cand;
            break;
        }
    }

    var w = json_rpc.JsonWriter.init(allocator);
    defer w.deinit();
    try w.raw("{\"nodeId\":");
    try w.int(found);
    try w.byte('}');
    return json_rpc.formatResponse(allocator, req_id, w.buf.items);
}

fn handleDomQuerySelectorAll(
    engine: anytype,
    allocator: std.mem.Allocator,
    req_id: ?i64,
    params: ?std.json.ObjectMap,
) ![]u8 {
    const st = engine.state;
    try st.bridge.syncWrappersToDom();
    const scope = resolveSubtreeNodeId(&st.dom, params) orelse {
        return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_params, "Invalid nodeId");
    };
    const sel = json_rpc.getStringParam(params, "selector") orelse {
        return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_params, "Missing selector");
    };

    const all = st.dom.querySelectorAll(allocator, sel) catch |err| {
        if (err == error.OutOfMemory) return error.OutOfMemory;
        return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_params, "Invalid CSS selector");
    };
    defer allocator.free(all);

    var w = json_rpc.JsonWriter.init(allocator);
    defer w.deinit();
    try w.raw("{\"nodeIds\":[");
    var first = true;
    for (all) |cand| {
        if (scope == st.dom.root or (cand != scope and st.dom.isAncestor(scope, cand))) {
            if (!first) try w.byte(',');
            first = false;
            try w.int(cand);
        }
    }
    try w.raw("]}");
    return json_rpc.formatResponse(allocator, req_id, w.buf.items);
}

fn handleDomGetOuterHTML(
    engine: anytype,
    allocator: std.mem.Allocator,
    req_id: ?i64,
    params: ?std.json.ObjectMap,
) ![]u8 {
    const st = engine.state;
    try st.bridge.syncWrappersToDom();
    const nid = resolveSubtreeNodeId(&st.dom, params) orelse {
        return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_params, "Invalid nodeId");
    };
    const n = st.dom.get(nid).?;

    var html_out: std.ArrayList(u8) = .empty;
    defer html_out.deinit(allocator);

    if (n.kind == .document) {
        const inner = try st.dom.getInnerHTML(allocator, nid);
        defer allocator.free(inner);
        try html_out.appendSlice(allocator, inner);
    } else if (n.kind == .text) {
        try html_out.appendSlice(allocator, n.text);
    } else if (n.kind == .element) {
        try html_out.append(allocator, '<');
        try html_out.appendSlice(allocator, n.tag);
        for (n.attrs.items) |a| {
            try html_out.append(allocator, ' ');
            try html_out.appendSlice(allocator, a.name);
            try html_out.appendSlice(allocator, "=\"");
            try html_out.appendSlice(allocator, a.value);
            try html_out.append(allocator, '"');
        }
        try html_out.append(allocator, '>');
        if (!html_v2.tree.isVoidElement(n.tag)) {
            const inner = try st.dom.getInnerHTML(allocator, nid);
            defer allocator.free(inner);
            try html_out.appendSlice(allocator, inner);
            try html_out.appendSlice(allocator, "</");
            try html_out.appendSlice(allocator, n.tag);
            try html_out.append(allocator, '>');
        }
    }

    var w = json_rpc.JsonWriter.init(allocator);
    defer w.deinit();
    try w.raw("{\"outerHTML\":");
    try w.string(html_out.items);
    try w.byte('}');
    return json_rpc.formatResponse(allocator, req_id, w.buf.items);
}

fn handleDomSetAttributeValue(
    engine: anytype,
    allocator: std.mem.Allocator,
    req_id: ?i64,
    params: ?std.json.ObjectMap,
) ![]u8 {
    const st = engine.state;
    const nid_i = json_rpc.getIntParam(params, "nodeId") orelse {
        return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_params, "Missing nodeId");
    };
    const name = json_rpc.getStringParam(params, "name") orelse {
        return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_params, "Missing name");
    };
    const value = json_rpc.getStringParam(params, "value") orelse {
        return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_params, "Missing value");
    };
    const nid = std.math.cast(NodeId, nid_i) orelse {
        return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_params, "Invalid nodeId");
    };
    st.dom.setAttribute(nid, name, value) catch |err| {
        if (err == error.OutOfMemory) return error.OutOfMemory;
        return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_params, "Failed to set attribute");
    };
    st.layout_dirty = true;
    try st.bridge.refreshAllWrappers();
    try st.devtools.events.push("DOM.documentUpdated", "{}");
    return json_rpc.formatResponse(allocator, req_id, "{}");
}

fn handleDomGetBoxModel(
    engine: anytype,
    allocator: std.mem.Allocator,
    req_id: ?i64,
    params: ?std.json.ObjectMap,
) ![]u8 {
    const st = engine.state;
    const nid_i = json_rpc.getIntParam(params, "nodeId") orelse {
        return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_params, "Missing nodeId");
    };
    const nid = std.math.cast(NodeId, nid_i) orelse {
        return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_params, "Invalid nodeId");
    };
    if (st.dom.get(nid) == null) {
        return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_params, "Unknown nodeId");
    }

    const page = try engine.ensureLayout();
    const li = findLayoutNodeForDom(&st.dom, page, nid) orelse {
        return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.server_error, "Could not compute box model");
    };
    const ln = page.tree.getNode(li) orelse {
        return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.server_error, "Could not compute box model");
    };

    var w = json_rpc.JsonWriter.init(allocator);
    defer w.deinit();
    try w.raw("{\"model\":{\"content\":");
    try writeQuad(&w, ln.geom.content);
    try w.raw(",\"padding\":");
    try writeQuad(&w, ln.geom.padding);
    try w.raw(",\"border\":");
    try writeQuad(&w, ln.geom.border);
    try w.raw(",\"margin\":");
    try writeQuad(&w, ln.geom.margin);
    try w.raw(",\"width\":");
    try w.int(@as(i64, @intFromFloat(@round(ln.geom.border.w))));
    try w.raw(",\"height\":");
    try w.int(@as(i64, @intFromFloat(@round(ln.geom.border.h))));
    try w.raw("}}");
    return json_rpc.formatResponse(allocator, req_id, w.buf.items);
}

fn findLayoutNodeForDom(doc: *const Dom, page: *const render_v2.PageContext, dom_id: NodeId) ?layout_v2.NodeId {
    if (doc.getAttribute(dom_id, "id")) |elem_id| {
        if (elem_id.len > 0) {
            if (page.findLayoutNodeById(elem_id)) |li| return li;
        }
    }
    const target_ord = a11y.elementOrderIndex(doc, dom_id) orelse return null;
    var seen_ord: usize = 0;
    for (page.doc.nodes.items, 0..) |pn, p_dom_idx| {
        if (pn.kind != .element) continue;
        if (seen_ord == target_ord) {
            const p_dom_id: u32 = @intCast(p_dom_idx);
            for (page.layout_to_dom.items, 0..) |mapped_dom, li| {
                if (mapped_dom == p_dom_id) return @intCast(li);
            }
            return null;
        }
        seen_ord += 1;
    }
    return null;
}

fn writeQuad(w: *json_rpc.JsonWriter, r: layout_v2.Rect) !void {
    try w.byte('[');
    try w.float(r.x);
    try w.byte(',');
    try w.float(r.y);
    try w.byte(',');
    try w.float(r.right());
    try w.byte(',');
    try w.float(r.y);
    try w.byte(',');
    try w.float(r.right());
    try w.byte(',');
    try w.float(r.bottom());
    try w.byte(',');
    try w.float(r.x);
    try w.byte(',');
    try w.float(r.bottom());
    try w.byte(']');
}

fn handleRuntimeEvaluate(
    engine: anytype,
    allocator: std.mem.Allocator,
    req_id: ?i64,
    params: ?std.json.ObjectMap,
) ![]u8 {
    const expr = json_rpc.getStringParam(params, "expression") orelse {
        return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_params, "Missing expression");
    };

    const val = engine.evalJs(expr) catch |err| {
        if (err == error.OutOfMemory) return error.OutOfMemory;
        var w = json_rpc.JsonWriter.init(allocator);
        defer w.deinit();
        try w.raw("{\"result\":{\"type\":\"object\",\"subtype\":\"error\"},\"exceptionDetails\":{\"text\":");
        try w.string(@errorName(err));
        try w.raw("}}");
        return json_rpc.formatResponse(allocator, req_id, w.buf.items);
    };

    var w = json_rpc.JsonWriter.init(allocator);
    defer w.deinit();
    try w.raw("{\"result\":");
    switch (val) {
        .undefined => try w.raw("{\"type\":\"undefined\"}"),
        .null_val => try w.raw("{\"type\":\"object\",\"subtype\":\"null\",\"value\":null}"),
        .bool_val => |b| {
            try w.raw("{\"type\":\"boolean\",\"value\":");
            try w.boolean(b);
            try w.byte('}');
        },
        .number => |n| {
            try w.raw("{\"type\":\"number\",\"value\":");
            try w.float(n);
            try w.byte('}');
        },
        .string => |s| {
            try w.raw("{\"type\":\"string\",\"value\":");
            try w.string(s.bytes);
            try w.byte('}');
        },
        .array => try w.raw("{\"type\":\"object\",\"subtype\":\"array\",\"description\":\"Array\"}"),
        .function, .native_fn => try w.raw("{\"type\":\"function\",\"description\":\"Function\"}"),
        .err => try w.raw("{\"type\":\"object\",\"subtype\":\"error\",\"description\":\"Error\"}"),
        else => try w.raw("{\"type\":\"object\",\"description\":\"Object\"}"),
    }
    try w.byte('}');
    return json_rpc.formatResponse(allocator, req_id, w.buf.items);
}

fn handleGetCookies(
    engine: anytype,
    allocator: std.mem.Allocator,
    req_id: ?i64,
    params: ?std.json.ObjectMap,
) ![]u8 {
    const st = engine.state;
    const target_url = json_rpc.getStringParam(params, "url") orelse st.current_url;
    const include_http_only = json_rpc.getBoolParam(params, "includeHttpOnly") orelse true;

    const header = try st.profile.cookies.cookieHeaderAlloc(allocator, target_url, st.epoch_s, .{
        .is_http_api = include_http_only,
        .is_same_site = true,
    });
    defer allocator.free(header);

    var w = json_rpc.JsonWriter.init(allocator);
    defer w.deinit();
    try w.raw("{\"cookies\":[");
    if (header.len > 0) {
        var it = std.mem.splitSequence(u8, header, "; ");
        var first = true;
        while (it.next()) |pair| {
            if (pair.len == 0) continue;
            const eq = std.mem.indexOfScalar(u8, pair, '=') orelse continue;
            if (!first) try w.byte(',');
            first = false;
            try w.raw("{\"name\":");
            try w.string(pair[0..eq]);
            try w.raw(",\"value\":");
            try w.string(pair[eq + 1 ..]);
            try w.byte('}');
        }
    }
    try w.raw("]}");
    return json_rpc.formatResponse(allocator, req_id, w.buf.items);
}

fn handleStorageUsage(engine: anytype, allocator: std.mem.Allocator, req_id: ?i64) ![]u8 {
    const st = engine.state;
    const origin_str = try st.current_origin.serialize(allocator);
    defer allocator.free(origin_str);

    const local_bytes = st.profile.storage.usedBytes(.local, &st.current_origin) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => 0,
    };
    const session_bytes = st.profile.storage.usedBytes(.session, &st.current_origin) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => 0,
    };
    const local_len = st.profile.storage.length(.local, &st.current_origin) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => 0,
    };
    const session_len = st.profile.storage.length(.session, &st.current_origin) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => 0,
    };

    var w = json_rpc.JsonWriter.init(allocator);
    defer w.deinit();
    try w.raw("{\"origin\":");
    try w.string(origin_str);
    try w.raw(",\"localStorageBytes\":");
    try w.int(local_bytes);
    try w.raw(",\"localStorageLength\":");
    try w.int(local_len);
    try w.raw(",\"sessionStorageBytes\":");
    try w.int(session_bytes);
    try w.raw(",\"sessionStorageLength\":");
    try w.int(session_len);
    try w.raw(",\"cookieCount\":");
    try w.int(st.profile.cookies.count());
    try w.byte('}');
    return json_rpc.formatResponse(allocator, req_id, w.buf.items);
}

fn handleSecurityGetViolations(engine: anytype, allocator: std.mem.Allocator, req_id: ?i64) ![]u8 {
    const st = engine.state;
    var w = json_rpc.JsonWriter.init(allocator);
    defer w.deinit();
    try w.raw("{\"ssrfBlocks\":");
    try w.int(st.devtools.ssrf_blocks);
    try w.raw(",\"cspBlocks\":");
    try w.int(st.devtools.csp_blocks);
    try w.raw(",\"cspViolations\":[");
    if (st.csp) |*csp| {
        for (csp.violations.items, 0..) |v, idx| {
            if (idx > 0) try w.byte(',');
            try w.raw("{\"directive\":");
            try w.string(@tagName(v.directive));
            try w.raw(",\"blockedUri\":");
            try w.string(v.blocked_uri);
            try w.byte('}');
        }
    }
    try w.raw("]}");
    return json_rpc.formatResponse(allocator, req_id, w.buf.items);
}
