const std = @import("std");
const js_mod = @import("js");
const sse_parser_mod = @import("sse_parser.zig");
const ws_frame_mod = @import("ws_frame.zig");

const Value = js_mod.Value;
const JsObject = js_mod.value.JsObject;
const SseParser = sse_parser_mod.SseParser;
const WsOpcode = ws_frame_mod.WsOpcode;

pub const max_event_sources: usize = 32;
pub const max_event_source_routes: usize = 64;
pub const max_stream_listeners: usize = 16;

pub const max_websockets: usize = 32;
pub const max_websocket_routes: usize = 64;
pub const max_ws_sent_frames: usize = 128;

pub const WsReadyState = enum(u8) {
    connecting = 0,
    open = 1,
    closing = 2,
    closed = 3,
};

pub const EventSourceRouteSpec = struct {
    url: []const u8,
    status: u16 = 200,
    initial_chunk: []const u8 = "",
};

const EventSourceRoute = struct {
    url: []u8,
    status: u16,
    initial_chunk: []u8,

    pub fn deinit(self: *EventSourceRoute, allocator: std.mem.Allocator) void {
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

    pub fn deinit(self: *WebSocketRoute, allocator: std.mem.Allocator) void {
        allocator.free(self.url);
        allocator.free(self.subprotocol);
    }
};

pub const StreamListener = struct {
    in_use: bool = false,
    event_type: []u8 = &.{},
    callback: Value = .undefined,
};

pub const EventSourceSlot = struct {
    in_use: bool = false,
    id: u32 = 0,
    url: []u8 = &.{},
    ready_state: u8 = 0, // 0=CONNECTING, 1=OPEN, 2=CLOSED
    with_credentials: bool = false,
    blocked: bool = false,
    parser: SseParser = undefined,
    js_obj: ?*JsObject = null,
    listeners: [max_stream_listeners]StreamListener = @splat(.{}),

    pub fn deinit(self: *EventSourceSlot, allocator: std.mem.Allocator) void {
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

pub const WebSocketSlot = struct {
    in_use: bool = false,
    id: u32 = 0,
    url: []u8 = &.{},
    protocol: []u8 = &.{},
    client_key: [24]u8 = @splat('A'),
    ready_state: WsReadyState = .connecting,
    blocked: bool = false,
    js_obj: ?*JsObject = null,
    listeners: [max_stream_listeners]StreamListener = @splat(.{}),

    pub fn deinit(self: *WebSocketSlot, allocator: std.mem.Allocator) void {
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
    /// That of the page, for a frame. The routes are there.
    page: ?*StreamingState = null,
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

    pub fn withRoutes(self: *StreamingState) *StreamingState {
        return self.page orelse self;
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
