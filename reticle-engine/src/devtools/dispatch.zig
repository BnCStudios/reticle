//! The methods of the DevTools protocol that a page answers. Those of the browser and its targets
//! belong to the server around it.

const std = @import("std");
const devtools_mod = @import("devtools");
const agent_mod = @import("../agent.zig");
const BrowserEngine = @import("../engine.zig").BrowserEngine;
const accessibility = @import("accessibility.zig");
const bindings = @import("bindings.zig");
const bodies = @import("bodies.zig");
const body_streams = @import("body_streams.zig");
const contexts = @import("contexts.zig");
const cookies = @import("cookies.zig");
const dom = @import("dom.zig");
const emulation = @import("emulation.zig");
const input_agent = @import("input_agent.zig");
const intercept = @import("intercept.zig");
const known_nodes = @import("known_nodes.zig");
const lifecycle = @import("lifecycle.zig");
const navigation = @import("navigation.zig");
const new_document = @import("new_document.zig");
const nodes = @import("nodes.zig");
const network_conditions = @import("network_conditions.zig");
const overrides = @import("overrides.zig");
const page = @import("page.zig");
const properties = @import("properties.zig");
const Request = @import("request.zig").Request;
const runtime = @import("runtime.zig");
const screenshot = @import("screenshot.zig");
const search = @import("search.zig");
const security = @import("security.zig");
const storage = @import("storage.zig");
const trace = @import("trace.zig");

const json_rpc = devtools_mod.json_rpc;
const a11y = devtools_mod.a11y;
const input = devtools_mod.input;

const Method = *const fn (Request) anyerror![]u8;

pub const methods: std.StaticStringMap(Method) = .initComptime(.{
    .{ "Page.enable", flag("page_enabled", true) },
    .{ "Page.disable", flag("page_enabled", false) },
    .{ "Page.getFrameTree", page.getFrameTree },
    .{ "Page.navigate", navigation.navigate },
    .{ "Page.captureScreenshot", screenshot.capture },
    .{ "Page.getLayoutMetrics", screenshot.getLayoutMetrics },
    .{ "Page.setDocumentContent", page.setDocumentContent },
    .{ "Page.createIsolatedWorld", contexts.createWorld },
    .{ "Page.setLifecycleEventsEnabled", lifecycle.setEnabled },
    .{ "Page.addScriptToEvaluateOnNewDocument", new_document.add },
    .{ "Page.removeScriptToEvaluateOnNewDocument", new_document.remove },
    // The fonts of the host stay.
    .{ "Page.setFontFamilies", Request.done },

    .{ "DOM.getDocument", plain(dom.handleDomGetDocument) },
    .{ "DOM.querySelector", plain(dom.handleDomQuerySelector) },
    .{ "DOM.querySelectorAll", plain(dom.handleDomQuerySelectorAll) },
    .{ "DOM.getOuterHTML", plain(dom.handleDomGetOuterHTML) },
    .{ "DOM.setAttributeValue", plain(dom.handleDomSetAttributeValue) },
    .{ "DOM.describeNode", nodes.describe },
    .{ "DOM.resolveNode", nodes.resolve },
    .{ "DOM.getFrameOwner", nodes.getFrameOwner },
    .{ "DOM.requestChildNodes", known_nodes.requestChildren },
    .{ "DOM.requestNode", known_nodes.requestNode },
    .{ "DOM.pushNodesByBackendIdsToFrontend", known_nodes.pushNodes },
    .{ "DOM.getBoxModel", nodes.getBoxModel },
    .{ "DOM.getContentQuads", nodes.getContentQuads },
    .{ "DOM.scrollIntoViewIfNeeded", nodes.scrollIntoView },
    .{ "DOM.focus", nodes.focus },
    .{ "DOM.setFileInputFiles", nodes.setFiles },
    .{ "DOM.performSearch", search.perform },
    .{ "DOM.getSearchResults", search.getResults },
    .{ "DOM.discardSearchResults", search.discard },

    .{ "Emulation.setDeviceMetricsOverride", emulation.setDeviceMetrics },
    .{ "Emulation.clearDeviceMetricsOverride", emulation.clearDeviceMetrics },
    .{ "Emulation.setEmulatedMedia", emulation.setMedia },
    .{ "Emulation.setTouchEmulationEnabled", emulation.setTouch },
    .{ "Emulation.setDefaultBackgroundColorOverride", emulation.setBackground },
    .{ "Emulation.setScriptExecutionDisabled", overrides.setScripts },
    .{ "Page.setBypassCSP", overrides.setBypassCsp },
    // A page always believes that it has the focus.
    .{ "Emulation.setFocusEmulationEnabled", Request.done },

    .{ "Input.dispatchMouseEvent", dispatchMouseEvent },
    .{ "Input.dispatchKeyEvent", dispatchKeyEvent },
    .{ "Input.insertText", insertText },

    .{ "Agent.observe", observe },
    .{ "Agent.act", plain(input_agent.handleAgentAct) },

    .{ "Runtime.enable", contexts.enable },
    .{ "Runtime.disable", contexts.disable },
    .{ "Runtime.addBinding", bindings.add },
    .{ "Runtime.removeBinding", bindings.remove },
    .{ "Runtime.evaluate", runtime.evaluate },
    .{ "Runtime.callFunctionOn", runtime.callFunctionOn },
    .{ "Runtime.getProperties", properties.getProperties },
    .{ "Runtime.releaseObject", releaseObject },
    // No page waits: the server lets it start.
    .{ "Runtime.runIfWaitingForDebugger", Request.done },

    .{ "Accessibility.getFullAXTree", getFullAXTree },
    .{ "Accessibility.queryAXTree", accessibility.query },
    .{ "Accessibility.enable", Request.done },
    .{ "Accessibility.disable", Request.done },

    .{ "Network.enable", flag("network_enabled", true) },
    .{ "Network.disable", flag("network_enabled", false) },
    .{ "Network.setExtraHTTPHeaders", overrides.setHeaders },
    .{ "Network.emulateNetworkConditions", network_conditions.set },
    .{ "Network.overrideNetworkState", network_conditions.setState },
    .{ "Network.emulateNetworkConditionsByRule", network_conditions.setRules },
    // There are none.
    .{ "Network.setBypassServiceWorker", Request.done },
    .{ "Network.setUserAgentOverride", overrides.setUserAgent },
    .{ "Emulation.setUserAgentOverride", overrides.setUserAgent },
    .{ "Network.getResponseBody", bodies.get },
    .{ "Network.getCookies", plain(storage.handleNetworkGetCookies) },
    .{ "Network.setCookie", cookies.set },
    .{ "Network.setCookies", cookies.setAll },
    .{ "Network.deleteCookies", cookies.delete },
    .{ "Network.clearBrowserCookies", cookies.clear },

    .{ "Fetch.enable", intercept.enable },
    .{ "Fetch.disable", intercept.disable },
    .{ "Fetch.continueRequest", intercept.continueRequest },
    .{ "Fetch.fulfillRequest", intercept.fulfill },
    .{ "Fetch.failRequest", intercept.fail },
    .{ "Fetch.continueResponse", intercept.continueResponse },
    .{ "Fetch.continueWithAuth", intercept.continueWithAuth },
    .{ "Fetch.getResponseBody", intercept.getResponseBody },
    .{ "Fetch.takeResponseBodyAsStream", body_streams.take },
    .{ "IO.read", body_streams.read },
    .{ "IO.close", body_streams.close },

    .{ "Storage.getCookies", plain(storage.handleStorageGetCookies) },
    .{ "Storage.getUsageAndQuota", plain(storage.handleStorageUsage) },
    .{ "Storage.clearDataForOrigin", plain(storage.handleStorageClearDataForOrigin) },

    .{ "Security.enable", flag("security_enabled", true) },
    .{ "Security.getViolations", plain(security.handleSecurityGetViolations) },

    .{ "Tracing.start", trace.start },
    .{ "Tracing.end", trace.end },
    .{ "Tracing.getTrace", trace.get },

    // The engine has no events of these yet.
    .{ "CSS.enable", Request.done },
    .{ "CSS.disable", Request.done },
    .{ "Log.enable", Request.done },
    .{ "Log.disable", Request.done },
    .{ "Audits.enable", Request.done },
    .{ "Inspector.enable", Request.done },
    .{ "Performance.enable", Request.done },
});

/// Answers a message, whatever is in it. The caller frees the answer, which is empty when it comes
/// later as an event.
pub fn dispatchCdp(engine: *BrowserEngine, allocator: std.mem.Allocator, raw_json: []const u8) ![]u8 {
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

    const root = switch (parsed.value) {
        .object => |o| o,
        else => return json_rpc.formatError(allocator, null, json_rpc.ErrorCode.invalid_request, "Request must be a JSON object"),
    };
    const id: ?i64 = if (root.get("id")) |value| switch (value) {
        .integer => |i| i,
        else => null,
    } else null;
    const method = switch (root.get("method") orelse return json_rpc.formatError(allocator, id, json_rpc.ErrorCode.invalid_request, "Missing method")) {
        .string => |s| s,
        else => return json_rpc.formatError(allocator, id, json_rpc.ErrorCode.invalid_request, "Method must be a string"),
    };
    const params: ?std.json.ObjectMap = if (root.get("params")) |value| switch (value) {
        .object => |o| o,
        .null => null,
        else => return json_rpc.formatError(allocator, id, json_rpc.ErrorCode.invalid_params, "Params must be an object"),
    } else null;

    if (!std.mem.eql(u8, method, "Tracing.getTrace")) {
        try st.devtools.trace.record(st.epoch_s, st.timers.now_ms, .devtools, method, st.current_url);
    }
    const run = methods.get(method) orelse {
        const text = try allocator.print("'{s}' wasn't found", .{method});
        defer allocator.free(text);
        return json_rpc.formatError(allocator, id, json_rpc.ErrorCode.method_not_found, text);
    };
    return run(.{ .engine = engine, .allocator = allocator, .id = id, .params = params });
}

fn flag(comptime name: []const u8, comptime value: bool) Method {
    return struct {
        fn run(it: Request) ![]u8 {
            @field(it.engine.state.devtools, name) = value;
            return it.done();
        }
    }.run;
}

/// A method that takes the parts of the request, `params` only if it needs them.
fn plain(comptime handler: anytype) Method {
    return struct {
        fn run(it: Request) ![]u8 {
            return if (@typeInfo(@TypeOf(handler)).@"fn".param_types.len == 4)
                handler(it.engine, it.allocator, it.id, it.params)
            else
                handler(it.engine, it.allocator, it.id);
        }
    }.run;
}

fn dispatchMouseEvent(it: Request) ![]u8 {
    return switch (input.parseMouse(it.params)) {
        .invalid => |message| it.invalid(message),
        .ok => |event| input_agent.inputResponse(it.allocator, it.id, it.engine.dispatchMouseInput(event, .human)),
    };
}

fn dispatchKeyEvent(it: Request) ![]u8 {
    return switch (input.parseKey(it.params)) {
        .invalid => |message| it.invalid(message),
        .ok => |event| input_agent.inputResponse(it.allocator, it.id, it.engine.dispatchKeyInput(event, .human)),
    };
}

fn insertText(it: Request) ![]u8 {
    const text = it.string("text") orelse return it.invalid("Missing text");
    return input_agent.inputResponse(it.allocator, it.id, it.engine.insertText(text));
}

fn observe(it: Request) ![]u8 {
    const observed = try agent_mod.observeJson(it.engine, it.allocator, it.engine.state.devtools.first_node);
    defer it.allocator.free(observed);
    return json_rpc.formatResponse(it.allocator, it.id, observed);
}

fn releaseObject(it: Request) ![]u8 {
    if (it.string("objectId")) |id| it.engine.state.devtools.releaseRemoteObject(id);
    return it.done();
}

fn getFullAXTree(it: Request) ![]u8 {
    const laid_out = try it.engine.ensureLayout();
    const doc = &it.engine.state.dom;
    const tree = try a11y.buildFullAXTreeJson(it.allocator, doc, laid_out, doc.activeElement(), it.engine.state.devtools.first_node);
    defer it.allocator.free(tree);
    return json_rpc.formatResponse(it.allocator, it.id, tree);
}
