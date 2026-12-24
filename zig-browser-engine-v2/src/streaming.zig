const std = @import("std");
const js_v2 = @import("js_v2");
const storage_v2 = @import("storage_v2");
const timers_mod = @import("timers.zig");
const devtools_mod = @import("devtools.zig");
const guard = @import("guard.zig");
const security_mod = @import("security.zig");

const Value = js_v2.Value;
const Vm = js_v2.vm.Vm;
const JsObject = js_v2.value.JsObject;

// ===========================================================================
// Bounded WHATWG Server-Sent Events (EventSource) Parser & State Machine
// ===========================================================================

pub const default_max_sse_line_bytes: usize = 64 * 1024;
pub const default_max_sse_data_bytes: usize = 256 * 1024;
pub const default_max_sse_events: usize = 256;
pub const max_event_sources: usize = 32;
pub const max_event_source_routes: usize = 64;
pub const max_stream_listeners: usize = 16;

pub const SseError = error{
    LineTooLong,
    DataLimitExceeded,
    EventLimitExceeded,
    OutOfMemory,
};

pub const SseEvent = struct {
    event_type: []u8,
    data: []u8,
    last_event_id: []u8,

    pub fn deinit(self: *SseEvent, allocator: std.mem.Allocator) void {
        allocator.free(self.event_type);
        allocator.free(self.data);
        allocator.free(self.last_event_id);
    }
};

pub const SseLimits = struct {
    max_line_bytes: usize = default_max_sse_line_bytes,
    max_data_bytes: usize = default_max_sse_data_bytes,
    max_events: usize = default_max_sse_events,
};

/// Bounded incremental WHATWG EventSource (Server-Sent Events) stream parser.
pub const SseParser = struct {
    allocator: std.mem.Allocator,
    limits: SseLimits,
    line_buf: std.ArrayList(u8) = .empty,
    data_buf: std.ArrayList(u8) = .empty,
    event_type_buf: std.ArrayList(u8) = .empty,
    last_event_id: std.ArrayList(u8) = .empty,
    retry_ms: u64 = 3000,
    has_data: bool = false,
    saw_first_chunk: bool = false,
    pending_cr: bool = false,

    pub fn init(allocator: std.mem.Allocator, limits: SseLimits) SseParser {
        return .{
            .allocator = allocator,
            .limits = limits,
        };
    }

    pub fn deinit(self: *SseParser) void {
        self.line_buf.deinit(self.allocator);
        self.data_buf.deinit(self.allocator);
        self.event_type_buf.deinit(self.allocator);
        self.last_event_id.deinit(self.allocator);
    }

    pub fn feed(self: *SseParser, chunk: []const u8, out_events: *std.ArrayList(SseEvent)) SseError!void {
        var slice = chunk;
        if (!self.saw_first_chunk) {
            self.saw_first_chunk = true;
            // Strip optional UTF-8 BOM at stream start.
            if (slice.len >= 3 and slice[0] == 0xEF and slice[1] == 0xBB and slice[2] == 0xBF) {
                slice = slice[3..];
            }
        }

        for (slice) |b| {
            if (self.pending_cr) {
                self.pending_cr = false;
                if (b == '\n') continue;
            }
            if (b == '\r') {
                self.pending_cr = true;
                try self.processLine(out_events);
                self.line_buf.clearRetainingCapacity();
                continue;
            }
            if (b == '\n') {
                try self.processLine(out_events);
                self.line_buf.clearRetainingCapacity();
                continue;
            }
            if (self.line_buf.items.len >= self.limits.max_line_bytes) {
                return error.LineTooLong;
            }
            try self.line_buf.append(self.allocator, b);
        }
    }

    fn processLine(self: *SseParser, out_events: *std.ArrayList(SseEvent)) SseError!void {
        const line = self.line_buf.items;
        if (line.len == 0) {
            try self.dispatchEvent(out_events);
            return;
        }
        // Comment line starts with ':'
        if (line[0] == ':') return;

        var field: []const u8 = line;
        var val: []const u8 = "";
        if (std.mem.indexOfScalar(u8, line, ':')) |colon| {
            field = line[0..colon];
            val = line[colon + 1 ..];
            if (val.len > 0 and val[0] == ' ') {
                val = val[1..];
            }
        }

        if (std.mem.eql(u8, field, "event")) {
            self.event_type_buf.clearRetainingCapacity();
            try self.event_type_buf.appendSlice(self.allocator, val);
        } else if (std.mem.eql(u8, field, "data")) {
            const extra = val.len + @as(usize, if (self.has_data) 1 else 0);
            if (self.data_buf.items.len + extra > self.limits.max_data_bytes) {
                return error.DataLimitExceeded;
            }
            if (self.has_data) {
                try self.data_buf.append(self.allocator, '\n');
            }
            try self.data_buf.appendSlice(self.allocator, val);
            self.has_data = true;
        } else if (std.mem.eql(u8, field, "id")) {
            // Spec: ignore id if it contains U+0000 NULL
            if (std.mem.indexOfScalar(u8, val, 0) == null) {
                self.last_event_id.clearRetainingCapacity();
                try self.last_event_id.appendSlice(self.allocator, val);
            }
        } else if (std.mem.eql(u8, field, "retry")) {
            if (val.len > 0) {
                var all_digits = true;
                for (val) |c| {
                    if (c < '0' or c > '9') {
                        all_digits = false;
                        break;
                    }
                }
                if (all_digits) {
                    const parsed = std.fmt.parseInt(u64, val, 10) catch 60_000;
                    self.retry_ms = @min(parsed, 3_600_000);
                }
            }
        }
    }

    fn dispatchEvent(self: *SseParser, out_events: *std.ArrayList(SseEvent)) SseError!void {
        if (!self.has_data) {
            self.event_type_buf.clearRetainingCapacity();
            return;
        }
        if (out_events.items.len >= self.limits.max_events) {
            return error.EventLimitExceeded;
        }
        const etype = if (self.event_type_buf.items.len > 0) self.event_type_buf.items else "message";
        const type_dup = try self.allocator.dupe(u8, etype);
        errdefer self.allocator.free(type_dup);
        const data_dup = try self.allocator.dupe(u8, self.data_buf.items);
        errdefer self.allocator.free(data_dup);
        const id_dup = try self.allocator.dupe(u8, self.last_event_id.items);
        errdefer self.allocator.free(id_dup);

        try out_events.append(self.allocator, .{
            .event_type = type_dup,
            .data = data_dup,
            .last_event_id = id_dup,
        });

        self.data_buf.clearRetainingCapacity();
        self.event_type_buf.clearRetainingCapacity();
        self.has_data = false;
    }
};

// ===========================================================================
// Bounded RFC 6455 WebSocket Frame & Handshake State Machine
// ===========================================================================

pub const ws_guid = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11";
pub const default_max_ws_frame_bytes: usize = 256 * 1024;
pub const max_websockets: usize = 32;
pub const max_websocket_routes: usize = 64;
pub const max_ws_sent_frames: usize = 128;

pub const WsError = error{
    InvalidKey,
    InvalidHandshake,
    InvalidOpcode,
    ReservedBitsSet,
    ControlFrameFragmented,
    ControlFrameTooLarge,
    PayloadTooLarge,
    IncompleteFrame,
    InvalidCloseCode,
    NotOpen,
    OutOfMemory,
};

pub const WsOpcode = enum(u4) {
    continuation = 0x0,
    text = 0x1,
    binary = 0x2,
    close = 0x8,
    ping = 0x9,
    pong = 0xA,

    pub fn isControl(self: WsOpcode) bool {
        return (@backingInt(self) & 0x8) != 0;
    }

    pub fn fromU4(raw: u4) WsError!WsOpcode {
        return switch (raw) {
            0x0 => .continuation,
            0x1 => .text,
            0x2 => .binary,
            0x8 => .close,
            0x9 => .ping,
            0xA => .pong,
            else => error.InvalidOpcode,
        };
    }
};

pub const WsReadyState = enum(u8) {
    connecting = 0,
    open = 1,
    closing = 2,
    closed = 3,
};

pub const WsFrame = struct {
    fin: bool = true,
    opcode: WsOpcode,
    masked: bool = false,
    mask_key: [4]u8 = .{ 0, 0, 0, 0 },
    payload: []u8,

    pub fn deinit(self: *WsFrame, allocator: std.mem.Allocator) void {
        allocator.free(self.payload);
    }
};

pub const DecodedWsFrame = struct {
    frame: WsFrame,
    bytes_consumed: usize,
};

/// Computes RFC 6455 `Sec-WebSocket-Accept` (`Base64(SHA-1(client_key || GUID))`).
/// Output is always 28 ASCII bytes.
pub fn computeWebSocketAccept(client_key: []const u8) WsError![28]u8 {
    if (client_key.len == 0 or client_key.len > 64) return error.InvalidKey;
    var hasher = std.crypto.hash.Sha1.init(.{});
    hasher.update(client_key);
    hasher.update(ws_guid);
    var digest: [20]u8 = undefined;
    hasher.final(&digest);

    var out: [28]u8 = undefined;
    const encoded = std.base64.standard.Encoder.encode(&out, &digest);
    std.debug.assert(encoded.len == 28);
    return out;
}

pub fn verifyWebSocketAccept(client_key: []const u8, server_accept: []const u8) bool {
    const expected = computeWebSocketAccept(client_key) catch return false;
    return std.mem.eql(u8, &expected, server_accept);
}

pub fn encodeWsFrameAlloc(
    allocator: std.mem.Allocator,
    opcode: WsOpcode,
    fin: bool,
    payload: []const u8,
    mask_key_opt: ?[4]u8,
    max_payload_bytes: usize,
) WsError![]u8 {
    if (payload.len > max_payload_bytes) return error.PayloadTooLarge;
    if (opcode.isControl()) {
        if (!fin) return error.ControlFrameFragmented;
        if (payload.len > 125) return error.ControlFrameTooLarge;
    }

    var hdr_len: usize = 2;
    if (payload.len >= 126 and payload.len <= 65535) {
        hdr_len += 2;
    } else if (payload.len > 65535) {
        hdr_len += 8;
    }
    if (mask_key_opt != null) hdr_len += 4;

    const buf = try allocator.alloc(u8, hdr_len + payload.len);
    buf[0] = (if (fin) @as(u8, 0x80) else 0) | @as(u8, @backingInt(opcode));
    const mask_bit: u8 = if (mask_key_opt != null) 0x80 else 0;
    var pos: usize = 2;
    if (payload.len < 126) {
        buf[1] = mask_bit | @as(u8, @intCast(payload.len));
    } else if (payload.len <= 65535) {
        buf[1] = mask_bit | 126;
        std.mem.writeInt(u16, buf[2..4], @intCast(payload.len), .big);
        pos = 4;
    } else {
        buf[1] = mask_bit | 127;
        std.mem.writeInt(u64, buf[2..10], @intCast(payload.len), .big);
        pos = 10;
    }

    if (mask_key_opt) |mk| {
        @memcpy(buf[pos .. pos + 4], &mk);
        pos += 4;
        for (payload, 0..) |b, i| {
            buf[pos + i] = b ^ mk[i & 3];
        }
    } else {
        @memcpy(buf[pos .. pos + payload.len], payload);
    }
    return buf;
}

pub fn decodeWsFrameAlloc(
    allocator: std.mem.Allocator,
    raw: []const u8,
    max_payload_bytes: usize,
) WsError!DecodedWsFrame {
    if (raw.len < 2) return error.IncompleteFrame;
    const b0 = raw[0];
    const b1 = raw[1];
    if ((b0 & 0x70) != 0) return error.ReservedBitsSet;

    const fin = (b0 & 0x80) != 0;
    const opcode = try WsOpcode.fromU4(@truncate(b0 & 0x0F));
    const masked = (b1 & 0x80) != 0;
    var payload_len: u64 = b1 & 0x7F;
    var pos: usize = 2;

    if (payload_len == 126) {
        if (raw.len < pos + 2) return error.IncompleteFrame;
        payload_len = std.mem.readInt(u16, raw[pos..][0..2], .big);
        pos += 2;
    } else if (payload_len == 127) {
        if (raw.len < pos + 8) return error.IncompleteFrame;
        payload_len = std.mem.readInt(u64, raw[pos..][0..8], .big);
        pos += 8;
    }

    if (opcode.isControl()) {
        if (!fin) return error.ControlFrameFragmented;
        if (payload_len > 125) return error.ControlFrameTooLarge;
    }
    if (payload_len > max_payload_bytes) return error.PayloadTooLarge;

    var mask_key: [4]u8 = .{ 0, 0, 0, 0 };
    if (masked) {
        if (raw.len < pos + 4) return error.IncompleteFrame;
        @memcpy(&mask_key, raw[pos .. pos + 4]);
        pos += 4;
    }

    const plen: usize = @intCast(payload_len);
    if (raw.len < pos + plen) return error.IncompleteFrame;

    const payload = try allocator.alloc(u8, plen);
    if (masked) {
        for (raw[pos .. pos + plen], 0..) |b, i| {
            payload[i] = b ^ mask_key[i & 3];
        }
    } else {
        @memcpy(payload, raw[pos .. pos + plen]);
    }

    return .{
        .frame = .{
            .fin = fin,
            .opcode = opcode,
            .masked = masked,
            .mask_key = mask_key,
            .payload = payload,
        },
        .bytes_consumed = pos + plen,
    };
}

// ===========================================================================
// Engine Streaming State & JS Host Bindings (`EventSource` + `WebSocket`)
// ===========================================================================

pub const EventSourceRouteSpec = struct {
    url: []const u8,
    status: u16 = 200,
    initial_chunk: []const u8 = "",
};

const EventSourceRoute = struct {
    url: []u8,
    status: u16,
    initial_chunk: []u8,

    fn deinit(self: *EventSourceRoute, allocator: std.mem.Allocator) void {
        allocator.free(self.url);
        allocator.free(self.initial_chunk);
    }
};

pub const WebSocketRouteSpec = struct {
    url: []const u8,
    subprotocol: []const u8 = "",
    auto_open: bool = true,
    reject_handshake: bool = false,
};

const WebSocketRoute = struct {
    url: []u8,
    subprotocol: []u8,
    auto_open: bool,
    reject_handshake: bool,

    fn deinit(self: *WebSocketRoute, allocator: std.mem.Allocator) void {
        allocator.free(self.url);
        allocator.free(self.subprotocol);
    }
};

const StreamListener = struct {
    in_use: bool = false,
    event_type: []u8 = &.{},
    callback: Value = .undefined,
};

const EventSourceSlot = struct {
    in_use: bool = false,
    id: u32 = 0,
    url: []u8 = &.{},
    ready_state: u8 = 0, // 0=CONNECTING, 1=OPEN, 2=CLOSED
    with_credentials: bool = false,
    blocked: bool = false,
    parser: SseParser = undefined,
    js_obj: ?*JsObject = null,
    listeners: [max_stream_listeners]StreamListener = @splat(.{}),

    fn deinit(self: *EventSourceSlot, allocator: std.mem.Allocator) void {
        if (!self.in_use) return;
        allocator.free(self.url);
        self.parser.deinit();
        for (&self.listeners) |*l| {
            if (l.in_use and l.event_type.len > 0) allocator.free(l.event_type);
            l.* = .{};
        }
        self.* = .{};
    }
};

pub const WsSentRecord = struct {
    ws_id: u32,
    opcode: WsOpcode,
    payload: []u8,
    wire_frame: []u8,

    pub fn deinit(self: *WsSentRecord, allocator: std.mem.Allocator) void {
        allocator.free(self.payload);
        allocator.free(self.wire_frame);
    }
};

const WebSocketSlot = struct {
    in_use: bool = false,
    id: u32 = 0,
    url: []u8 = &.{},
    protocol: []u8 = &.{},
    client_key: [24]u8 = @splat('A'),
    ready_state: WsReadyState = .connecting,
    blocked: bool = false,
    js_obj: ?*JsObject = null,
    listeners: [max_stream_listeners]StreamListener = @splat(.{}),

    fn deinit(self: *WebSocketSlot, allocator: std.mem.Allocator) void {
        if (!self.in_use) return;
        allocator.free(self.url);
        allocator.free(self.protocol);
        for (&self.listeners) |*l| {
            if (l.in_use and l.event_type.len > 0) allocator.free(l.event_type);
            l.* = .{};
        }
        self.* = .{};
    }
};

pub const StreamingState = struct {
    allocator: std.mem.Allocator,
    es_routes: std.ArrayList(EventSourceRoute) = .empty,
    ws_routes: std.ArrayList(WebSocketRoute) = .empty,
    es_slots: [max_event_sources]EventSourceSlot = @splat(.{}),
    ws_slots: [max_websockets]WebSocketSlot = @splat(.{}),
    ws_sent: std.ArrayList(WsSentRecord) = .empty,
    next_es_id: u32 = 1,
    next_ws_id: u32 = 1,
    es_proto: ?*JsObject = null,
    ws_proto: ?*JsObject = null,

    pub fn init(allocator: std.mem.Allocator) StreamingState {
        return .{ .allocator = allocator };
    }

    pub fn clearRuntime(self: *StreamingState) void {
        for (&self.es_slots) |*s| s.deinit(self.allocator);
        for (&self.ws_slots) |*s| s.deinit(self.allocator);
        self.es_proto = null;
        self.ws_proto = null;
    }

    pub fn clearSentFrames(self: *StreamingState) void {
        for (self.ws_sent.items) |*r| r.deinit(self.allocator);
        self.ws_sent.clearRetainingCapacity();
    }

    pub fn deinit(self: *StreamingState) void {
        self.clearRuntime();
        self.clearSentFrames();
        self.ws_sent.deinit(self.allocator);
        for (self.es_routes.items) |*r| r.deinit(self.allocator);
        self.es_routes.deinit(self.allocator);
        for (self.ws_routes.items) |*r| r.deinit(self.allocator);
        self.ws_routes.deinit(self.allocator);
    }

    pub fn addEventSourceRoute(self: *StreamingState, spec: EventSourceRouteSpec) !void {
        for (self.es_routes.items) |*r| {
            if (std.mem.eql(u8, r.url, spec.url)) {
                const new_chunk = try self.allocator.dupe(u8, spec.initial_chunk);
                self.allocator.free(r.initial_chunk);
                r.initial_chunk = new_chunk;
                r.status = spec.status;
                return;
            }
        }
        if (self.es_routes.items.len >= max_event_source_routes) return error.RouteLimitExceeded;
        const u_dup = try self.allocator.dupe(u8, spec.url);
        errdefer self.allocator.free(u_dup);
        const c_dup = try self.allocator.dupe(u8, spec.initial_chunk);
        errdefer self.allocator.free(c_dup);
        try self.es_routes.append(self.allocator, .{
            .url = u_dup,
            .status = spec.status,
            .initial_chunk = c_dup,
        });
    }

    pub fn addWebSocketRoute(self: *StreamingState, spec: WebSocketRouteSpec) !void {
        for (self.ws_routes.items) |*r| {
            if (std.mem.eql(u8, r.url, spec.url)) {
                const new_proto = try self.allocator.dupe(u8, spec.subprotocol);
                self.allocator.free(r.subprotocol);
                r.subprotocol = new_proto;
                r.auto_open = spec.auto_open;
                r.reject_handshake = spec.reject_handshake;
                return;
            }
        }
        if (self.ws_routes.items.len >= max_websocket_routes) return error.RouteLimitExceeded;
        const u_dup = try self.allocator.dupe(u8, spec.url);
        errdefer self.allocator.free(u_dup);
        const p_dup = try self.allocator.dupe(u8, spec.subprotocol);
        errdefer self.allocator.free(p_dup);
        try self.ws_routes.append(self.allocator, .{
            .url = u_dup,
            .subprotocol = p_dup,
            .auto_open = spec.auto_open,
            .reject_handshake = spec.reject_handshake,
        });
    }

    pub fn findEventSourceById(self: *StreamingState, id: u32) ?*EventSourceSlot {
        for (&self.es_slots) |*s| {
            if (s.in_use and s.id == id) return s;
        }
        return null;
    }

    pub fn findEventSourceByUrl(self: *StreamingState, url: []const u8) ?*EventSourceSlot {
        for (&self.es_slots) |*s| {
            if (s.in_use and std.mem.eql(u8, s.url, url)) return s;
        }
        return null;
    }

    pub fn findWebSocketById(self: *StreamingState, id: u32) ?*WebSocketSlot {
        for (&self.ws_slots) |*s| {
            if (s.in_use and s.id == id) return s;
        }
        return null;
    }

    pub fn findWebSocketByUrl(self: *StreamingState, url: []const u8) ?*WebSocketSlot {
        for (&self.ws_slots) |*s| {
            if (s.in_use and std.mem.eql(u8, s.url, url)) return s;
        }
        return null;
    }

    pub fn sentFrames(self: *const StreamingState) []const WsSentRecord {
        return self.ws_sent.items;
    }
};

pub const StreamingHost = struct {
    allocator: std.mem.Allocator,
    js: *js_v2.Engine,
    state: *StreamingState,
    current_origin: *storage_v2.Origin,
    current_url: *[]u8,
    epoch_s: *i64,
    timers: *timers_mod.TimerQueue,
    devtools: *devtools_mod.DevToolsBridge,
    csp: *?storage_v2.policy.CspList,
    report_exception_ctx: ?*anyopaque = null,
    report_exception_fn: ?*const fn (?*anyopaque, anyerror) anyerror!void = null,
    failures: guard.FailureSink = .{},

    pub fn init(
        allocator: std.mem.Allocator,
        js: *js_v2.Engine,
        state: *StreamingState,
        current_origin: *storage_v2.Origin,
        current_url: *[]u8,
        epoch_s: *i64,
        timers: *timers_mod.TimerQueue,
        devtools: *devtools_mod.DevToolsBridge,
        csp: *?storage_v2.policy.CspList,
    ) StreamingHost {
        return .{
            .allocator = allocator,
            .js = js,
            .state = state,
            .current_origin = current_origin,
            .current_url = current_url,
            .epoch_s = epoch_s,
            .timers = timers,
            .devtools = devtools,
            .csp = csp,
        };
    }

    /// Whether `connect-src` lets the page connect to `raw_url`.
    fn mayConnect(self: *StreamingHost, raw_url: []const u8) !bool {
        const csp = if (self.csp.*) |*c| c else return true;
        const url = try security_mod.resolveUrlAlloc(self.allocator, self.current_url.*, raw_url);
        defer self.allocator.free(url);
        if (try csp.enforce(.connect_src, self.current_origin, url, null, null)) return true;
        try self.devtools.noteCspViolation(self.epoch_s.*, self.timers.now_ms, .connect_src, url);
        return false;
    }

    /// Logs an uncaught exception of the page. Returns every other error.
    fn reportException(self: *StreamingHost, err: anyerror) !void {
        const f = self.report_exception_fn orelse return err;
        try f(self.report_exception_ctx, err);
    }
};

fn vmFromOpaque(p: *anyopaque) *Vm {
    return @ptrCast(@alignCast(p));
}

fn hostFromCtx(ctx: ?*anyopaque) *StreamingHost {
    return @ptrCast(@alignCast(ctx.?));
}

fn addHostMethod(vm: *Vm, obj: *JsObject, name: []const u8, host: *StreamingHost, comptime func: js_v2.NativeFnPtr) !void {
    const fn_obj = try vm.heap.newNativeFn(name, guard.guarded(StreamingHost, func), host);
    try obj.set(vm.heap.alloc(), name, .{ .native_fn = fn_obj });
}

pub fn installApis(host: *StreamingHost, win_obj: *JsObject) !void {
    const vm = &host.js.inner;
    const ha = vm.heap.alloc();

    // EventSource prototype & constructor
    const es_proto = try vm.heap.newObject(vm.object_proto);
    try addHostMethod(vm, es_proto, "close", host, jsEsClose);
    try addHostMethod(vm, es_proto, "addEventListener", host, jsEsAddEventListener);
    try addHostMethod(vm, es_proto, "removeEventListener", host, jsEsRemoveEventListener);
    try es_proto.set(ha, "CONNECTING", .{ .number = 0 });
    try es_proto.set(ha, "OPEN", .{ .number = 1 });
    try es_proto.set(ha, "CLOSED", .{ .number = 2 });
    host.state.es_proto = es_proto;

    const es_ctor = try vm.heap.newNativeFn("EventSource", guard.guarded(StreamingHost, jsEsCtor), host);
    try vm.setGlobal("EventSource", .{ .native_fn = es_ctor });
    try win_obj.set(ha, "EventSource", .{ .native_fn = es_ctor });

    // WebSocket prototype & constructor
    const ws_proto = try vm.heap.newObject(vm.object_proto);
    try addHostMethod(vm, ws_proto, "send", host, jsWsSend);
    try addHostMethod(vm, ws_proto, "close", host, jsWsClose);
    try addHostMethod(vm, ws_proto, "addEventListener", host, jsWsAddEventListener);
    try addHostMethod(vm, ws_proto, "removeEventListener", host, jsWsRemoveEventListener);
    try ws_proto.set(ha, "CONNECTING", .{ .number = 0 });
    try ws_proto.set(ha, "OPEN", .{ .number = 1 });
    try ws_proto.set(ha, "CLOSING", .{ .number = 2 });
    try ws_proto.set(ha, "CLOSED", .{ .number = 3 });
    host.state.ws_proto = ws_proto;

    const ws_ctor = try vm.heap.newNativeFn("WebSocket", guard.guarded(StreamingHost, jsWsCtor), host);
    try vm.setGlobal("WebSocket", .{ .native_fn = ws_ctor });
    try win_obj.set(ha, "WebSocket", .{ .native_fn = ws_ctor });
}

fn fireListenersAndProp(
    host: *StreamingHost,
    target_obj: *JsObject,
    listeners: *[max_stream_listeners]StreamListener,
    event_type: []const u8,
    on_prop: ?[]const u8,
    evt_obj: *JsObject,
) !void {
    const vm = &host.js.inner;
    if (on_prop) |prop| {
        if (target_obj.getOwn(prop)) |cb| {
            if (cb == .function or cb == .native_fn) {
                _ = vm.callValue(cb, .{ .object = target_obj }, &.{.{ .object = evt_obj }}) catch |err| try host.reportException(err);
            }
        }
    }
    for (listeners) |l| {
        if (l.in_use and std.mem.eql(u8, l.event_type, event_type)) {
            _ = vm.callValue(l.callback, .{ .object = target_obj }, &.{.{ .object = evt_obj }}) catch |err| try host.reportException(err);
        }
    }
}

pub fn pushEventSourceChunk(host: *StreamingHost, url_or_id_slot: *EventSourceSlot, chunk: []const u8) !usize {
    if (!url_or_id_slot.in_use or url_or_id_slot.blocked or url_or_id_slot.ready_state == 2) return 0;
    const vm = &host.js.inner;
    const ha = vm.heap.alloc();

    var events: std.ArrayList(SseEvent) = .empty;
    defer {
        for (events.items) |*e| e.deinit(host.allocator);
        events.deinit(host.allocator);
    }
    try url_or_id_slot.parser.feed(chunk, &events);

    const obj = url_or_id_slot.js_obj orelse return events.items.len;
    if (url_or_id_slot.ready_state == 0) {
        url_or_id_slot.ready_state = 1;
        try obj.set(ha, "readyState", .{ .number = 1 });
        const open_evt = try vm.heap.newObject(vm.object_proto);
        try open_evt.set(ha, "type", .{ .string = try vm.heap.newString("open") });
        try fireListenersAndProp(host, obj, &url_or_id_slot.listeners, "open", "onopen", open_evt);
    }

    const origin_str = try host.current_origin.serialize(host.allocator);
    defer host.allocator.free(origin_str);

    for (events.items) |ev| {
        if (url_or_id_slot.ready_state == 2) break;
        const msg_evt = try vm.heap.newObject(vm.object_proto);
        try msg_evt.set(ha, "type", .{ .string = try vm.heap.newString(ev.event_type) });
        try msg_evt.set(ha, "data", .{ .string = try vm.heap.newString(ev.data) });
        try msg_evt.set(ha, "lastEventId", .{ .string = try vm.heap.newString(ev.last_event_id) });
        try msg_evt.set(ha, "origin", .{ .string = try vm.heap.newString(origin_str) });
        const prop: ?[]const u8 = if (std.mem.eql(u8, ev.event_type, "message")) "onmessage" else null;
        try fireListenersAndProp(host, obj, &url_or_id_slot.listeners, ev.event_type, prop, msg_evt);
    }
    return events.items.len;
}

fn jsEsCtor(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    if (args.len == 0) return vm.throwJsError("TypeError", "EventSource requires a URL");
    const raw_url = (try vm.valueToString(args[0])).bytes;

    var with_creds = false;
    if (args.len > 1 and args[1] == .object) {
        if (args[1].object.get("withCredentials")) |wc| with_creds = wc.isTruthy();
    }

    var slot_opt: ?*EventSourceSlot = null;
    for (&host.state.es_slots) |*s| {
        if (!s.in_use) {
            slot_opt = s;
            break;
        }
    }
    const slot = slot_opt orelse return vm.throwJsError("QuotaExceededError", "EventSource limit exceeded");
    const allowed = try host.mayConnect(raw_url);

    const url_dup = try host.allocator.dupe(u8, raw_url);
    errdefer host.allocator.free(url_dup);

    const id = host.state.next_es_id;
    host.state.next_es_id +%= 1;
    if (host.state.next_es_id == 0) host.state.next_es_id = 1;

    const ha = vm.heap.alloc();
    const obj = try vm.heap.newObject(host.state.es_proto orelse vm.object_proto);
    try obj.set(ha, "__zbe_es_id", .{ .number = @floatFromInt(id) });
    try obj.set(ha, "url", .{ .string = try vm.heap.newString(raw_url) });
    try obj.set(ha, "withCredentials", .{ .bool_val = with_creds });
    try obj.set(ha, "readyState", .{ .number = 0 });
    try obj.set(ha, "onopen", .null_val);
    try obj.set(ha, "onmessage", .null_val);
    try obj.set(ha, "onerror", .null_val);

    if (allowed) {
        try host.devtools.trace.record(host.epoch_s.*, host.timers.now_ms, .network, "EventSource.open", raw_url);
    }

    // Schedule microtask to open matched route (so caller can attach onopen/onmessage first).
    const p = try vm.heap.newPromise();
    const runner = try vm.heap.newNativeFn("__zbe_es_connect", jsEsConnectMicrotask, host);
    try vm.enqueueMicrotask(.{
        .reaction = .{
            .kind = .then,
            .on_fulfilled = .{ .native_fn = runner },
            .on_rejected = .undefined,
            .next_promise = p,
        },
        .fulfilled = true,
        .arg = .{ .number = @floatFromInt(id) },
    });

    // Last, so that no failure leaves a slot behind that nothing will open or fail.
    slot.* = .{
        .in_use = true,
        .id = id,
        .url = url_dup,
        .ready_state = 0,
        .with_credentials = with_creds,
        .blocked = !allowed,
        .parser = SseParser.init(host.allocator, .{}),
        .js_obj = obj,
    };
    return .{ .object = obj };
}

fn jsEsConnectMicrotask(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    if (args.len == 0 or args[0] != .number) return .undefined;
    const id: u32 = @intFromFloat(args[0].number);
    const slot = host.state.findEventSourceById(id) orelse return .undefined;
    if (slot.ready_state == 2) return .undefined;
    const obj = slot.js_obj orelse return .undefined;
    const ha = vm.heap.alloc();

    if (slot.blocked) {
        try failEventSource(host, slot, obj);
        return .undefined;
    }
    for (host.state.es_routes.items) |r| {
        if (std.mem.eql(u8, r.url, slot.url)) {
            if (r.status != 200) {
                try failEventSource(host, slot, obj);
                return .undefined;
            }
            slot.ready_state = 1;
            try obj.set(ha, "readyState", .{ .number = 1 });
            const open_evt = try vm.heap.newObject(vm.object_proto);
            try open_evt.set(ha, "type", .{ .string = try vm.heap.newString("open") });
            try fireListenersAndProp(host, obj, &slot.listeners, "open", "onopen", open_evt);
            if (r.initial_chunk.len > 0) {
                _ = try pushEventSourceChunk(host, slot, r.initial_chunk);
            }
            return .undefined;
        }
    }
    return .undefined;
}

fn failEventSource(host: *StreamingHost, slot: *EventSourceSlot, obj: *JsObject) !void {
    const vm = &host.js.inner;
    const ha = vm.heap.alloc();
    slot.ready_state = 2;
    try obj.set(ha, "readyState", .{ .number = 2 });
    const err_evt = try vm.heap.newObject(vm.object_proto);
    try err_evt.set(ha, "type", .{ .string = try vm.heap.newString("error") });
    try fireListenersAndProp(host, obj, &slot.listeners, "error", "onerror", err_evt);
}

fn jsEsClose(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    if (this_val != .object) return .undefined;
    const id_v = this_val.object.getOwn("__zbe_es_id") orelse return .undefined;
    if (id_v != .number) return .undefined;
    if (host.state.findEventSourceById(@intFromFloat(id_v.number))) |slot| {
        slot.ready_state = 2;
        try this_val.object.set(vm.heap.alloc(), "readyState", .{ .number = 2 });
    }
    return .undefined;
}

fn addStreamListener(
    allocator: std.mem.Allocator,
    listeners: *[max_stream_listeners]StreamListener,
    event_type: []const u8,
    cb: Value,
) !void {
    for (listeners) |*l| {
        if (!l.in_use) {
            const dup = try allocator.dupe(u8, event_type);
            l.* = .{
                .in_use = true,
                .event_type = dup,
                .callback = cb,
            };
            return;
        }
    }
}

fn removeStreamListener(
    allocator: std.mem.Allocator,
    listeners: *[max_stream_listeners]StreamListener,
    event_type: []const u8,
    cb: Value,
) void {
    for (listeners) |*l| {
        if (l.in_use and std.mem.eql(u8, l.event_type, event_type) and l.callback.strictEquals(cb)) {
            if (l.event_type.len > 0) allocator.free(l.event_type);
            l.* = .{};
            return;
        }
    }
}

fn jsEsAddEventListener(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    if (this_val != .object or args.len < 2) return .undefined;
    if (args[1] != .function and args[1] != .native_fn) return .undefined;
    const id_v = this_val.object.getOwn("__zbe_es_id") orelse return .undefined;
    if (id_v != .number) return .undefined;
    const slot = host.state.findEventSourceById(@intFromFloat(id_v.number)) orelse return .undefined;
    const etype = (try vm.valueToString(args[0])).bytes;
    try addStreamListener(host.allocator, &slot.listeners, etype, args[1]);
    return .undefined;
}

fn jsEsRemoveEventListener(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    if (this_val != .object or args.len < 2) return .undefined;
    const id_v = this_val.object.getOwn("__zbe_es_id") orelse return .undefined;
    if (id_v != .number) return .undefined;
    const slot = host.state.findEventSourceById(@intFromFloat(id_v.number)) orelse return .undefined;
    const etype = (try vm.valueToString(args[0])).bytes;
    removeStreamListener(host.allocator, &slot.listeners, etype, args[1]);
    return .undefined;
}

// ===========================================================================
// WebSocket JS Bindings & Frame Delivery
// ===========================================================================

fn isValidWsUrl(raw: []const u8) bool {
    return std.mem.startsWith(u8, raw, "ws://") or std.mem.startsWith(u8, raw, "wss://");
}

fn jsWsCtor(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    if (args.len == 0) return vm.throwJsError("TypeError", "WebSocket requires a URL");
    const raw_url = (try vm.valueToString(args[0])).bytes;
    if (!isValidWsUrl(raw_url)) {
        return vm.throwJsError("SyntaxError", "WebSocket URL must use ws:// or wss:// scheme");
    }

    var slot_opt: ?*WebSocketSlot = null;
    for (&host.state.ws_slots) |*s| {
        if (!s.in_use) {
            slot_opt = s;
            break;
        }
    }
    const slot = slot_opt orelse return vm.throwJsError("QuotaExceededError", "WebSocket limit exceeded");
    const allowed = try host.mayConnect(raw_url);

    const url_dup = try host.allocator.dupe(u8, raw_url);
    errdefer host.allocator.free(url_dup);
    const proto_dup = try host.allocator.dupe(u8, "");
    errdefer host.allocator.free(proto_dup);

    const id = host.state.next_ws_id;
    host.state.next_ws_id +%= 1;
    if (host.state.next_ws_id == 0) host.state.next_ws_id = 1;

    // Deterministic 16-byte nonce -> 24-byte Base64 client key for RFC 6455 handshake
    var nonce: [16]u8 = undefined;
    for (&nonce, 0..) |*b, idx| {
        b.* = @truncate((id *% 31 +% idx *% 17) ^ 0x5A);
    }
    var key_buf: [24]u8 = undefined;
    _ = std.base64.standard.Encoder.encode(&key_buf, &nonce);

    const ha = vm.heap.alloc();
    const obj = try vm.heap.newObject(host.state.ws_proto orelse vm.object_proto);
    try obj.set(ha, "__zbe_ws_id", .{ .number = @floatFromInt(id) });
    try obj.set(ha, "url", .{ .string = try vm.heap.newString(raw_url) });
    try obj.set(ha, "protocol", .{ .string = try vm.heap.newString("") });
    try obj.set(ha, "readyState", .{ .number = if (allowed) 0 else 3 });
    try obj.set(ha, "bufferedAmount", .{ .number = 0 });
    try obj.set(ha, "onopen", .null_val);
    try obj.set(ha, "onmessage", .null_val);
    try obj.set(ha, "onerror", .null_val);
    try obj.set(ha, "onclose", .null_val);

    if (allowed) {
        try host.devtools.trace.record(host.epoch_s.*, host.timers.now_ms, .network, "WebSocket.connect", raw_url);
    }

    // Schedule microtask to run mock route handshake (so caller can attach handlers first).
    const p = try vm.heap.newPromise();
    const runner = try vm.heap.newNativeFn("__zbe_ws_connect", jsWsConnectMicrotask, host);
    try vm.enqueueMicrotask(.{
        .reaction = .{
            .kind = .then,
            .on_fulfilled = .{ .native_fn = runner },
            .on_rejected = .undefined,
            .next_promise = p,
        },
        .fulfilled = true,
        .arg = .{ .number = @floatFromInt(id) },
    });

    // Last, as for an EventSource.
    slot.* = .{
        .in_use = true,
        .id = id,
        .url = url_dup,
        .protocol = proto_dup,
        .client_key = key_buf,
        .ready_state = if (allowed) .connecting else .closed,
        .blocked = !allowed,
        .js_obj = obj,
    };
    return .{ .object = obj };
}

fn jsWsConnectMicrotask(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    if (args.len == 0 or args[0] != .number) return .undefined;
    const id: u32 = @intFromFloat(args[0].number);
    const slot = host.state.findWebSocketById(id) orelse return .undefined;
    const obj = slot.js_obj orelse return .undefined;
    const ha = vm.heap.alloc();
    if (slot.blocked) {
        // As in Chrome, a socket that the policy blocked gets no `close`.
        const err_evt = try vm.heap.newObject(vm.object_proto);
        try err_evt.set(ha, "type", .{ .string = try vm.heap.newString("error") });
        try fireListenersAndProp(host, obj, &slot.listeners, "error", "onerror", err_evt);
        return .undefined;
    }
    if (slot.ready_state != .connecting) return .undefined;

    for (host.state.ws_routes.items) |r| {
        if (std.mem.eql(u8, r.url, slot.url)) {
            if (r.reject_handshake) {
                slot.ready_state = .closed;
                try obj.set(ha, "readyState", .{ .number = 3 });
                const err_evt = try vm.heap.newObject(vm.object_proto);
                try err_evt.set(ha, "type", .{ .string = try vm.heap.newString("error") });
                try fireListenersAndProp(host, obj, &slot.listeners, "error", "onerror", err_evt);
                const close_evt = try vm.heap.newObject(vm.object_proto);
                try close_evt.set(ha, "type", .{ .string = try vm.heap.newString("close") });
                try close_evt.set(ha, "code", .{ .number = 1006 });
                try close_evt.set(ha, "reason", .{ .string = try vm.heap.newString("Handshake rejected") });
                try close_evt.set(ha, "wasClean", .{ .bool_val = false });
                try fireListenersAndProp(host, obj, &slot.listeners, "close", "onclose", close_evt);
                return .undefined;
            }
            if (r.auto_open) {
                // Verify RFC 6455 handshake accept computation
                const accept = try computeWebSocketAccept(&slot.client_key);
                std.debug.assert(verifyWebSocketAccept(&slot.client_key, &accept));
                const new_proto = try host.allocator.dupe(u8, r.subprotocol);
                host.allocator.free(slot.protocol);
                slot.protocol = new_proto;
                slot.ready_state = .open;
                try obj.set(ha, "protocol", .{ .string = try vm.heap.newString(slot.protocol) });
                try obj.set(ha, "readyState", .{ .number = 1 });
                const open_evt = try vm.heap.newObject(vm.object_proto);
                try open_evt.set(ha, "type", .{ .string = try vm.heap.newString("open") });
                try fireListenersAndProp(host, obj, &slot.listeners, "open", "onopen", open_evt);
            }
            return .undefined;
        }
    }
    return .undefined;
}

fn recordOutboundFrame(host: *StreamingHost, ws_id: u32, opcode: WsOpcode, payload: []const u8) !void {
    if (host.state.ws_sent.items.len >= max_ws_sent_frames) return;
    // Client-to-server frames are always masked per RFC 6455 Section 5.1.
    const mask_key = [4]u8{
        @truncate(ws_id ^ 0x13),
        @truncate((ws_id >> 8) ^ 0x37),
        @truncate(payload.len ^ 0x55),
        0xA5,
    };
    const wire = try encodeWsFrameAlloc(host.allocator, opcode, true, payload, mask_key, default_max_ws_frame_bytes);
    errdefer host.allocator.free(wire);
    const p_dup = try host.allocator.dupe(u8, payload);
    errdefer host.allocator.free(p_dup);
    try host.state.ws_sent.append(host.allocator, .{
        .ws_id = ws_id,
        .opcode = opcode,
        .payload = p_dup,
        .wire_frame = wire,
    });
}

fn jsWsSend(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    if (this_val != .object) return vm.throwJsError("TypeError", "Invalid WebSocket receiver");
    const id_v = this_val.object.getOwn("__zbe_ws_id") orelse return vm.throwJsError("InvalidStateError", "Invalid WebSocket");
    if (id_v != .number) return vm.throwJsError("InvalidStateError", "Invalid WebSocket");
    const slot = host.state.findWebSocketById(@intFromFloat(id_v.number)) orelse {
        return vm.throwJsError("InvalidStateError", "WebSocket not found");
    };
    if (slot.ready_state != .open) {
        return vm.throwJsError("InvalidStateError", "WebSocket is not open");
    }
    const payload = if (args.len > 0) (try vm.valueToString(args[0])).bytes else "";
    if (payload.len > default_max_ws_frame_bytes) {
        return vm.throwJsError("RangeError", "WebSocket payload exceeds limit");
    }
    try recordOutboundFrame(host, slot.id, .text, payload);
    return .undefined;
}

fn jsWsClose(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    if (this_val != .object) return .undefined;
    const id_v = this_val.object.getOwn("__zbe_ws_id") orelse return .undefined;
    if (id_v != .number) return .undefined;
    const slot = host.state.findWebSocketById(@intFromFloat(id_v.number)) orelse return .undefined;
    if (slot.ready_state == .closed) return .undefined;

    var code: u16 = 1000;
    if (args.len > 0 and args[0] != .undefined) {
        const cf = args[0].toNumber();
        if (!std.math.isFinite(cf) or (cf != 1000 and (cf < 3000 or cf > 4999))) {
            return vm.throwJsError("InvalidAccessError", "Invalid WebSocket close code");
        }
        code = @intFromFloat(cf);
    }
    const reason = if (args.len > 1 and args[1] != .undefined) (try vm.valueToString(args[1])).bytes else "";
    if (reason.len > 123) {
        return vm.throwJsError("SyntaxError", "WebSocket close reason exceeds 123 bytes");
    }

    var close_payload: [125]u8 = undefined;
    std.mem.writeInt(u16, close_payload[0..2], code, .big);
    @memcpy(close_payload[2 .. 2 + reason.len], reason);
    try recordOutboundFrame(host, slot.id, .close, close_payload[0 .. 2 + reason.len]);

    slot.ready_state = .closed;
    const ha = vm.heap.alloc();
    try this_val.object.set(ha, "readyState", .{ .number = 3 });
    const close_evt = try vm.heap.newObject(vm.object_proto);
    try close_evt.set(ha, "type", .{ .string = try vm.heap.newString("close") });
    try close_evt.set(ha, "code", .{ .number = @floatFromInt(code) });
    try close_evt.set(ha, "reason", .{ .string = try vm.heap.newString(reason) });
    try close_evt.set(ha, "wasClean", .{ .bool_val = true });
    try fireListenersAndProp(host, this_val.object, &slot.listeners, "close", "onclose", close_evt);
    return .undefined;
}

fn jsWsAddEventListener(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    if (this_val != .object or args.len < 2) return .undefined;
    if (args[1] != .function and args[1] != .native_fn) return .undefined;
    const id_v = this_val.object.getOwn("__zbe_ws_id") orelse return .undefined;
    if (id_v != .number) return .undefined;
    const slot = host.state.findWebSocketById(@intFromFloat(id_v.number)) orelse return .undefined;
    const etype = (try vm.valueToString(args[0])).bytes;
    try addStreamListener(host.allocator, &slot.listeners, etype, args[1]);
    return .undefined;
}

fn jsWsRemoveEventListener(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    if (this_val != .object or args.len < 2) return .undefined;
    const id_v = this_val.object.getOwn("__zbe_ws_id") orelse return .undefined;
    if (id_v != .number) return .undefined;
    const slot = host.state.findWebSocketById(@intFromFloat(id_v.number)) orelse return .undefined;
    const etype = (try vm.valueToString(args[0])).bytes;
    removeStreamListener(host.allocator, &slot.listeners, etype, args[1]);
    return .undefined;
}

/// Delivers an encoded RFC 6455 server frame into an open WebSocket slot. Any other slot ignores it.
/// Automatically answers `ping` with a masked `pong` frame and handles `close` frames.
pub fn deliverWebSocketWireFrame(host: *StreamingHost, slot: *WebSocketSlot, wire: []const u8) !void {
    if (!slot.in_use or slot.ready_state != .open) return;
    var decoded = try decodeWsFrameAlloc(host.allocator, wire, default_max_ws_frame_bytes);
    defer decoded.frame.deinit(host.allocator);

    const vm = &host.js.inner;
    const ha = vm.heap.alloc();
    const obj = slot.js_obj orelse return;

    switch (decoded.frame.opcode) {
        .text, .binary => {
            const msg_evt = try vm.heap.newObject(vm.object_proto);
            try msg_evt.set(ha, "type", .{ .string = try vm.heap.newString("message") });
            try msg_evt.set(ha, "data", .{ .string = try vm.heap.newString(decoded.frame.payload) });
            try fireListenersAndProp(host, obj, &slot.listeners, "message", "onmessage", msg_evt);
        },
        .ping => {
            try recordOutboundFrame(host, slot.id, .pong, decoded.frame.payload);
        },
        .pong, .continuation => {},
        .close => {
            var code: u16 = 1005;
            var reason: []const u8 = "";
            if (decoded.frame.payload.len >= 2) {
                code = std.mem.readInt(u16, decoded.frame.payload[0..2], .big);
                reason = decoded.frame.payload[2..];
            }
            slot.ready_state = .closed;
            try obj.set(ha, "readyState", .{ .number = 3 });
            const close_evt = try vm.heap.newObject(vm.object_proto);
            try close_evt.set(ha, "type", .{ .string = try vm.heap.newString("close") });
            try close_evt.set(ha, "code", .{ .number = @floatFromInt(code) });
            try close_evt.set(ha, "reason", .{ .string = try vm.heap.newString(reason) });
            try close_evt.set(ha, "wasClean", .{ .bool_val = true });
            try fireListenersAndProp(host, obj, &slot.listeners, "close", "onclose", close_evt);
        },
    }
}
