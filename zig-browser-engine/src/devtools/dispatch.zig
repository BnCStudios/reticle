const std = @import("std");
const devtools_mod = @import("devtools");
const agent_mod = @import("../agent.zig");
const dom_mod = @import("dom.zig");
const input_agent_mod = @import("input_agent.zig");
const page_mod = @import("page.zig");
const runtime_mod = @import("runtime.zig");
const security_mod = @import("security.zig");
const storage_mod = @import("storage.zig");

const json_rpc = devtools_mod.json_rpc;
const a11y = devtools_mod.a11y;
const input = devtools_mod.input;
const handleAgentAct = input_agent_mod.handleAgentAct;
const handleDomFocus = dom_mod.handleDomFocus;
const handleDomGetBoxModel = dom_mod.handleDomGetBoxModel;
const handleDomGetDocument = dom_mod.handleDomGetDocument;
const handleDomGetOuterHTML = dom_mod.handleDomGetOuterHTML;
const handleDomQuerySelector = dom_mod.handleDomQuerySelector;
const handleDomQuerySelectorAll = dom_mod.handleDomQuerySelectorAll;
const handleDomResolveNode = dom_mod.handleDomResolveNode;
const handleDomSetAttributeValue = dom_mod.handleDomSetAttributeValue;
const handleNetworkGetCookies = storage_mod.handleNetworkGetCookies;
const handlePageCaptureScreenshot = page_mod.handlePageCaptureScreenshot;
const handlePageGetFrameTree = page_mod.handlePageGetFrameTree;
const handlePageNavigate = page_mod.handlePageNavigate;
const handleRuntimeCallFunctionOn = runtime_mod.handleRuntimeCallFunctionOn;
const handleRuntimeEvaluate = runtime_mod.handleRuntimeEvaluate;
const handleSecurityGetViolations = security_mod.handleSecurityGetViolations;
const handleStorageClearDataForOrigin = storage_mod.handleStorageClearDataForOrigin;
const handleStorageGetCookies = storage_mod.handleStorageGetCookies;
const handleStorageUsage = storage_mod.handleStorageUsage;
const inputResponse = input_agent_mod.inputResponse;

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
