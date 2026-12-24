const std = @import("std");
const html_v2 = @import("html_v2");
const css_v2 = @import("css_v2");
const layout_v2 = @import("layout_v2");
const dom_rt = @import("dom_runtime_v2");
const render_v2 = @import("render_v2");
const js_v2 = @import("js_v2");
const json_rpc = @import("json_rpc.zig");
const a11y = @import("a11y.zig");
const input = @import("input.zig");

pub const DevToolsLimits = struct {
    dom: dom_rt.Limits = .{},
    js: js_v2.Limits = .{},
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

const ua_css =
    \\html, body, div, header, nav, main, section, article, aside, footer, ul, ol, li, p, h1, h2, h3, h4, h5, h6, form, figure, blockquote, pre { display: block; }
    \\head, style, script, meta, link, title, noscript, template { display: none; }
    \\body { margin: 0; color: #111111; font-size: 16px; }
    \\h1 { font-size: 32px; margin-top: 12px; margin-bottom: 12px; }
    \\h2 { font-size: 24px; margin-top: 10px; margin-bottom: 10px; }
    \\h3 { font-size: 18px; margin-top: 8px; margin-bottom: 8px; }
    \\p { margin-top: 8px; margin-bottom: 8px; }
    \\span, a, strong, b, em, i, code, small, label { display: inline; }
    \\a { color: #1a56db; }
    \\img, svg { display: inline-block; }
    \\input, button, select, textarea { display: inline-block; box-sizing: border-box; font-size: 14px; }
;

pub const DevToolsSession = struct {
    allocator: std.mem.Allocator,
    limits: DevToolsLimits,
    doc: dom_rt.Dom,
    dispatcher: dom_rt.EventDispatcher,
    js: js_v2.Engine,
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
    console_cursor: usize = 0,

    cached_page: ?render_v2.PageContext = null,
    cached_generation: u64 = 0,
    cached_vp_w: u32 = 0,
    cached_vp_h: u32 = 0,

    pub fn init(allocator: std.mem.Allocator, limits: DevToolsLimits) !DevToolsSession {
        var doc = try dom_rt.Dom.initEmpty(allocator, limits.dom);
        errdefer doc.deinit();

        var js_engine = try js_v2.Engine.init(allocator, limits.js);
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
            return self.handlePageSetDocumentContent(req_id, params);
        }
        if (std.mem.eql(u8, method, "Page.navigate")) {
            return self.handlePageNavigate(req_id, params);
        }
        if (std.mem.eql(u8, method, "Page.getFrameTree")) {
            return self.handlePageGetFrameTree(req_id);
        }
        if (std.mem.eql(u8, method, "Page.captureScreenshot")) {
            return self.handlePageCaptureScreenshot(req_id);
        }
        if (std.mem.eql(u8, method, "Page.setViewportSize") or std.mem.eql(u8, method, "Emulation.setDeviceMetricsOverride")) {
            return self.handleSetViewport(req_id, params);
        }

        // DOM domain
        if (std.mem.eql(u8, method, "DOM.getDocument")) {
            return self.handleDomGetDocument(req_id, params);
        }
        if (std.mem.eql(u8, method, "DOM.querySelector")) {
            return self.handleDomQuerySelector(req_id, params);
        }
        if (std.mem.eql(u8, method, "DOM.querySelectorAll")) {
            return self.handleDomQuerySelectorAll(req_id, params);
        }
        if (std.mem.eql(u8, method, "DOM.getOuterHTML")) {
            return self.handleDomGetOuterHTML(req_id, params);
        }
        if (std.mem.eql(u8, method, "DOM.setAttributeValue")) {
            return self.handleDomSetAttributeValue(req_id, params);
        }
        if (std.mem.eql(u8, method, "DOM.getBoxModel")) {
            return self.handleDomGetBoxModel(req_id, params);
        }
        if (std.mem.eql(u8, method, "DOM.focus")) {
            return self.handleDomFocus(req_id, params);
        }

        // CSS domain
        if (std.mem.eql(u8, method, "CSS.getComputedStyleForNode")) {
            return self.handleCssGetComputedStyle(req_id, params);
        }
        if (std.mem.eql(u8, method, "CSS.getMatchedStylesForNode")) {
            return self.handleCssGetMatchedStyles(req_id, params);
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
            return self.handleRuntimeEvaluate(req_id, params);
        }

        // Input domain
        if (std.mem.eql(u8, method, "Input.dispatchMouseEvent")) {
            return self.handleInputMouse(req_id, params);
        }
        if (std.mem.eql(u8, method, "Input.dispatchKeyEvent")) {
            return self.handleInputKey(req_id, params);
        }
        if (std.mem.eql(u8, method, "Input.insertText")) {
            return self.handleInputInsertText(req_id, params);
        }

        // Accessibility domain
        if (std.mem.eql(u8, method, "Accessibility.getFullAXTree")) {
            return self.handleAccessibilityGetFullAXTree(req_id);
        }

        return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.method_not_found, "Method not found");
    }

    fn loadDocumentHtml(self: *DevToolsSession, html: []const u8, new_url: ?[]const u8) !void {
        {
            var new_doc = try dom_rt.Dom.loadHtml(self.allocator, html, self.limits.dom);
            errdefer new_doc.deinit();

            const url_dup: ?[]u8 = if (new_url) |u| try self.allocator.dupe(u8, u) else null;
            errdefer if (url_dup) |u| self.allocator.free(u);

            self.doc.deinit();
            self.doc = new_doc;
            if (url_dup) |u| {
                self.allocator.free(self.current_url);
                self.current_url = u;
            }
        }
        self.dispatcher.clear();
        self.focused_node = null;
        self.input_states.reset();
        self.invalidateLayout();
        self.loader_seq += 1;

        try self.events.push("DOM.documentUpdated", "{}");
        if (self.page_enabled) {
            var w = json_rpc.JsonWriter.init(self.allocator);
            defer w.deinit();
            try w.raw("{\"timestamp\":");
            try w.int(self.loader_seq);
            try w.byte('}');
            try self.events.push("Page.loadEventFired", w.buf.items);
        }
    }

    fn handlePageSetDocumentContent(self: *DevToolsSession, req_id: ?i64, params: ?std.json.ObjectMap) ![]u8 {
        const html = json_rpc.getStringParam(params, "html") orelse {
            return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.invalid_params, "Missing html parameter");
        };
        if (json_rpc.getStringParam(params, "frameId")) |fid| {
            if (!std.mem.eql(u8, fid, self.frame_id)) {
                return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.invalid_params, "Unknown frameId");
            }
        }
        self.loadDocumentHtml(html, null) catch |err| {
            if (err == error.OutOfMemory) return error.OutOfMemory;
            return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.server_error, "Failed to parse HTML document");
        };
        return json_rpc.formatResponse(self.allocator, req_id, "{}");
    }

    fn handlePageNavigate(self: *DevToolsSession, req_id: ?i64, params: ?std.json.ObjectMap) ![]u8 {
        const url = json_rpc.getStringParam(params, "url") orelse {
            return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.invalid_params, "Missing url parameter");
        };

        var html_owned: ?[]u8 = null;
        defer if (html_owned) |h| self.allocator.free(h);
        var html_slice: []const u8 = "";

        if (std.mem.eql(u8, url, "about:blank")) {
            html_slice = "<!doctype html><html><head></head><body></body></html>";
        } else if (std.mem.startsWith(u8, url, "data:text/html,")) {
            html_owned = try percentDecodeAlloc(self.allocator, url["data:text/html,".len..]);
            html_slice = html_owned.?;
        } else if (std.mem.startsWith(u8, url, "data:text/html;charset=utf-8,")) {
            html_owned = try percentDecodeAlloc(self.allocator, url["data:text/html;charset=utf-8,".len..]);
            html_slice = html_owned.?;
        } else if (std.mem.startsWith(u8, url, "data:text/html;base64,")) {
            const b64 = url["data:text/html;base64,".len..];
            const dec_len = std.base64.standard.Decoder.calcSizeForSlice(b64) catch {
                return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.invalid_params, "Invalid base64 data URL");
            };
            const buf = try self.allocator.alloc(u8, dec_len);
            errdefer self.allocator.free(buf);
            std.base64.standard.Decoder.decode(buf, b64) catch {
                self.allocator.free(buf);
                return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.invalid_params, "Invalid base64 data URL");
            };
            html_owned = buf;
            html_slice = buf;
        } else {
            var found = false;
            for (self.routes.items) |r| {
                if (std.mem.eql(u8, r.url, url)) {
                    html_slice = r.html;
                    found = true;
                    break;
                }
            }
            if (!found) {
                return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.server_error, "URL not registered in virtual routes");
            }
        }

        try self.loadDocumentHtml(html_slice, url);

        var w = json_rpc.JsonWriter.init(self.allocator);
        defer w.deinit();
        try w.raw("{\"frameId\":");
        try w.string(self.frame_id);
        try w.raw(",\"loaderId\":\"loader-");
        try w.int(self.loader_seq);
        try w.raw("\"}");
        return json_rpc.formatResponse(self.allocator, req_id, w.buf.items);
    }

    fn handlePageGetFrameTree(self: *DevToolsSession, req_id: ?i64) ![]u8 {
        var w = json_rpc.JsonWriter.init(self.allocator);
        defer w.deinit();
        try w.raw("{\"frameTree\":{\"frame\":{\"id\":");
        try w.string(self.frame_id);
        try w.raw(",\"loaderId\":\"loader-");
        try w.int(self.loader_seq);
        try w.raw("\",\"url\":");
        try w.string(self.current_url);
        try w.raw(",\"securityOrigin\":");
        try w.string(extractOrigin(self.current_url));
        try w.raw(",\"mimeType\":\"text/html\"}}}");
        return json_rpc.formatResponse(self.allocator, req_id, w.buf.items);
    }

    fn handleSetViewport(self: *DevToolsSession, req_id: ?i64, params: ?std.json.ObjectMap) ![]u8 {
        const w_i = json_rpc.getIntParam(params, "width") orelse {
            return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.invalid_params, "Missing width");
        };
        const h_i = json_rpc.getIntParam(params, "height") orelse {
            return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.invalid_params, "Missing height");
        };
        if (w_i <= 0 or h_i <= 0 or w_i > render_v2.pipeline.max_viewport_dim or h_i > render_v2.pipeline.max_viewport_dim) {
            return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.invalid_params, "Viewport dimensions out of bounds");
        }
        self.viewport_width = @intCast(w_i);
        self.viewport_height = @intCast(h_i);
        if (json_rpc.getFloatParam(params, "deviceScaleFactor")) |dsf| {
            if (dsf > 0 and dsf <= 8.0) self.device_scale_factor = dsf;
        }
        if (json_rpc.getBoolParam(params, "mobile")) |m| {
            self.mobile = m;
        }
        self.invalidateLayout();
        return json_rpc.formatResponse(self.allocator, req_id, "{}");
    }

    fn ensureLayout(self: *DevToolsSession) !*const render_v2.PageContext {
        if (self.cached_page != null and
            self.cached_generation == self.doc.generation and
            self.cached_vp_w == self.viewport_width and
            self.cached_vp_h == self.viewport_height)
        {
            return &self.cached_page.?;
        }

        const html = try self.serializeDocumentHtml();
        defer self.allocator.free(html);

        var page = try render_v2.buildPage(self.allocator, html, .{
            .viewport_width = self.viewport_width,
            .viewport_height = self.viewport_height,
        });
        errdefer page.deinit();

        if (self.cached_page) |*old| old.deinit();
        self.cached_page = page;
        self.cached_generation = self.doc.generation;
        self.cached_vp_w = self.viewport_width;
        self.cached_vp_h = self.viewport_height;
        return &self.cached_page.?;
    }

    fn serializeDocumentHtml(self: *const DevToolsSession) ![]u8 {
        if (self.doc.root == dom_rt.none) return self.allocator.dupe(u8, "");
        return self.doc.getInnerHTML(self.allocator, self.doc.root);
    }

    fn handlePageCaptureScreenshot(self: *DevToolsSession, req_id: ?i64) ![]u8 {
        const html = try self.serializeDocumentHtml();
        defer self.allocator.free(html);

        var rendered = try render_v2.renderPage(self.allocator, html, .{
            .viewport_width = self.viewport_width,
            .viewport_height = self.viewport_height,
        });
        defer rendered.deinit();

        const png_bytes = try rendered.toPng(self.allocator);
        defer self.allocator.free(png_bytes);

        const b64_len = std.base64.standard.Encoder.calcSize(png_bytes.len);
        const b64 = try self.allocator.alloc(u8, b64_len);
        defer self.allocator.free(b64);
        _ = std.base64.standard.Encoder.encode(b64, png_bytes);

        var w = json_rpc.JsonWriter.init(self.allocator);
        defer w.deinit();
        try w.raw("{\"data\":");
        try w.string(b64);
        try w.byte('}');
        return json_rpc.formatResponse(self.allocator, req_id, w.buf.items);
    }

    fn handleDomGetDocument(self: *DevToolsSession, req_id: ?i64, params: ?std.json.ObjectMap) ![]u8 {
        const depth_param = json_rpc.getIntParam(params, "depth") orelse -1;
        const max_depth: usize = if (depth_param < 0) self.doc.limits.max_depth else @intCast(@min(depth_param, @as(i64, @intCast(self.doc.limits.max_depth))));

        var w = json_rpc.JsonWriter.init(self.allocator);
        defer w.deinit();
        try w.raw("{\"root\":");
        if (self.doc.root != dom_rt.none) {
            try self.writeDomNodeJson(&w, self.doc.root, 0, max_depth);
        } else {
            try w.raw("null");
        }
        try w.byte('}');
        return json_rpc.formatResponse(self.allocator, req_id, w.buf.items);
    }

    fn writeDomNodeJson(self: *const DevToolsSession, w: *json_rpc.JsonWriter, id: dom_rt.NodeId, depth: usize, max_depth: usize) !void {
        const n = self.doc.get(id) orelse {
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
        while (ch != dom_rt.none) : (ch = self.doc.nodes.items[ch].next_sibling) {
            child_count += 1;
        }
        try w.raw(",\"childNodeCount\":");
        try w.int(child_count);

        if (depth < max_depth and child_count > 0) {
            try w.raw(",\"children\":[");
            var first = true;
            ch = n.first_child;
            while (ch != dom_rt.none) : (ch = self.doc.nodes.items[ch].next_sibling) {
                if (!first) try w.byte(',');
                first = false;
                try self.writeDomNodeJson(w, ch, depth + 1, max_depth);
            }
            try w.byte(']');
        }
        try w.byte('}');
    }

    fn resolveSubtreeNodeId(self: *const DevToolsSession, params: ?std.json.ObjectMap) ?dom_rt.NodeId {
        const nid_i = json_rpc.getIntParam(params, "nodeId") orelse return self.doc.root;
        if (nid_i < 0) return null;
        const nid: dom_rt.NodeId = @intCast(nid_i);
        if (self.doc.get(nid) == null) return null;
        return nid;
    }

    fn handleDomQuerySelector(self: *DevToolsSession, req_id: ?i64, params: ?std.json.ObjectMap) ![]u8 {
        const scope = self.resolveSubtreeNodeId(params) orelse {
            return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.invalid_params, "Invalid nodeId");
        };
        const sel = json_rpc.getStringParam(params, "selector") orelse {
            return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.invalid_params, "Missing selector");
        };

        const all = self.doc.querySelectorAll(self.allocator, sel) catch |err| {
            if (err == error.OutOfMemory) return error.OutOfMemory;
            return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.invalid_params, "Invalid CSS selector");
        };
        defer self.allocator.free(all);

        var found: dom_rt.NodeId = 0;
        for (all) |cand| {
            if (scope == self.doc.root or (cand != scope and self.doc.isAncestor(scope, cand))) {
                found = cand;
                break;
            }
        }

        var w = json_rpc.JsonWriter.init(self.allocator);
        defer w.deinit();
        try w.raw("{\"nodeId\":");
        try w.int(found);
        try w.byte('}');
        return json_rpc.formatResponse(self.allocator, req_id, w.buf.items);
    }

    fn handleDomQuerySelectorAll(self: *DevToolsSession, req_id: ?i64, params: ?std.json.ObjectMap) ![]u8 {
        const scope = self.resolveSubtreeNodeId(params) orelse {
            return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.invalid_params, "Invalid nodeId");
        };
        const sel = json_rpc.getStringParam(params, "selector") orelse {
            return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.invalid_params, "Missing selector");
        };

        const all = self.doc.querySelectorAll(self.allocator, sel) catch |err| {
            if (err == error.OutOfMemory) return error.OutOfMemory;
            return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.invalid_params, "Invalid CSS selector");
        };
        defer self.allocator.free(all);

        var w = json_rpc.JsonWriter.init(self.allocator);
        defer w.deinit();
        try w.raw("{\"nodeIds\":[");
        var first = true;
        for (all) |cand| {
            if (scope == self.doc.root or (cand != scope and self.doc.isAncestor(scope, cand))) {
                if (!first) try w.byte(',');
                first = false;
                try w.int(cand);
            }
        }
        try w.raw("]}");
        return json_rpc.formatResponse(self.allocator, req_id, w.buf.items);
    }

    fn handleDomGetOuterHTML(self: *DevToolsSession, req_id: ?i64, params: ?std.json.ObjectMap) ![]u8 {
        const nid = self.resolveSubtreeNodeId(params) orelse {
            return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.invalid_params, "Invalid nodeId");
        };
        const n = self.doc.get(nid).?;

        var html_out: std.ArrayList(u8) = .empty;
        defer html_out.deinit(self.allocator);

        if (n.kind == .document) {
            const inner = try self.doc.getInnerHTML(self.allocator, nid);
            defer self.allocator.free(inner);
            try html_out.appendSlice(self.allocator, inner);
        } else if (n.kind == .text) {
            try html_out.appendSlice(self.allocator, n.text);
        } else if (n.kind == .element) {
            try html_out.append(self.allocator, '<');
            try html_out.appendSlice(self.allocator, n.tag);
            for (n.attrs.items) |a| {
                try html_out.append(self.allocator, ' ');
                try html_out.appendSlice(self.allocator, a.name);
                try html_out.appendSlice(self.allocator, "=\"");
                try html_out.appendSlice(self.allocator, a.value);
                try html_out.append(self.allocator, '"');
            }
            try html_out.append(self.allocator, '>');
            if (!html_v2.tree.isVoidElement(n.tag)) {
                const inner = try self.doc.getInnerHTML(self.allocator, nid);
                defer self.allocator.free(inner);
                try html_out.appendSlice(self.allocator, inner);
                try html_out.appendSlice(self.allocator, "</");
                try html_out.appendSlice(self.allocator, n.tag);
                try html_out.append(self.allocator, '>');
            }
        }

        var w = json_rpc.JsonWriter.init(self.allocator);
        defer w.deinit();
        try w.raw("{\"outerHTML\":");
        try w.string(html_out.items);
        try w.byte('}');
        return json_rpc.formatResponse(self.allocator, req_id, w.buf.items);
    }

    fn handleDomSetAttributeValue(self: *DevToolsSession, req_id: ?i64, params: ?std.json.ObjectMap) ![]u8 {
        const nid_i = json_rpc.getIntParam(params, "nodeId") orelse {
            return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.invalid_params, "Missing nodeId");
        };
        const name = json_rpc.getStringParam(params, "name") orelse {
            return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.invalid_params, "Missing name");
        };
        const value = json_rpc.getStringParam(params, "value") orelse {
            return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.invalid_params, "Missing value");
        };
        if (nid_i < 0) {
            return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.invalid_params, "Invalid nodeId");
        }
        const nid: dom_rt.NodeId = @intCast(nid_i);
        self.doc.setAttribute(nid, name, value) catch |err| {
            if (err == error.OutOfMemory) return error.OutOfMemory;
            return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.invalid_params, "Failed to set attribute");
        };
        self.invalidateLayout();
        try self.events.push("DOM.documentUpdated", "{}");
        return json_rpc.formatResponse(self.allocator, req_id, "{}");
    }

    fn findLayoutNodeForDom(self: *const DevToolsSession, page: *const render_v2.PageContext, dom_id: dom_rt.NodeId) ?layout_v2.NodeId {
        if (self.doc.getAttribute(dom_id, "id")) |elem_id| {
            if (elem_id.len > 0) {
                if (page.findLayoutNodeById(elem_id)) |li| return li;
            }
        }
        const target_ord = a11y.elementOrderIndex(&self.doc, dom_id) orelse return null;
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

    fn handleDomGetBoxModel(self: *DevToolsSession, req_id: ?i64, params: ?std.json.ObjectMap) ![]u8 {
        const nid_i = json_rpc.getIntParam(params, "nodeId") orelse {
            return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.invalid_params, "Missing nodeId");
        };
        if (nid_i < 0) {
            return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.invalid_params, "Invalid nodeId");
        }
        const nid: dom_rt.NodeId = @intCast(nid_i);
        if (self.doc.get(nid) == null) {
            return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.invalid_params, "Unknown nodeId");
        }

        const page = try self.ensureLayout();
        const li = self.findLayoutNodeForDom(page, nid) orelse {
            return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.server_error, "Could not compute box model");
        };
        const ln = page.tree.getNode(li) orelse {
            return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.server_error, "Could not compute box model");
        };

        var w = json_rpc.JsonWriter.init(self.allocator);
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
        return json_rpc.formatResponse(self.allocator, req_id, w.buf.items);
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

    const CssContext = struct {
        arena: std.heap.ArenaAllocator,
        sheets: std.ArrayList(css_v2.StyleSheet),
        origins: std.ArrayList(css_v2.Origin),
        elems: []css_v2.Element,
        node_to_elem: []?usize,

        fn deinit(self: *CssContext) void {
            for (self.sheets.items) |*s| s.deinit();
            self.arena.deinit();
        }
    };

    fn buildCssContext(self: *const DevToolsSession) !CssContext {
        var arena = std.heap.ArenaAllocator.init(self.allocator);
        errdefer arena.deinit();
        const aa = arena.allocator();

        var sheets: std.ArrayList(css_v2.StyleSheet) = .empty;
        errdefer for (sheets.items) |*s| s.deinit();
        var origins: std.ArrayList(css_v2.Origin) = .empty;

        const ua_sheet = try css_v2.parser.parseStylesheet(self.allocator, ua_css, .{});
        try sheets.append(aa, ua_sheet);
        try origins.append(aa, .user_agent);

        const style_nodes = try self.doc.getElementsByTagName(aa, "style");
        for (style_nodes) |sid| {
            if (sheets.items.len >= self.limits.max_stylesheets) break;
            const text = try self.doc.getTextContent(aa, sid);
            if (text.len > 0) {
                const sh = try css_v2.parser.parseStylesheet(self.allocator, text, .{});
                try sheets.append(aa, sh);
                try origins.append(aa, .author);
            }
        }

        var elem_ids: std.ArrayList(dom_rt.NodeId) = .empty;
        const node_to_elem = try aa.alloc(?usize, self.doc.nodes.items.len);
        @memset(node_to_elem, null);
        if (self.doc.root != dom_rt.none) {
            try collectDomElements(&self.doc, self.doc.root, aa, &elem_ids, node_to_elem, 0);
        }

        const css_elems = try aa.alloc(css_v2.Element, elem_ids.items.len);
        for (elem_ids.items, 0..) |nid, ei| {
            const node = &self.doc.nodes.items[nid];
            const attrs = try aa.alloc(css_v2.Attribute, node.attrs.items.len);
            for (node.attrs.items, 0..) |a, ai| {
                attrs[ai] = .{ .name = a.name, .value = a.value };
            }
            var cls: std.ArrayList([]const u8) = .empty;
            if (self.doc.getAttribute(nid, "class")) |raw_cls| {
                var it = std.mem.tokenizeAny(u8, raw_cls, " \t\r\n");
                while (it.next()) |tok| try cls.append(aa, tok);
            }
            const parent_ei: ?usize = if (node.parent != dom_rt.none and node.parent < node_to_elem.len) node_to_elem[node.parent] else null;
            var prev_ei: ?usize = null;
            var ps = node.prev_sibling;
            while (ps != dom_rt.none) : (ps = self.doc.nodes.items[ps].prev_sibling) {
                if (self.doc.nodes.items[ps].kind == .element) {
                    prev_ei = node_to_elem[ps];
                    break;
                }
            }
            var next_ei: ?usize = null;
            var ns = node.next_sibling;
            while (ns != dom_rt.none) : (ns = self.doc.nodes.items[ns].next_sibling) {
                if (self.doc.nodes.items[ns].kind == .element) {
                    next_ei = node_to_elem[ns];
                    break;
                }
            }
            css_elems[ei] = .{
                .tag = node.tag,
                .id = self.doc.getAttribute(nid, "id"),
                .classes = cls.items,
                .attrs = attrs,
                .state = .{
                    .hover = node.hover,
                    .focus = node.focus,
                    .disabled = dom_rt.forms.isDisabled(&self.doc, nid),
                    .checked = dom_rt.forms.isChecked(&self.doc, nid),
                },
                .parent = parent_ei,
                .prev_sibling = prev_ei,
                .next_sibling = next_ei,
            };
        }

        return .{
            .arena = arena,
            .sheets = sheets,
            .origins = origins,
            .elems = css_elems,
            .node_to_elem = node_to_elem,
        };
    }

    fn handleCssGetComputedStyle(self: *DevToolsSession, req_id: ?i64, params: ?std.json.ObjectMap) ![]u8 {
        const nid_i = json_rpc.getIntParam(params, "nodeId") orelse {
            return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.invalid_params, "Missing nodeId");
        };
        if (nid_i < 0) {
            return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.invalid_params, "Invalid nodeId");
        }
        const nid: dom_rt.NodeId = @intCast(nid_i);
        const n = self.doc.get(nid) orelse {
            return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.invalid_params, "Unknown nodeId");
        };
        if (n.kind != .element) {
            return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.invalid_params, "Node is not an element");
        }

        var ctx = try self.buildCssContext();
        defer ctx.deinit();
        const aa = ctx.arena.allocator();

        const eidx = ctx.node_to_elem[nid] orelse {
            return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.invalid_params, "Element not in document");
        };

        const sources = try aa.alloc(css_v2.cascade.StyleSheetSource, ctx.sheets.items.len);
        for (ctx.sheets.items, 0..) |*s, i| {
            sources[i] = .{ .sheet = s, .origin = ctx.origins.items[i] };
        }

        const media_ctx = css_v2.MediaContext{
            .viewport_width = @floatFromInt(self.viewport_width),
            .viewport_height = @floatFromInt(self.viewport_height),
            .color_scheme = .light,
        };

        var style = try css_v2.cascade.computeElementStyle(
            self.allocator,
            ctx.elems,
            eidx,
            sources,
            self.doc.getAttribute(nid, "style"),
            null,
            media_ctx,
            .{},
        );
        defer style.deinit();

        var w = json_rpc.JsonWriter.init(self.allocator);
        defer w.deinit();
        try w.raw("{\"computedStyle\":[");
        var first = true;
        var it = style.properties.iterator();
        while (it.next()) |kv| {
            if (!first) try w.byte(',');
            first = false;
            try w.raw("{\"name\":");
            try w.string(kv.key_ptr.*);
            try w.raw(",\"value\":");
            try w.string(kv.value_ptr.*);
            try w.byte('}');
        }
        try w.raw("]}");
        return json_rpc.formatResponse(self.allocator, req_id, w.buf.items);
    }

    fn handleCssGetMatchedStyles(self: *DevToolsSession, req_id: ?i64, params: ?std.json.ObjectMap) ![]u8 {
        const nid_i = json_rpc.getIntParam(params, "nodeId") orelse {
            return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.invalid_params, "Missing nodeId");
        };
        if (nid_i < 0) {
            return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.invalid_params, "Invalid nodeId");
        }
        const nid: dom_rt.NodeId = @intCast(nid_i);
        const n = self.doc.get(nid) orelse {
            return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.invalid_params, "Unknown nodeId");
        };
        if (n.kind != .element) {
            return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.invalid_params, "Node is not an element");
        }

        var ctx = try self.buildCssContext();
        defer ctx.deinit();
        const aa = ctx.arena.allocator();

        const eidx = ctx.node_to_elem[nid] orelse {
            return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.invalid_params, "Element not in document");
        };

        const media_ctx = css_v2.MediaContext{
            .viewport_width = @floatFromInt(self.viewport_width),
            .viewport_height = @floatFromInt(self.viewport_height),
            .color_scheme = .light,
        };

        var w = json_rpc.JsonWriter.init(self.allocator);
        defer w.deinit();
        try w.raw("{\"inlineStyle\":{\"cssProperties\":[");
        if (self.doc.getAttribute(nid, "style")) |inline_raw| {
            const decls = try css_v2.parser.parseInlineDeclarations(aa, inline_raw, .{});
            for (decls, 0..) |d, di| {
                if (di > 0) try w.byte(',');
                try w.raw("{\"name\":");
                try w.string(d.property);
                try w.raw(",\"value\":");
                try w.string(d.value);
                try w.byte('}');
            }
        }
        try w.raw("]},\"matchedCSSRules\":[");

        var first_rule = true;
        for (ctx.sheets.items, 0..) |*sheet, si| {
            const origin_str = if (ctx.origins.items[si] == .user_agent) "user-agent" else "regular";
            for (sheet.rules) |rule| {
                if (!rule.matchesMedia(media_ctx)) continue;
                var matched_sel: ?[]const u8 = null;
                for (rule.selectors) |sel_str| {
                    const parsed_sel = css_v2.selector.parseSelector(aa, sel_str, 4) catch continue;
                    if (css_v2.selector.matches(parsed_sel, ctx.elems, eidx)) {
                        matched_sel = sel_str;
                        break;
                    }
                }
                if (matched_sel) |ms| {
                    if (!first_rule) try w.byte(',');
                    first_rule = false;
                    try w.raw("{\"rule\":{\"origin\":");
                    try w.string(origin_str);
                    try w.raw(",\"selectorList\":{\"text\":");
                    try w.string(ms);
                    try w.raw("},\"style\":{\"cssProperties\":[");
                    for (rule.declarations, 0..) |d, di| {
                        if (di > 0) try w.byte(',');
                        try w.raw("{\"name\":");
                        try w.string(d.property);
                        try w.raw(",\"value\":");
                        try w.string(d.value);
                        try w.byte('}');
                    }
                    try w.raw("]}}}");
                }
            }
        }
        try w.raw("]}");
        return json_rpc.formatResponse(self.allocator, req_id, w.buf.items);
    }

    fn handleRuntimeEvaluate(self: *DevToolsSession, req_id: ?i64, params: ?std.json.ObjectMap) ![]u8 {
        const expr = json_rpc.getStringParam(params, "expression") orelse {
            return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.invalid_params, "Missing expression");
        };

        self.js.resetInstructionCount();
        var eval_res: anyerror!js_v2.Value = self.js.eval(expr);
        self.js.drainMicrotasks() catch |err| {
            if (eval_res) |_| eval_res = err else |_| {}
        };

        // Emit any newly appended console output as Console.messageAdded events.
        const full_console = self.js.consoleOutput();
        if (full_console.len > self.console_cursor) {
            const delta = std.mem.trimEnd(u8, full_console[self.console_cursor..], "\r\n");
            self.console_cursor = full_console.len;
            if (delta.len > 0 and (self.console_enabled or self.runtime_enabled)) {
                var cw = json_rpc.JsonWriter.init(self.allocator);
                defer cw.deinit();
                try cw.raw("{\"message\":{\"source\":\"console-api\",\"level\":\"log\",\"text\":");
                try cw.string(delta);
                try cw.raw("}}");
                try self.events.push("Console.messageAdded", cw.buf.items);
            }
        }

        var w = json_rpc.JsonWriter.init(self.allocator);
        defer w.deinit();

        if (eval_res) |val| {
            try w.raw("{\"result\":");
            try writeRemoteObject(self.allocator, &w, val);
            try w.byte('}');
        } else |err| {
            if (err == error.OutOfMemory) return error.OutOfMemory;
            const exception = if (err == error.JsException) self.js.lastException() else null;
            const err_text: []u8 = if (exception) |exc|
                try exc.formatAlloc(self.allocator)
            else
                try self.allocator.dupe(u8, @errorName(err));
            defer self.allocator.free(err_text);

            try w.raw("{\"result\":{\"type\":\"object\",\"subtype\":\"error\",\"description\":");
            try w.string(err_text);
            try w.raw("},\"exceptionDetails\":{\"exceptionId\":1,\"text\":");
            try w.string(err_text);
            try w.raw(",\"lineNumber\":0,\"columnNumber\":0}}");
        }
        return json_rpc.formatResponse(self.allocator, req_id, w.buf.items);
    }

    fn writeRemoteObject(allocator: std.mem.Allocator, w: *json_rpc.JsonWriter, val: js_v2.Value) !void {
        switch (val) {
            .undefined => try w.raw("{\"type\":\"undefined\"}"),
            .null_val => try w.raw("{\"type\":\"object\",\"subtype\":\"null\",\"value\":null}"),
            .bool_val => |b| {
                try w.raw("{\"type\":\"boolean\",\"value\":");
                try w.boolean(b);
                try w.byte('}');
            },
            .number => |num| {
                try w.raw("{\"type\":\"number\"");
                if (std.math.isNan(num)) {
                    try w.raw(",\"unserializableValue\":\"NaN\",\"description\":\"NaN\"");
                } else if (std.math.isPositiveInf(num)) {
                    try w.raw(",\"unserializableValue\":\"Infinity\",\"description\":\"Infinity\"");
                } else if (std.math.isNegativeInf(num)) {
                    try w.raw(",\"unserializableValue\":\"-Infinity\",\"description\":\"-Infinity\"");
                } else {
                    try w.raw(",\"value\":");
                    try w.float(num);
                    const desc = try js_v2.value.formatNumberAlloc(allocator, num);
                    defer allocator.free(desc);
                    try w.raw(",\"description\":");
                    try w.string(desc);
                }
                try w.byte('}');
            },
            .string => |s| {
                try w.raw("{\"type\":\"string\",\"value\":");
                try w.string(s.bytes);
                try w.byte('}');
            },
            .array => {
                const desc = try val.formatAlloc(allocator);
                defer allocator.free(desc);
                try w.raw("{\"type\":\"object\",\"subtype\":\"array\",\"description\":");
                try w.string(desc);
                try w.byte('}');
            },
            .function, .native_fn => try w.raw("{\"type\":\"function\",\"description\":\"[Function]\"}"),
            .err => {
                const desc = try val.formatAlloc(allocator);
                defer allocator.free(desc);
                try w.raw("{\"type\":\"object\",\"subtype\":\"error\",\"description\":");
                try w.string(desc);
                try w.byte('}');
            },
            else => {
                const desc = try val.formatAlloc(allocator);
                defer allocator.free(desc);
                try w.raw("{\"type\":\"object\",\"description\":");
                try w.string(desc);
                try w.byte('}');
            },
        }
    }

    fn mapRenderDomToLiveDom(self: *const DevToolsSession, page: *const render_v2.PageContext, render_dom_id: html_v2.tree.NodeId) ?dom_rt.NodeId {
        if (render_dom_id == html_v2.tree.none or render_dom_id >= page.doc.nodes.items.len) return null;
        var elem_id = render_dom_id;
        if (page.doc.get(elem_id).kind != .element) {
            elem_id = page.doc.get(elem_id).parent;
        }
        if (elem_id == html_v2.tree.none or elem_id >= page.doc.nodes.items.len) return null;

        if (page.doc.getAttr(elem_id, "id")) |id_val| {
            if (id_val.len > 0) {
                if (self.doc.getElementById(id_val)) |live_id| return live_id;
            }
        }

        // Fallback: match by nth element order.
        var target_ord: usize = 0;
        for (page.doc.nodes.items, 0..) |pn, idx| {
            if (pn.kind != .element) continue;
            if (idx == elem_id) break;
            target_ord += 1;
        }
        var cur_ord: usize = 0;
        return findDomByElemOrd(&self.doc, self.doc.root, target_ord, &cur_ord, 0);
    }

    /// Adapts the session to the shared translator in `input.zig`. The session has no form
    /// submission or link navigation, so those default actions report `false`.
    const InputHost = struct {
        sess: *DevToolsSession,

        pub fn inputDom(self: InputHost) *dom_rt.Dom {
            return &self.sess.doc;
        }

        pub fn inputDispatcher(self: InputHost) *dom_rt.EventDispatcher {
            return &self.sess.dispatcher;
        }

        pub fn inputEpoch(self: InputHost) u64 {
            return self.sess.loader_seq;
        }

        pub fn inputHitTest(self: InputHost, x: f32, y: f32) !?dom_rt.NodeId {
            const page = try self.sess.ensureLayout();
            const hit = render_v2.hitTestPage(page, x, y) orelse return null;
            return self.sess.mapRenderDomToLiveDom(page, hit.dom_node);
        }

        pub fn inputIsRendered(self: InputHost, id: dom_rt.NodeId) !bool {
            const page = try self.sess.ensureLayout();
            const li = self.sess.findLayoutNodeForDom(page, id) orelse return false;
            const ln = page.tree.getNode(li) orelse return false;
            return ln.style.visible and ln.geom.border.w > 0 and ln.geom.border.h > 0;
        }

        pub fn inputIsVisible(self: InputHost, id: dom_rt.NodeId) !bool {
            const page = try self.sess.ensureLayout();
            const li = self.sess.findLayoutNodeForDom(page, id) orelse return false;
            const ln = page.tree.getNode(li) orelse return false;
            return ln.style.visible;
        }

        pub fn inputScrollOffset(_: InputHost) [2]f64 {
            return .{ 0, 0 };
        }

        pub fn inputScroll(_: InputHost, _: f64, _: f64) !void {}

        pub fn inputSettle(self: InputHost) !void {
            self.sess.focused_node = self.sess.doc.activeElement();
        }

        pub fn inputMutated(_: InputHost) !void {}

        pub fn inputHumanGesture(_: InputHost) void {}

        pub fn inputSubmit(_: InputHost, _: dom_rt.NodeId, _: ?dom_rt.NodeId) !bool {
            return false;
        }

        pub fn inputFollowLink(_: InputHost, _: []const u8) !bool {
            return false;
        }

        pub fn inputFollowPending(_: InputHost) !void {}
    };

    /// `focused_node` is a public field that callers may set directly, so make the document
    /// agree with it before translating input.
    fn inputHost(self: *DevToolsSession) InputHost {
        if (self.focused_node != self.doc.activeElement()) {
            if (self.focused_node) |id| {
                _ = self.doc.focus(id);
            } else {
                _ = self.doc.blur();
            }
        }
        return .{ .sess = self };
    }

    fn inputResponse(self: *DevToolsSession, req_id: ?i64, result: anyerror!input.Outcome) ![]u8 {
        _ = result catch |err| {
            if (err == error.OutOfMemory) return error.OutOfMemory;
            return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.server_error, @errorName(err));
        };
        return json_rpc.formatResponse(self.allocator, req_id, "{}");
    }

    fn handleInputMouse(self: *DevToolsSession, req_id: ?i64, params: ?std.json.ObjectMap) ![]u8 {
        return switch (input.parseMouse(params)) {
            .invalid => |msg| json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.invalid_params, msg),
            .ok => |ev| self.inputResponse(req_id, input.dispatchMouse(self.inputHost(), &self.input_states, ev, .human)),
        };
    }

    fn handleInputKey(self: *DevToolsSession, req_id: ?i64, params: ?std.json.ObjectMap) ![]u8 {
        return switch (input.parseKey(params)) {
            .invalid => |msg| json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.invalid_params, msg),
            .ok => |ev| self.inputResponse(req_id, input.dispatchKey(self.inputHost(), &self.input_states, ev, .human)),
        };
    }

    fn handleInputInsertText(self: *DevToolsSession, req_id: ?i64, params: ?std.json.ObjectMap) ![]u8 {
        const text = json_rpc.getStringParam(params, "text") orelse {
            return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.invalid_params, "Missing text");
        };
        return self.inputResponse(req_id, input.insertText(self.inputHost(), &self.input_states, text, .human));
    }

    fn handleDomFocus(self: *DevToolsSession, req_id: ?i64, params: ?std.json.ObjectMap) ![]u8 {
        const nid_i = json_rpc.getIntParam(params, "nodeId") orelse json_rpc.getIntParam(params, "backendNodeId") orelse {
            return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.invalid_params, "Missing nodeId");
        };
        const nid = std.math.cast(dom_rt.NodeId, nid_i) orelse {
            return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.invalid_params, "Invalid nodeId");
        };
        const focused = input.moveFocus(self.inputHost(), nid) catch |err| {
            if (err == error.OutOfMemory) return error.OutOfMemory;
            return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.server_error, @errorName(err));
        };
        if (!focused) {
            return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.server_error, "Element is not focusable");
        }
        return json_rpc.formatResponse(self.allocator, req_id, "{}");
    }

    fn handleAccessibilityGetFullAXTree(self: *DevToolsSession, req_id: ?i64) ![]u8 {
        const page: ?*const render_v2.PageContext = self.ensureLayout() catch |err| if (err == error.OutOfMemory) return err else null;
        const ax_json = try a11y.buildFullAXTreeJson(self.allocator, &self.doc, page, self.focused_node);
        defer self.allocator.free(ax_json);
        return json_rpc.formatResponse(self.allocator, req_id, ax_json);
    }
};

fn collectDomElements(
    doc: *const dom_rt.Dom,
    cur: dom_rt.NodeId,
    aa: std.mem.Allocator,
    out_ids: *std.ArrayList(dom_rt.NodeId),
    node_to_elem: []?usize,
    depth: usize,
) !void {
    if (depth > doc.limits.max_depth) return;
    const n = doc.get(cur) orelse return;
    if (n.kind == .element) {
        node_to_elem[cur] = out_ids.items.len;
        try out_ids.append(aa, cur);
    }
    var ch = n.first_child;
    while (ch != dom_rt.none) : (ch = doc.nodes.items[ch].next_sibling) {
        try collectDomElements(doc, ch, aa, out_ids, node_to_elem, depth + 1);
    }
}

fn findDomByElemOrd(
    doc: *const dom_rt.Dom,
    cur: dom_rt.NodeId,
    target_ord: usize,
    cur_ord: *usize,
    depth: usize,
) ?dom_rt.NodeId {
    if (depth > doc.limits.max_depth) return null;
    const n = doc.get(cur) orelse return null;
    if (n.kind == .element) {
        if (cur_ord.* == target_ord) return cur;
        cur_ord.* += 1;
    }
    var ch = n.first_child;
    while (ch != dom_rt.none) : (ch = doc.nodes.items[ch].next_sibling) {
        if (findDomByElemOrd(doc, ch, target_ord, cur_ord, depth + 1)) |found| return found;
    }
    return null;
}

fn percentDecodeAlloc(allocator: std.mem.Allocator, raw: []const u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    var i: usize = 0;
    while (i < raw.len) {
        if (raw[i] == '%' and i + 2 < raw.len) {
            if (std.fmt.parseInt(u8, raw[i + 1 .. i + 3], 16)) |b| {
                try out.append(allocator, b);
                i += 3;
                continue;
            } else |_| {}
        }
        try out.append(allocator, raw[i]);
        i += 1;
    }
    return out.toOwnedSlice(allocator);
}

fn extractOrigin(url: []const u8) []const u8 {
    if (std.mem.indexOf(u8, url, "://")) |scheme_end| {
        const after_scheme = scheme_end + 3;
        if (std.mem.indexOfScalarPos(u8, url, after_scheme, '/')) |slash| {
            return url[0..slash];
        }
        return url;
    }
    return "null";
}
