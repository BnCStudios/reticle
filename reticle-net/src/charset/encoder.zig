//! The encoders of the Encoding Standard: text to the bytes that forms and addresses carry.
//! The indexes are made for the way from bytes to characters. A few characters are looked for in them;
//! for more, the way back is made once for the whole text.

const std = @import("std");
const encoding_mod = @import("encoding.zig");
const big5_index = @import("big5_index.zig");
const euc_kr_index = @import("euc_kr_index.zig");
const gb18030_index = @import("gb18030_index.zig");
const jis_index = @import("jis_index.zig");

const Encoding = encoding_mod.Encoding;

pub const Shape = enum {
    /// The bytes as they are. What the encoding lacks is a numeric character reference.
    html,
    /// Percent-encoded for the query of an address, those references as well.
    query,
};

/// Appends `text` in `encoding`, which is one to write in. Half a surrogate pair is U+FFFD.
pub fn encode(gpa: std.mem.Allocator, out: *std.ArrayList(u8), text: []const u8, encoding: Encoding, shape: Shape) !void {
    var self: Encoder = .{ .gpa = gpa, .out = out, .encoding = encoding, .shape = shape, .index = .of(encoding) };
    defer gpa.free(self.index.back);
    var i: usize = 0;
    while (i < text.len) {
        // Half a pair has the length that its first byte says.
        const len: usize = std.unicode.utf8ByteSequenceLength(text[i]) catch 0;
        const is_whole = len > 0 and i + len <= text.len;
        const code: u21 = if (is_whole) std.unicode.utf8Decode(text[i..][0..len]) catch 0xfffd else 0xfffd;
        i += if (is_whole) len else 1;
        try self.add(code);
    }
    try self.useSet(.ascii);
}

const Encoder = struct {
    gpa: std.mem.Allocator,
    out: *std.ArrayList(u8),
    encoding: Encoding,
    shape: Shape,
    index: Index,
    /// For ISO-2022-JP.
    set: Set = .ascii,

    const Set = enum { ascii, roman, jis0208 };

    fn add(self: *Encoder, code: u21) !void {
        if (self.encoding == .iso2022_jp) return self.addJapanese(code);
        if (code < 0x80) return self.write(&.{@intCast(code)});
        switch (self.encoding) {
            .utf8, .utf16le, .utf16be, .replacement => {
                var buf: [4]u8 = undefined;
                return self.write(buf[0 .. std.unicode.utf8Encode(code, &buf) catch unreachable]);
            },
            .x_user_defined => return if (code >= 0xf780 and code <= 0xf7ff) self.write(&.{@intCast(code - 0xf780 + 0x80)}) else self.miss(code),
            .gbk, .gb18030 => return self.addChinese(code),
            .big5 => {
                const pointer = try self.index.find(self.gpa, code) orelse return self.miss(code);
                const second = pointer % 157;
                return self.write(&.{ @intCast(pointer / 157 + 0x81), @intCast(second + @as(u8, if (second < 0x3f) 0x40 else 0x62)) });
            },
            .euc_kr => {
                const pointer = try self.index.find(self.gpa, code) orelse return self.miss(code);
                return self.write(&.{ @intCast(pointer / 190 + 0x81), @intCast(pointer % 190 + 0x41) });
            },
            .euc_jp => {
                if (code == 0xa5) return self.write("\\");
                if (code == 0x203e) return self.write("~");
                if (code >= 0xff61 and code <= 0xff9f) return self.write(&.{ 0x8e, @intCast(code - 0xff61 + 0xa1) });
                const pointer = try self.index.find(self.gpa, withoutMinus(code)) orelse return self.miss(code);
                return self.write(&.{ @intCast(pointer / 94 + 0xa1), @intCast(pointer % 94 + 0xa1) });
            },
            .shift_jis => {
                if (code == 0x80) return self.write("\x80");
                if (code == 0xa5) return self.write("\\");
                if (code == 0x203e) return self.write("~");
                if (code >= 0xff61 and code <= 0xff9f) return self.write(&.{@intCast(code - 0xff61 + 0xa1)});
                const pointer = try self.index.find(self.gpa, withoutMinus(code)) orelse return self.miss(code);
                const row = pointer / 188;
                const cell = pointer % 188;
                return self.write(&.{ @intCast(row + @as(u8, if (row < 0x1f) 0x81 else 0xc1)), @intCast(cell + @as(u8, if (cell < 0x3f) 0x40 else 0x41)) });
            },
            else => {
                const characters = encoding_mod.singleByte(self.encoding).?;
                const place = if (code > 0xffff) null else std.mem.indexOfScalar(u16, characters, @intCast(code));
                return self.write(&.{@intCast(0x80 + (place orelse return self.miss(code)))});
            },
        }
    }

    fn addChinese(self: *Encoder, code: u21) !void {
        if (code == 0xe5e5) return self.miss(code);
        if (self.encoding == .gbk and code == 0x20ac) return self.write("\x80");
        for (private) |pair| if (pair[0] == code) return self.write(&.{ @intCast(pair[1] >> 8), @intCast(pair[1] & 0xff) });
        if (try self.index.find(self.gpa, code)) |pointer| {
            const second = pointer % 190;
            return self.write(&.{ @intCast(pointer / 190 + 0x81), @intCast(second + @as(u8, if (second < 0x3f) 0x40 else 0x41)) });
        }
        if (self.encoding == .gbk) return self.miss(code);
        const pointer = pointerInRanges(code);
        return self.write(&.{
            @intCast(pointer / 12_600 + 0x81),
            @intCast(pointer / 1260 % 10 + '0'),
            @intCast(pointer / 10 % 126 + 0x81),
            @intCast(pointer % 10 + '0'),
        });
    }

    fn addJapanese(self: *Encoder, code: u21) !void {
        if (code == 0x0e or code == 0x0f or code == 0x1b) {
            if (self.set == .jis0208) try self.useSet(.ascii);
            return self.miss(0xfffd);
        }
        if (code == 0xa5 or code == 0x203e) {
            try self.useSet(.roman);
            return self.write(if (code == 0xa5) "\\" else "~");
        }
        if (code < 0x80) {
            if (self.set != .roman or code == '\\' or code == '~') try self.useSet(.ascii);
            return self.write(&.{@intCast(code)});
        }
        const wanted = if (code >= 0xff61 and code <= 0xff9f) jis_index.katakana[code - 0xff61] else withoutMinus(code);
        const pointer = try self.index.find(self.gpa, wanted) orelse {
            if (self.set == .jis0208) try self.useSet(.ascii);
            return self.miss(code);
        };
        try self.useSet(.jis0208);
        try self.write(&.{ @intCast(pointer / 94 + 0x21), @intCast(pointer % 94 + 0x21) });
    }

    fn useSet(self: *Encoder, set: Set) !void {
        if (self.set == set) return;
        self.set = set;
        try self.write(switch (set) {
            .ascii => "\x1b(B",
            .roman => "\x1b(J",
            .jis0208 => "\x1b$B",
        });
    }

    fn miss(self: *Encoder, code: u21) !void {
        switch (self.shape) {
            .html => try self.out.print(self.gpa, "&#{d};", .{code}),
            .query => try self.out.print(self.gpa, "%26%23{d}%3B", .{code}),
        }
    }

    fn write(self: *Encoder, bytes: []const u8) !void {
        if (self.shape == .html) return self.out.appendSlice(self.gpa, bytes);
        for (bytes) |byte| switch (byte) {
            0...0x20, 0x7f...0xff, '"', '#', '<', '>', '\'' => try self.out.print(self.gpa, "%{X:0>2}", .{byte}),
            else => try self.out.append(self.gpa, byte),
        };
    }
};

fn withoutMinus(code: u21) u21 {
    return if (code == 0x2212) 0xff0d else code;
}

/// Characters that were for private use before 2022, and what they are still written as.
const private = [_][2]u16{
    .{ 0xe78d, 0xa6d9 }, .{ 0xe78e, 0xa6da }, .{ 0xe78f, 0xa6db }, .{ 0xe790, 0xa6dc }, .{ 0xe791, 0xa6dd }, .{ 0xe792, 0xa6de },
    .{ 0xe793, 0xa6df }, .{ 0xe794, 0xa6ec }, .{ 0xe795, 0xa6ed }, .{ 0xe796, 0xa6f3 }, .{ 0xe81e, 0xfe59 }, .{ 0xe826, 0xfe61 },
    .{ 0xe82b, 0xfe66 }, .{ 0xe82c, 0xfe67 }, .{ 0xe832, 0xfe6d }, .{ 0xe843, 0xfe7e }, .{ 0xe854, 0xfe90 }, .{ 0xe864, 0xfea0 },
};

fn pointerInRanges(code: u21) u32 {
    if (code >= 0x10000) return 189_000 + (code - 0x10000);
    if (code == 0xe7c7) return 7457;
    var last = gb18030_index.ranges[0];
    for (gb18030_index.ranges) |range| {
        if (range[1] > code) break;
        last = range;
    }
    return last[0] + (code - last[1]);
}

/// Where a character is in the index of an encoding.
const Index = struct {
    characters: []const u16 = &.{},
    /// The pointers before it, and those from `gap[0]` to `gap[1]`, are only for reading.
    start: usize = 0,
    gap: [2]usize = .{ 0, 0 },
    is_big5: bool = false,
    /// The pointer of each character once it is made, those from U+20000 on after the others.
    back: []u16 = &.{},
    looked: usize = 0,

    const none = 0xffff;
    /// How often looking through the index is faster than making the way back.
    const max_looked = 32;

    fn of(encoding: Encoding) Index {
        return switch (encoding) {
            .gbk, .gb18030 => .{ .characters = &gb18030_index.characters },
            .big5 => .{ .characters = &big5_index.characters, .start = (0xa1 - 0x81) * 157, .is_big5 = true },
            .euc_kr => .{ .characters = &euc_kr_index.characters },
            .shift_jis => .{ .characters = &jis_index.jis0208, .gap = .{ 8272, 8836 } },
            // Two bytes reach no further.
            .euc_jp, .iso2022_jp => .{ .characters = jis_index.jis0208[0 .. 94 * 94] },
            else => .{},
        };
    }

    fn find(self: *Index, gpa: std.mem.Allocator, code: u21) !?u16 {
        const is_supplementary = self.is_big5 and code >= 0x20000 and code < 0x30000;
        if (code > 0xffff and !is_supplementary) return null;
        const low: u16 = @truncate(code);
        if (low == 0) return null;
        if (self.back.len == 0) {
            self.looked += 1;
            if (self.looked <= max_looked) return self.look(low, is_supplementary);
            try self.turn(gpa);
        }
        const found = self.back[@as(usize, low) + if (is_supplementary) @as(usize, 0x10000) else 0];
        return if (found == none) null else found;
    }

    fn look(self: *const Index, low: u16, is_supplementary: bool) ?u16 {
        var last: ?u16 = null;
        var from = self.start;
        while (std.mem.indexOfScalarPos(u16, self.characters, from, low)) |pointer| : (from = pointer + 1) {
            if (!self.writes(pointer) or is_supplementary != self.isSupplementary(pointer)) continue;
            last = @intCast(pointer);
            if (is_supplementary or !self.takesLast(low)) break;
        }
        return last;
    }

    fn turn(self: *Index, gpa: std.mem.Allocator) !void {
        const back = try gpa.alloc(u16, if (self.is_big5) 0x20000 else 0x10000);
        @memset(back, none);
        for (self.characters[self.start..], self.start..) |low, pointer| {
            if (low == 0 or !self.writes(pointer)) continue;
            const is_supplementary = self.isSupplementary(pointer);
            const place = &back[@as(usize, low) + if (is_supplementary) @as(usize, 0x10000) else 0];
            if (place.* == none or (!is_supplementary and self.takesLast(low))) place.* = @intCast(pointer);
        }
        self.back = back;
    }

    fn writes(self: *const Index, pointer: usize) bool {
        return pointer < self.gap[0] or pointer >= self.gap[1];
    }

    fn isSupplementary(self: *const Index, pointer: usize) bool {
        return self.is_big5 and encoding_mod.isSupplementary(pointer);
    }

    /// The first pointer of a character counts, but for these.
    fn takesLast(self: *const Index, low: u16) bool {
        return self.is_big5 and switch (low) {
            0x2550, 0x255e, 0x2561, 0x256a, 0x5341, 0x5345 => true,
            else => false,
        };
    }
};
