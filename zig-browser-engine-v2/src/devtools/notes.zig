const storage_v2 = @import("storage_v2");
const devtools_v2 = @import("devtools_v2");
const devtools_mod = @import("../devtools.zig");

const json_rpc = devtools_v2.json_rpc;
const DevToolsBridge = devtools_mod.DevToolsBridge;

pub const NetworkHeader = struct {
    name: []const u8,
    value: []const u8,
};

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
