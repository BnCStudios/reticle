//! Complete-input legacy East Asian decoder state. The caller owns UTF-8
//! writing, budget, and replacement/fatal policy; the cursor controls
//! consumption and ASCII reconsideration. No locale or external dependency.
const jis = @import("jis_index.zig");

const Mode = enum { shift_jis, euc_jp, euc_kr, big5 };
pub const Token = union(enum) { scalar: u21, pair: [2]u21, invalid };
const invalid: Token = .invalid;

pub const Cursor = struct {
    /// Empty-state offset into the original immutable byte stream.
    pos: usize = 0,
    mode: Mode,

    pub fn next(self: *Cursor, bytes: []const u8) ?Token {
        if (self.pos >= bytes.len) return null;
        const first = bytes[self.pos];
        self.pos += 1;
        if (first <= 0x7f) return scalar(first);
        return switch (self.mode) {
            .shift_jis => self.shift(first, bytes),
            .euc_jp => self.euc(first, bytes),
            .euc_kr => self.korean(first, bytes),
            .big5 => self.big5(first, bytes),
        };
    }

    fn trailing(self: *Cursor, bytes: []const u8) ?u8 {
        if (self.pos >= bytes.len) return null;
        const second = bytes[self.pos];
        self.pos += 1;
        return second;
    }

    fn reconsider(self: *Cursor, byte: u8) Token {
        if (byte <= 0x7f) self.pos -= 1;
        return invalid;
    }

    fn shift(self: *Cursor, first: u8, bytes: []const u8) Token {
        switch (first) {
            0x80 => return scalar(first),
            0xa1...0xdf => return scalar(0xff61 + @as(u21, first - 0xa1)),
            0x81...0x9f, 0xe0...0xfc => {},
            else => return invalid,
        }
        const byte = self.trailing(bytes) orelse return invalid;
        const col: u8 = switch (byte) {
            0x40...0x7e => byte - 0x40,
            0x80...0xfc => byte - 0x41,
            else => return self.reconsider(byte),
        };
        const row: usize = first - @as(u8, if (first < 0xa0) 0x81 else 0xc1);
        const ptr = row * 188 + col;
        if (ptr >= 8836 and ptr <= 10715) return scalar(0xe000 + @as(u21, @intCast(ptr - 8836)));
        if (mapped(&jis.jis0208, ptr)) |cp| return scalar(cp);
        return self.reconsider(byte);
    }

    fn big5(self: *Cursor, lead: u8, bytes: []const u8) Token {
        const index = @import("big5_index.zig");
        if (lead < 0x81 or lead > 0xfe) return invalid;
        const byte = self.trailing(bytes) orelse return invalid;
        const col: u8 = switch (byte) {
            0x40...0x7e => byte - 0x40,
            0xa1...0xfe => byte - 0x62,
            else => return self.reconsider(byte),
        };
        const ptr = @as(usize, lead - 0x81) * 157 + col;
        // These four entries are two Unicode scalars, not compositions in the index.
        switch (ptr) {
            1133 => return .{ .pair = .{ 0x00ca, 0x0304 } },
            1135 => return .{ .pair = .{ 0x00ca, 0x030c } },
            1164 => return .{ .pair = .{ 0x00ea, 0x0304 } },
            1166 => return .{ .pair = .{ 0x00ea, 0x030c } },
            else => {},
        }
        if (ptr >= index.first_pointer) {
            const offset = ptr - index.first_pointer;
            if (offset < index.mapping.len and index.mapping[offset] != 0) return scalar(index.mapping[offset]);
        }
        return self.reconsider(byte);
    }

    fn korean(self: *Cursor, lead: u8, bytes: []const u8) Token {
        if (lead < 0x81 or lead > 0xfe) return invalid;
        const byte = self.trailing(bytes) orelse return invalid;
        if (byte >= 0x41 and byte <= 0xfe) {
            const ptr = @as(usize, lead - 0x81) * 190 + byte - 0x41;
            if (mapped(&@import("korean_index.zig").mapping, ptr)) |cp| return scalar(cp);
        }
        return self.reconsider(byte);
    }

    fn euc(self: *Cursor, initial: u8, bytes: []const u8) Token {
        if (initial != 0x8e and initial != 0x8f and !eucGraphic(initial)) return invalid;
        var lead = initial;
        var byte = self.trailing(bytes) orelse return invalid;
        if (lead == 0x8e and byte >= 0xa1 and byte <= 0xdf) return scalar(0xff61 + @as(u21, byte - 0xa1));
        const auxiliary = lead == 0x8f and eucGraphic(byte);
        if (auxiliary) {
            lead = byte;
            byte = self.trailing(bytes) orelse return invalid;
        }
        if (eucGraphic(lead) and eucGraphic(byte)) {
            const ptr = @as(usize, lead - 0xa1) * 94 + byte - 0xa1;
            const table: []const u16 = if (auxiliary) &jis.jis0212 else &jis.jis0208;
            if (mapped(table, ptr)) |cp| return scalar(cp);
        }
        return self.reconsider(byte);
    }
};

fn eucGraphic(byte: u8) bool {
    return byte >= 0xa1 and byte <= 0xfe;
}

fn scalar(cp: u21) Token {
    return .{ .scalar = cp };
}

fn mapped(table: []const u16, ptr: usize) ?u16 {
    return if (ptr < table.len and table[ptr] != 0) table[ptr] else null;
}
