const engine_mod = @import("../engine.zig");
const streaming_mod = @import("../streaming.zig");

const BrowserEngine = engine_mod.BrowserEngine;

pub fn addEventSourceRoute(self: *BrowserEngine, spec: streaming_mod.EventSourceRouteSpec) !void {
    try self.state.streaming.addEventSourceRoute(spec);
}

pub fn pushEventSourceChunk(self: *BrowserEngine, url: []const u8, chunk: []const u8) !usize {
    const st = self.state;
    const id = (st.streaming.findEventSourceByUrl(url) orelse return 0).id;
    if (st.bridge.streaming_host) |*sth| {
        try finishScript(self);
        // The scripts may have closed and dropped it, and another may have its slot.
        const n = if (st.streaming.findEventSourceById(id)) |slot| try streaming_mod.pushEventSourceChunk(sth, slot, chunk) else 0;
        st.js.drainMicrotasks() catch |err| try self.noteScriptFailure("microtask", err);
        try st.bridge.syncWrappersToDom();
        try self.flushPendingNavigation();
        return n;
    }
    return 0;
}

/// Runs the microtasks that a script left behind when it threw, before the network brings more.
fn finishScript(self: *BrowserEngine) !void {
    const st = self.state;
    try st.bridge.syncWrappersToDom();
    st.js.resetInstructionCount();
    st.js.drainMicrotasks() catch |err| try self.noteScriptFailure("microtask", err);
    st.js.resetInstructionCount();
}

pub fn addWebSocketRoute(self: *BrowserEngine, spec: streaming_mod.WebSocketRouteSpec) !void {
    try self.state.streaming.addWebSocketRoute(spec);
}

pub fn deliverWebSocketFrame(self: *BrowserEngine, url: []const u8, wire: []const u8) !void {
    const st = self.state;
    const id = (st.streaming.findWebSocketByUrl(url) orelse return).id;
    if (st.bridge.streaming_host) |*sth| {
        try finishScript(self);
        if (st.streaming.findWebSocketById(id)) |slot| try streaming_mod.deliverWebSocketWireFrame(sth, slot, wire);
        st.js.drainMicrotasks() catch |err| try self.noteScriptFailure("microtask", err);
        try st.bridge.syncWrappersToDom();
        try self.flushPendingNavigation();
    }
}

pub fn deliverWebSocketText(self: *BrowserEngine, url: []const u8, text: []const u8) !void {
    const wire = try streaming_mod.encodeWsFrameAlloc(
        self.state.allocator,
        .text,
        true,
        text,
        null,
        streaming_mod.default_max_ws_frame_bytes,
    );
    defer self.state.allocator.free(wire);
    try self.deliverWebSocketFrame(url, wire);
}

pub fn wsSentFrames(self: *const BrowserEngine) []const streaming_mod.WsSentRecord {
    return self.state.streaming.sentFrames();
}

pub fn clearWsSentFrames(self: *BrowserEngine) void {
    self.state.streaming.clearSentFrames();
}
