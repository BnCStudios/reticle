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
const input = devtools_v2.input;
const agent_mod = @import("agent.zig");
const bridge_mod = @import("bridge.zig");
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
    network,
    input,

    pub fn name(self: TraceCategory) []const u8 {
        return switch (self) {
            .navigation => "navigation",
            .script => "script",
            .layout => "layout",
            .storage => "storage",
            .cookie => "cookie",
            .security => "security",
            .devtools => "devtools",
            .network => "network",
            .input => "input",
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
    /// Set on input entries only: whether a human or an agent caused the input.
    origin: input.Origin = .none,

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
        return self.recordWithOrigin(epoch_s, virtual_ms, category, event_name, detail, .none);
    }

    pub fn recordWithOrigin(
        self: *TraceLog,
        epoch_s: i64,
        virtual_ms: u64,
        category: TraceCategory,
        event_name: []const u8,
        detail: []const u8,
        origin: input.Origin,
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
            .origin = origin,
        });
    }

    pub fn clone(self: *const TraceLog, allocator: std.mem.Allocator) !TraceLog {
        var copy = TraceLog.init(allocator, self.max_entries, self.max_detail_bytes);
        errdefer copy.deinit();
        copy.next_seq = self.next_seq;
        try copy.entries.ensureTotalCapacity(allocator, self.entries.items.len);
        for (self.entries.items) |e| {
            const name_dup = try allocator.dupe(u8, e.name);
            errdefer allocator.free(name_dup);
            const detail_dup = try allocator.dupe(u8, e.detail);
            errdefer allocator.free(detail_dup);
            copy.entries.appendAssumeCapacity(.{
                .seq = e.seq,
                .epoch_s = e.epoch_s,
                .virtual_ms = e.virtual_ms,
                .category = e.category,
                .name = name_dup,
                .detail = detail_dup,
                .origin = e.origin,
            });
        }
        return copy;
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
            if (e.origin != .none) {
                try w.raw(",\"origin\":");
                try w.string(@tagName(e.origin));
            }
            try w.byte('}');
        }
        try w.byte(']');
    }
};

pub const max_remote_objects: usize = 256;

pub const RemoteObjectEntry = struct {
    in_use: bool = false,
    id: u64 = 0,
    val: js_v2.Value = .undefined,
};

pub const NetworkHeader = struct {
    name: []const u8,
    value: []const u8,
};

pub const DevToolsBridge = struct {
    allocator: std.mem.Allocator,
    events: json_rpc.EventQueue,
    trace: TraceLog,
    completed_trace: ?TraceLog = null,
    max_message_bytes: usize,
    frame_id: []const u8 = "main-frame",
    loader_seq: u64 = 1,
    page_enabled: bool = false,
    runtime_enabled: bool = false,
    security_enabled: bool = false,
    network_enabled: bool = false,
    tracing_active: bool = false,
    next_request_id: u64 = 1,
    ssrf_blocks: u64 = 0,
    csp_blocks: u64 = 0,
    remote_objects: [max_remote_objects]RemoteObjectEntry = @splat(.{}),
    next_remote_object_id: u64 = 1,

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
        if (self.completed_trace) |*ct| ct.deinit();
    }

    pub fn clearRemoteObjects(self: *DevToolsBridge) void {
        for (&self.remote_objects) |*e| e.* = .{};
    }

    pub fn registerRemoteObject(self: *DevToolsBridge, val: js_v2.Value) ?u64 {
        for (&self.remote_objects) |*e| {
            if (!e.in_use) {
                const id = self.next_remote_object_id;
                self.next_remote_object_id += 1;
                e.* = .{ .in_use = true, .id = id, .val = val };
                return id;
            }
        }
        // Evict oldest slot (index 0) deterministically if registry is full.
        const id = self.next_remote_object_id;
        self.next_remote_object_id += 1;
        self.remote_objects[0] = .{ .in_use = true, .id = id, .val = val };
        return id;
    }

    pub fn lookupRemoteObject(self: *const DevToolsBridge, object_id: []const u8) ?js_v2.Value {
        if (!std.mem.startsWith(u8, object_id, "obj-")) return null;
        const parsed = std.fmt.parseInt(u64, object_id[4..], 10) catch return null;
        for (self.remote_objects) |e| {
            if (e.in_use and e.id == parsed) return e.val;
        }
        return null;
    }

    pub fn releaseRemoteObject(self: *DevToolsBridge, object_id: []const u8) void {
        if (!std.mem.startsWith(u8, object_id, "obj-")) return;
        const parsed = std.fmt.parseInt(u64, object_id[4..], 10) catch return;
        for (&self.remote_objects) |*e| {
            if (e.in_use and e.id == parsed) {
                e.* = .{};
                return;
            }
        }
    }

    pub fn clearCompletedTrace(self: *DevToolsBridge) void {
        if (self.completed_trace) |*ct| {
            ct.deinit();
            self.completed_trace = null;
        }
    }

    pub fn noteNavigation(self: *DevToolsBridge, epoch_s: i64, virtual_ms: u64, url: []const u8) !void {
        self.loader_seq += 1;
        try self.trace.record(epoch_s, virtual_ms, .navigation, "navigate", url);
        try self.events.push("DOM.documentUpdated", "{}");
    }

    pub fn nextRequestId(self: *DevToolsBridge) u64 {
        const id = self.next_request_id;
        self.next_request_id += 1;
        return id;
    }

    pub fn noteDomContentLoaded(self: *DevToolsBridge, virtual_ms: u64, url: []const u8) !void {
        if (self.page_enabled) {
            var w = json_rpc.JsonWriter.init(self.allocator);
            defer w.deinit();
            try w.raw("{\"timestamp\":");
            try w.int(virtual_ms);
            try w.raw(",\"url\":");
            try w.string(url);
            try w.byte('}');
            try self.events.push("Page.domContentEventFired", w.buf.items);
        }
    }

    pub fn noteLoadCompleted(self: *DevToolsBridge, url: []const u8) !void {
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

    pub fn noteNetworkRequestWillBeSent(
        self: *DevToolsBridge,
        epoch_s: i64,
        virtual_ms: u64,
        request_id: u64,
        url: []const u8,
        method: []const u8,
        resource_type: []const u8,
    ) !void {
        try self.trace.record(epoch_s, virtual_ms, .network, "requestWillBeSent", url);
        if (!self.network_enabled) return;
        var w = json_rpc.JsonWriter.init(self.allocator);
        defer w.deinit();
        try w.raw("{\"requestId\":\"req-");
        try w.int(request_id);
        try w.raw("\",\"loaderId\":\"loader-");
        try w.int(self.loader_seq);
        try w.raw("\",\"documentURL\":");
        try w.string(url);
        try w.raw(",\"request\":{\"url\":");
        try w.string(url);
        try w.raw(",\"method\":");
        try w.string(method);
        try w.raw("},\"timestamp\":");
        try w.int(virtual_ms);
        try w.raw(",\"type\":");
        try w.string(resource_type);
        try w.byte('}');
        try self.events.push("Network.requestWillBeSent", w.buf.items);
    }

    pub fn noteNetworkResponseReceived(
        self: *DevToolsBridge,
        epoch_s: i64,
        virtual_ms: u64,
        request_id: u64,
        url: []const u8,
        status: u16,
        status_text: []const u8,
        mime_type: []const u8,
        headers: []const NetworkHeader,
        resource_type: []const u8,
    ) !void {
        try self.trace.record(epoch_s, virtual_ms, .network, "responseReceived", url);
        if (!self.network_enabled) return;
        var w = json_rpc.JsonWriter.init(self.allocator);
        defer w.deinit();
        try w.raw("{\"requestId\":\"req-");
        try w.int(request_id);
        try w.raw("\",\"loaderId\":\"loader-");
        try w.int(self.loader_seq);
        try w.raw("\",\"timestamp\":");
        try w.int(virtual_ms);
        try w.raw(",\"type\":");
        try w.string(resource_type);
        try w.raw(",\"response\":{\"url\":");
        try w.string(url);
        try w.raw(",\"status\":");
        try w.int(status);
        try w.raw(",\"statusText\":");
        try w.string(status_text);
        try w.raw(",\"mimeType\":");
        try w.string(mime_type);
        try w.raw(",\"headers\":{");
        for (headers, 0..) |h, i| {
            if (i > 0) try w.byte(',');
            try w.string(h.name);
            try w.byte(':');
            try w.string(h.value);
        }
        try w.raw("}}}");
        try self.events.push("Network.responseReceived", w.buf.items);
    }

    pub fn noteNetworkLoadingFinished(
        self: *DevToolsBridge,
        epoch_s: i64,
        virtual_ms: u64,
        request_id: u64,
        encoded_data_length: usize,
    ) !void {
        try self.trace.record(epoch_s, virtual_ms, .network, "loadingFinished", "");
        if (!self.network_enabled) return;
        var w = json_rpc.JsonWriter.init(self.allocator);
        defer w.deinit();
        try w.raw("{\"requestId\":\"req-");
        try w.int(request_id);
        try w.raw("\",\"timestamp\":");
        try w.int(virtual_ms);
        try w.raw(",\"encodedDataLength\":");
        try w.int(encoded_data_length);
        try w.byte('}');
        try self.events.push("Network.loadingFinished", w.buf.items);
    }

    pub fn noteNetworkLoadingFailed(
        self: *DevToolsBridge,
        epoch_s: i64,
        virtual_ms: u64,
        request_id: u64,
        resource_type: []const u8,
        error_text: []const u8,
        canceled: bool,
    ) !void {
        try self.trace.record(epoch_s, virtual_ms, .network, "loadingFailed", error_text);
        if (!self.network_enabled) return;
        var w = json_rpc.JsonWriter.init(self.allocator);
        defer w.deinit();
        try w.raw("{\"requestId\":\"req-");
        try w.int(request_id);
        try w.raw("\",\"timestamp\":");
        try w.int(virtual_ms);
        try w.raw(",\"type\":");
        try w.string(resource_type);
        try w.raw(",\"errorText\":");
        try w.string(error_text);
        try w.raw(",\"canceled\":");
        try w.raw(if (canceled) "true" else "false");
        try w.byte('}');
        try self.events.push("Network.loadingFailed", w.buf.items);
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

    if (!std.mem.eql(u8, method, "Tracing.getTrace")) {
        try st.devtools.trace.record(st.epoch_s, st.timers.now_ms, .devtools, method, st.current_url);
    }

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
    if (std.mem.eql(u8, method, "DOM.resolveNode")) {
        return handleDomResolveNode(engine, allocator, req_id, params);
    }
    if (std.mem.eql(u8, method, "DOM.focus")) {
        return handleDomFocus(engine, allocator, req_id, params);
    }

    // Input domain
    if (std.mem.eql(u8, method, "Input.dispatchMouseEvent")) {
        return switch (input.parseMouse(params)) {
            .invalid => |msg| json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_params, msg),
            .ok => |ev| inputResponse(allocator, req_id, engine.dispatchMouseInput(ev, .human)),
        };
    }
    if (std.mem.eql(u8, method, "Input.dispatchKeyEvent")) {
        return switch (input.parseKey(params)) {
            .invalid => |msg| json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_params, msg),
            .ok => |ev| inputResponse(allocator, req_id, engine.dispatchKeyInput(ev, .human)),
        };
    }
    if (std.mem.eql(u8, method, "Input.insertText")) {
        const text = json_rpc.getStringParam(params, "text") orelse {
            return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_params, "Missing text");
        };
        return inputResponse(allocator, req_id, engine.insertText(text));
    }

    // Agent domain
    if (std.mem.eql(u8, method, "Agent.observe")) {
        const observed = try agent_mod.observeJson(engine, allocator);
        defer allocator.free(observed);
        return json_rpc.formatResponse(allocator, req_id, observed);
    }
    if (std.mem.eql(u8, method, "Agent.act")) {
        return handleAgentAct(engine, allocator, req_id, params);
    }

    // Runtime domain
    if (std.mem.eql(u8, method, "Runtime.enable")) {
        st.devtools.runtime_enabled = true;
        return json_rpc.formatResponse(allocator, req_id, "{}");
    }
    if (std.mem.eql(u8, method, "Runtime.evaluate")) {
        return handleRuntimeEvaluate(engine, allocator, req_id, params);
    }
    if (std.mem.eql(u8, method, "Runtime.callFunctionOn")) {
        return handleRuntimeCallFunctionOn(engine, allocator, req_id, params);
    }
    if (std.mem.eql(u8, method, "Runtime.releaseObject")) {
        if (json_rpc.getStringParam(params, "objectId")) |oid| {
            st.devtools.releaseRemoteObject(oid);
        }
        return json_rpc.formatResponse(allocator, req_id, "{}");
    }

    // Accessibility domain
    if (std.mem.eql(u8, method, "Accessibility.getFullAXTree")) {
        const page = try engine.ensureLayout();
        const ax_json = try a11y.buildFullAXTreeJson(allocator, &st.dom, page, st.dom.activeElement());
        defer allocator.free(ax_json);
        return json_rpc.formatResponse(allocator, req_id, ax_json);
    }

    // Network domain
    if (std.mem.eql(u8, method, "Network.enable")) {
        st.devtools.network_enabled = true;
        return json_rpc.formatResponse(allocator, req_id, "{}");
    }
    if (std.mem.eql(u8, method, "Network.disable")) {
        st.devtools.network_enabled = false;
        return json_rpc.formatResponse(allocator, req_id, "{}");
    }

    // Storage / Network cookie inspection
    if (std.mem.eql(u8, method, "Network.getCookies")) {
        return handleNetworkGetCookies(engine, allocator, req_id, params);
    }
    if (std.mem.eql(u8, method, "Storage.getCookies")) {
        return handleStorageGetCookies(engine, allocator, req_id, params);
    }
    if (std.mem.eql(u8, method, "Storage.getUsageAndQuota")) {
        return handleStorageUsage(engine, allocator, req_id, params);
    }
    if (std.mem.eql(u8, method, "Storage.clearDataForOrigin")) {
        return handleStorageClearDataForOrigin(engine, allocator, req_id, params);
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
        st.devtools.clearCompletedTrace();
        st.devtools.trace.clear();
        st.devtools.tracing_active = true;
        return json_rpc.formatResponse(allocator, req_id, "{}");
    }
    if (std.mem.eql(u8, method, "Tracing.end")) {
        var snapshot = try st.devtools.trace.clone(st.devtools.allocator);
        var committed = false;
        errdefer if (!committed) snapshot.deinit();
        try st.devtools.events.push("Tracing.tracingComplete", "{}");
        st.devtools.clearCompletedTrace();
        st.devtools.completed_trace = snapshot;
        committed = true;
        st.devtools.tracing_active = false;
        return json_rpc.formatResponse(allocator, req_id, "{}");
    }
    if (std.mem.eql(u8, method, "Tracing.getTrace")) {
        var w = json_rpc.JsonWriter.init(allocator);
        defer w.deinit();
        try w.raw("{\"events\":");
        if (!st.devtools.tracing_active) {
            if (st.devtools.completed_trace) |*ct| {
                try ct.writeJson(&w);
            } else {
                try st.devtools.trace.writeJson(&w);
            }
        } else {
            try st.devtools.trace.writeJson(&w);
        }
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
        try appendEscapedText(allocator, &html_out, n.text);
    } else if (n.kind == .element) {
        try html_out.append(allocator, '<');
        try html_out.appendSlice(allocator, n.tag);
        for (n.attrs.items) |a| {
            try html_out.append(allocator, ' ');
            try html_out.appendSlice(allocator, a.name);
            try html_out.appendSlice(allocator, "=\"");
            try appendEscapedAttr(allocator, &html_out, a.value);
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
    const li = findLayoutNodeForDom(page, nid) orelse {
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

/// Finds the layout box of a live element through the node id that `serializeDomForRender`
/// stamps on it. Matching by `id` attribute would return the wrong box for duplicate ids.
pub fn findLayoutNodeForDom(page: *const render_v2.PageContext, dom_id: NodeId) ?layout_v2.NodeId {
    var buf: [16]u8 = undefined;
    const want = std.fmt.bufPrint(&buf, "{d}", .{dom_id}) catch return null;
    for (page.layout_to_dom.items, 0..) |render_id, li| {
        if (render_id == html_v2.tree.none) continue;
        const stamp = page.doc.getAttr(render_id, "data-zbe-nid") orelse continue;
        if (std.mem.eql(u8, stamp, want)) return @intCast(li);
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

fn writeJsValueAsJson(w: *json_rpc.JsonWriter, val: js_v2.Value, depth: usize) !void {
    if (depth > 8) {
        try w.raw("null");
        return;
    }
    switch (val) {
        .undefined, .null_val => try w.raw("null"),
        .bool_val => |b| try w.boolean(b),
        .number => |n| {
            if (std.math.isFinite(n)) {
                try w.float(n);
            } else {
                try w.raw("null");
            }
        },
        .string => |s| try w.string(s.bytes),
        .array => |arr| {
            try w.byte('[');
            for (arr.items.items, 0..) |item, idx| {
                if (idx > 0) try w.byte(',');
                try writeJsValueAsJson(w, item, depth + 1);
            }
            try w.byte(']');
        },
        .object => |obj| {
            try w.byte('{');
            var first = true;
            for (obj.props.items) |prop| {
                if (std.mem.startsWith(u8, prop.key, "__zbe")) continue;
                if (prop.val == .undefined or prop.val == .function or prop.val == .native_fn) continue;
                if (!first) try w.byte(',');
                first = false;
                try w.string(prop.key);
                try w.byte(':');
                try writeJsValueAsJson(w, prop.val, depth + 1);
            }
            try w.byte('}');
        },
        else => try w.raw("null"),
    }
}

fn writeRemoteObject(
    st: anytype,
    w: *json_rpc.JsonWriter,
    val: js_v2.Value,
    return_by_value: bool,
) !void {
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
        .array => {
            try w.raw("{\"type\":\"object\",\"subtype\":\"array\",\"description\":\"Array\"");
            if (return_by_value) {
                try w.raw(",\"value\":");
                try writeJsValueAsJson(w, val, 0);
            } else if (st.devtools.registerRemoteObject(val)) |oid| {
                try w.raw(",\"objectId\":\"obj-");
                try w.int(oid);
                try w.byte('"');
            }
            try w.byte('}');
        },
        .function, .native_fn => {
            try w.raw("{\"type\":\"function\",\"description\":\"Function\"");
            if (!return_by_value) {
                if (st.devtools.registerRemoteObject(val)) |oid| {
                    try w.raw(",\"objectId\":\"obj-");
                    try w.int(oid);
                    try w.byte('"');
                }
            }
            try w.byte('}');
        },
        .err => try w.raw("{\"type\":\"object\",\"subtype\":\"error\",\"description\":\"Error\"}"),
        else => {
            try w.raw("{\"type\":\"object\",\"description\":\"Object\"");
            if (return_by_value) {
                try w.raw(",\"value\":");
                try writeJsValueAsJson(w, val, 0);
            } else if (st.devtools.registerRemoteObject(val)) |oid| {
                try w.raw(",\"objectId\":\"obj-");
                try w.int(oid);
                try w.byte('"');
            }
            try w.byte('}');
        },
    }
}

fn jsonValueToJsValue(vm: *js_v2.vm.Vm, jv: std.json.Value, depth: usize) !js_v2.Value {
    if (depth > 8) return .null_val;
    return switch (jv) {
        .null => .null_val,
        .bool => |b| .{ .bool_val = b },
        .integer => |i| .{ .number = @floatFromInt(i) },
        .float => |f| .{ .number = f },
        .number_string => |ns| .{ .number = std.fmt.parseFloat(f64, ns) catch 0 },
        .string => |s| .{ .string = try vm.heap.newString(s) },
        .array => |arr| blk: {
            const js_arr = try vm.heap.newArray();
            const ha = vm.heap.alloc();
            for (arr.items) |it| {
                try js_arr.items.append(ha, try jsonValueToJsValue(vm, it, depth + 1));
            }
            break :blk .{ .array = js_arr };
        },
        .object => |obj| blk: {
            const js_obj = try vm.heap.newObject(vm.object_proto);
            const ha = vm.heap.alloc();
            var it = obj.iterator();
            while (it.next()) |kv| {
                try js_obj.set(ha, kv.key_ptr.*, try jsonValueToJsValue(vm, kv.value_ptr.*, depth + 1));
            }
            break :blk .{ .object = js_obj };
        },
    };
}

fn handleDomResolveNode(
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
    const wrapped = try st.bridge.wrapNode(nid);
    var w = json_rpc.JsonWriter.init(allocator);
    defer w.deinit();
    try w.raw("{\"object\":");
    try writeRemoteObject(st, &w, wrapped, false);
    try w.byte('}');
    return json_rpc.formatResponse(allocator, req_id, w.buf.items);
}

fn inputResponse(allocator: std.mem.Allocator, req_id: ?i64, result: anyerror!input.Outcome) ![]u8 {
    _ = result catch |err| {
        if (err == error.OutOfMemory) return error.OutOfMemory;
        return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.server_error, @errorName(err));
    };
    return json_rpc.formatResponse(allocator, req_id, "{}");
}

fn handleDomFocus(
    engine: anytype,
    allocator: std.mem.Allocator,
    req_id: ?i64,
    params: ?std.json.ObjectMap,
) ![]u8 {
    const st = engine.state;
    const nid: NodeId = if (json_rpc.getStringParam(params, "objectId")) |oid| blk: {
        const val = st.devtools.lookupRemoteObject(oid) orelse {
            return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_params, "Unknown objectId");
        };
        break :blk bridge_mod.extractNodeId(val) orelse {
            return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_params, "Object is not a node");
        };
    } else blk: {
        const nid_i = json_rpc.getIntParam(params, "nodeId") orelse json_rpc.getIntParam(params, "backendNodeId") orelse {
            return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_params, "Missing nodeId");
        };
        break :blk std.math.cast(NodeId, nid_i) orelse {
            return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_params, "Invalid nodeId");
        };
    };
    const focused = engine.focusNode(nid) catch |err| {
        if (err == error.OutOfMemory) return error.OutOfMemory;
        return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.server_error, @errorName(err));
    };
    if (!focused) {
        return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.server_error, "Element is not focusable");
    }
    return json_rpc.formatResponse(allocator, req_id, "{}");
}

fn handleAgentAct(
    engine: anytype,
    allocator: std.mem.Allocator,
    req_id: ?i64,
    params: ?std.json.ObjectMap,
) ![]u8 {
    const request = switch (agent_mod.parseAct(params)) {
        .ok => |r| r,
        .invalid => |msg| return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_params, msg),
    };
    const result = agent_mod.act(engine, request) catch |err| {
        if (err == error.OutOfMemory) return error.OutOfMemory;
        return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.server_error, @errorName(err));
    };
    switch (result) {
        .refused => |reason| return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.server_error, reason.message()),
        .performed => |outcome| {
            var w = json_rpc.JsonWriter.init(allocator);
            defer w.deinit();
            try w.raw("{\"performed\":true,\"clicked\":");
            try w.boolean(outcome.clicked);
            try w.raw(",\"textInserted\":");
            try w.boolean(outcome.text_inserted);
            try w.raw(",\"defaultPrevented\":");
            try w.boolean(outcome.default_prevented);
            try w.raw(",\"navigated\":");
            try w.boolean(outcome.navigated);
            try w.raw(",\"submitted\":");
            try w.boolean(outcome.submitted);
            try w.raw(",\"typedCharacters\":");
            try w.int(outcome.typed_characters);
            try w.byte('}');
            return json_rpc.formatResponse(allocator, req_id, w.buf.items);
        },
    }
}

fn handleRuntimeEvaluate(
    engine: anytype,
    allocator: std.mem.Allocator,
    req_id: ?i64,
    params: ?std.json.ObjectMap,
) ![]u8 {
    const st = engine.state;
    const expr = json_rpc.getStringParam(params, "expression") orelse {
        return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_params, "Missing expression");
    };
    const return_by_value = json_rpc.getBoolParam(params, "returnByValue") orelse false;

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
    try writeRemoteObject(st, &w, val, return_by_value);
    try w.byte('}');
    return json_rpc.formatResponse(allocator, req_id, w.buf.items);
}

fn handleRuntimeCallFunctionOn(
    engine: anytype,
    allocator: std.mem.Allocator,
    req_id: ?i64,
    params: ?std.json.ObjectMap,
) ![]u8 {
    const st = engine.state;
    const fn_decl = json_rpc.getStringParam(params, "functionDeclaration") orelse {
        return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_params, "Missing functionDeclaration");
    };
    const return_by_value = json_rpc.getBoolParam(params, "returnByValue") orelse false;

    var this_val: js_v2.Value = if (st.bridge.window_obj) |wo| .{ .object = wo } else .undefined;
    if (json_rpc.getStringParam(params, "objectId")) |oid| {
        this_val = st.devtools.lookupRemoteObject(oid) orelse {
            return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_params, "Unknown objectId");
        };
    }

    const vm = &st.js.inner;
    var js_args: std.ArrayList(js_v2.Value) = .empty;
    defer js_args.deinit(allocator);

    if (params) |p| {
        if (p.get("arguments")) |av| {
            if (av == .array) {
                for (av.array.items) |arg_item| {
                    if (arg_item != .object) {
                        try js_args.append(allocator, .undefined);
                        continue;
                    }
                    if (arg_item.object.get("objectId")) |oid_v| {
                        if (oid_v == .string) {
                            const resolved = st.devtools.lookupRemoteObject(oid_v.string) orelse {
                                return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_params, "Unknown argument objectId");
                            };
                            try js_args.append(allocator, resolved);
                            continue;
                        }
                    }
                    if (arg_item.object.get("value")) |vv| {
                        try js_args.append(allocator, try jsonValueToJsValue(vm, vv, 0));
                        continue;
                    }
                    if (arg_item.object.get("unserializableValue")) |uv| {
                        if (uv == .string) {
                            if (std.mem.eql(u8, uv.string, "NaN")) {
                                try js_args.append(allocator, .{ .number = std.math.nan(f64) });
                            } else if (std.mem.eql(u8, uv.string, "Infinity")) {
                                try js_args.append(allocator, .{ .number = std.math.inf(f64) });
                            } else if (std.mem.eql(u8, uv.string, "-Infinity")) {
                                try js_args.append(allocator, .{ .number = -std.math.inf(f64) });
                            } else {
                                try js_args.append(allocator, .undefined);
                            }
                            continue;
                        }
                    }
                    try js_args.append(allocator, .undefined);
                }
            }
        }
    }

    // Wrap functionDeclaration in parentheses so JS parses function expressions cleanly.
    const wrapped_src = try std.fmt.allocPrint(allocator, "({s})", .{fn_decl});
    defer allocator.free(wrapped_src);

    try st.bridge.syncWrappersToDom();
    st.js.resetInstructionCount();
    const fn_val = st.js.eval(wrapped_src) catch |err| {
        if (err == error.OutOfMemory) return error.OutOfMemory;
        var w = json_rpc.JsonWriter.init(allocator);
        defer w.deinit();
        try w.raw("{\"result\":{\"type\":\"object\",\"subtype\":\"error\"},\"exceptionDetails\":{\"text\":");
        try w.string(@errorName(err));
        try w.raw("}}");
        return json_rpc.formatResponse(allocator, req_id, w.buf.items);
    };

    st.js.resetInstructionCount();
    const res_val = vm.callValue(fn_val, this_val, js_args.items) catch |err| {
        if (err == error.OutOfMemory) return error.OutOfMemory;
        engine.flushPendingNavigation() catch |nav_err| {
            if (nav_err == error.OutOfMemory) return error.OutOfMemory;
        };
        var w = json_rpc.JsonWriter.init(allocator);
        defer w.deinit();
        try w.raw("{\"result\":{\"type\":\"object\",\"subtype\":\"error\"},\"exceptionDetails\":{\"text\":");
        try w.string(@errorName(err));
        try w.raw("}}");
        return json_rpc.formatResponse(allocator, req_id, w.buf.items);
    };
    st.js.drainMicrotasks() catch |err| {
        if (err == error.OutOfMemory) return error.OutOfMemory;
    };
    try st.bridge.syncWrappersToDom();

    var w = json_rpc.JsonWriter.init(allocator);
    defer w.deinit();
    try w.raw("{\"result\":");
    try writeRemoteObject(st, &w, res_val, return_by_value);
    try w.byte('}');
    // The result is written out first: a navigation destroys the heap it lives in.
    engine.flushPendingNavigation() catch |err| {
        if (err == error.OutOfMemory) return error.OutOfMemory;
        return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.server_error, @errorName(err));
    };
    return json_rpc.formatResponse(allocator, req_id, w.buf.items);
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

fn cookieMatchesParsedUrl(
    c: *const storage_v2.cookie.Cookie,
    parsed_url: *const storage_v2.ParsedUrl,
    now_epoch_s: i64,
    include_http_only: bool,
) bool {
    if (c.isExpired(now_epoch_s)) return false;
    if (!include_http_only and c.http_only) return false;
    if (c.secure and !parsed_url.isSecureScheme()) return false;
    if (parsed_url.host.len == 0) return false;
    if (c.host_only) {
        if (!std.mem.eql(u8, parsed_url.host, c.domain)) return false;
    } else {
        if (!storage_v2.cookie.domainMatches(parsed_url.host, c.domain)) return false;
    }
    return storage_v2.cookie.pathMatches(parsed_url.path, c.path);
}

fn cookieMatchesOrigin(
    c: *const storage_v2.cookie.Cookie,
    origin: *const storage_v2.Origin,
    now_epoch_s: i64,
) bool {
    if (c.isExpired(now_epoch_s)) return false;
    if (origin.is_opaque or origin.host.len == 0) return false;
    const is_secure = std.ascii.eqlIgnoreCase(origin.scheme, "https") or std.ascii.eqlIgnoreCase(origin.scheme, "wss");
    if (c.secure and !is_secure) return false;
    if (c.host_only) {
        return std.mem.eql(u8, origin.host, c.domain);
    }
    return storage_v2.cookie.domainMatches(origin.host, c.domain);
}

fn writeCookieJson(w: *json_rpc.JsonWriter, c: *const storage_v2.cookie.Cookie) !void {
    try w.raw("{\"name\":");
    try w.string(c.name);
    try w.raw(",\"value\":");
    try w.string(c.value);
    try w.raw(",\"domain\":");
    try w.string(c.domain);
    try w.raw(",\"path\":");
    try w.string(c.path);
    try w.raw(",\"secure\":");
    try w.boolean(c.secure);
    try w.raw(",\"httpOnly\":");
    try w.boolean(c.http_only);
    try w.raw(",\"sameSite\":");
    try w.string(switch (c.same_site) {
        .strict => "Strict",
        .lax => "Lax",
        .none => "None",
    });
    try w.raw(",\"session\":");
    try w.boolean(c.expires_epoch_s == null);
    try w.raw(",\"expires\":");
    try w.int(c.expires_epoch_s orelse -1);
    try w.byte('}');
}

fn handleStorageGetCookies(
    engine: anytype,
    allocator: std.mem.Allocator,
    req_id: ?i64,
    params: ?std.json.ObjectMap,
) ![]u8 {
    const st = engine.state;
    const include_http_only = json_rpc.getBoolParam(params, "includeHttpOnly") orelse true;

    var w = json_rpc.JsonWriter.init(allocator);
    defer w.deinit();
    try w.raw("{\"cookies\":[");
    var first = true;
    for (st.profile.cookies.cookies.items) |*c| {
        if (c.isExpired(st.epoch_s)) continue;
        if (!include_http_only and c.http_only) continue;
        if (!first) try w.byte(',');
        first = false;
        try writeCookieJson(&w, c);
    }
    try w.raw("]}");
    return json_rpc.formatResponse(allocator, req_id, w.buf.items);
}

fn handleNetworkGetCookies(
    engine: anytype,
    allocator: std.mem.Allocator,
    req_id: ?i64,
    params: ?std.json.ObjectMap,
) ![]u8 {
    const st = engine.state;
    const include_http_only = json_rpc.getBoolParam(params, "includeHttpOnly") orelse true;

    var parsed_urls: std.ArrayList(storage_v2.ParsedUrl) = .empty;
    defer {
        for (parsed_urls.items) |*pu| pu.deinit(allocator);
        parsed_urls.deinit(allocator);
    }

    if (params) |p| {
        if (p.get("urls")) |urls_val| {
            const arr = switch (urls_val) {
                .array => |a| a,
                else => return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_params, "urls must be an array of strings"),
            };
            for (arr.items) |item| {
                const u_str = switch (item) {
                    .string => |s| s,
                    else => return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_params, "urls entries must be strings"),
                };
                var pu = storage_v2.ParsedUrl.parse(allocator, u_str) catch |err| switch (err) {
                    error.OutOfMemory => return error.OutOfMemory,
                    else => return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_params, "Invalid URL in urls"),
                };
                errdefer pu.deinit(allocator);
                try parsed_urls.append(allocator, pu);
            }
        } else if (p.get("url")) |url_val| {
            const u_str = switch (url_val) {
                .string => |s| s,
                else => return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_params, "url must be a string"),
            };
            var pu = storage_v2.ParsedUrl.parse(allocator, u_str) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                else => return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_params, "Invalid URL"),
            };
            errdefer pu.deinit(allocator);
            try parsed_urls.append(allocator, pu);
        } else {
            if (storage_v2.ParsedUrl.parse(allocator, st.current_url)) |pu_ok| {
                var pu = pu_ok;
                errdefer pu.deinit(allocator);
                try parsed_urls.append(allocator, pu);
            } else |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                else => {},
            }
        }
    } else {
        if (storage_v2.ParsedUrl.parse(allocator, st.current_url)) |pu_ok| {
            var pu = pu_ok;
            errdefer pu.deinit(allocator);
            try parsed_urls.append(allocator, pu);
        } else |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => {},
        }
    }

    var w = json_rpc.JsonWriter.init(allocator);
    defer w.deinit();
    try w.raw("{\"cookies\":[");
    var first = true;
    for (st.profile.cookies.cookies.items) |*c| {
        var matched = false;
        for (parsed_urls.items) |*pu| {
            if (cookieMatchesParsedUrl(c, pu, st.epoch_s, include_http_only)) {
                matched = true;
                break;
            }
        }
        if (!matched) continue;
        if (!first) try w.byte(',');
        first = false;
        try writeCookieJson(&w, c);
    }
    try w.raw("]}");
    return json_rpc.formatResponse(allocator, req_id, w.buf.items);
}

fn parseTargetOrigin(
    allocator: std.mem.Allocator,
    params: ?std.json.ObjectMap,
    fallback: *const storage_v2.Origin,
    owned_out: *?storage_v2.Origin,
) error{ OutOfMemory, InvalidOrigin }!*const storage_v2.Origin {
    if (params) |p| {
        if (p.get("origin")) |ov| {
            const origin_str = switch (ov) {
                .string => |s| s,
                else => return error.InvalidOrigin,
            };
            const parsed_origin = storage_v2.Origin.fromUrl(allocator, origin_str) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                else => return error.InvalidOrigin,
            };
            owned_out.* = parsed_origin;
            if (owned_out.*.?.is_opaque) {
                return error.InvalidOrigin;
            }
            return &owned_out.*.?;
        }
    }
    return fallback;
}

fn handleStorageUsage(
    engine: anytype,
    allocator: std.mem.Allocator,
    req_id: ?i64,
    params: ?std.json.ObjectMap,
) ![]u8 {
    const st = engine.state;
    var target_origin_owned: ?storage_v2.Origin = null;
    defer if (target_origin_owned) |*o| o.deinit(allocator);

    const target_origin = parseTargetOrigin(allocator, params, &st.current_origin, &target_origin_owned) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.InvalidOrigin => return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_params, "Invalid origin"),
    };

    const origin_str = try target_origin.serialize(allocator);
    defer allocator.free(origin_str);

    const local_bytes = st.profile.storage.usedBytes(.local, target_origin) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => 0,
    };
    const session_bytes = st.profile.storage.usedBytes(.session, target_origin) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => 0,
    };
    const local_len = st.profile.storage.length(.local, target_origin) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => 0,
    };
    const session_len = st.profile.storage.length(.session, target_origin) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => 0,
    };

    var cookie_count: usize = 0;
    for (st.profile.cookies.cookies.items) |*c| {
        if (cookieMatchesOrigin(c, target_origin, st.epoch_s)) {
            cookie_count += 1;
        }
    }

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
    try w.int(cookie_count);
    try w.byte('}');
    return json_rpc.formatResponse(allocator, req_id, w.buf.items);
}

fn handleStorageClearDataForOrigin(
    engine: anytype,
    allocator: std.mem.Allocator,
    req_id: ?i64,
    params: ?std.json.ObjectMap,
) ![]u8 {
    const st = engine.state;
    var target_origin_owned: ?storage_v2.Origin = null;
    defer if (target_origin_owned) |*o| o.deinit(allocator);

    const target_origin = parseTargetOrigin(allocator, params, &st.current_origin, &target_origin_owned) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.InvalidOrigin => return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_params, "Invalid origin"),
    };

    var clear_local = false;
    var clear_session = false;
    var clear_cookies = false;

    if (params != null and params.?.get("storageTypes") != null) {
        const st_val = params.?.get("storageTypes").?;
        const types_str = switch (st_val) {
            .string => |s| s,
            else => return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_params, "storageTypes must be a string"),
        };
        var any_tok = false;
        var it = std.mem.splitScalar(u8, types_str, ',');
        while (it.next()) |raw_tok| {
            const tok = std.mem.trim(u8, raw_tok, " \t\r\n");
            if (tok.len == 0) continue;
            any_tok = true;
            if (std.mem.eql(u8, tok, "all")) {
                clear_local = true;
                clear_session = true;
                clear_cookies = true;
            } else if (std.mem.eql(u8, tok, "local_storage")) {
                clear_local = true;
            } else if (std.mem.eql(u8, tok, "session_storage")) {
                clear_session = true;
            } else if (std.mem.eql(u8, tok, "cookies")) {
                clear_cookies = true;
            } else if (std.mem.eql(u8, tok, "appcache") or
                std.mem.eql(u8, tok, "file_systems") or
                std.mem.eql(u8, tok, "indexeddb") or
                std.mem.eql(u8, tok, "shader_cache") or
                std.mem.eql(u8, tok, "websql") or
                std.mem.eql(u8, tok, "service_workers") or
                std.mem.eql(u8, tok, "cache_storage") or
                std.mem.eql(u8, tok, "interest_groups") or
                std.mem.eql(u8, tok, "shared_storage") or
                std.mem.eql(u8, tok, "storage_buckets") or
                std.mem.eql(u8, tok, "other"))
            {
                // Valid CDP storage type not persisted in this engine; no-op.
            } else {
                return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_params, "Unknown storageTypes entry");
            }
        }
        if (!any_tok) {
            return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_params, "Empty storageTypes");
        }
    } else {
        // Default when storageTypes is omitted: clear local and session storage.
        clear_local = true;
        clear_session = true;
    }

    if (clear_local) {
        st.profile.storage.clear(.local, target_origin) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => {},
        };
    }
    if (clear_session) {
        st.profile.storage.clear(.session, target_origin) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => {},
        };
    }
    if (clear_cookies) {
        var idx: usize = 0;
        while (idx < st.profile.cookies.cookies.items.len) {
            const c = &st.profile.cookies.cookies.items[idx];
            if (cookieMatchesOrigin(c, target_origin, st.epoch_s)) {
                c.deinit(st.profile.cookies.allocator);
                _ = st.profile.cookies.cookies.orderedRemove(idx);
            } else {
                idx += 1;
            }
        }
        try st.bridge.refreshDocumentCookie();
    }
    if (clear_local or clear_session) {
        try st.bridge.refreshStorageLengths();
    }
    return json_rpc.formatResponse(allocator, req_id, "{}");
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
