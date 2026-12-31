const std = @import("std");
const dom_rt = @import("dom_runtime");
const render_mod = @import("render");
const js_mod = @import("js");
const json_rpc = @import("json_rpc.zig");
const a11y = @import("a11y.zig");
const input = @import("input.zig");
const OwnClipboard = @import("own_clipboard.zig").OwnClipboard;
const page_domain = @import("page_domain.zig");
const css_domain = @import("css_domain.zig");
const session_layout = @import("session_layout.zig");
const dom_domain = @import("dom_domain.zig");
const runtime_domain = @import("runtime_domain.zig");
const input_domain = @import("input_domain.zig");

const handlePageSetDocumentContent = page_domain.handlePageSetDocumentContent;
const handlePageNavigate = page_domain.handlePageNavigate;
const handlePageGetFrameTree = page_domain.handlePageGetFrameTree;
const handleSetViewport = page_domain.handleSetViewport;
const handlePageCaptureScreenshot = page_domain.handlePageCaptureScreenshot;
const handleCssGetComputedStyle = css_domain.handleCssGetComputedStyle;
const handleCssGetMatchedStyles = css_domain.handleCssGetMatchedStyles;
const ensureLayout = session_layout.ensureLayout;
const handleDomGetDocument = dom_domain.handleDomGetDocument;
const handleDomQuerySelector = dom_domain.handleDomQuerySelector;
const handleDomQuerySelectorAll = dom_domain.handleDomQuerySelectorAll;
const handleDomGetOuterHTML = dom_domain.handleDomGetOuterHTML;
const handleDomSetAttributeValue = dom_domain.handleDomSetAttributeValue;
const handleDomGetBoxModel = dom_domain.handleDomGetBoxModel;
const handleRuntimeEvaluate = runtime_domain.handleRuntimeEvaluate;
const handleInputMouse = input_domain.handleInputMouse;
const handleInputKey = input_domain.handleInputKey;
const handleInputInsertText = input_domain.handleInputInsertText;
const handleDomFocus = input_domain.handleDomFocus;

pub const DevToolsLimits = struct {
    dom: dom_rt.Limits = .{},
    js: js_mod.Limits = .{},
    max_listeners: usize = 1_024,
    max_events: usize = json_rpc.max_queued_events,
    max_message_bytes: usize = json_rpc.max_message_bytes,
    max_virtual_routes: usize = 64,
    max_stylesheets: usize = 64,
};

pub const VirtualRoute = struct {
    url: []u8,
    html: []u8,

    pub fn deinit(self: *VirtualRoute, allocator: std.mem.Allocator) void {
        allocator.free(self.url);
        allocator.free(self.html);
    }
};

pub const DevToolsSession = struct {
    allocator: std.mem.Allocator,
    limits: DevToolsLimits,
    doc: dom_rt.Dom,
    dispatcher: dom_rt.EventDispatcher,
    js: js_mod.Engine,
    events: json_rpc.EventQueue,
    routes: std.ArrayList(VirtualRoute) = .empty,

    current_url: []u8,
    frame_id: []const u8 = "main-frame",
    loader_seq: u64 = 1,

    viewport_width: u32 = 800,
    viewport_height: u32 = 600,
    device_scale_factor: f64 = 1.0,
    mobile: bool = false,

    page_enabled: bool = false,
    runtime_enabled: bool = false,
    console_enabled: bool = false,

    focused_node: ?dom_rt.NodeId = null,
    input_states: input.InputStates = .{},
    clipboard: OwnClipboard = .{},
    console_cursor: usize = 0,

    cached_page: ?render_mod.PageContext = null,
    cached_text_state: u64 = 0,
    cached_generation: u64 = 0,
    cached_vp_w: u32 = 0,
    cached_vp_h: u32 = 0,

    pub fn init(allocator: std.mem.Allocator, requested: DevToolsLimits) !DevToolsSession {
        var limits = requested;
        // Standalone sessions have no host policy that can authorize native leaves.
        limits.js.code_memory = null;

        var doc = try dom_rt.Dom.initEmpty(allocator, limits.dom);
        errdefer doc.deinit();

        var js_engine = try js_mod.Engine.init(allocator, limits.js);
        errdefer js_engine.deinit();

        const url = try allocator.dupe(u8, "about:blank");
        errdefer allocator.free(url);

        return .{
            .allocator = allocator,
            .limits = limits,
            .doc = doc,
            .dispatcher = dom_rt.EventDispatcher.init(allocator, limits.max_listeners),
            .js = js_engine,
            .events = json_rpc.EventQueue.init(allocator, limits.max_events),
            .current_url = url,
        };
    }

    pub fn deinit(self: *DevToolsSession) void {
        if (self.cached_page) |*p| p.deinit();
        self.cached_page = null;
        for (self.routes.items) |*r| r.deinit(self.allocator);
        self.routes.deinit(self.allocator);
        self.clipboard.deinit(self.allocator);
        self.events.deinit();
        self.js.deinit();
        self.dispatcher.deinit();
        self.doc.deinit();
        self.allocator.free(self.current_url);
    }

    pub fn addVirtualRoute(self: *DevToolsSession, url: []const u8, html: []const u8) !void {
        if (self.routes.items.len >= self.limits.max_virtual_routes) return error.OutOfMemory;
        var r = VirtualRoute{ .url = &.{}, .html = &.{} };
        errdefer r.deinit(self.allocator);
        r.url = try self.allocator.dupe(u8, url);
        r.html = try self.allocator.dupe(u8, html);
        try self.routes.append(self.allocator, r);
    }

    pub fn invalidateLayout(self: *DevToolsSession) void {
        if (self.cached_page) |*p| p.deinit();
        self.cached_page = null;
    }

    /// Processes a single JSON-RPC 2.0 request line and returns an owned JSON-RPC response string.
    /// Never panics on malformed input or invalid params; returns structured JSON-RPC errors.
    pub fn handleMessage(self: *DevToolsSession, raw_json: []const u8) ![]u8 {
        if (raw_json.len == 0 or raw_json.len > self.limits.max_message_bytes) {
            return json_rpc.formatError(self.allocator, null, json_rpc.ErrorCode.invalid_request, "Message empty or exceeds size limit");
        }

        var parsed = std.json.parseFromSlice(std.json.Value, self.allocator, raw_json, .{
            .allocate = .alloc_always,
        }) catch {
            return json_rpc.formatError(self.allocator, null, json_rpc.ErrorCode.parse_error, "Parse error");
        };
        defer parsed.deinit();

        const root_obj = switch (parsed.value) {
            .object => |o| o,
            else => return json_rpc.formatError(self.allocator, null, json_rpc.ErrorCode.invalid_request, "Request must be a JSON object"),
        };

        const req_id: ?i64 = if (root_obj.get("id")) |idv| switch (idv) {
            .integer => |i| i,
            else => null,
        } else null;

        const method_val = root_obj.get("method") orelse {
            return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.invalid_request, "Missing method");
        };
        const method = switch (method_val) {
            .string => |s| s,
            else => return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.invalid_request, "Method must be a string"),
        };

        const params: ?std.json.ObjectMap = if (root_obj.get("params")) |pv| switch (pv) {
            .object => |o| o,
            .null => null,
            else => return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.invalid_params, "Params must be an object"),
        } else null;

        return self.dispatchMethod(req_id, method, params);
    }

    fn dispatchMethod(
        self: *DevToolsSession,
        req_id: ?i64,
        method: []const u8,
        params: ?std.json.ObjectMap,
    ) ![]u8 {
        // Page domain
        if (std.mem.eql(u8, method, "Page.enable")) {
            self.page_enabled = true;
            return json_rpc.formatResponse(self.allocator, req_id, "{}");
        }
        if (std.mem.eql(u8, method, "Page.disable")) {
            self.page_enabled = false;
            return json_rpc.formatResponse(self.allocator, req_id, "{}");
        }
        if (std.mem.eql(u8, method, "Page.setDocumentContent")) {
            return handlePageSetDocumentContent(self, req_id, params);
        }
        if (std.mem.eql(u8, method, "Page.navigate")) {
            return handlePageNavigate(self, req_id, params);
        }
        if (std.mem.eql(u8, method, "Page.getFrameTree")) {
            return handlePageGetFrameTree(self, req_id);
        }
        if (std.mem.eql(u8, method, "Page.captureScreenshot")) {
            return handlePageCaptureScreenshot(self, req_id);
        }
        if (std.mem.eql(u8, method, "Page.setViewportSize") or std.mem.eql(u8, method, "Emulation.setDeviceMetricsOverride")) {
            return handleSetViewport(self, req_id, params);
        }

        // DOM domain
        if (std.mem.eql(u8, method, "DOM.getDocument")) {
            return handleDomGetDocument(self, req_id, params);
        }
        if (std.mem.eql(u8, method, "DOM.querySelector")) {
            return handleDomQuerySelector(self, req_id, params);
        }
        if (std.mem.eql(u8, method, "DOM.querySelectorAll")) {
            return handleDomQuerySelectorAll(self, req_id, params);
        }
        if (std.mem.eql(u8, method, "DOM.getOuterHTML")) {
            return handleDomGetOuterHTML(self, req_id, params);
        }
        if (std.mem.eql(u8, method, "DOM.setAttributeValue")) {
            return handleDomSetAttributeValue(self, req_id, params);
        }
        if (std.mem.eql(u8, method, "DOM.getBoxModel")) {
            return handleDomGetBoxModel(self, req_id, params);
        }
        if (std.mem.eql(u8, method, "DOM.focus")) {
            return handleDomFocus(self, req_id, params);
        }

        // CSS domain
        if (std.mem.eql(u8, method, "CSS.getComputedStyleForNode")) {
            return handleCssGetComputedStyle(self, req_id, params);
        }
        if (std.mem.eql(u8, method, "CSS.getMatchedStylesForNode")) {
            return handleCssGetMatchedStyles(self, req_id, params);
        }

        // Runtime & Console domains
        if (std.mem.eql(u8, method, "Runtime.enable")) {
            self.runtime_enabled = true;
            return json_rpc.formatResponse(self.allocator, req_id, "{}");
        }
        if (std.mem.eql(u8, method, "Console.enable")) {
            self.console_enabled = true;
            return json_rpc.formatResponse(self.allocator, req_id, "{}");
        }
        if (std.mem.eql(u8, method, "Runtime.evaluate")) {
            return handleRuntimeEvaluate(self, req_id, params);
        }

        // Input domain
        if (std.mem.eql(u8, method, "Input.dispatchMouseEvent")) {
            return handleInputMouse(self, req_id, params);
        }
        if (std.mem.eql(u8, method, "Input.dispatchKeyEvent")) {
            return handleInputKey(self, req_id, params);
        }
        if (std.mem.eql(u8, method, "Input.insertText")) {
            return handleInputInsertText(self, req_id, params);
        }

        // Accessibility domain
        if (std.mem.eql(u8, method, "Accessibility.getFullAXTree")) {
            return self.handleAccessibilityGetFullAXTree(req_id);
        }

        return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.method_not_found, "Method not found");
    }

    fn handleAccessibilityGetFullAXTree(self: *DevToolsSession, req_id: ?i64) ![]u8 {
        const page: ?*const render_mod.PageContext = ensureLayout(self) catch |err| if (err == error.OutOfMemory) return err else null;
        const ax_json = try a11y.buildFullAXTreeJson(self.allocator, &self.doc, page, self.focused_node, 0);
        defer self.allocator.free(ax_json);
        return json_rpc.formatResponse(self.allocator, req_id, ax_json);
    }
};
