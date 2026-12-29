//! Messages over a WebSocket connection (RFC 6455), on the side of the server.

const std = @import("std");
const realtime = @import("realtime");

const Allocator = std.mem.Allocator;
const Reader = std.Io.Reader;
const Writer = std.Io.Writer;

/// Why a connection ends, as the client hears it.
pub const Close = enum(u16) { normal = 1000, protocol_error = 1002, unsupported = 1003, invalid_text = 1007, too_large = 1009 };

pub const Received = union(enum) {
    /// The caller owns it.
    text: []u8,
    /// The caller owns what has to go back.
    ping: []u8,
    /// The client ends the connection, or has to be told to.
    close: Close,
};

/// The longest header that a frame can have.
const max_header = 14;

/// The next message, put together from its frames. `in` needs room for a header.
pub const Incoming = struct {
    gpa: Allocator,
    in: *Reader,
    max_bytes: usize,
    message: std.ArrayList(u8) = .empty,
    is_within: bool = false,

    pub fn deinit(self: *Incoming) void {
        self.message.deinit(self.gpa);
    }

    pub fn next(self: *Incoming) (Reader.Error || Allocator.Error)!Received {
        std.debug.assert(self.in.buffer.len >= max_header);
        while (true) {
            const header = self.takeHeader() catch |err| return switch (err) {
                error.ReadFailed, error.EndOfStream => |e| e,
                error.PayloadTooLarge => .{ .close = .too_large },
                else => .{ .close = .protocol_error },
            };
            const len: usize = @intCast(header.payload_len);
            switch (header.opcode) {
                .text, .continuation => {
                    if ((header.opcode == .continuation) != self.is_within) return .{ .close = .protocol_error };
                    if (len > self.max_bytes - self.message.items.len) return .{ .close = .too_large };
                    try self.takePayload(len, header.mask_key);
                    self.is_within = !header.fin;
                    if (self.is_within) continue;
                    if (!std.unicode.utf8ValidateSlice(self.message.items)) return .{ .close = .invalid_text };
                    return .{ .text = try self.message.toOwnedSlice(self.gpa) };
                },
                .ping => {
                    const bytes = try self.gpa.alloc(u8, len);
                    errdefer self.gpa.free(bytes);
                    try self.in.readSliceAll(bytes);
                    realtime.applyMask(bytes, header.mask_key);
                    return .{ .ping = bytes };
                },
                .pong => try self.in.discardAll(len),
                .close => return .{ .close = .normal },
                .binary => return .{ .close = .unsupported },
                else => return .{ .close = .protocol_error },
            }
        }
    }

    fn takeHeader(self: *Incoming) !realtime.WsFrameHeader {
        var len: usize = 2;
        while (true) : (len += 1) {
            const header = realtime.parseFrameHeader(try self.in.peek(len), true) catch |err| switch (err) {
                error.Incomplete => continue,
                else => return err,
            };
            self.in.toss(header.header_len);
            return header;
        }
    }

    /// Room is only made for what has come, not for what the header promises.
    fn takePayload(self: *Incoming, len: usize, mask: [4]u8) !void {
        const start = self.message.items.len;
        var left = len;
        while (left > 0) {
            const part = try self.message.addManyAsSlice(self.gpa, @min(left, 64 * 1024));
            try self.in.readSliceAll(part);
            left -= part.len;
        }
        realtime.applyMask(self.message.items[start..], mask);
    }
};

/// One frame, however long it is. The caller flushes.
pub fn write(out: *Writer, opcode: realtime.WsOpcode, bytes: []const u8) Writer.Error!void {
    var header: [10]u8 = undefined;
    header[0] = 0x80 | @as(u8, @backingInt(opcode));
    const len: usize = if (bytes.len < 126) short: {
        header[1] = @intCast(bytes.len);
        break :short 2;
    } else if (bytes.len <= std.math.maxInt(u16)) middle: {
        header[1] = 126;
        std.mem.writeInt(u16, header[2..4], @intCast(bytes.len), .big);
        break :middle 4;
    } else long: {
        header[1] = 127;
        std.mem.writeInt(u64, header[2..10], bytes.len, .big);
        break :long 10;
    };
    try out.writeAll(header[0..len]);
    try out.writeAll(bytes);
}

pub fn writeClose(out: *Writer, why: Close) Writer.Error!void {
    var bytes: [2]u8 = undefined;
    std.mem.writeInt(u16, &bytes, @backingInt(why), .big);
    try write(out, .close, &bytes);
}

fn frame(out: []u8, opcode: realtime.WsOpcode, fin: bool, payload: []const u8) ![]const u8 {
    return realtime.encodeClientFrame(opcode, fin, payload, .{ 1, 2, 3, 4 }, out);
}

test Incoming {
    const gpa = std.testing.allocator;
    var buf: [512]u8 = undefined;
    var stream: std.ArrayList(u8) = .empty;
    defer stream.deinit(gpa);
    try stream.appendSlice(gpa, try frame(&buf, .text, false, "one "));
    try stream.appendSlice(gpa, try frame(&buf, .ping, true, "p"));
    try stream.appendSlice(gpa, try frame(&buf, .pong, true, "q"));
    const long: [200]u8 = comptime @splat('x');
    try stream.appendSlice(gpa, try frame(&buf, .continuation, true, &long));
    try stream.appendSlice(gpa, try frame(&buf, .text, true, ""));
    var reader: Reader = .fixed(stream.items);
    var incoming: Incoming = .{ .gpa = gpa, .in = &reader, .max_bytes = 204 };
    defer incoming.deinit();
    for ([_]Received{ .{ .ping = @constCast("p") }, .{ .text = @constCast("one " ++ long) }, .{ .text = @constCast("") } }) |expected| {
        const got = try incoming.next();
        defer switch (got) {
            .text, .ping => |bytes| gpa.free(bytes),
            .close => {},
        };
        try std.testing.expectEqualDeep(expected, got);
    }
    try std.testing.expectError(error.EndOfStream, incoming.next());
}

test "frames that end the connection" {
    const gpa = std.testing.allocator;
    var buf: [512]u8 = undefined;
    for ([_]struct { []const u8, Close }{
        .{ try frame(buf[0..64], .continuation, true, "a"), .protocol_error },
        .{ try frame(buf[64..128], .text, true, "\xff"), .invalid_text },
        .{ try frame(buf[128..192], .text, true, "123456789"), .too_large },
        .{ try frame(buf[192..256], .binary, true, "a"), .unsupported },
        .{ try frame(buf[256..320], .close, true, ""), .normal },
        // Not masked.
        .{ "\x81\x01a", .protocol_error },
        // More than anybody has.
        .{ "\x81\xff\xff\xff\xff\xff\xff\xff\xff\xff....", .too_large },
    }) |case| {
        var room: [64]u8 = @splat(0);
        @memcpy(room[0..case[0].len], case[0]);
        var reader: Reader = .fixed(&room);
        var incoming: Incoming = .{ .gpa = gpa, .in = &reader, .max_bytes = 8 };
        defer incoming.deinit();
        try std.testing.expectEqualDeep(Received{ .close = case[1] }, try incoming.next());
    }
    // Two parts that are too long together.
    var both: [64]u8 = @splat(0);
    const first = try frame(&both, .text, false, "12345");
    _ = try frame(both[first.len..], .continuation, true, "12345");
    var reader: Reader = .fixed(&both);
    var incoming: Incoming = .{ .gpa = gpa, .in = &reader, .max_bytes = 8 };
    defer incoming.deinit();
    try std.testing.expectEqualDeep(Received{ .close = .too_large }, try incoming.next());
}

test write {
    var buf: [70_100]u8 = undefined;
    const bytes: [70_000]u8 = @splat('a');
    for ([_]usize{ 0, 125, 126, 65_535, 65_536, 70_000 }) |len| {
        var out: Writer = .fixed(&buf);
        try write(&out, .text, bytes[0..len]);
        const header = try realtime.parseFrameHeader(out.buffered(), false);
        try std.testing.expectEqual(len, header.payload_len);
        try std.testing.expectEqual(out.buffered().len, header.header_len + len);
        try std.testing.expect(header.fin and header.opcode == .text);
    }
}
