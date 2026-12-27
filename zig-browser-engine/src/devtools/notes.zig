const std = @import("std");
const storage_mod = @import("storage");
const devtools_mod = @import("../devtools.zig");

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

pub fn noteNetworkRequestWillBeSent(
    self: *DevToolsBridge,
    epoch_s: i64,
    virtual_ms: u64,
    request_id: u64,
    document_url: []const u8,
    url: []const u8,
    method: []const u8,
    resource_type: []const u8,
) !void {
    try self.trace.record(epoch_s, virtual_ms, .network, "requestWillBeSent", url);
    if (!self.network_enabled) return;
    var w = json_rpc.JsonWriter.init(self.allocator);
    defer w.deinit();
    try begin(self, &w, request_id, virtual_ms);
    try writeLoader(self, &w, resource_type);
    try w.raw(",\"documentURL\":");
    try w.string(document_url);
    try w.raw(",\"request\":{\"url\":");
    try w.string(url);
    try w.raw(",\"method\":");
    try w.string(method);
    // What the host adds is not known here.
    try w.raw(",\"headers\":{},\"mixedContentType\":\"none\",\"initialPriority\":\"High\",\"referrerPolicy\":\"strict-origin-when-cross-origin\"}");
    try w.buf.print(w.allocator, ",\"wallTime\":{d},\"initiator\":{{\"type\":\"other\"}},\"redirectHasExtraInfo\":false,\"hasUserGesture\":false}}", .{epoch_s});
    try push(self, request_id, "Network.requestWillBeSent", &w);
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
    try begin(self, &w, request_id, virtual_ms);
    try writeLoader(self, &w, resource_type);
    try w.raw(",\"response\":{\"url\":");
    try w.string(url);
    try w.raw(",\"status\":");
    try w.int(status);
    try w.raw(",\"statusText\":");
    try w.string(status_text);
    try w.raw(",\"mimeType\":");
    try w.string(mime_type);
    try w.raw(",\"charset\":\"\",\"headers\":");
    try writeHeaders(&w, headers);
    try w.raw(",\"connectionReused\":false,\"connectionId\":0,\"fromDiskCache\":false,\"fromServiceWorker\":false,\"fromPrefetchCache\":false,\"encodedDataLength\":0,\"securityState\":\"unknown\"}");
    // Clients would wait for the event that has the rest.
    try w.raw(",\"hasExtraInfo\":false}");
    try push(self, request_id, "Network.responseReceived", &w);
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
    if (request_id == document_request)
        try w.buf.print(w.allocator, "{{\"requestId\":\"loader-{d}\"", .{self.loader_seq})
    else
        try w.buf.print(w.allocator, "{{\"requestId\":\"req-{d}\"", .{request_id});
    try w.raw(",\"timestamp\":");
    try w.number(@as(f64, @floatFromInt(virtual_ms)) / std.time.ms_per_s);
}

fn writeLoader(self: *DevToolsBridge, w: *json_rpc.JsonWriter, resource_type: []const u8) !void {
    try w.buf.print(w.allocator, ",\"loaderId\":\"loader-{d}\",\"type\":\"{s}\",\"frameId\":", .{ self.loader_seq, resource_type });
    try w.string(self.frame_id);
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
