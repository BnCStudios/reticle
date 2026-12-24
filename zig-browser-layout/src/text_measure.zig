const std = @import("std");
const sizing = @import("sizing.zig");

const sanitizePos = sizing.sanitizePos;

/// A size in pixels and the measurer's own number for the font.
pub const TextFont = struct {
    size: f32 = 16,
    id: u32 = 0,
};

pub const TextMetrics = struct {
    width: f32,
    ascent: f32,
    descent: f32,
    /// What `line-height: normal` means for this font.
    line_height: f32,
};

/// A cluster is what a caret cannot enter: a letter with its marks, or the
/// letters of a ligature.
pub const ClusterPosition = struct {
    /// Where the cluster starts; the length of the text for its end.
    index: usize,
    x: f32,
};

pub const ClusterQuery = union(enum) {
    /// The cluster that has this byte.
    index: usize,
    /// The last cluster that starts no further than this many pixels to the right.
    x: f32,
};

pub const TextMeasurer = struct {
    ctx: *const anyopaque,
    measure_fn: *const fn (ctx: *const anyopaque, text: []const u8, font: TextFont) TextMetrics,
    cluster_fn: *const fn (ctx: *const anyopaque, text: []const u8, font: TextFont, query: ClusterQuery) ClusterPosition,

    pub fn measure(self: TextMeasurer, text: []const u8, font: TextFont) TextMetrics {
        return self.measure_fn(self.ctx, text, sane(font));
    }

    /// How far from the start of `text` the cluster at `byte_index` is painted;
    /// `text.len` stands for the end.
    pub fn clusterX(self: TextMeasurer, text: []const u8, byte_index: usize, font: TextFont) f32 {
        return self.cluster_fn(self.ctx, text, sane(font), .{ .index = byte_index }).x;
    }

    /// The last cluster boundary no further than `x` from the start of `text`.
    pub fn clusterBefore(self: TextMeasurer, text: []const u8, x: f32, font: TextFont) usize {
        return self.cluster_fn(self.ctx, text, sane(font), .{ .x = x }).index;
    }

    fn sane(font: TextFont) TextFont {
        return .{ .size = sanitizePos(font.size, 16.0), .id = font.id };
    }
};

/// Every character is equally wide. For tests and for pages without fonts.
pub const FallbackMeasurer = struct {
    advance_ratio: f32 = 0.6,

    pub fn measurer(self: *const FallbackMeasurer) TextMeasurer {
        return .{ .ctx = @ptrCast(self), .measure_fn = measureImpl, .cluster_fn = clusterImpl };
    }

    fn measureImpl(ctx: *const anyopaque, text: []const u8, font: TextFont) TextMetrics {
        return .{
            .width = clusterImpl(ctx, text, font, .{ .index = text.len }).x,
            .ascent = font.size * 0.8,
            .descent = font.size * 0.2,
            .line_height = font.size * 1.25,
        };
    }

    fn clusterImpl(ctx: *const anyopaque, text: []const u8, font: TextFont, query: ClusterQuery) ClusterPosition {
        const self: *const FallbackMeasurer = @ptrCast(@alignCast(ctx));
        const advance = font.size * self.advance_ratio;
        var count: usize = 0;
        var at: usize = 0;
        while (at < text.len) : (count += 1) {
            const len = std.unicode.utf8ByteSequenceLength(text[at]) catch 1;
            const next = @min(text.len, at + len);
            if (switch (query) {
                .index => |index| next > index,
                .x => |x| advance * @as(f32, @floatFromInt(count + 1)) > x,
            }) break;
            at = next;
        }
        return .{ .index = at, .x = advance * @as(f32, @floatFromInt(count)) };
    }
};

/// Adds up the widths of pieces of text. Pieces that follow each other in
/// memory are measured as one, as they will be painted.
pub const Extent = struct {
    measurer: TextMeasurer,
    font: TextFont,
    done: f32 = 0,
    open: []const u8 = "",

    pub fn add(self: *Extent, piece: []const u8) void {
        if (joined(self.open, piece)) |both| {
            self.open = both;
        } else {
            self.done += self.openWidth();
            self.open = piece;
        }
    }

    pub fn width(self: *const Extent) f32 {
        return self.done + self.openWidth();
    }

    /// The width with one more piece.
    pub fn widthWith(self: *const Extent, piece: []const u8) f32 {
        var longer = self.*;
        longer.add(piece);
        return longer.width();
    }

    fn openWidth(self: *const Extent) f32 {
        return if (self.open.len == 0) 0 else self.measurer.measure(self.open, self.font).width;
    }
};

/// Both as one slice if `b` follows `a` in memory.
pub fn joined(a: []const u8, b: []const u8) ?[]const u8 {
    if (a.len == 0 or @intFromPtr(a.ptr) + a.len != @intFromPtr(b.ptr)) return null;
    return a.ptr[0 .. a.len + b.len];
}

/// Text takes whole 64ths of a pixel, so that what follows it is not covered.
pub fn ceilUnit(width: f32) f32 {
    return @ceil(width * 64.0) / 64.0;
}

/// Splits text into words, white space and line breaks.
pub const Pieces = struct {
    text: []const u8,
    /// White space is kept; otherwise each stretch of it is one space.
    preserve: bool,
    at: usize = 0,

    pub const Piece = struct {
        kind: enum { word, space, newline },
        text: []const u8,
    };

    pub fn next(self: *Pieces) ?Piece {
        const start = self.at;
        if (start >= self.text.len) return null;
        if (!isSpace(self.text[start])) {
            while (self.at < self.text.len and !isSpace(self.text[self.at])) self.at += 1;
            return .{ .kind = .word, .text = self.text[start..self.at] };
        }
        if (self.preserve) {
            self.at += if (std.mem.startsWith(u8, self.text[start..], "\r\n")) 2 else 1;
            const c = self.text[start];
            return .{ .kind = if (c == '\n' or c == '\r') .newline else .space, .text = self.text[start..self.at] };
        }
        while (self.at < self.text.len and isSpace(self.text[self.at])) self.at += 1;
        // A space beside a word can be measured and painted together with it.
        const text = if (self.text[start] == ' ')
            self.text[start..][0..1]
        else if (self.text[self.at - 1] == ' ')
            self.text[self.at - 1 ..][0..1]
        else
            " ";
        return .{ .kind = .space, .text = text };
    }

    fn isSpace(c: u8) bool {
        return c == ' ' or c == '\t' or c == '\n' or c == '\r';
    }
};
