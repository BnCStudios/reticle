const std = @import("std");

pub const ws_guid = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11";
pub const default_max_ws_frame_bytes: usize = 256 * 1024;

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
