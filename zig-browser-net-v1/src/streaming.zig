const std = @import("std");
const assert = std.debug.assert;
const http_wire = @import("http_wire.zig");

pub const SseError = error{
    LineTooLong,
    EventTooLarge,
    TooManyEvents,
    OutOfMemory,
};

pub const SseLimits = struct {
    max_line_bytes: usize = 8 * 1024,
    max_event_bytes: usize = 64 * 1024,
    max_event_type_bytes: usize = 128,
    max_last_event_id_bytes: usize = 256,
    max_events_per_feed: usize = 64,
};

pub const SseEvent = struct {
    event_type: []u8,
    data: []u8,
    last_event_id: []u8,
    retry_ms: ?u64,

    pub fn deinit(self: *SseEvent, allocator: std.mem.Allocator) void {
        if (self.event_type.len > 0) allocator.free(self.event_type);
        if (self.data.len > 0) allocator.free(self.data);
        if (self.last_event_id.len > 0) allocator.free(self.last_event_id);
        self.event_type = &.{};
        self.data = &.{};
        self.last_event_id = &.{};
    }
};

/// Bounded incremental WHATWG Server-Sent Events (`text/event-stream`) parser.
/// Handles UTF-8 BOM, `\r\n`/`\n`/`\r` line endings across arbitrary chunk boundaries,
/// comments, `event:`, `data:`, `id:` (rejecting NUL), and `retry:`.
pub const SseParser = struct {
    allocator: std.mem.Allocator,
    limits: SseLimits,
    line_buf: std.ArrayList(u8) = .empty,
    data_buf: std.ArrayList(u8) = .empty,
    event_type_buf: std.ArrayList(u8) = .empty,
    last_event_id_buf: std.ArrayList(u8) = .empty,
    retry_ms: ?u64 = null,
    has_data: bool = false,
    pending_cr: bool = false,
    started: bool = false,
    bom_buf: [3]u8 = undefined,
    bom_len: u8 = 0,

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
        self.last_event_id_buf.deinit(self.allocator);
    }

    pub fn lastEventId(self: *const SseParser) []const u8 {
        return self.last_event_id_buf.items;
    }

    /// Feeds raw wire bytes and appends any completed events to `out_events`.
    pub fn feed(self: *SseParser, chunk: []const u8, out_events: *std.ArrayList(SseEvent)) SseError!void {
        var emitted_this_feed: usize = 0;
        var input = chunk;

        // Strip optional UTF-8 BOM at the very start of the stream.
        if (!self.started) {
            while (input.len > 0 and self.bom_len < 3) {
                const expected: u8 = switch (self.bom_len) {
                    0 => 0xEF,
                    1 => 0xBB,
                    2 => 0xBF,
                    else => unreachable,
                };
                if (input[0] == expected) {
                    self.bom_buf[self.bom_len] = input[0];
                    self.bom_len += 1;
                    input = input[1..];
                    if (self.bom_len == 3) {
                        self.started = true;
                        self.bom_len = 0;
                    }
                } else {
                    // Not a BOM: replay any buffered prefix bytes as normal stream data.
                    self.started = true;
                    const prefix_len = self.bom_len;
                    self.bom_len = 0;
                    for (self.bom_buf[0..prefix_len]) |b| {
                        try self.processByte(b, out_events, &emitted_this_feed);
                    }
                    break;
                }
            }
            if (!self.started) return;
        }

        for (input) |b| {
            try self.processByte(b, out_events, &emitted_this_feed);
        }
    }

    fn processByte(
        self: *SseParser,
        b: u8,
        out_events: *std.ArrayList(SseEvent),
        emitted_this_feed: *usize,
    ) SseError!void {
        if (self.pending_cr) {
            self.pending_cr = false;
            if (b == '\n') return;
        }

        if (b == '\r') {
            self.pending_cr = true;
            try self.processLine(out_events, emitted_this_feed);
            return;
        }
        if (b == '\n') {
            try self.processLine(out_events, emitted_this_feed);
            return;
        }

        if (self.line_buf.items.len >= self.limits.max_line_bytes) {
            return error.LineTooLong;
        }
        try self.line_buf.append(self.allocator, b);
    }

    fn processLine(
        self: *SseParser,
        out_events: *std.ArrayList(SseEvent),
        emitted_this_feed: *usize,
    ) SseError!void {
        defer self.line_buf.clearRetainingCapacity();

        const line = self.line_buf.items;
        if (line.len == 0) {
            try self.dispatchEvent(out_events, emitted_this_feed);
            return;
        }

        // Comment line
        if (line[0] == ':') return;

        var field: []const u8 = line;
        var value: []const u8 = "";
        if (std.mem.indexOfScalar(u8, line, ':')) |colon| {
            field = line[0..colon];
            value = line[colon + 1 ..];
            // Strip a single leading U+0020 SPACE if present (WHATWG HTML §9.2.6).
            if (value.len > 0 and value[0] == ' ') {
                value = value[1..];
            }
        }

        if (std.mem.eql(u8, field, "event")) {
            if (value.len > self.limits.max_event_type_bytes) return error.EventTooLarge;
            self.event_type_buf.clearRetainingCapacity();
            try self.event_type_buf.appendSlice(self.allocator, value);
        } else if (std.mem.eql(u8, field, "data")) {
            const extra: usize = if (self.has_data) 1 else 0;
            if (self.data_buf.items.len + extra + value.len > self.limits.max_event_bytes) {
                return error.EventTooLarge;
            }
            if (self.has_data) {
                try self.data_buf.append(self.allocator, '\n');
            }
            try self.data_buf.appendSlice(self.allocator, value);
            self.has_data = true;
        } else if (std.mem.eql(u8, field, "id")) {
            // WHATWG spec: ignore `id` field if value contains U+0000 NULL.
            if (std.mem.indexOfScalar(u8, value, 0) != null) return;
            if (value.len > self.limits.max_last_event_id_bytes) return error.EventTooLarge;
            self.last_event_id_buf.clearRetainingCapacity();
            try self.last_event_id_buf.appendSlice(self.allocator, value);
        } else if (std.mem.eql(u8, field, "retry")) {
            if (value.len > 0) {
                var all_digits = true;
                for (value) |ch| {
                    if (!std.ascii.isDigit(ch)) {
                        all_digits = false;
                        break;
                    }
                }
                if (all_digits) {
                    if (std.fmt.parseInt(u64, value, 10)) |ms| {
                        self.retry_ms = ms;
                    } else |_| {}
                }
            }
        }
    }

    fn dispatchEvent(
        self: *SseParser,
        out_events: *std.ArrayList(SseEvent),
        emitted_this_feed: *usize,
    ) SseError!void {
        if (!self.has_data) {
            self.event_type_buf.clearRetainingCapacity();
            return;
        }
        if (emitted_this_feed.* >= self.limits.max_events_per_feed) {
            return error.TooManyEvents;
        }

        const ev_type = if (self.event_type_buf.items.len > 0)
            try self.allocator.dupe(u8, self.event_type_buf.items)
        else
            try self.allocator.dupe(u8, "message");
        errdefer self.allocator.free(ev_type);

        const data = try self.allocator.dupe(u8, self.data_buf.items);
        errdefer self.allocator.free(data);

        const id = try self.allocator.dupe(u8, self.last_event_id_buf.items);
        errdefer self.allocator.free(id);

        try out_events.append(self.allocator, .{
            .event_type = ev_type,
            .data = data,
            .last_event_id = id,
            .retry_ms = self.retry_ms,
        });
        emitted_this_feed.* += 1;

        self.data_buf.clearRetainingCapacity();
        self.event_type_buf.clearRetainingCapacity();
        self.has_data = false;
    }
};

/// RFC 6455 WebSocket handshake validation & bounded frame header parsing.
pub const ws = struct {
    pub const guid = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11";
    pub const accept_len: usize = 28;
    pub const max_control_payload_bytes: u64 = 125;

    pub const WsError = error{
        InvalidWebSocketKey,
        InvalidUpgradeStatus,
        MissingUpgradeHeader,
        MissingConnectionUpgrade,
        MissingAcceptHeader,
        DuplicateAcceptHeader,
        InvalidAcceptHeader,
        SubprotocolMismatch,
        DuplicateSubprotocolHeader,
        IncompleteFrameHeader,
        ReservedBitsSet,
        InvalidOpcode,
        FragmentedControlFrame,
        ControlFrameTooLarge,
        NonMinimalLength,
        InvalidPayloadLength,
        PayloadTooLarge,
    };

    pub const Opcode = enum(u4) {
        continuation = 0x0,
        text = 0x1,
        binary = 0x2,
        close = 0x8,
        ping = 0x9,
        pong = 0xA,

        pub fn isControl(self: Opcode) bool {
            return @backingInt(self) >= 0x8;
        }
    };

    pub const HandshakeResult = struct {
        selected_protocol: ?[]const u8 = null,
    };

    pub const FrameHeader = struct {
        fin: bool,
        opcode: Opcode,
        masked: bool,
        payload_len: u64,
        masking_key: [4]u8,
        header_len: usize,
    };

    /// Validates that `key` is a valid RFC 6455 `Sec-WebSocket-Key` (base64 encoding of 16 bytes).
    pub fn validateSecWebSocketKey(key: []const u8) bool {
        if (key.len != 24) return false;
        var decoded: [16]u8 = undefined;
        std.base64.standard.Decoder.decode(&decoded, key) catch return false;
        return true;
    }

    /// Computes RFC 6455 §1.3 `Sec-WebSocket-Accept = base64(SHA1(key || GUID))`.
    pub fn computeSecWebSocketAccept(key: []const u8, out: *[accept_len]u8) WsError![]const u8 {
        if (!validateSecWebSocketKey(key)) return error.InvalidWebSocketKey;

        var hasher = std.crypto.hash.Sha1.init(.{});
        hasher.update(key);
        hasher.update(guid);
        var digest: [20]u8 = undefined;
        hasher.final(&digest);

        const encoded = std.base64.standard.Encoder.encode(out, &digest);
        assert(encoded.len == accept_len);
        return encoded;
    }

    /// Validates an HTTP 101 Switching Protocols WebSocket upgrade response per RFC 6455 §4.1.
    pub fn validateHandshakeResponse(
        request_key: []const u8,
        expected_protocol: ?[]const u8,
        status: u16,
        headers: []const http_wire.HeaderView,
    ) WsError!HandshakeResult {
        if (status != 101) return error.InvalidUpgradeStatus;

        var expected_accept: [accept_len]u8 = undefined;
        const expected_slice = try computeSecWebSocketAccept(request_key, &expected_accept);

        var has_upgrade_ws = false;
        var has_conn_upgrade = false;
        var accept_val: ?[]const u8 = null;
        var protocol_val: ?[]const u8 = null;

        for (headers) |h| {
            if (std.ascii.eqlIgnoreCase(h.name, "upgrade")) {
                if (std.ascii.eqlIgnoreCase(std.mem.trim(u8, h.value, " \t"), "websocket")) {
                    has_upgrade_ws = true;
                }
            } else if (std.ascii.eqlIgnoreCase(h.name, "connection")) {
                var it = std.mem.splitScalar(u8, h.value, ',');
                while (it.next()) |tok| {
                    if (std.ascii.eqlIgnoreCase(std.mem.trim(u8, tok, " \t"), "upgrade")) {
                        has_conn_upgrade = true;
                    }
                }
            } else if (std.ascii.eqlIgnoreCase(h.name, "sec-websocket-accept")) {
                if (accept_val != null) return error.DuplicateAcceptHeader;
                accept_val = std.mem.trim(u8, h.value, " \t");
            } else if (std.ascii.eqlIgnoreCase(h.name, "sec-websocket-protocol")) {
                if (protocol_val != null) return error.DuplicateSubprotocolHeader;
                protocol_val = std.mem.trim(u8, h.value, " \t");
            }
        }

        if (!has_upgrade_ws) return error.MissingUpgradeHeader;
        if (!has_conn_upgrade) return error.MissingConnectionUpgrade;

        const actual_accept = accept_val orelse return error.MissingAcceptHeader;
        if (actual_accept.len != accept_len) return error.InvalidAcceptHeader;
        if (!std.crypto.timing_safe.eql([accept_len]u8, expected_slice[0..accept_len].*, actual_accept[0..accept_len].*)) {
            return error.InvalidAcceptHeader;
        }

        if (expected_protocol) |exp| {
            const actual = protocol_val orelse return error.SubprotocolMismatch;
            if (!std.mem.eql(u8, actual, exp)) return error.SubprotocolMismatch;
        }

        return .{ .selected_protocol = protocol_val };
    }

    /// Parses and validates an RFC 6455 §5.2 WebSocket frame header with strict bounds.
    pub fn parseFrameHeader(raw: []const u8, max_payload_bytes: u64) WsError!FrameHeader {
        if (raw.len < 2) return error.IncompleteFrameHeader;
        const b0 = raw[0];
        const b1 = raw[1];

        const fin = (b0 & 0x80) != 0;
        const rsv = b0 & 0x70;
        if (rsv != 0) return error.ReservedBitsSet;

        const opcode_raw: u4 = @truncate(b0 & 0x0f);
        const opcode: Opcode = switch (opcode_raw) {
            0x0 => .continuation,
            0x1 => .text,
            0x2 => .binary,
            0x8 => .close,
            0x9 => .ping,
            0xA => .pong,
            else => return error.InvalidOpcode,
        };

        const masked = (b1 & 0x80) != 0;
        const len7: u7 = @truncate(b1 & 0x7f);

        var pos: usize = 2;
        var payload_len: u64 = len7;

        if (len7 == 126) {
            if (raw.len < pos + 2) return error.IncompleteFrameHeader;
            const ext16 = std.mem.readInt(u16, raw[pos..][0..2], .big);
            if (ext16 < 126) return error.NonMinimalLength;
            payload_len = ext16;
            pos += 2;
        } else if (len7 == 127) {
            if (raw.len < pos + 8) return error.IncompleteFrameHeader;
            const ext64 = std.mem.readInt(u64, raw[pos..][0..8], .big);
            // RFC 6455 §5.2: MSB must be 0, and must not use 64-bit form for <= 65535.
            if ((ext64 & (@as(u64, 1) << 63)) != 0) return error.InvalidPayloadLength;
            if (ext64 <= 65535) return error.NonMinimalLength;
            payload_len = ext64;
            pos += 8;
        }

        if (opcode.isControl()) {
            if (!fin) return error.FragmentedControlFrame;
            if (payload_len > max_control_payload_bytes) return error.ControlFrameTooLarge;
        }

        if (payload_len > max_payload_bytes) return error.PayloadTooLarge;

        var masking_key: [4]u8 = @splat(0);
        if (masked) {
            if (raw.len < pos + 4) return error.IncompleteFrameHeader;
            masking_key = raw[pos..][0..4].*;
            pos += 4;
        }

        return .{
            .fin = fin,
            .opcode = opcode,
            .masked = masked,
            .payload_len = payload_len,
            .masking_key = masking_key,
            .header_len = pos,
        };
    }
};

test "SseParser handles BOM split CRLF multiline data comments id NUL and caps" {
    var parser = SseParser.init(std.testing.allocator, .{ .max_line_bytes = 64, .max_event_bytes = 64 });
    defer parser.deinit();

    var events: std.ArrayList(SseEvent) = .empty;
    defer {
        for (events.items) |*ev| ev.deinit(std.testing.allocator);
        events.deinit(std.testing.allocator);
    }

    // Feed BOM + multi-line event split across chunks including split CRLF
    try parser.feed("\xEF\xBB", &events);
    try parser.feed("\xBF: comment line\r", &events);
    try parser.feed("\nevent: update\nid: 42\nretry: 1500\ndata: hello\ndata: world\r\n\r\n", &events);

    try std.testing.expectEqual(@as(usize, 1), events.items.len);
    try std.testing.expectEqualStrings("update", events.items[0].event_type);
    try std.testing.expectEqualStrings("hello\nworld", events.items[0].data);
    try std.testing.expectEqualStrings("42", events.items[0].last_event_id);
    try std.testing.expectEqual(@as(?u64, 1500), events.items[0].retry_ms);

    // NUL in id is ignored per WHATWG spec
    try parser.feed("id: bad\x00id\ndata: next\n\n", &events);
    try std.testing.expectEqual(@as(usize, 2), events.items.len);
    try std.testing.expectEqualStrings("42", events.items[1].last_event_id);

    // Line cap enforcement
    try std.testing.expectError(error.LineTooLong, parser.feed("data: " ++ ("xxxxxxxxxx" ++ "xxxxxxxxxx" ++ "xxxxxxxxxx" ++ "xxxxxxxxxx" ++ "xxxxxxxxxx" ++ "xxxxxxxxxx" ++ "xxxxxxxxxx") ++ "\n\n", &events));
}

test "WebSocket RFC 6455 handshake validation and frame header parsing" {
    // Official RFC 6455 §1.3 test vector
    const key = "dGhlIHNhbXBsZSBub25jZQ==";
    var accept_buf: [ws.accept_len]u8 = undefined;
    const accept = try ws.computeSecWebSocketAccept(key, &accept_buf);
    try std.testing.expectEqualStrings("s3pPLMBiTxaQ9kYGzzhZRbK+xOo=", accept);

    const hdrs = [_]http_wire.HeaderView{
        .{ .name = "Upgrade", .value = "websocket" },
        .{ .name = "Connection", .value = "keep-alive, Upgrade" },
        .{ .name = "Sec-WebSocket-Accept", .value = "s3pPLMBiTxaQ9kYGzzhZRbK+xOo=" },
        .{ .name = "Sec-WebSocket-Protocol", .value = "chat" },
    };
    const res = try ws.validateHandshakeResponse(key, "chat", 101, &hdrs);
    try std.testing.expectEqualStrings("chat", res.selected_protocol.?);

    // Reject wrong accept key
    const bad_hdrs = [_]http_wire.HeaderView{
        .{ .name = "Upgrade", .value = "websocket" },
        .{ .name = "Connection", .value = "Upgrade" },
        .{ .name = "Sec-WebSocket-Accept", .value = "AAAAAAAAAAAAAAAAAAAAAAAAAAA=" },
    };
    try std.testing.expectError(error.InvalidAcceptHeader, ws.validateHandshakeResponse(key, null, 101, &bad_hdrs));

    // Valid masked text frame (len 5)
    const frame = [_]u8{ 0x81, 0x85, 0x37, 0xfa, 0x21, 0x3d };
    const fh = try ws.parseFrameHeader(&frame, 1024);
    try std.testing.expect(fh.fin);
    try std.testing.expectEqual(ws.Opcode.text, fh.opcode);
    try std.testing.expect(fh.masked);
    try std.testing.expectEqual(@as(u64, 5), fh.payload_len);
    try std.testing.expectEqual(@as(usize, 6), fh.header_len);

    // Reject fragmented control frame (ping with FIN=0)
    try std.testing.expectError(error.FragmentedControlFrame, ws.parseFrameHeader(&.{ 0x09, 0x00 }, 1024));
    // Reject non-minimal 16-bit length
    try std.testing.expectError(error.NonMinimalLength, ws.parseFrameHeader(&.{ 0x82, 126, 0x00, 0x10 }, 1024));
}
