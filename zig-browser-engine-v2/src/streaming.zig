const js_v2 = @import("js_v2");
const event_source_mod = @import("streaming/event_source.zig");
const host_mod = @import("streaming/host.zig");
const sse_parser_mod = @import("streaming/sse_parser.zig");
const state_mod = @import("streaming/state.zig");
const web_socket_mod = @import("streaming/web_socket.zig");
const ws_frame_mod = @import("streaming/ws_frame.zig");

const JsObject = js_v2.value.JsObject;

pub const SseEvent = sse_parser_mod.SseEvent;
pub const SseParser = sse_parser_mod.SseParser;
pub const WsOpcode = ws_frame_mod.WsOpcode;
pub const WsSentRecord = state_mod.WsSentRecord;
pub const EventSourceRouteSpec = state_mod.EventSourceRouteSpec;
pub const WebSocketRouteSpec = state_mod.WebSocketRouteSpec;
pub const StreamingState = state_mod.StreamingState;
pub const StreamingHost = host_mod.StreamingHost;
pub const default_max_ws_frame_bytes = ws_frame_mod.default_max_ws_frame_bytes;
pub const computeWebSocketAccept = ws_frame_mod.computeWebSocketAccept;
pub const verifyWebSocketAccept = ws_frame_mod.verifyWebSocketAccept;
pub const encodeWsFrameAlloc = ws_frame_mod.encodeWsFrameAlloc;
pub const decodeWsFrameAlloc = ws_frame_mod.decodeWsFrameAlloc;
pub const pushEventSourceChunk = event_source_mod.pushEventSourceChunk;
pub const deliverWebSocketWireFrame = web_socket_mod.deliverWebSocketWireFrame;

const families = .{
    @import("streaming/event_source.zig"),
    @import("streaming/web_socket.zig"),
};

pub fn installApis(host: *StreamingHost, win_obj: *JsObject) !void {
    inline for (families) |family| try family.install(host, win_obj);
}
