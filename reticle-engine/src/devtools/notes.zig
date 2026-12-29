const std = @import("std");
const storage_mod = @import("storage");
const devtools_mod = @import("../devtools.zig");
const frames = @import("frames.zig");

const json_rpc = @import("devtools").json_rpc;
const DevToolsBridge = devtools_mod.DevToolsBridge;

pub const NetworkHeader = @import("../fetch/state.zig").FetchHeader;

pub fn noteNavigation(self: *DevToolsBridge, epoch_s: i64, virtual_ms: u64, url: []const u8) !void {
    try self.trace.record(epoch_s, virtual_ms, .navigation, "navigate", url);
    try self.events.push("DOM.documentUpdated", "{}");
}

pub fn nextRequestId(self: *DevToolsBridge) u64 {
    const id = self.next_request_id;
    self.next_request_id += 1;
    return id;
}

/// The request for the document itself. Clients know it by the name of its loader.
pub const document_request: u64 = 0;

/// Where in a page something is asked for.
pub const Place = struct {
    /// The `number` of a frame, or 0 for the page itself.
    frame: u64 = 0,
    /// In a frame, the request that its document came with. Its loader is named like that.
    loader: u64 = 0,
};

pub const Sent = struct {
    id: u64,
    place: Place = .{},
    document_url: []const u8,
    url: []const u8,
    method: []const u8 = "GET",
    /// Of Chrome, such as `Script`.
    kind: []const u8,
    /// As far as they are known.
    headers: []const NetworkHeader = &.{},
    body: []const u8 = "",
    /// Which answer to the same request led to this.
    redirect: ?Redirect = null,
};

pub const Redirect = struct {
    url: []const u8,
    status: u16,
    status_text: []const u8 = "",
    headers: []const NetworkHeader = &.{},
};

pub fn noteSent(self: *DevToolsBridge, epoch_s: i64, virtual_ms: u64, sent: Sent) !void {
    try self.trace.record(epoch_s, virtual_ms, .network, "requestWillBeSent", sent.url);
    if (!self.network_enabled) return;
    var w = json_rpc.JsonWriter.init(self.allocator);
    defer w.deinit();
    try begin(self, &w, sent.id, virtual_ms);
    try writeLoader(self, &w, sent.id, sent.kind, sent.place);
    try w.raw(",\"documentURL\":");
    try w.string(sent.document_url);
    try w.raw(",\"request\":");
    try writeRequest(&w, sent.url, sent.method, sent.headers, sent.body);
    if (sent.redirect) |from| {
        try w.raw(",\"redirectResponse\":");
        try writeResponse(&w, from.url, from.status, from.status_text, "", from.headers);
    }
    try w.buf.print(w.allocator, ",\"wallTime\":{d},\"initiator\":{{\"type\":\"other\"}},\"redirectHasExtraInfo\":false,\"hasUserGesture\":false}}", .{epoch_s});
    try push(self, sent.id, "Network.requestWillBeSent", &w);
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
    place: Place,
) !void {
    try self.trace.record(epoch_s, virtual_ms, .network, "responseReceived", url);
    if (!self.network_enabled) return;
    var w = json_rpc.JsonWriter.init(self.allocator);
    defer w.deinit();
    try begin(self, &w, request_id, virtual_ms);
    try writeLoader(self, &w, request_id, resource_type, place);
    try w.raw(",\"response\":");
    try writeResponse(&w, url, status, status_text, mime_type, headers);
    // Clients would wait for the event that has the rest.
    try w.raw(",\"hasExtraInfo\":false}");
    try push(self, request_id, "Network.responseReceived", &w);
}

pub fn writeRequest(w: *json_rpc.JsonWriter, url: []const u8, method: []const u8, headers: []const NetworkHeader, body: []const u8) !void {
    try w.raw("{\"url\":");
    try w.string(url);
    try w.raw(",\"method\":");
    try w.string(method);
    try w.raw(",\"headers\":");
    try writeHeaders(w, headers);
    if (body.len > 0) {
        try w.raw(",\"hasPostData\":true,\"postDataEntries\":[{\"bytes\":");
        try w.base64(body);
        try w.raw("}]");
        if (std.unicode.utf8ValidateSlice(body)) {
            try w.raw(",\"postData\":");
            try w.string(body);
        }
    }
    try w.raw(",\"mixedContentType\":\"none\",\"initialPriority\":\"High\",\"referrerPolicy\":\"strict-origin-when-cross-origin\"}");
}

fn writeResponse(w: *json_rpc.JsonWriter, url: []const u8, status: u16, status_text: []const u8, mime_type: []const u8, headers: []const NetworkHeader) !void {
    try w.raw("{\"url\":");
    try w.string(url);
    try w.raw(",\"status\":");
    try w.int(status);
    try w.raw(",\"statusText\":");
    try w.string(status_text);
    try w.raw(",\"mimeType\":");
    try w.string(mime_type);
    try w.raw(",\"charset\":\"\",\"headers\":");
    try writeHeaders(w, headers);
    try w.raw(",\"connectionReused\":false,\"connectionId\":0,\"fromDiskCache\":false,\"fromServiceWorker\":false,\"fromPrefetchCache\":false,\"encodedDataLength\":0,\"securityState\":\"unknown\"}");
}

/// Names that come more than once share a member, with a line for each, as Chrome has it.
fn writeHeaders(w: *json_rpc.JsonWriter, headers: []const NetworkHeader) !void {
    try w.byte('{');
    var is_first = true;
    next: for (headers, 0..) |header, i| {
        for (headers[0..i]) |earlier| if (std.ascii.eqlIgnoreCase(earlier.name, header.name)) continue :next;
        var value: std.ArrayList(u8) = .empty;
        defer value.deinit(w.allocator);
        try value.appendSlice(w.allocator, header.value);
        for (headers[i + 1 ..]) |later| if (std.ascii.eqlIgnoreCase(later.name, header.name)) {
            try value.append(w.allocator, '\n');
            try value.appendSlice(w.allocator, later.value);
        };
        if (!is_first) try w.byte(',');
        is_first = false;
        try w.fieldName(header.name);
        try w.string(value.items);
    }
    try w.byte('}');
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
    try begin(self, &w, request_id, virtual_ms);
    try w.buf.print(w.allocator, ",\"encodedDataLength\":{d}}}", .{encoded_data_length});
    try push(self, request_id, "Network.loadingFinished", &w);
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
    try begin(self, &w, request_id, virtual_ms);
    try w.raw(",\"type\":");
    try w.string(resource_type);
    try w.raw(",\"errorText\":");
    try w.string(error_text);
    try w.raw(if (canceled) ",\"canceled\":true}" else ",\"canceled\":false}");
    try push(self, request_id, "Network.loadingFailed", &w);
}

/// What all of these events begin with. The time is in seconds, from no special moment.
fn begin(self: *DevToolsBridge, w: *json_rpc.JsonWriter, request_id: u64, virtual_ms: u64) !void {
    try w.raw("{\"requestId\":");
    try writeName(self, w, request_id);
    try w.raw(",\"timestamp\":");
    try w.number(@as(f64, @floatFromInt(virtual_ms)) / std.time.ms_per_s);
}

/// The name of a request.
pub fn writeName(self: *const DevToolsBridge, w: *json_rpc.JsonWriter, request_id: u64) !void {
    if (request_id == document_request)
        try w.buf.print(w.allocator, "\"loader-{d}\"", .{self.loader_next orelse self.loader_seq})
    else
        try w.buf.print(w.allocator, "\"req-{d}\"", .{request_id});
}

fn writeLoader(self: *DevToolsBridge, w: *json_rpc.JsonWriter, request_id: u64, resource_type: []const u8, place: Place) !void {
    try w.raw(",\"loaderId\":");
    if (place.frame != 0) try writeName(self, w, place.loader) else if (request_id == document_request) try writeName(self, w, document_request) else try w.buf.print(w.allocator, "\"loader-{d}\"", .{self.loader_seq});
    try w.buf.print(w.allocator, ",\"type\":\"{s}\",\"frameId\":", .{resource_type});
    try writeFrame(self, w, place.frame);
}

pub fn writeFrame(self: *const DevToolsBridge, w: *json_rpc.JsonWriter, number: u64) !void {
    const text = try std.json.Stringify.valueAlloc(w.allocator, frames.nameOf(self, number), .{});
    defer w.allocator.free(text);
    try w.raw(text);
}

/// A page can ask for more files than the queue has room for.
fn push(self: *DevToolsBridge, request_id: u64, method: []const u8, w: *const json_rpc.JsonWriter) !void {
    if (request_id == document_request) return self.events.push(method, w.buf.items);
    return self.events.pushSpare(method, w.buf.items);
}

pub fn noteCspViolation(
    self: *DevToolsBridge,
    epoch_s: i64,
    virtual_ms: u64,
    directive: storage_mod.policy.Directive,
    blocked: []const u8,
) !void {
    self.csp_blocks += 1;
    const blocked_uri = try storage_mod.policy.strippedUrl(self.allocator, blocked);
    defer self.allocator.free(blocked_uri);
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
