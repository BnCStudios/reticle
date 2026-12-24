const std = @import("std");
const dom_rt = @import("dom_runtime_v2");
const render_v2 = @import("render_v2");
const json_rpc = @import("json_rpc.zig");
const session = @import("session.zig");

const DevToolsSession = session.DevToolsSession;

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

pub fn handlePageSetDocumentContent(self: *DevToolsSession, req_id: ?i64, params: ?std.json.ObjectMap) ![]u8 {
    const html = json_rpc.getStringParam(params, "html") orelse {
        return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.invalid_params, "Missing html parameter");
    };
    if (json_rpc.getStringParam(params, "frameId")) |fid| {
        if (!std.mem.eql(u8, fid, self.frame_id)) {
            return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.invalid_params, "Unknown frameId");
        }
    }
    loadDocumentHtml(self, html, null) catch |err| {
        if (err == error.OutOfMemory) return error.OutOfMemory;
        return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.server_error, "Failed to parse HTML document");
    };
    return json_rpc.formatResponse(self.allocator, req_id, "{}");
}

pub fn handlePageNavigate(self: *DevToolsSession, req_id: ?i64, params: ?std.json.ObjectMap) ![]u8 {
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

    try loadDocumentHtml(self, html_slice, url);

    var w = json_rpc.JsonWriter.init(self.allocator);
    defer w.deinit();
    try w.raw("{\"frameId\":");
    try w.string(self.frame_id);
    try w.raw(",\"loaderId\":\"loader-");
    try w.int(self.loader_seq);
    try w.raw("\"}");
    return json_rpc.formatResponse(self.allocator, req_id, w.buf.items);
}

pub fn handlePageGetFrameTree(self: *DevToolsSession, req_id: ?i64) ![]u8 {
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

pub fn handleSetViewport(self: *DevToolsSession, req_id: ?i64, params: ?std.json.ObjectMap) ![]u8 {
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

pub fn serializeDocumentHtml(self: *const DevToolsSession) ![]u8 {
    if (self.doc.root == dom_rt.none) return self.allocator.dupe(u8, "");
    return self.doc.getInnerHTML(self.allocator, self.doc.root);
}

pub fn handlePageCaptureScreenshot(self: *DevToolsSession, req_id: ?i64) ![]u8 {
    const html = try serializeDocumentHtml(self);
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
