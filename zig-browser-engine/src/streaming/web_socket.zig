const std = @import("std");
const js_mod = @import("js");
const body = @import("../fetch/body.zig");
const guard = @import("../guard.zig");
const host_mod = @import("host.zig");
const state_mod = @import("state.zig");
const ws_frame_mod = @import("ws_frame.zig");

const Value = js_mod.Value;
const StreamingHost = host_mod.StreamingHost;
const WebSocketSlot = state_mod.WebSocketSlot;
const WsOpcode = ws_frame_mod.WsOpcode;
const addHostMethod = host_mod.addHostMethod;
const addStreamListener = host_mod.addStreamListener;
const computeWebSocketAccept = ws_frame_mod.computeWebSocketAccept;
const decodeWsFrameAlloc = ws_frame_mod.decodeWsFrameAlloc;
const default_max_ws_frame_bytes = ws_frame_mod.default_max_ws_frame_bytes;
const encodeWsFrameAlloc = ws_frame_mod.encodeWsFrameAlloc;
const fireListenersAndProp = host_mod.fireListenersAndProp;
const hostFromCtx = host_mod.hostFromCtx;
const max_ws_sent_frames = state_mod.max_ws_sent_frames;
const removeStreamListener = host_mod.removeStreamListener;
const verifyWebSocketAccept = ws_frame_mod.verifyWebSocketAccept;
const vmFromOpaque = host_mod.vmFromOpaque;

pub fn install(host: *StreamingHost) !void {
    const vm = &host.js.inner;
    const ha = vm.heap.alloc();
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
}

fn isValidWsUrl(raw: []const u8) bool {
    return std.mem.startsWith(u8, raw, "ws://") or std.mem.startsWith(u8, raw, "wss://");
}

fn jsWsCtor(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    if (args.len == 0) return vm.throwJsError("TypeError", "WebSocket requires a URL");
    const raw_url = (try vm.toUsvString(args[0])).bytes;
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
    // There is no Blob, which would be the default.
    try obj.set(ha, "binaryType", .{ .string = try vm.heap.newString("arraybuffer") });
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
        // Once the page has been told, only script keeps the socket.
        defer slot.blocked = false;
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
    const data = if (args.len > 0) args[0] else .undefined;
    const binary = body.bufferBytes(data);
    const payload = binary orelse if (args.len > 0) (try vm.toUsvString(data)).bytes else "";
    if (payload.len > default_max_ws_frame_bytes) {
        return vm.throwJsError("RangeError", "WebSocket payload exceeds limit");
    }
    try recordOutboundFrame(host, slot.id, if (binary != null) .binary else .text, payload);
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
    const reason = if (args.len > 1 and args[1] != .undefined) (try vm.toUsvString(args[1])).bytes else "";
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
            const payload = decoded.frame.payload;
            try msg_evt.set(ha, "data", if (decoded.frame.opcode == .binary) try body.newBuffer(vm, payload) else .{ .string = try vm.decodeUtf8(payload) });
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
            try close_evt.set(ha, "reason", .{ .string = try vm.decodeUtf8(reason) });
            try close_evt.set(ha, "wasClean", .{ .bool_val = true });
            try fireListenersAndProp(host, obj, &slot.listeners, "close", "onclose", close_evt);
        },
    }
}
