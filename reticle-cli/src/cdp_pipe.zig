//! Chromium's debugging pipes. No listener is opened for this transport.
const std = @import("std");
const Io = std.Io;
const websocket = @import("websocket.zig");

/// The standard I/O backend adopts these before the browser starts.
pub fn descriptors(handles: ?[]const u8) ![2]usize {
    if (@import("builtin").os.tag == .windows) {
        const pair = std.mem.cutScalar(u8, handles orelse return error.MissingPipeHandles, ',') orelse return error.InvalidPipeHandles;
        const input = try std.fmt.parseInt(usize, pair[0], 10);
        const output = try std.fmt.parseInt(usize, pair[1], 10);
        if (input == 0 or output == 0 or input == output) return error.InvalidPipeHandles;
        return .{ input, output };
    }
    if (handles != null) return error.UnexpectedPipeHandles;
    return .{ 3, 4 };
}

pub fn next(gpa: std.mem.Allocator, in: *Io.Reader, max: usize) !websocket.Received {
    var out: Io.Writer.Allocating = .init(gpa);
    defer out.deinit();
    _ = in.streamDelimiterLimit(&out.writer, 0, .limited(max +| 1)) catch |err| switch (err) {
        error.StreamTooLong => return .{ .close = .too_large },
        else => return err,
    };
    // EOF in the middle of a request must never dispatch it.
    if (try in.takeByte() != 0) return error.InvalidDelimiter;
    if (!std.unicode.utf8ValidateSlice(out.written())) return .{ .close = .invalid_text };
    return .{ .text = try out.toOwnedSlice() };
}

test "pipe accepts exactly the limit, separates commands and rejects truncated frames" {
    const gpa = std.testing.allocator;
    var reader = Io.Reader.fixed("123\x00x\x001234\x00");
    for ([_][]const u8{ "123", "x" }) |expected| {
        const frame = try next(gpa, &reader, 3);
        defer gpa.free(frame.text);
        try std.testing.expectEqualStrings(expected, frame.text);
    }
    try std.testing.expectEqual(websocket.Close.too_large, (try next(gpa, &reader, 3)).close);
    reader = .fixed("123");
    try std.testing.expectError(error.EndOfStream, next(gpa, &reader, 3));
}
