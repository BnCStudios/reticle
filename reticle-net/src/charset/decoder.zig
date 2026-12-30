//! The decoders of the Encoding Standard: bytes in pieces to UTF-8.

const std = @import("std");
const encoding_mod = @import("encoding.zig");
const big5_index = @import("big5_index.zig");
const euc_kr_index = @import("euc_kr_index.zig");
const gb18030_index = @import("gb18030_index.zig");
const jis_index = @import("jis_index.zig");

const Encoding = encoding_mod.Encoding;

pub const Decoder = struct {
    encoding: Encoding,
    /// The start of a character whose rest is yet to come.
    held: [max_held]u8 = undefined,
    held_len: u8 = 0,
    japanese: Japanese = .{},
    has_failed: bool = false,

    /// No encoding has a character of more than four bytes.
    const max_held = 3;

    pub const Error = error{ OutOfMemory, Invalid };

    pub const Piece = struct {
        is_last: bool = true,
        /// What cannot be read is `error.Invalid`, not U+FFFD.
        is_fatal: bool = false,
    };

    /// Appends the characters that `bytes` finish. After the last piece it starts anew.
    pub fn write(self: *Decoder, gpa: std.mem.Allocator, out: *std.ArrayList(u8), bytes: []const u8, piece: Piece) Error!void {
        var rest = bytes;
        if (self.encoding == .utf8 and self.held_len == 0 and std.unicode.utf8ValidateSlice(rest)) return out.appendSlice(gpa, rest);
        try out.ensureUnusedCapacity(gpa, rest.len);
        while (self.held_len > 0 or rest.len > 0) {
            if (self.held_len == 0 and self.hasAscii()) {
                const len = lengthOfAscii(rest);
                try out.appendSlice(gpa, rest[0..len]);
                rest = rest[len..];
                if (rest.len == 0) break;
            }
            var buf: [2 * max_held + 1]u8 = undefined;
            const view = if (self.held_len == 0) rest else joined: {
                const taken = @min(rest.len, buf.len - self.held_len);
                @memcpy(buf[0..self.held_len], self.held[0..self.held_len]);
                @memcpy(buf[self.held_len..][0..taken], rest[0..taken]);
                break :joined buf[0 .. self.held_len + taken];
            };
            var step = self.next(view);
            if (step == .wait) {
                if (!piece.is_last) {
                    @memcpy(self.held[0..view.len], view);
                    self.held_len = @intCast(view.len);
                    return;
                }
                self.japanese.has_just_switched = false;
                step = .{ .bad = if (self.encoding == .iso2022_jp) 1 else view.len };
            }
            const len = switch (step) {
                .wait => unreachable,
                .skip => |len| len,
                .bad => |len| bad: {
                    if (piece.is_fatal) {
                        self.* = .{ .encoding = self.encoding };
                        return error.Invalid;
                    }
                    try out.appendSlice(gpa, "\u{fffd}");
                    break :bad len;
                },
                .character => |found| found: {
                    try append(gpa, out, found.code);
                    if (found.mark != 0) try append(gpa, out, found.mark);
                    break :found found.len;
                },
            };
            const old = @min(len, self.held_len);
            std.mem.copyForwards(u8, self.held[0 .. self.held_len - old], self.held[old..self.held_len]);
            self.held_len -= @intCast(old);
            rest = rest[len - old ..];
        }
        if (piece.is_last) self.* = .{ .encoding = self.encoding };
    }

    fn hasAscii(self: *const Decoder) bool {
        return switch (self.encoding) {
            .utf16le, .utf16be, .replacement, .iso2022_jp => false,
            else => true,
        };
    }

    const Step = union(enum) {
        /// More bytes are needed to tell.
        wait,
        /// How many bytes stand for nothing.
        skip: usize,
        /// How many bytes stand for no character.
        bad: usize,
        character: struct { len: usize, code: u21, mark: u21 = 0 },

        fn of(len: usize, code: u21) Step {
            return .{ .character = .{ .len = len, .code = code } };
        }

        fn found(len: usize, code: u16) Step {
            return if (code == 0) .{ .bad = len } else .of(len, code);
        }
    };

    /// What `bytes` start with. There is at least one.
    fn next(self: *Decoder, bytes: []const u8) Step {
        const first = bytes[0];
        if (self.hasAscii() and first < 0x80) return .of(1, first);
        return switch (self.encoding) {
            .utf8 => ofUtf8(bytes),
            .utf16le => ofUtf16(bytes, .little),
            .utf16be => ofUtf16(bytes, .big),
            .gbk, .gb18030 => ofGb18030(bytes),
            .big5 => ofBig5(bytes),
            .euc_jp => ofEucJp(bytes),
            .iso2022_jp => self.japanese.next(bytes),
            .shift_jis => ofShiftJis(bytes),
            .euc_kr => ofEucKr(bytes),
            .replacement => {
                if (self.has_failed) return .{ .skip = bytes.len };
                self.has_failed = true;
                return .{ .bad = 1 };
            },
            .x_user_defined => .of(1, @as(u21, 0xf780) + (first - 0x80)),
            else => .found(1, encoding_mod.singleByte(self.encoding).?[first - 0x80]),
        };
    }
};

fn append(gpa: std.mem.Allocator, out: *std.ArrayList(u8), code: u21) !void {
    var buf: [4]u8 = undefined;
    try out.appendSlice(gpa, buf[0 .. std.unicode.utf8Encode(code, &buf) catch unreachable]);
}

fn lengthOfAscii(bytes: []const u8) usize {
    const width = 16;
    const Block = @Vector(width, u8);
    var at: usize = 0;
    while (at + width <= bytes.len) : (at += width) {
        const block: Block = bytes[at..][0..width].*;
        if (@reduce(.Or, block) >= 0x80) break;
    }
    while (at < bytes.len and bytes[at] < 0x80) at += 1;
    return at;
}

/// A second byte that is ASCII may be the start of something else.
fn badPair(second: u8) Decoder.Step {
    return .{ .bad = if (second < 0x80) 1 else 2 };
}

fn ofUtf8(bytes: []const u8) Decoder.Step {
    const len: usize = switch (bytes[0]) {
        0xc2...0xdf => 2,
        0xe0...0xef => 3,
        0xf0...0xf4 => 4,
        else => return .{ .bad = 1 },
    };
    const least: u8, const most: u8 = switch (bytes[0]) {
        0xe0 => .{ 0xa0, 0xbf },
        0xed => .{ 0x80, 0x9f },
        0xf0 => .{ 0x90, 0xbf },
        0xf4 => .{ 0x80, 0x8f },
        else => .{ 0x80, 0xbf },
    };
    for (1..len) |i| {
        if (i == bytes.len) return .wait;
        const is_good = if (i == 1) bytes[i] >= least and bytes[i] <= most else bytes[i] & 0xc0 == 0x80;
        if (!is_good) return .{ .bad = i };
    }
    return .of(len, std.unicode.utf8Decode(bytes[0..len]) catch unreachable);
}

fn ofUtf16(bytes: []const u8, endian: std.builtin.Endian) Decoder.Step {
    if (bytes.len < 2) return .wait;
    const unit = std.mem.readInt(u16, bytes[0..2], endian);
    if (!std.unicode.isSurrogateCodepoint(unit)) return .of(2, unit);
    if (!std.unicode.utf16IsHighSurrogate(unit)) return .{ .bad = 2 };
    if (bytes.len < 4) return .wait;
    const low = std.mem.readInt(u16, bytes[2..4], endian);
    if (!std.unicode.utf16IsLowSurrogate(low)) return .{ .bad = 2 };
    return .of(4, 0x10000 + (@as(u21, unit & 0x3ff) << 10) + (low & 0x3ff));
}

fn ofGb18030(bytes: []const u8) Decoder.Step {
    const first = bytes[0];
    if (first == 0x80) return .of(1, 0x20ac);
    if (first == 0xff) return .{ .bad = 1 };
    if (bytes.len < 2) return .wait;
    const second = bytes[1];
    if (second >= '0' and second <= '9') {
        if (bytes.len < 3) return .wait;
        if (bytes[2] < 0x81 or bytes[2] > 0xfe) return .{ .bad = 1 };
        if (bytes.len < 4) return .wait;
        if (bytes[3] < '0' or bytes[3] > '9') return .{ .bad = 1 };
        const pointer = ((@as(u32, first - 0x81) * 10 + (second - '0')) * 126 + (bytes[2] - 0x81)) * 10 + (bytes[3] - '0');
        return if (ofRange(pointer)) |code| .of(4, code) else .{ .bad = 4 };
    }
    if (second < 0x40 or second == 0x7f or second == 0xff) return badPair(second);
    const code = characterAt(&gb18030_index.characters, @as(usize, first - 0x81) * 190 + second - @as(u8, if (second < 0x7f) 0x40 else 0x41));
    return if (code == 0) badPair(second) else .of(2, code);
}

fn ofRange(pointer: u32) ?u21 {
    if (pointer >= 189_000) return if (pointer <= 1_237_575) @intCast(pointer - 189_000 + 0x10000) else null;
    if (pointer > 39_419) return null;
    if (pointer == 7457) return 0xe7c7;
    var from: usize = 0;
    var to: usize = gb18030_index.ranges.len;
    while (to - from > 1) {
        const middle = from + (to - from) / 2;
        if (gb18030_index.ranges[middle][0] <= pointer) from = middle else to = middle;
    }
    const start, const code = gb18030_index.ranges[from];
    return @intCast(code + (pointer - start));
}

fn ofBig5(bytes: []const u8) Decoder.Step {
    const first = bytes[0];
    if (first == 0x80 or first == 0xff) return .{ .bad = 1 };
    if (bytes.len < 2) return .wait;
    const second = bytes[1];
    if (second < 0x40 or (second > 0x7e and second < 0xa1) or second == 0xff) return badPair(second);
    const pointer = @as(usize, first - 0x81) * 157 + second - @as(u8, if (second < 0x7f) 0x40 else 0x62);
    // Two characters each.
    switch (pointer) {
        1133 => return .{ .character = .{ .len = 2, .code = 0xca, .mark = 0x304 } },
        1135 => return .{ .character = .{ .len = 2, .code = 0xca, .mark = 0x30c } },
        1164 => return .{ .character = .{ .len = 2, .code = 0xea, .mark = 0x304 } },
        1166 => return .{ .character = .{ .len = 2, .code = 0xea, .mark = 0x30c } },
        else => {},
    }
    const low = characterAt(&big5_index.characters, pointer);
    if (low == 0) return badPair(second);
    return .of(2, if (encoding_mod.isSupplementary(pointer)) @as(u21, 0x20000) + low else low);
}

fn ofEucJp(bytes: []const u8) Decoder.Step {
    const first = bytes[0];
    if (first != 0x8e and first != 0x8f and (first < 0xa1 or first == 0xff)) return .{ .bad = 1 };
    if (bytes.len < 2) return .wait;
    const second = bytes[1];
    if (first == 0x8e) return if (second >= 0xa1 and second <= 0xdf) .of(2, @as(u21, 0xff61) + (second - 0xa1)) else badPair(second);
    if (second < 0xa1 or second == 0xff) return badPair(second);
    if (first != 0x8f) return .found(2, characterAt(&jis_index.jis0208, @as(usize, first - 0xa1) * 94 + second - 0xa1));
    if (bytes.len < 3) return .wait;
    const third = bytes[2];
    if (third < 0xa1 or third == 0xff) return .{ .bad = if (third < 0x80) 2 else 3 };
    return .found(3, characterAt(&jis_index.jis0212, @as(usize, second - 0xa1) * 94 + third - 0xa1));
}

fn ofShiftJis(bytes: []const u8) Decoder.Step {
    const first = bytes[0];
    if (first == 0x80) return .of(1, 0x80);
    if (first >= 0xa1 and first <= 0xdf) return .of(1, @as(u21, 0xff61) + (first - 0xa1));
    if (first == 0xa0 or first > 0xfc) return .{ .bad = 1 };
    if (bytes.len < 2) return .wait;
    const second = bytes[1];
    if (second < 0x40 or second == 0x7f or second > 0xfc) return badPair(second);
    const row: usize = first - @as(u8, if (first < 0xa0) 0x81 else 0xc1);
    const pointer = row * 188 + second - @as(u8, if (second < 0x7f) 0x40 else 0x41);
    if (pointer >= 8836 and pointer <= 10_715) return .of(2, @intCast(0xe000 + (pointer - 8836)));
    const code = characterAt(&jis_index.jis0208, pointer);
    return if (code == 0) badPair(second) else .of(2, code);
}

fn ofEucKr(bytes: []const u8) Decoder.Step {
    const first = bytes[0];
    if (first == 0x80 or first == 0xff) return .{ .bad = 1 };
    if (bytes.len < 2) return .wait;
    const second = bytes[1];
    if (second < 0x41 or second == 0xff) return badPair(second);
    const code = characterAt(&euc_kr_index.characters, @as(usize, first - 0x81) * 190 + second - 0x41);
    return if (code == 0) badPair(second) else .of(2, code);
}

fn characterAt(characters: []const u16, pointer: usize) u16 {
    return if (pointer < characters.len) characters[pointer] else 0;
}

/// ISO-2022-JP, where three bytes say what those after them are.
const Japanese = struct {
    set: enum { ascii, roman, katakana, jis0208 } = .ascii,
    /// Nothing came since then. Going on to another one at once is an error.
    has_just_switched: bool = false,

    fn next(self: *Japanese, bytes: []const u8) Decoder.Step {
        const first = bytes[0];
        if (first == 0x1b) return self.change(bytes);
        self.has_just_switched = false;
        if (first == 0x0e or first == 0x0f or first >= 0x80) return .{ .bad = 1 };
        switch (self.set) {
            .ascii => return .of(1, first),
            .roman => return .of(1, switch (first) {
                0x5c => 0xa5,
                0x7e => 0x203e,
                else => first,
            }),
            .katakana => return if (first >= 0x21 and first <= 0x5f) .of(1, @as(u21, 0xff61) + (first - 0x21)) else .{ .bad = 1 },
            .jis0208 => {
                if (first < 0x21 or first > 0x7e) return .{ .bad = 1 };
                if (bytes.len < 2) return .wait;
                const second = bytes[1];
                if (second == 0x1b) return .{ .bad = 1 };
                if (second < 0x21 or second > 0x7e) return .{ .bad = 2 };
                return .found(2, characterAt(&jis_index.jis0208, @as(usize, first - 0x21) * 94 + second - 0x21));
            },
        }
    }

    fn change(self: *Japanese, bytes: []const u8) Decoder.Step {
        if (bytes.len < 2) return .wait;
        if (bytes[1] == '(' or bytes[1] == '$') {
            if (bytes.len < 3) return .wait;
            for ([_]struct { *const [2]u8, @FieldType(Japanese, "set") }{
                .{ "(B", .ascii }, .{ "(J", .roman }, .{ "(I", .katakana }, .{ "$@", .jis0208 }, .{ "$B", .jis0208 },
            }) |known| if (std.mem.eql(u8, known[0], bytes[1..3])) {
                self.set = known[1];
                defer self.has_just_switched = true;
                return if (self.has_just_switched) .{ .bad = 3 } else .{ .skip = 3 };
            };
        }
        self.has_just_switched = false;
        return .{ .bad = 1 };
    }
};
