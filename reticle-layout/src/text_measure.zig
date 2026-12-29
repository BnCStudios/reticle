const std = @import("std");
const sizing = @import("sizing.zig");
const style_mod = @import("style.zig");
const writing_mode = @import("writing_mode.zig");

const sanitizePos = sizing.sanitizePos;

/// Lines may end after it.
pub const zero_width_space = "\u{200B}";

/// A size in pixels and the measurer's own number for the font.
pub const TextFont = struct {
    size: f32 = 16,
    id: u32 = 0,
    /// Whether the text runs from right to left. Positions in it are measured
    /// from its right end.
    rtl: bool = false,
    /// Added after every character, and after every space.
    letter_spacing: f32 = 0,
    word_spacing: f32 = 0,
    letters: writing_mode.Letters = .along,

    pub fn spacingAfter(self: TextFont, character: u21) f32 {
        return self.letter_spacing + if (character == ' ' or character == 0xA0) self.word_spacing else 0;
    }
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
    levels_fn: ?*const fn (ctx: *const anyopaque, allocator: std.mem.Allocator, text: []const u8, rtl: bool) error{OutOfMemory}!?[]u8 = null,

    /// How deep each byte lies in text of alternating directions: even levels
    /// run from left to right, odd ones from right to left. Null when all of
    /// it runs from left to right. `rtl` is the direction of the paragraph.
    pub fn levels(self: TextMeasurer, allocator: std.mem.Allocator, text: []const u8, rtl: bool) error{OutOfMemory}!?[]u8 {
        return (self.levels_fn orelse return null)(self.ctx, allocator, text, rtl);
    }

    pub fn measure(self: TextMeasurer, text: []const u8, font: TextFont) TextMetrics {
        if (font.size == 0) return .{ .width = 0, .ascent = 0, .descent = 0, .line_height = 0 };
        return self.measure_fn(self.ctx, text, sane(font));
    }

    /// How far from the start of `text` the cluster at `byte_index` is painted;
    /// `text.len` stands for the end.
    pub fn clusterX(self: TextMeasurer, text: []const u8, byte_index: usize, font: TextFont) f32 {
        return if (font.size == 0) 0 else self.cluster_fn(self.ctx, text, sane(font), .{ .index = byte_index }).x;
    }

    /// The last cluster boundary no further than `x` from the start of `text`.
    pub fn clusterBefore(self: TextMeasurer, text: []const u8, x: f32, font: TextFont) usize {
        return if (font.size == 0) 0 else self.cluster_fn(self.ctx, text, sane(font), .{ .x = x }).index;
    }

    fn sane(font: TextFont) TextFont {
        var out = font;
        out.size = sanitizePos(font.size, 16.0);
        return out;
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
        var x: f32 = 0;
        var at: usize = 0;
        while (at < text.len) {
            const len = std.unicode.utf8ByteSequenceLength(text[at]) catch 1;
            const next = @min(text.len, at + len);
            const is_no_break_space = std.mem.startsWith(u8, text[at..], "\u{A0}");
            const is_upright = font.letters != .along and (font.letters == .upright or isUprightLetter(std.unicode.utf8Decode(text[at..next]) catch 0));
            const end = x + (if (is_upright) font.size else advance) + font.spacingAfter(if (is_no_break_space) 0xA0 else text[at]);
            if (switch (query) {
                .index => |index| next > index,
                .x => |limit| end > limit,
            }) break;
            at = next;
            x = end;
        }
        return .{ .index = at, .x = x };
    }
};

/// Whether vertical text of both kinds has the character upright (Unicode Standard Annex 50), without
/// the rare ones that have no ideographic width.
pub fn isUprightLetter(character: u21) bool {
    if (character < 0x1100) return false;
    switch (character) {
        // Brackets, dashes and the like among them are turned.
        0x3008...0x3011, 0x3014...0x301F, 0x3030, 0x30A0, 0x30FC, 0xFE59...0xFE5E, 0xFF08, 0xFF09, 0xFF0D, 0xFF1A...0xFF1E, 0xFF3B, 0xFF3D, 0xFF3F, 0xFF5B...0xFF60, 0xFFE3 => return false,
        else => {},
    }
    return switch (character) {
        0x1100...0x11FF, 0x1401...0x167F, 0x2600...0x2619, 0x2620...0x2767, 0x2776...0x2793, 0x2E80...0xA4CF, 0xA960...0xA97F, 0xAC00...0xD7FF => true,
        0xE000...0xFAFF, 0xFE10...0xFE1F, 0xFE30...0xFE48, 0xFE50...0xFE6B, 0xFF01...0xFF60, 0xFFE0...0xFFE7, 0x1F000...0x1FAFF, 0x20000...0x3FFFD => true,
        else => false,
    };
}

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

pub fn countSpaces(text: []const u8) usize {
    return std.mem.countScalar(u8, text, ' ') + std.mem.count(u8, text, "\u{A0}");
}

pub fn endsInSpace(text: []const u8) bool {
    return std.mem.endsWith(u8, text, " ") or std.mem.endsWith(u8, text, "\u{A0}");
}

/// How far a tab reaches from `position`. `font` is that of the block.
pub fn tabWidth(size: style_mod.TabSize, font: TextFont, position: f32, measurer: TextMeasurer) f32 {
    const space = measurer.measure(" ", .{ .size = font.size, .id = font.id }).width;
    const stop = switch (size) {
        .px => |px| px,
        .spaces => |count| count * (space + font.letter_spacing + font.word_spacing),
    };
    if (!(stop > 0) or !std.math.isFinite(stop)) return @max(0, font.letter_spacing);
    const rest = stop - @mod(position, stop);
    // A tab can always be seen.
    return if (rest < space / 2) rest + stop else rest;
}

/// Splits text into words, white space and line breaks.
pub const Pieces = struct {
    text: []const u8,
    /// Whether every space is kept; otherwise each stretch of them is one.
    keep_spaces: bool,
    keep_newlines: bool,
    at: usize = 0,

    pub fn init(text: []const u8, white_space: style_mod.WhiteSpace) Pieces {
        return .{ .text = text, .keep_spaces = white_space.keepsSpaces(), .keep_newlines = white_space.keepsNewlines() };
    }

    pub const Piece = struct {
        kind: enum { word, space, newline },
        text: []const u8,
    };

    pub fn next(self: *Pieces) ?Piece {
        const start = self.at;
        if (start >= self.text.len) return null;
        if (!isSpace(self.text[start])) {
            while (self.at < self.text.len and !isSpace(self.text[self.at])) : (self.at += 1) {
                if (!std.mem.startsWith(u8, self.text[self.at..], zero_width_space)) continue;
                self.at += zero_width_space.len;
                break;
            }
            return .{ .kind = .word, .text = self.text[start..self.at] };
        }
        const c = self.text[start];
        if (self.keep_newlines and isNewline(c)) {
            self.at += if (std.mem.startsWith(u8, self.text[start..], "\r\n")) 2 else 1;
            return .{ .kind = .newline, .text = self.text[start..self.at] };
        }
        if (self.keep_spaces) {
            self.at += 1;
            return .{ .kind = .space, .text = self.text[start..self.at] };
        }
        while (self.at < self.text.len and isSpace(self.text[self.at]) and !(self.keep_newlines and isNewline(self.text[self.at]))) self.at += 1;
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
        return c == ' ' or c == '\t' or c == '\x0c' or isNewline(c);
    }

    fn isNewline(c: u8) bool {
        return c == '\n' or c == '\r';
    }
};
