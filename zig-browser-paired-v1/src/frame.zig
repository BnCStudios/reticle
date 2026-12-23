//! NUL-terminated message framing used by `--remote-debugging-pipe`.

const std = @import("std");

pub const terminator: u8 = 0;
pub const default_max_frame_bytes: usize = 64 * 1024 * 1024;

pub const Error = error{ FrameTooLarge, OutOfMemory };

/// Accumulates raw pipe bytes and hands back complete messages in order.
pub const Splitter = struct {
    gpa: std.mem.Allocator,
    max_frame_bytes: usize = default_max_frame_bytes,
    buf: std.ArrayList(u8) = .empty,
    start: usize = 0,
    scanned: usize = 0,

    pub fn deinit(self: *Splitter) void {
        self.buf.deinit(self.gpa);
        self.* = undefined;
    }

    pub fn push(self: *Splitter, bytes: []const u8) Error!void {
        if (self.start > 0) {
            const rest = self.buf.items.len - self.start;
            std.mem.copyForwards(u8, self.buf.items[0..rest], self.buf.items[self.start..]);
            self.buf.items.len = rest;
            self.scanned -= self.start;
            self.start = 0;
        }
        try self.buf.appendSlice(self.gpa, bytes);
    }

    /// Returns the next complete message without its terminator, or null when
    /// more bytes are needed. The slice is valid until the next `push`.
    pub fn next(self: *Splitter) Error!?[]const u8 {
        const found = std.mem.indexOfScalarPos(u8, self.buf.items, self.scanned, terminator) orelse {
            self.scanned = self.buf.items.len;
            if (self.buf.items.len - self.start > self.max_frame_bytes) return error.FrameTooLarge;
            return null;
        };
        const message = self.buf.items[self.start..found];
        self.start = found + 1;
        self.scanned = self.start;
        if (message.len > self.max_frame_bytes) return error.FrameTooLarge;
        return message;
    }

    /// True when bytes of an unfinished message are waiting.
    pub fn hasPartial(self: *const Splitter) bool {
        return self.start < self.buf.items.len;
    }
};
